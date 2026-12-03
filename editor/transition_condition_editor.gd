@tool
extends VBoxContainer
## Reusable inline editor for PXTransitionRules and all built-in PXCondition types.
## Supports direct inline editing without drilling into sub-inspectors, while keeping
## legacy transitions (edge.rules == null) untouched until the first edit.

const Edge = preload("res://addons/projectx_fsm/resources/transition.gd")
const Rules = preload("res://addons/projectx_fsm/resources/transition_rules.gd")
const Condition = preload("res://addons/projectx_fsm/resources/condition.gd")
const Rule = preload("res://addons/projectx_fsm/resources/conditions/transition_condition.gd")
const ValueCondition = preload("res://addons/projectx_fsm/resources/conditions/value_condition.gd")
const ConditionGroup = preload("res://addons/projectx_fsm/resources/conditions/condition_group.gd")
const SendEventBehavior = preload("res://addons/projectx_fsm/resources/behaviors/send_event.gd")
const SystemState = preload("res://addons/projectx_fsm/resources/behaviors/system_state.gd")
const InputMapping = preload("res://addons/projectx_fsm/runtime/input_map.gd")
const TagBridge = preload("res://addons/projectx_fsm/editor/tag_bridge.gd")
const WorkspaceTheme = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")

const RULE_NAMES := ["动作完成时", "收到事件", "持续检查", "系统状态生效时", "存在TAG时", "检测按键按下", "当前处于地面", "动作阶段生效时", "距离地面高度", "动画播放时长"]
const ADD_MENU_RULE_KINDS := [
	Rule.Kind.ACTION_COMPLETED,
	Rule.Kind.EVENT,
	Rule.Kind.ACTION_PHASE,
	Rule.Kind.ACTION_TAG,
	Rule.Kind.INPUT_PRESSED,
	Rule.Kind.ON_GROUND,
	Rule.Kind.GROUND_DISTANCE,
	Rule.Kind.PLAYBACK_DURATION,
]
const VALUE_TYPE_NAMES := ["布尔", "整数", "小数", "文本"]
const OPERATOR_LABELS := {
	ValueCondition.Operator.EQUAL: "==",
	ValueCondition.Operator.NOT_EQUAL: "!=",
	ValueCondition.Operator.LESS: "<",
	ValueCondition.Operator.LESS_EQUAL: "<=",
	ValueCondition.Operator.GREATER: ">",
	ValueCondition.Operator.GREATER_EQUAL: ">=",
	ValueCondition.Operator.EXISTS: "存在",
}
const OPERATOR_TOOLTIPS := {
	ValueCondition.Operator.EQUAL: "等于",
	ValueCondition.Operator.NOT_EQUAL: "不等于",
	ValueCondition.Operator.LESS: "小于",
	ValueCondition.Operator.LESS_EQUAL: "小于或等于",
	ValueCondition.Operator.GREATER: "大于",
	ValueCondition.Operator.GREATER_EQUAL: "大于或等于",
	ValueCondition.Operator.EXISTS: "参数或标签存在",
}

const PRESET_BLACKBOARD := 100
const PRESET_EVENT_PAYLOAD := 101
const PRESET_GROUP := 102
const PRESET_MOVE_SPEED := 103
const PRESET_ACTION_TAG_VALUE := 104

const PICKER_PLACEHOLDER_ID := -1
const PICKER_CUSTOM_ID := -2
const PICKER_INVALID_ID := -3
const MOVE_SPEED_KEY := &"move_speed"
const MAX_GROUP_DEPTH := 6

signal edited

var edge: Edge
var definition: Resource
var entity_profile_provider: Callable
var apply_edit: Callable
var undo_redo: Object
var on_changed: Callable
var inspect_condition: Callable

var _add_button: MenuButton
var _add_menu: PopupMenu
var _mode: OptionButton
var _rows: VBoxContainer
var _empty_panel: PanelContainer
var _empty_hint: Label

var _connected_definition: Resource
var _shown_rules: Rules
var _structure_key: Array = []
var _bindings: Array[Dictionary] = []
var _custom_key_ids: Dictionary = {}
var _custom_tag_ids: Dictionary = {}
var _rebuilding_rows := false
var _syncing_controls := false


func _init() -> void:
	name = "TransitionConditions"
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	size_flags_horizontal = Control.SIZE_EXPAND_FILL


func _enter_tree() -> void:
	_reconnect_definition()
	if is_instance_valid(_rows):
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
	if is_instance_valid(_add_menu):
		_add_menu.hide()
	if is_instance_valid(_mode):
		_mode.get_popup().hide()
	_hide_child_popups(self)


func after_reparent() -> void:
	_reconnect_definition()
	if is_inside_tree() and is_instance_valid(_rows):
		refresh(false)


func dispose() -> void:
	commit_pending_edits()
	_disconnect_definition()


func _hide_child_popups(node: Node) -> void:
	if not is_instance_valid(node):
		return
	if node is Popup:
		(node as Popup).hide()
	for child in node.get_children():
		_hide_child_popups(child)


func configure(target_edge: Edge, target_definition: Resource, context: Dictionary = {}) -> void:
	edge = target_edge
	definition = target_definition
	if context.has("entity_profile_provider"):
		entity_profile_provider = context["entity_profile_provider"]
	if context.has("apply_edit"):
		apply_edit = context["apply_edit"]
	if context.has("undo_redo"):
		undo_redo = context["undo_redo"]
	if context.has("on_changed"):
		on_changed = context["on_changed"]
	if context.has("inspect_resource"):
		inspect_condition = context["inspect_resource"]
	elif context.has("inspect_condition"):
		inspect_condition = context["inspect_condition"]
	_ensure_ui()
	_reconnect_definition()
	refresh(true)


func set_definition(target_definition: Resource) -> void:
	if definition == target_definition:
		return
	definition = target_definition
	_reconnect_definition()
	refresh(true)


func set_transition(target_edge: Edge, auto_refresh: bool = true) -> void:
	if edge != target_edge:
		edge = target_edge
		_custom_key_ids.clear()
		_custom_tag_ids.clear()
		_structure_key.clear()
	if auto_refresh:
		refresh(true)


func refresh_tags() -> void:
	_structure_key.clear()
	refresh(true)


func refresh_input_map() -> void:
	_structure_key.clear()
	refresh(true)


func commit_pending_edits() -> void:
	var viewport := get_viewport()
	if viewport == null:
		return
	var focus := viewport.gui_get_focus_owner()
	if focus == null or not is_ancestor_of(focus):
		return
	if focus is LineEdit:
		var line := focus as LineEdit
		var parent := line.get_parent()
		if parent is SpinBox:
			(parent as SpinBox).apply()
		else:
			line.release_focus()


func _ensure_ui() -> void:
	if is_instance_valid(_rows):
		return
	add_theme_constant_override("separation", 4)

	var toolbar_card := PanelContainer.new()
	toolbar_card.name = "TransitionConditionToolbarCard"
	toolbar_card.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.SURFACE, WorkspaceTheme.BORDER_SUBTLE, WorkspaceTheme.RADIUS_MD, Vector2(6, 3)))
	add_child(toolbar_card)

	var toolbar := HFlowContainer.new()
	toolbar.name = "TransitionConditionToolbar"
	toolbar.add_theme_constant_override("h_separation", 5)
	toolbar.add_theme_constant_override("v_separation", 3)
	toolbar_card.add_child(toolbar)

	var section_lbl := Label.new()
	section_lbl.text = "条件规则"
	section_lbl.theme_type_variation = "SectionTitle"
	section_lbl.add_theme_font_size_override("font_size", 11)
	section_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	toolbar.add_child(section_lbl)

	_add_button = MenuButton.new()
	_add_button.name = "AddTransitionCondition"
	_add_button.text = "＋ 添加条件"
	_add_button.flat = false
	_add_button.theme_type_variation = "TimelinePrimaryButton"
	_add_button.custom_minimum_size.y = 22
	_add_button.add_theme_font_size_override("font_size", 11)
	toolbar.add_child(_add_button)
	_add_menu = _add_button.get_popup()
	_add_menu.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_add_menu.about_to_popup.connect(_on_add_menu_about_to_popup)
	_add_menu.id_pressed.connect(_add_top_condition)
	_rebuild_add_menu()

	_mode = OptionButton.new()
	_mode.name = "TransitionConditionMode"
	_mode.clip_text = true
	_mode.custom_minimum_size.y = 22
	_mode.add_theme_font_size_override("font_size", 11)
	_mode.add_item("全部满足 (AND)", Rules.Mode.ALL)
	_mode.add_item("任一满足 (ANY)", Rules.Mode.ANY)
	_mode.tooltip_text = "存在两条及以上条件时，选择全部满足或任一满足。"
	_mode.item_selected.connect(_mode_selected)
	toolbar.add_child(_mode)

	_rows = VBoxContainer.new()
	_rows.name = "TransitionConditionRows"
	_rows.add_theme_constant_override("separation", 4)
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(_rows)

	_empty_panel = PanelContainer.new()
	_empty_panel.name = "TransitionEmptyHint"
	_empty_panel.add_theme_stylebox_override("panel", WorkspaceTheme.card_surface(WorkspaceTheme.ROW, WorkspaceTheme.BORDER_SUBTLE, Vector2(8, 6)))
	add_child(_empty_panel)

	_empty_hint = Label.new()
	_empty_hint.text = "当前未设置条件（该转换已暂停）。点击上方「＋ 添加条件」添加触发规则。"
	_empty_hint.theme_type_variation = "TimelineMutedLabel"
	_empty_hint.add_theme_font_size_override("font_size", 11)
	_empty_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_panel.add_child(_empty_hint)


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
	refresh(false)


func refresh(force: bool = false) -> void:
	_ensure_ui()
	if edge == null:
		_shown_rules = null
		_structure_key.clear()
		_clear_rows()
		_add_button.disabled = true
		_mode.visible = false
		_empty_panel.visible = false
		return

	_add_button.disabled = false
	var rules := edge.editable_rules()
	var bb_entries := _blackboard_entries()
	var managed_tags := _managed_tags()
	var input_actions := _input_actions()
	var known_events := _known_events()
	var structure := _compute_structure_key(rules, bb_entries, managed_tags, input_actions, known_events)

	_mode.visible = rules.conditions.size() >= 2
	_syncing_controls = true
	var mode_idx := _mode.get_item_index(rules.mode)
	if mode_idx >= 0:
		_mode.select(mode_idx)
	_syncing_controls = false
	_empty_panel.visible = rules.conditions.is_empty()
	_rebuild_add_menu()
	_sync_unique_add_items(rules)

	if structure != _structure_key:
		_structure_key = structure
		_shown_rules = rules
		_rebuild_rows(rules, bb_entries, managed_tags, input_actions, known_events)
	else:
		# Keep the existing projected Rules when edge.rules == null so bound
		# closures for transient Rule instances stay aligned with _shown_rules.
		if edge.rules != null or _shown_rules == null:
			_shown_rules = rules
		_sync_bindings(force, bb_entries, managed_tags)


