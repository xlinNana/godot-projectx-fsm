@tool
extends Window
## Native editor window wrapper around the dockable InputMapEditorPanel.
## Use InputMapEditor.create_panel() or InputMapEditor.InputMapEditorPanel for
## cross-window docking; instantiating this script directly stays backward-compatible.

signal input_map_changed

const InputMapping = preload("res://addons/projectx_fsm/runtime/input_map.gd")
const WorkspaceTheme = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")

var panel: InputMapEditorPanel


static func create_panel() -> InputMapEditorPanel:
	return InputMapEditorPanel.new()


class _CaptureWindow extends Window:
	signal binding_captured(binding: Dictionary)
	signal capture_closed

	var _title_label: Label
	var _pad: PanelContainer
	var _pad_label: Label

	func _init() -> void:
		title = "录制按键"
		visible = false
		unresizable = true
		exclusive = true
		transient = true
		min_size = Vector2i(420, 230)
		size = Vector2i(440, 240)
		close_requested.connect(_close)

	func _ready() -> void:
		var bg := PanelContainer.new()
		bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		bg.theme = WorkspaceTheme.workspace()
		bg.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.BG, WorkspaceTheme.BORDER_SUBTLE, 0, Vector2(16, 14)))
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
		_pad.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.PREVIEW_BG, Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.72), WorkspaceTheme.RADIUS_LG, Vector2(16, 14)))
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
		bind_esc.theme_type_variation = "ToolbarButton"
		bind_esc.tooltip_text = "由于按 Esc 默认取消录制，可点击此按钮直接绑定 Esc 键。"
		bind_esc.pressed.connect(func() -> void:
			_finish_with_binding({"type": "key", "physical_keycode": KEY_ESCAPE, "key_name": "Escape"}))
		footer.add_child(bind_esc)

		var spacer := Control.new()
		spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		footer.add_child(spacer)

		var cancel := Button.new()
		cancel.name = "CancelCaptureButton"
		cancel.text = "取消 (Esc)"
		cancel.focus_mode = Control.FOCUS_NONE
		cancel.theme_type_variation = "ToolbarButton"
		cancel.pressed.connect(_close)
		footer.add_child(cancel)

	func open_for(action_display: String, replacing: bool, host_window: Window = null) -> void:
		title = ("替换按键 · %s" if replacing else "添加按键 · %s") % action_display
		var target_size := Vector2i(440, 240)
		if is_instance_valid(host_window):
			if get_parent() != host_window:
				hide()
				if get_parent() != null:
					reparent(host_window, false)
				else:
					host_window.add_child(self)
			if is_instance_valid(_title_label):
				_title_label.text = "正在为「%s」%s：" % [action_display, "替换绑定按键" if replacing else "录制新按键"]
			if host_window.size.x > 0 and host_window.size.y > 0:
				var target_pos := host_window.position + (host_window.size - target_size) / 2
				popup(Rect2i(target_pos, target_size))
			else:
				popup_centered(target_size)
		else:
			if is_instance_valid(_title_label):
				_title_label.text = "正在为「%s」%s：" % [action_display, "替换绑定按键" if replacing else "录制新按键"]
			popup_centered(target_size)
		grab_focus()

	func _close() -> void:
		hide()
		capture_closed.emit()

	func _finish_with_binding(binding: Dictionary) -> void:
		hide()
		binding_captured.emit(binding)
		capture_closed.emit()

	func _input(event: InputEvent) -> void:
		if not visible:
			return
		if event is InputEventKey:
			var key_ev := event as InputEventKey
			if not key_ev.pressed or key_ev.echo:
				return
			set_input_as_handled()
			if key_ev.keycode == KEY_ESCAPE or key_ev.physical_keycode == KEY_ESCAPE:
				_close()
				return
			var binding := InputMapping.binding_from_event(key_ev)
			if not binding.is_empty():
				_finish_with_binding(binding)
		elif event is InputEventJoypadButton:
			var joy_btn := event as InputEventJoypadButton
			if not joy_btn.pressed:
				return
			set_input_as_handled()
			var binding := InputMapping.binding_from_event(joy_btn)
			if not binding.is_empty():
				_finish_with_binding(binding)
		elif event is InputEventJoypadMotion:
			var joy_axis := event as InputEventJoypadMotion
			if absf(joy_axis.axis_value) < 0.65:
				return
			set_input_as_handled()
			var binding := InputMapping.binding_from_event(joy_axis)
			if not binding.is_empty():
				_finish_with_binding(binding)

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
				_finish_with_binding(binding)


