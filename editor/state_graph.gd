@tool
extends GraphEdit
## Custom 4-way adaptive FSM state graph: inline multi-line condition cards,
## label-aware curve bowing & staggering, edge-anchor/context-menu transitions,
## directional arrowheads, and per-wire/per-card selection.

const Router = preload("res://addons/projectx_fsm/editor/state_graph_router.gd")
const CardFormatter = preload("res://addons/projectx_fsm/editor/transition_card_formatter.gd")
const WorkspaceTheme = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")

const GRAPH_REVISION: int = 3
const CONNECTION_PICK_DISTANCE: float = 8.5
const ANCHOR_HALF_TANGENT: float = 13.0
const ANCHOR_INWARD: float = 6.0
const ANCHOR_OUTWARD: float = 12.0
const CARD_FADE_MIN_ZOOM: float = 0.40
const CARD_FADE_FULL_ZOOM: float = 0.55
const CATEGORY_WIRE_COLORS := {
	"state": WorkspaceTheme.FSM_STATE,
	"blend": WorkspaceTheme.FSM_BLEND,
	"alias": WorkspaceTheme.FSM_ALIAS,
	"conduit": WorkspaceTheme.FSM_CONDUIT,
}
const PAUSED_WIRE_COLOR := WorkspaceTheme.MUTED
const HOVER_WIRE_COLOR := WorkspaceTheme.WIRE_HOVER
const SELECTED_WIRE_COLOR := WorkspaceTheme.ACCENT
const INVALID_PREVIEW_COLOR := WorkspaceTheme.DANGER
const WIRE_CASING_COLOR := WorkspaceTheme.CASING
const DEBUG_ACTIVE_COLOR := WorkspaceTheme.SUCCESS
const DEBUG_ACTIVE_GLOW := WorkspaceTheme.SUCCESS_SOFT
const DEBUG_PAUSED_COLOR := WorkspaceTheme.WARNING
const DEBUG_TRIGGERED_COLOR := WorkspaceTheme.SUCCESS
const DEBUG_TRIGGERED_GLOW := WorkspaceTheme.SUCCESS_SOFT

class GraphCanvasLayer extends Control:
	var draw_callback: Callable

	func _draw() -> void:
		if draw_callback.is_valid():
			draw_callback.call(self)


signal connections_picked(connections: Array, position: Vector2, context_menu: bool)
signal connection_open_requested(transition_id: StringName)
signal selected_connection_delete_requested
signal connection_selection_cleared
signal pending_connection_canceled
signal state_open_requested(node_name: StringName)
signal state_clicked(node_name: StringName)
signal empty_clicked
signal context_requested(node_name: StringName, position: Vector2)

var _wire_layer: GraphCanvasLayer
var _overlay_layer: GraphCanvasLayer
var _hover_hint: Label
var _node_meta: Dictionary = {}
var _transition_entries: Array[Dictionary] = []
var _routes_canvas: Array[Dictionary] = []
var _selected_connection: Dictionary = {}
var _hovered_route_index: int = -1
var _hover_fade: float = 0.0
var _hovered_node: StringName = &""
var _hovered_anchor: Dictionary = {}
var _dragging_connection: bool = false
var _pending_connection: bool = false
var _drag_source_node: StringName = &""
var _drag_preferred_side: int = -1
var _drag_target_node: StringName = &""
var _pointer_pos: Vector2 = Vector2.ZERO
var _consume_left_release: bool = false
var _reclick_candidate_node: StringName = &""
var _reclick_press_pos: Vector2 = Vector2.ZERO
var _layout_signature: int = 0
var _routes_dirty: bool = true
var _legacy_upgraded: bool = false
var _applied_revision: int = 0
var _runtime_debug: Dictionary = {}
var _debug_anim_time: float = 0.0
var _debug_snapshot_local_msec: int = 0
var _hud_controls: Array[Control] = []
var _overlay_exclusions: Array[Control] = []


func _init() -> void:
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	right_disconnects = false
	set_process_input(true)
	set_process(true)


func _ready() -> void:
	ensure_layers()
	if not scroll_offset_changed.is_connected(_on_view_changed):
		scroll_offset_changed.connect(_on_view_changed)
	if not resized.is_connected(_mark_routes_dirty):
		resized.connect(_mark_routes_dirty)
	if not mouse_exited.is_connected(_on_mouse_exited):
		mouse_exited.connect(_on_mouse_exited)
	if not visibility_changed.is_connected(_on_visibility_changed):
		visibility_changed.connect(_on_visibility_changed)


func ensure_layers() -> void:
	set_process_input(true)
	set_process(true)
	if not is_instance_valid(_wire_layer):
		var existing_wire := get_node_or_null("FsmWireLayer")
		if existing_wire != null:
			remove_child(existing_wire)
			existing_wire.queue_free()
		_wire_layer = GraphCanvasLayer.new()
		_wire_layer.name = "FsmWireLayer"
		_wire_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_wire_layer.draw_callback = _draw_wires
		add_child(_wire_layer)
		_wire_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if not is_instance_valid(_overlay_layer):
		var existing_overlay := get_node_or_null("FsmOverlayLayer")
		if existing_overlay != null:
			remove_child(existing_overlay)
			existing_overlay.queue_free()
		_overlay_layer = GraphCanvasLayer.new()
		_overlay_layer.name = "FsmOverlayLayer"
		_overlay_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_overlay_layer.draw_callback = _draw_overlay
		add_child(_overlay_layer)
		_overlay_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if not is_instance_valid(_hover_hint):
		_hover_hint = Label.new()
		_hover_hint.name = "TransitionHoverHint"
		_hover_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_hover_hint.add_theme_font_size_override("font_size", 12)
		_hover_hint.add_theme_color_override("font_color", WorkspaceTheme.TEXT)
		_hover_hint.add_theme_stylebox_override("normal", WorkspaceTheme.elevated_popup_surface(WorkspaceTheme.SURFACE_ELEVATED, WorkspaceTheme.BORDER_STRONG, WorkspaceTheme.RADIUS_SM, Vector2(9, 5)))
		_hover_hint.hide()
		_overlay_layer.add_child(_hover_hint)
	_sync_layer_order()
	if _applied_revision != GRAPH_REVISION:
		_applied_revision = GRAPH_REVISION
		if not _transition_entries.is_empty():
			refresh_cards()
	if not _legacy_upgraded:
		_legacy_upgraded = true
		if not get_connection_list().is_empty():
			clear_connections()
			var ancestor: Node = get_parent()
			while ancestor != null:
				if ancestor.is_in_group("projectx_fsm_editor") and ancestor.has_method("refresh"):
					ancestor.call_deferred("refresh")
					break
				ancestor = ancestor.get_parent()


func _sync_layer_order() -> void:
	if is_instance_valid(_wire_layer) and _wire_layer.get_parent() == self and _wire_layer.get_index() != 0:
		move_child(_wire_layer, 0)
	if is_instance_valid(_overlay_layer) and _overlay_layer.get_parent() == self:
		var last := get_child_count() - 1
		if _overlay_layer.get_index() != last:
			move_child(_overlay_layer, last)


func clear_transitions() -> void:
	ensure_layers()
	clear_connections()
	_node_meta.clear()
	_transition_entries.clear()
	_routes_canvas.clear()
	_hovered_route_index = -1
	_hovered_anchor.clear()
	_hovered_node = &""
	if _dragging_connection or _pending_connection:
		_end_connection_interaction(false)
	_mark_routes_dirty()


func set_node_metadata(node_name: StringName, accepts_incoming: bool, category: String = "state") -> void:
	_node_meta[node_name] = {
		"accepts_incoming": accepts_incoming,
		"category": category,
	}
	_mark_routes_dirty()


func set_transitions(entries: Array[Dictionary]) -> void:
	ensure_layers()
	var font := _graph_font()
	_transition_entries.clear()
	for entry in entries:
		var item: Dictionary = entry.duplicate()
		var edge: Resource = item.get("edge") as Resource
		var card := CardFormatter.build_card(edge, font)
		item["card"] = card
		item["card_size"] = card.size
		_transition_entries.append(item)
	_hovered_route_index = -1
	_sync_layer_order()
	_mark_routes_dirty()


func refresh_cards() -> void:
	var font := _graph_font()
	for item in _transition_entries:
		var edge: Resource = item.get("edge") as Resource
		var card := CardFormatter.build_card(edge, font)
		item["card"] = card
		item["card_size"] = card.size
	_mark_routes_dirty()