func _on_add_menu_about_to_popup() -> void:
	_rebuild_add_menu()
	if _shown_rules != null:
		_sync_unique_add_items(_shown_rules)


func _rebuild_add_menu() -> void:
	if not is_instance_valid(_add_menu):
		return
	var tags_available := TagBridge.is_available()
	_add_menu.clear()
	for kind in ADD_MENU_RULE_KINDS:
		if kind == Rule.Kind.ACTION_TAG and not tags_available:
			continue
		_add_menu.add_item(RULE_NAMES[kind], kind)
	_add_menu.add_item("移动速度", PRESET_MOVE_SPEED)
	_add_menu.add_item("黑板参数判断", PRESET_BLACKBOARD)
	_add_menu.add_item("事件参数判断", PRESET_EVENT_PAYLOAD)


func _sync_unique_add_items(rules: Rules) -> void:
	var unique_kinds := {Rule.Kind.ACTION_COMPLETED: false, Rule.Kind.ON_GROUND: false}
	for condition in rules.conditions:
		if condition is Rule and unique_kinds.has(condition.kind):
			unique_kinds[condition.kind] = true
	for kind in unique_kinds:
		var idx := _add_menu.get_item_index(kind)
		if idx >= 0:
			_add_menu.set_item_disabled(idx, unique_kinds[kind])


func _compute_structure_key(rules: Rules, bb_entries: Array[Dictionary], managed_tags: Array[Dictionary], input_actions: Array[Dictionary], known_events: Array[StringName]) -> Array:
	var bb_sig: Array = []
	for entry in bb_entries:
		bb_sig.append([entry.key, entry.value_type, entry.label])
	var tag_sig: Array = [TagBridge.is_available()]
	for entry in managed_tags:
		tag_sig.append([StringName(entry.get("id", &"")), String(entry.get("name", ""))])
	var input_sig: Array = []
	for entry in input_actions:
		input_sig.append([entry.id, entry.label])
	var conditions_sig: Array = []
	for condition in rules.conditions:
		conditions_sig.append(_condition_structure_key(condition, {}))
	var legacy_sig: Array = []
	if edge.rules == null:
		legacy_sig = [
			edge.trigger,
			edge.event_name,
			edge.condition.get_instance_id() if edge.condition != null else 0,
			edge.interrupt,
			edge.required_tag,
			edge.required_state,
			edge.force_interrupt,
		]
	return [edge.get_instance_id(), edge.rules != null, legacy_sig, bb_sig, tag_sig, input_sig, known_events, conditions_sig]


func _condition_structure_key(condition: Resource, ancestors: Dictionary) -> Array:
	if condition == null:
		return ["null"]
	var id := condition.get_instance_id()
	if ancestors.has(id):
		return ["cycle", id]
	var next_ancestors := ancestors.duplicate()
	next_ancestors[id] = true
	var identity: Variant = id if edge.rules != null else condition.get_script()
	if condition is Rule:
		return ["rule", identity, condition.kind]
	if condition is ValueCondition:
		return ["value", identity, condition.source, condition.value_type]
	if condition is ConditionGroup:
		var child_sigs: Array = []
		for child in condition.children:
			child_sigs.append(_condition_structure_key(child, next_ancestors))
		return ["group", identity, child_sigs]
	return ["custom", identity, condition.resource_name]


func _clear_rows() -> void:
	_rebuilding_rows = true
	_bindings.clear()
	for child in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()
	_rebuilding_rows = false


func _rebuild_rows(rules: Rules, bb_entries: Array[Dictionary], managed_tags: Array[Dictionary], input_actions: Array[Dictionary], known_events: Array[StringName]) -> void:
	_clear_rows()
	for index in range(rules.conditions.size()):
		var condition := rules.conditions[index]
		var remove_cb := _remove_top_condition.bind(index)
		var row := _build_condition_card(
			condition,
			"TransitionConditionRow%d" % index,
			remove_cb,
			bb_entries,
			managed_tags,
			input_actions,
			known_events,
			0,
			{}
		)
		_rows.add_child(row)
	_sync_bindings(true, bb_entries, managed_tags)


func _build_condition_card(
	condition: Resource,
	control_name: String,
	remove_callback: Callable,
	bb_entries: Array[Dictionary],
	managed_tags: Array[Dictionary],
	input_actions: Array[Dictionary],
	known_events: Array[StringName],
	depth: int,
	ancestors: Dictionary
) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.name = control_name
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var is_group := condition is ConditionGroup
	var bg := WorkspaceTheme.SURFACE_ELEVATED if (depth % 2 == 1) else WorkspaceTheme.SURFACE
	var border := Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.45) if is_group else WorkspaceTheme.BORDER_SUBTLE
	var style := WorkspaceTheme.card_surface(bg, border, Vector2(6, 4))
	if is_group:
		style.border_width_left = 3
	panel.add_theme_stylebox_override("panel", style)

	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 3)
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_child(body)

	if condition == null:
		_build_simple_header(body, "无效条件（空资源）", WorkspaceTheme.CONFLICT, remove_callback)
		return panel

	var cid := condition.get_instance_id()
	if ancestors.has(cid):
		_build_simple_header(body, "循环引用的条件组合", WorkspaceTheme.CONFLICT, remove_callback)
		return panel
	var next_ancestors := ancestors.duplicate()
	next_ancestors[cid] = true

	if condition is Rule:
		_build_rule_row(body, condition as Rule, remove_callback, managed_tags, input_actions, known_events)
	elif condition is ValueCondition:
		_build_value_row(body, condition as ValueCondition, remove_callback, bb_entries, managed_tags)
	elif condition is ConditionGroup:
		_build_group_row(body, condition as ConditionGroup, remove_callback, bb_entries, managed_tags, input_actions, known_events, depth, next_ancestors)
	else:
		_build_custom_row(body, condition, remove_callback)

	return panel


func _build_simple_header(parent: VBoxContainer, title_text: String, tint: Color, remove_callback: Callable) -> HBoxContainer:
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 6)
	parent.add_child(header)
	var title := Label.new()
	title.text = title_text
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.tooltip_text = title_text
	title.add_theme_color_override("font_color", tint)
	header.add_child(title)
	header.add_child(_make_remove_button(remove_callback))
	return header


func _make_remove_button(callback: Callable) -> Button:
	var remove := Button.new()
	remove.name = "RemoveTransitionCondition"
	remove.text = "×"
	remove.tooltip_text = "移除此条件"
	remove.focus_mode = Control.FOCUS_NONE
	remove.custom_minimum_size = Vector2(22, 22)
	remove.add_theme_font_size_override("font_size", 12)
	remove.add_theme_stylebox_override("normal", WorkspaceTheme.surface(Color.TRANSPARENT, Color.TRANSPARENT, WorkspaceTheme.RADIUS_SM, Vector2(2, 0)))
	remove.add_theme_stylebox_override("hover", WorkspaceTheme.surface(WorkspaceTheme.DANGER_SOFT, WorkspaceTheme.DANGER, WorkspaceTheme.RADIUS_SM, Vector2(2, 0)))
	remove.add_theme_stylebox_override("pressed", WorkspaceTheme.surface(Color(WorkspaceTheme.DANGER.r, WorkspaceTheme.DANGER.g, WorkspaceTheme.DANGER.b, 0.28), WorkspaceTheme.DANGER, WorkspaceTheme.RADIUS_SM, Vector2(2, 0)))
	remove.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
	remove.add_theme_color_override("font_hover_color", WorkspaceTheme.DANGER)
	remove.add_theme_color_override("font_pressed_color", Color.WHITE)
	remove.pressed.connect(callback)
	return remove


func _make_negate_button(condition: Resource) -> Button:
	var button := Button.new()
	button.name = "ToggleNegateCondition"
	button.text = "!"
	button.toggle_mode = true
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(20, 22)
	button.add_theme_font_size_override("font_size", 11)
	button.add_theme_stylebox_override("normal", WorkspaceTheme.surface(WorkspaceTheme.INPUT_BG, WorkspaceTheme.BORDER_SUBTLE, WorkspaceTheme.RADIUS_SM, Vector2(2, 1)))
	button.add_theme_stylebox_override("hover", WorkspaceTheme.surface(WorkspaceTheme.SURFACE_HOVER, WorkspaceTheme.DANGER.darkened(0.25), WorkspaceTheme.RADIUS_SM, Vector2(2, 1)))
	button.add_theme_stylebox_override("pressed", WorkspaceTheme.surface(WorkspaceTheme.DANGER_SOFT, WorkspaceTheme.DANGER, WorkspaceTheme.RADIUS_SM, Vector2(2, 1)))
	button.add_theme_stylebox_override("hover_pressed", WorkspaceTheme.surface(Color(WorkspaceTheme.DANGER.r, WorkspaceTheme.DANGER.g, WorkspaceTheme.DANGER.b, 0.28), WorkspaceTheme.DANGER.lightened(0.15), WorkspaceTheme.RADIUS_SM, Vector2(2, 1)))
	button.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
	button.add_theme_color_override("font_hover_color", WorkspaceTheme.TEXT)
	button.add_theme_color_override("font_pressed_color", WorkspaceTheme.DANGER.lightened(0.18))
	button.add_theme_color_override("font_hover_pressed_color", Color.WHITE)
	button.toggled.connect(func(pressed: bool) -> void:
		if _syncing_controls: return
		_commit_condition_edit(condition, {"negated": pressed}, "切换条件取反"))
	return button


func _make_prefix_label(text: String, tip: String) -> Label:
	var lbl := Label.new()
	lbl.text = text
	lbl.tooltip_text = tip
	lbl.mouse_filter = Control.MOUSE_FILTER_PASS
	lbl.theme_type_variation = "TimelineMutedLabel"
	lbl.add_theme_font_size_override("font_size", 11)
	lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return lbl


func _apply_compact_control(control: Control) -> void:
	control.custom_minimum_size.y = 22
	control.add_theme_font_size_override("font_size", 11)


func _sync_negate_button(button: Button, negated: bool, title: Label = null, base_title: String = "") -> void:
	if is_instance_valid(button):
		button.set_pressed_no_signal(negated)
		button.tooltip_text = "已取反（!）：满足相反结果时生效，点击取消取反。" if negated else "点击取反此条件（!）。"
	if is_instance_valid(title):
		if not base_title.is_empty():
			title.text = ("!" + base_title) if negated else base_title
			title.tooltip_text = title.text
		if negated:
			title.add_theme_color_override("font_color", WorkspaceTheme.CONFLICT.lightened(0.08))
		else:
			title.remove_theme_color_override("font_color")


