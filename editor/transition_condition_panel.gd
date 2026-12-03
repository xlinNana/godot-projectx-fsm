@tool
extends MarginContainer
## Standalone window content panel for editing FSM transition conditions,
## separated from the animation fusion preview in the main inspector sidebar.

const Edge = preload("res://addons/projectx_fsm/resources/transition.gd")
const Rules = preload("res://addons/projectx_fsm/resources/transition_rules.gd")
const ConditionGroup = preload("res://addons/projectx_fsm/resources/conditions/condition_group.gd")
const SystemState = preload("res://addons/projectx_fsm/resources/behaviors/system_state.gd")
const ConditionEditor = preload("res://addons/projectx_fsm/editor/transition_condition_editor.gd")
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

var _definition: Resource
var _edge: Edge
var _apply_edit: Callable
var _undo_redo: Object
var _on_changed: Callable
var _on_save: Callable
var _on_undo: Callable
var _on_redo: Callable
var _on_validate: Callable
var _can_undo: Callable
var _can_redo: Callable
var _entity_profile_provider: Callable
var _inspect_resource: Callable
var _on_select_transition: Callable

var _connected_definition: Resource
var _toolbar: HBoxContainer
var _transition_picker: OptionButton
var _save_button: Button
var _undo_button: Button
var _redo_button: Button
var _settings_panel: PanelContainer
var _priority_spin: SpinBox
var _allow_self_check: CheckBox
var _scroll: ScrollContainer
var _editor: VBoxContainer
var _validation_panel: PanelContainer
var _validation_label: Label
var _empty_state: CenterContainer
var _picker_edges: Array[Edge] = []
var _picker_signature: Array = []
var _syncing_ui := false


func _init() -> void:
	name = "TransitionConditionPanel"
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL


func _enter_tree() -> void:
	_reconnect_definition()
	if is_instance_valid(_editor):
		refresh(false)


func _ready() -> void:
	_ensure_ui()
	_reconnect_definition()
	refresh(true)


func _exit_tree() -> void:
	_disconnect_definition()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_disconnect_definition()


func prepare_for_reparent() -> void:
	commit_pending_edits()
	if is_instance_valid(_transition_picker):
		_transition_picker.get_popup().hide()
	if is_instance_valid(_editor) and _editor.has_method("prepare_for_reparent"):
		_editor.prepare_for_reparent()


func after_reparent() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_reconnect_definition()
	if is_instance_valid(_editor) and _editor.has_method("after_reparent"):
		_editor.after_reparent()
	if is_inside_tree() and is_instance_valid(_editor):
		refresh(false)


func dispose() -> void:
	commit_pending_edits()
	_disconnect_definition()
	if is_instance_valid(_editor) and _editor.has_method("dispose"):
		_editor.dispose()


func setup(context: Dictionary) -> void:
	_definition = context.get("definition", _definition)
	_apply_edit = context.get("apply_edit", Callable())
	_undo_redo = context.get("undo_redo", null)
	_on_changed = context.get("on_changed", Callable())
	_on_save = context.get("on_save", Callable())
	_on_undo = context.get("on_undo", Callable())
	_on_redo = context.get("on_redo", Callable())
	_on_validate = context.get("on_validate", Callable())
	_can_undo = context.get("can_undo", Callable())
	_can_redo = context.get("can_redo", Callable())
	_entity_profile_provider = context.get("entity_profile_provider", Callable())
	_inspect_resource = context.get("inspect_resource", Callable())
	_on_select_transition = context.get("on_select_transition", Callable())

	_ensure_ui()
	_reconnect_definition()
	_editor.configure(_edge, _definition, _editor_context())
	refresh(true)


func set_definition(definition: Resource) -> void:
	if _definition != definition:
		_definition = definition
		_picker_signature.clear()
		_reconnect_definition()
		if is_instance_valid(_editor):
			_editor.set_definition(_definition)
	refresh(true)


func set_transition(transition: Resource) -> void:
	var next_edge := transition as Edge
	if _edge != next_edge:
		_edge = next_edge
		if is_instance_valid(_editor):
			_editor.set_transition(_edge, false)
	refresh(true)


func get_transition() -> Resource:
	if _edge != null and _definition != null:
		var transitions: Variant = _definition.get("transitions")
		if transitions is Array and not transitions.has(_edge):
			_edge = null
	return _edge


