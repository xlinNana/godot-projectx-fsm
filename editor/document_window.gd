@tool
extends Window
## A native document shell. Draft ownership, saving and close decisions belong
## to the workspace controller; tabs only retain and display existing Controls.

const WorkspaceTheme = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")
const DOCUMENT_KEY := &"projectx_document_key"
const RESIZE_BORDER := 6
const CaptionButton = preload("res://addons/projectx_fsm/editor/window_caption_button.gd")
const WindowSnapPreview = preload("res://addons/projectx_fsm/editor/window_snap_preview.gd")

signal document_selected(key: String)
signal document_close_requested(key: String)
signal save_requested(key: String)
signal save_all_requested
signal undo_requested(key: String, redo: bool)
signal workspace_hidden
signal entity_monitor_requested

var tabs: TabContainer
var sidebar_tabs: TabContainer
var properties_page: MarginContainer
var blackboard_page: MarginContainer
var body_split: HSplitContainer
var _document_area: VBoxContainer
var _documents: Dictionary = {}
var _labels: Dictionary = {}
var _tooltips: Dictionary = {}
var _icons: Dictionary = {}
var _base_title: String = "项目编辑器"
var _root: VBoxContainer
var _background: ColorRect
var _empty: CenterContainer
var _empty_label: Label
var _heading: Label
var _save_button: Button
var _save_all_button: Button
var _pin_button: Button
var _pinned: bool = false
var _has_shown: bool = false
var _title_bar: HBoxContainer
var _title_dragger: Control
var _minimize_button: Button
var _maximize_button: Button
var _close_button: Button
var _resize_grips: Array[Control] = []
var _mode_before_minimize: int = Window.MODE_WINDOWED
var _maximized: bool = false
var _restore_rect := Rect2i()
var _title_drag_pending: bool = false
var _title_press_position := Vector2.ZERO
var _title_dragging: bool = false
var _title_pointer_offset := Vector2i.ZERO
var _title_drag_start_rect := Rect2i()
var _snap_maximize_screen: int = -1
var _snap_preview: WindowSnapPreview = null
var _minimized_views: Dictionary = {}
var _graph_view_pins: Dictionary = {}
var _pan_generation: int = 0


func _init() -> void:
	visible = false
	force_native = true
	borderless = true
	transient = false
	exclusive = false
	size = Vector2i(1400, 900)
	min_size = Vector2i(960, 560)
	initial_position = Window.WINDOW_INITIAL_POSITION_CENTER_MAIN_WINDOW_SCREEN
	close_requested.connect(_on_close_requested)
	window_input.connect(_on_window_input)
	size_changed.connect(_sync_window_controls)
	focus_exited.connect(_on_focus_exited)
	set_process(false)


func _ready() -> void:
	_ensure_ui()


func _exit_tree() -> void:
	_cancel_title_drag()
	_dispose_snap_preview()


func configure(window_title: String) -> void:
	_base_title = window_title
	_ensure_ui()
	_sync_chrome()


