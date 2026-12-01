@tool
extends Window
## A native timeline shell; the owning FSM keeps the document and shortcuts.

const WorkspaceTheme = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")
const CaptionButton = preload("res://addons/projectx_fsm/editor/window_caption_button.gd")
const RESIZE_BORDER := 6

signal pinned_changed(enabled: bool)

var _root: VBoxContainer
var _background: ColorRect
var _title_bar: HBoxContainer
var _title_dragger: Control
var _heading: Label
var _pin_button: Button
var _minimize_button: Button
var _maximize_button: Button
var _close_button: Button
var _content: Control
var _caption: String = "Timeline"
var _close_tooltip: String = "关闭时间轴窗口"
var _pin_tooltip: String = "让 Timeline 保持在其他窗口上方，方便对照编辑 FSM。"
var _pinned: bool = false
var _has_shown: bool = false
var _maximized: bool = false
var _restore_rect := Rect2i()
var _mode_before_minimize: int = Window.MODE_WINDOWED
var _resize_grips: Array[Control] = []
var _title_drag_pending: bool = false
var _title_dragging: bool = false
var _title_press_position := Vector2i.ZERO
var _title_pointer_offset := Vector2i.ZERO
var _minimized_views: Dictionary = {}
var _view_pins: Dictionary = {}
var _view_generation: int = 0


func _init() -> void:
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	visible = false
	force_native = true
	borderless = true
	transient = false
	exclusive = false
	title = "Timeline"
	size = Vector2i(1100, 800)
	min_size = Vector2i(720, 560)
	initial_position = Window.WINDOW_INITIAL_POSITION_CENTER_MAIN_WINDOW_SCREEN
	close_requested.connect(_cancel_title_drag)
	size_changed.connect(_sync_window_controls)


func _ready() -> void:
	_ensure_ui()


func _exit_tree() -> void:
	_clear_view_pins()


func set_content(content: Control) -> void:
	_ensure_ui()
	if not is_instance_valid(content): return
	_content = content
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	if content.get_parent() != _root:
		if content.get_parent() != null: content.reparent(_root)
		else: _root.add_child(content)


func set_caption(text: String) -> void:
	_caption = text
	title = text
	_ensure_ui()
	_heading.text = text
	_heading.tooltip_text = text
	_title_dragger.tooltip_text = text + "\n拖动移动窗口，双击最大化或还原。"


func configure_chrome(close_tooltip: String = "", pin_tooltip: String = "") -> void:
	if not close_tooltip.is_empty():
		_close_tooltip = close_tooltip
	if not pin_tooltip.is_empty():
		_pin_tooltip = pin_tooltip
	_ensure_ui()
	if is_instance_valid(_close_button):
		_close_button.tooltip_text = _close_tooltip
	_sync_pin_button()


