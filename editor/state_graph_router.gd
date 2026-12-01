@tool
extends RefCounted
## FSM state graph router enforcing unified port roles:
## - Outgoing transitions exit from LEFT or RIGHT sides.
## - Incoming transitions enter on TOP or BOTTOM sides.
## Includes clockwise bidirectional separation, label-aware multi-wire bowing,
## intermediate obstacle arching, and corner self-loops.

enum Side { TOP = 0, RIGHT = 1, BOTTOM = 2, LEFT = 3 }

const OUT_SIDES := [Side.LEFT, Side.RIGHT]
const IN_SIDES := [Side.TOP, Side.BOTTOM]
const CORNER_MARGIN: float = 16.0
const SLOT_SPACING: float = 18.0
const OBSTACLE_GROW: float = 10.0
const CURVE_SAMPLES: int = 32
const COST_SAMPLES: int = 16
const CARD_GAP: float = 14.0
const DEFAULT_CARD_SIZE := Vector2(116.0, 28.0)


static func side_normal(side: int) -> Vector2:
	match side:
		Side.TOP: return Vector2(0.0, -1.0)
		Side.RIGHT: return Vector2(1.0, 0.0)
		Side.BOTTOM: return Vector2(0.0, 1.0)
		Side.LEFT: return Vector2(-1.0, 0.0)
	return Vector2(1.0, 0.0)


static func side_tangent(side: int) -> Vector2:
	if side in [Side.TOP, Side.BOTTOM]:
		return Vector2(1.0, 0.0)
	return Vector2(0.0, 1.0)


static func side_center(rect: Rect2, side: int) -> Vector2:
	var c := rect.get_center()
	match side:
		Side.TOP: return Vector2(c.x, rect.position.y)
		Side.RIGHT: return Vector2(rect.end.x, c.y)
		Side.BOTTOM: return Vector2(c.x, rect.end.y)
		Side.LEFT: return Vector2(rect.position.x, c.y)
	return c


static func side_length(rect: Rect2, side: int) -> float:
	if side in [Side.TOP, Side.BOTTOM]:
		return rect.size.x
	return rect.size.y