func _ensure_ui() -> void:
	if is_instance_valid(tabs): return
	theme = WorkspaceTheme.workspace()
	_background = ColorRect.new()
	_background.name = "DocumentWindowBackground"
	_background.color = WorkspaceTheme.BG
	_background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_background)
	_background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root = VBoxContainer.new()
	_root.name = "DocumentWorkspace"
	_root.add_theme_constant_override("separation", 0)
	add_child(_root)
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var margin := MarginContainer.new()
	margin.name = "WorkspaceToolbarMargin"
	margin.add_theme_constant_override("margin_left", 14)
	_root.add_child(margin)
	_title_bar = HBoxContainer.new()
	_title_bar.name = "CustomTitleBar"
	_title_bar.custom_minimum_size.y = 44
	_title_bar.add_theme_constant_override("separation", 4)
	var toolbar := _title_bar
	margin.add_child(toolbar)
	_title_dragger = Control.new()
	_title_dragger.name = "WindowDragArea"
	_title_dragger.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_dragger.custom_minimum_size.x = 120
	_title_dragger.mouse_filter = Control.MOUSE_FILTER_STOP
	_title_dragger.tooltip_text = "拖动移动窗口，双击最大化或还原。"
	_title_dragger.gui_input.connect(_on_title_input)
	toolbar.add_child(_title_dragger)
	_heading = Label.new()
	_heading.name = "WorkspaceTitle"
	_heading.theme_type_variation = "TimelineTitle"
	_heading.clip_text = true
	_heading.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_heading.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_heading.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title_dragger.add_child(_heading)
	_heading.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_save_button = Button.new()
	_save_button.name = "SaveCurrentDocument"
	_save_button.text = "保存当前"
	_save_button.tooltip_text = "保存当前标签页（Ctrl+S）。"
	_save_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_save_button.pressed.connect(func() -> void:
		var key := current_document_key()
		if not key.is_empty(): save_requested.emit(key))
	toolbar.add_child(_save_button)
	_save_all_button = Button.new()
	_save_all_button.name = "SaveAllDocuments"
	_save_all_button.text = "保存全部"
	_save_all_button.tooltip_text = "保存所有标签页中已修改的 FSM 和蓝图（Ctrl+Shift+S）。"
	_save_all_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_save_all_button.pressed.connect(func() -> void: save_all_requested.emit())
	toolbar.add_child(_save_all_button)
	var monitor_button := Button.new()
	monitor_button.name = "OpenEntityMonitor"
	monitor_button.text = "运行监控"
	monitor_button.tooltip_text = "打开独立的实体运行监控窗口（查看属性、黑板、Tag、Buff 与 FSM 历史）。"
	monitor_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	monitor_button.pressed.connect(func() -> void: entity_monitor_requested.emit())
	toolbar.add_child(monitor_button)
	_pin_button = Button.new()
	_pin_button.name = "PinDocumentWindow"
	_pin_button.toggle_mode = true
	_pin_button.focus_mode = Control.FOCUS_NONE
	_pin_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_pin_button.toggled.connect(set_pinned)
	toolbar.add_child(_pin_button)
	var separator := VSeparator.new()
	separator.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	separator.custom_minimum_size.y = 18
	toolbar.add_child(separator)
	_minimize_button = _caption_button("minimize", "最小化", _minimize_window)
	_maximize_button = _caption_button("maximize", "最大化", _toggle_maximized)
	_close_button = _caption_button("close", "关闭窗口（保留标签页与未保存修改）", func() -> void: close_requested.emit())
	body_split = HSplitContainer.new()
	body_split.name = "DocumentAndConfiguration"
	body_split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_root.add_child(body_split)
	_document_area = VBoxContainer.new()
	_document_area.name = "DocumentArea"
	_document_area.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_document_area.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_document_area.custom_minimum_size.x = 440
	body_split.add_child(_document_area)
	tabs = TabContainer.new()
	tabs.name = "DocumentTabs"
	tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.drag_to_rearrange_enabled = true
	tabs.use_hidden_tabs_for_min_size = false
	tabs.tab_alignment = TabBar.ALIGNMENT_LEFT
	tabs.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.BG, Color.TRANSPARENT, 0))
	_document_area.add_child(tabs)
	var bar := tabs.get_tab_bar()
	bar.tab_close_display_policy = TabBar.CLOSE_BUTTON_SHOW_ALWAYS
	bar.close_with_middle_mouse = true
	bar.max_tab_width = 260
	bar.add_theme_color_override("font_selected_color", WorkspaceTheme.TEXT)
	bar.add_theme_color_override("font_unselected_color", WorkspaceTheme.MUTED)
	bar.add_theme_color_override("font_hovered_color", WorkspaceTheme.TEXT)
	bar.add_theme_stylebox_override("tab_selected", WorkspaceTheme.surface(WorkspaceTheme.SURFACE, WorkspaceTheme.LINE, 5, Vector2(14, 8)))
	bar.add_theme_stylebox_override("tab_unselected", WorkspaceTheme.surface(WorkspaceTheme.BG, Color.TRANSPARENT, 5, Vector2(14, 8)))
	bar.add_theme_stylebox_override("tab_hovered", WorkspaceTheme.surface(WorkspaceTheme.HEADER_HOVER, Color.TRANSPARENT, 5, Vector2(14, 8)))
	bar.tab_close_pressed.connect(_on_tab_close_pressed)
	tabs.tab_changed.connect(_on_tab_changed)
	tabs.active_tab_rearranged.connect(func(_index: int) -> void:
		_sync_tab_labels()
		_on_tab_changed(tabs.current_tab))
	_empty = CenterContainer.new()
	_empty.name = "NoOpenDocuments"
	_empty.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_document_area.add_child(_empty)
	_empty_label = Label.new()
	_empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_label.theme_type_variation = "TimelineMutedLabel"
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_label.custom_minimum_size.x = 440
	_empty.add_child(_empty_label)
	sidebar_tabs = TabContainer.new()
	sidebar_tabs.name = "ConfigurationTabs"
	sidebar_tabs.custom_minimum_size.x = 370
	sidebar_tabs.size_flags_horizontal = Control.SIZE_FILL
	sidebar_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sidebar_tabs.use_hidden_tabs_for_min_size = false
	sidebar_tabs.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.BG, Color.TRANSPARENT, 0))
	body_split.add_child(sidebar_tabs)
	properties_page = MarginContainer.new()
	properties_page.name = "配置"
	properties_page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sidebar_tabs.add_child(properties_page)
	blackboard_page = MarginContainer.new()
	blackboard_page.name = "黑板"
	blackboard_page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side in ["left", "top", "right", "bottom"]:
		blackboard_page.add_theme_constant_override("margin_" + side, 10)
	sidebar_tabs.add_child(blackboard_page)
	_build_resize_grips()
	_sync_chrome()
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
	button.add_theme_stylebox_override("hover", WorkspaceTheme.surface(WorkspaceTheme.CLOSE_HOVER if glyph == "close" else WorkspaceTheme.HEADER_HOVER, Color.TRANSPARENT, 0, Vector2.ZERO))
	button.add_theme_stylebox_override("pressed", WorkspaceTheme.surface(WorkspaceTheme.CLOSE_HOVER.darkened(0.18) if glyph == "close" else WorkspaceTheme.HEADER_ACTIVE, Color.TRANSPARENT, 0, Vector2.ZERO))
	button.pressed.connect(action)
	_title_bar.add_child(button)
	return button


