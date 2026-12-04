@tool
extends VBoxContainer
## Drawer transition view combining inline transition settings, condition rule
## editing, validation feedback, and read-only animation blend summary.

const Edge = preload("res://addons/projectx_fsm/resources/transition.gd")
const Rules = preload("res://addons/projectx_fsm/resources/transition_rules.gd")
const ConditionGroup = preload("res://addons/projectx_fsm/resources/conditions/condition_group.gd")
const SystemState = preload("res://addons/projectx_fsm/resources/behaviors/system_state.gd")
const ConditionEditor = preload("res://addons/projectx_fsm/editor/transition_condition_editor.gd")
const BlendPreview = preload("res://addons/projectx_fsm/editor/transition_preview.gd")
const WorkspaceTheme = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")

const VALIDATION_MESSAGES := {
	"Event condition needs an event name": "事件条件未填写事件名称",
	"System state condition needs a valid state": "系统状态条件选择了无效状态",
	"Action phase condition needs at least one phase": "动作阶段条件请至少选择一个阶段",
	"Action phase condition contains an invalid phase": "动作阶段条件包含无效的动作阶段",
	"Action tag condition needs a tag": "存在TAG条件未选择指定的 TAG",
	"Action tag condition requires the ProjectX Tags addon": "存在TAG条件需要安装 ProjectX Tags 插件",
	"Input condition needs an input action": "按键按下条件未选择目标按键",
	"Ground distance condition needs a valid comparison operator": "距离地面高度条件选择了无效的比较方式",
	"Ground distance must be finite and nonnegative": "距离地面高度必须为大于或等于 0 的有限数值",
	"Playback duration condition needs a valid mode": "动画播放时长条件选择了无效的模式",
	"Playback duration condition needs a valid comparison operator": "动画播放时长条件选择了无效的比较方式",
	"Playback duration percentage must be between 0 and 1": "非循环动画的播放时长百分比必须在 0 到 1（0%～100%）之间",
	"Playback duration seconds must be finite and nonnegative": "循环动画的播放时长必须为大于或等于 0 的有限秒数",
	"Invalid transition condition type": "存在无效的转换条件类型",
	"Condition key is required": "数值或标签判断未填写参数键名",
	"Ordered comparisons require a numeric value": "大小比较（< / <= / > / >=）仅支持整数或小数类型",
	"Condition float value must be finite": "小数比较值必须为有限数值",
	"NOT requires exactly one child": "取反 (NOT) 条件组合必须恰好包含 1 个子条件",
	"ANY requires at least one child": "任一满足 (ANY) 条件组合至少需要 1 个子条件",
	"Cyclic condition group": "存在循环引用的条件组合",
	"Null child condition": "条件组合中包含空的子条件",
}

var edge: Edge
var definition: Resource
var entity_profile_provider: Callable
var apply_edit: Callable
var inspect_condition: Callable

var _source: Label
var _target: Label
var _priority_spin: SpinBox
var _allow_self_check: CheckBox
var _condition_editor: ConditionEditor
var _validation_panel: PanelContainer
var _validation_label: Label
var _preview: Control
var _connected_definition: Resource
var _syncing_ui: bool = false


func _enter_tree() -> void:
	_reconnect_definition()
	if is_instance_valid(_source):
		_refresh(false)