func refresh(force: bool = false) -> void:
	_ensure_ui()
	if _edge != null and _definition != null:
		var transitions: Variant = _definition.get("transitions")
		if transitions is Array and not transitions.has(_edge):
			_edge = null
			_editor.set_transition(null)

	_sync_toolbar()
	var has_edge := _edge != null
	_settings_panel.visible = has_edge
	_scroll.visible = has_edge
	_empty_state.visible = not has_edge

	if not has_edge:
		_validation_panel.visible = false
		return

	_sync_settings(force)
	_editor.edge = _edge
	_editor.definition = _definition
	_editor.refresh(force)
	_sync_validation()


func refresh_tags() -> void:
	_ensure_ui()
	_editor.refresh_tags()
	_sync_validation()


func refresh_input_map() -> void:
	_ensure_ui()
	_editor.refresh_input_map()
	_sync_validation()


func commit_pending_edits() -> void:
	if is_instance_valid(_priority_spin) and _priority_spin.get_line_edit().has_focus():
		_priority_spin.apply()
	if is_instance_valid(_editor):
		_editor.commit_pending_edits()


func _editor_context() -> Dictionary:
	return {
		"apply_edit": _apply_edit,
		"undo_redo": _undo_redo,
		"on_changed": _on_changed,
		"entity_profile_provider": _entity_profile_provider,
		"inspect_resource": _inspect_resource,
	}


func _ensure_ui() -> void:
	if is_instance_valid(_editor):
		return
	theme = WorkspaceTheme.workspace()
	for side in ["left", "top", "right", "bottom"]:
		add_theme_constant_override("margin_" + side, 0)

	var bg := PanelContainer.new()
	bg.name = "ConditionPanelBackground"
	bg.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bg.size_flags_vertical = Control.SIZE_EXPAND_FILL
	bg.add_theme_stylebox_override("panel", WorkspaceTheme.flat_surface(WorkspaceTheme.BG))
	add_child(bg)

	var shell := VBoxContainer.new()
	shell.name = "ConditionPanelShell"
	shell.add_theme_constant_override("separation", 0)
	shell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	shell.size_flags_vertical = Control.SIZE_EXPAND_FILL
	bg.add_child(shell)

	var toolbar_strip := PanelContainer.new()
	toolbar_strip.name = "ConditionToolbarStrip"
	toolbar_strip.theme_type_variation = "ToolbarStrip"
	shell.add_child(toolbar_strip)

	_toolbar = HBoxContainer.new()
	_toolbar.name = "ConditionWindowToolbar"
	_toolbar.add_theme_constant_override("separation", 6)
	toolbar_strip.add_child(_toolbar)

	_transition_picker = OptionButton.new()
	_transition_picker.name = "ConditionTransitionPicker"
	_transition_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_transition_picker.clip_text = true
	_transition_picker.tooltip_text = "切换当前要编辑跳转条件的连线。"
	_transition_picker.item_selected.connect(_on_picker_selected)
	_toolbar.add_child(_transition_picker)

	var toolbar_sep := VSeparator.new()
	toolbar_sep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	toolbar_sep.custom_minimum_size.y = 18
	_toolbar.add_child(toolbar_sep)

	_save_button = Button.new()
	_save_button.name = "ConditionSaveButton"
	_save_button.text = "保存 FSM"
	_save_button.focus_mode = Control.FOCUS_NONE
	_save_button.theme_type_variation = "TimelinePrimaryButton"
	_save_button.tooltip_text = "保存所属文档（Ctrl+S）。"
	_save_button.pressed.connect(_on_save_pressed)
	_toolbar.add_child(_save_button)

	_undo_button = Button.new()
	_undo_button.name = "ConditionUndoButton"
	_undo_button.text = "撤销"
	_undo_button.focus_mode = Control.FOCUS_NONE
	_undo_button.theme_type_variation = "ToolbarButton"
	_undo_button.tooltip_text = "撤销最近一步编辑（Ctrl+Z）。"
	_undo_button.pressed.connect(_on_undo_pressed)
	_toolbar.add_child(_undo_button)

	_redo_button = Button.new()
	_redo_button.name = "ConditionRedoButton"
	_redo_button.text = "重做"
	_redo_button.focus_mode = Control.FOCUS_NONE
	_redo_button.theme_type_variation = "ToolbarButton"
	_redo_button.tooltip_text = "重做编辑（Ctrl+Y / Ctrl+Shift+Z）。"
	_redo_button.pressed.connect(_on_redo_pressed)
	_toolbar.add_child(_redo_button)

	var body_margin := MarginContainer.new()
	body_margin.name = "ConditionBodyMargin"
	body_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body_margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side in ["left", "top", "right", "bottom"]:
		body_margin.add_theme_constant_override("margin_" + side, 12)
	shell.add_child(body_margin)

	var root := VBoxContainer.new()
	root.name = "ConditionPanelContent"
	root.add_theme_constant_override("separation", 10)
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body_margin.add_child(root)

	_settings_panel = PanelContainer.new()
	_settings_panel.name = "ConditionSettingsStrip"
	_settings_panel.theme_type_variation = "SurfaceCard"
	root.add_child(_settings_panel)

	var settings_row := HFlowContainer.new()
	settings_row.add_theme_constant_override("h_separation", 16)
	settings_row.add_theme_constant_override("v_separation", 6)
	_settings_panel.add_child(settings_row)

	var prio_box := HBoxContainer.new()
	prio_box.add_theme_constant_override("separation", 8)
	settings_row.add_child(prio_box)

	var prio_label := Label.new()
	prio_label.text = "优先级"
	prio_label.theme_type_variation = "SectionTitle"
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
	_priority_spin.custom_minimum_size.x = 92
	_priority_spin.tooltip_text = "转换优先级（整数，数值越大越优先）。"
	_priority_spin.value_changed.connect(_on_priority_changed)
	prio_box.add_child(_priority_spin)

	_allow_self_check = CheckBox.new()
	_allow_self_check.name = "ConditionAllowSelfCheck"
	_allow_self_check.text = "允许自身重入"
	_allow_self_check.tooltip_text = "允许目标状态与当前状态相同时触发退出并重新进入。"
	_allow_self_check.toggled.connect(_on_allow_self_toggled)
	settings_row.add_child(_allow_self_check)

	_scroll = ScrollContainer.new()
	_scroll.name = "ConditionScrollContainer"
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(_scroll)

	var scroll_margin := MarginContainer.new()
	scroll_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side in ["left", "top", "right", "bottom"]:
		scroll_margin.add_theme_constant_override("margin_" + side, 4)
	_scroll.add_child(scroll_margin)

	_editor = ConditionEditor.new()
	_editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_editor.edited.connect(_on_editor_edited)
	scroll_margin.add_child(_editor)

	_validation_panel = PanelContainer.new()
	_validation_panel.name = "ConditionValidationPanel"
	_validation_panel.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.DANGER_SOFT, WorkspaceTheme.DANGER.darkened(0.15), WorkspaceTheme.RADIUS_MD, Vector2(12, 8)))
	_validation_panel.visible = false
	root.add_child(_validation_panel)

	_validation_label = Label.new()
	_validation_label.name = "ConditionValidationLabel"
	_validation_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_validation_label.add_theme_color_override("font_color", WorkspaceTheme.DANGER)
	_validation_panel.add_child(_validation_label)

	_empty_state = CenterContainer.new()
	_empty_state.name = "ConditionEmptyState"
	_empty_state.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_empty_state.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(_empty_state)

	var empty_card := PanelContainer.new()
	empty_card.add_theme_stylebox_override("panel", WorkspaceTheme.card_surface(WorkspaceTheme.SURFACE, WorkspaceTheme.BORDER_SUBTLE, Vector2(24, 18)))
	_empty_state.add_child(empty_card)

	var empty_label := Label.new()
	empty_label.text = "请在状态图中选择一条转换连线，或在上方下拉框中选择要配置的转换。"
	empty_label.theme_type_variation = "TimelineMutedLabel"
	empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	empty_label.custom_minimum_size.x = 320
	empty_card.add_child(empty_label)