func _graph_font() -> Font:
	var f := get_theme_default_font()
	return f if f != null else ThemeDB.fallback_font


func start_connection_from(node_name: StringName, preferred_side: int = -1) -> void:
	ensure_layers()
	var node := get_node_or_null(NodePath(String(node_name))) as GraphNode
	if node == null:
		return
	_dragging_connection = false
	_pending_connection = true
	_drag_source_node = node_name
	_drag_preferred_side = preferred_side
	_pointer_pos = get_local_mouse_position()
	_drag_target_node = _node_body_at_point(_pointer_pos)
	grab_focus()
	_update_hover_feedback()
	_request_redraw()


func cancel_pending_connection() -> void:
	if _dragging_connection or _pending_connection:
		_end_connection_interaction(true)


func select_connection(connection: Dictionary) -> void:
	clear_connection_selection(false)
	if connection.is_empty():
		return
	var target_edge: Resource = connection.get("edge") as Resource
	var matched := false
	for entry in _transition_entries:
		if target_edge != null and entry.get("edge") == target_edge:
			matched = true
			break
		if target_edge == null and entry.get("from_node") == connection.get("from_node") and entry.get("to_node") == connection.get("to_node"):
			matched = true
			break
	if not matched and not is_node_connected(connection.get("from_node", &""), connection.get("from_port", 0), connection.get("to_node", &""), connection.get("to_port", 0)):
		return
	_selected_connection = connection.duplicate()
	for node in get_children():
		if node is GraphNode:
			node.selected = false
	grab_focus()
	_request_redraw()


func clear_connection_selection(notify: bool = true) -> void:
	var had_selection := not _selected_connection.is_empty()
	_selected_connection.clear()
	_request_redraw()
	if notify and had_selection:
		connection_selection_cleared.emit()


func set_runtime_debug(data: Dictionary) -> void:
	if data.is_empty() or not bool(data.get("active", false)):
		clear_runtime_debug()
		return
	_runtime_debug = data.duplicate(true)
	_debug_snapshot_local_msec = Time.get_ticks_msec()
	_request_redraw()


func clear_runtime_debug() -> void:
	if _runtime_debug.is_empty(): return
	_runtime_debug.clear()
	_request_redraw()


func focus_node(node_name: StringName) -> void:
	var gn := get_node_or_null(NodePath(String(node_name))) as GraphNode
	if gn == null: return
	var center_graph := gn.position_offset + gn.size * 0.5
	scroll_offset = center_graph * zoom - size * 0.5
	_mark_routes_dirty()


func register_hud_control(control: Control) -> void:
	ensure_layers()
	if not is_instance_valid(control): return
	if control.get_parent() != _overlay_layer:
		if control.get_parent() != null:
			control.get_parent().remove_child(control)
		_overlay_layer.add_child(control)
	if not _hud_controls is Array:
		_hud_controls = []
	if not _hud_controls.has(control):
		_hud_controls.append(control)


func register_overlay_exclusion(control: Control) -> void:
	if not is_instance_valid(control):
		return
	if not _overlay_exclusions is Array:
		_overlay_exclusions = []
	if not _overlay_exclusions.has(control):
		_overlay_exclusions.append(control)


func unregister_overlay_exclusion(control: Control) -> void:
	if _overlay_exclusions is Array:
		_overlay_exclusions.erase(control)


func _has_visible_overlay_exclusion() -> bool:
	if _overlay_exclusions is Array:
		for ctrl in _overlay_exclusions:
			if is_instance_valid(ctrl) and ctrl.is_visible_in_tree():
				return true
	return false


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	ensure_layers()
	_sync_layer_order()
	var sig := _compute_layout_signature()
	var needs_redraw := false
	if _routes_dirty or sig != _layout_signature:
		_layout_signature = sig
		_routes_dirty = false
		_rebuild_routes()
		_update_hover_feedback()
		needs_redraw = true
	if _hovered_route_index >= 0 and _hover_fade < 1.0:
		_hover_fade = minf(1.0, _hover_fade + delta / 0.12)
		needs_redraw = true
	if _runtime_debug is Dictionary and bool(_runtime_debug.get("active", false)):
		if not bool(_runtime_debug.get("paused", false)):
			_debug_anim_time = (_debug_anim_time if _debug_anim_time is float else 0.0) + delta
		needs_redraw = true
	if needs_redraw:
		_request_redraw()


func _compute_layout_signature() -> int:
	var h: int = hash(scroll_offset)
	h = hash(Vector3(zoom, size.x, size.y)) ^ (h * 16777619)
	for child in get_children():
		if child is GraphNode and child.is_visible_in_tree():
			h = hash(Rect2(child.position, child.size)) ^ (h * 16777619)
	return h


func _on_view_changed(_offset: Vector2) -> void:
	_mark_routes_dirty()


func _mark_routes_dirty() -> void:
	_routes_dirty = true
	_request_redraw()


func _request_redraw() -> void:
	if is_instance_valid(_wire_layer):
		_wire_layer.queue_redraw()
	if is_instance_valid(_overlay_layer):
		_overlay_layer.queue_redraw()


func _on_mouse_exited() -> void:
	if _dragging_connection or _pending_connection:
		return
	var changed := not _hovered_node.is_empty() or not _hovered_anchor.is_empty() or _hovered_route_index >= 0
	_hovered_node = &""
	_hovered_anchor.clear()
	_hovered_route_index = -1
	_hover_fade = 0.0
	mouse_default_cursor_shape = Control.CURSOR_ARROW
	if is_instance_valid(_hover_hint):
		_hover_hint.hide()
	if changed:
		_request_redraw()


func _on_visibility_changed() -> void:
	if not is_visible_in_tree():
		if _dragging_connection or _pending_connection:
			_end_connection_interaction(false)
		_on_mouse_exited()


func _rebuild_routes() -> void:
	var nodes_graph: Dictionary = {}
	var z := maxf(zoom, 0.01)
	for child in get_children():
		if child is GraphNode and child.is_visible_in_tree():
			nodes_graph[child.name] = Rect2((child.position + scroll_offset) / z, child.size)
	var graph_routes := Router.build_routes(nodes_graph, _transition_entries)
	_routes_canvas.clear()
	for route in graph_routes:
		_routes_canvas.append(_route_to_canvas(route))
	if _hovered_route_index >= _routes_canvas.size():
		_hovered_route_index = -1


func _route_to_canvas(route: Dictionary) -> Dictionary:
	var out := route.duplicate()
	out["p_start"] = _graph_to_canvas(route.p_start)
	out["cp1"] = _graph_to_canvas(route.cp1)
	out["cp2"] = _graph_to_canvas(route.cp2)
	out["p_end"] = _graph_to_canvas(route.p_end)
	out["mid_point"] = _graph_to_canvas(route.mid_point)
	out["arc_length"] = float(route.arc_length) * zoom
	if route.has("card_center"):
		var cc: Vector2 = _graph_to_canvas(route.card_center)
		var cs: Vector2 = Vector2(route.card_size) * zoom
		out["card_center_canvas"] = cc
		out["card_rect_canvas"] = Rect2(cc - cs * 0.5, cs)
	var src_pts: PackedVector2Array = route.points
	var dst_pts := PackedVector2Array()
	dst_pts.resize(src_pts.size())
	for i in range(src_pts.size()):
		dst_pts[i] = _graph_to_canvas(src_pts[i])
	out["points"] = dst_pts
	return out


func _graph_to_canvas(pt: Vector2) -> Vector2:
	return pt * zoom - scroll_offset


func _canvas_to_graph(pt: Vector2) -> Vector2:
	return (pt + scroll_offset) / maxf(zoom, 0.01)


func _unselected_card_alpha() -> float:
	return clampf((zoom - CARD_FADE_MIN_ZOOM) / (CARD_FADE_FULL_ZOOM - CARD_FADE_MIN_ZOOM), 0.0, 1.0)


func _effective_card_rect_canvas(route: Dictionary, emphasized: bool) -> Rect2:
	if not route.has("card_center_canvas"):
		return Rect2()
	if not emphasized:
		return route.card_rect_canvas
	# Keep hovered/selected cards readable even when zoomed far out (<0.72x).
	var eff_scale := maxf(zoom, 0.72)
	var cs := Vector2(route.card_size) * eff_scale
	var cc: Vector2 = route.card_center_canvas
	return Rect2(cc - cs * 0.5, cs)