func _cancel_title_drag() -> void:
	_title_drag_pending = false
	_title_dragging = false
	_title_drag_start_rect = Rect2i()
	_clear_snap_preview()
	set_process(false)


func _finish_title_drag() -> void:
	var was_dragging := _title_dragging
	var snap_screen := _snap_maximize_screen if was_dragging else -1
	var start_rect := _title_drag_start_rect
	_cancel_title_drag()
	if snap_screen >= 0:
		_maximize_from_snap(snap_screen, start_rect)


func _process(_delta: float) -> void:
	if not (_title_drag_pending or _title_dragging) or DisplayServer.get_name() == "headless":
		set_process(false)
		return
	if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_finish_title_drag()
		return
	_move_title_drag(DisplayServer.mouse_get_position())


func _cursor_screen_position(event: InputEventMouse) -> Vector2i:
	if DisplayServer.get_name() != "headless":
		return DisplayServer.mouse_get_position()
	var scale := content_scale_factor if content_scale_factor > 0.0 else 1.0
	return position + Vector2i((event.global_position * scale).round())


func _on_title_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_cancel_title_drag()
			if event.double_click: _toggle_maximized()
			else:
				var cursor := _cursor_screen_position(event)
				_title_drag_start_rect = _restore_rect if (_maximized and _restore_rect.has_area()) else Rect2i(position, size)
				_title_drag_pending = true
				_title_press_position = Vector2(cursor)
				_title_pointer_offset = cursor - position
				if DisplayServer.get_name() != "headless":
					set_process(true)
		else:
			# Accumulated input can deliver release before the last motion.
			_move_title_drag(_cursor_screen_position(event))
			_finish_title_drag()
		_title_dragger.accept_event()
	elif event is InputEventMouseMotion and (_title_drag_pending or _title_dragging):
		if DisplayServer.get_name() != "headless" and ((event.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0 or not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)):
			_finish_title_drag()
			_title_dragger.accept_event()
			return
		_move_title_drag(_cursor_screen_position(event))
		_title_dragger.accept_event()


