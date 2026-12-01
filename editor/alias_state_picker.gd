@tool
extends VBoxContainer
## Document-aware selection. Mode and members are one atomic undoable edit.

const State = preload("res://addons/projectx_fsm/resources/state.gd")
signal edit_requested(object: Resource, changes: Dictionary, title: String)
var state: State
var definition_provider: Callable
var _mode: OptionButton
var _members: VBoxContainer
var _key: Array = []


func _ready() -> void:
	name = "AliasStatePicker"
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var title := Label.new()
	title.text = "别名模式"
	add_child(title)
	_mode = OptionButton.new()
	for caption in ["Single · 单一状态", "AnyState · 所有状态", "Normal · 多个状态"]: _mode.add_item(caption)
	_mode.item_selected.connect(_change_mode)
	add_child(_mode)
	_members = VBoxContainer.new()
	add_child(_members)
	_refresh()


func _process(_delta: float) -> void:
	_refresh()


func _refresh() -> void:
	if state == null or _mode == null: return
	var definition: Resource = definition_provider.call() if definition_provider.is_valid() else null
	var key: Array = [state.alias_mode, state.alias_states.duplicate(), definition]
	if definition != null:
		for candidate in definition.states:
			if candidate != null: key.append_array([candidate.id, candidate.display_name, candidate.kind])
	if key == _key: return
	_key = key
	_mode.select(state.alias_mode if state.alias_mode in [0, 1, 2] else -1)
	for child in _members.get_children():
		_members.remove_child(child)
		child.queue_free()
	var hint := Label.new()
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_members.add_child(hint)
	if state.alias_mode == State.AliasMode.ANYSTATE:
		hint.text = "代表所有真实状态，仅允许转出，无需选择状态。"
		return
	if definition == null or not definition.states.has(state):
		hint.text = "请先在 FSM 编辑器中打开此别名所属的配置，以选择已有状态。"
		return
	hint.text = "单选一个真实状态；允许连入与转出。切换到其他模式会移除入线，可撤销。" if state.alias_mode == State.AliasMode.SINGLE else "多选真实状态；仅允许转出。"
	var ids: Array[StringName] = []
	var captions := PackedStringArray()
	var name_counts := {}
	for candidate in definition.states:
		if candidate == null or not candidate.is_concrete(): continue
		var base_name: String = candidate.display_name if not candidate.display_name.is_empty() else "未命名状态"
		name_counts[base_name] = int(name_counts.get(base_name, 0)) + 1
	var seen_names := {}
	for candidate in definition.states:
		if candidate == null or not candidate.is_concrete(): continue
		var base_name: String = candidate.display_name if not candidate.display_name.is_empty() else "未命名状态"
		var caption := base_name
		if int(name_counts.get(base_name, 0)) > 1:
			var ordinal := int(seen_names.get(base_name, 0)) + 1
			seen_names[base_name] = ordinal
			caption = "%s #%d" % [base_name, ordinal]
		ids.append(candidate.id)
		captions.append(caption)
	for selected in state.alias_states:
		if selected not in ids:
			ids.append(selected)
			captions.append("已失效状态")
	if state.alias_mode == State.AliasMode.SINGLE:
		var choices := OptionButton.new()
		choices.name = "SingleStateChoice"
		choices.add_item("请选择状态")
		for caption in captions: choices.add_item(caption)
		choices.select(ids.find(state.alias_states[0]) + 1 if not state.alias_states.is_empty() else 0)
		choices.item_selected.connect(func(index: int) -> void:
			var members: Array[StringName] = []
			if index > 0: members.append(ids[index - 1])
			edit_requested.emit(state, {"alias_states": members}, "选择别名状态"))
		_members.add_child(choices)
	else:
		for index in range(ids.size()):
			var choice := CheckBox.new()
			choice.text = captions[index]
			choice.set_meta(&"state_id", ids[index])
			choice.button_pressed = ids[index] in state.alias_states
			choice.toggled.connect(_toggle_member.bind(ids[index]))
			_members.add_child(choice)


func _change_mode(mode: int) -> void:
	var members: Array[StringName] = state.alias_states.duplicate()
	if mode == State.AliasMode.ANYSTATE: members.clear()
	elif mode == State.AliasMode.SINGLE and members.size() > 1: members.resize(1)
	edit_requested.emit(state, {"alias_mode": mode, "alias_states": members}, "修改别名模式")


func _toggle_member(enabled: bool, id: StringName) -> void:
	var members: Array[StringName] = state.alias_states.duplicate()
	if enabled and id not in members: members.append(id)
	elif not enabled: members.erase(id)
	edit_requested.emit(state, {"alias_states": members}, "选择别名状态")