static func build_routes(nodes: Dictionary, entries: Array[Dictionary]) -> Array[Dictionary]:
	if entries.is_empty() or nodes.is_empty():
		return []

	var dir_map: Dictionary = {}
	var dir_order: Array[String] = []
	var self_map: Dictionary = {}
	var self_order: Array[StringName] = []
	var side_load: Dictionary = {}
	for node_name in nodes.keys():
		side_load[node_name] = [0, 0, 0, 0]

	for index in range(entries.size()):
		var entry: Dictionary = entries[index]
		var from_node: StringName = entry.get("from_node", &"")
		var to_node: StringName = entry.get("to_node", &"")
		if not nodes.has(from_node) or not nodes.has(to_node):
			continue
		var item: Dictionary = entry.duplicate()
		item["order_index"] = index
		if not (item.get("card_size") is Vector2):
			item["card_size"] = DEFAULT_CARD_SIZE
		if from_node == to_node:
			if not self_map.has(from_node):
				self_map[from_node] = []
				self_order.append(from_node)
			self_map[from_node].append(item)
		else:
			var key := "%s\n%s" % [String(from_node), String(to_node)]
			if not dir_map.has(key):
				dir_map[key] = {"from": from_node, "to": to_node, "items": []}
				dir_order.append(key)
			dir_map[key].items.append(item)

	# 1. Choose optimal (s_from in LEFT/RIGHT, s_to in TOP/BOTTOM) for each directed group.
	# If reverse group (to -> from) also exists, ensure opposing sides when scores are close so
	# A->B and B->A never share ports or corridors.
	var port_groups: Dictionary = {}
	var chosen_pairs: Dictionary = {}
	for key in dir_order:
		var group: Dictionary = dir_map[key]
		var from_node: StringName = group.from
		var to_node: StringName = group.to
		var from_rect: Rect2 = nodes[from_node]
		var to_rect: Rect2 = nodes[to_node]
		var obstacles := _collect_obstacles(nodes, from_node, to_node)
		var rev_key := "%s\n%s" % [String(to_node), String(from_node)]
		var avoid_pair := Vector2i(-1, -1)
		if chosen_pairs.has(rev_key):
			# Note: rev used (rev_out in LEFT/RIGHT on to_node, rev_in in TOP/BOTTOM on from_node),
			# which already uses orthogonal sides to (my_out on from_node, my_in on to_node)!
			# Still, encourage opposite half-plane (e.g. if rev exited LEFT, prefer RIGHT; if rev entered BOTTOM, prefer TOP).
			var rev_sides: Vector2i = chosen_pairs[rev_key]
			avoid_pair = rev_sides
		var sides := _choose_directed_sides(from_rect, to_rect, obstacles, avoid_pair)
		var s_from: int = sides.x
		var s_to: int = sides.y
		chosen_pairs[key] = sides
		group["side_from"] = s_from
		group["side_to"] = s_to
		group["obstacles"] = obstacles
		var count: int = group.items.size()
		side_load[from_node][s_from] += count
		side_load[to_node][s_to] += count
		_register_port_group(port_groups, from_node, s_from, _make_directed_port_group(key, true, from_rect, s_from, to_rect, s_to, count))
		_register_port_group(port_groups, to_node, s_to, _make_directed_port_group(key, false, to_rect, s_to, from_rect, s_from, count))

	# 2. Choose cleanest (out_side in LEFT/RIGHT, in_side in TOP/BOTTOM) corner for self-loops.
	var self_corners: Dictionary = {}
	for node_name in self_order:
		var loads: Array = side_load[node_name]
		var best_corner := Vector2i(Side.RIGHT, Side.TOP)
		var best_score: float = INF
		var candidates := [
			[Side.RIGHT, Side.TOP, 0.0],
			[Side.LEFT, Side.TOP, 2.0],
			[Side.RIGHT, Side.BOTTOM, 4.0],
			[Side.LEFT, Side.BOTTOM, 6.0],
		]
		for cand in candidates:
			var out_s: int = cand[0]
			var in_s: int = cand[1]
			var bias: float = cand[2]
			var score: float = float(loads[out_s] + loads[in_s]) * 10.0 + bias
			if score < best_score:
				best_score = score
				best_corner = Vector2i(out_s, in_s)
		self_corners[node_name] = best_corner
		var loop_items: Array = self_map[node_name]
		var loop_cnt: int = loop_items.size()
		var out_side: int = best_corner.x
		var in_side: int = best_corner.y
		# Place self-loop anchors near the shared corner of out_side and in_side!
		var out_zone: int = -1 if in_side == Side.TOP else 1
		var in_zone: int = 1 if out_side == Side.RIGHT else -1
		_register_port_group(port_groups, node_name, out_side, {
			"kind": "self_out",
			"key": String(node_name),
			"end_tag": "out",
			"zone": out_zone,
			"sort_key": -9999.0 if out_zone < 0 else 9999.0,
			"count": loop_cnt,
		})
		_register_port_group(port_groups, node_name, in_side, {
			"kind": "self_in",
			"key": String(node_name),
			"end_tag": "in",
			"zone": in_zone,
			"sort_key": -9999.0 if in_zone < 0 else 9999.0,
			"count": loop_cnt,
		})

	# 3. Assign anchor positions along every populated side.
	var assigned_anchors: Dictionary = {}
	for port_key in port_groups.keys():
		var descriptor: Dictionary = port_groups[port_key]
		var node_name: StringName = descriptor.node
		var side: int = descriptor.side
		var rect: Rect2 = nodes[node_name]
		var groups: Array = descriptor.groups
		groups.sort_custom(_compare_port_groups)
		var total_slots: int = 0
		for g in groups:
			total_slots += int(g.count)
		var edge_len: float = side_length(rect, side)
		var margin: float = minf(CORNER_MARGIN, edge_len * 0.24)
		var usable: float = maxf(0.0, edge_len - margin * 2.0)
		var spacing: float = SLOT_SPACING
		if total_slots > 1:
			spacing = minf(SLOT_SPACING, usable / float(total_slots - 1))
		else:
			spacing = 0.0
		var center: Vector2 = side_center(rect, side)
		var tangent: Vector2 = side_tangent(side)
		var cursor: int = 0
		for g in groups:
			var g_count: int = int(g.count)
			for sub in range(g_count):
				var slot_index: int = cursor + sub
				var offset_t: float = (float(slot_index) - float(total_slots - 1) * 0.5) * spacing
				var anchor_key := "%s|%s|%s|%d" % [g.kind, g.key, g.get("end_tag", ""), sub]
				assigned_anchors[anchor_key] = {
					"point": center + tangent * offset_t,
					"offset_t": offset_t,
					"spacing": spacing,
				}
			cursor += g_count

	# 4. Construct Bezier curves for all directed transitions and self-loops.
	var routed_by_order: Dictionary = {}
	for key in dir_order:
		var group: Dictionary = dir_map[key]
		var from_node: StringName = group.from
		var to_node: StringName = group.to
		var s_from: int = group.side_from
		var s_to: int = group.side_to
		var from_rect: Rect2 = nodes[from_node]
		var to_rect: Rect2 = nodes[to_node]
		var obstacles: Array[Rect2] = group.obstacles
		var items: Array = group.items
		var count: int = items.size()

		var n_from := side_normal(s_from)
		var n_to := side_normal(s_to)
		var t_from := side_tangent(s_from)
		var t_to := side_tangent(s_to)
		var p_from_mid := side_center(from_rect, s_from)
		var p_to_mid := side_center(to_rect, s_to)

		# Concentric non-crossing slot pairing determined purely by outward corner vector (n_from + n_to)
		var out_diag := (n_from + n_to).normalized()
		var out_from_positive: bool = n_to.dot(t_from) > 0.0
		var out_to_positive: bool = n_from.dot(t_to) > 0.0
		var reverse_to: bool = out_from_positive != out_to_positive
		var outer_first: bool = not out_from_positive

		var lane_plan := _compute_directed_lane_plan(items, p_from_mid, s_from, p_to_mid, s_to)
		var spreads: Array = lane_plan.spreads
		var label_ts: Array = lane_plan.label_ts

		for k in range(count):
			var item: Dictionary = items[k]
			var idx_from: int = k
			var idx_to: int = (count - 1 - k) if reverse_to else k
			var info_from: Dictionary = assigned_anchors["dir|%s|from|%d" % [key, idx_from]]
			var info_to: Dictionary = assigned_anchors["dir|%s|to|%d" % [key, idx_to]]
			var p_start: Vector2 = info_from.point
			var p_end: Vector2 = info_to.point

			var ctrl_spread: float = 0.0
			if count > 1:
				var target_spread: float = float(spreads[k])
				var signed_spread: float = -target_spread if outer_first else target_spread
				ctrl_spread = signed_spread / 0.72

			var controls := _build_io_bezier_controls(
				p_start, s_from, from_rect,
				p_end, s_to, to_rect,
				out_diag * ctrl_spread,
				obstacles
			)
			routed_by_order[item.order_index] = _finalize_route(
				item, key, s_from, s_to, p_start, controls[0], controls[1], p_end, float(label_ts[k])
			)

	for node_name in self_order:
		var corner: Vector2i = self_corners[node_name]
		var out_side: int = corner.x
		var in_side: int = corner.y
		var rect: Rect2 = nodes[node_name]
		var loop_items: Array = self_map[node_name]
		var loop_cnt: int = loop_items.size()
		var n_out := side_normal(out_side)
		var n_in := side_normal(in_side)
		# Order slots so inner loops sit closest to the shared corner and outer loops wrap outside cleanly.
		var out_corner_high: bool = in_side == Side.BOTTOM
		var in_corner_high: bool = out_side == Side.RIGHT
		var ext_out: float = 44.0
		var ext_in: float = 44.0
		for k in range(loop_cnt):
			var item: Dictionary = loop_items[k]
			var c_size: Vector2 = item.card_size
			if k > 0:
				var prev_size: Vector2 = loop_items[k - 1].card_size
				ext_out += ((prev_size.x + c_size.x) * 0.35 + CARD_GAP) / 0.72
				ext_in += ((prev_size.y + c_size.y) * 0.55 + CARD_GAP) / 0.72
			var out_idx: int = (loop_cnt - 1 - k) if out_corner_high else k
			var in_idx: int = (loop_cnt - 1 - k) if in_corner_high else k
			var p_start: Vector2 = assigned_anchors["self_out|%s|out|%d" % [String(node_name), out_idx]].point
			var p_end: Vector2 = assigned_anchors["self_in|%s|in|%d" % [String(node_name), in_idx]].point
			# Ensure control points clear the shared corner of rect
			var corner_pt := Vector2(
				rect.end.x if out_side == Side.RIGHT else rect.position.x,
				rect.position.y if in_side == Side.TOP else rect.end.y
			)
			var clear_x := absf(corner_pt.x - p_start.x) + ext_out
			var clear_y := absf(corner_pt.y - p_end.y) + ext_in
			var cp1 := p_start + n_out * clear_x + n_in * (ext_in * 0.35)
			var cp2 := p_end + n_in * clear_y + n_out * (ext_out * 0.35)
			var pair_id := "self:%s" % String(node_name)
			routed_by_order[item.order_index] = _finalize_route(item, pair_id, out_side, in_side, p_start, cp1, cp2, p_end, 0.5)

	var result: Array[Dictionary] = []
	for index in range(entries.size()):
		if routed_by_order.has(index):
			result.append(routed_by_order[index])

	_relax_cross_pair_card_positions(result, nodes)
	return result