func _move_title_drag(cursor: Vector2i) -> void:
	if _title_drag_pending and Vector2(cursor).distance_to(_title_press_position) >= 5.0:
		_title_drag_pending = false
		_title_dragging = true
		if _maximized:
			var ratio := clampf(float(_title_pointer_offset.x) / maxf(size.x, 1.0), 0.0, 1.0)
			var top_offset := clampi(_title_pointer_offset.y, 8, 36)
			var restored_size := _restore_rect.size if _restore_rect.has_area() else size
			var next_offset := Vector2i(roundi(float(restored_size.x) * ratio), top_offset)
			_restore_window(cursor - next_offset)
			_title_pointer_offset = Vector2i(roundi(size.x * ratio), top_offset)
	if _title_dragging:
		position = cursor - _title_pointer_offset
		_update_snap_preview(cursor)


func _ensure_snap_preview() -> WindowSnapPreview:
	if is_instance_valid(_snap_preview):
		return _snap_preview
	_snap_preview = WindowSnapPreview.new()
	var host_parent := get_parent()
	if host_parent == null and is_inside_tree():
		host_parent = get_tree().root
	if host_parent != null:
		host_parent.add_child(_snap_preview)
	return _snap_preview


func _dispose_snap_preview() -> void:
	if is_instance_valid(_snap_preview):
		_snap_preview.hide_preview()
		_snap_preview.queue_free()
	_snap_preview = null
	_snap_maximize_screen = -1


func _update_snap_preview(cursor: Vector2i) -> void:
	var screen_idx := WindowSnapPreview.detect_top_snap_screen(cursor)
	if screen_idx < 0:
		_clear_snap_preview()
		return
	var usable := WindowSnapPreview.screen_usable_rect(screen_idx)
	if not usable.has_area():
		_clear_snap_preview()
		return
	_snap_maximize_screen = screen_idx
	_ensure_snap_preview().show_for_rect(usable)


func _clear_snap_preview() -> void:
	_snap_maximize_screen = -1
	if is_instance_valid(_snap_preview):
		_snap_preview.hide_preview()


func _maximize_from_snap(screen_idx: int, start_rect: Rect2i) -> void:
	_preserve_graph_views(_capture_graph_views())
	_restore_rect = WindowSnapPreview.compute_restore_rect(start_rect, Rect2i(position, size), WindowSnapPreview.screen_usable_rect(screen_idx))
	_maximized = true
	_apply_maximized_bounds(screen_idx)
	_sync_window_controls()


func _toggle_maximized() -> void:
	if _maximized: _restore_window()
	else:
		var views := _capture_graph_views()
		_preserve_graph_views(views)
		_restore_rect = Rect2i(position, size)
		_maximized = true
		_apply_maximized_bounds()
	_sync_window_controls()


func _restore_window(target_position: Variant = null) -> void:
	var views := _capture_graph_views()
	_preserve_graph_views(views)
	var was_visible := visible
	var needs_native_reset := was_visible and mode != Window.MODE_WINDOWED and DisplayServer.get_name() != "headless"
	_maximized = false
	if needs_native_reset:
		# Reapply native visibility after Windows restores a natively maximized borderless window.
		hide()
	mode = Window.MODE_WINDOWED
	if _restore_rect.has_area():
		size = _restore_rect.size
	if target_position is Vector2i:
		position = target_position
	elif _restore_rect.has_area():
		position = _restore_rect.position
	if needs_native_reset:
		show()
		grab_focus()
	_sync_window_controls()


func _on_focus_exited() -> void:
	if (_title_drag_pending or _title_dragging) and DisplayServer.get_name() != "headless" and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_finish_title_drag()


func _apply_maximized_bounds(screen_idx: int = -1) -> void:
	if DisplayServer.get_name() == "headless":
		return
	# Windows borderless maximize can resize the client while still reporting
	# MODE_WINDOWED. Own the restore geometry and use the monitor's work area.
	var target_screen := screen_idx if screen_idx >= 0 else current_screen
	var work_area := DisplayServer.screen_get_usable_rect(target_screen)
	if work_area.has_area():
		position = work_area.position
		size = work_area.size


func _minimize_window() -> void:
	if mode != Window.MODE_MINIMIZED: _mode_before_minimize = Window.MODE_WINDOWED if _maximized else mode
	_minimized_views = _capture_graph_views()
	mode = Window.MODE_MINIMIZED