func _build_rule_row(
	body: VBoxContainer,
	rule: Rule,
	remove_callback: Callable,
	managed_tags: Array[Dictionary],
	input_actions: Array[Dictionary],
	known_events: Array[StringName]
) -> void:
	var kind_name: String = RULE_NAMES[rule.kind] if rule.kind in range(RULE_NAMES.size()) else "未知条件"
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(row)

	var negate_btn := _make_negate_button(rule)
	row.add_child(negate_btn)

	match rule.kind:
		Rule.Kind.ACTION_COMPLETED, Rule.Kind.CONTINUOUS, Rule.Kind.ON_GROUND:
			var title := Label.new()
			title.text = kind_name
			title.theme_type_variation = "TimelineTitle"
			title.add_theme_font_size_override("font_size", 12)
			title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			title.mouse_filter = Control.MOUSE_FILTER_PASS
			if rule.kind == Rule.Kind.ACTION_COMPLETED:
				title.tooltip_text = "当前动作播放完毕时触发"
			elif rule.kind == Rule.Kind.CONTINUOUS:
				title.tooltip_text = "每帧持续检查"
			else:
				title.tooltip_text = "当前单位位于可站立的地面或平台上时满足"
			row.add_child(title)
			_bindings.append({
				"kind": "negate",
				"condition": rule,
				"button": negate_btn,
				"title": title,
				"base_title": kind_name,
			})
			row.add_child(_make_remove_button(remove_callback))

		Rule.Kind.EVENT:
			var prefix := _make_prefix_label("事件", "收到事件：收到此事件名时满足条件。")
			row.add_child(prefix)

			var input := LineEdit.new()
			input.name = "TransitionEventName"
			input.placeholder_text = "事件名"
			input.tooltip_text = "收到此事件名时满足条件。"
			input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			_apply_compact_control(input)
			input.text_submitted.connect(func(value: String) -> void:
				_commit_condition_edit(rule, {"event_name": StringName(value)}, "修改事件名称"))
			input.focus_exited.connect(func() -> void:
				_commit_condition_edit(rule, {"event_name": StringName(input.text)}, "修改事件名称"))
			row.add_child(input)

			if not known_events.is_empty():
				var pick := MenuButton.new()
				pick.name = "TransitionEventSuggestions"
				pick.text = "▾"
				pick.flat = false
				pick.custom_minimum_size = Vector2(24, 22)
				pick.add_theme_font_size_override("font_size", 11)
				pick.tooltip_text = "快速选择当前 FSM 动作中配置的事件名称。"
				var popup := pick.get_popup()
				popup.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
				for i in range(known_events.size()):
					popup.add_item(String(known_events[i]), i)
				popup.id_pressed.connect(func(idx: int) -> void:
					if idx >= 0 and idx < known_events.size():
						_commit_condition_edit(rule, {"event_name": known_events[idx]}, "选择事件名称"))
				row.add_child(pick)

			row.add_child(_make_remove_button(remove_callback))
			_bindings.append({"kind": "negate", "condition": rule, "button": negate_btn, "title": prefix, "base_title": ""})
			_bindings.append({"kind": "rule_event", "condition": rule, "input": input})

		Rule.Kind.SYSTEM_STATE:
			var prefix := _make_prefix_label("状态", "系统状态生效时：此系统状态生效期间满足条件。")
			row.add_child(prefix)

			var choice := OptionButton.new()
			choice.name = "TransitionSystemState"
			choice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			choice.clip_text = true
			_apply_compact_control(choice)
			var state_names := SystemState.state_names()
			for i in range(state_names.size()):
				choice.add_item(state_names[i], i)
			choice.item_selected.connect(func(index: int) -> void:
				if _syncing_controls: return
				var state_id := choice.get_item_id(index)
				_commit_condition_edit(rule, {"required_state": state_id}, "修改跳转所需系统状态"))
			row.add_child(choice)
			row.add_child(_make_remove_button(remove_callback))
			_bindings.append({"kind": "negate", "condition": rule, "button": negate_btn, "title": prefix, "base_title": ""})
			_bindings.append({"kind": "rule_system_state", "condition": rule, "choice": choice})

		Rule.Kind.ACTION_PHASE:
			var phase_row := HFlowContainer.new()
			phase_row.name = "TransitionActionPhases"
			phase_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			phase_row.add_theme_constant_override("h_separation", 4)
			phase_row.add_theme_constant_override("v_separation", 3)
			row.add_child(phase_row)

			var phase_buttons: Dictionary = {}
			for phase in SystemState.action_phase_states():
				var btn := Button.new()
				btn.name = "ActionPhase_%d" % phase
				btn.text = SystemState.state_name(phase)
				btn.toggle_mode = true
				btn.focus_mode = Control.FOCUS_NONE
				btn.custom_minimum_size.y = 22
				btn.add_theme_font_size_override("font_size", 11)
				btn.tooltip_text = "动作阶段生效时 · " + SystemState.state_description(phase)
				btn.add_theme_stylebox_override("normal", WorkspaceTheme.surface(WorkspaceTheme.INPUT_BG, WorkspaceTheme.BORDER_SUBTLE, WorkspaceTheme.RADIUS_SM, Vector2(6, 2)))
				btn.add_theme_stylebox_override("hover", WorkspaceTheme.surface(WorkspaceTheme.SURFACE_HOVER, WorkspaceTheme.SAGE.darkened(0.2), WorkspaceTheme.RADIUS_SM, Vector2(6, 2)))
				btn.add_theme_stylebox_override("pressed", WorkspaceTheme.surface(WorkspaceTheme.STATE_FILL, WorkspaceTheme.SAGE, WorkspaceTheme.RADIUS_SM, Vector2(6, 2)))
				btn.add_theme_stylebox_override("hover_pressed", WorkspaceTheme.surface(WorkspaceTheme.STATE_FILL.lightened(0.1), WorkspaceTheme.SAGE.lightened(0.15), WorkspaceTheme.RADIUS_SM, Vector2(6, 2)))
				btn.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
				btn.add_theme_color_override("font_hover_color", WorkspaceTheme.TEXT)
				btn.add_theme_color_override("font_pressed_color", WorkspaceTheme.TEXT)
				btn.add_theme_color_override("font_hover_pressed_color", Color.WHITE)
				btn.toggled.connect(func(pressed: bool) -> void:
					if _syncing_controls: return
					var next_phases := PackedInt32Array()
					for existing in rule.required_phases:
						if existing != phase:
							next_phases.append(existing)
					if pressed:
						next_phases.append(phase)
					next_phases = SystemState.normalize_action_phases(next_phases)
					_commit_condition_edit(rule, {"required_phases": next_phases}, "修改动作阶段条件"))
				phase_row.add_child(btn)
				phase_buttons[phase] = btn

			row.add_child(_make_remove_button(remove_callback))

			var empty_hint := Label.new()
			empty_hint.name = "ActionPhaseEmptyHint"
			empty_hint.text = "请至少选择一个动作阶段。"
			empty_hint.add_theme_font_size_override("font_size", 11)
			empty_hint.add_theme_color_override("font_color", WorkspaceTheme.CONFLICT)
			empty_hint.visible = false
			body.add_child(empty_hint)

			_bindings.append({"kind": "negate", "condition": rule, "button": negate_btn, "title": null, "base_title": ""})
			_bindings.append({
				"kind": "rule_action_phase",
				"condition": rule,
				"buttons": phase_buttons,
				"empty_hint": empty_hint,
			})

		Rule.Kind.ACTION_TAG:
			var prefix := _make_prefix_label("TAG", "存在TAG时：当该 TAG 处于生效状态时满足条件。")
			row.add_child(prefix)

			var tags_available := TagBridge.is_available()
			var picker := OptionButton.new()
			picker.name = "TransitionTagPicker"
			picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			picker.clip_text = true
			_apply_compact_control(picker)
			picker.disabled = not tags_available
			picker.tooltip_text = "选择目标 TAG；当该 TAG 处于生效状态时满足条件。" if tags_available else "需安装并启用 ProjectX Tags 插件后才能选择 TAG。"
			var placeholder := "请选择 TAG…" if not managed_tags.is_empty() else "尚未配置 TAG"
			if not tags_available:
				placeholder = "Tag 插件未启用"
			picker.add_item(placeholder, PICKER_PLACEHOLDER_ID)
			picker.set_item_disabled(0, true)
			var tag_ids: Array[StringName] = []
			if tags_available:
				for i in range(managed_tags.size()):
					var entry: Dictionary = managed_tags[i]
					var tid := StringName(entry.get("id", &""))
					var tname := String(entry.get("name", tid))
					picker.add_item(tname, i)
					picker.set_item_tooltip(picker.item_count - 1, String(tid))
					tag_ids.append(tid)
			picker.item_selected.connect(func(index: int) -> void:
				if _syncing_controls: return
				var item_id := picker.get_item_id(index)
				if item_id >= 0 and item_id < tag_ids.size():
					_commit_condition_edit(rule, {"required_tag": tag_ids[item_id]}, "选择目标 TAG"))
			row.add_child(picker)

			var open_btn := Button.new()
			open_btn.name = "OpenTagManager"
			open_btn.text = "管理"
			open_btn.focus_mode = Control.FOCUS_NONE
			open_btn.theme_type_variation = "ToolbarButton"
			_apply_compact_control(open_btn)
			open_btn.tooltip_text = "打开 Tag 管理窗口，新增、重命名或管理项目 TAG。"
			var open_cb: Variant = Engine.get_meta(&"projectx_tags_open_manager") if Engine.has_meta(&"projectx_tags_open_manager") else Callable()
			open_btn.disabled = not (tags_available and open_cb is Callable and (open_cb as Callable).is_valid())
			open_btn.pressed.connect(func() -> void: TagBridge.open_manager())
			row.add_child(open_btn)
			row.add_child(_make_remove_button(remove_callback))

			_bindings.append({"kind": "negate", "condition": rule, "button": negate_btn, "title": prefix, "base_title": ""})
			_bindings.append({
				"kind": "rule_tag",
				"condition": rule,
				"picker": picker,
				"tag_ids": tag_ids,
				"tags_available": tags_available,
			})

		Rule.Kind.INPUT_PRESSED:
			var prefix := _make_prefix_label("按键", "检测按键按下：按下此逻辑按键（或命中预输入）时满足。")
			row.add_child(prefix)

			var picker := OptionButton.new()
			picker.name = "TransitionInputActionPicker"
			picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			picker.clip_text = true
			_apply_compact_control(picker)
			picker.tooltip_text = "选择按下此逻辑按键（或命中预输入记录的最后按键）时满足条件；具体物理按键可在按键映射表中配置。"
			var action_ids: Array[StringName] = []
			for i in range(input_actions.size()):
				var entry: Dictionary = input_actions[i]
				var aid: StringName = entry.id
				picker.add_item(entry.label, i)
				picker.set_item_tooltip(picker.item_count - 1, "%s (%s)" % [entry.display_name, aid])
				action_ids.append(aid)
			picker.item_selected.connect(func(index: int) -> void:
				if _syncing_controls: return
				var item_id := picker.get_item_id(index)
				if item_id >= 0 and item_id < action_ids.size():
					_commit_condition_edit(rule, {"input_action": action_ids[item_id]}, "选择触发按键"))
			row.add_child(picker)

			var open_btn := Button.new()
			open_btn.name = "OpenInputMapEditor"
			open_btn.text = "映射"
			open_btn.focus_mode = Control.FOCUS_NONE
			open_btn.theme_type_variation = "ToolbarButton"
			_apply_compact_control(open_btn)
			open_btn.tooltip_text = "打开按键映射表窗口，配置各逻辑按键对应的键盘、鼠标或手柄输入。"
			var open_cb: Variant = Engine.get_meta(&"projectx_input_map_open_editor") if Engine.has_meta(&"projectx_input_map_open_editor") else Callable()
			open_btn.disabled = not (open_cb is Callable and (open_cb as Callable).is_valid())
			open_btn.pressed.connect(func() -> void:
				if Engine.has_meta(&"projectx_input_map_open_editor"):
					var cb: Variant = Engine.get_meta(&"projectx_input_map_open_editor")
					if cb is Callable and (cb as Callable).is_valid():
						(cb as Callable).call())
			row.add_child(open_btn)
			row.add_child(_make_remove_button(remove_callback))

			_bindings.append({"kind": "negate", "condition": rule, "button": negate_btn, "title": prefix, "base_title": ""})
			_bindings.append({
				"kind": "rule_input_action",
				"condition": rule,
				"picker": picker,
				"action_ids": action_ids,
			})

		Rule.Kind.GROUND_DISTANCE:
			var prefix := _make_prefix_label("距地", "距离地面高度（米）：比较当前单位脚底到下方可站立地面/平台的垂直高度。")
			row.add_child(prefix)

			var op_picker := OptionButton.new()
			op_picker.name = "TransitionGroundDistanceOperator"
			op_picker.custom_minimum_size.x = 48
			_apply_compact_control(op_picker)
			op_picker.tooltip_text = "选择当前单位距离下方可站立地面/平台的高度比较方式。"
			for op in [
				Rule.CompareOperator.EQUAL,
				Rule.CompareOperator.NOT_EQUAL,
				Rule.CompareOperator.LESS,
				Rule.CompareOperator.LESS_EQUAL,
				Rule.CompareOperator.GREATER,
				Rule.CompareOperator.GREATER_EQUAL,
			]:
				op_picker.add_item(OPERATOR_LABELS[op], op)
				op_picker.set_item_tooltip(op_picker.item_count - 1, OPERATOR_TOOLTIPS[op])
			op_picker.item_selected.connect(func(index: int) -> void:
				if _syncing_controls: return
				var next_op := op_picker.get_item_id(index)
				_commit_condition_edit(rule, {"ground_distance_operator": next_op}, "修改距离地面高度比较方式"))
			row.add_child(op_picker)

			var spin := SpinBox.new()
			spin.name = "TransitionGroundDistanceValue"
			spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			spin.custom_minimum_size.x = 58
			_apply_compact_control(spin)
			spin.min_value = 0.0
			spin.max_value = 10000.0
			spin.step = 0.05
			spin.custom_arrow_step = 0.1
			spin.allow_lesser = false
			spin.allow_greater = true
			spin.tooltip_text = "填入目标高度阈值（单位：米，从角色脚底到下方可站立地面/平台的垂直距离）。"
			spin.value_changed.connect(func(value: float) -> void:
				if _syncing_controls: return
				_commit_condition_edit(rule, {"ground_distance": maxf(0.0, value)}, "修改距离地面高度"))
			row.add_child(spin)

			var unit := Label.new()
			unit.text = "m"
			unit.theme_type_variation = "TimelineMutedLabel"
			unit.add_theme_font_size_override("font_size", 11)
			row.add_child(unit)
			row.add_child(_make_remove_button(remove_callback))

			_bindings.append({"kind": "negate", "condition": rule, "button": negate_btn, "title": prefix, "base_title": ""})
			_bindings.append({
				"kind": "rule_ground_distance",
				"condition": rule,
				"op_picker": op_picker,
				"spin": spin,
			})

		Rule.Kind.PLAYBACK_DURATION:
			var prefix := _make_prefix_label("时长", "动画播放时长：按百分比或实际秒数比较。")
			row.add_child(prefix)

			var mode_picker := OptionButton.new()
			mode_picker.name = "TransitionPlaybackDurationMode"
			mode_picker.size_flags_horizontal = Control.SIZE_FILL
			mode_picker.custom_minimum_size.x = 64
			mode_picker.clip_text = true
			_apply_compact_control(mode_picker)
			mode_picker.tooltip_text = "非循环动画建议使用百分比模式（0~1，如 0.3 表示 30%）；循环动画建议使用实际时间模式（秒）。"
			mode_picker.add_item("百分比", Rule.PlaybackDurationMode.PERCENTAGE)
			mode_picker.set_item_tooltip(0, "非循环动画建议使用百分比模式（0~1，如 0.3 表示 30%）")
			mode_picker.add_item("秒数", Rule.PlaybackDurationMode.SECONDS)
			mode_picker.set_item_tooltip(1, "循环动画建议使用实际时间模式（秒）")
			mode_picker.item_selected.connect(func(index: int) -> void:
				if _syncing_controls: return
				var next_mode := mode_picker.get_item_id(index)
				var changes := {"playback_duration_mode": next_mode}
				if next_mode == Rule.PlaybackDurationMode.PERCENTAGE and rule.playback_duration > 1.0:
					changes["playback_duration"] = 1.0
				_commit_condition_edit(rule, changes, "切换动画播放时长模式"))
			row.add_child(mode_picker)

			var op_picker := OptionButton.new()
			op_picker.name = "TransitionPlaybackDurationOperator"
			op_picker.custom_minimum_size.x = 52
			_apply_compact_control(op_picker)
			op_picker.tooltip_text = "选择当前动画播放时长与目标参数的比较方式。"
			for op in [
				Rule.CompareOperator.EQUAL,
				Rule.CompareOperator.NOT_EQUAL,
				Rule.CompareOperator.LESS,
				Rule.CompareOperator.LESS_EQUAL,
				Rule.CompareOperator.GREATER,
				Rule.CompareOperator.GREATER_EQUAL,
			]:
				op_picker.add_item(OPERATOR_LABELS[op], op)
				op_picker.set_item_tooltip(op_picker.item_count - 1, OPERATOR_TOOLTIPS[op])
			op_picker.item_selected.connect(func(index: int) -> void:
				if _syncing_controls: return
				var next_op := op_picker.get_item_id(index)
				_commit_condition_edit(rule, {"playback_duration_operator": next_op}, "修改动画播放时长比较方式"))
			row.add_child(op_picker)

			var spin := SpinBox.new()
			spin.name = "TransitionPlaybackDurationValue"
			spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			spin.custom_minimum_size.x = 68
			_apply_compact_control(spin)
			spin.min_value = 0.0
			spin.max_value = 1.0
			spin.step = 0.01
			spin.custom_arrow_step = 0.05
			spin.allow_lesser = false
			spin.allow_greater = false
			spin.value_changed.connect(func(value: float) -> void:
				if _syncing_controls: return
				var clamped := clampf(value, 0.0, 1.0) if rule.playback_duration_mode == Rule.PlaybackDurationMode.PERCENTAGE else maxf(0.0, value)
				_commit_condition_edit(rule, {"playback_duration": clamped}, "修改动画播放时长"))
			row.add_child(spin)

			var unit := Label.new()
			unit.name = "TransitionPlaybackDurationUnit"
			unit.theme_type_variation = "TimelineMutedLabel"
			unit.add_theme_font_size_override("font_size", 11)
			row.add_child(unit)
			row.add_child(_make_remove_button(remove_callback))

			var mismatch_hint := Label.new()
			mismatch_hint.name = "TransitionPlaybackDurationHint"
			mismatch_hint.theme_type_variation = "TimelineMutedLabel"
			mismatch_hint.add_theme_font_size_override("font_size", 11)
			mismatch_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			mismatch_hint.visible = false
			body.add_child(mismatch_hint)

			_bindings.append({"kind": "negate", "condition": rule, "button": negate_btn, "title": prefix, "base_title": ""})
			_bindings.append({
				"kind": "rule_playback_duration",
				"condition": rule,
				"mode_picker": mode_picker,
				"op_picker": op_picker,
				"spin": spin,
				"unit": unit,
				"hint": mismatch_hint,
			})