static func _compute_directed_lane_plan(
	items: Array,
	p_from_mid: Vector2,
	_s_from: int,
	p_to_mid: Vector2,
	_s_to: int
) -> Dictionary:
	var count := items.size()
	if count == 0:
		return {"spreads": [], "label_ts": []}
	if count == 1:
		return {"spreads": [0.0], "label_ts": [0.5]}

	var chord_len := p_from_mid.distance_to(p_to_mid)
	var can_stagger := chord_len >= 130.0
	var label_ts: Array[float] = []
	for k in range(count):
		if not can_stagger:
			label_ts.append(0.5)
		elif count == 2:
			label_ts.append(0.36 if k == 0 else 0.64)
		else:
			var span_t := 0.34
			label_ts.append(0.5 - span_t * 0.5 + span_t * (float(k) / float(count - 1)))

	var raw_pos: Array[float] = [0.0]
	for k in range(1, count):
		var prev_c: Vector2 = items[k - 1].card_size
		var curr_c: Vector2 = items[k].card_size
		var step := clampf(((prev_c.y + curr_c.y) * 0.55 + (prev_c.x + curr_c.x) * 0.25) * 0.5 + CARD_GAP, 42.0, 120.0)
		raw_pos.append(raw_pos[k - 1] + step)

	var center_val: float = raw_pos[count - 1] * 0.5
	var spreads: Array[float] = []
	for k in range(count):
		spreads.append(clampf(raw_pos[k] - center_val, -230.0, 230.0))
	return {"spreads": spreads, "label_ts": label_ts}


