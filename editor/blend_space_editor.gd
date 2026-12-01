@tool
extends VBoxContainer
## Authored blend data uses the document history. Preview values stay local.

const Canvas = preload("res://addons/projectx_fsm/editor/blend_space_canvas.gd")
const Preview = preload("res://addons/projectx_fsm/editor/animation_preview.gd")
const Catalog = preload("res://addons/projectx_fsm/editor/animation_catalog.gd")
const Signature = preload("res://addons/projectx_fsm/editor/document_signature.gd")
const Point = preload("res://addons/projectx_fsm/resources/blend_point_2d.gd")
signal timeline_requested
signal save_requested
signal undo_requested(redo: bool)
var state: Resource
var entity_profile: Resource
var apply_edit: Callable
var canvas: Control
var preview: Control
var preview_position := Vector2.ZERO
var _key := ""
var _selected := -1
var _x_parameter: OptionButton
var _y_parameter: OptionButton
var _point_choice: OptionButton
var _animation_choice: OptionButton
var _point_x: SpinBox
var _point_y: SpinBox
var _preview_x: SpinBox
var _preview_y: SpinBox
var _bounds: Array[SpinBox] = []
var _status: Label
var _parameter_keys: Array[StringName] = []
var _animation_names := PackedStringArray()
var _delete: Button
var _refresh_elapsed := 0.0


func _ready() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	var toolbar := HFlowContainer.new()
	add_child(toolbar)
	_button(toolbar, "保存 FSM", "SaveBlendSpace", func() -> void: save_requested.emit())
	_button(toolbar, "撤销", "UndoBlendSpace", func() -> void: undo_requested.emit(false))
	_button(toolbar, "重做", "RedoBlendSpace", func() -> void: undo_requested.emit(true))
	_button(toolbar, "编辑动作时间轴", "EditBlendTimeline", func() -> void: timeline_requested.emit())
	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(split)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size.x = 300
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	split.add_child(scroll)
	var settings := VBoxContainer.new()
	settings.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(settings)
	_x_parameter = _parameter(settings, "X 黑板参数", "BlendXParameter", true)
	_y_parameter = _parameter(settings, "Y 黑板参数", "BlendYParameter", false)
	var bounds := GridContainer.new()
	bounds.columns = 2
	settings.add_child(bounds)
	for label in ["X 最小值", "Y 最小值", "X 最大值", "Y 最大值"]:
		var spin := _number(bounds, label, label)
		_bounds.append(spin)
		spin.value_changed.connect(func(_value: float) -> void: _commit_bounds())
	_label(settings, "动画采样点")
	_point_choice = OptionButton.new()
	_point_choice.name = "BlendPointChoice"
	_point_choice.item_selected.connect(func(index: int) -> void: _select_point(index))
	settings.add_child(_point_choice)
	var point_row := HBoxContainer.new()
	settings.add_child(point_row)
	_point_x = _number(point_row, "X", "BlendPointX")
	_point_y = _number(point_row, "Y", "BlendPointY")
	_point_x.value_changed.connect(func(_value: float) -> void: _move_point(_selected, Vector2(_point_x.value, _point_y.value)))
	_point_y.value_changed.connect(func(_value: float) -> void: _move_point(_selected, Vector2(_point_x.value, _point_y.value)))
	_animation_choice = OptionButton.new()
	_animation_choice.name = "BlendPointAnimation"
	_animation_choice.item_selected.connect(_bind_animation)
	settings.add_child(_animation_choice)
	var actions := HBoxContainer.new()
	settings.add_child(actions)
	_button(actions, "添加采样点", "AddBlendPoint", _add_point)
	_delete = _button(actions, "删除采样点", "DeleteBlendPoint", _delete_point)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	settings.add_child(_status)
	var right := VSplitContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(right)
	var coordinates := VBoxContainer.new()
	right.add_child(coordinates)
	var mode := CheckButton.new()
	mode.text = "编辑采样点位置"
	mode.name = "EditBlendPoints"
	mode.toggled.connect(func(enabled: bool) -> void: canvas.edit_points = enabled)
	coordinates.add_child(mode)
	canvas = Canvas.new()
	canvas.name = "BlendCoordinates"
	canvas.preview_changed.connect(set_preview_position)
	canvas.point_selected.connect(_select_point)
	canvas.point_moved.connect(_move_point)
	coordinates.add_child(canvas)
	var row := HBoxContainer.new()
	coordinates.add_child(row)
	_preview_x = _number(row, "预览 X", "PreviewBlendX")
	_preview_y = _number(row, "预览 Y", "PreviewBlendY")
	_preview_x.value_changed.connect(func(_value: float) -> void: set_preview_position(Vector2(_preview_x.value, _preview_y.value)))
	_preview_y.value_changed.connect(func(_value: float) -> void: set_preview_position(Vector2(_preview_x.value, _preview_y.value)))
	preview = Preview.new()
	preview.minimum_view_size = Vector2(300, 200)
	right.add_child(preview)
	var progress := HSlider.new()
	progress.name = "BlendPreviewFrame"
	progress.step = 0.1
	add_child(progress)
	progress.value_changed.connect(func(value: float) -> void:
		preview.playing = false
		preview.seek(value))
	preview.frame_changed.connect(func(value: float) -> void:
		progress.max_value = state.action.total_frames if state != null and state.action != null else 1
		progress.set_value_no_signal(value))
	refresh(true)