func _build_value_row(
	body: VBoxContainer,
	vc: ValueCondition,
	remove_callback: Callable,
	bb_entries: Array[Dictionary],
	managed_tags: Array[Dictionary]
) -> void:
	var primary_row := HBoxContainer.new()
	primary_row.add_theme_constant_override("separation", 4)
	primary_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(primary_row)

	var negate_btn := _make_negate_button(vc)
	primary_row.add_child(negate_btn)

	var field_picker: OptionButton = null
	var tag_picker: OptionButton = null
	var custom_key_input: LineEdit = null
	var type_picker: OptionButton = null
	var custom_row: HBoxContainer = null
	var mismatch_row: HBoxContainer = null
	var mismatch_label: Label = null
	var mismatch_fix_btn: Button = null
	var tag_ids: Array[StringName] = []

	if vc.source == ValueCondition.Source.PARAMETER:
		field_picker = OptionButton.new()
		field_picker.name = "ValueConditionFieldPicker"
		field_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		field_picker.size_flags_stretch_ratio = 1.4
		field_picker.clip_text = true
		_apply_compact_control(field_picker)
		field_picker.add_item("选择黑板参数…", PICKER_PLACEHOLDER_ID)
		field_picker.set_item_disabled(0, true)
		for i in range(bb_entries.size()):
			var entry: Dictionary = bb_entries[i]
			field_picker.add_item(entry.label, i)
			field_picker.set_item_tooltip(field_picker.item_count - 1, "%s (%s)" % [entry.key, VALUE_TYPE_NAMES[entry.value_type]])
		field_picker.add_separator()
		field_picker.add_item("自定义参数…", PICKER_CUSTOM_ID)
		primary_row.add_child(field_picker)

		custom_row = HBoxContainer.new()
		custom_row.add_theme_constant_override("separation", 4)
		body.add_child(custom_row)

		custom_key_input = LineEdit.new()
		custom_key_input.name = "ValueConditionCustomKey"
		custom_key_input.placeholder_text = "参数键名（如 move_speed）"
		custom_key_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_apply_compact_control(custom_key_input)
		custom_key_input.text_submitted.connect(func(value: String) -> void:
			_commit_parameter_key(vc, value, bb_entries))
		custom_key_input.focus_exited.connect(func() -> void:
			_commit_parameter_key(vc, custom_key_input.text, bb_entries))
		custom_row.add_child(custom_key_input)

		type_picker = _make_value_type_picker(vc)
		custom_row.add_child(type_picker)

		mismatch_row = HBoxContainer.new()
		mismatch_row.name = "ValueConditionTypeMismatch"
		mismatch_row.add_theme_constant_override("separation", 6)
		mismatch_row.visible = false
		body.add_child(mismatch_row)

		mismatch_label = Label.new()
		mismatch_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mismatch_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		mismatch_label.add_theme_font_size_override("font_size", 11)
		mismatch_label.add_theme_color_override("font_color", WorkspaceTheme.CONFLICT)
		mismatch_row.add_child(mismatch_label)

		mismatch_fix_btn = Button.new()
		mismatch_fix_btn.name = "SyncBlackboardTypeButton"
		mismatch_fix_btn.focus_mode = Control.FOCUS_NONE
		mismatch_fix_btn.theme_type_variation = "TimelinePrimaryButton"
		_apply_compact_control(mismatch_fix_btn)
		mismatch_fix_btn.pressed.connect(func() -> void:
			_sync_condition_to_blackboard_type(vc, bb_entries))
		mismatch_row.add_child(mismatch_fix_btn)

		field_picker.item_selected.connect(func(index: int) -> void:
			if _syncing_controls: return
			var item_id := field_picker.get_item_id(index)
			if item_id == PICKER_CUSTOM_ID:
				_custom_key_ids[vc.get_instance_id()] = true
				custom_row.visible = true
				custom_key_input.grab_focus()
			elif item_id >= 0 and item_id < bb_entries.size():
				_custom_key_ids.erase(vc.get_instance_id())
				custom_row.visible = false
				var chosen: Dictionary = bb_entries[item_id]
				var next_type: int = chosen.value_type
				var next_op := _coerce_operator(vc.operator, vc.source, next_type)
				var changes := {"key": chosen.key, "value_type": next_type}
				if next_op != vc.operator:
					changes["operator"] = next_op
				_commit_condition_edit(vc, changes, "选择黑板参数"))

	elif vc.source == ValueCondition.Source.EVENT_PAYLOAD:
		custom_key_input = LineEdit.new()
		custom_key_input.name = "ValueConditionCustomKey"
		custom_key_input.placeholder_text = "事件参数键名"
		custom_key_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_apply_compact_control(custom_key_input)
		custom_key_input.text_submitted.connect(func(value: String) -> void:
			_commit_condition_edit(vc, {"key": StringName(value)}, "修改事件参数键名"))
		custom_key_input.focus_exited.connect(func() -> void:
			_commit_condition_edit(vc, {"key": StringName(custom_key_input.text)}, "修改事件参数键名"))
		primary_row.add_child(custom_key_input)

		type_picker = _make_value_type_picker(vc)
		primary_row.add_child(type_picker)

	elif vc.source == ValueCondition.Source.ACTION_TAG:
		if TagBridge.is_available():
			tag_picker = OptionButton.new()
			tag_picker.name = "TransitionTagPicker"
			tag_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			tag_picker.size_flags_stretch_ratio = 1.4
			tag_picker.clip_text = true
			_apply_compact_control(tag_picker)
			tag_picker.add_item("请选择 Tag…", PICKER_PLACEHOLDER_ID)
			tag_picker.set_item_disabled(0, true)
			for i in range(managed_tags.size()):
				var entry: Dictionary = managed_tags[i]
				var tid := StringName(entry.get("id", &""))
				var tname := String(entry.get("name", tid))
				tag_picker.add_item(tname, i)
				tag_picker.set_item_tooltip(tag_picker.item_count - 1, String(tid))
				tag_ids.append(tid)
			tag_picker.add_separator()
			tag_picker.add_item("自定义文本…", PICKER_CUSTOM_ID)
			primary_row.add_child(tag_picker)

			custom_row = HBoxContainer.new()
			custom_row.add_theme_constant_override("separation", 4)
			body.add_child(custom_row)

		custom_key_input = LineEdit.new()
		custom_key_input.name = "ValueConditionCustomKey"
		custom_key_input.placeholder_text = "输入动作标签名"
		custom_key_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_apply_compact_control(custom_key_input)
		custom_key_input.text_submitted.connect(func(value: String) -> void:
			_commit_condition_edit(vc, {"key": StringName(value)}, "修改动作标签名"))
		custom_key_input.focus_exited.connect(func() -> void:
			_commit_condition_edit(vc, {"key": StringName(custom_key_input.text)}, "修改动作标签名"))
		if custom_row != null:
			custom_row.add_child(custom_key_input)
		else:
			primary_row.add_child(custom_key_input)

		if tag_picker != null:
			tag_picker.item_selected.connect(func(index: int) -> void:
				if _syncing_controls: return
				var item_id := tag_picker.get_item_id(index)
				if item_id == PICKER_CUSTOM_ID:
					_custom_tag_ids[vc.get_instance_id()] = true
					custom_row.visible = true
					custom_key_input.grab_focus()
				elif item_id >= 0 and item_id < tag_ids.size():
					_custom_tag_ids.erase(vc.get_instance_id())
					custom_row.visible = false
					_commit_condition_edit(vc, {"key": tag_ids[item_id]}, "选择动作标签"))

	var op_picker := OptionButton.new()
	op_picker.name = "ValueConditionOperator"
	op_picker.custom_minimum_size.x = 54
	_apply_compact_control(op_picker)
	var valid_ops := _valid_operators_for(vc.source, vc.value_type)
	for op in valid_ops:
		op_picker.add_item(OPERATOR_LABELS[op], op)
		op_picker.set_item_tooltip(op_picker.item_count - 1, OPERATOR_TOOLTIPS[op])
	primary_row.add_child(op_picker)

	var value_control: Control = _make_typed_value_control(vc)
	value_control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	value_control.size_flags_stretch_ratio = 1.0
	primary_row.add_child(value_control)
	primary_row.add_child(_make_remove_button(remove_callback))

	op_picker.item_selected.connect(func(index: int) -> void:
		if _syncing_controls: return
		var op := op_picker.get_item_id(index)
		var changes := {"operator": op}
		if vc.source == ValueCondition.Source.ACTION_TAG and op != ValueCondition.Operator.EXISTS and vc.value_type != ValueCondition.ValueType.BOOL:
			changes["value_type"] = ValueCondition.ValueType.BOOL
		_commit_condition_edit(vc, changes, "修改比较方式"))

	_bindings.append({
		"kind": "value",
		"condition": vc,
		"negate_button": negate_btn,
		"title": null,
		"type_badge": null,
		"field_picker": field_picker,
		"tag_picker": tag_picker,
		"tag_ids": tag_ids,
		"custom_row": custom_row,
		"custom_key_input": custom_key_input,
		"type_picker": type_picker,
		"mismatch_row": mismatch_row,
		"mismatch_label": mismatch_label,
		"mismatch_fix_btn": mismatch_fix_btn,
		"op_picker": op_picker,
		"value_control": value_control,
	})