static func _choose_directed_sides(
	from_rect: Rect2,
	to_rect: Rect2,
	obstacles: Array[Rect2],
	avoid_reverse: Vector2i = Vector2i(-1, -1)
) -> Vector2i:
	var best_pair := Vector2i(Side.RIGHT, Side.TOP)
	var best_cost: float = INF
	var inner_from := from_rect.grow(-3.0)
	var inner_to := to_rect.grow(-3.0)
	var center_delta := to_rect.get_center() - from_rect.get_center()

	for s_from in OUT_SIDES:
		var p_start := side_center(from_rect, s_from)
		for s_to in IN_SIDES:
			var p_end := side_center(to_rect, s_to)
			var controls := _build_io_bezier_controls(p_start, s_from, from_rect, p_end, s_to, to_rect, Vector2.ZERO, obstacles)
			var cp1: Vector2 = controls[0]
			var cp2: Vector2 = controls[1]

			var arc_len: float = 0.0
			var prev: Vector2 = p_start
			var body_hits: int = 0
			var obstacle_hits: int = 0
			var hit_mask: int = 0
			for step in range(1, COST_SAMPLES + 1):
				var t := float(step) / float(COST_SAMPLES + 1)
				var pt := _cubic_bezier(p_start, cp1, cp2, p_end, t)
				arc_len += prev.distance_to(pt)
				if step >= 2 and step <= COST_SAMPLES - 1:
					if inner_from.has_point(pt) or inner_to.has_point(pt):
						body_hits += 1
				for obs_idx in range(obstacles.size()):
					if obs_idx < 60 and (hit_mask & (1 << obs_idx)) != 0:
						continue
					if obstacles[obs_idx].has_point(pt) or segment_intersects_rect(prev, pt, obstacles[obs_idx]):
						obstacle_hits += 1
						if obs_idx < 60:
							hit_mask |= (1 << obs_idx)
				prev = pt
			arc_len += prev.distance_to(p_end)

			var cost: float = arc_len

			# Outgoing side alignment (LEFT vs RIGHT) + clockwise vertical tie-break
			if center_delta.x > 18.0:
				if s_from == Side.LEFT:
					cost += 290.0 + center_delta.x * 0.35
			elif center_delta.x < -18.0:
				if s_from == Side.RIGHT:
					cost += 290.0 + absf(center_delta.x) * 0.35
			else:
				# Vertically aligned: going down prefers RIGHT, going up prefers LEFT
				if center_delta.y >= 0.0 and s_from == Side.RIGHT:
					cost -= 28.0
				elif center_delta.y < 0.0 and s_from == Side.LEFT:
					cost -= 28.0

			# Incoming side alignment (TOP vs BOTTOM) + clockwise horizontal tie-break
			if center_delta.y > 28.0:
				if s_to == Side.BOTTOM:
					cost += 270.0 + center_delta.y * 0.30
			elif center_delta.y < -28.0:
				if s_to == Side.TOP:
					cost += 270.0 + absf(center_delta.y) * 0.30
			else:
				# Horizontally aligned: going right prefers TOP, going left prefers BOTTOM
				if center_delta.x >= 0.0 and s_to == Side.TOP:
					cost -= 28.0
				elif center_delta.x < 0.0 and s_to == Side.BOTTOM:
					cost -= 28.0

			# Encourage opposing half-planes when reverse transition exists
			if avoid_reverse.x in OUT_SIDES and avoid_reverse.y in IN_SIDES:
				if s_from == avoid_reverse.x:
					cost += 20.0
				if s_to == avoid_reverse.y:
					cost += 20.0

			cost += float(obstacle_hits) * 850.0 + float(body_hits) * 900.0
			if cost < best_cost:
				best_cost = cost
				best_pair = Vector2i(s_from, s_to)

	return best_pair


