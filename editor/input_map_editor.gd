@tool
extends Window
## Native editor window for configuring the project-wide input mapping table.
## Saves changes immediately to res://data/projectx_input_map.json with local Undo/Redo.

signal input_map_changed

const InputMapping = preload("res://addons/projectx_fsm/runtime/input_map.gd")
const WorkspaceTheme = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")

var _rows: VBoxContainer
var _conflict_panel: PanelContainer
var _conflict_label: Label
var _status: Label
var _undo_button: Button
var _redo_button: Button
var _reset_confirm: ConfirmationDialog
var _capture_window: _CaptureWindow
var _undo_stack: Array[Dictionary] = []
var _redo_stack: Array[Dictionary] = []
var _capture_action_id: StringName = &""
var _capture_slot_index: int = -1


class _CaptureWindow extends Window:
	signal binding_captured(binding: Dictionary)

	var _title_label: Label
	var _pad: PanelContainer
	var _pad_label: Label

	func _init() -> void:
		title = "录制按键"
		unresizable = true
		exclusive = true
		transient = true
		min_size = Vector2i(420, 230)
		size = Vector2i(440, 240)
		close_requested.connect(hide)

	func _ready() -> void:
		var bg := PanelContainer.new()
		bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		bg.theme = WorkspaceTheme.workspace()
		bg.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.BG, Color(0, 0, 0, 0), 0, Vector2(16, 14)))
		add_child(bg)

		var root := VBoxContainer.new()
		root.add_theme_constant_override("separation", 12)
		bg.add_child(root)

		_title_label = Label.new()
		_title_label.theme_type_variation = "TimelineTitle"
		_title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		root.add_child(_title_label)

		_pad = PanelContainer.new()
		_pad.name = "CapturePad"
		_pad.custom_minimum_size = Vector2(360, 112)
		_pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_pad.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_pad.mouse_filter = Control.MOUSE_FILTER_STOP
		_pad.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.SURFACE, WorkspaceTheme.ACCENT, 8, Vector2(14, 14)))
		_pad.gui_input.connect(_on_pad_gui_input)
		root.add_child(_pad)

		var pad_box := VBoxContainer.new()
		pad_box.alignment = BoxContainer.ALIGNMENT_CENTER
		pad_box.add_theme_constant_override("separation", 6)
		pad_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_pad.add_child(pad_box)

		_pad_label = Label.new()
		_pad_label.text = "请按下键盘按键、手柄按键，或在框内点击鼠标按键"
		_pad_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_pad_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_pad_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pad_box.add_child(_pad_label)

		var pad_sub := Label.new()
		pad_sub.text = "支持键盘、鼠标左/右/中/侧键、手柄按键及扳机"
		pad_sub.theme_type_variation = "TimelineMutedLabel"
		pad_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		pad_sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		pad_sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pad_box.add_child(pad_sub)

		var footer := HBoxContainer.new()
		footer.add_theme_constant_override("separation", 8)
		root.add_child(footer)

		var bind_esc := Button.new()
		bind_esc.name = "BindEscapeButton"
		bind_esc.text = "绑定 Esc 键"
		bind_esc.focus_mode = Control.FOCUS_NONE
		bind_esc.tooltip_text = "由于按 Esc 默认取消录制，可点击此按钮直接绑定 Esc 键。"
		bind_esc.pressed.connect(func() -> void:
			hide()
			binding_captured.emit({"type": "key", "physical_keycode": KEY_ESCAPE, "key_name": "Escape"}))
		footer.add_child(bind_esc)

		var spacer := Control.new()
		spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		footer.add_child(spacer)

		var cancel := Button.new()
		cancel.name = "CancelCaptureButton"
		cancel.text = "取消 (Esc)"
		cancel.focus_mode = Control.FOCUS_NONE
		cancel.pressed.connect(hide)
		footer.add_child(cancel)

	func open_for(action_display: String, replacing: bool) -> void:
		title = ("替换按键 · %s" if replacing else "添加按键 · %s") % action_display
		if is_instance_valid(_title_label):
			_title_label.text = "正在为「%s」%s：" % [action_display, "替换绑定按键" if replacing else "录制新按键"]
		popup_centered(Vector2i(440, 240))
		grab_focus()

	func _input(event: InputEvent) -> void:
		if not visible:
			return
		if event is InputEventKey:
			var key_ev := event as InputEventKey
			if not key_ev.pressed or key_ev.echo:
				return
			set_input_as_handled()
			if key_ev.keycode == KEY_ESCAPE or key_ev.physical_keycode == KEY_ESCAPE:
				hide()
				return
			var binding := InputMapping.binding_from_event(key_ev)
			if not binding.is_empty():
				hide()
				binding_captured.emit(binding)
		elif event is InputEventJoypadButton:
			var joy_btn := event as InputEventJoypadButton
			if not joy_btn.pressed:
				return
			set_input_as_handled()
			var binding := InputMapping.binding_from_event(joy_btn)
			if not binding.is_empty():
				hide()
				binding_captured.emit(binding)
		elif event is InputEventJoypadMotion:
			var joy_axis := event as InputEventJoypadMotion
			if absf(joy_axis.axis_value) < 0.65:
				return
			set_input_as_handled()
			var binding := InputMapping.binding_from_event(joy_axis)
			if not binding.is_empty():
				hide()
				binding_captured.emit(binding)

	func _on_pad_gui_input(event: InputEvent) -> void:
		if not visible:
			return
		if event is InputEventMouseButton:
			var mouse_ev := event as InputEventMouseButton
			if not mouse_ev.pressed:
				return
			var binding := InputMapping.binding_from_event(mouse_ev)
			if not binding.is_empty():
				_pad.accept_event()
				hide()
				binding_captured.emit(binding)