func _capture_graph_views() -> Dictionary:
	var views := {}
	for canvas in _root.find_children("*", "GraphEdit", true, false): views[canvas] = canvas.scroll_offset
	return views


func _preserve_graph_views(views: Dictionary) -> void:
	_clear_graph_view_pins()
	_pan_generation += 1
	for canvas in views:
		if not is_instance_valid(canvas): continue
		var callback := Callable(self, "_pin_graph_view").bind(canvas, views[canvas])
		canvas.resized.connect(callback)
		_graph_view_pins[canvas] = callback
		_pin_graph_view(canvas, views[canvas])
	# Pin only the resize transaction; normal user panning stays unrestricted.
	get_tree().create_timer(0.25).timeout.connect(Callable(self, "_release_graph_view_pins").bind(_pan_generation), CONNECT_ONE_SHOT)


func _pin_graph_view(canvas: Control, offset: Vector2) -> void:
	if is_instance_valid(canvas): canvas.set_deferred("scroll_offset", offset)


func _release_graph_view_pins(generation: int) -> void:
	if generation == _pan_generation: _clear_graph_view_pins()


func _clear_graph_view_pins() -> void:
	for canvas in _graph_view_pins:
		if is_instance_valid(canvas) and canvas.resized.is_connected(_graph_view_pins[canvas]): canvas.resized.disconnect(_graph_view_pins[canvas])
	_graph_view_pins.clear()


func _sync_window_controls() -> void:
	if not is_instance_valid(_maximize_button): return
	var maximized := _maximized
	_maximize_button.glyph = "restore" if maximized else "maximize"
	_maximize_button.tooltip_text = "还原" if maximized else "最大化"
	_maximize_button.queue_redraw()
	if mode != Window.MODE_MINIMIZED: _mode_before_minimize = Window.MODE_WINDOWED if _maximized else mode
	for grip in _resize_grips: grip.visible = mode == Window.MODE_WINDOWED and not _maximized


func _build_resize_grips() -> void:
	var edge := DisplayServer.WINDOW_EDGE_TOP_LEFT
	_add_resize_grip(edge, Control.CURSOR_FDIAGSIZE, Vector4(0, 0, 0, 0), Vector4(0, 0, RESIZE_BORDER, RESIZE_BORDER))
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


func add_document(key: String, content: Control, label: String, tooltip: String = "", icon: Texture2D = null) -> void:
	_ensure_ui()
	if key.is_empty() or not is_instance_valid(content): return
	if has_document(key):
		select_document(key)
		return
	_documents[key] = content
	_labels[key] = label
	_tooltips[key] = tooltip
	_icons[key] = icon
	content.set_meta(DOCUMENT_KEY, key)
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	if content.get_parent() != null: content.reparent(tabs)
	else: tabs.add_child(content)
	_sync_tab_labels()
	select_document(key)
	_sync_chrome()


func has_document(key: String) -> bool:
	return _documents.has(key) and is_instance_valid(_documents[key])


func select_document(key: String) -> void:
	if not has_document(key): return
	var index := tabs.get_tab_idx_from_control(_documents[key])
	if index < 0: return
	if tabs.current_tab == index:
		_sync_chrome()
		document_selected.emit(key)
	else:
		tabs.current_tab = index
	tabs.get_tab_bar().ensure_tab_visible(index)


## The caller retains ownership of the removed draft and decides when it can
## be freed. A blueprint tab may still reference the same FSM document.
func remove_document(key: String) -> Control:
	if not has_document(key): return null
	var content: Control = _documents[key]
	_documents.erase(key)
	_labels.erase(key)
	_tooltips.erase(key)
	_icons.erase(key)
	if content.get_parent() == tabs: tabs.remove_child(content)
	content.remove_meta(DOCUMENT_KEY)
	_sync_tab_labels()
	_sync_chrome()
	return content


func set_document_label(key: String, label: String, tooltip: String = "") -> void:
	if not has_document(key): return
	_labels[key] = label
	_tooltips[key] = tooltip
	_sync_tab_labels()
	_sync_chrome()


func current_document_key() -> String:
	if not is_instance_valid(tabs): return ""
	var content := tabs.get_current_tab_control()
	if not is_instance_valid(content): return ""
	return String(content.get_meta(DOCUMENT_KEY, ""))