static func _build_io_bezier_controls(
	p_start: Vector2,
	s_start: int,
	from_rect: Rect2,
	p_end: Vector2,
	s_end: int,
	to_rect: Rect2,
	diag_bow: Vector2,
	obstacles: Array[Rect2]
) -> Array[Vector2]:
	# s_start is always LEFT or RIGHT; s_end is always TOP or BOTTOM.
	var n_start := side_normal(s_start)
	var n_end := side_normal(s_end)
	var d := p_end - p_start
	var forward_x := d.dot(n_start)
	var forward_y := (-d).dot(n_end)

	var h1: float = 40.0
	var h2: float = 40.0
	var lift1: float = 0.0

	if forward_x >= 24.0 and forward_y >= 24.0:
		# Clean diagonal quarter-ellipse
		h1 = clampf(forward_x * 0.552, 32.0, 260.0)
		h2 = clampf(forward_y * 0.552, 32.0, 260.0)
	elif forward_x >= 24.0 and forward_y < 24.0:
		# Same-row or slightly reverse-Y horizontal connection: arch cleanly into TOP/BOTTOM without corner clip
		var near_edge_x := to_rect.position.x if s_start == Side.RIGHT else to_rect.end.x
		var gap_x := maxf(24.0, (near_edge_x - p_start.x) * n_start.x)
		h1 = clampf(gap_x * 0.55, 28.0, 145.0)
		h2 = clampf(maxf(0.0, -forward_y) + 56.0 + clampf(absf(d.x) * 0.08, 0.0, 52.0), 52.0, 250.0)
	elif forward_x < 24.0 and forward_y >= 24.0:
		# Same-column or reverse-X vertical connection: step cleanly outside source side then sweep into TOP/BOTTOM
		var out_clear := maxf(0.0, (from_rect.end.x - p_end.x) if s_start == Side.RIGHT else (p_end.x - from_rect.position.x))
		h1 = clampf(56.0 + out_clear * 0.25 + clampf(absf(d.y) * 0.08, 0.0, 48.0), 54.0, 230.0)
		h2 = clampf(forward_y * 0.50, 34.0, 190.0)
	else:
		# Wrap-around corner clearance
		h1 = clampf(maxf(0.0, -forward_x) * 0.35 + 64.0, 60.0, 240.0)
		h2 = clampf(maxf(0.0, -forward_y) * 0.35 + 64.0, 60.0, 240.0)

	# Intermediate obstacle clearance: if another node sits in the horizontal span, lift the arch cleanly over/under it
	var min_x := minf(p_start.x, p_end.x) + 8.0
	var max_x := maxf(p_start.x, p_end.x) - 8.0
	if max_x > min_x and not obstacles.is_empty():
		var required_proj: float = -INF
		for obs in obstacles:
			if obs.end.x > min_x and obs.position.x < max_x:
				var p0_y := p_start.y
				var p3_y := p_end.y
				var band_min_y := minf(p0_y, p3_y) - h2 * 0.65
				var band_max_y := maxf(p0_y, p3_y) + h2 * 0.65
				if obs.end.y >= band_min_y and obs.position.y <= band_max_y:
					required_proj = maxf(required_proj, _rect_max_proj(obs, n_end) + 32.0)
		if required_proj > -INF:
			var p0_proj := p_start.dot(n_end)
			var p3_proj := p_end.dot(n_end)
			# Midpoint projection = 0.125*p0 + 0.375*(p0 + lift1) + 0.375*(p3 + h2) + 0.125*p3 = 0.5*(p0+p3) + 0.375*(lift1+h2)
			var current_mid_proj := 0.5 * (p0_proj + p3_proj) + 0.375 * (lift1 + h2)
			if current_mid_proj < required_proj:
				var needed_sum := (required_proj - 0.5 * (p0_proj + p3_proj)) / 0.375
				h2 = maxf(h2, needed_sum * 0.62)
				lift1 = maxf(0.0, needed_sum - h2)

	var final_h1 := maxf(20.0, h1 + diag_bow.dot(n_start))
	var final_h2 := maxf(20.0, h2 + diag_bow.dot(n_end))
	var c1 := p_start + n_start * final_h1 + n_end * (lift1 + diag_bow.dot(n_end))
	var c2 := p_end + n_end * final_h2 + n_start * diag_bow.dot(n_start)
	return [c1, c2]