func _commit_parameter_key(vc: ValueCondition, raw_key: String, bb_entries: Array[Dictionary]) -> void:
	var next_key := StringName(raw_key)
	var changes := {"key": next_key}
	for entry in bb_entries:
		if entry.key == next_key:
			_custom_key_ids.erase(vc.get_instance_id())
			var next_type := int(entry.value_type)
			var next_op := _coerce_operator(vc.operator, vc.source, next_type)
			changes["value_type"] = next_type
			if next_op != vc.operator:
				changes["operator"] = next_op
			break
	_commit_condition_edit(vc, changes, "修改参数键名")


func _sync_condition_to_blackboard_type(vc: ValueCondition, bb_entries: Array[Dictionary]) -> void:
	for entry in bb_entries:
		if entry.key == vc.key:
			var next_type := int(entry.value_type)
			var next_op := _coerce_operator(vc.operator, vc.source, next_type)
			var changes := {"value_type": next_type}
			if next_op != vc.operator:
				changes["operator"] = next_op
			_custom_key_ids.erase(vc.get_instance_id())
			_commit_condition_edit(vc, changes, "同步黑板参数类型")
			return


func _make_value_type_picker(vc: ValueCondition) -> OptionButton:
	var picker := OptionButton.new()
	picker.name = "ValueConditionType"
	picker.custom_minimum_size.x = 58
	_apply_compact_control(picker)
	for i in range(VALUE_TYPE_NAMES.size()):
		picker.add_item(VALUE_TYPE_NAMES[i], i)
	picker.item_selected.connect(func(index: int) -> void:
		if _syncing_controls: return
		var next_type := picker.get_item_id(index)
		var changes := {"value_type": next_type}
		var next_op := _coerce_operator(vc.operator, vc.source, next_type)
		if next_op != vc.operator:
			changes["operator"] = next_op
		_commit_condition_edit(vc, changes, "修改比较值类型"))
	return picker


func _make_typed_value_control(vc: ValueCondition) -> Control:
	var effective_type := ValueCondition.ValueType.BOOL if vc.source == ValueCondition.Source.ACTION_TAG else vc.value_type
	match effective_type:
		ValueCondition.ValueType.BOOL:
			var choice := OptionButton.new()
			choice.name = "ValueConditionBool"
			choice.custom_minimum_size.x = 68
			choice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			choice.clip_text = true
			_apply_compact_control(choice)
			choice.add_item("真 (true)", 1)
			choice.add_item("假 (false)", 0)
			choice.item_selected.connect(func(index: int) -> void:
				if _syncing_controls: return
				var val := choice.get_item_id(index) == 1
				_commit_condition_edit(vc, {"bool_value": val}, "修改布尔比较值"))
			return choice

		ValueCondition.ValueType.INT:
			var spin := SpinBox.new()
			spin.name = "ValueConditionInt"
			spin.custom_minimum_size.x = 68
			spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			_apply_compact_control(spin)
			spin.min_value = -1000000.0
			spin.max_value = 1000000.0
			spin.step = 1.0
			spin.rounded = true
			spin.allow_lesser = true
			spin.allow_greater = true
			spin.value_changed.connect(func(value: float) -> void:
				if _syncing_controls: return
				_commit_condition_edit(vc, {"int_value": roundi(value)}, "修改整数比较值"))
			return spin

		ValueCondition.ValueType.FLOAT:
			var spin := SpinBox.new()
			spin.name = "ValueConditionFloat"
			spin.custom_minimum_size.x = 68
			spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			_apply_compact_control(spin)
			spin.min_value = -1000000.0
			spin.max_value = 1000000.0
			spin.step = 0.01
			spin.custom_arrow_step = 0.1
			spin.allow_lesser = true
			spin.allow_greater = true
			spin.value_changed.connect(func(value: float) -> void:
				if _syncing_controls: return
				_commit_condition_edit(vc, {"float_value": value}, "修改小数比较值"))
			return spin

		_:
			var input := LineEdit.new()
			input.name = "ValueConditionString"
			input.placeholder_text = "输入比较文本"
			input.custom_minimum_size.x = 68
			input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			_apply_compact_control(input)
			input.text_submitted.connect(func(value: String) -> void:
				_commit_condition_edit(vc, {"string_value": value}, "修改文本比较值"))
			input.focus_exited.connect(func() -> void:
				_commit_condition_edit(vc, {"string_value": input.text}, "修改文本比较值"))
			return input