func _reconnect_definition() -> void:
	if _connected_definition == _definition and is_instance_valid(_connected_definition) \
			and _connected_definition.has_signal("changed") \
			and _connected_definition.changed.is_connected(_on_definition_changed):
		return
	_disconnect_definition()
	if _definition != null and is_instance_valid(_definition) and _definition.has_signal("changed"):
		_connected_definition = _definition
		if not _definition.changed.is_connected(_on_definition_changed):
			_definition.changed.connect(_on_definition_changed, CONNECT_DEFERRED)


func _disconnect_definition() -> void:
	if _connected_definition != null and is_instance_valid(_connected_definition):
		if _connected_definition.changed.is_connected(_on_definition_changed):
			_connected_definition.changed.disconnect(_on_definition_changed)
	_connected_definition = null


func _on_definition_changed() -> void:
	if not is_inside_tree() or is_queued_for_deletion():
		return
	refresh(false)


func _on_editor_edited() -> void:
	if not is_inside_tree() or is_queued_for_deletion():
		return
	_sync_toolbar()
	_sync_settings(false)
	_sync_validation()


func _sync_toolbar() -> void:
	_save_button.disabled = not _on_save.is_valid()
	_undo_button.disabled = (not _on_undo.is_valid()) or (_can_undo.is_valid() and not bool(_can_undo.call()))
	_redo_button.disabled = (not _on_redo.is_valid()) or (_can_redo.is_valid() and not bool(_can_redo.call()))

	var edges: Array[Edge] = []
	var labels: Array[String] = []
	var route_counts := {}
	if _definition != null:
		var transitions: Variant = _definition.get("transitions")
		if transitions is Array:
			for item in transitions:
				var candidate := item as Edge
				if candidate == null:
					continue
				var route_key := "%s → %s" % [_state_name(candidate.source), _state_name(candidate.target)]
				route_counts[route_key] = int(route_counts.get(route_key, 0)) + 1
			var seen_counts := {}
			for item in transitions:
				var candidate := item as Edge
				if candidate == null:
					continue
				var route_key := "%s → %s" % [_state_name(candidate.source), _state_name(candidate.target)]
				seen_counts[route_key] = int(seen_counts.get(route_key, 0)) + 1
				var label := route_key
				if int(route_counts.get(route_key, 0)) > 1:
					label = "%s (#%d)" % [route_key, int(seen_counts[route_key])]
				edges.append(candidate)
				labels.append(label)

	var sig: Array = [_edge.get_instance_id() if _edge != null else 0, labels]
	for item in edges:
		sig.append(item.get_instance_id())
	if sig == _picker_signature:
		return
	_picker_signature = sig
	_picker_edges = edges

	_syncing_ui = true
	_transition_picker.clear()
	if edges.is_empty():
		_transition_picker.add_item("当前 FSM 暂无转换连线", -1)
		_transition_picker.set_item_disabled(0, true)
		_transition_picker.select(0)
		_transition_picker.disabled = true
	else:
		_transition_picker.disabled = false
		var selected_index := -1
		for i in range(edges.size()):
			_transition_picker.add_item(labels[i], i)
			if edges[i] == _edge:
				selected_index = i
		if selected_index < 0:
			_transition_picker.add_item("选择转换连线…", -1)
			var placeholder_idx := _transition_picker.item_count - 1
			_transition_picker.set_item_disabled(placeholder_idx, true)
			_transition_picker.select(placeholder_idx)
		else:
			_transition_picker.select(selected_index)
	_syncing_ui = false