class InputMapEditorPanel extends VBoxContainer:
	## Reusable dockable panel for configuring the project-wide input mapping table.
	## Saves changes immediately to res://data/projectx_input_map.json with local Undo/Redo.

	signal input_map_changed

	## When true, the hosting DockHostWindow/Window dispatches shortcuts via
	## handle_shortcut(), so _unhandled_key_input() will not double-fire.
	var external_shortcut_routing: bool = false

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
	var _last_handled_event_id: int = 0
	var _ui_built: bool = false
	var _disposed: bool = false

	func _init() -> void:
		name = "InputMapEditorPanel"
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		size_flags_vertical = Control.SIZE_EXPAND_FILL

	func _ready() -> void:
		_ensure_ui()
		reload_from_disk(false)

	func _notification(what: int) -> void:
		if what == NOTIFICATION_PREDELETE:
			dispose()

	func _exit_tree() -> void:
		if _disposed or is_queued_for_deletion():
			dispose()

	func get_host_window() -> Window:
		return get_window()

	func _ensure_ui() -> void:
		if _ui_built and is_instance_valid(_rows):
			return
		_ui_built = true
		theme = WorkspaceTheme.workspace()

		var bg := PanelContainer.new()
		bg.name = "InputMapBackground"
		bg.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bg.size_flags_vertical = Control.SIZE_EXPAND_FILL
		bg.add_theme_stylebox_override("panel", WorkspaceTheme.flat_surface(WorkspaceTheme.BG))
		add_child(bg)

		var shell := VBoxContainer.new()
		shell.add_theme_constant_override("separation", 0)
		shell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		shell.size_flags_vertical = Control.SIZE_EXPAND_FILL
		bg.add_child(shell)

		var toolbar_strip := PanelContainer.new()
		toolbar_strip.name = "InputMapToolbarStrip"
		toolbar_strip.theme_type_variation = "ToolbarStrip"
		shell.add_child(toolbar_strip)

		var toolbar := HBoxContainer.new()
		toolbar.add_theme_constant_override("separation", 6)
		toolbar_strip.add_child(toolbar)

		var reload_btn := Button.new()
		reload_btn.name = "ReloadInputMap"
		reload_btn.text = "刷新"
		reload_btn.focus_mode = Control.FOCUS_NONE
		reload_btn.theme_type_variation = "ToolbarButton"
		reload_btn.pressed.connect(refresh)
		toolbar.add_child(reload_btn)

		var toolbar_sep := VSeparator.new()
		toolbar_sep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		toolbar_sep.custom_minimum_size.y = 18
		toolbar.add_child(toolbar_sep)

		_undo_button = Button.new()
		_undo_button.name = "UndoInputMap"
		_undo_button.text = "撤销"
		_undo_button.focus_mode = Control.FOCUS_NONE
		_undo_button.theme_type_variation = "ToolbarButton"
		_undo_button.tooltip_text = "Ctrl+Z"
		_undo_button.pressed.connect(undo)
		toolbar.add_child(_undo_button)

		_redo_button = Button.new()
		_redo_button.name = "RedoInputMap"
		_redo_button.text = "重做"
		_redo_button.focus_mode = Control.FOCUS_NONE
		_redo_button.theme_type_variation = "ToolbarButton"
		_redo_button.tooltip_text = "Ctrl+Y / Ctrl+Shift+Z"
		_redo_button.pressed.connect(redo)
		toolbar.add_child(_redo_button)

		var spacer := Control.new()
		spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		toolbar.add_child(spacer)

		var reset_all_btn := Button.new()
		reset_all_btn.name = "ResetAllInputMap"
		reset_all_btn.text = "恢复全部默认"
		reset_all_btn.focus_mode = Control.FOCUS_NONE
		reset_all_btn.theme_type_variation = "DangerButton"
		reset_all_btn.pressed.connect(_open_reset_confirm)
		toolbar.add_child(reset_all_btn)

		var body_margin := MarginContainer.new()
		body_margin.name = "InputMapBodyMargin"
		body_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		body_margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
		for side in ["left", "top", "right", "bottom"]:
			body_margin.add_theme_constant_override("margin_" + side, 12)
		shell.add_child(body_margin)

		var body := VBoxContainer.new()
		body.add_theme_constant_override("separation", 10)
		body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		body.size_flags_vertical = Control.SIZE_EXPAND_FILL
		body_margin.add_child(body)

		var header_card := PanelContainer.new()
		header_card.name = "InputMapHeaderCard"
		header_card.theme_type_variation = "SurfaceCard"
		body.add_child(header_card)

		var header := VBoxContainer.new()
		header.add_theme_constant_override("separation", 4)
		header_card.add_child(header)

		var heading := Label.new()
		heading.text = "游戏默认按键映射表"
		heading.theme_type_variation = "TimelineTitle"
		heading.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_TITLE)
		header.add_child(heading)

		var hint := Label.new()
		hint.text = "配置逻辑按键对应的默认输入（支持键盘、鼠标与手柄）。修改后自动保存到 res://data/projectx_input_map.json；玩家在游戏内改键时会通过 PXInputMap 覆盖保存至 user://。"
		hint.theme_type_variation = "TimelineMutedLabel"
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		header.add_child(hint)

		var scroll := ScrollContainer.new()
		scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		body.add_child(scroll)

		var scroll_margin := MarginContainer.new()
		scroll_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for side in ["left", "top", "right", "bottom"]:
			scroll_margin.add_theme_constant_override("margin_" + side, 4)
		scroll.add_child(scroll_margin)

		_rows = VBoxContainer.new()
		_rows.name = "InputMapActionRows"
		_rows.add_theme_constant_override("separation", 8)
		_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		scroll_margin.add_child(_rows)

		_conflict_panel = PanelContainer.new()
		_conflict_panel.name = "InputMapConflictPanel"
		_conflict_panel.add_theme_stylebox_override("panel", WorkspaceTheme.surface(Color(WorkspaceTheme.WARNING.r, WorkspaceTheme.WARNING.g, WorkspaceTheme.WARNING.b, 0.12), Color(WorkspaceTheme.WARNING.r, WorkspaceTheme.WARNING.g, WorkspaceTheme.WARNING.b, 0.45), WorkspaceTheme.RADIUS_MD, Vector2(12, 8)))
		_conflict_panel.visible = false
		body.add_child(_conflict_panel)

		_conflict_label = Label.new()
		_conflict_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_conflict_label.add_theme_color_override("font_color", WorkspaceTheme.WARNING)
		_conflict_panel.add_child(_conflict_label)

		_status = Label.new()
		_status.name = "InputMapStatus"
		_status.theme_type_variation = "TimelineMutedLabel"
		_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		body.add_child(_status)

		_ensure_reset_confirm()
		_ensure_capture_window()

	func _ensure_reset_confirm() -> void:
		if is_instance_valid(_reset_confirm):
			return
		_reset_confirm = ConfirmationDialog.new()
		_reset_confirm.visible = false
		_reset_confirm.title = "恢复全部默认按键"
		_reset_confirm.dialog_text = "确定将所有按键映射恢复为内置默认配置？此操作可撤销。"
		_reset_confirm.confirmed.connect(_on_reset_confirmed)
		_reset_confirm.canceled.connect(_reclaim_reset_confirm)
		_reset_confirm.close_requested.connect(_reclaim_reset_confirm)
		add_child(_reset_confirm)

	func _ensure_capture_window() -> void:
		if is_instance_valid(_capture_window):
			return
		_capture_window = _CaptureWindow.new()
		_capture_window.visible = false
		_capture_window.binding_captured.connect(_on_binding_captured)
		_capture_window.capture_closed.connect(_reclaim_capture_window)
		add_child(_capture_window)

	func _open_reset_confirm() -> void:
		_ensure_reset_confirm()
		var host := get_window()
		if is_instance_valid(host):
			if _reset_confirm.get_parent() != host:
				_reset_confirm.hide()
				if _reset_confirm.get_parent() != null:
					_reset_confirm.reparent(host, false)
				else:
					host.add_child(_reset_confirm)
			if host.size.x > 0 and host.size.y > 0:
				var dialog_size := _reset_confirm.get_contents_minimum_size()
				var target_size := Vector2i(maxi(360, int(dialog_size.x)), maxi(120, int(dialog_size.y)))
				var target_pos := host.position + (host.size - target_size) / 2
				_reset_confirm.popup(Rect2i(target_pos, target_size))
			else:
				_reset_confirm.popup_centered()
		else:
			_reset_confirm.popup_centered()

	func _on_reset_confirmed() -> void:
		_reclaim_reset_confirm()
		_reset_all()

	func _reclaim_reset_confirm() -> void:
		_reclaim_popup(_reset_confirm)

	func _reclaim_capture_window() -> void:
		_reclaim_popup(_capture_window)

	func _reclaim_popup(popup_window: Window) -> void:
		if not is_instance_valid(popup_window) or popup_window.is_queued_for_deletion():
			return
		popup_window.visible = false
		popup_window.hide()
		if _disposed or is_queued_for_deletion():
			return
		if popup_window.get_parent() != self:
			if popup_window.get_parent() != null:
				popup_window.reparent(self, false)
			else:
				add_child(popup_window)
		popup_window.visible = false

	func prepare_for_reparent() -> void:
		_reclaim_capture_window()
		_reclaim_reset_confirm()

	func after_reparent() -> void:
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		size_flags_vertical = Control.SIZE_EXPAND_FILL

	func dispose() -> void:
		if _disposed:
			return
		_disposed = true
		if is_instance_valid(_capture_window):
			_capture_window.hide()
			if _capture_window.get_parent() != self:
				_capture_window.queue_free()
		if is_instance_valid(_reset_confirm):
			_reset_confirm.hide()
			if _reset_confirm.get_parent() != self:
				_reset_confirm.queue_free()

	func reload_from_disk(emit_changed: bool = false) -> void:
		_ensure_ui()
		if not is_instance_valid(_rows):
			return
		InputMapping.reload_mapping()
		_rebuild_rows()
		var err := InputMapping.get_last_error()
		_status.text = err if not err.is_empty() else "当前文件：%s" % InputMapping.storage_path
		if emit_changed:
			input_map_changed.emit()

	func refresh() -> void:
		reload_from_disk(true)

	func can_undo() -> bool:
		return not _undo_stack.is_empty()

	func can_redo() -> bool:
		return not _redo_stack.is_empty()

	func undo() -> void:
		_undo()

	func redo() -> void:
		_redo()

	func handle_shortcut(event: InputEventKey) -> bool:
		if is_instance_valid(_capture_window) and _capture_window.visible:
			return false
		if event == null or not event.pressed or event.echo or not event.is_command_or_control_pressed():
			return false
		if is_inside_tree():
			var vp := get_viewport()
			if vp != null:
				var focus := vp.gui_get_focus_owner()
				if focus is LineEdit or focus is TextEdit:
					return false
		if event.keycode == KEY_Z:
			_last_handled_event_id = event.get_instance_id()
			if event.shift_pressed:
				_redo()
			else:
				_undo()
			return true
		elif event.keycode == KEY_Y:
			_last_handled_event_id = event.get_instance_id()
			_redo()
			return true
		return false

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
		card.theme_type_variation = "SurfaceCard"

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
		reset_btn.theme_type_variation = "ToolbarButton"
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
		chip.add_theme_stylebox_override("panel", WorkspaceTheme.pill_surface(WorkspaceTheme.SURFACE_ELEVATED, Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.35), Vector2(6, 2)))

		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 2)
		chip.add_child(row)

		var rebind_btn := Button.new()
		rebind_btn.text = InputMapping.format_binding(binding)
		rebind_btn.focus_mode = Control.FOCUS_NONE
		rebind_btn.theme_type_variation = "ToolbarButton"
		rebind_btn.tooltip_text = "点击重新录制此按键"
		rebind_btn.pressed.connect(_start_capture.bind(action_id, index, display))
		row.add_child(rebind_btn)

		var remove_btn := Button.new()
		remove_btn.text = "×"
		remove_btn.focus_mode = Control.FOCUS_NONE
		remove_btn.theme_type_variation = "ToolbarButton"
		remove_btn.tooltip_text = "移除此按键绑定"
		remove_btn.pressed.connect(_remove_binding.bind(action_id, index, display))
		row.add_child(remove_btn)

		return chip

	func _start_capture(action_id: StringName, slot_index: int, display: String) -> void:
		_ensure_capture_window()
		_capture_action_id = action_id
		_capture_slot_index = slot_index
		_capture_window.open_for(display, slot_index >= 0, get_window())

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
		if external_shortcut_routing or not is_visible_in_tree():
			return
		if not event is InputEventKey:
			return
		if event.get_instance_id() == _last_handled_event_id:
			return
		if handle_shortcut(event as InputEventKey):
			get_viewport().set_input_as_handled()


func _ready() -> void:
	title = "按键映射表"
	min_size = Vector2i(580, 420)
	if not close_requested.is_connected(hide):
		close_requested.connect(hide)
	if not window_input.is_connected(_on_window_input):
		window_input.connect(_on_window_input)
	_ensure_panel()


func _ensure_panel() -> void:
	if is_instance_valid(panel):
		return
	panel = InputMapEditorPanel.new()
	panel.external_shortcut_routing = true
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.input_map_changed.connect(func() -> void: input_map_changed.emit())
	add_child(panel)


func refresh() -> void:
	_ensure_panel()
	panel.refresh()


func reload_from_disk(emit_changed: bool = false) -> void:
	_ensure_panel()
	panel.reload_from_disk(emit_changed)


func handle_shortcut(event: InputEventKey) -> bool:
	_ensure_panel()
	return panel.handle_shortcut(event)


func _on_window_input(event: InputEvent) -> void:
	if event is InputEventKey and is_instance_valid(panel) and panel.handle_shortcut(event as InputEventKey):
		set_input_as_handled()