func _ensure_ui() -> void:
	if is_instance_valid(_root): return
	theme = WorkspaceTheme.workspace()
	_background = ColorRect.new()
	_background.name = "TimelineBackground"
	_background.color = WorkspaceTheme.BG
	_background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_background)
	_background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root = VBoxContainer.new()
	_root.name = "TimelineWorkspace"
	_root.add_theme_constant_override("separation", 0)
	add_child(_root)
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var margin := MarginContainer.new()
	margin.name = "TimelineTitleMargin"
	margin.add_theme_constant_override("margin_left", 14)
	_root.add_child(margin)
	_title_bar = HBoxContainer.new()
	_title_bar.name = "CustomTitleBar"
	_title_bar.custom_minimum_size.y = 44
	_title_bar.add_theme_constant_override("separation", 4)
	margin.add_child(_title_bar)
	_title_dragger = Control.new()
	_title_dragger.name = "WindowDragArea"
	_title_dragger.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_dragger.custom_minimum_size.x = 120
	_title_dragger.mouse_filter = Control.MOUSE_FILTER_STOP
	_title_dragger.tooltip_text = "拖动移动窗口，双击最大化或还原。"
	_title_dragger.gui_input.connect(_on_title_input)
	_title_bar.add_child(_title_dragger)
	_heading = Label.new()
	_heading.name = "TimelineWindowTitle"
	_heading.theme_type_variation = "TimelineTitle"
	_heading.text = _caption
	_heading.clip_text = true
	_heading.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_heading.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_heading.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title_dragger.add_child(_heading)
	_heading.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_pin_button = Button.new()
	_pin_button.name = "PinTimelineWindow"
	_pin_button.toggle_mode = true
	_pin_button.focus_mode = Control.FOCUS_NONE
	_pin_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_pin_button.toggled.connect(func(enabled: bool) -> void:
		set_pinned(enabled)
		pinned_changed.emit(enabled))
	_title_bar.add_child(_pin_button)
	var separator := VSeparator.new()
	separator.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	separator.custom_minimum_size.y = 18
	_title_bar.add_child(separator)
	_minimize_button = _caption_button("minimize", "最小化", _minimize_window)
	_maximize_button = _caption_button("maximize", "最大化", _toggle_maximized)
	_close_button = _caption_button("close", _close_tooltip, func() -> void: close_requested.emit())
	_build_resize_grips()
	_sync_pin_button()
	_sync_window_controls()


func _caption_button(glyph: String, tooltip: String, action: Callable) -> Button:
	var button := CaptionButton.new()
	button.name = "Window" + glyph.capitalize()
	button.glyph = glyph
	button.tooltip_text = tooltip
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(44, 44)
	button.mouse_default_cursor_shape = Control.CURSOR_ARROW
	button.add_theme_stylebox_override("normal", WorkspaceTheme.surface(Color.TRANSPARENT, Color.TRANSPARENT, 0, Vector2.ZERO))
	button.add_theme_stylebox_override("hover", WorkspaceTheme.surface(Color("b3464f") if glyph == "close" else WorkspaceTheme.HEADER_HOVER, Color.TRANSPARENT, 0, Vector2.ZERO))
	button.add_theme_stylebox_override("pressed", WorkspaceTheme.surface(Color("903740") if glyph == "close" else WorkspaceTheme.HEADER_ACTIVE, Color.TRANSPARENT, 0, Vector2.ZERO))
	button.pressed.connect(action)
	_title_bar.add_child(button)
	return button


func show_workspace() -> void:
	_ensure_ui()
	theme = WorkspaceTheme.workspace()
	_apply_pin_state()
	if mode == Window.MODE_MINIMIZED:
		_preserve_views(_minimized_views)
		# Change native styles before showing the borderless window again.
		hide()
		mode = Window.MODE_WINDOWED if _maximized else _mode_before_minimize
	show()
	if not _has_shown:
		initial_position = Window.WINDOW_INITIAL_POSITION_ABSOLUTE
		_has_shown = true
	if _maximized: _apply_maximized_bounds()
	_sync_window_controls()
	grab_focus()


func set_pinned(enabled: bool) -> void:
	_pinned = enabled
	_apply_pin_state()
	_sync_pin_button()


func _apply_pin_state() -> void:
	if always_on_top == _pinned: return
	# Updating even an unchanged flag can clear WS_VISIBLE on a Windows
	# borderless child window. Real changes are applied while it is hidden.
	var was_visible := visible
	if was_visible:
		_preserve_views(_capture_views())
		hide()
	always_on_top = _pinned
	if was_visible:
		show()
		if mode != Window.MODE_MINIMIZED: grab_focus()


func _sync_pin_button() -> void:
	if not is_instance_valid(_pin_button): return
	_pin_button.set_pressed_no_signal(_pinned)
	_pin_button.text = "已置顶" if _pinned else "置顶"
	_pin_button.tooltip_text = "取消窗口置顶" if _pinned else _pin_tooltip
	_pin_button.theme_type_variation = "TimelinePrimaryButton" if _pinned else "TimelineQuietButton"