func _is_route_selected(route: Dictionary) -> bool:
	if _selected_connection.is_empty():
		return false
	var sel_edge: Resource = _selected_connection.get("edge") as Resource
	if sel_edge != null:
		return route.get("edge") == sel_edge
	return route.get("from_node") == _selected_connection.get("from_node") and route.get("to_node") == _selected_connection.get("to_node")


func _is_route_debug_available(route: Dictionary) -> bool:
	if not (_runtime_debug is Dictionary and bool(_runtime_debug.get("active", false))):
		return false
	var available: Dictionary = _runtime_debug.get("available_transitions", {})
	return available.has(String(_route_transition_id(route)))


func _route_debug_triggered_weight(route: Dictionary) -> float:
	if not (_runtime_debug is Dictionary and bool(_runtime_debug.get("active", false))):
		return 0.0
	var last_route: Dictionary = _runtime_debug.get("last_transition_route", {})
	if not last_route.has(String(_route_transition_id(route))):
		return 0.0
	var snap_time := int(_runtime_debug.get("snapshot_time_msec", 0))
	var trig_time := int(_runtime_debug.get("last_transition_msec", 0))
	if trig_time <= 0 or snap_time <= 0:
		return 0.0
	var local_dt := 0.0 if bool(_runtime_debug.get("paused", false)) else float(maxi(0, Time.get_ticks_msec() - _debug_snapshot_local_msec)) / 1000.0
	var age := float(maxi(0, snap_time - trig_time)) / 1000.0 + local_dt
	return clampf(1.0 - age / 0.85, 0.0, 1.0)


func _draw_wires(canvas: Control) -> void:
	canvas.draw_texture_rect(WorkspaceTheme.vignette_texture(), Rect2(Vector2.ZERO, canvas.size), false)
	var debug_active := _runtime_debug is Dictionary and bool(_runtime_debug.get("active", false))
	var outgoing_map: Dictionary = _runtime_debug.get("outgoing_transitions", {}) if debug_active else {}
	# Pass 1: unselected & unhovered curve strokes
	for i in range(_routes_canvas.size()):
		var route: Dictionary = _routes_canvas[i]
		if _is_route_selected(route) or i == _hovered_route_index:
			continue
		if _is_route_debug_available(route) or _route_debug_triggered_weight(route) > 0.02:
			continue
		var paused: bool = bool(route.get("paused", false))
		var category: String = String(route.get("category", "state"))
		var base_color: Color = PAUSED_WIRE_COLOR if paused else WorkspaceTheme.WIRE
		var head_color: Color = PAUSED_WIRE_COLOR if paused else CATEGORY_WIRE_COLORS.get(category, CATEGORY_WIRE_COLORS.state)
		if debug_active:
			var is_outgoing := outgoing_map.has(String(_route_transition_id(route)))
			var alpha_scale := 0.85 if is_outgoing else 0.45
			base_color.a *= alpha_scale
			head_color.a *= alpha_scale
		_draw_single_route(canvas, route, base_color, head_color, Color(0, 0, 0, 0), 2.1, paused)

	# Pass 2: unselected & unhovered condition cards (fade smoothly below 0.45x zoom)
	var card_alpha := _unselected_card_alpha()
	if card_alpha > 0.02:
		var font := _graph_font()
		for i in range(_routes_canvas.size()):
			var route: Dictionary = _routes_canvas[i]
			if _is_route_selected(route) or i == _hovered_route_index:
				continue
			if _is_route_debug_available(route) or _route_debug_triggered_weight(route) > 0.02:
				continue
			if not route.has("card"):
				continue
			var paused: bool = bool(route.get("paused", false))
			var category: String = String(route.get("category", "state"))
			var accent: Color = PAUSED_WIRE_COLOR if paused else CATEGORY_WIRE_COLORS.get(category, CATEGORY_WIRE_COLORS.state)
			var eff_alpha := card_alpha * (0.65 if debug_active else 1.0)
			_draw_condition_card(canvas, font, route, accent, eff_alpha, false, false, false)


func _draw_overlay(canvas: Control) -> void:
	var font := _graph_font()
	var debug_active := _runtime_debug is Dictionary and bool(_runtime_debug.get("active", false))

	# 0. Runtime debug highlights: active state node, progress bar, available transitions, triggered flash
	if debug_active:
		_draw_debug_active_state(canvas, font)
		var card_alpha := maxf(_unselected_card_alpha(), 0.88)
		for i in range(_routes_canvas.size()):
			var route: Dictionary = _routes_canvas[i]
			if _is_route_selected(route) or i == _hovered_route_index:
				continue
			var trig_w := _route_debug_triggered_weight(route)
			var avail := _is_route_debug_available(route)
			if not avail and trig_w <= 0.02:
				continue
			if trig_w > 0.02 and not avail:
				var col := DEBUG_TRIGGERED_COLOR
				col.a = trig_w
				var glow := DEBUG_TRIGGERED_GLOW
				glow.a *= trig_w
				var dash_off := fposmod(_debug_anim_time * 36.0, 14.0 * clampf(zoom, 0.58, 1.55))
				_draw_single_route(canvas, route, col, col, glow, 2.5, true, dash_off)
				if route.has("card"):
					_draw_condition_card(canvas, font, route, col, card_alpha, false, false, true)
			else:
				var wire_col := DEBUG_ACTIVE_COLOR
				wire_col.a = 0.82
				var glow_col := DEBUG_ACTIVE_GLOW
				_draw_single_route(canvas, route, wire_col, wire_col, glow_col, 2.5, false)
				_draw_route_flow_pulses(canvas, route, DEBUG_ACTIVE_COLOR)
				if route.has("card"):
					_draw_condition_card(canvas, font, route, DEBUG_ACTIVE_COLOR, card_alpha, false, false, true)

	# 1. Hovered wire + card lifted to top layer
	for i in range(_routes_canvas.size()):
		if i == _hovered_route_index and not _is_route_selected(_routes_canvas[i]):
			var h_route: Dictionary = _routes_canvas[i]
			var h_cat: String = String(h_route.get("category", "state"))
			var h_paused: bool = bool(h_route.get("paused", false))
			var h_avail := _is_route_debug_available(h_route)
			var h_wire := WorkspaceTheme.WIRE.lerp(HOVER_WIRE_COLOR, _hover_fade)
			var h_head: Color = DEBUG_ACTIVE_COLOR if h_avail else (PAUSED_WIRE_COLOR if h_paused else CATEGORY_WIRE_COLORS.get(h_cat, CATEGORY_WIRE_COLORS.state))
			var h_glow := Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.20 * _hover_fade)
			_draw_single_route(canvas, h_route, h_wire, h_head, h_glow, lerpf(2.1, 2.5, _hover_fade), false)
			if h_avail:
				_draw_route_flow_pulses(canvas, h_route, DEBUG_ACTIVE_COLOR)
			if h_route.has("card"):
				_draw_condition_card(canvas, font, h_route, h_head, 1.0, true, false, h_avail)

	# 2. Selected wire + card lifted to topmost layer
	for i in range(_routes_canvas.size()):
		if _is_route_selected(_routes_canvas[i]):
			var s_route: Dictionary = _routes_canvas[i]
			_draw_single_route(canvas, s_route, SELECTED_WIRE_COLOR, SELECTED_WIRE_COLOR, WorkspaceTheme.ACCENT_SOFT, 2.5, false)
			if _is_route_debug_available(s_route):
				_draw_route_flow_pulses(canvas, s_route, DEBUG_ACTIVE_COLOR)
			if s_route.has("card"):
				_draw_condition_card(canvas, font, s_route, SELECTED_WIRE_COLOR, 1.0, false, true, false)

	# 3. Target card highlight & live preview during connection drag / pending connection
	if (_dragging_connection or _pending_connection) and not _drag_source_node.is_empty():
		var in_scale := clampf(zoom, 0.7, 1.3)
		var dim_style := StyleBoxFlat.new()
		dim_style.bg_color = Color(WorkspaceTheme.BG.r, WorkspaceTheme.BG.g, WorkspaceTheme.BG.b, 0.55)
		dim_style.set_corner_radius_all(roundi(float(WorkspaceTheme.NODE_RADIUS) * clampf(zoom, 0.65, 1.4)))
		var ci := canvas.get_canvas_item()
		for child in get_children():
			if child is GraphNode and child.is_visible_in_tree() and child.name != _drag_source_node:
				var c_rect := _node_canvas_rect(child)
				if _node_accepts_incoming(child.name):
					for in_side in Router.IN_SIDES:
						var in_pt := Router.side_center(c_rect, in_side)
						canvas.draw_circle(in_pt, 7.0 * in_scale, WorkspaceTheme.ACCENT_SOFT)
						canvas.draw_circle(in_pt, 4.2 * in_scale, WorkspaceTheme.BG)
						canvas.draw_arc(in_pt, 4.2 * in_scale, 0.0, TAU, 20, WorkspaceTheme.ACCENT, 1.8, true)
				else:
					dim_style.draw(ci, c_rect)
		if not _drag_target_node.is_empty():
			var target_gn := get_node_or_null(NodePath(String(_drag_target_node))) as GraphNode
			if target_gn != null and target_gn.is_visible_in_tree():
				var accepts := _node_accepts_incoming(_drag_target_node)
				var highlight_col := SELECTED_WIRE_COLOR if accepts else INVALID_PREVIEW_COLOR
				var t_rect := _node_canvas_rect(target_gn)
				_draw_rounded_outline(canvas, t_rect.grow(3.0), float(WorkspaceTheme.NODE_RADIUS) * clampf(zoom, 0.65, 1.4) + 2.0, highlight_col, 2.2)
		_draw_connection_preview(canvas)
		return

	# 4. Left / Right outgoing anchor handles on the hovered state card
	if not _hovered_node.is_empty():
		var gn := get_node_or_null(NodePath(String(_hovered_node))) as GraphNode
		if gn != null and gn.is_visible_in_tree():
			var rect := _node_canvas_rect(gn)
			var ui_scale := clampf(zoom, 0.7, 1.3)
			for side in Router.OUT_SIDES:
				var center := Router.side_center(rect, side)
				var is_active: bool = _hovered_anchor.get("node") == _hovered_node and int(_hovered_anchor.get("side", -1)) == side
				if is_active:
					canvas.draw_circle(center, 10.0 * ui_scale, WorkspaceTheme.ACCENT_SOFT)
					canvas.draw_circle(center, 6.0 * ui_scale, WorkspaceTheme.ACCENT)
					canvas.draw_arc(center, 6.0 * ui_scale, 0.0, TAU, 24, Color.WHITE, 1.6, true)
				else:
					canvas.draw_circle(center, 4.6 * ui_scale, WorkspaceTheme.BG)
					canvas.draw_arc(center, 4.6 * ui_scale, 0.0, TAU, 20, WorkspaceTheme.ACCENT, 1.7, true)