func _build_group_row(
	body: VBoxContainer,
	group: ConditionGroup,
	remove_callback: Callable,
	bb_entries: Array[Dictionary],
	managed_tags: Array[Dictionary],
	input_actions: Array[Dictionary],
	known_events: Array[StringName],
	depth: int,
	ancestors: Dictionary
) -> void:
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 4)
	body.add_child(header)

	var negate_btn := _make_negate_button(group)
	header.add_child(negate_btn)

	var mode_picker := OptionButton.new()
	mode_picker.name = "ConditionGroupMode"
	mode_picker.clip_text = true
	_apply_compact_control(mode_picker)
	mode_picker.add_item("全部满足 (ALL)", ConditionGroup.Mode.ALL)
	mode_picker.add_item("任一满足 (ANY)", ConditionGroup.Mode.ANY)
	mode_picker.add_item("取反 (NOT)", ConditionGroup.Mode.NOT)
	mode_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mode_picker.item_selected.connect(func(index: int) -> void:
		if _syncing_controls: return
		var next_mode := mode_picker.get_item_id(index)
		_commit_condition_edit(group, {"mode": next_mode}, "修改条件组合方式"))
	header.add_child(mode_picker)

	var add_child_btn := MenuButton.new()
	add_child_btn.name = "ConditionGroupAdd"
	add_child_btn.text = "＋ 添加子条件"
	add_child_btn.flat = false
	add_child_btn.visible = false
	header.add_child(add_child_btn)

	header.add_child(_make_remove_button(remove_callback))

	var hint_label := Label.new()
	hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint_label.add_theme_font_size_override("font_size", 11)
	hint_label.visible = false
	body.add_child(hint_label)

	if not group.children.is_empty():
		var indent := MarginContainer.new()
		indent.add_theme_constant_override("margin_left", 8)
		body.add_child(indent)

		var children_box := VBoxContainer.new()
		children_box.add_theme_constant_override("separation", 4)
		children_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		indent.add_child(children_box)

		for i in range(group.children.size()):
			var child_cond := group.children[i]
			var child_card := _build_condition_card(
				child_cond,
				"ConditionGroupChildRow%d" % i,
				_remove_group_child.bind(group, i),
				bb_entries,
				managed_tags,
				input_actions,
				known_events,
				depth + 1,
				ancestors
			)
			children_box.add_child(child_card)

	_bindings.append({
		"kind": "group",
		"condition": group,
		"negate_button": negate_btn,
		"mode_picker": mode_picker,
		"add_button": add_child_btn,
		"hint_label": hint_label,
	})


func _build_custom_row(body: VBoxContainer, condition: Resource, remove_callback: Callable) -> void:
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 6)
	body.add_child(header)

	var negate_btn: Button = null
	if condition is Condition:
		negate_btn = _make_negate_button(condition)
		header.add_child(negate_btn)

	var label_text := condition.resource_name if not condition.resource_name.is_empty() else "自定义条件"
	var title := Label.new()
	title.text = label_text
	title.theme_type_variation = "TimelineTitle"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	header.add_child(title)

	if negate_btn != null:
		_bindings.append({
			"kind": "negate",
			"condition": condition,
			"button": negate_btn,
			"title": title,
			"base_title": label_text,
		})

	if inspect_condition.is_valid():
		var edit := Button.new()
		edit.name = "EditCustomCondition"
		edit.text = "编辑"
		edit.focus_mode = Control.FOCUS_NONE
		edit.pressed.connect(func() -> void: inspect_condition.call(condition))
		header.add_child(edit)

	header.add_child(_make_remove_button(remove_callback))


func _sync_bindings(force: bool, bb_entries: Array[Dictionary], managed_tags: Array[Dictionary]) -> void:
	_syncing_controls = true
	for binding in _bindings:
		var kind: String = binding.kind
		var cond: Resource = binding.condition
		if cond == null:
			continue
		match kind:
			"negate":
				_sync_negate_button(binding.button, bool(cond.get("negated")), binding.title, String(binding.base_title))
			"rule_event":
				var rule := cond as Rule
				var input: LineEdit = binding.input
				if is_instance_valid(input) and (force or not input.has_focus()):
					if input.text != String(rule.event_name):
						input.text = String(rule.event_name)
			"rule_system_state":
				var rule := cond as Rule
				var choice: OptionButton = binding.choice
				if is_instance_valid(choice):
					var idx := choice.get_item_index(rule.required_state)
					if idx >= 0:
						choice.select(idx)
			"rule_action_phase":
				var rule := cond as Rule
				var phase_buttons: Dictionary = binding.buttons
				var normalized := SystemState.normalize_action_phases(rule.required_phases)
				for phase in phase_buttons:
					var btn: Button = phase_buttons[phase]
					if is_instance_valid(btn):
						btn.set_pressed_no_signal(normalized.has(phase))
				var empty_hint: Label = binding.empty_hint
				if is_instance_valid(empty_hint):
					empty_hint.visible = normalized.is_empty()
			"rule_tag":
				var rule := cond as Rule
				var picker: OptionButton = binding.picker
				var tag_ids: Array = binding.tag_ids
				var tags_available: bool = bool(binding.get("tags_available", false))
				var current := rule.required_tag
				if is_instance_valid(picker):
					var invalid_idx := picker.get_item_index(PICKER_INVALID_ID)
					if invalid_idx >= 0:
						picker.remove_item(invalid_idx)
					var found := tag_ids.find(current)
					if found >= 0:
						picker.select(picker.get_item_index(found))
					elif current.is_empty():
						picker.select(picker.get_item_index(PICKER_PLACEHOLDER_ID))
					else:
						var resolved_name := TagBridge.tag_name(current)
						var invalid_label := ""
						if not tags_available:
							var display := resolved_name if not resolved_name.is_empty() else String(current)
							invalid_label = "Tag 插件未启用 · %s" % display
						else:
							invalid_label = "失效 TAG · %s" % current
						picker.add_item(invalid_label, PICKER_INVALID_ID)
						var added_idx := picker.get_item_index(PICKER_INVALID_ID)
						picker.set_item_disabled(added_idx, true)
						picker.select(added_idx)
			"rule_input_action":
				var rule := cond as Rule
				var picker: OptionButton = binding.picker
				var action_ids: Array = binding.action_ids
				if is_instance_valid(picker):
					var invalid_idx := picker.get_item_index(PICKER_INVALID_ID)
					if invalid_idx >= 0:
						picker.remove_item(invalid_idx)
					var found := action_ids.find(rule.input_action)
					if found >= 0:
						picker.select(picker.get_item_index(found))
					else:
						var invalid_label := "请选择按键…" if rule.input_action.is_empty() else "未知按键 · %s" % rule.input_action
						picker.add_item(invalid_label, PICKER_INVALID_ID)
						var added_idx := picker.get_item_index(PICKER_INVALID_ID)
						picker.set_item_disabled(added_idx, true)
						picker.select(added_idx)
			"rule_ground_distance":
				var rule := cond as Rule
				var op_picker: OptionButton = binding.op_picker
				var spin: SpinBox = binding.spin
				if is_instance_valid(op_picker):
					var op_idx := op_picker.get_item_index(rule.ground_distance_operator)
					if op_idx >= 0:
						op_picker.select(op_idx)
				if is_instance_valid(spin) and (force or not spin.get_line_edit().has_focus()):
					var safe_val := rule.ground_distance if is_finite(rule.ground_distance) and rule.ground_distance >= 0.0 else 0.0
					spin.set_value_no_signal(safe_val)
			"rule_playback_duration":
				var rule := cond as Rule
				var mode_picker: OptionButton = binding.mode_picker
				var op_picker: OptionButton = binding.op_picker
				var spin: SpinBox = binding.spin
				var unit: Label = binding.unit
				var hint: Label = binding.hint
				var is_pct := rule.playback_duration_mode == Rule.PlaybackDurationMode.PERCENTAGE
				if is_instance_valid(mode_picker):
					var m_idx := mode_picker.get_item_index(rule.playback_duration_mode)
					if m_idx >= 0:
						mode_picker.select(m_idx)
				if is_instance_valid(op_picker):
					var op_idx := op_picker.get_item_index(rule.playback_duration_operator)
					if op_idx >= 0:
						op_picker.select(op_idx)
				var safe_val := rule.playback_duration if is_finite(rule.playback_duration) and rule.playback_duration >= 0.0 else 0.0
				if is_pct:
					safe_val = clampf(safe_val, 0.0, 1.0)
				if is_instance_valid(spin):
					spin.max_value = 1.0 if is_pct else 10000.0
					spin.step = 0.01 if is_pct else 0.05
					spin.custom_arrow_step = 0.05 if is_pct else 0.1
					spin.allow_greater = not is_pct
					spin.tooltip_text = "非循环动画：填写 0~1 的总时长比例（如 0.3 表示 30%）。" if is_pct else "循环动画：填写当前动画已播放的实际时间（单位：秒，须 >= 0）。"
					if force or not spin.get_line_edit().has_focus():
						spin.set_value_no_signal(safe_val)
				if is_instance_valid(unit):
					unit.text = "(%d%%)" % roundi(safe_val * 100.0) if is_pct else "秒"
				if is_instance_valid(hint):
					var loop_state := _edge_source_looping_state()
					if loop_state == 1 and is_pct:
						hint.text = "提示：当前来源状态的动作为循环动画，通常建议使用「实际时间（循环）」模式。"
						hint.visible = true
					elif loop_state == 0 and not is_pct:
						hint.text = "提示：当前来源状态的动作为非循环动画，通常建议使用「百分比（非循环）」模式。"
						hint.visible = true
					else:
						hint.visible = false
			"value":
				_sync_value_binding(binding, force, bb_entries, managed_tags)
			"group":
				var group := cond as ConditionGroup
				var negate_button: Button = binding.get("negate_button")
				_sync_negate_button(negate_button, group.negated)
				var mode_picker: OptionButton = binding.mode_picker
				var add_button: MenuButton = binding.add_button
				var hint_label: Label = binding.hint_label
				if is_instance_valid(mode_picker):
					var idx := mode_picker.get_item_index(group.mode)
					if idx >= 0:
						mode_picker.select(idx)
				if is_instance_valid(add_button):
					add_button.disabled = group.mode == ConditionGroup.Mode.NOT and group.children.size() >= 1
				if is_instance_valid(hint_label):
					if group.mode == ConditionGroup.Mode.NOT and group.children.size() != 1:
						hint_label.text = "取反 (NOT) 组合必须恰好包含 1 个子条件。"
						hint_label.add_theme_color_override("font_color", WorkspaceTheme.CONFLICT)
						hint_label.visible = true
					elif group.mode == ConditionGroup.Mode.ANY and group.children.is_empty():
						hint_label.text = "任一满足 (ANY) 组合至少需要 1 个子条件。"
						hint_label.add_theme_color_override("font_color", WorkspaceTheme.CONFLICT)
						hint_label.visible = true
					elif group.mode == ConditionGroup.Mode.ALL and group.children.is_empty():
						hint_label.text = "当前子条件为空，全部满足 (ALL) 将默认恒成立。"
						hint_label.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
						hint_label.visible = true
					else:
						hint_label.visible = false
	_syncing_controls = false