func _button(parent: Node, text: String, control_name: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.name = control_name
	button.pressed.connect(callback)
	parent.add_child(button)
	return button


func _label(parent: Node, text: String) -> void:
	var label := Label.new()
	label.text = text
	parent.add_child(label)


func _number(parent: Node, label: String, control_name: String) -> SpinBox:
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(column)
	_label(column, label)
	var spin := SpinBox.new()
	spin.name = control_name
	spin.min_value = -10000.0
	spin.max_value = 10000.0
	spin.step = 0.01
	spin.allow_greater = true
	spin.allow_lesser = true
	spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_child(spin)
	return spin


func _parameter(parent: Node, label: String, control_name: String, x_axis: bool) -> OptionButton:
	_label(parent, label)
	var choices := OptionButton.new()
	choices.name = control_name
	choices.item_selected.connect(func(index: int) -> void:
		if state == null or state.blend_space == null or index >= _parameter_keys.size(): return
		_commit(state.blend_space, {"x_parameter" if x_axis else "y_parameter": _parameter_keys[index]}, "绑定混合坐标参数"))
	parent.add_child(choices)
	return choices


func configure(value: Resource, profile: Resource, edit: Callable) -> void:
	state = value
	entity_profile = profile
	apply_edit = edit
	refresh(true)


func refresh(force: bool = false) -> void:
	if not is_instance_valid(canvas) or state == null or state.blend_space == null: return
	var space: Resource = state.blend_space
	var fields: Dictionary = entity_profile.blackboard_schema.fields if entity_profile != null and entity_profile.blackboard_schema != null else {}
	var catalog: Dictionary = Catalog.snapshot(entity_profile) if entity_profile != null else {"names": [], "error": "请先选择对象上下文"}
	var key := Signature.signature(state) + var_to_str(fields) + var_to_str(catalog)
	if not force and key == _key: return
	_key = key
	_parameter_keys.clear()
	for field in fields:
		if fields[field] is Dictionary and fields[field].get("type") in [TYPE_INT, TYPE_FLOAT]: _parameter_keys.append(StringName(field))
	_parameter_keys.sort()
	for choices in [_x_parameter, _y_parameter]:
		choices.clear()
		for field in _parameter_keys: choices.add_item(field)
	for entry in [[_x_parameter, space.x_parameter], [_y_parameter, space.y_parameter]]:
		var index := _parameter_keys.find(entry[1])
		if index < 0:
			entry[0].add_item("未配置数值字段 · " + String(entry[1]))
			index = _parameter_keys.size()
		entry[0].select(index)
	var values: Array = [space.min_position.x, space.min_position.y, space.max_position.x, space.max_position.y]
	for index in _bounds.size(): _bounds[index].set_value_no_signal(values[index] if is_finite(values[index]) else 0.0)
	_point_choice.clear()
	for index in space.points.size():
		var point: Resource = space.points[index]
		_point_choice.add_item("%s · %s" % [point.position, point.animation_name] if point != null else "无效采样点")
	_animation_names = PackedStringArray(catalog.get("names", []))
	_animation_choice.clear()
	for name in _animation_names: _animation_choice.add_item(name)
	canvas.blend_space = space
	_selected = clampi(_selected, 0, space.points.size() - 1) if not space.points.is_empty() else -1
	_select_point(_selected)
	var errors: PackedStringArray = space.validate()
	errors.append_array(space.validate_parameters(fields))
	if not String(catalog.get("error", "")).is_empty(): errors.append(catalog.error)
	_status.text = "\n".join(errors)
	_status.visible = not errors.is_empty()
	set_preview_position(preview_position, false)
	preview.set_entity_profile(entity_profile)
	preview.set_clip(state.action, space, preview_parameters())
	canvas.queue_redraw()


func preview_parameters() -> Dictionary:
	if state == null or state.blend_space == null: return {}
	return {state.blend_space.x_parameter: preview_position.x, state.blend_space.y_parameter: preview_position.y}


func set_preview_position(value: Vector2, resample: bool = true) -> void:
	if state == null or state.blend_space == null: return
	var space: Resource = state.blend_space
	if not space.min_position.is_finite() or not space.max_position.is_finite() or space.min_position.x >= space.max_position.x or space.min_position.y >= space.max_position.y: return
	var parameters := {space.x_parameter: value.x, space.y_parameter: value.y}
	var actual: Variant = space.read_position(parameters)
	if not actual is Vector2: return
	preview_position = actual
	canvas.preview_position = preview_position
	canvas.queue_redraw()
	_preview_x.set_value_no_signal(preview_position.x)
	_preview_y.set_value_no_signal(preview_position.y)
	if resample and is_instance_valid(preview): preview.set_preview_parameters(preview_parameters())


func _select_point(index: int) -> void:
	_selected = index
	canvas.selected_point = index
	canvas.queue_redraw()
	var valid: bool = state != null and index >= 0 and index < state.blend_space.points.size() and state.blend_space.points[index] != null
	_delete.disabled = state == null or index < 0 or index >= state.blend_space.points.size()
	_point_x.editable = valid
	_point_y.editable = valid
	_animation_choice.disabled = not valid
	if not valid: return
	var point: Resource = state.blend_space.points[index]
	while _animation_choice.item_count > _animation_names.size(): _animation_choice.remove_item(_animation_choice.item_count - 1)
	_point_choice.select(index)
	_point_x.set_value_no_signal(point.position.x if is_finite(point.position.x) else 0.0)
	_point_y.set_value_no_signal(point.position.y if is_finite(point.position.y) else 0.0)
	var animation_index := _animation_names.find(point.animation_name)
	if animation_index < 0:
		_animation_choice.add_item("动画失效 · " + String(point.animation_name))
		animation_index = _animation_names.size()
	_animation_choice.select(animation_index)


func _commit(resource: Resource, values: Dictionary, title: String) -> void:
	if apply_edit.is_valid():
		apply_edit.call(resource, values, title)
		refresh(true)


func _commit_bounds() -> void:
	if state == null or state.blend_space == null: return
	_commit(state.blend_space, {"min_position": Vector2(_bounds[0].value, _bounds[1].value), "max_position": Vector2(_bounds[2].value, _bounds[3].value)}, "修改混合空间坐标范围")


func _add_point() -> void:
	if state == null or state.blend_space == null: return
	var points: Array = state.blend_space.points.duplicate()
	var point := Point.new()
	point.position = preview_position
	if not _animation_names.is_empty(): point.animation_name = _animation_names[0]
	points.append(point)
	_selected = points.size() - 1
	_commit(state.blend_space, {"points": points}, "添加混合动画采样点")


func _delete_point() -> void:
	if state == null or state.blend_space == null or _selected < 0: return
	var points: Array = state.blend_space.points.duplicate()
	points.remove_at(_selected)
	_commit(state.blend_space, {"points": points}, "删除混合动画采样点")


func _move_point(index: int, value: Vector2) -> void:
	if state == null or state.blend_space == null or index < 0 or index >= state.blend_space.points.size(): return
	var points: Array = state.blend_space.points.duplicate()
	var previous: Resource = points[index]
	if previous == null or previous.position.is_equal_approx(value): return
	var point: Resource = previous.duplicate()
	point.position = value
	points[index] = point
	_commit(state.blend_space, {"points": points}, "移动混合动画采样点")


func _bind_animation(index: int) -> void:
	if state == null or state.blend_space == null or _selected < 0 or index >= _animation_names.size(): return
	var points: Array = state.blend_space.points.duplicate()
	var point: Resource = points[_selected].duplicate()
	point.animation_name = _animation_names[index]
	points[_selected] = point
	_commit(state.blend_space, {"points": points}, "绑定混合采样点动画")


func _process(delta: float) -> void:
	_refresh_elapsed += delta
	if visible and _refresh_elapsed >= 0.2:
		_refresh_elapsed = 0.0
		refresh()


func suspend() -> void:
	if is_instance_valid(preview):
		preview.playing = false
		preview.release_camera()
