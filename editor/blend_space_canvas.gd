@tool
extends Control
## XY inspection and one undoable edit per sample drag.

const WorkspaceTheme = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")

signal preview_changed(value: Vector2)
signal point_selected(index: int)
signal point_moved(index: int, value: Vector2)
var blend_space: Resource
var preview_position := Vector2.ZERO
var selected_point := -1
var edit_points := false
var _drag_point := -1
var _drag_position := Vector2.ZERO
var _preview_drag := false
var _panel_style: StyleBoxFlat
var _badge_style_normal: StyleBoxFlat
var _badge_style_selected: StyleBoxFlat


func _init() -> void:
	custom_minimum_size = Vector2(300, 300)


func _ready() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	focus_mode = Control.FOCUS_ALL
	mouse_default_cursor_shape = Control.CURSOR_CROSS
	tooltip_text = "拖动预览位置；方向键微调，Shift 加速。切换编辑采样点后，拖动圆点修改坐标。"
	clip_contents = true
	resized.connect(queue_redraw)


func plot_rect() -> Rect2:
	var edge := maxf(1.0, minf(size.x - 60.0, size.y - 60.0))
	return Rect2(Vector2((size.x - edge) * 0.5 + 6.0, (size.y - edge) * 0.5 - 6.0), Vector2.ONE * edge)


func to_screen(value: Vector2) -> Vector2:
	var rect := plot_rect()
	var ratio: Vector2 = (value - blend_space.min_position) / (blend_space.max_position - blend_space.min_position)
	return rect.position + Vector2(ratio.x, 1.0 - ratio.y) * rect.size


func from_screen(value: Vector2) -> Vector2:
	var rect := plot_rect()
	var ratio: Vector2 = ((value - rect.position) / rect.size).clamp(Vector2.ZERO, Vector2.ONE)
	return blend_space.min_position + Vector2(ratio.x, 1.0 - ratio.y) * (blend_space.max_position - blend_space.min_position)


func _valid_bounds() -> bool:
	return blend_space != null and blend_space.min_position.is_finite() and blend_space.max_position.is_finite() and blend_space.max_position.x > blend_space.min_position.x and blend_space.max_position.y > blend_space.min_position.y


func _draw() -> void:
	var rect := plot_rect()
	draw_style_box(_panel(), Rect2(Vector2.ZERO, size))
	if not _valid_bounds(): return

	# Recessed plot well
	draw_rect(rect, WorkspaceTheme.BG_DEEP)
	draw_rect(rect, WorkspaceTheme.BORDER_SUBTLE, false, 1.0)

	# 4x4 gridlines with subtle minor lines and emphasized center axes
	for division in range(1, 4):
		var ratio := division / 4.0
		var grid_col := WorkspaceTheme.GRID if division == 2 else WorkspaceTheme.GRID_MINOR
		var gx := rect.position.x + rect.size.x * ratio
		var gy := rect.position.y + rect.size.y * ratio
		draw_line(Vector2(gx, rect.position.y), Vector2(gx, rect.end.y), grid_col, 1.0)
		draw_line(Vector2(rect.position.x, gy), Vector2(rect.end.x, gy), grid_col, 1.0)

	# True origin axes (0, 0) if inside bounds
	var min_pos: Vector2 = blend_space.min_position
	var max_pos: Vector2 = blend_space.max_position
	var span: Vector2 = max_pos - min_pos
	if min_pos.x <= 0.0 and max_pos.x >= 0.0:
		var zero_x: float = rect.position.x + (-min_pos.x / span.x) * rect.size.x
		draw_line(Vector2(zero_x, rect.position.y), Vector2(zero_x, rect.end.y), WorkspaceTheme.BORDER_STRONG, 1.2)
	if min_pos.y <= 0.0 and max_pos.y >= 0.0:
		var zero_y: float = rect.position.y + (1.0 - (-min_pos.y / span.y)) * rect.size.y
		draw_line(Vector2(rect.position.x, zero_y), Vector2(rect.end.x, zero_y), WorkspaceTheme.BORDER_STRONG, 1.2)

	# Delaunay triangulation mesh
	var positions := PackedVector2Array()
	for index in blend_space.points.size():
		var point: Resource = blend_space.points[index]
		if point == null or not point.position.is_finite(): continue
		positions.append(_drag_position if index == _drag_point else point.position)
	var triangles := Geometry2D.triangulate_delaunay(positions)
	var tri_fill := Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.05)
	var tri_edge := Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.36)
	for index in range(0, triangles.size(), 3):
		var a := to_screen(positions[triangles[index]])
		var b := to_screen(positions[triangles[index + 1]])
		var c := to_screen(positions[triangles[index + 2]])
		draw_colored_polygon(PackedVector2Array([a, b, c]), tri_fill)
		draw_line(a, b, tri_edge, 1.2, true)
		draw_line(b, c, tri_edge, 1.2, true)
		draw_line(c, a, tri_edge, 1.2, true)

	# Sample point nodes and pill labels
	var font := get_theme_font("font", "Label")
	if font == null:
		font = ThemeDB.fallback_font
	for index in range(blend_space.points.size()):
		var point: Resource = blend_space.points[index]
		if point == null or not point.position.is_finite(): continue
		var at := to_screen(_drag_position if index == _drag_point else point.position)
		var is_selected: bool = index == selected_point
		var dot_color := WorkspaceTheme.AMBER if is_selected else WorkspaceTheme.ACCENT
		if is_selected:
			draw_circle(at, 11.0, Color(WorkspaceTheme.AMBER.r, WorkspaceTheme.AMBER.g, WorkspaceTheme.AMBER.b, 0.22))
		draw_circle(at, 6.5 if is_selected else 5.0, dot_color)
		draw_arc(at, 6.5 if is_selected else 5.0, 0.0, TAU, 24, Color.WHITE if is_selected else WorkspaceTheme.ACCENT_GLOW, 1.5, true)
		var label_text := String(point.animation_name).trim_suffix("/Take 001")
		if not label_text.is_empty():
			var text_size := font.get_string_size(label_text, HORIZONTAL_ALIGNMENT_LEFT, 160, 11)
			var badge_pos := at + Vector2(10.0, -14.0)
			var badge_rect := Rect2(badge_pos, Vector2(minf(text_size.x, 160.0) + 10.0, 18.0))
			draw_style_box(_badge(is_selected), badge_rect)
			draw_string(font, badge_pos + Vector2(5.0, 13.0), label_text, HORIZONTAL_ALIGNMENT_LEFT, 160, 11, WorkspaceTheme.TEXT if is_selected else WorkspaceTheme.TEXT_SECONDARY)

	# Luminous active sample reticle
	var cursor := to_screen(preview_position.clamp(blend_space.min_position, blend_space.max_position))
	draw_circle(cursor, 11.0, WorkspaceTheme.ACCENT_SOFT)
	draw_line(cursor - Vector2(10, 0), cursor - Vector2(4, 0), WorkspaceTheme.SUCCESS, 1.8, true)
	draw_line(cursor + Vector2(4, 0), cursor + Vector2(10, 0), WorkspaceTheme.SUCCESS, 1.8, true)
	draw_line(cursor - Vector2(0, 10), cursor - Vector2(0, 4), WorkspaceTheme.SUCCESS, 1.8, true)
	draw_line(cursor + Vector2(0, 4), cursor + Vector2(0, 10), WorkspaceTheme.SUCCESS, 1.8, true)
	draw_arc(cursor, 5.5, 0.0, TAU, 28, WorkspaceTheme.ACCENT_GLOW, 1.8, true)
	draw_circle(cursor, 2.0, WorkspaceTheme.SUCCESS)

	# Axis labels & bounds captions
	draw_string(font, Vector2(rect.end.x - 10, rect.end.y + 22), "X", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, WorkspaceTheme.TEXT_SECONDARY)
	draw_string(font, Vector2(rect.position.x - 22, rect.position.y + 10), "Y", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, WorkspaceTheme.TEXT_SECONDARY)
	draw_string(font, Vector2(rect.position.x, rect.end.y + 18), "%.1f" % blend_space.min_position.x, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, WorkspaceTheme.MUTED)
	draw_string(font, Vector2(rect.end.x - 36, rect.end.y + 18), "%.1f" % blend_space.max_position.x, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, WorkspaceTheme.MUTED)