func _sync_value_binding(binding: Dictionary, force: bool, bb_entries: Array[Dictionary], _managed_tags: Array[Dictionary]) -> void:
	var vc := binding.condition as ValueCondition
	var negate_button: Button = binding.get("negate_button")
	var title: Label = binding.title
	var type_badge: Label = binding.type_badge
	var field_picker: OptionButton = binding.field_picker
	var tag_picker: OptionButton = binding.tag_picker
	var tag_ids: Array = binding.tag_ids
	var custom_row: HBoxContainer = binding.custom_row
	var custom_key_input: LineEdit = binding.custom_key_input
	var type_picker: OptionButton = binding.type_picker
	var mismatch_row: HBoxContainer = binding.get("mismatch_row")
	var mismatch_label: Label = binding.get("mismatch_label")
	var mismatch_fix_btn: Button = binding.get("mismatch_fix_btn")
	var op_picker: OptionButton = binding.op_picker
	var value_control: Control = binding.value_control
	var cid := vc.get_instance_id()

	# Title and type badge
	var base_title := ""
	var matched_bb_index := -1
	var matched_bb_entry: Dictionary = {}
	if vc.source == ValueCondition.Source.PARAMETER:
		for i in range(bb_entries.size()):
			if bb_entries[i].key == vc.key:
				matched_bb_index = i
				matched_bb_entry = bb_entries[i]
				break
		if vc.key == MOVE_SPEED_KEY:
			base_title = "移动速度 (move_speed)"
		elif vc.key.is_empty():
			base_title = "黑板参数判断"
		else:
			base_title = "黑板参数 · %s" % vc.key
		var current_type_name: String = VALUE_TYPE_NAMES[vc.value_type] if vc.value_type in range(VALUE_TYPE_NAMES.size()) else ""
		var has_schema_mismatch := not matched_bb_entry.is_empty() and vc.operator != ValueCondition.Operator.EXISTS and vc.value_type != int(matched_bb_entry.value_type)
		if has_schema_mismatch:
			var expected_type := int(matched_bb_entry.value_type)
			var expected_name: String = VALUE_TYPE_NAMES[expected_type] if expected_type in range(VALUE_TYPE_NAMES.size()) else ""
			if is_instance_valid(type_badge):
				type_badge.text = "%s ≠ 黑板 %s" % [current_type_name, expected_name]
				type_badge.add_theme_color_override("font_color", WorkspaceTheme.CONFLICT)
			if is_instance_valid(mismatch_row):
				mismatch_row.visible = true
			if is_instance_valid(mismatch_label):
				var numeric_compat := (vc.value_type in [ValueCondition.ValueType.INT, ValueCondition.ValueType.FLOAT]) and (expected_type in [ValueCondition.ValueType.INT, ValueCondition.ValueType.FLOAT])
				mismatch_label.text = (
					"当前比较类型为「%s」，黑板定义为「%s」。建议同步类型以保持一致。" % [current_type_name, expected_name]
					if numeric_compat else
					"当前比较类型为「%s」，但黑板字段「%s」为「%s」，运行时将恒为假。" % [current_type_name, vc.key, expected_name]
				)
			if is_instance_valid(mismatch_fix_btn):
				mismatch_fix_btn.text = "同步为 %s" % expected_name
		else:
			if is_instance_valid(type_badge):
				type_badge.text = current_type_name
				type_badge.remove_theme_color_override("font_color")
			if is_instance_valid(mismatch_row):
				mismatch_row.visible = false
		if is_instance_valid(type_badge):
			type_badge.visible = not type_badge.text.is_empty()
	elif vc.source == ValueCondition.Source.EVENT_PAYLOAD:
		base_title = "事件参数判断" if vc.key.is_empty() else "事件参数 · %s" % vc.key
		if is_instance_valid(type_badge):
			type_badge.remove_theme_color_override("font_color")
			type_badge.visible = false
		if is_instance_valid(mismatch_row):
			mismatch_row.visible = false
	elif vc.source == ValueCondition.Source.ACTION_TAG:
		var tag_display := TagBridge.tag_name(vc.key) if not vc.key.is_empty() else ""
		if tag_display.is_empty():
			tag_display = String(vc.key)
		base_title = "动作标签判断" if tag_display.is_empty() else "动作标签 · %s" % tag_display
		if is_instance_valid(type_badge):
			type_badge.remove_theme_color_override("font_color")
			type_badge.visible = false
		if is_instance_valid(mismatch_row):
			mismatch_row.visible = false
	_sync_negate_button(negate_button, vc.negated, title, base_title)

	# Source-specific key selection
	if vc.source == ValueCondition.Source.PARAMETER and is_instance_valid(field_picker):
		var found := matched_bb_index
		var use_custom: bool = _custom_key_ids.has(cid) or (not vc.key.is_empty() and found < 0)
		if use_custom:
			field_picker.select(field_picker.get_item_index(PICKER_CUSTOM_ID))
			if is_instance_valid(custom_row): custom_row.visible = true
		elif found >= 0:
			field_picker.select(field_picker.get_item_index(found))
			if is_instance_valid(custom_row): custom_row.visible = false
		else:
			field_picker.select(field_picker.get_item_index(PICKER_PLACEHOLDER_ID))
			if is_instance_valid(custom_row): custom_row.visible = false
	elif vc.source == ValueCondition.Source.ACTION_TAG and is_instance_valid(tag_picker):
		var found := tag_ids.find(vc.key)
		var use_custom: bool = _custom_tag_ids.has(cid) or (not vc.key.is_empty() and found < 0)
		if use_custom:
			tag_picker.select(tag_picker.get_item_index(PICKER_CUSTOM_ID))
			if is_instance_valid(custom_row): custom_row.visible = true
		elif found >= 0:
			tag_picker.select(tag_picker.get_item_index(found))
			if is_instance_valid(custom_row): custom_row.visible = false
		else:
			tag_picker.select(tag_picker.get_item_index(PICKER_PLACEHOLDER_ID))
			if is_instance_valid(custom_row): custom_row.visible = false

	if is_instance_valid(custom_key_input) and (force or not custom_key_input.has_focus()):
		if custom_key_input.text != String(vc.key):
			custom_key_input.text = String(vc.key)

	if is_instance_valid(type_picker):
		var t_idx := type_picker.get_item_index(vc.value_type)
		if t_idx >= 0:
			type_picker.select(t_idx)

	# Operator dropdown
	if is_instance_valid(op_picker):
		var op_idx := op_picker.get_item_index(vc.operator)
		if op_idx < 0:
			var fallback_op := _coerce_operator(vc.operator, vc.source, vc.value_type)
			op_idx = op_picker.get_item_index(fallback_op)
		if op_idx >= 0:
			op_picker.select(op_idx)

	# Value control visibility & value
	if is_instance_valid(value_control):
		value_control.visible = vc.operator != ValueCondition.Operator.EXISTS
		if value_control is OptionButton and value_control.name == "ValueConditionBool":
			var b_idx := (value_control as OptionButton).get_item_index(1 if vc.bool_value else 0)
			if b_idx >= 0:
				(value_control as OptionButton).select(b_idx)
		elif value_control is SpinBox and value_control.name == "ValueConditionInt":
			var spin := value_control as SpinBox
			if force or not spin.get_line_edit().has_focus():
				spin.set_value_no_signal(vc.int_value)
		elif value_control is SpinBox and value_control.name == "ValueConditionFloat":
			var spin := value_control as SpinBox
			if force or not spin.get_line_edit().has_focus():
				spin.set_value_no_signal(vc.float_value if is_finite(vc.float_value) else 0.0)
		elif value_control is LineEdit and value_control.name == "ValueConditionString":
			var line := value_control as LineEdit
			if force or not line.has_focus():
				if line.text != vc.string_value:
					line.text = vc.string_value


func _edge_source_looping_state() -> int:
	# Returns 1 for looping concrete source action, 0 for non-looping, -1 if unknown / virtual.
	if edge == null or definition == null or not definition.has_method("resolve_state") or not definition.has_method("find_state"):
		return -1
	var resolved: StringName = definition.resolve_state(edge.source)
	if resolved.is_empty():
		return -1
	var state: Resource = definition.find_state(resolved)
	if state == null:
		return -1
	var action: Resource = state.get("action") as Resource
	if action == null:
		return -1
	return 1 if bool(action.get("looping")) else 0


func _create_preset_condition(preset_id: int) -> Condition:
	if preset_id >= 0 and preset_id < RULE_NAMES.size():
		var rule := Rule.new()
		rule.kind = preset_id as Rule.Kind
		if rule.kind == Rule.Kind.INPUT_PRESSED:
			rule.input_action = InputMapping.default_action_id()
		elif rule.kind == Rule.Kind.ACTION_PHASE:
			rule.required_phases = PackedInt32Array([SystemState.State.WINDUP])
		elif rule.kind == Rule.Kind.GROUND_DISTANCE:
			rule.ground_distance_operator = Rule.CompareOperator.GREATER_EQUAL
			rule.ground_distance = 1.0
		elif rule.kind == Rule.Kind.PLAYBACK_DURATION:
			var is_looping := _edge_source_looping_state() == 1
			rule.playback_duration_mode = Rule.PlaybackDurationMode.SECONDS if is_looping else Rule.PlaybackDurationMode.PERCENTAGE
			rule.playback_duration_operator = Rule.CompareOperator.GREATER
			rule.playback_duration = 0.5 if is_looping else 0.3
		return rule
	match preset_id:
		PRESET_MOVE_SPEED:
			var vc := ValueCondition.new()
			vc.source = ValueCondition.Source.PARAMETER
			vc.key = MOVE_SPEED_KEY
			vc.operator = ValueCondition.Operator.GREATER
			vc.value_type = ValueCondition.ValueType.FLOAT
			vc.float_value = 0.0
			return vc
		PRESET_BLACKBOARD:
			var vc := ValueCondition.new()
			vc.source = ValueCondition.Source.PARAMETER
			vc.operator = ValueCondition.Operator.EQUAL
			vc.value_type = ValueCondition.ValueType.BOOL
			vc.bool_value = true
			return vc
		PRESET_EVENT_PAYLOAD:
			var vc := ValueCondition.new()
			vc.source = ValueCondition.Source.EVENT_PAYLOAD
			vc.operator = ValueCondition.Operator.EQUAL
			vc.value_type = ValueCondition.ValueType.BOOL
			vc.bool_value = true
			return vc
		PRESET_ACTION_TAG_VALUE:
			var vc := ValueCondition.new()
			vc.source = ValueCondition.Source.ACTION_TAG
			vc.operator = ValueCondition.Operator.EXISTS
			vc.value_type = ValueCondition.ValueType.BOOL
			vc.bool_value = true
			return vc
		PRESET_GROUP:
			return ConditionGroup.new()
	return null


