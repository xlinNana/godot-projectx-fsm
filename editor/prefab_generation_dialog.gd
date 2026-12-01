@tool
extends ConfirmationDialog
## Collects the small set of project choices before creating a standalone scene.
## The generator owns validation and saving; this dialog never edits the source.

const Generator = preload("res://addons/projectx_fsm/editor/entity_prefab_generator.gd")

signal generated(result: Dictionary)

var source_field: LineEdit
var directory_field: LineEdit
var fsm_directory_field: LineEdit
var blueprint_directory_field: LineEdit
var name_field: LineEdit
var template_picker: OptionButton
var radius_field: SpinBox
var height_field: SpinBox
var speed_field: SpinBox
var fsm_picker: EditorResourcePicker
var object_blueprint_picker: EditorResourcePicker
var last_result: Dictionary = {}

var _generator: RefCounted = Generator.new()
var _directory_dialog: EditorFileDialog
var _directory_target: LineEdit
var _directory_browse_buttons: Dictionary = {}
var _target_label: Label
var _fsm_target_label: Label
var _blueprint_target_label: Label
var _status_label: Label
var _advanced_box: VBoxContainer
var _advanced_toggle: CheckButton
var _character_box: GridContainer
var _template_note: Label
var _built: bool = false


func _ready() -> void:
	_build_ui()


func _build_ui() -> void:
	if _built: return
	_built = true
	title = "一键生成实体配置"
	min_size = Vector2i(680, 0)
	dialog_hide_on_ok = false
	get_ok_button().text = "生成预制体"
	get_cancel_button().text = "取消"
	confirmed.connect(_on_confirmed)
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 12)
	add_child(content)
	var fields := GridContainer.new()
	fields.columns = 2
	fields.add_theme_constant_override("h_separation", 12)
	fields.add_theme_constant_override("v_separation", 10)
	content.add_child(fields)
	_add_caption(fields, "源模型")
	source_field = LineEdit.new()
	source_field.editable = false
	source_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fields.add_child(source_field)
	_add_caption(fields, "生成模板")
	template_picker = OptionButton.new()
	template_picker.add_item("普通实体（逻辑 / 表现）")
	template_picker.add_item("物理角色（碰撞 / 移动）")
	template_picker.item_selected.connect(_template_changed)
	fields.add_child(template_picker)
	_add_caption(fields, "预制体目录")
	directory_field = _add_directory_field(fields, "res://Assets/Prefabs", "选择预制体目录")
	_add_caption(fields, "FSM 目录")
	fsm_directory_field = _add_directory_field(fields, "res://Assets/FSM", "选择 FSM 目录")
	_add_caption(fields, "蓝图目录")
	blueprint_directory_field = _add_directory_field(fields, "res://Assets/Blueprints", "选择对象蓝图目录")
	_add_caption(fields, "实体名称")
	name_field = LineEdit.new()
	name_field.placeholder_text = "例如 Goblin"
	name_field.tooltip_text = "生成同名 .tscn 场景；无需填写扩展名。"
	name_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_field.text_changed.connect(_fields_changed)
	fields.add_child(name_field)
	_character_box = GridContainer.new()
	_character_box.columns = 2
	_character_box.add_theme_constant_override("h_separation", 12)
	_character_box.add_theme_constant_override("v_separation", 6)
	content.add_child(_character_box)
	radius_field = _add_number(_character_box, "胶囊半径（米）", 0.35, 0.01, 100.0)
	height_field = _add_number(_character_box, "胶囊高度（米）", 1.7, 0.02, 200.0)
	speed_field = _add_number(_character_box, "默认移动速度（米 / 秒）", 4.5, 0.0, 100.0)
	_template_note = _add_note(content, "")
	var outputs := VBoxContainer.new()
	outputs.add_theme_constant_override("separation", 4)
	content.add_child(outputs)
	_target_label = _add_note(outputs, "")
	_fsm_target_label = _add_note(outputs, "")
	_blueprint_target_label = _add_note(outputs, "")
	_advanced_toggle = CheckButton.new()
	_advanced_toggle.text = "可选行为资源（留空自动创建）"
	_advanced_toggle.toggled.connect(_toggle_advanced)
	content.add_child(_advanced_toggle)
	_advanced_box = VBoxContainer.new()
	_advanced_box.add_theme_constant_override("separation", 8)
	_advanced_box.visible = false
	content.add_child(_advanced_box)
	fsm_picker = _add_resource_picker(_advanced_box, "FSM", "PXFsmDefinition")
	object_blueprint_picker = _add_resource_picker(_advanced_box, "对象蓝图", "PXBlueprintGraph")
	fsm_picker.resource_changed.connect(_behavior_resource_changed)
	object_blueprint_picker.resource_changed.connect(_behavior_resource_changed)
	_add_note(_advanced_box, "已有独立资源保留文件引用；新建或内嵌资源保存到指定目录。行为所需的能力组件可在预制体中配置。")
	_add_note(content, "预制体统一管理对象配置，共享黑板内嵌随预制体保存。\n新建 FSM 和对象蓝图分别保存为独立 .tres 文件。")
	_status_label = _add_note(content, "")
	_status_label.add_theme_color_override("font_color", Color(1.0, 0.45, 0.4))
	_status_label.visible = false
	_directory_dialog = EditorFileDialog.new()
	_directory_dialog.title = "选择预制体输出目录"
	_directory_dialog.access = EditorFileDialog.ACCESS_RESOURCES
	_directory_dialog.file_mode = EditorFileDialog.FILE_MODE_OPEN_DIR
	_directory_dialog.dir_selected.connect(_directory_selected)
	add_child(_directory_dialog)
	_template_changed(0)
	_fields_changed("")