func _ready() -> void:
	name = "TransitionConfiguration"
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 4)

	var endpoints_card := PanelContainer.new()
	endpoints_card.name = "TransitionEndpointsBar"
	endpoints_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	endpoints_card.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.SURFACE, WorkspaceTheme.BORDER_SUBTLE, 5, Vector2(6, 3)))
	add_child(endpoints_card)
	var endpoints := HBoxContainer.new()
	endpoints.add_theme_constant_override("separation", 6)
	endpoints_card.add_child(endpoints)
	_source = _endpoint(endpoints, "TransitionSource", HORIZONTAL_ALIGNMENT_LEFT)
	var arrow := Label.new()
	arrow.text = "→"
	arrow.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	arrow.add_theme_font_size_override("font_size", 12)
	arrow.add_theme_color_override("font_color", WorkspaceTheme.ACCENT)
	endpoints.add_child(arrow)
	_target = _endpoint(endpoints, "TransitionTarget", HORIZONTAL_ALIGNMENT_RIGHT)

	_build_settings_strip()

	_condition_editor = ConditionEditor.new()
	_condition_editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_condition_editor.configure(edge, definition, {
		"apply_edit": apply_edit,
		"entity_profile_provider": entity_profile_provider,
		"inspect_resource": inspect_condition,
	})
	_condition_editor.edited.connect(_on_condition_edited)
	add_child(_condition_editor)

	_validation_panel = PanelContainer.new()
	_validation_panel.name = "TransitionConditionValidationPanel"
	_validation_panel.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.DANGER_SOFT, WorkspaceTheme.DANGER.darkened(0.15), WorkspaceTheme.RADIUS_MD, Vector2(8, 6)))
	_validation_panel.visible = false
	add_child(_validation_panel)

	_validation_label = Label.new()
	_validation_label.name = "TransitionConditionValidationLabel"
	_validation_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_validation_label.add_theme_font_size_override("font_size", 11)
	_validation_label.add_theme_color_override("font_color", WorkspaceTheme.DANGER)
	_validation_panel.add_child(_validation_label)

	var preview_sep := HSeparator.new()
	preview_sep.add_theme_constant_override("separation", 4)
	add_child(preview_sep)

	_preview = BlendPreview.new()
	_preview.edge = edge
	_preview.definition = definition
	_preview.entity_profile_provider = entity_profile_provider
	add_child(_preview)

	_reconnect_definition()
	_refresh(true)


func _exit_tree() -> void:
	commit_pending_edits()
	_disconnect_definition()
	if is_instance_valid(_condition_editor):
		_condition_editor.dispose()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		commit_pending_edits()
		_disconnect_definition()
		if is_instance_valid(_condition_editor):
			_condition_editor.dispose()


func _reconnect_definition() -> void:
	if _connected_definition == definition and is_instance_valid(_connected_definition) \
			and _connected_definition.has_signal("changed") \
			and _connected_definition.changed.is_connected(_on_definition_changed):
		return
	_disconnect_definition()
	if definition != null and is_instance_valid(definition) and definition.has_signal("changed"):
		_connected_definition = definition
		if not definition.changed.is_connected(_on_definition_changed):
			definition.changed.connect(_on_definition_changed, CONNECT_DEFERRED)


func _disconnect_definition() -> void:
	if _connected_definition != null and is_instance_valid(_connected_definition):
		if _connected_definition.changed.is_connected(_on_definition_changed):
			_connected_definition.changed.disconnect(_on_definition_changed)
	_connected_definition = null


func _on_definition_changed() -> void:
	if not is_inside_tree() or is_queued_for_deletion():
		return
	_refresh(false)


func _endpoint(parent: Control, control_name: String, alignment: HorizontalAlignment) -> Label:
	var value := Label.new()
	value.name = control_name
	value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	value.horizontal_alignment = alignment
	value.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	value.add_theme_font_size_override("font_size", 12)
	value.add_theme_color_override("font_color", WorkspaceTheme.TEXT)
	parent.add_child(value)
	return value


