@tool
extends RefCounted
## Shader Graph Compact + Depth card styling for FSM & Blueprint GraphNodes.

const WorkspaceTheme = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")
const IconLibrary = preload("res://addons/projectx_fsm/editor/icon_library.gd")

const FSM_CATEGORIES := ["state", "blend", "alias", "conduit"]

static var _cached_styles: Dictionary = {}


static func apply(node: GraphNode, category: String, options: Dictionary = {}) -> void:
	var is_fsm := category in FSM_CATEGORIES
	var accent: Color = WorkspaceTheme.fsm_color(category) if is_fsm else WorkspaceTheme.bp_color(category)
	var is_conduit := category == "conduit"
	var is_entry := bool(options.get("entry", false))
	var radius := 999 if is_conduit else WorkspaceTheme.NODE_RADIUS

	var panel_box := _panel_stylebox(is_conduit, radius)
	var title_box := _titlebar_stylebox(is_conduit, radius)
	node.add_theme_stylebox_override("panel", panel_box)
	node.add_theme_stylebox_override("panel_selected", panel_box)
	node.add_theme_stylebox_override("titlebar", title_box)
	node.add_theme_stylebox_override("titlebar_selected", title_box)
	node.add_theme_color_override("resizer_color", WorkspaceTheme.MUTED)

	node.set_meta(&"px_category", category)
	node.set_meta(&"px_accent", accent)
	node.set_meta(&"px_is_conduit", is_conduit)
	node.set_meta(&"px_is_alias", category == "alias")
	node.set_meta(&"px_radius", radius)
	node.set_meta(&"px_sel", 1.0 if node.selected else 0.0)
	if not node.has_meta(&"px_hover"):
		node.set_meta(&"px_hover", 0.0)

	_apply_titlebar_contents(node, category, accent, is_entry)

	if not node.has_meta(&"px_styled_hooks"):
		node.set_meta(&"px_styled_hooks", true)
		node.draw.connect(_on_node_draw.bind(node))
		node.mouse_entered.connect(_animate_node_state.bind(node, &"px_hover", 1.0))
		node.mouse_exited.connect(_animate_node_state.bind(node, &"px_hover", 0.0))
		node.node_selected.connect(_animate_node_state.bind(node, &"px_sel", 1.0))
		node.node_deselected.connect(_animate_node_state.bind(node, &"px_sel", 0.0))

	node.queue_redraw()


static func _apply_titlebar_contents(node: GraphNode, category: String, accent: Color, is_entry: bool) -> void:
	var titlebar_hbox := node.get_titlebar_hbox()
	if not is_instance_valid(titlebar_hbox):
		return
	titlebar_hbox.add_theme_constant_override("separation", 6)

	for old_name in [&"PxTypeIcon", &"PxEntrySpacer", &"PxEntryFlag"]:
		var existing := titlebar_hbox.get_node_or_null(NodePath(String(old_name)))
		if existing != null:
			titlebar_hbox.remove_child(existing)
			existing.queue_free()

	var type_icon := TextureRect.new()
	type_icon.name = "PxTypeIcon"
	type_icon.texture = IconLibrary.texture(IconLibrary.icon_name_for_category(category), 14)
	type_icon.modulate = accent
	type_icon.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	type_icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	type_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	titlebar_hbox.add_child(type_icon)
	titlebar_hbox.move_child(type_icon, 0)

	for child in titlebar_hbox.get_children():
		if child is Label:
			var label := child as Label
			var base_font := label.get_theme_font("font")
			label.add_theme_font_override("font", WorkspaceTheme.semibold_font(base_font))
			label.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_HEADING)
			label.add_theme_color_override("font_color", WorkspaceTheme.TEXT)

	if is_entry:
		var spacer := Control.new()
		spacer.name = "PxEntrySpacer"
		spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		titlebar_hbox.add_child(spacer)

		var flag := TextureRect.new()
		flag.name = "PxEntryFlag"
		flag.texture = IconLibrary.texture(&"entry_flag", 14)
		flag.modulate = WorkspaceTheme.SUCCESS
		flag.tooltip_text = "入口状态"
		flag.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
		flag.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		flag.mouse_filter = Control.MOUSE_FILTER_PASS
		titlebar_hbox.add_child(flag)