func _draw_debug_active_state(canvas: Control, font: Font) -> void:
	var node_name: StringName = StringName(_runtime_debug.get("current_node_name", ""))
	if node_name.is_empty():
		return
	var gn := get_node_or_null(NodePath(String(node_name))) as GraphNode
	if gn == null or not gn.is_visible_in_tree():
		return
	var rect := _node_canvas_rect(gn)
	var paused := bool(_runtime_debug.get("paused", false))
	var accent := DEBUG_PAUSED_COLOR if paused else DEBUG_ACTIVE_COLOR
	var pulse := 0.5 + 0.5 * sin(_debug_anim_time * 4.5)
	var s := clampf(zoom, 0.55, 1.45)
	var radius := float(WorkspaceTheme.NODE_RADIUS) * s
	var ci := canvas.get_canvas_item()

	# Soft breathing outer glow around the active state card
	var glow_box := StyleBoxFlat.new()
	glow_box.bg_color = Color(accent.r, accent.g, accent.b, lerpf(0.10, 0.22, pulse))
	glow_box.set_corner_radius_all(roundi(radius + 4.0 * s))
	glow_box.draw(ci, rect.grow(5.5 * s))

	# Crisp active border
	_draw_rounded_outline(canvas, rect.grow(1.5 * s), radius + 1.5 * s, accent, maxf(2.0, 2.4 * s))

	# Top-right live status badge
	var badge_text := "⏸ 暂停" if paused else "▶ 播放中"
	var badge_font_sz := maxi(9, roundi(11.0 * s))
	var badge_ts := font.get_string_size(badge_text, HORIZONTAL_ALIGNMENT_LEFT, -1, badge_font_sz)
	var badge_pad := Vector2(7.0 * s, 2.5 * s)
	var badge_size := Vector2(badge_ts.x + badge_pad.x * 2.0, maxf(badge_ts.y, font.get_height(badge_font_sz)) + badge_pad.y * 2.0)
	var badge_rect := Rect2(Vector2(rect.end.x - badge_size.x - 4.0 * s, rect.position.y - badge_size.y * 0.65), badge_size)
	var badge_box := StyleBoxFlat.new()
	badge_box.bg_color = WorkspaceTheme.SURFACE
	badge_box.border_color = accent
	badge_box.set_border_width_all(1)
	badge_box.set_corner_radius_all(clampi(roundi(4.0 * s), 3, 6))
	badge_box.draw(ci, badge_rect)
	canvas.draw_string(
		font,
		Vector2(badge_rect.position.x + badge_pad.x, badge_rect.position.y + (badge_size.y - font.get_height(badge_font_sz)) * 0.5 + font.get_ascent(badge_font_sz)),
		badge_text,
		HORIZONTAL_ALIGNMENT_LEFT,
		-1,
		badge_font_sz,
		accent.lightened(0.25)
	)

	# Action playback progress bar cleanly docked below the active node
	var action: Dictionary = _runtime_debug.get("action", {})
	var has_action := bool(action.get("has_action", false))
	var bar_h := maxf(18.0, 22.0 * s)
	var bar_w := maxf(rect.size.x, 148.0 * s)
	var bar_rect := Rect2(Vector2(rect.position.x + (rect.size.x - bar_w) * 0.5, rect.end.y + 6.0 * s), Vector2(bar_w, bar_h))
	var track_box := StyleBoxFlat.new()
	track_box.bg_color = Color(WorkspaceTheme.BG_DEEP.r, WorkspaceTheme.BG_DEEP.g, WorkspaceTheme.BG_DEEP.b, 0.95)
	track_box.border_color = Color(accent.r, accent.g, accent.b, 0.78)
	track_box.set_border_width_all(1)
	track_box.set_corner_radius_all(clampi(roundi(4.0 * s), 3, 6))
	track_box.draw(ci, bar_rect)

	var progress := clampf(float(action.get("progress", 0.0)), 0.0, 1.0) if has_action else 1.0
	var inner_pad := 2.0 * s
	var inner_w := maxf(0.0, (bar_rect.size.x - inner_pad * 2.0) * progress)
	if inner_w > 1.0:
		var fill_rect := Rect2(bar_rect.position + Vector2(inner_pad, inner_pad), Vector2(inner_w, maxf(2.0, bar_rect.size.y - inner_pad * 2.0)))
		var fill_box := StyleBoxFlat.new()
		fill_box.bg_color = Color(accent.r, accent.g, accent.b, 0.42 if has_action else 0.18)
		fill_box.set_corner_radius_all(maxi(2, roundi(4.0 * s)))
		fill_box.draw(ci, fill_rect)

	var info_text := ""
	if has_action:
		var frame_val := float(action.get("frame", 0.0))
		var total_frames := int(action.get("total_frames", 0))
		var pct := roundi(progress * 100.0)
		var suffix := ""
		if bool(action.get("completed", false)):
			suffix = " · 完成"
		elif bool(action.get("looping", false)):
			suffix = " · #%d" % (int(action.get("iteration", 0)) + 1)
		info_text = "%.1f / %d 帧 (%d%%)%s" % [frame_val, total_frames, pct, suffix]
	else:
		info_text = "驻留 %.2fs" % float(_runtime_debug.get("state_elapsed", 0.0))

	var info_font_sz := maxi(9, roundi(11.0 * s))
	var info_ts := font.get_string_size(info_text, HORIZONTAL_ALIGNMENT_LEFT, -1, info_font_sz)
	var text_x := bar_rect.position.x + maxf(6.0 * s, (bar_rect.size.x - info_ts.x) * 0.5)
	var text_y := bar_rect.position.y + (bar_rect.size.y - font.get_height(info_font_sz)) * 0.5 + font.get_ascent(info_font_sz)
	canvas.draw_string(font, Vector2(text_x, text_y), info_text, HORIZONTAL_ALIGNMENT_LEFT, bar_rect.size.x - 8.0 * s, info_font_sz, WorkspaceTheme.TEXT)