func _ready() -> void:
	title = "按键映射表"
	min_size = Vector2i(580, 420)
	close_requested.connect(hide)

	var bg := PanelContainer.new()
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.theme = WorkspaceTheme.workspace()
	bg.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.BG, Color(0, 0, 0, 0), 0, Vector2(14, 14)))
	add_child(bg)

	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 10)
	bg.add_child(body)

	var header := VBoxContainer.new()
	header.add_theme_constant_override("separation", 4)
	body.add_child(header)

	var heading := Label.new()
	heading.text = "游戏默认按键映射表"
	heading.theme_type_variation = "TimelineTitle"
	heading.add_theme_font_size_override("font_size", 16)
	header.add_child(heading)

	var hint := Label.new()
	hint.text = "配置逻辑按键对应的默认输入（支持键盘、鼠标与手柄）。修改后自动保存到 res://data/projectx_input_map.json；玩家在游戏内改键时会通过 PXInputMap 覆盖保存至 user://。"
	hint.theme_type_variation = "TimelineMutedLabel"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	header.add_child(hint)

	var toolbar := HBoxContainer.new()
	toolbar.add_theme_constant_override("separation", 8)
	body.add_child(toolbar)

	var reload_btn := Button.new()
	reload_btn.name = "ReloadInputMap"
	reload_btn.text = "刷新"
	reload_btn.focus_mode = Control.FOCUS_NONE
	reload_btn.pressed.connect(refresh)
	toolbar.add_child(reload_btn)

	_undo_button = Button.new()
	_undo_button.name = "UndoInputMap"
	_undo_button.text = "撤销"
	_undo_button.focus_mode = Control.FOCUS_NONE
	_undo_button.tooltip_text = "Ctrl+Z"
	_undo_button.pressed.connect(_undo)
	toolbar.add_child(_undo_button)

	_redo_button = Button.new()
	_redo_button.name = "RedoInputMap"
	_redo_button.text = "重做"
	_redo_button.focus_mode = Control.FOCUS_NONE
	_redo_button.tooltip_text = "Ctrl+Y / Ctrl+Shift+Z"
	_redo_button.pressed.connect(_redo)
	toolbar.add_child(_redo_button)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	toolbar.add_child(spacer)

	var reset_all_btn := Button.new()
	reset_all_btn.name = "ResetAllInputMap"
	reset_all_btn.text = "恢复全部默认"
	reset_all_btn.focus_mode = Control.FOCUS_NONE
	reset_all_btn.pressed.connect(func() -> void: _reset_confirm.popup_centered())
	toolbar.add_child(reset_all_btn)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(scroll)

	var scroll_margin := MarginContainer.new()
	scroll_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side in ["left", "top", "right", "bottom"]:
		scroll_margin.add_theme_constant_override("margin_" + side, 8)
	scroll.add_child(scroll_margin)

	_rows = VBoxContainer.new()
	_rows.name = "InputMapActionRows"
	_rows.add_theme_constant_override("separation", 8)
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll_margin.add_child(_rows)

	_conflict_panel = PanelContainer.new()
	_conflict_panel.name = "InputMapConflictPanel"
	_conflict_panel.add_theme_stylebox_override("panel", WorkspaceTheme.surface(Color("342e24"), WorkspaceTheme.AMBER.darkened(0.2), 6, Vector2(10, 8)))
	_conflict_panel.visible = false
	body.add_child(_conflict_panel)

	_conflict_label = Label.new()
	_conflict_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_conflict_label.add_theme_color_override("font_color", WorkspaceTheme.AMBER)
	_conflict_panel.add_child(_conflict_label)

	_status = Label.new()
	_status.name = "InputMapStatus"
	_status.theme_type_variation = "TimelineMutedLabel"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(_status)

	_reset_confirm = ConfirmationDialog.new()
	_reset_confirm.title = "恢复全部默认按键"
	_reset_confirm.dialog_text = "确定将所有按键映射恢复为内置默认配置？此操作可撤销。"
	_reset_confirm.confirmed.connect(_reset_all)
	add_child(_reset_confirm)

	_capture_window = _CaptureWindow.new()
	_capture_window.binding_captured.connect(_on_binding_captured)
	add_child(_capture_window)

	refresh()