func _add_number(parent: Control, caption: String, initial: float, minimum: float, maximum: float) -> SpinBox:
	_add_caption(parent, caption)
	var field := SpinBox.new()
	field.min_value = minimum
	field.max_value = maximum
	field.step = 0.01
	field.value = initial
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(field)
	return field


func _template_changed(index: int) -> void:
	_character_box.visible = index == 1
	_update_speed_field()
	reset_size()


func _update_speed_field() -> void:
	if speed_field == null: return
	var uses_default_fsm := fsm_picker == null or fsm_picker.edited_resource == null
	speed_field.editable = uses_default_fsm
	speed_field.tooltip_text = "仅用于自动创建的移动动作。已有 FSM 保持不变，请在动作中配置移动策略区间。" if not uses_default_fsm else "自动创建的移动动作使用此速度；可在动作时间轴的移动策略中调整。"
	_template_note.text = "仅生成模型与行为配置，不包含碰撞、移动或输入控制。需要作为可移动角色使用时请选择物理角色模板。"
	if template_picker.selected == 1:
		_template_note.text = "包含碰撞体、移动组件和只读移动反馈。控制权由场景分配，不自动接管键盘。\n生成后在 Entity 子节点配置模型、FSM 和蓝图。"
		_template_note.text += "默认 FSM 支持输入移动，动画需自行绑定。" if uses_default_fsm else "已选 FSM 保持不变，请在需要移动的动作中配置移动策略区间。"


func _add_directory_field(parent: Control, default_directory: String, dialog_title: String) -> LineEdit:
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(row)
	var field := LineEdit.new()
	field.text = default_directory
	field.tooltip_text = "项目内的 res:// 目录；不存在时会自动创建。"
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field.text_changed.connect(_fields_changed)
	row.add_child(field)
	var browse := Button.new()
	browse.text = "浏览…"
	browse.pressed.connect(_browse_directory.bind(field, dialog_title))
	row.add_child(browse)
	_directory_browse_buttons[field] = browse
	return field


func _add_caption(parent: Control, text: String) -> void:
	var label := Label.new()
	label.text = text
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.custom_minimum_size.x = 88
	parent.add_child(label)