func _draw_route_flow_pulses(canvas: Control, route: Dictionary, color: Color) -> void:
	var points: PackedVector2Array = route.get("points", PackedVector2Array())
	if points.size() < 2:
		return
	var s := clampf(zoom, 0.58, 1.55)
	var pulse_count := 2
	for p in range(pulse_count):
		var t := fposmod(_debug_anim_time * 0.72 + float(p) / float(pulse_count), 1.0)
		var pt := _sample_polyline(points, t)
		canvas.draw_circle(pt, 5.4 * s, Color(color.r, color.g, color.b, 0.28))
		canvas.draw_circle(pt, 2.8 * s, color.lightened(0.35))


func _sample_polyline(points: PackedVector2Array, t: float) -> Vector2:
	if points.is_empty():
		return Vector2.ZERO
	if points.size() == 1:
		return points[0]
	var total := 0.0
	for i in range(points.size() - 1):
		total += points[i].distance_to(points[i + 1])
	if total <= 0.001:
		return points[0]
	var target := clampf(t, 0.0, 1.0) * total
	var acc := 0.0
	for i in range(points.size() - 1):
		var seg := points[i].distance_to(points[i + 1])
		if acc + seg >= target and seg > 0.0001:
			return points[i].lerp(points[i + 1], (target - acc) / seg)
		acc += seg
	return points[points.size() - 1]


func _draw_condition_card(
	canvas: Control,
	font: Font,
	route: Dictionary,
	accent: Color,
	alpha: float,
	is_hovered: bool,
	is_selected: bool,
	is_debug: bool = false
) -> void:
	var card: Dictionary = route.card
	var emphasized := is_hovered or is_selected
	var scale_factor := maxf(zoom, 0.72) if emphasized else zoom
	var rect := _effective_card_rect_canvas(route, emphasized)
	# Cull cards completely outside visible viewport
	if not Rect2(Vector2.ZERO, size).grow(8.0).intersects(rect):
		return

	var radius := clampi(roundi(float(WorkspaceTheme.RADIUS_SM) * scale_factor), 2, 8)
	var ci := canvas.get_canvas_item()

	# Subtle shadow / glow
	var shadow_box := StyleBoxFlat.new()
	shadow_box.bg_color = Color(0.0, 0.0, 0.0, 0.50 * alpha)
	shadow_box.set_corner_radius_all(radius)
	shadow_box.draw(ci, Rect2(rect.position + Vector2(0.0, 1.0 * scale_factor), rect.size))
	if is_selected:
		var glow_box := StyleBoxFlat.new()
		glow_box.bg_color = Color(WorkspaceTheme.ACCENT_SOFT.r, WorkspaceTheme.ACCENT_SOFT.g, WorkspaceTheme.ACCENT_SOFT.b, WorkspaceTheme.ACCENT_SOFT.a * alpha)
		glow_box.set_corner_radius_all(radius + 2)
		glow_box.draw(ci, rect.grow(2.5 * clampf(scale_factor, 0.7, 1.3)))

	var paused: bool = bool(card.get("paused", false))
	var panel := StyleBoxFlat.new()
	panel.bg_color = Color(WorkspaceTheme.CARD_BG.r, WorkspaceTheme.CARD_BG.g, WorkspaceTheme.CARD_BG.b, 0.98 * alpha)
	if is_selected:
		panel.border_color = WorkspaceTheme.ACCENT
		panel.set_border_width_all(maxi(1, roundi(1.5 * clampf(scale_factor, 0.75, 1.3))))
	elif is_hovered:
		panel.border_color = WorkspaceTheme.BORDER_STRONG
		panel.set_border_width_all(1)
	elif is_debug:
		panel.border_color = Color(WorkspaceTheme.SUCCESS.r, WorkspaceTheme.SUCCESS.g, WorkspaceTheme.SUCCESS.b, alpha)
		panel.set_border_width_all(1)
	else:
		panel.border_color = Color(WorkspaceTheme.CASING.r, WorkspaceTheme.CASING.g, WorkspaceTheme.CASING.b, 0.95 * alpha)
		panel.set_border_width_all(1)
	panel.set_corner_radius_all(radius)
	panel.draw(ci, rect)

	# 1px top inner highlight
	var hi_col := WorkspaceTheme.INNER_HIGHLIGHT
	hi_col.a *= alpha
	if rect.size.x > 6.0:
		canvas.draw_line(
			Vector2(rect.position.x + 2.0, rect.position.y + 1.5),
			Vector2(rect.end.x - 2.0, rect.position.y + 1.5),
			hi_col,
			1.0
		)

	var pad_x := CardFormatter.PAD_X * scale_factor
	var pad_y := CardFormatter.PAD_Y * scale_factor
	var cursor_y := rect.position.y + pad_y
	var has_header: bool = bool(card.get("has_header", false))
	var header_font_sz := maxi(7, roundi(float(CardFormatter.HEADER_FONT_SIZE) * scale_factor))
	var row_font_sz := maxi(8, roundi(float(CardFormatter.ROW_FONT_SIZE) * scale_factor))
	var badge_font_sz := maxi(7, roundi(float(CardFormatter.BADGE_FONT_SIZE) * scale_factor))

	if has_header:
		var header_left: String = String(card.get("header_left", ""))
		var header_right: String = String(card.get("header_right", ""))
		var header_h := float(card.get("header_height", 15.0)) * scale_factor
		var header_ascent := font.get_ascent(header_font_sz)
		var h_col := WorkspaceTheme.ACCENT_GLOW
		if header_left.begins_with("任一"):
			h_col = WorkspaceTheme.WARNING
		elif header_left.begins_with("非"):
			h_col = WorkspaceTheme.DANGER
		h_col.a = alpha
		canvas.draw_string(
			font,
			Vector2(rect.position.x + pad_x, cursor_y + header_ascent),
			header_left,
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			header_font_sz,
			h_col
		)
		if not header_right.is_empty():
			_draw_priority_badge(canvas, font, header_right, badge_font_sz, rect.end.x - pad_x, cursor_y + header_h * 0.5, scale_factor, alpha)
		cursor_y += header_h + (CardFormatter.HEADER_DIVIDER_GAP * 0.5) * scale_factor
		canvas.draw_line(
			Vector2(rect.position.x + pad_x, cursor_y),
			Vector2(rect.end.x - pad_x, cursor_y),
			Color(WorkspaceTheme.BORDER_STRONG.r, WorkspaceTheme.BORDER_STRONG.g, WorkspaceTheme.BORDER_STRONG.b, 0.45 * alpha),
			1.0
		)
		cursor_y += (CardFormatter.HEADER_DIVIDER_GAP * 0.5) * scale_factor

	var rows: Array = card.get("rows", [])
	var row_h := float(card.get("row_height", 16.0)) * scale_factor
	var row_ascent := font.get_ascent(row_font_sz)
	var inline_badge: String = String(card.get("inline_badge", ""))
	for i in range(rows.size()):
		var row: Dictionary = rows[i]
		var indent_px := float(int(row.get("indent", 0))) * CardFormatter.INDENT_STEP * scale_factor
		var text: String = String(row.get("display_text", row.get("text", "")))
		var row_col := WorkspaceTheme.TEXT
		if paused:
			row_col = WorkspaceTheme.MUTED
		elif bool(row.get("is_group", false)):
			row_col = WorkspaceTheme.TEXT_SECONDARY
		row_col.a = alpha
		canvas.draw_string(
			font,
			Vector2(rect.position.x + pad_x + indent_px, cursor_y + row_ascent),
			text,
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			row_font_sz,
			row_col
		)
		if i == 0 and not has_header and not inline_badge.is_empty():
			_draw_priority_badge(canvas, font, inline_badge, badge_font_sz, rect.end.x - pad_x, cursor_y + row_h * 0.5, scale_factor, alpha)
		cursor_y += row_h + CardFormatter.ROW_GAP * scale_factor