static func _animate_node_state(node: GraphNode, meta_key: StringName, target: float) -> void:
	if not is_instance_valid(node):
		return
	var current := float(node.get_meta(meta_key, 0.0))
	if is_equal_approx(current, target):
		return
	if not node.is_inside_tree():
		node.set_meta(meta_key, target)
		node.queue_redraw()
		return
	var tween_meta := StringName("px_tween_" + String(meta_key))
	if node.has_meta(tween_meta):
		var old_tween: Variant = node.get_meta(tween_meta)
		if old_tween is Tween and (old_tween as Tween).is_valid():
			(old_tween as Tween).kill()
	var tween := node.create_tween()
	tween.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_method(func(val: float) -> void:
		if is_instance_valid(node):
			node.set_meta(meta_key, val)
			node.queue_redraw(), current, target, 0.12)
	node.set_meta(tween_meta, tween)


static func _on_node_draw(node: GraphNode) -> void:
	if not is_instance_valid(node):
		return
	var w := node.size.x
	var h := node.size.y
	if w <= 2.0 or h <= 2.0:
		return

	var accent: Color = node.get_meta(&"px_accent", WorkspaceTheme.FSM_STATE)
	var is_conduit := bool(node.get_meta(&"px_is_conduit", false))
	var is_alias := bool(node.get_meta(&"px_is_alias", false))
	var rad := minf(18.0 if is_conduit else float(WorkspaceTheme.NODE_RADIUS), minf(w, h) * 0.48)
	var ci := node.get_canvas_item()

	var titlebar_hbox := node.get_titlebar_hbox()
	var tb_h := 30.0
	if is_instance_valid(titlebar_hbox) and titlebar_hbox.size.y > 0.0:
		tb_h = titlebar_hbox.position.y + titlebar_hbox.size.y + 6.0
	tb_h = minf(tb_h, h)

	# Subtle top-to-bottom header gradient (#383838 -> #323232)
	if not is_conduit:
		var top_grad := _cached_flat("hdr_top_%d" % roundi(rad), Color("383838"), maxi(1, roundi(rad) - 1), 0)
		top_grad.corner_radius_bottom_left = 0
		top_grad.corner_radius_bottom_right = 0
		top_grad.draw(ci, Rect2(1.0, 1.0, w - 2.0, maxf(2.0, tb_h * 0.55)))
		node.draw_rect(Rect2(1.0, 1.0 + tb_h * 0.55, w - 2.0, maxf(0.0, tb_h - 1.0 - tb_h * 0.55)), Color("323232"))
	else:
		var cap_r := maxi(2, roundi(rad) - 1)
		var cap_grad := _cached_flat("hdr_conduit_%d" % cap_r, Color("383838"), cap_r, 0)
		cap_grad.corner_radius_bottom_left = 0
		cap_grad.corner_radius_bottom_right = 0
		cap_grad.draw(ci, Rect2(1.0, 1.0, w - 2.0, h * 0.5))

	# 3px left semantic color strip
	var strip_w := 4.0 if is_conduit else 3.0
	var strip_r := maxi(2, roundi(rad)) if is_conduit else WorkspaceTheme.NODE_RADIUS
	var strip_style := _cached_left_strip(accent, strip_r)
	strip_style.draw(ci, Rect2(0.0, 0.0, strip_w, h))

	# 1px top inner highlight inset by radius
	var hi_inset := maxf(rad, strip_w + 2.0)
	if w - hi_inset * 2.0 > 4.0:
		node.draw_line(Vector2(hi_inset, 1.5), Vector2(w - hi_inset, 1.5), WorkspaceTheme.INNER_HIGHLIGHT, 1.0)

	# 1px header bottom divider (omitted for conduit capsule)
	if not is_conduit and tb_h < h - 2.0:
		node.draw_line(Vector2(strip_w, tb_h), Vector2(w - 1.0, tb_h), WorkspaceTheme.HEADER_DIVIDER, 1.0)

	# Alias dashed border (65% category color mixed with NODE_EDGE)
	if is_alias:
		var alias_col := WorkspaceTheme.NODE_EDGE.lerp(accent, 0.65)
		var pts := _rounded_rect_points(Rect2(0.5, 0.5, w - 1.0, h - 1.0), rad)
		_draw_dashed_closed_polyline(node, pts, alias_col, 1.2, 5.0, 3.0)

	# Tweened hover & selection overlays
	var hover_t := float(node.get_meta(&"px_hover", 0.0))
	var sel_t := float(node.get_meta(&"px_sel", 1.0 if node.selected else 0.0))
	if hover_t > 0.01 and sel_t < 0.99:
		var hover_col := WorkspaceTheme.NODE_EDGE.lerp(WorkspaceTheme.BORDER_STRONG, hover_t)
		hover_col.a = hover_t * (1.0 - sel_t)
		var pts := _rounded_rect_points(Rect2(0.5, 0.5, w - 1.0, h - 1.0), rad)
		if not pts.is_empty():
			node.draw_polyline(pts, hover_col, 1.2, true)
	if sel_t > 0.01:
		var soft_col := WorkspaceTheme.ACCENT_SOFT
		soft_col.a *= sel_t
		var outer_pts := _rounded_rect_points(Rect2(-1.5, -1.5, w + 3.0, h + 3.0), rad + 2.0)
		if not outer_pts.is_empty():
			node.draw_polyline(outer_pts, soft_col, 2.5, true)
		var sel_col := WorkspaceTheme.ACCENT
		sel_col.a *= sel_t
		var inner_pts := _rounded_rect_points(Rect2(0.5, 0.5, w - 1.0, h - 1.0), rad)
		if not inner_pts.is_empty():
			node.draw_polyline(inner_pts, sel_col, 1.4, true)