func _cancel_title_drag() -> void:
	_title_drag_pending = false
	_title_dragging = false


func _on_title_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_cancel_title_drag()
			if event.double_click: _toggle_maximized()
			else:
				_title_drag_pending = true
				_title_press_position = position + Vector2i(event.global_position)
				_title_pointer_offset = Vector2i(event.global_position)
		else:
			# Accumulated input may deliver release before the final motion.
			_move_title_drag(position + Vector2i(event.global_position))
			_cancel_title_drag()
		_title_dragger.accept_event()
	elif event is InputEventMouseMotion and (_title_drag_pending or _title_dragging):
		_move_title_drag(position + Vector2i(event.global_position))
		_title_dragger.accept_event()


func _move_title_drag(cursor: Vector2i) -> void:
	if _title_drag_pending and Vector2(cursor).distance_to(Vector2(_title_press_position)) >= 5.0:
		_title_drag_pending = false
		_title_dragging = true
		if _maximized:
			var ratio := clampf(float(_title_pointer_offset.x) / maxf(size.x, 1.0), 0.0, 1.0)
			var top_offset := clampi(_title_pointer_offset.y, 8, 36)
			_restore_window()
			_title_pointer_offset = Vector2i(roundi(size.x * ratio), top_offset)
	if _title_dragging: position = cursor - _title_pointer_offset


func _toggle_maximized() -> void:
	if _maximized: _restore_window()
	else:
		_preserve_views(_capture_views())
		_restore_rect = Rect2i(position, size)
		_maximized = true
		_apply_maximized_bounds()
	_sync_window_controls()


func _restore_window() -> void:
	_preserve_views(_capture_views())
	var was_visible := visible
	_maximized = false
	if was_visible: hide()
	mode = Window.MODE_WINDOWED
	if _restore_rect.has_area():
		size = _restore_rect.size
		position = _restore_rect.position
	if was_visible:
		show()
		grab_focus()
	_sync_window_controls()


func _apply_maximized_bounds() -> void:
	# Keep restore geometry ourselves; Windows borderless mode may still
	# report MODE_WINDOWED after maximizing the native client area.
	var work_area := DisplayServer.screen_get_usable_rect(current_screen)
	if work_area.has_area():
		position = work_area.position
		size = work_area.size


func _minimize_window() -> void:
	if mode != Window.MODE_MINIMIZED:
		_mode_before_minimize = Window.MODE_WINDOWED if _maximized else mode
	_minimized_views = _capture_views()
	mode = Window.MODE_MINIMIZED


func _sync_window_controls() -> void:
	if not is_instance_valid(_maximize_button): return
	_maximize_button.glyph = "restore" if _maximized else "maximize"
	_maximize_button.tooltip_text = "还原" if _maximized else "最大化"
	_maximize_button.queue_redraw()
	if mode != Window.MODE_MINIMIZED:
		_mode_before_minimize = Window.MODE_WINDOWED if _maximized else mode
	for grip in _resize_grips: grip.visible = mode == Window.MODE_WINDOWED and not _maximized


func _capture_views() -> Dictionary:
	var views := {}
	if not is_instance_valid(_content): return views
	for canvas in _content.find_children("*", "GraphEdit", true, false):
		views[canvas] = canvas.scroll_offset
	for scroll in _content.find_children("*", "ScrollContainer", true, false):
		views[scroll] = Vector2i(scroll.scroll_horizontal, scroll.scroll_vertical)
	return views


func _preserve_views(views: Dictionary) -> void:
	_clear_view_pins()
	_view_generation += 1
	for control in views:
		if not is_instance_valid(control): continue
		var callback := Callable(self, "_pin_view").bind(control, views[control])
		control.resized.connect(callback)
		_view_pins[control] = callback
		_pin_view(control, views[control])
	if not _view_pins.is_empty() and is_inside_tree():
		get_tree().create_timer(0.25).timeout.connect(Callable(self, "_release_view_pins").bind(_view_generation), CONNECT_ONE_SHOT)