func _draw_priority_badge(
	canvas: Control,
	font: Font,
	text: String,
	font_size: int,
	right_x: float,
	center_y: float,
	scale_factor: float,
	alpha: float
) -> void:
	var t_size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var b_pad_x := CardFormatter.BADGE_PAD_X * scale_factor
	var bw := t_size.x + b_pad_x * 2.0
	var bh := maxf(t_size.y, font.get_height(font_size)) + 2.0 * scale_factor
	var brect := Rect2(Vector2(right_x - bw, center_y - bh * 0.5), Vector2(bw, bh))
	var bstyle := StyleBoxFlat.new()
	bstyle.bg_color = Color(WorkspaceTheme.AMBER.r, WorkspaceTheme.AMBER.g, WorkspaceTheme.AMBER.b, 0.16 * alpha)
	bstyle.border_color = Color(WorkspaceTheme.AMBER.r, WorkspaceTheme.AMBER.g, WorkspaceTheme.AMBER.b, 0.45 * alpha)
	bstyle.set_border_width_all(1)
	bstyle.set_corner_radius_all(maxi(2, roundi(4.0 * scale_factor)))
	bstyle.draw(canvas.get_canvas_item(), brect)
	var bcol := WorkspaceTheme.AMBER.lightened(0.22)
	bcol.a = alpha
	canvas.draw_string(
		font,
		Vector2(brect.position.x + b_pad_x, brect.position.y + (bh - font.get_height(font_size)) * 0.5 + font.get_ascent(font_size)),
		text,
		HORIZONTAL_ALIGNMENT_LEFT,
		-1,
		font_size,
		bcol
	)


func _draw_connection_preview(canvas: Control) -> void:
	var src_gn := get_node_or_null(NodePath(String(_drag_source_node))) as GraphNode
	if src_gn == null or not src_gn.is_visible_in_tree():
		return
	var z := maxf(zoom, 0.01)
	var from_rect := Rect2((src_gn.position + scroll_offset) / z, src_gn.size)
	var target_rect: Variant = null
	var valid_target := true
	if not _drag_target_node.is_empty():
		var dst_gn := get_node_or_null(NodePath(String(_drag_target_node))) as GraphNode
		if dst_gn != null and dst_gn.is_visible_in_tree():
			valid_target = _node_accepts_incoming(_drag_target_node)
			if valid_target:
				target_rect = Rect2((dst_gn.position + scroll_offset) / z, dst_gn.size)
	var preview_graph := Router.build_preview_route(from_rect, _drag_preferred_side, _canvas_to_graph(_pointer_pos), target_rect)
	var preview_canvas := _route_to_canvas(preview_graph)
	var wire_col := SELECTED_WIRE_COLOR if valid_target else INVALID_PREVIEW_COLOR
	var glow_col := WorkspaceTheme.ACCENT_SOFT if valid_target else WorkspaceTheme.DANGER_SOFT
	_draw_single_route(canvas, preview_canvas, wire_col, wire_col, glow_col, 2.5, not valid_target)


func _draw_single_route(
	canvas: Control,
	route: Dictionary,
	wire_color: Color,
	head_color: Color,
	glow_color: Color,
	base_width: float,
	dashed: bool,
	dash_offset: float = 0.0
) -> void:
	var points: PackedVector2Array = route.points
	if points.size() < 2:
		return
	var s := clampf(zoom, 0.58, 1.55)
	var width := base_width * s
	var arrow_len := 11.2 * s
	var arrow_half_w := 5.0 * s
	var p_start: Vector2 = route.p_start
	var p_end: Vector2 = route.p_end
	var tip_dir: Vector2 = route.tip_dir
	var trimmed := _trim_polyline_end(points, arrow_len * 0.62)

	if glow_color.a > 0.01 and trimmed.size() >= 2:
		canvas.draw_polyline(trimmed, glow_color, width + 5.8 * s, true)

	if trimmed.size() >= 2:
		if dashed:
			_draw_dashed_polyline(canvas, trimmed, WIRE_CASING_COLOR, width + 2.4 * s, 8.5 * s, 5.5 * s, dash_offset)
			_draw_dashed_polyline(canvas, trimmed, wire_color, width, 8.5 * s, 5.5 * s, dash_offset)
		else:
			canvas.draw_polyline(trimmed, WIRE_CASING_COLOR, width + 2.4 * s, true)
			canvas.draw_polyline(trimmed, wire_color, width, true)

	# Origin anchor cap
	canvas.draw_circle(p_start, 3.0 * s + 1.0, WIRE_CASING_COLOR)
	canvas.draw_circle(p_start, 2.8 * s, head_color)

	# Crisp swept arrowhead at target border
	var perp := Vector2(-tip_dir.y, tip_dir.x)
	var base := p_end - tip_dir * arrow_len
	var notch := p_end - tip_dir * (arrow_len * 0.76)
	var wing_l := base + perp * arrow_half_w
	var wing_r := base - perp * arrow_half_w
	var casing_poly := PackedVector2Array([
		p_end + tip_dir * (1.1 * s),
		wing_l + perp * (1.1 * s) - tip_dir * (0.8 * s),
		notch - tip_dir * (0.9 * s),
		wing_r - perp * (1.1 * s) - tip_dir * (0.8 * s),
	])
	var arrow_poly := PackedVector2Array([p_end, wing_l, notch, wing_r])
	canvas.draw_colored_polygon(casing_poly, WIRE_CASING_COLOR)
	canvas.draw_colored_polygon(arrow_poly, head_color)
	canvas.draw_polyline(PackedVector2Array([p_end, wing_l, notch, wing_r, p_end]), head_color, 1.0, true)


func _trim_polyline_end(points: PackedVector2Array, trim_dist: float) -> PackedVector2Array:
	if points.size() < 2 or trim_dist <= 0.0:
		return points
	var remaining := trim_dist
	var idx := points.size() - 1
	while idx > 0:
		var seg := points[idx - 1].distance_to(points[idx])
		if seg > remaining:
			var ratio := (seg - remaining) / maxf(seg, 0.0001)
			var cut_pt := points[idx - 1].lerp(points[idx], ratio)
			var out := points.slice(0, idx)
			out.append(cut_pt)
			return out
		remaining -= seg
		idx -= 1
	return PackedVector2Array([points[0], points[points.size() - 1]])


func _draw_dashed_polyline(
	canvas: Control,
	points: PackedVector2Array,
	color: Color,
	width: float,
	dash_len: float,
	gap_len: float,
	dash_offset: float = 0.0
) -> void:
	var cycle := dash_len + gap_len
	if cycle <= 0.001:
		return
	var phase := fposmod(dash_offset, cycle)
	var drawing := phase < dash_len
	var remain := (dash_len - phase) if drawing else (cycle - phase)
	for i in range(points.size() - 1):
		var a := points[i]
		var b := points[i + 1]
		var seg_len := a.distance_to(b)
		if seg_len <= 0.001:
			continue
		var dir := (b - a) / seg_len
		var cursor := 0.0
		while cursor < seg_len:
			var step := minf(remain, seg_len - cursor)
			if drawing:
				canvas.draw_line(a + dir * cursor, a + dir * (cursor + step), color, width, true)
			cursor += step
			remain -= step
			if remain <= 0.001:
				drawing = not drawing
				remain = dash_len if drawing else gap_len