func _add_note(parent: Control, text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size.x = 600
	parent.add_child(label)
	return label


func _add_resource_picker(parent: Control, caption: String, resource_type: String) -> EditorResourcePicker:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	parent.add_child(row)
	_add_caption(row, caption)
	var picker := EditorResourcePicker.new()
	picker.base_type = resource_type
	picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(picker)
	return picker


func open_for_source(path: String) -> void:
	_build_ui()
	last_result = {}
	source_field.text = path
	source_field.tooltip_text = path
	name_field.text = path.get_file().get_basename()
	fsm_picker.edited_resource = null
	object_blueprint_picker.edited_resource = null
	template_picker.select(0)
	radius_field.value = 0.35
	height_field.value = 1.7
	speed_field.value = 4.5
	_template_changed(0)
	_advanced_toggle.button_pressed = false
	_advanced_box.visible = false
	_status_label.text = ""
	_status_label.visible = false
	_fields_changed("")
	popup_centered(Vector2i(720, 0))
	name_field.grab_focus()
	name_field.select_all()


func _toggle_advanced(visible: bool) -> void:
	_advanced_box.visible = visible
	reset_size()


func _fields_changed(_value: String) -> void:
	if not is_instance_valid(_target_label): return
	var directory := directory_field.text.strip_edges()
	var entity_name := name_field.text.strip_edges()
	var fsm_path := _independent_resource_path(fsm_picker.edited_resource)
	var blueprint_path := _independent_resource_path(object_blueprint_picker.edited_resource)
	_set_directory_reused(fsm_directory_field, not fsm_path.is_empty())
	_set_directory_reused(blueprint_directory_field, not blueprint_path.is_empty())
	_target_label.text = "预制体：%s" % directory.path_join(entity_name + ".tscn")
	_fsm_target_label.text = "FSM（保留引用）：%s" % fsm_path if not fsm_path.is_empty() \
		else "FSM：%s" % fsm_directory_field.text.strip_edges().path_join(entity_name + "_fsm.tres")
	_blueprint_target_label.text = "对象蓝图（保留引用）：%s" % blueprint_path if not blueprint_path.is_empty() \
		else "对象蓝图：%s" % blueprint_directory_field.text.strip_edges().path_join(entity_name + "_blueprint.tres")
	get_ok_button().disabled = directory.is_empty() or entity_name.is_empty() \
		or (fsm_path.is_empty() and fsm_directory_field.text.strip_edges().is_empty()) \
		or (blueprint_path.is_empty() and blueprint_directory_field.text.strip_edges().is_empty())
	if is_instance_valid(_status_label): _status_label.visible = false


func _independent_resource_path(resource: Resource) -> String:
	return resource.resource_path if _generator.is_external_behavior(resource) else ""


func _set_directory_reused(field: LineEdit, reused: bool) -> void:
	field.editable = not reused
	field.tooltip_text = "已绑定独立文件，保留原文件引用。" if reused else "项目内的 res:// 目录；不存在时会自动创建。"
	var browse: Button = _directory_browse_buttons[field]
	browse.disabled = reused


func _behavior_resource_changed(_resource: Resource) -> void:
	_update_speed_field()
	_fields_changed("")


func _browse_directory(field: LineEdit, dialog_title: String) -> void:
	if not field.editable: return
	_directory_target = field
	_directory_dialog.title = dialog_title
	var directory := field.text.strip_edges()
	_directory_dialog.current_dir = directory if DirAccess.dir_exists_absolute(directory) else "res://"
	_directory_dialog.popup_centered_ratio(0.7)


func _directory_selected(directory: String) -> void:
	if not is_instance_valid(_directory_target): return
	_directory_target.text = directory
	_fields_changed(directory)


func _on_confirmed() -> void:
	get_ok_button().disabled = true
	last_result = _generator.generate(source_field.text, directory_field.text.strip_edges(), name_field.text.strip_edges(), {
		"fsm_definition": fsm_picker.edited_resource,
		"object_blueprint": object_blueprint_picker.edited_resource,
	}, {
		"fsm_directory": fsm_directory_field.text.strip_edges(),
		"blueprint_directory": blueprint_directory_field.text.strip_edges(),
	}, {"enabled": true, "radius": radius_field.value, "height": height_field.value,
		"move_speed": speed_field.value} if template_picker.selected == 1 else {})
	get_ok_button().disabled = false
	if not last_result.get("ok", false):
		_status_label.text = last_result.get("error", "生成失败，请检查源模型和输出目录。")
		_status_label.visible = true
		reset_size()
		return
	hide()
	generated.emit(last_result)