func _add_top_condition(preset_id: int) -> void:
	if edge == null or _shown_rules == null:
		return
	var created := _create_preset_condition(preset_id)
	if created == null:
		return
	var conditions: Array[Condition] = []
	conditions.assign(_shown_rules.conditions)
	conditions.append(created)
	_commit_condition_edit(_shown_rules, {"conditions": conditions}, "添加跳转条件")


func _remove_top_condition(index: int) -> void:
	if edge == null or _shown_rules == null or index < 0 or index >= _shown_rules.conditions.size():
		return
	var conditions: Array[Condition] = []
	conditions.assign(_shown_rules.conditions)
	conditions.remove_at(index)
	var changes := {"conditions": conditions}
	if conditions.size() < 2:
		changes["mode"] = Rules.Mode.ALL
	_commit_condition_edit(_shown_rules, changes, "移除跳转条件")


func _mode_selected(index: int) -> void:
	if _syncing_controls or edge == null or _shown_rules == null:
		return
	var next_mode := _mode.get_item_id(index)
	_commit_condition_edit(_shown_rules, {"mode": next_mode}, "切换跳转条件组合方式")


func _add_group_child(group: ConditionGroup, preset_id: int) -> void:
	if edge == null or group == null:
		return
	if group.mode == ConditionGroup.Mode.NOT and group.children.size() >= 1:
		return
	var created := _create_preset_condition(preset_id)
	if created == null:
		return
	var children: Array[Condition] = []
	children.assign(group.children)
	children.append(created)
	_commit_condition_edit(group, {"children": children}, "添加子条件")


func _remove_group_child(group: ConditionGroup, index: int) -> void:
	if edge == null or group == null or index < 0 or index >= group.children.size():
		return
	var children: Array[Condition] = []
	children.assign(group.children)
	children.remove_at(index)
	_commit_condition_edit(group, {"children": children}, "移除子条件")


func _commit_condition_edit(target: Resource, changes: Dictionary, title: String) -> void:
	if _rebuilding_rows or _syncing_controls or edge == null or target == null:
		return
	var filtered := {}
	for key in changes:
		if target.get(key) != changes[key]:
			filtered[key] = changes[key]
	if filtered.is_empty():
		return

	# Legacy transitions (edge.rules == null) stay unmutated until first edit.
	# Materialize a cloned Rules tree with the edit applied so Undo cleanly
	# restores edge.rules == null without mutating legacy edge.condition.
	if edge.rules == null:
		var base_rules := _shown_rules if _shown_rules != null else edge.editable_rules()
		var materialized := _clone_rules_with_patch(base_rules, target, filtered)
		commit_object_edit(edge, {"rules": materialized}, title)
		return

	commit_object_edit(target, filtered, title)


func commit_object_edit(target: Resource, changes: Dictionary, title: String) -> void:
	if target == null:
		return
	var filtered := {}
	for key in changes:
		if target.get(key) != changes[key]:
			filtered[key] = changes[key]
	if filtered.is_empty():
		return
	if apply_edit.is_valid():
		apply_edit.call(target, filtered, title)
		refresh(false)
		edited.emit()
		return

	var previous := {}
	for key in filtered:
		previous[key] = target.get(key)

	if undo_redo is EditorUndoRedoManager:
		var manager := undo_redo as EditorUndoRedoManager
		var context_obj: Object = definition if definition != null else target
		manager.create_action(title, UndoRedo.MERGE_DISABLE, context_obj)
		manager.add_do_method(self, "_apply_direct_edit", target, filtered)
		manager.add_undo_method(self, "_apply_direct_edit", target, previous)
		manager.commit_action()
		return

	if undo_redo is UndoRedo:
		var history := undo_redo as UndoRedo
		history.create_action(title, UndoRedo.MERGE_DISABLE)
		history.add_do_method(_apply_direct_edit.bind(target, filtered))
		history.add_undo_method(_apply_direct_edit.bind(target, previous))
		history.commit_action()
		return

	_apply_direct_edit(target, filtered)


func _apply_direct_edit(target: Resource, changes: Dictionary) -> void:
	for key in changes:
		target.set(key, changes[key])
	if definition != null and definition.has_method("emit_changed"):
		definition.emit_changed()
	if on_changed.is_valid():
		on_changed.call()
	refresh(false)
	edited.emit()


func _clone_rules_with_patch(source_rules: Rules, target: Resource, changes: Dictionary) -> Rules:
	var cloned := Rules.new()
	cloned.mode = source_rules.mode
	var source_list: Array = source_rules.conditions
	if source_rules == target:
		if changes.has("mode"):
			cloned.mode = changes["mode"]
		if changes.has("conditions"):
			source_list = changes["conditions"]
	var items: Array[Condition] = []
	for item in source_list:
		var item_target: Resource = null if source_rules == target else target
		items.append(_clone_condition_with_patch(item as Condition, item_target, changes, {}))
	cloned.conditions = items
	return cloned


func _clone_condition_with_patch(item: Condition, target: Resource, changes: Dictionary, visited: Dictionary) -> Condition:
	if item == null:
		return null
	var cid := item.get_instance_id()
	if visited.has(cid):
		return item.duplicate(false) as Condition
	var next_visited := visited.duplicate()
	next_visited[cid] = true

	var copy := item.duplicate(false) as Condition
	if item == target:
		for key in changes:
			if key == "children" and copy is ConditionGroup:
				continue
			copy.set(key, changes[key])
		if copy is ConditionGroup:
			var raw_children: Array = changes["children"] if changes.has("children") else (item as ConditionGroup).children
			var cloned_children: Array[Condition] = []
			for child in raw_children:
				cloned_children.append(_clone_condition_with_patch(child as Condition, null, {}, next_visited))
			(copy as ConditionGroup).children = cloned_children
		return copy

	if copy is ConditionGroup:
		var cloned_children: Array[Condition] = []
		for child in (item as ConditionGroup).children:
			cloned_children.append(_clone_condition_with_patch(child as Condition, target, changes, next_visited))
		(copy as ConditionGroup).children = cloned_children
	return copy


func _blackboard_entries() -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	var has_move_speed := false
	var profile: Resource = entity_profile_provider.call() if entity_profile_provider.is_valid() else null
	var schema: Resource = profile.get("blackboard_schema") as Resource if profile != null else null
	if schema != null:
		var fields_var: Variant = schema.get("fields")
		if fields_var is Dictionary:
			var fields: Dictionary = fields_var
			var keys: Array = schema.ordered_keys() if schema.has_method("ordered_keys") else fields.keys()
			for raw_key in keys:
				var key := StringName(raw_key)
				var info: Variant = fields.get(raw_key)
				if not info is Dictionary:
					continue
				var mapped := _variant_type_to_value_type(int(info.get("type", TYPE_NIL)))
				if mapped < 0:
					continue
				var label := "%s (%s)" % [String(key), VALUE_TYPE_NAMES[mapped]]
				if key == MOVE_SPEED_KEY:
					label = "移动速度 (move_speed)"
					has_move_speed = true
				entries.append({
					"key": key,
					"value_type": mapped,
					"label": label,
					"from_schema": true,
				})
	if not has_move_speed:
		entries.push_front({
			"key": MOVE_SPEED_KEY,
			"value_type": ValueCondition.ValueType.FLOAT,
			"label": "移动速度 (move_speed)",
			"from_schema": false,
		})
	return entries


func _managed_tags() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if TagBridge.is_available():
		result.assign(TagBridge.tags())
	return result


func _input_actions() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for action in InputMapping.get_actions():
		var id := StringName(action.get("id", &""))
		var display := String(action.get("display_name", id))
		result.append({
			"id": id,
			"display_name": display,
			"label": InputMapping.format_action_with_bindings(id),
		})
	return result


func _known_events() -> Array[StringName]:
	var seen := {}
	var result: Array[StringName] = []
	if definition == null:
		return result
	var states: Variant = definition.get("states")
	if not states is Array:
		return result
	for state in states:
		if state == null:
			continue
		var action: Resource = state.get("action") as Resource
		if action == null:
			continue
		var events: Variant = action.get("events")
		if not events is Array:
			continue
		for item in events:
			if item == null:
				continue
			var behavior: Resource = item.get("behavior") as Resource
			if behavior is SendEventBehavior:
				var ev: StringName = behavior.event_name
				if not ev.is_empty() and not seen.has(ev):
					seen[ev] = true
					result.append(ev)
	result.sort_custom(func(a: StringName, b: StringName) -> bool: return String(a) < String(b))
	return result


static func _variant_type_to_value_type(variant_type: int) -> int:
	match variant_type:
		TYPE_BOOL: return ValueCondition.ValueType.BOOL
		TYPE_INT: return ValueCondition.ValueType.INT
		TYPE_FLOAT: return ValueCondition.ValueType.FLOAT
		TYPE_STRING: return ValueCondition.ValueType.STRING
	return -1


static func _valid_operators_for(source: int, value_type: int) -> Array[int]:
	var result: Array[int] = []
	if source == ValueCondition.Source.ACTION_TAG:
		result.assign([
			ValueCondition.Operator.EXISTS,
			ValueCondition.Operator.EQUAL,
			ValueCondition.Operator.NOT_EQUAL,
		])
		return result
	if value_type == ValueCondition.ValueType.INT or value_type == ValueCondition.ValueType.FLOAT:
		result.assign([
			ValueCondition.Operator.EQUAL,
			ValueCondition.Operator.NOT_EQUAL,
			ValueCondition.Operator.LESS,
			ValueCondition.Operator.LESS_EQUAL,
			ValueCondition.Operator.GREATER,
			ValueCondition.Operator.GREATER_EQUAL,
			ValueCondition.Operator.EXISTS,
		])
		return result
	result.assign([
		ValueCondition.Operator.EQUAL,
		ValueCondition.Operator.NOT_EQUAL,
		ValueCondition.Operator.EXISTS,
	])
	return result


static func _coerce_operator(current_op: int, source: int, value_type: int) -> int:
	var valid := _valid_operators_for(source, value_type)
	if valid.has(current_op):
		return current_op
	return ValueCondition.Operator.EXISTS if source == ValueCondition.Source.ACTION_TAG else ValueCondition.Operator.EQUAL