func refresh() -> void:
	if not is_instance_valid(_rows):
		return
	InputMapping.reload_mapping()
	_rebuild_rows()
	var err := InputMapping.get_last_error()
	_status.text = err if not err.is_empty() else "当前文件：%s" % InputMapping.storage_path
	input_map_changed.emit()


func _rebuild_rows() -> void:
	for child in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()

	var actions := InputMapping.get_default_actions()
	for action in actions:
		var action_id := StringName(action.get("id", ""))
		var display := String(action.get("display_name", action_id))
		var bindings: Array = action.get("bindings", [])
		_rows.add_child(_build_action_card(action_id, display, bindings))

	_sync_conflicts()
	_undo_button.disabled = _undo_stack.is_empty()
	_redo_button.disabled = _redo_stack.is_empty()


func _build_action_card(action_id: StringName, display: String, bindings: Array) -> PanelContainer:
	var card := PanelContainer.new()
	card.name = "ActionRow_%s" % action_id
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.SURFACE, WorkspaceTheme.LINE, 8, Vector2(12, 10)))

	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 8)
	card.add_child(content)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	content.add_child(top)

	var name_label := Label.new()
	name_label.text = display
	name_label.theme_type_variation = "TimelineTitle"
	top.add_child(name_label)

	var id_label := Label.new()
	id_label.text = "(%s)" % action_id
	id_label.theme_type_variation = "TimelineMutedLabel"
	id_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(id_label)

	var add_btn := Button.new()
	add_btn.name = "AddBinding_%s" % action_id
	add_btn.text = "＋ 添加按键"
	add_btn.focus_mode = Control.FOCUS_NONE
	add_btn.theme_type_variation = "TimelinePrimaryButton"
	add_btn.pressed.connect(_start_capture.bind(action_id, -1, display))
	top.add_child(add_btn)

	var reset_btn := Button.new()
	reset_btn.name = "ResetAction_%s" % action_id
	reset_btn.text = "恢复默认"
	reset_btn.focus_mode = Control.FOCUS_NONE
	reset_btn.theme_type_variation = "TimelineQuietButton"
	reset_btn.pressed.connect(_reset_action.bind(action_id, display))
	top.add_child(reset_btn)

	var chips := HFlowContainer.new()
	chips.add_theme_constant_override("h_separation", 8)
	chips.add_theme_constant_override("v_separation", 6)
	content.add_child(chips)

	if bindings.is_empty():
		var empty_lbl := Label.new()
		empty_lbl.text = "当前未绑定任何按键，点击右侧「＋ 添加按键」进行录制。"
		empty_lbl.theme_type_variation = "TimelineMutedLabel"
		chips.add_child(empty_lbl)
	else:
		for i in range(bindings.size()):
			var binding: Dictionary = bindings[i]
			chips.add_child(_build_binding_chip(action_id, display, i, binding))

	return card


func _build_binding_chip(action_id: StringName, display: String, index: int, binding: Dictionary) -> PanelContainer:
	var chip := PanelContainer.new()
	chip.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.ROW, WorkspaceTheme.ACCENT.darkened(0.35), 6, Vector2(6, 4)))

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	chip.add_child(row)

	var rebind_btn := Button.new()
	rebind_btn.text = InputMapping.format_binding(binding)
	rebind_btn.focus_mode = Control.FOCUS_NONE
	rebind_btn.theme_type_variation = "TimelineQuietButton"
	rebind_btn.tooltip_text = "点击重新录制此按键"
	rebind_btn.pressed.connect(_start_capture.bind(action_id, index, display))
	row.add_child(rebind_btn)

	var remove_btn := Button.new()
	remove_btn.text = "×"
	remove_btn.focus_mode = Control.FOCUS_NONE
	remove_btn.theme_type_variation = "TimelineQuietButton"
	remove_btn.tooltip_text = "移除此按键绑定"
	remove_btn.pressed.connect(_remove_binding.bind(action_id, index, display))
	row.add_child(remove_btn)

	return chip