func _draw_rounded_outline(canvas: Control, rect: Rect2, radius: float, color: Color, width: float) -> void:
	var r := minf(radius, minf(rect.size.x, rect.size.y) * 0.45)
	var pts := PackedVector2Array()
	var corners := [
		[Vector2(rect.end.x - r, rect.position.y + r), -PI * 0.5, 0.0],
		[Vector2(rect.end.x - r, rect.end.y - r), 0.0, PI * 0.5],
		[Vector2(rect.position.x + r, rect.end.y - r), PI * 0.5, PI],
		[Vector2(rect.position.x + r, rect.position.y + r), PI, PI * 1.5],
	]
	for corner in corners:
		var center: Vector2 = corner[0]
		var a0: float = corner[1]
		var a1: float = corner[2]
		for step in range(7):
			var angle := lerpf(a0, a1, float(step) / 6.0)
			pts.append(center + Vector2(cos(angle), sin(angle)) * r)
	if not pts.is_empty():
		pts.append(pts[0])
		canvas.draw_polyline(pts, color, width, true)


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	ensure_layers()

	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE and (_dragging_connection or _pending_connection):
			_end_connection_interaction(true)
			get_viewport().set_input_as_handled()
			return
		if has_focus():
			if event.keycode == KEY_DELETE and not _selected_connection.is_empty() and not _dragging_connection and not _pending_connection:
				get_viewport().set_input_as_handled()
				selected_connection_delete_requested.emit()
				return
			if event.keycode == KEY_ESCAPE and not _has_visible_overlay_exclusion():
				clear_connection_selection()
				return

	if event is InputEventMouseMotion:
		var motion := make_input_local(event) as InputEventMouseMotion
		var pt := motion.position
		if _dragging_connection:
			if (motion.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0:
				_end_connection_interaction(true)
				return
			_pointer_pos = pt
			_drag_target_node = _node_body_at_point(pt)
			_update_hover_feedback()
			_request_redraw()
			get_viewport().set_input_as_handled()
			return
		if _pending_connection:
			_pointer_pos = pt
			_drag_target_node = _node_body_at_point(pt)
			_update_hover_feedback()
			_request_redraw()
			return
		if _consume_left_release:
			if (motion.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0:
				_consume_left_release = false
			else:
				get_viewport().set_input_as_handled()
				return
		if motion.button_mask == 0:
			_update_idle_hover(pt)
		return

	if not event is InputEventMouseButton:
		return
	var mb := event as InputEventMouseButton
	var local_mb := make_input_local(mb) as InputEventMouseButton
	var point := local_mb.position

	if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
		_consume_left_release = false
		_reclick_candidate_node = &""
	if mb.button_index == MOUSE_BUTTON_LEFT and not mb.pressed:
		if _consume_left_release:
			_consume_left_release = false
			_reclick_candidate_node = &""
			get_viewport().set_input_as_handled()
			return
		if not _reclick_candidate_node.is_empty():
			var clicked_node := _reclick_candidate_node
			_reclick_candidate_node = &""
			if point.distance_to(_reclick_press_pos) < 5.0 and _node_body_at_point(point) == clicked_node:
				var gn := get_node_or_null(NodePath(String(clicked_node))) as GraphNode
				if gn != null and gn.selected and get_selected_node_names().size() == 1:
					state_clicked.emit(clicked_node)

	if _dragging_connection:
		if mb.button_index == MOUSE_BUTTON_LEFT and not mb.pressed:
			var target := _node_body_at_point(point) if Rect2(Vector2.ZERO, size).has_point(point) else &""
			var from_node := _drag_source_node
			_end_connection_interaction(false)
			get_viewport().set_input_as_handled()
			if not target.is_empty():
				connection_request.emit(from_node, 0, target, 0)
			return
		if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			_end_connection_interaction(true)
			get_viewport().set_input_as_handled()
			return
		return

	if _pending_connection and mb.pressed:
		if not _is_point_interactive_in_graph(point):
			return
		if mb.button_index == MOUSE_BUTTON_LEFT:
			var target := _node_body_at_point(point)
			var from_node := _drag_source_node
			_end_connection_interaction(target.is_empty())
			get_viewport().set_input_as_handled()
			if not target.is_empty():
				connection_request.emit(from_node, 0, target, 0)
			return
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			_end_connection_interaction(true)
			get_viewport().set_input_as_handled()
			return

	if not mb.pressed or mb.button_index not in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		return
	if not _is_point_interactive_in_graph(point):
		return

	if mb.button_index == MOUSE_BUTTON_LEFT and not mb.double_click:
		var anchor := _anchor_at_point(point)
		if not anchor.is_empty():
			_begin_drag_connection(anchor.node, int(anchor.side), point)
			_consume_left_release = false
			get_viewport().set_input_as_handled()
			return

	# Emphasized (selected/hovered) top-layer condition cards sit above everything,
	# so clicking them works even if a card overlaps a nearby node rim.
	var top_card_idx := _top_layer_card_at_point(point)
	if top_card_idx >= 0:
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.double_click:
			var top_id := _route_transition_id(_routes_canvas[top_card_idx])
			if not top_id.is_empty():
				get_viewport().set_input_as_handled()
				_consume_left_release = true
				grab_focus()
				connection_open_requested.emit(top_id)
				return
		elif not mb.double_click:
			var top_candidates := _candidates_from_card_click(point, top_card_idx, mb.button_index == MOUSE_BUTTON_RIGHT)
			get_viewport().set_input_as_handled()
			_consume_left_release = mb.button_index == MOUSE_BUTTON_LEFT
			grab_focus()
			connections_picked.emit(top_candidates, point, mb.button_index == MOUSE_BUTTON_RIGHT)
			return

	if mb.button_index == MOUSE_BUTTON_LEFT and mb.double_click:
		var state := state_at_point(point)
		if not state.is_empty():
			get_viewport().set_input_as_handled()
			_consume_left_release = true
			state_open_requested.emit(state)
			return
		if _node_body_at_point(point).is_empty():
			var dbl_candidates := connections_at_point(point, false)
			if not dbl_candidates.is_empty():
				var dbl_id := _candidate_transition_id(dbl_candidates[0])
				if not dbl_id.is_empty():
					get_viewport().set_input_as_handled()
					_consume_left_release = true
					grab_focus()
					connection_open_requested.emit(dbl_id)
					return

	var hit_node := _node_body_at_point(point)
	if hit_node.is_empty():
		var candidates := connections_at_point(point, mb.button_index == MOUSE_BUTTON_RIGHT)
		if not candidates.is_empty():
			get_viewport().set_input_as_handled()
			_consume_left_release = mb.button_index == MOUSE_BUTTON_LEFT
			grab_focus()
			connections_picked.emit(candidates, point, mb.button_index == MOUSE_BUTTON_RIGHT)
			return

	if mb.button_index == MOUSE_BUTTON_LEFT:
		clear_connection_selection()
		if hit_node.is_empty():
			empty_clicked.emit()
		elif not mb.double_click and not mb.shift_pressed and not mb.ctrl_pressed:
			var gn := get_node_or_null(NodePath(String(hit_node))) as GraphNode
			if gn != null and gn.selected:
				_reclick_candidate_node = hit_node
				_reclick_press_pos = point
	else:
		get_viewport().set_input_as_handled()
		context_requested.emit(state_at_point(point), point)


func _begin_drag_connection(node_name: StringName, side: int, start_point: Vector2) -> void:
	_dragging_connection = true
	_pending_connection = false
	_drag_source_node = node_name
	_drag_preferred_side = side
	_pointer_pos = start_point
	_drag_target_node = &""
	_hovered_route_index = -1
	grab_focus()
	_update_hover_feedback()
	_request_redraw()


func _end_connection_interaction(notify_cancel: bool) -> void:
	var was_active := _dragging_connection or _pending_connection
	_dragging_connection = false
	_pending_connection = false
	_drag_source_node = &""
	_drag_preferred_side = -1
	_drag_target_node = &""
	if is_instance_valid(_hover_hint):
		_hover_hint.hide()
	_request_redraw()
	if notify_cancel and was_active:
		pending_connection_canceled.emit()


func _update_idle_hover(point: Vector2) -> void:
	if not _is_point_interactive_in_graph(point):
		_on_mouse_exited()
		return
	var prev_node := _hovered_node
	var prev_anchor := _hovered_anchor.duplicate()
	var prev_route := _hovered_route_index

	_hovered_anchor = _anchor_at_point(point)
	if not _hovered_anchor.is_empty():
		_hovered_node = _hovered_anchor.node
		_hovered_route_index = -1
	else:
		var top_card := _top_layer_card_at_point(point)
		if top_card >= 0:
			_hovered_route_index = top_card
			_hovered_node = &""
		else:
			_hovered_node = _node_near_point(point, 14.0)
			if _node_body_at_point(point).is_empty():
				_hovered_route_index = _closest_route_index(point)
			else:
				_hovered_route_index = -1

	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if (not _hovered_anchor.is_empty() or _hovered_route_index >= 0) else Control.CURSOR_ARROW
	_pointer_pos = point
	_update_hover_feedback()
	if prev_route != _hovered_route_index:
		_hover_fade = 0.0
	if prev_node != _hovered_node or prev_anchor != _hovered_anchor or prev_route != _hovered_route_index:
		_request_redraw()


func _update_hover_feedback() -> void:
	if not is_instance_valid(_hover_hint):
		return
	var text := ""
	if _dragging_connection or _pending_connection:
		if not _drag_target_node.is_empty() and not _node_accepts_incoming(_drag_target_node):
			text = "Normal / AnyState 别名仅允许转出，不可作为连入目标"
		elif not _drag_target_node.is_empty():
			text = "松开/点击完成连线" if _dragging_connection else "点击完成连线 · 右键取消"
	elif not _hovered_anchor.is_empty():
		text = "拖动创建状态转换"

	if text.is_empty():
		_hover_hint.hide()
		return
	if _hover_hint.text != text:
		_hover_hint.text = text
		_hover_hint.reset_size()
	var offset := Vector2(14.0, 18.0)
	var max_pos := (size - _hover_hint.size).max(Vector2.ZERO)
	var pos := _pointer_pos + offset
	if pos.x > max_pos.x:
		pos.x = _pointer_pos.x - _hover_hint.size.x - 10.0
	if pos.y > max_pos.y:
		pos.y = _pointer_pos.y - _hover_hint.size.y - 10.0
	_hover_hint.position = pos.clamp(Vector2.ZERO, max_pos)
	_hover_hint.show()


func get_selected_node_names() -> Array[StringName]:
	var selected: Array[StringName] = []
	for child in get_children():
		if child is GraphNode and child.selected:
			selected.append(child.name)
	return selected


func _is_point_interactive_in_graph(point: Vector2) -> bool:
	if not Rect2(Vector2.ZERO, size).has_point(point):
		return false
	if _control_contains_point(get_menu_hbox(), point):
		return false
	if _hud_controls is Array:
		for hud in _hud_controls:
			if is_instance_valid(hud) and hud.is_visible_in_tree() and _control_contains_point(hud, point):
				return false
	if _overlay_exclusions is Array:
		for overlay in _overlay_exclusions:
			if is_instance_valid(overlay) and overlay.is_visible_in_tree() and _control_contains_point(overlay, point):
				return false
	for child in get_children(true):
		if child is ScrollBar and child.is_visible_in_tree() and _control_contains_point(child, point):
			return false
	var hovered := get_viewport().gui_get_hovered_control() if get_viewport() != null else null
	if hovered != null and hovered != self and not is_ancestor_of(hovered) and _control_contains_point(hovered, point):
		return false
	return true


func _node_accepts_incoming(node_name: StringName) -> bool:
	var meta: Variant = _node_meta.get(node_name)
	if meta is Dictionary:
		return bool(meta.get("accepts_incoming", true))
	return true


func _node_canvas_rect(node: GraphNode) -> Rect2:
	return Rect2(node.position, node.size * node.scale)


func _anchor_at_point(point: Vector2) -> Dictionary:
	var ui_scale := clampf(zoom, 0.7, 1.35)
	var half_t := ANCHOR_HALF_TANGENT * ui_scale
	var inward := ANCHOR_INWARD * ui_scale
	var outward := ANCHOR_OUTWARD * ui_scale
	for i in range(get_child_count() - 1, -1, -1):
		var node := get_child(i) as GraphNode
		if node == null or not node.is_visible_in_tree():
			continue
		var rect := _node_canvas_rect(node)
		if not rect.grow(outward + 2.0).has_point(point):
			continue
		var best_side: int = -1
		var best_dist_sq: float = INF
		for side in Router.OUT_SIDES:
			var center := Router.side_center(rect, side)
			var n := Router.side_normal(side)
			var t := Router.side_tangent(side)
			var rel := point - center
			var proj_n := rel.dot(n)
			var proj_t := absf(rel.dot(t))
			if proj_t <= half_t and proj_n >= -inward and proj_n <= outward:
				var d_sq := rel.length_squared()
				if d_sq < best_dist_sq:
					best_dist_sq = d_sq
					best_side = side
		if best_side >= 0:
			return {"node": node.name, "side": best_side}
		if rect.has_point(point):
			return {}
	return {}


func _node_body_at_point(point: Vector2) -> StringName:
	for i in range(get_child_count() - 1, -1, -1):
		var node := get_child(i) as GraphNode
		if node == null or not node.is_visible_in_tree():
			continue
		if _node_canvas_rect(node).has_point(point):
			return node.name
	return &""


func _node_near_point(point: Vector2, expand: float) -> StringName:
	for i in range(get_child_count() - 1, -1, -1):
		var node := get_child(i) as GraphNode
		if node == null or not node.is_visible_in_tree():
			continue
		if _node_canvas_rect(node).grow(expand).has_point(point):
			return node.name
	return &""


func state_at_point(point: Vector2) -> StringName:
	if not _anchor_at_point(point).is_empty():
		return &""
	return _node_body_at_point(point)


func _top_layer_card_at_point(point: Vector2) -> int:
	# Selected card is topmost, then hovered card
	for i in range(_routes_canvas.size() - 1, -1, -1):
		if _is_route_selected(_routes_canvas[i]) and _effective_card_rect_canvas(_routes_canvas[i], true).has_point(point):
			return i
	if _hovered_route_index >= 0 and _hovered_route_index < _routes_canvas.size():
		if _effective_card_rect_canvas(_routes_canvas[_hovered_route_index], true).has_point(point):
			return _hovered_route_index
	return -1


func _card_at_point(point: Vector2) -> int:
	var top := _top_layer_card_at_point(point)
	if top >= 0:
		return top
	if _unselected_card_alpha() <= 0.15:
		return -1
	for i in range(_routes_canvas.size() - 1, -1, -1):
		if _effective_card_rect_canvas(_routes_canvas[i], false).has_point(point):
			return i
	return -1


func _candidates_from_card_click(point: Vector2, primary_idx: int, include_nearby: bool) -> Array[Dictionary]:
	var result: Array[Dictionary] = [_route_pick_dict(_routes_canvas[primary_idx])]
	if not include_nearby:
		return result
	for i in range(_routes_canvas.size() - 1, -1, -1):
		if i == primary_idx:
			continue
		var emph: bool = _is_route_selected(_routes_canvas[i]) or i == _hovered_route_index
		if (emph or _unselected_card_alpha() > 0.15) and _effective_card_rect_canvas(_routes_canvas[i], emph).has_point(point):
			result.append(_route_pick_dict(_routes_canvas[i]))
	return result


func _route_pick_dict(route: Dictionary) -> Dictionary:
	return {
		"edge": route.get("edge"),
		"from_node": route.get("from_node", &""),
		"from_port": 0,
		"to_node": route.get("to_node", &""),
		"to_port": 0,
	}


func _route_transition_id(route: Dictionary) -> StringName:
	var edge: Resource = route.get("edge") as Resource
	if edge != null:
		var edge_id: Variant = edge.get("id")
		if edge_id is StringName and not edge_id.is_empty():
			return edge_id
	var route_id: Variant = route.get("id", &"")
	return route_id if route_id is StringName else StringName(String(route_id))


func _candidate_transition_id(candidate: Dictionary) -> StringName:
	var edge: Resource = candidate.get("edge") as Resource
	if edge != null:
		var edge_id: Variant = edge.get("id")
		if edge_id is StringName and not edge_id.is_empty():
			return edge_id
	return &""


func _closest_route_index(point: Vector2) -> int:
	var card_idx := _card_at_point(point)
	if card_idx >= 0:
		return card_idx
	var best_idx: int = -1
	var best_dist: float = CONNECTION_PICK_DISTANCE
	for i in range(_routes_canvas.size()):
		var d := Router.distance_to_polyline(point, _routes_canvas[i].points)
		if d <= best_dist:
			best_dist = d
			best_idx = i
	return best_idx


func connections_at_point(point: Vector2, include_nearby: bool = false) -> Array[Dictionary]:
	if not _is_point_interactive_in_graph(point):
		return []
	if not _anchor_at_point(point).is_empty():
		return []
	var top_card := _top_layer_card_at_point(point)
	if top_card >= 0:
		return _candidates_from_card_click(point, top_card, include_nearby)
	if not _node_body_at_point(point).is_empty():
		return []
	var card_hit := _card_at_point(point)
	if card_hit >= 0:
		return _candidates_from_card_click(point, card_hit, include_nearby)

	var hits: Array[Dictionary] = []
	for i in range(_routes_canvas.size()):
		var route: Dictionary = _routes_canvas[i]
		var d := Router.distance_to_polyline(point, route.points)
		if d <= CONNECTION_PICK_DISTANCE:
			hits.append({"dist": d, "route": route})
	if hits.is_empty():
		return []
	hits.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.dist) < float(b.dist))
	var best_dist: float = float(hits[0].dist)
	var result: Array[Dictionary] = []
	for hit in hits:
		if not include_nearby and result.size() >= 1 and float(hit.dist) - best_dist > 2.0:
			break
		result.append(_route_pick_dict(hit.route))
	return result


func _control_contains_point(control: Control, point: Vector2) -> bool:
	if control == null or not control.is_visible_in_tree():
		return false
	var canvas_point := get_global_transform_with_canvas() * point
	var local_point := control.get_global_transform_with_canvas().affine_inverse() * canvas_point
	return Rect2(Vector2.ZERO, control.size).has_point(local_point)