func _panel() -> StyleBoxFlat:
	if _panel_style == null:
		_panel_style = WorkspaceTheme.surface(WorkspaceTheme.PREVIEW_BG, WorkspaceTheme.BORDER_SUBTLE, WorkspaceTheme.RADIUS_MD)
	_panel_style.bg_color = WorkspaceTheme.PREVIEW_BG
	_panel_style.border_color = WorkspaceTheme.ACCENT if has_focus() else WorkspaceTheme.BORDER_SUBTLE
	return _panel_style


func _badge(selected: bool) -> StyleBoxFlat:
	if selected:
		if _badge_style_selected == null:
			_badge_style_selected = WorkspaceTheme.surface(Color(WorkspaceTheme.SURFACE.r, WorkspaceTheme.SURFACE.g, WorkspaceTheme.SURFACE.b, 0.92), WorkspaceTheme.AMBER.darkened(0.15), 4)
		return _badge_style_selected
	if _badge_style_normal == null:
		_badge_style_normal = WorkspaceTheme.surface(Color(WorkspaceTheme.SURFACE.r, WorkspaceTheme.SURFACE.g, WorkspaceTheme.SURFACE.b, 0.88), WorkspaceTheme.BORDER_SUBTLE, 4)
	return _badge_style_normal


func _gui_input(event: InputEvent) -> void:
	if not _valid_bounds(): return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			grab_focus()
			_drag_point = -1
			if edit_points:
				for index in blend_space.points.size():
					var point: Resource = blend_space.points[index]
					if point != null and point.position.is_finite() and to_screen(point.position).distance_to(event.position) <= 14.0:
						_drag_point = index
						_drag_position = point.position
						selected_point = index
						point_selected.emit(index)
						break
			_preview_drag = not edit_points
			if _preview_drag: _set_preview(from_screen(event.position))
		elif _drag_point >= 0:
			var index := _drag_point
			_drag_point = -1
			point_moved.emit(index, _drag_position)
			queue_redraw()
		else:
			_preview_drag = false
		accept_event()
	elif event is InputEventMouseMotion:
		if _drag_point >= 0:
			_drag_position = from_screen(event.position)
			queue_redraw()
		elif _preview_drag:
			_set_preview(from_screen(event.position))
		else: return
		accept_event()
	elif event is InputEventKey and event.pressed:
		var direction := Vector2.ZERO
		match event.keycode:
			KEY_LEFT: direction.x = -1.0
			KEY_RIGHT: direction.x = 1.0
			KEY_UP: direction.y = 1.0
			KEY_DOWN: direction.y = -1.0
		if direction.is_zero_approx(): return
		_set_preview(preview_position + direction * (blend_space.max_position - blend_space.min_position) * (0.05 if event.shift_pressed else 0.01))
		accept_event()


func _set_preview(value: Vector2) -> void:
	preview_position = value.clamp(blend_space.min_position, blend_space.max_position)
	preview_changed.emit(preview_position)
	queue_redraw()