static func _relax_cross_pair_card_positions(routes: Array[Dictionary], nodes: Dictionary) -> void:
	if routes.size() < 2:
		return
	var candidate_offsets := [0.0, -0.13, 0.13, -0.21, 0.21]
	for _pass in range(2):
		for i in range(routes.size()):
			var route_i: Dictionary = routes[i]
			var arc_len: float = float(route_i.arc_length)
			if arc_len < 110.0:
				continue
			var current_rect: Rect2 = route_i.card_rect
			if _card_overlap_score(i, current_rect, routes, nodes) <= 0.01:
				continue
			var base_t: float = float(route_i.base_label_t)
			var best_t: float = float(route_i.label_t)
			var best_score: float = _card_overlap_score(i, current_rect, routes, nodes)
			var c_size: Vector2 = route_i.card_size
			for delta_t in candidate_offsets:
				var cand_t := clampf(base_t + float(delta_t), 0.24, 0.76)
				if cand_t * arc_len < 28.0 or (1.0 - cand_t) * arc_len < 28.0:
					continue
				var center := _cubic_bezier(route_i.p_start, route_i.cp1, route_i.cp2, route_i.p_end, cand_t)
				var cand_rect := Rect2(center - c_size * 0.5, c_size)
				var score := _card_overlap_score(i, cand_rect, routes, nodes) + absf(cand_t - base_t) * 18.0
				if score + 1.0 < best_score:
					best_score = score
					best_t = cand_t
			if not is_equal_approx(best_t, float(route_i.label_t)):
				var new_center := _cubic_bezier(route_i.p_start, route_i.cp1, route_i.cp2, route_i.p_end, best_t)
				route_i["label_t"] = best_t
				route_i["card_center"] = new_center
				route_i["card_rect"] = Rect2(new_center - c_size * 0.5, c_size)


static func _card_overlap_score(self_idx: int, rect: Rect2, routes: Array[Dictionary], nodes: Dictionary) -> float:
	var padded := rect.grow(5.0)
	var score: float = 0.0
	for j in range(routes.size()):
		if j == self_idx:
			continue
		var other: Rect2 = routes[j].card_rect
		if padded.intersects(other):
			var inter := padded.intersection(other)
			score += inter.size.x * inter.size.y
	for node_rect in nodes.values():
		var nr: Rect2 = node_rect
		if rect.intersects(nr):
			var n_inter := rect.intersection(nr)
			score += n_inter.size.x * n_inter.size.y * 0.65
	return score