static func _panel_stylebox(is_conduit: bool, radius: int) -> StyleBox:
	var key := "panel_%s_%d" % [str(is_conduit), radius]
	if _cached_styles.has(key):
		return _cached_styles[key]
	if is_conduit:
		var empty := StyleBoxEmpty.new()
		_cached_styles[key] = empty
		return empty
	var panel := StyleBoxFlat.new()
	panel.bg_color = WorkspaceTheme.SURFACE_ELEVATED
	panel.border_color = WorkspaceTheme.NODE_EDGE
	panel.border_width_left = 1
	panel.border_width_right = 1
	panel.border_width_bottom = 1
	panel.border_width_top = 0
	panel.corner_radius_bottom_left = radius
	panel.corner_radius_bottom_right = radius
	panel.content_margin_left = 12
	panel.content_margin_right = 12
	panel.content_margin_top = 6
	panel.content_margin_bottom = 8
	panel.shadow_color = Color(0.0, 0.0, 0.0, 0.45)
	panel.shadow_size = 10
	panel.shadow_offset = Vector2(0, 4)
	_cached_styles[key] = panel
	return panel


static func _titlebar_stylebox(is_conduit: bool, radius: int) -> StyleBoxFlat:
	var key := "title_%s_%d" % [str(is_conduit), radius]
	if _cached_styles.has(key):
		return _cached_styles[key]
	var header := StyleBoxFlat.new()
	header.bg_color = WorkspaceTheme.HEADER_FILL
	header.border_color = WorkspaceTheme.NODE_EDGE
	header.border_width_left = 1
	header.border_width_right = 1
	header.border_width_top = 1
	header.border_width_bottom = 1 if is_conduit else 0
	header.corner_radius_top_left = radius
	header.corner_radius_top_right = radius
	if is_conduit:
		header.corner_radius_bottom_left = radius
		header.corner_radius_bottom_right = radius
		header.shadow_color = Color(0.0, 0.0, 0.0, 0.45)
		header.shadow_size = 10
		header.shadow_offset = Vector2(0, 4)
	header.content_margin_left = 14 if is_conduit else 12
	header.content_margin_right = 14 if is_conduit else 12
	header.content_margin_top = 7 if is_conduit else 6
	header.content_margin_bottom = 7 if is_conduit else 6
	_cached_styles[key] = header
	return header


static func _cached_flat(key: String, bg: Color, radius: int, border_w: int) -> StyleBoxFlat:
	if _cached_styles.has(key):
		return _cached_styles[key]
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.set_border_width_all(border_w)
	s.set_corner_radius_all(radius)
	_cached_styles[key] = s
	return s


static func _cached_left_strip(accent: Color, radius: int) -> StyleBoxFlat:
	var key := "strip_%s_%d" % [accent.to_html(false), radius]
	if _cached_styles.has(key):
		return _cached_styles[key]
	var s := StyleBoxFlat.new()
	s.bg_color = accent
	s.corner_radius_top_left = radius
	s.corner_radius_bottom_left = radius
	_cached_styles[key] = s
	return s


static func _rounded_rect_points(rect: Rect2, radius: float) -> PackedVector2Array:
	var r := minf(radius, minf(rect.size.x, rect.size.y) * 0.48)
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
		for step in range(6):
			var angle := lerpf(a0, a1, float(step) / 5.0)
			pts.append(center + Vector2(cos(angle), sin(angle)) * r)
	if not pts.is_empty():
		pts.append(pts[0])
	return pts


static func _draw_dashed_closed_polyline(canvas: Control, points: PackedVector2Array, color: Color, width: float, dash_len: float, gap_len: float) -> void:
	if points.size() < 2:
		return
	var drawing := true
	var remain := dash_len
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