func _pin_view(control: Control, offset: Variant) -> void:
	if not is_instance_valid(control): return
	if control is GraphEdit: control.set_deferred("scroll_offset", offset)
	elif control is ScrollContainer:
		control.set_deferred("scroll_horizontal", offset.x)
		control.set_deferred("scroll_vertical", offset.y)


func _release_view_pins(generation: int) -> void:
	if generation == _view_generation: _clear_view_pins()


func _clear_view_pins() -> void:
	for control in _view_pins:
		if is_instance_valid(control) and control.resized.is_connected(_view_pins[control]):
			control.resized.disconnect(_view_pins[control])
	_view_pins.clear()


func _build_resize_grips() -> void:
	_add_resize_grip(DisplayServer.WINDOW_EDGE_TOP_LEFT, Control.CURSOR_FDIAGSIZE, Vector4(0, 0, 0, 0), Vector4(0, 0, RESIZE_BORDER, RESIZE_BORDER))
	_add_resize_grip(DisplayServer.WINDOW_EDGE_TOP, Control.CURSOR_VSIZE, Vector4(0, 0, 1, 0), Vector4(RESIZE_BORDER, 0, -RESIZE_BORDER, RESIZE_BORDER))
	_add_resize_grip(DisplayServer.WINDOW_EDGE_TOP_RIGHT, Control.CURSOR_BDIAGSIZE, Vector4(1, 0, 1, 0), Vector4(-RESIZE_BORDER, 0, 0, RESIZE_BORDER))
	_add_resize_grip(DisplayServer.WINDOW_EDGE_LEFT, Control.CURSOR_HSIZE, Vector4(0, 0, 0, 1), Vector4(0, RESIZE_BORDER, RESIZE_BORDER, -RESIZE_BORDER))
	_add_resize_grip(DisplayServer.WINDOW_EDGE_RIGHT, Control.CURSOR_HSIZE, Vector4(1, 0, 1, 1), Vector4(-RESIZE_BORDER, RESIZE_BORDER, 0, -RESIZE_BORDER))
	_add_resize_grip(DisplayServer.WINDOW_EDGE_BOTTOM_LEFT, Control.CURSOR_BDIAGSIZE, Vector4(0, 1, 0, 1), Vector4(0, -RESIZE_BORDER, RESIZE_BORDER, 0))
	_add_resize_grip(DisplayServer.WINDOW_EDGE_BOTTOM, Control.CURSOR_VSIZE, Vector4(0, 1, 1, 1), Vector4(RESIZE_BORDER, -RESIZE_BORDER, -RESIZE_BORDER, 0))
	_add_resize_grip(DisplayServer.WINDOW_EDGE_BOTTOM_RIGHT, Control.CURSOR_FDIAGSIZE, Vector4(1, 1, 1, 1), Vector4(-RESIZE_BORDER, -RESIZE_BORDER, 0, 0))


func _add_resize_grip(edge: int, cursor: int, anchors: Vector4, offsets: Vector4) -> void:
	var grip := Control.new()
	grip.name = "WindowResizeEdge%s" % edge
	grip.mouse_default_cursor_shape = cursor
	grip.anchor_left = anchors.x
	grip.anchor_top = anchors.y
	grip.anchor_right = anchors.z
	grip.anchor_bottom = anchors.w
	grip.offset_left = offsets.x
	grip.offset_top = offsets.y
	grip.offset_right = offsets.z
	grip.offset_bottom = offsets.w
	grip.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed and mode == Window.MODE_WINDOWED and not _maximized:
			start_resize(edge)
			grip.accept_event())
	add_child(grip)
	_resize_grips.append(grip)