func _key_at(index: int) -> String:
	if not is_instance_valid(tabs) or index < 0 or index >= tabs.get_tab_count(): return ""
	return String(tabs.get_tab_control(index).get_meta(DOCUMENT_KEY, ""))


func _sync_tab_labels() -> void:
	if not is_instance_valid(tabs): return
	for index in range(tabs.get_tab_count()):
		var key := _key_at(index)
		if not _labels.has(key): continue
		tabs.set_tab_title(index, _labels[key])
		tabs.set_tab_tooltip(index, _tooltips.get(key, ""))
		tabs.set_tab_icon(index, _icons.get(key))
		tabs.set_tab_metadata(index, key)


func _sync_chrome() -> void:
	if not is_instance_valid(tabs): return
	var key := current_document_key()
	var has_documents := not _documents.is_empty()
	title = _base_title + (" · " + String(_labels.get(key, key)) if not key.is_empty() else "")
	_heading.text = title
	_heading.tooltip_text = title
	_title_dragger.tooltip_text = title + "\n拖动移动窗口，双击最大化或还原。"
	_empty.visible = not has_documents
	tabs.visible = has_documents
	_save_button.disabled = key.is_empty()
	_save_all_button.disabled = not has_documents
	_empty_label.text = "双击文件系统中的 FSM 或蓝图资源打开文档。\n\n所有文件在同一标签栏中切换，支持拖动调整顺序。\n关闭窗口会保留已打开的标签与未保存修改。"
	_sync_pin_button()


func _on_tab_changed(index: int) -> void:
	_sync_chrome()
	var key := _key_at(index)
	if not key.is_empty(): document_selected.emit(key)


func _on_tab_close_pressed(index: int) -> void:
	var key := _key_at(index)
	if not key.is_empty(): document_close_requested.emit(key)


func show_workspace() -> void:
	_ensure_ui()
	_background.color = WorkspaceTheme.BG
	theme = WorkspaceTheme.workspace()
	_sync_chrome()
	_apply_pin_state()
	var was_minimized := mode == Window.MODE_MINIMIZED
	var restore_mode := _mode_before_minimize
	if was_minimized:
		_preserve_graph_views(_minimized_views)
		# Apply native style changes before showing the borderless window.
		hide()
		mode = Window.MODE_WINDOWED if _maximized else restore_mode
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
	# On Windows, changing this flag rewrites a borderless native window's
	# style without WS_VISIBLE. Recreate native visibility around real changes;
	# assigning an unchanged flag while opening another tab would hide it too.
	var was_visible := visible
	if was_visible:
		_preserve_graph_views(_capture_graph_views())
		hide()
	always_on_top = _pinned
	if was_visible:
		show()
		if mode != Window.MODE_MINIMIZED: grab_focus()


func _sync_pin_button() -> void:
	if not is_instance_valid(_pin_button): return
	_pin_button.set_pressed_no_signal(_pinned)
	_pin_button.text = "已置顶" if _pinned else "置顶"
	_pin_button.tooltip_text = "取消窗口置顶" if _pinned else "让此编辑器保持在其他窗口上方。"
	_pin_button.theme_type_variation = "TimelinePrimaryButton" if _pinned else "TimelineQuietButton"


func _on_close_requested() -> void:
	_cancel_title_drag()
	hide()
	workspace_hidden.emit()


func _on_window_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo or event.alt_pressed: return
	if not (event.ctrl_pressed or event.meta_pressed): return
	var key := current_document_key()
	if event.keycode == KEY_S:
		if event.shift_pressed: save_all_requested.emit()
		elif not key.is_empty(): save_requested.emit(key)
	elif event.keycode in [KEY_Z, KEY_Y]:
		var focus := gui_get_focus_owner()
		if focus is LineEdit or focus is TextEdit or key.is_empty(): return
		undo_requested.emit(key, event.keycode == KEY_Y or event.shift_pressed)
	elif event.keycode == KEY_W:
		if not key.is_empty(): document_close_requested.emit(key)
	elif event.keycode == KEY_TAB and tabs.get_tab_count() > 0:
		tabs.current_tab = posmod(tabs.current_tab + (-1 if event.shift_pressed else 1), tabs.get_tab_count())
	else: return
	set_input_as_handled()