static func build_preview_route(from_rect: Rect2, preferred_side: int, cursor_graph: Vector2, target_rect: Variant = null) -> Dictionary:
	if target_rect is Rect2:
		var to_rect: Rect2 = target_rect
		if from_rect.is_equal_approx(to_rect):
			var out_s: int = preferred_side if preferred_side in OUT_SIDES else Side.RIGHT
			var in_s: int = Side.TOP if cursor_graph.y <= from_rect.get_center().y else Side.BOTTOM
			var p_s := side_center(from_rect, out_s)
			var p_e := side_center(from_rect, in_s)
			var n_out := side_normal(out_s)
			var n_in := side_normal(in_s)
			var cp1_self := p_s + n_out * 46.0 + n_in * 18.0
			var cp2_self := p_e + n_in * 52.0 + n_out * 18.0
			return _finalize_route({}, "preview", out_s, in_s, p_s, cp1_self, cp2_self, p_e, 0.5)
		var empty_obs: Array[Rect2] = []
		var sides := _choose_directed_sides(from_rect, to_rect, empty_obs)
		var s_from: int = preferred_side if (preferred_side in OUT_SIDES and side_normal(preferred_side).dot(to_rect.get_center() - from_rect.get_center()) >= -30.0) else sides.x
		var s_to: int = sides.y
		var p_start := side_center(from_rect, s_from)
		var p_end := side_center(to_rect, s_to)
		var ctrls := _build_io_bezier_controls(p_start, s_from, from_rect, p_end, s_to, to_rect, Vector2.ZERO, empty_obs)
		return _finalize_route({}, "preview", s_from, s_to, p_start, ctrls[0], ctrls[1], p_end, 0.5)

	var side_from: int = preferred_side
	var delta_center := cursor_graph - from_rect.get_center()
	if side_from not in OUT_SIDES or side_normal(side_from).dot(delta_center) < -36.0:
		side_from = best_outgoing_side_toward_point(from_rect, cursor_graph)
	var start := side_center(from_rect, side_from)
	var n_from := side_normal(side_from)
	var d := cursor_graph - start
	var dist := d.length()
	var handle := clampf(dist * 0.44, 24.0, 145.0)
	var cp1 := start + n_from * handle
	# Preview arrow approaches cursor vertically (matching TOP/BOTTOM incoming convention)
	var in_normal := Vector2(0.0, -1.0) if d.y >= 0.0 else Vector2(0.0, 1.0)
	var cp2 := cursor_graph + in_normal * (handle * 0.68)
	return _finalize_route({}, "preview", side_from, -1, start, cp1, cp2, cursor_graph, 0.5)


static func best_outgoing_side_toward_point(rect: Rect2, target: Vector2) -> int:
	return Side.RIGHT if target.x >= rect.get_center().x else Side.LEFT


static func best_side_toward_point(rect: Rect2, target: Vector2) -> int:
	return best_outgoing_side_toward_point(rect, target)


static func segment_intersects_rect(a: Vector2, b: Vector2, rect: Rect2) -> bool:
	if maxf(a.x, b.x) < rect.position.x or minf(a.x, b.x) > rect.end.x:
		return false
	if maxf(a.y, b.y) < rect.position.y or minf(a.y, b.y) > rect.end.y:
		return false
	if rect.has_point(a) or rect.has_point(b):
		return true
	var tl := rect.position
	var tr := Vector2(rect.end.x, rect.position.y)
	var br := rect.end
	var bl := Vector2(rect.position.x, rect.end.y)
	return (
		Geometry2D.segment_intersects_segment(a, b, tl, tr) != null
		or Geometry2D.segment_intersects_segment(a, b, tr, br) != null
		or Geometry2D.segment_intersects_segment(a, b, br, bl) != null
		or Geometry2D.segment_intersects_segment(a, b, bl, tl) != null
	)


static func distance_to_polyline(point: Vector2, points: PackedVector2Array) -> float:
	if points.size() < 2:
		return INF
	var best_sq: float = INF
	for i in range(points.size() - 1):
		var closest := Geometry2D.get_closest_point_to_segment(point, points[i], points[i + 1])
		var dist_sq := point.distance_squared_to(closest)
		if dist_sq < best_sq:
			best_sq = dist_sq
	return sqrt(best_sq)


static func _collect_obstacles(nodes: Dictionary, ignore_a: StringName, ignore_b: StringName) -> Array[Rect2]:
	var result: Array[Rect2] = []
	for key in nodes.keys():
		if key == ignore_a or key == ignore_b:
			continue
		var rect: Rect2 = nodes[key]
		result.append(rect.grow(OBSTACLE_GROW))
	return result


static func _rect_max_proj(rect: Rect2, axis: Vector2) -> float:
	if absf(axis.x) > 0.5:
		return rect.end.x if axis.x > 0.0 else -rect.position.x
	return rect.end.y if axis.y > 0.0 else -rect.position.y


