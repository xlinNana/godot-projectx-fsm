@tool
extends Control
## XY inspection and one undoable edit per sample drag.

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
	for division in range(5):
		var ratio := division / 4.0
		draw_line(rect.position + Vector2(rect.size.x * ratio, 0), rect.position + Vector2(rect.size.x * ratio, rect.size.y), Color("354152"))
		draw_line(rect.position + Vector2(0, rect.size.y * ratio), rect.position + Vector2(rect.size.x, rect.size.y * ratio), Color("354152"))
	var positions := PackedVector2Array()
	for index in blend_space.points.size():
		var point: Resource = blend_space.points[index]
		if point == null or not point.position.is_finite(): continue
		positions.append(_drag_position if index == _drag_point else point.position)
	var triangles := Geometry2D.triangulate_delaunay(positions)
	for index in range(0, triangles.size(), 3):
		for edge in range(3):
			draw_line(to_screen(positions[triangles[index + edge]]), to_screen(positions[triangles[index + (edge + 1) % 3]]), Color("6384a0"), 1.0, true)
	var font := ThemeDB.fallback_font
	for index in blend_space.points.size():
		var point: Resource = blend_space.points[index]
		if point == null or not point.position.is_finite(): continue
		var at := to_screen(_drag_position if index == _drag_point else point.position)
		draw_circle(at, 7.0 if index == selected_point else 5.0, Color("f3bd6c") if index == selected_point else Color("6ebbe9"))
		draw_string(font, at + Vector2(10, -7), String(point.animation_name).trim_suffix("/Take 001"), HORIZONTAL_ALIGNMENT_LEFT, 180, 12, Color("c8d9e7"))
	var cursor := to_screen(preview_position.clamp(blend_space.min_position, blend_space.max_position))
	draw_line(cursor - Vector2(9, 0), cursor + Vector2(9, 0), Color("7cf0ad"), 2.0)
	draw_line(cursor - Vector2(0, 9), cursor + Vector2(0, 9), Color("7cf0ad"), 2.0)
	draw_arc(cursor, 5.0, 0.0, TAU, 24, Color("7cf0ad"), 1.5, true)
	draw_string(font, Vector2(rect.end.x - 10, rect.end.y + 25), "X", HORIZONTAL_ALIGNMENT_LEFT, -1, 14)
	draw_string(font, Vector2(rect.position.x - 24, rect.position.y + 8), "Y", HORIZONTAL_ALIGNMENT_LEFT, -1, 14)


func _panel() -> StyleBoxFlat:
	var panel := StyleBoxFlat.new()
	panel.bg_color = Color("18212c")
	panel.border_color = Color("567d9b") if has_focus() else Color("354152")
	panel.set_border_width_all(1)
	panel.set_corner_radius_all(6)
	return panel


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