func _sync_settings(force: bool) -> void:
	if _edge == null:
		return
	_syncing_ui = true
	if force or not _priority_spin.get_line_edit().has_focus():
		_priority_spin.set_value_no_signal(_edge.priority)
	_allow_self_check.set_pressed_no_signal(_edge.allow_self)
	_syncing_ui = false


func _sync_validation() -> void:
	if _edge == null:
		_validation_panel.visible = false
		return
	var errors := _validate_edge(_edge)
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
	if not _entity_profile_provider.is_valid():
		return {}
	var profile: Resource = _entity_profile_provider.call()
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
	if id.is_empty():
		return "AnyState"
	if _definition != null and _definition.has_method("find_state"):
		var state: Resource = _definition.find_state(id)
		if state == null:
			return "已失效状态"
		var display := String(state.get("display_name"))
		return display if not display.is_empty() else "未命名状态"
	return String(id)


func _on_picker_selected(index: int) -> void:
	if _syncing_ui:
		return
	var item_id := _transition_picker.get_item_id(index)
	if item_id < 0 or item_id >= _picker_edges.size():
		return
	var chosen := _picker_edges[item_id]
	if chosen == _edge:
		return
	set_transition(chosen)
	if _on_select_transition.is_valid():
		_on_select_transition.call(chosen.id)


func _on_priority_changed(value: float) -> void:
	if _syncing_ui or _edge == null:
		return
	var next_priority := roundi(value)
	if next_priority != _edge.priority:
		_editor.commit_object_edit(_edge, {"priority": next_priority}, "修改转换优先级")


func _on_allow_self_toggled(enabled: bool) -> void:
	if _syncing_ui or _edge == null:
		return
	if enabled != _edge.allow_self:
		_editor.commit_object_edit(_edge, {"allow_self": enabled}, "修改自身重入")


func _on_save_pressed() -> void:
	commit_pending_edits()
	if _on_save.is_valid():
		_on_save.call()
	refresh(false)


func _on_undo_pressed() -> void:
	_release_input_focus()
	if _on_undo.is_valid():
		_on_undo.call()
	refresh(true)


func _on_redo_pressed() -> void:
	_release_input_focus()
	if _on_redo.is_valid():
		_on_redo.call()
	refresh(true)


func _release_input_focus() -> void:
	var viewport := get_viewport()
	if viewport == null:
		return
	var focus := viewport.gui_get_focus_owner()
	if focus != null and is_ancestor_of(focus):
		focus.release_focus()