func _start_capture(action_id: StringName, slot_index: int, display: String) -> void:
	_capture_action_id = action_id
	_capture_slot_index = slot_index
	_capture_window.open_for(display, slot_index >= 0)


func _on_binding_captured(binding: Dictionary) -> void:
	if _capture_action_id.is_empty():
		return
	var before := InputMapping.get_default_actions()
	var ok := false
	if _capture_slot_index >= 0:
		ok = InputMapping.replace_default_binding(_capture_action_id, _capture_slot_index, binding)
	else:
		ok = InputMapping.add_default_binding(_capture_action_id, binding)
	var action_name := InputMapping.get_action_display_name(_capture_action_id)
	_capture_action_id = &""
	_capture_slot_index = -1
	if not ok:
		_status.text = InputMapping.get_last_error()
		return
	_record_change(before, "已更新「%s」的按键映射：%s。" % [action_name, InputMapping.format_binding(binding)])


func _remove_binding(action_id: StringName, index: int, display: String) -> void:
	var before := InputMapping.get_default_actions()
	if not InputMapping.remove_default_binding(action_id, index):
		_status.text = InputMapping.get_last_error()
		return
	_record_change(before, "已移除「%s」的一个按键绑定。" % display)


func _reset_action(action_id: StringName, display: String) -> void:
	var before := InputMapping.get_default_actions()
	if not InputMapping.reset_default_action(action_id):
		_status.text = InputMapping.get_last_error()
		return
	_record_change(before, "已将「%s」恢复为默认按键。" % display)


func _reset_all() -> void:
	var before := InputMapping.get_default_actions()
	if not InputMapping.reset_all_to_builtin_defaults():
		_status.text = InputMapping.get_last_error()
		return
	_record_change(before, "已将全部按键恢复为默认配置。")


func _record_change(before: Array[Dictionary], message: String) -> void:
	var after := InputMapping.get_default_actions()
	if before == after:
		_rebuild_rows()
		_status.text = message
		return
	_undo_stack.append({"before": before, "after": after})
	_redo_stack.clear()
	_rebuild_rows()
	_status.text = message
	input_map_changed.emit()


func _undo() -> void:
	if _undo_stack.is_empty():
		return
	var change: Dictionary = _undo_stack.back()
	if not _restore(change.before, change.after):
		return
	_undo_stack.pop_back()
	_redo_stack.append(change)
	_rebuild_rows()
	_status.text = "已撤销并保存按键映射。"
	input_map_changed.emit()


func _redo() -> void:
	if _redo_stack.is_empty():
		return
	var change: Dictionary = _redo_stack.back()
	if not _restore(change.after, change.before):
		return
	_redo_stack.pop_back()
	_undo_stack.append(change)
	_rebuild_rows()
	_status.text = "已重做并保存按键映射。"
	input_map_changed.emit()


func _restore(target: Array, expected: Array) -> bool:
	InputMapping.reload_mapping()
	if InputMapping.get_default_actions() != expected:
		_status.text = "按键映射文件已在外部修改，请先刷新再继续。"
		return false
	if not InputMapping.restore_defaults_table(target):
		_status.text = InputMapping.get_last_error()
		return false
	return true


func _sync_conflicts() -> void:
	var conflicts := InputMapping.find_conflicts()
	if conflicts.is_empty():
		_conflict_panel.visible = false
		return
	var lines := PackedStringArray()
	for bkey in conflicts:
		var info: Dictionary = conflicts[bkey]
		var actions_text := "、".join(info.get("actions", []))
		lines.append("提示：按键「%s」同时绑定在 %s。" % [info.get("label", ""), actions_text])
	_conflict_label.text = "\n".join(lines)
	_conflict_panel.visible = true


func _unhandled_key_input(event: InputEvent) -> void:
	if _capture_window != null and _capture_window.visible:
		return
	if not event is InputEventKey or not event.pressed or event.echo or not event.is_command_or_control_pressed():
		return
	if event.keycode == KEY_Z:
		if event.shift_pressed:
			_redo()
		else:
			_undo()
		set_input_as_handled()
	elif event.keycode == KEY_Y:
		_redo()
		set_input_as_handled()