static func _make_directed_port_group(
	key: String,
	is_from: bool,
	my_rect: Rect2,
	my_side: int,
	other_rect: Rect2,
	other_side: int,
	count: int
) -> Dictionary:
	var my_center := side_center(my_rect, my_side)
	var other_center := side_center(other_rect, other_side)
	var d := other_center - my_center
	var t := side_tangent(my_side)
	var n := side_normal(my_side)
	var t_delta := d.dot(t)
	var n_delta := d.dot(n)
	var zone: int = 0
	var sort_key: float = 0.0
	if n_delta < 16.0:
		# Arching around from the side or behind: nest closer intervals inside farther intervals!
		zone = -1 if t_delta < 0.0 else 1
		sort_key = -t_delta
	else:
		zone = 0
		sort_key = atan2(t_delta, maxf(n_delta, 8.0))
	return {
		"kind": "dir",
		"key": key,
		"end_tag": "from" if is_from else "to",
		"zone": zone,
		"sort_key": sort_key,
		"count": count,
	}


static func _register_port_group(port_groups: Dictionary, node_name: StringName, side: int, group: Dictionary) -> void:
	var map_key := "%s:%d" % [String(node_name), side]
	if not port_groups.has(map_key):
		port_groups[map_key] = {"node": node_name, "side": side, "groups": []}
	port_groups[map_key].groups.append(group)


static func _compare_port_groups(a: Dictionary, b: Dictionary) -> bool:
	if int(a.zone) != int(b.zone):
		return int(a.zone) < int(b.zone)
	if not is_equal_approx(float(a.sort_key), float(b.sort_key)):
		return float(a.sort_key) < float(b.sort_key)
	return String(a.key) < String(b.key)


static func _finalize_route(
	base: Dictionary,
	pair_key: String,
	side_from: int,
	side_to: int,
	p_start: Vector2,
	cp1: Vector2,
	cp2: Vector2,
	p_end: Vector2,
	label_t: float
) -> Dictionary:
	var points := PackedVector2Array()
	points.resize(CURVE_SAMPLES + 1)
	var arc_len: float = 0.0
	for i in range(CURVE_SAMPLES + 1):
		var t := float(i) / float(CURVE_SAMPLES)
		var pt := _cubic_bezier(p_start, cp1, cp2, p_end, t)
		points[i] = pt
		if i > 0:
			arc_len += points[i - 1].distance_to(pt)
	var tip_tangent := _cubic_tangent(p_start, cp1, cp2, p_end, 0.995)
	if tip_tangent.length_squared() < 0.0001:
		tip_tangent = p_end - p_start
	var tip_dir := tip_tangent.normalized() if tip_tangent.length_squared() > 0.0001 else Vector2.DOWN
	var mid_pt := _cubic_bezier(p_start, cp1, cp2, p_end, 0.5)
	var mid_tangent := _cubic_tangent(p_start, cp1, cp2, p_end, 0.5)
	var mid_dir := mid_tangent.normalized() if mid_tangent.length_squared() > 0.0001 else tip_dir
	var card_center := _cubic_bezier(p_start, cp1, cp2, p_end, label_t)
	var card_size: Vector2 = base.get("card_size", DEFAULT_CARD_SIZE)
	var result := base.duplicate()
	result["pair_key"] = pair_key
	result["side_from"] = side_from
	result["side_to"] = side_to
	result["p_start"] = p_start
	result["cp1"] = cp1
	result["cp2"] = cp2
	result["p_end"] = p_end
	result["points"] = points
	result["tip_dir"] = tip_dir
	result["mid_point"] = mid_pt
	result["mid_dir"] = mid_dir
	result["arc_length"] = arc_len
	result["base_label_t"] = label_t
	result["label_t"] = label_t
	result["card_size"] = card_size
	result["card_center"] = card_center
	result["card_rect"] = Rect2(card_center - card_size * 0.5, card_size)
	return result


static func _cubic_bezier(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, t: float) -> Vector2:
	var u := 1.0 - t
	var tt := t * t
	var uu := u * u
	return (uu * u) * p0 + (3.0 * uu * t) * p1 + (3.0 * u * tt) * p2 + (tt * t) * p3


static func _cubic_tangent(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, t: float) -> Vector2:
	var u := 1.0 - t
	return 3.0 * u * u * (p1 - p0) + 6.0 * u * t * (p2 - p1) + 3.0 * t * t * (p3 - p2)