func _build_settings_strip() -> void:
	var settings_panel := PanelContainer.new()
	settings_panel.name = "TransitionSettingsStrip"
	settings_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	settings_panel.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.SURFACE, WorkspaceTheme.BORDER_SUBTLE, 5, Vector2(6, 3)))
	add_child(settings_panel)

	var settings_row := HFlowContainer.new()
	settings_row.add_theme_constant_override("h_separation", 10)
	settings_row.add_theme_constant_override("v_separation", 3)
	settings_panel.add_child(settings_row)

	var prio_box := HBoxContainer.new()
	prio_box.add_theme_constant_override("separation", 6)
	settings_row.add_child(prio_box)

	var prio_label := Label.new()
	prio_label.text = "优先级"
	prio_label.theme_type_variation = "SectionTitle"
	prio_label.add_theme_font_size_override("font_size", 12)
	prio_label.tooltip_text = "数值越大越优先触发；相同优先级按转换标识排序。"
	prio_box.add_child(prio_label)

	_priority_spin = SpinBox.new()
	_priority_spin.name = "ConditionPrioritySpin"
	_priority_spin.min_value = -10000.0
	_priority_spin.max_value = 10000.0
	_priority_spin.step = 1.0
	_priority_spin.rounded = true
	_priority_spin.allow_lesser = true
	_priority_spin.allow_greater = true
	_priority_spin.custom_minimum_size = Vector2(70, 22)
	_priority_spin.tooltip_text = "转换优先级（整数，数值越大越优先）。"
	_priority_spin.value_changed.connect(_on_priority_changed)
	prio_box.add_child(_priority_spin)

	_allow_self_check = CheckBox.new()
	_allow_self_check.name = "ConditionAllowSelfCheck"
	_allow_self_check.text = "允许自身重入"
	_allow_self_check.add_theme_font_size_override("font_size", 12)
	_allow_self_check.tooltip_text = "允许目标状态与当前状态相同时触发退出并重新进入。"
	_allow_self_check.toggled.connect(_on_allow_self_toggled)
	settings_row.add_child(_allow_self_check)


func _refresh(force: bool = false) -> void:
	if edge == null or not is_instance_valid(_source):
		return
	var source_name := _state_name(edge.source)
	var target_name := _state_name(edge.target)
	_source.text = source_name
	_target.text = target_name
	_source.tooltip_text = "来源：" + source_name
	_target.tooltip_text = "目标：" + target_name

	_syncing_ui = true
	if is_instance_valid(_priority_spin) and (force or not _priority_spin.get_line_edit().has_focus()):
		_priority_spin.set_value_no_signal(edge.priority)
	if is_instance_valid(_allow_self_check):
		_allow_self_check.set_pressed_no_signal(edge.allow_self)
	_syncing_ui = false

	if is_instance_valid(_condition_editor):
		_condition_editor.edge = edge
		_condition_editor.definition = definition
		_condition_editor.refresh(force)
	if is_instance_valid(_preview):
		_preview.edge = edge
		_preview.definition = definition
		_preview.refresh_configuration(force)
	_sync_validation()


func commit_pending_edits() -> void:
	if is_instance_valid(_priority_spin) and is_instance_valid(_priority_spin.get_line_edit()) and _priority_spin.get_line_edit().has_focus():
		_priority_spin.apply()
	if is_instance_valid(_condition_editor):
		_condition_editor.commit_pending_edits()


func refresh_tags() -> void:
	if is_instance_valid(_condition_editor):
		_condition_editor.refresh_tags()
	_sync_validation()


func refresh_input_map() -> void:
	if is_instance_valid(_condition_editor):
		_condition_editor.refresh_input_map()
	_sync_validation()


func _on_condition_edited() -> void:
	if not is_inside_tree() or is_queued_for_deletion():
		return
	_refresh(false)


func _on_priority_changed(value: float) -> void:
	if _syncing_ui or edge == null or not is_instance_valid(_condition_editor):
		return
	var next_priority := roundi(value)
	if next_priority != edge.priority:
		_condition_editor.commit_object_edit(edge, {"priority": next_priority}, "修改转换优先级")


func _on_allow_self_toggled(enabled: bool) -> void:
	if _syncing_ui or edge == null or not is_instance_valid(_condition_editor):
		return
	if enabled != edge.allow_self:
		_condition_editor.commit_object_edit(edge, {"allow_self": enabled}, "修改自身重入")


func _sync_validation() -> void:
	if not is_instance_valid(_validation_panel):
		return
	if edge == null:
		_validation_panel.visible = false
		return
	var errors := _validate_edge(edge)
	if errors.is_empty():
		_validation_panel.visible = false
		return
	var lines: PackedStringArray = []
	for err in errors:
		if err.begins_with("Input condition references an unknown action: "):
			var unknown_action := err.trim_prefix("Input condition references an unknown action: ")
			lines.append("• 按键按下条件引用了未开放或不存在的按键：%s" % unknown_action)
		elif err.begins_with("Action tag condition references a missing tag: "):
			var missing_tag := err.trim_prefix("Action tag condition references a missing tag: ")
			lines.append("• 存在TAG条件引用了已删除或无效的 TAG：%s" % missing_tag)
		elif err.begins_with("Parameter condition '"):
			lines.append("• " + _format_schema_mismatch_error(err))
		else:
			lines.append("• " + VALIDATION_MESSAGES.get(err, err))
	_validation_label.text = "\n".join(lines)
	_validation_panel.visible = true


static func _format_schema_mismatch_error(err: String) -> String:
	var body := err.trim_prefix("Parameter condition '")
	var uses_idx := body.find("' uses ")
	var defines_idx := body.find(" but blackboard defines ")
	if uses_idx < 0 or defines_idx < 0:
		return err
	var key_name := body.left(uses_idx)
	var cond_type := _localize_type_token(body.substr(uses_idx + 7, defines_idx - (uses_idx + 7)))
	var schema_type := _localize_type_token(body.substr(defines_idx + 24))
	return "黑板参数「%s」的比较类型为「%s」，但共享黑板定义为「%s」（运行时将恒为假）" % [key_name, cond_type, schema_type]


static func _localize_type_token(token: String) -> String:
	match token:
		"bool": return "布尔"
		"int": return "整数"
		"float": return "小数"
		"String": return "文本"
	return token


func _schema_fields() -> Dictionary:
	if not entity_profile_provider.is_valid():
		return {}
	var profile: Resource = entity_profile_provider.call()
	var schema: Resource = profile.get("blackboard_schema") as Resource if profile != null else null
	if schema == null:
		return {}
	var fields: Variant = schema.get("fields")
	return fields if fields is Dictionary else {}


func _validate_edge(target_edge: Edge) -> PackedStringArray:
	var errors := PackedStringArray()
	var fields := _schema_fields()
	if target_edge.rules != null:
		if target_edge.rules.mode not in [Rules.Mode.ALL, Rules.Mode.ANY]:
			errors.append("转换条件组合方式无效")
		for cond in target_edge.rules.conditions:
			if cond == null:
				errors.append("转换包含空的条件项")
			else:
				_validate_condition_tree(cond, fields, {}, errors)
	else:
		if target_edge.trigger == Edge.Trigger.EVENT and target_edge.event_name.is_empty():
			errors.append("Event condition needs an event name")
		if target_edge.interrupt == Edge.Interrupt.REQUIRE_TAG and target_edge.required_tag.is_empty():
			errors.append("Action tag condition needs a tag")
		if target_edge.interrupt == Edge.Interrupt.REQUIRE_STATE and not SystemState.is_valid(target_edge.required_state):
			errors.append("System state condition needs a valid state")
		if target_edge.condition != null:
			_validate_condition_tree(target_edge.condition, fields, {}, errors)
	return errors


func _validate_condition_tree(condition: Resource, fields: Dictionary, ancestors: Dictionary, errors: PackedStringArray) -> void:
	var cid := condition.get_instance_id()
	if ancestors.has(cid):
		errors.append("Cyclic condition group")
		return
	var next_ancestors := ancestors.duplicate()
	next_ancestors[cid] = true
	if condition.has_method("validate"):
		errors.append_array(condition.validate())
	if not fields.is_empty() and condition.has_method("validate_against_schema"):
		errors.append_array(condition.validate_against_schema(fields))
	if condition is ConditionGroup:
		for child in (condition as ConditionGroup).children:
			if child == null:
				errors.append("Null child condition")
			else:
				_validate_condition_tree(child, fields, next_ancestors, errors)


func _state_name(id: StringName) -> String:
	if id.is_empty(): return "AnyState"
	var state: Resource = definition.find_state(id) if definition != null else null
	if state == null: return "已失效状态"
	return state.display_name if not state.display_name.is_empty() else "未命名状态"
