@tool
extends Window
## Unified borderless native Window shell hosting a DockTree of split panes and
## DockTabGroup leaves. Preserves all Windows borderless workarounds (manual
## maximize/restore, always_on_top hide/show, 8 resize grips, and GraphEdit/
## ScrollContainer view pinning).

const WorkspaceTheme = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")
const CaptionButton = preload("res://addons/projectx_fsm/editor/window_caption_button.gd")
const DockTree = preload("res://addons/projectx_fsm/editor/dock/dock_tree.gd")
const DockTab = preload("res://addons/projectx_fsm/editor/dock/dock_tab.gd")
const DockTabGroup = preload("res://addons/projectx_fsm/editor/dock/dock_tab_group.gd")
const DockDropOverlay = preload("res://addons/projectx_fsm/editor/dock/dock_drop_overlay.gd")
const WindowSnapPreview = preload("res://addons/projectx_fsm/editor/window_snap_preview.gd")

const RESIZE_BORDER := 6
const HEADER_HEIGHT := DockTabGroup.HEADER_HEIGHT

signal window_focused(window_id: String)
signal window_close_requested(window_id: String)
signal window_geometry_changed(window_id: String)
signal tab_selected(window_id: String, group_id: String, tab_id: String)
signal tab_close_requested(tab_id: String)
signal tab_drag_requested(window_id: String, group_id: String, tab_id: String, screen_pos: Vector2i, grab_offset: Vector2)
signal tab_tear_off_requested(tab_id: String)
signal group_focused(window_id: String, group_id: String)
signal split_ratio_changed(window_id: String)
signal reset_layout_requested()

var window_id: String = ""
var is_main_window: bool = false
var close_hides_window: bool = false
var base_title: String = "ProjectX"
var dock_tree: DockTree = DockTree.new()
var focused_group_id: String = ""
var shortcut_dispatcher: Callable = Callable()

var _background: ColorRect
var _root: VBoxContainer
var _empty_title_bar: PanelContainer
var _empty_title_margin: MarginContainer
var _title_dragger: Control
var _heading: Label
var _left_chrome_strip: PanelContainer
var _left_actions: HBoxContainer
var _right_chrome_strip: PanelContainer
var _right_chrome_hbox: HBoxContainer
var _right_actions: HBoxContainer
var _reset_layout_button: Button
var _pin_button: Button
var _minimize_button: Button
var _maximize_button: Button
var _close_button: Button
var _dock_area: Control
var _empty_placeholder: CenterContainer
var _empty_label: Label
var _window_rim: Panel
var _drop_overlay: DockDropOverlay
var _resize_grips: Array[Control] = []

var _group_views: Dictionary = {}
var _mounted_tabs: Dictionary = {}

var _pinned: bool = false
var _window_focused_state: bool = false
var _has_shown: bool = false
var _maximized: bool = false
var _restore_rect := Rect2i()
var _mode_before_minimize: int = Window.MODE_WINDOWED
var _title_drag_pending: bool = false
var _title_dragging: bool = false
var _title_press_position := Vector2i.ZERO
var _title_pointer_offset := Vector2i.ZERO
var _title_drag_start_rect := Rect2i()
var _snap_maximize_screen: int = -1
var _snap_preview: WindowSnapPreview = null
var _minimized_views: Dictionary = {}
var _view_pins: Dictionary = {}
var _view_generation: int = 0
var _close_tooltip: String = "关闭窗口"
var _pin_tooltip: String = "让此窗口保持在其他窗口上方。"


func _init() -> void:
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	visible = false
	force_native = true
	borderless = true
	transient = false
	exclusive = false
	title = base_title
	size = Vector2i(1100, 760)
	min_size = Vector2i(480, 320)
	initial_position = Window.WINDOW_INITIAL_POSITION_CENTER_MAIN_WINDOW_SCREEN
	close_requested.connect(_on_close_requested)
	window_input.connect(_on_window_input)
	size_changed.connect(_on_size_changed)
	focus_entered.connect(_on_focus_entered)
	focus_exited.connect(_on_focus_exited)
	set_process(false)


func _ready() -> void:
	_ensure_ui()


func _exit_tree() -> void:
	_cancel_title_drag()
	_dispose_snap_preview()
	_clear_view_pins()


func _ensure_ui() -> void:
	if is_instance_valid(_root):
		return
	theme = WorkspaceTheme.workspace()

	_background = ColorRect.new()
	_background.name = "DockWindowBackground"
	_background.color = WorkspaceTheme.BG_DEEP
	_background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_background)
	_background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_root = VBoxContainer.new()
	_root.name = "DockWindowRoot"
	_root.add_theme_constant_override("separation", 0)
	add_child(_root)
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var strip_bg := WorkspaceTheme.BG_DEEP

	# Shown ONLY when dock_tree has 0 tabs (empty workspace window); hidden once
	# tabs exist so the top-edge tab strip acts as the single integrated titlebar.
	_empty_title_bar = PanelContainer.new()
	_empty_title_bar.name = "EmptyTitleBar"
	_empty_title_bar.custom_minimum_size.y = HEADER_HEIGHT
	_empty_title_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_empty_title_bar.add_theme_stylebox_override("panel", WorkspaceTheme.toolbar_strip_surface(strip_bg, WorkspaceTheme.BORDER_SUBTLE, Vector2.ZERO))
	_root.add_child(_empty_title_bar)

	_empty_title_margin = MarginContainer.new()
	_empty_title_margin.name = "EmptyTitleMargin"
	_empty_title_margin.add_theme_constant_override("margin_left", 12)
	_empty_title_margin.add_theme_constant_override("margin_right", 12)
	_empty_title_bar.add_child(_empty_title_margin)

	_title_dragger = Control.new()
	_title_dragger.name = "WindowDragArea"
	_title_dragger.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_dragger.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_title_dragger.mouse_filter = Control.MOUSE_FILTER_STOP
	_title_dragger.tooltip_text = "拖动移动窗口，双击最大化或还原。"
	_title_dragger.gui_input.connect(_on_title_input)
	_empty_title_margin.add_child(_title_dragger)

	_heading = Label.new()
	_heading.name = "WindowTitleLabel"
	_heading.theme_type_variation = "TimelineTitle"
	_heading.text = base_title
	_heading.clip_text = true
	_heading.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_heading.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_heading.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title_dragger.add_child(_heading)
	_heading.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_dock_area = Control.new()
	_dock_area.name = "DockArea"
	_dock_area.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_dock_area.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_dock_area.clip_contents = true
	_root.add_child(_dock_area)

	_empty_placeholder = CenterContainer.new()
	_empty_placeholder.name = "EmptyDockPlaceholder"
	_empty_placeholder.visible = true
	_dock_area.add_child(_empty_placeholder)
	_empty_placeholder.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var empty_card := PanelContainer.new()
	empty_card.name = "EmptyWorkspaceCard"
	empty_card.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.SURFACE, WorkspaceTheme.BORDER_SUBTLE, WorkspaceTheme.RADIUS_LG, Vector2(32, 26)))
	_empty_placeholder.add_child(empty_card)

	var empty_vbox := VBoxContainer.new()
	empty_vbox.add_theme_constant_override("separation", 10)
	empty_vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	empty_card.add_child(empty_vbox)

	var empty_icon := Control.new()
	empty_icon.custom_minimum_size = Vector2(44, 44)
	empty_icon.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	empty_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	empty_icon.draw.connect(func() -> void:
		var badge_style := WorkspaceTheme.surface(WorkspaceTheme.ACCENT_SOFT, Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.35), WorkspaceTheme.RADIUS_MD, Vector2.ZERO)
		empty_icon.draw_style_box(badge_style, Rect2(Vector2.ZERO, empty_icon.size))
		var c := empty_icon.size * 0.5
		empty_icon.draw_rect(Rect2(c - Vector2(10, 8), Vector2(20, 16)), WorkspaceTheme.ACCENT_GLOW, false, 1.4)
		empty_icon.draw_line(c + Vector2(1, -8), c + Vector2(1, 8), WorkspaceTheme.ACCENT_GLOW, 1.3, true)
		empty_icon.draw_line(c + Vector2(1, 0), c + Vector2(10, 0), WorkspaceTheme.ACCENT_GLOW, 1.3, true)
		empty_icon.draw_rect(Rect2(c - Vector2(7.5, 5.5), Vector2(6, 11)), Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.32), true))
	empty_vbox.add_child(empty_icon)

	var empty_title := Label.new()
	empty_title.text = "ProjectX 工作区"
	empty_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	empty_title.theme_type_variation = "TimelineTitle"
	empty_title.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_TITLE)
	empty_vbox.add_child(empty_title)

	_empty_label = Label.new()
	_empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_label.theme_type_variation = "TimelineMutedLabel"
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_label.custom_minimum_size.x = 380
	_empty_label.text = "双击文件系统中的资源打开文档，或将任意标签页拖入此窗口。"
	empty_vbox.add_child(_empty_label)

	# Integrated top-left action strip (only visible when custom left actions are added).
	_left_chrome_strip = PanelContainer.new()
	_left_chrome_strip.name = "LeftChromeStrip"
	_left_chrome_strip.visible = false
	_left_chrome_strip.custom_minimum_size.y = HEADER_HEIGHT
	_left_chrome_strip.anchor_left = 0.0
	_left_chrome_strip.anchor_right = 0.0
	_left_chrome_strip.anchor_top = 0.0
	_left_chrome_strip.anchor_bottom = 0.0
	_left_chrome_strip.offset_top = 0.0
	_left_chrome_strip.offset_bottom = float(HEADER_HEIGHT)
	_left_chrome_strip.grow_horizontal = Control.GROW_DIRECTION_END
	var left_style := WorkspaceTheme.toolbar_strip_surface(strip_bg, WorkspaceTheme.BORDER_SUBTLE, Vector2.ZERO)
	left_style.content_margin_left = 6
	left_style.content_margin_right = 6
	_left_chrome_strip.add_theme_stylebox_override("panel", left_style)
	add_child(_left_chrome_strip)

	var left_outer := HBoxContainer.new()
	left_outer.add_theme_constant_override("separation", 4)
	left_outer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_left_chrome_strip.add_child(left_outer)

	_left_actions = HBoxContainer.new()
	_left_actions.name = "TitleLeftActions"
	_left_actions.add_theme_constant_override("separation", 3)
	_left_actions.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_left_actions.child_entered_tree.connect(_on_chrome_children_changed)
	_left_actions.child_exiting_tree.connect(_on_chrome_children_changed)
	left_outer.add_child(_left_actions)

	var left_sep := VSeparator.new()
	left_sep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	left_sep.custom_minimum_size.y = 16
	left_outer.add_child(left_sep)

	# Integrated top-right window controls strip (anchored at top-right of the single tab bar).
	_right_chrome_strip = PanelContainer.new()
	_right_chrome_strip.name = "RightChromeStrip"
	_right_chrome_strip.custom_minimum_size.y = HEADER_HEIGHT
	_right_chrome_strip.anchor_left = 1.0
	_right_chrome_strip.anchor_right = 1.0
	_right_chrome_strip.anchor_top = 0.0
	_right_chrome_strip.anchor_bottom = 0.0
	_right_chrome_strip.offset_top = 0.0
	_right_chrome_strip.offset_bottom = float(HEADER_HEIGHT)
	_right_chrome_strip.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	var right_style := WorkspaceTheme.toolbar_strip_surface(strip_bg, WorkspaceTheme.BORDER_SUBTLE, Vector2.ZERO)
	right_style.content_margin_left = 4
	right_style.content_margin_right = 0
	_right_chrome_strip.add_theme_stylebox_override("panel", right_style)
	add_child(_right_chrome_strip)

	_right_chrome_hbox = HBoxContainer.new()
	_right_chrome_hbox.name = "CustomTitleBar"
	_right_chrome_hbox.add_theme_constant_override("separation", 0)
	_right_chrome_hbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_right_chrome_strip.add_child(_right_chrome_hbox)

	_right_actions = HBoxContainer.new()
	_right_actions.name = "TitleRightActions"
	_right_actions.add_theme_constant_override("separation", 2)
	_right_actions.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_right_actions.child_entered_tree.connect(_on_chrome_children_changed)
	_right_actions.child_exiting_tree.connect(_on_chrome_children_changed)
	_right_chrome_hbox.add_child(_right_actions)

	var reset_btn := CaptionButton.new()
	reset_btn.name = "ResetDockLayoutButton"
	reset_btn.set_action(CaptionButton.Action.RESET_LAYOUT)
	reset_btn.tooltip_text = "重置布局"
	reset_btn.custom_minimum_size = Vector2(34, HEADER_HEIGHT)
	reset_btn.pressed.connect(func() -> void: reset_layout_requested.emit())
	_right_chrome_hbox.add_child(reset_btn)
	_reset_layout_button = reset_btn

	var pin_btn := CaptionButton.new()
	pin_btn.name = "PinDockWindow"
	pin_btn.set_action(CaptionButton.Action.PIN)
	pin_btn.toggle_mode = true
	pin_btn.tooltip_text = "置顶窗口"
	pin_btn.custom_minimum_size = Vector2(34, HEADER_HEIGHT)
	pin_btn.toggled.connect(func(enabled: bool) -> void:
		set_pinned(enabled)
		window_geometry_changed.emit(window_id))
	_right_chrome_hbox.add_child(pin_btn)
	_pin_button = pin_btn

	var separator := VSeparator.new()
	separator.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	separator.custom_minimum_size.y = 16
	_right_chrome_hbox.add_child(separator)

	_minimize_button = _caption_button(CaptionButton.Action.MINIMIZE, "Minimize", "最小化", _minimize_window)
	_maximize_button = _caption_button(CaptionButton.Action.MAXIMIZE, "Maximize", "最大化", _toggle_maximized)
	_close_button = _caption_button(CaptionButton.Action.CLOSE, "Close", _close_tooltip, func() -> void: close_requested.emit())

	_left_chrome_strip.minimum_size_changed.connect(func() -> void: call_deferred("sync_chrome_reservations"))
	_right_chrome_strip.minimum_size_changed.connect(func() -> void: call_deferred("sync_chrome_reservations"))

	_window_rim = Panel.new()
	_window_rim.name = "WindowOuterRim"
	_window_rim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_window_rim.draw.connect(_draw_window_rim_highlight)
	add_child(_window_rim)
	_window_rim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_drop_overlay = DockDropOverlay.new()
	add_child(_drop_overlay)
	_drop_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_build_resize_grips()
	_sync_pin_button()
	_sync_window_controls()
	_sync_window_rim()
	sync_chrome_reservations()


func _apply_compact_chrome_button_style(button: Button) -> void:
	if button is CaptionButton:
		return
	button.add_theme_font_size_override("font_size", 12)
	button.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
	button.add_theme_color_override("font_hover_color", WorkspaceTheme.TEXT)
	button.add_theme_color_override("font_pressed_color", WorkspaceTheme.ACCENT_GLOW)
	button.add_theme_stylebox_override("normal", WorkspaceTheme.surface(Color.TRANSPARENT, Color.TRANSPARENT, WorkspaceTheme.RADIUS_SM, Vector2(8, 4)))
	button.add_theme_stylebox_override("hover", WorkspaceTheme.surface(WorkspaceTheme.SURFACE_HOVER, WorkspaceTheme.BORDER_SUBTLE, WorkspaceTheme.RADIUS_SM, Vector2(8, 4)))
	button.add_theme_stylebox_override("pressed", WorkspaceTheme.surface(WorkspaceTheme.SURFACE_HOVER, WorkspaceTheme.ACCENT, WorkspaceTheme.RADIUS_SM, Vector2(8, 4)))


func _caption_button(action_id: int, label_name: String, tooltip: String, action: Callable) -> Button:
	var button := CaptionButton.new()
	button.name = "Window" + label_name
	button.set_action(action_id)
	button.tooltip_text = tooltip
	button.custom_minimum_size = Vector2(40, HEADER_HEIGHT)
	button.pressed.connect(action)
	_right_chrome_hbox.add_child(button)
	return button


func _on_chrome_children_changed(node: Node) -> void:
	if node is Control:
		var ctrl := node as Control
		if not ctrl.visibility_changed.is_connected(sync_chrome_reservations):
			ctrl.visibility_changed.connect(sync_chrome_reservations)
		if ctrl is Button:
			_apply_compact_chrome_button_style(ctrl as Button)
	call_deferred("sync_chrome_reservations")


func get_left_action_bar() -> HBoxContainer:
	_ensure_ui()
	return _left_actions


func get_right_action_bar() -> HBoxContainer:
	_ensure_ui()
	return _right_actions


func add_left_action(control: Control) -> void:
	_ensure_ui()
	if is_instance_valid(control):
		_left_actions.add_child(control)
		sync_chrome_reservations()


func add_right_action(control: Control) -> void:
	_ensure_ui()
	if is_instance_valid(control):
		_right_actions.add_child(control)
		sync_chrome_reservations()


func set_reset_layout_button_visible(p_visible: bool) -> void:
	_ensure_ui()
	if is_instance_valid(_reset_layout_button):
		_reset_layout_button.visible = p_visible
		sync_chrome_reservations()


func has_visible_standalone_titlebar() -> bool:
	return is_instance_valid(_empty_title_bar) and _empty_title_bar.visible


func get_left_chrome_rect() -> Rect2:
	if is_instance_valid(_left_chrome_strip) and _left_chrome_strip.visible:
		return _left_chrome_strip.get_global_rect()
	return Rect2()


func get_right_chrome_rect() -> Rect2:
	if is_instance_valid(_right_chrome_strip) and _right_chrome_strip.visible:
		return _right_chrome_strip.get_global_rect()
	return Rect2()


func is_point_in_chrome(local_pos: Vector2) -> bool:
	var right_rect := get_right_chrome_rect()
	if right_rect.has_area() and right_rect.has_point(local_pos):
		return true
	var left_rect := get_left_chrome_rect()
	if left_rect.has_area() and left_rect.has_point(local_pos):
		return true
	return false


func sync_chrome_reservations() -> void:
	if not is_instance_valid(_right_chrome_strip):
		return
	var has_left := false
	if is_instance_valid(_left_actions):
		for child in _left_actions.get_children():
			if child is CanvasItem and (child as CanvasItem).visible:
				has_left = true
				break
	_left_chrome_strip.visible = has_left

	var left_w := ceilf(_left_chrome_strip.get_combined_minimum_size().x) if has_left else 0.0
	_left_chrome_strip.offset_left = 0.0
	_left_chrome_strip.offset_right = left_w
	_left_chrome_strip.offset_top = 0.0
	_left_chrome_strip.offset_bottom = float(HEADER_HEIGHT)

	var right_w := ceilf(_right_chrome_strip.get_combined_minimum_size().x)
	_right_chrome_strip.offset_left = -right_w
	_right_chrome_strip.offset_right = 0.0
	_right_chrome_strip.offset_top = 0.0
	_right_chrome_strip.offset_bottom = float(HEADER_HEIGHT)

	if is_instance_valid(_empty_title_margin):
		_empty_title_margin.add_theme_constant_override("margin_left", int(left_w) + 12 if has_left else 12)
		_empty_title_margin.add_theme_constant_override("margin_right", int(right_w) + 12)

	var top_edge_ids := dock_tree.get_top_edge_group_ids()
	var top_left_id := dock_tree.get_top_left_group_id()
	var top_right_id := dock_tree.get_top_right_group_id()
	for gid in _group_views:
		var view: DockTabGroup = _group_views[gid]
		if not is_instance_valid(view):
			continue
		view.set_top_edge(top_edge_ids.has(gid))
		view.set_leading_reserved_width(left_w + 2.0 if (has_left and gid == top_left_id) else 0.0)
		view.set_trailing_reserved_width(right_w + 2.0 if gid == top_right_id else 0.0)


func set_base_title(text: String) -> void:
	base_title = text
	_ensure_ui()
	_sync_title()


func set_empty_placeholder_text(text: String) -> void:
	_ensure_ui()
	if is_instance_valid(_empty_label):
		_empty_label.text = text


func configure_chrome(close_tooltip: String = "", pin_tooltip: String = "") -> void:
	if not close_tooltip.is_empty():
		_close_tooltip = close_tooltip
	if not pin_tooltip.is_empty():
		_pin_tooltip = pin_tooltip
	_ensure_ui()
	if is_instance_valid(_close_button):
		_close_button.tooltip_text = _close_tooltip
	_sync_pin_button()


func get_drop_overlay() -> DockDropOverlay:
	_ensure_ui()
	return _drop_overlay


func get_dock_area_rect() -> Rect2:
	_ensure_ui()
	return _dock_area.get_global_rect()


func get_tab_group_view(group_id: String) -> DockTabGroup:
	if _group_views.has(group_id) and is_instance_valid(_group_views[group_id]):
		return _group_views[group_id] as DockTabGroup
	return null


func get_all_tab_group_views() -> Dictionary:
	return _group_views


func get_focused_group_id() -> String:
	if not focused_group_id.is_empty() and dock_tree.find_group_by_id(focused_group_id) != null:
		return focused_group_id
	var groups := dock_tree.get_all_groups()
	if not groups.is_empty():
		focused_group_id = groups[0].node_id
		return focused_group_id
	return ""


func get_focused_tab_id() -> String:
	var gid := get_focused_group_id()
	if gid.is_empty():
		return ""
	var group := dock_tree.find_group_by_id(gid)
	return group.active_tab_id if group != null else ""


func set_focused_group(group_id: String) -> void:
	if group_id.is_empty() or dock_tree.find_group_by_id(group_id) == null:
		return
	focused_group_id = group_id
	for gid in _group_views:
		var view: DockTabGroup = _group_views[gid]
		if is_instance_valid(view):
			view.set_pane_focused(gid == focused_group_id)
	_sync_title()


func screen_to_local(screen_pos: Vector2i) -> Vector2:
	return get_final_transform().affine_inverse() * Vector2(screen_pos - position)


## Detaches all currently mounted tab content Controls from this window's UI
## tree without freeing them. Optionally captures scroll views for preservation.
func detach_mounted_contents(call_hooks: bool = true) -> Dictionary:
	var views := _capture_views()
	var detached_tabs: Array = []
	for tid in _mounted_tabs.keys():
		var tab = _mounted_tabs[tid]
		if tab != null:
			detached_tabs.append(tab)
			if call_hooks:
				tab.invoke_before_reparent()
	for view in _group_views.values():
		if is_instance_valid(view):
			(view as DockTabGroup).detach_all_contents()
	_mounted_tabs.clear()
	return {
		"views": views,
		"tabs": detached_tabs,
	}


## Rebuilds the SplitContainer + DockTabGroup hierarchy from `dock_tree`.
## Safely parks/reattaches live content Controls, preserving GraphEdit/ScrollContainer views.
func rebuild_layout(tabs_by_id: Dictionary, already_detached_views: Dictionary = {}, call_reparent_hooks: bool = true) -> void:
	_ensure_ui()
	var captured_views := already_detached_views
	if captured_views.is_empty():
		captured_views = _capture_views()
	var previously_mounted := {}
	for tid in _mounted_tabs:
		previously_mounted[tid] = _mounted_tabs[tid]

	if call_reparent_hooks:
		for tid in previously_mounted:
			var prev_tab = previously_mounted[tid]
			if prev_tab != null:
				prev_tab.invoke_before_reparent()

	# Detach all live content controls from old group views before freeing old UI chrome.
	for view in _group_views.values():
		if is_instance_valid(view):
			(view as DockTabGroup).detach_all_contents()
	_group_views.clear()
	_mounted_tabs.clear()

	for child in _dock_area.get_children():
		if child == _empty_placeholder:
			continue
		_dock_area.remove_child(child)
		child.queue_free()

	var total_tabs := dock_tree.get_tab_count()
	_empty_placeholder.visible = (total_tabs == 0)
	if is_instance_valid(_empty_title_bar):
		_empty_title_bar.visible = (total_tabs == 0)

	if total_tabs > 0 and dock_tree.root != null:
		if focused_group_id.is_empty() or dock_tree.find_group_by_id(focused_group_id) == null:
			var groups := dock_tree.get_all_groups()
			focused_group_id = groups[0].node_id if not groups.is_empty() else ""

		var can_tear_off := is_main_window or total_tabs > 1
		var root_ctrl := _build_node_ui(dock_tree.root, tabs_by_id, can_tear_off)
		if root_ctrl != null:
			_dock_area.add_child(root_ctrl)
			root_ctrl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			root_ctrl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			root_ctrl.size_flags_vertical = Control.SIZE_EXPAND_FILL

	if call_reparent_hooks:
		for tid in _mounted_tabs:
			if previously_mounted.has(tid):
				var tab = _mounted_tabs[tid]
				if tab != null:
					tab.invoke_after_reparent()

	if not captured_views.is_empty():
		_preserve_views(captured_views)
	sync_chrome_reservations()
	call_deferred("sync_chrome_reservations")
	_sync_title()


func _build_node_ui(node: RefCounted, tabs_by_id: Dictionary, can_tear_off: bool) -> Control:
	if node == null:
		return null
	if node.is_group():
		var group_node: DockTree.DockTabGroupNode = node
		var group_view := DockTabGroup.new()
		group_view.name = "DockGroup_" + group_node.node_id
		group_view.setup_group(group_node, tabs_by_id, group_node.node_id == focused_group_id, can_tear_off)
		group_view.tab_selected.connect(func(gid: String, tid: String) -> void:
			dock_tree.set_active_tab(gid, tid)
			set_focused_group(gid)
			group_view.set_active_tab(tid)
			_sync_title()
			tab_selected.emit(window_id, gid, tid))
		group_view.tab_close_requested.connect(func(tid: String) -> void:
			tab_close_requested.emit(tid))
		group_view.tab_drag_requested.connect(func(gid: String, tid: String, sp: Vector2i, off: Vector2) -> void:
			tab_drag_requested.emit(window_id, gid, tid, sp, off))
		group_view.tab_tear_off_requested.connect(func(tid: String) -> void:
			tab_tear_off_requested.emit(tid))
		group_view.reset_layout_requested.connect(func() -> void:
			reset_layout_requested.emit())
		group_view.group_focused.connect(func(gid: String) -> void:
			set_focused_group(gid)
			group_focused.emit(window_id, gid))
		group_view.title_drag_input.connect(_on_title_input)
		_group_views[group_node.node_id] = group_view
		for tid in group_node.tab_ids:
			if tabs_by_id.has(tid):
				_mounted_tabs[tid] = tabs_by_id[tid]
		return group_view

	if node.is_split():
		var split_node: DockTree.DockSplitNode = node
		var split: SplitContainer = VSplitContainer.new() if split_node.axis == DockTree.Axis.VERTICAL else HSplitContainer.new()
		split.name = "DockSplit_" + split_node.node_id
		split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		split.size_flags_vertical = Control.SIZE_EXPAND_FILL
		split.drag_nested_intersections = true
		split.dragger_visibility = SplitContainer.DRAGGER_VISIBLE
		split.split_offset = 0

		var first_ctrl := _build_node_ui(split_node.first, tabs_by_id, can_tear_off)
		var second_ctrl := _build_node_ui(split_node.second, tabs_by_id, can_tear_off)
		if first_ctrl != null:
			first_ctrl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			first_ctrl.size_flags_vertical = Control.SIZE_EXPAND_FILL
			first_ctrl.size_flags_stretch_ratio = clampf(split_node.ratio, DockTree.MIN_SPLIT_RATIO, DockTree.MAX_SPLIT_RATIO)
			split.add_child(first_ctrl)
		if second_ctrl != null:
			second_ctrl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			second_ctrl.size_flags_vertical = Control.SIZE_EXPAND_FILL
			second_ctrl.size_flags_stretch_ratio = clampf(1.0 - split_node.ratio, DockTree.MIN_SPLIT_RATIO, DockTree.MAX_SPLIT_RATIO)
			split.add_child(second_ctrl)

		split.dragged.connect(_on_split_dragged.bind(split, split_node))
		return split

	return null


func _on_split_dragged(_offset: int, split: SplitContainer, split_node: DockTree.DockSplitNode) -> void:
	call_deferred("_sync_split_ratio_from_ui", split, split_node)


func _sync_split_ratio_from_ui(split: SplitContainer, split_node: DockTree.DockSplitNode) -> void:
	if not is_instance_valid(split) or split.get_child_count() < 2:
		return
	var first_ctrl := split.get_child(0) as Control
	var second_ctrl := split.get_child(1) as Control
	if first_ctrl == null or second_ctrl == null:
		return
	var a := first_ctrl.size.y if split_node.axis == DockTree.Axis.VERTICAL else first_ctrl.size.x
	var b := second_ctrl.size.y if split_node.axis == DockTree.Axis.VERTICAL else second_ctrl.size.x
	var total := a + b
	if total <= 1.0:
		return
	var new_ratio := clampf(a / total, DockTree.MIN_SPLIT_RATIO, DockTree.MAX_SPLIT_RATIO)
	if not is_equal_approx(split_node.ratio, new_ratio):
		split_node.ratio = new_ratio
		split_ratio_changed.emit(window_id)


func refresh_tab_visual(tab: RefCounted) -> void:
	var group := dock_tree.find_tab_group(tab.tab_id)
	if group == null:
		return
	var view := get_tab_group_view(group.node_id)
	if view != null:
		view.refresh_tab(tab)
	_sync_title()


func activate_tab_visual(group_id: String, tab_id: String) -> void:
	dock_tree.set_active_tab(group_id, tab_id)
	set_focused_group(group_id)
	var view := get_tab_group_view(group_id)
	if view != null:
		view.set_active_tab(tab_id)
	_sync_title()


func _sync_title() -> void:
	var active_id := get_focused_tab_id()
	var active_title := ""
	if not active_id.is_empty() and _mounted_tabs.has(active_id):
		var tab = _mounted_tabs[active_id]
		if tab != null:
			active_title = String(tab.display_title())
	var full_title := base_title
	if not active_title.is_empty():
		var active_plain := active_title.trim_suffix(" *")
		if base_title.is_empty() or base_title == active_title or base_title == active_plain or (not is_main_window and dock_tree.get_tab_count() == 1):
			full_title = active_title
		else:
			full_title = base_title + " · " + active_title
	title = full_title
	if is_instance_valid(_heading):
		_heading.text = full_title
		_heading.tooltip_text = full_title
	if is_instance_valid(_title_dragger):
		_title_dragger.tooltip_text = full_title + "\n拖动移动窗口，双击最大化或还原。"


func show_window(grab: bool = true) -> void:
	_ensure_ui()
	_background.color = WorkspaceTheme.BG_DEEP
	theme = WorkspaceTheme.workspace()
	sync_chrome_reservations()
	_sync_title()
	_sync_window_rim()
	_apply_pin_state()
	if DisplayServer.get_name() == "headless":
		visible = true
		_has_shown = true
		return
	if mode == Window.MODE_MINIMIZED:
		_preserve_views(_minimized_views)
		# Apply native style changes before showing the borderless window.
		hide()
		mode = Window.MODE_WINDOWED if _maximized else _mode_before_minimize
	show()
	if not _has_shown:
		initial_position = Window.WINDOW_INITIAL_POSITION_ABSOLUTE
		_has_shown = true
	if _maximized:
		_apply_maximized_bounds()
	_sync_window_controls()
	if grab:
		grab_focus()


func is_pinned() -> bool:
	return _pinned


func set_pinned(enabled: bool) -> void:
	_pinned = enabled
	_apply_pin_state()
	_sync_pin_button()


func _apply_pin_state() -> void:
	if always_on_top == _pinned:
		return
	if DisplayServer.get_name() == "headless":
		always_on_top = _pinned
		return
	# On Windows, changing always_on_top on a visible borderless child window
	# clears WS_VISIBLE. Toggle around real changes while hidden.
	var was_visible := visible
	if was_visible:
		_preserve_views(_capture_views())
		hide()
	always_on_top = _pinned
	if was_visible:
		show()
		if mode != Window.MODE_MINIMIZED:
			grab_focus()


func _sync_pin_button() -> void:
	if not is_instance_valid(_pin_button):
		return
	_pin_button.set_pressed_no_signal(_pinned)
	_pin_button.tooltip_text = "取消窗口置顶" if _pinned else _pin_tooltip
	if _pin_button is CaptionButton:
		(_pin_button as CaptionButton).set_accent_active(_pinned)
	_pin_button.queue_redraw()


func get_window_geometry() -> Dictionary:
	var rect := _restore_rect if (_maximized and _restore_rect.has_area()) else Rect2i(position, size)
	return {
		"rect": [rect.position.x, rect.position.y, rect.size.x, rect.size.y],
		"maximized": _maximized,
		"pinned": _pinned,
	}


func apply_window_geometry(data: Dictionary) -> void:
	if data.is_empty():
		return
	var raw_rect = data.get("rect", [])
	if raw_rect is Array and raw_rect.size() == 4:
		var rx := int(raw_rect[0])
		var ry := int(raw_rect[1])
		var rw := maxi(min_size.x, int(raw_rect[2]))
		var rh := maxi(min_size.y, int(raw_rect[3]))
		var clamped := clamp_rect_to_screens(Rect2i(rx, ry, rw, rh))
		initial_position = Window.WINDOW_INITIAL_POSITION_ABSOLUTE
		_restore_rect = clamped
		size = clamped.size
		position = clamped.position
	_maximized = bool(data.get("maximized", false))
	if _maximized and visible and DisplayServer.get_name() != "headless":
		_apply_maximized_bounds()
	set_pinned(bool(data.get("pinned", false)))
	_sync_window_controls()


static func clamp_rect_to_screens(rect: Rect2i) -> Rect2i:
	if DisplayServer.get_name() == "headless":
		return rect
	var screen_count := DisplayServer.get_screen_count()
	if screen_count <= 0:
		return rect
	var title_probe := Rect2i(rect.position + Vector2i(32, 16), Vector2i(maxi(64, rect.size.x - 64), 24))
	for i in range(screen_count):
		var usable := DisplayServer.screen_get_usable_rect(i)
		if usable.has_area() and usable.intersects(title_probe):
			return rect
	var primary := DisplayServer.screen_get_usable_rect(DisplayServer.get_primary_screen())
	if not primary.has_area():
		return rect
	var w := mini(rect.size.x, primary.size.x)
	var h := mini(rect.size.y, primary.size.y)
	var px := clampi(rect.position.x, primary.position.x, primary.end.x - w)
	var py := clampi(rect.position.y, primary.position.y, primary.end.y - h)
	return Rect2i(px, py, w, h)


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
	elif was_dragging:
		window_geometry_changed.emit(window_id)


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
			if event.double_click:
				_toggle_maximized()
			else:
				var cursor := _cursor_screen_position(event)
				_title_drag_start_rect = _restore_rect if (_maximized and _restore_rect.has_area()) else Rect2i(position, size)
				_title_drag_pending = true
				_title_press_position = cursor
				_title_pointer_offset = cursor - position
				if DisplayServer.get_name() != "headless":
					set_process(true)
		else:
			_move_title_drag(_cursor_screen_position(event))
			_finish_title_drag()
		set_input_as_handled()
	elif event is InputEventMouseMotion and (_title_drag_pending or _title_dragging):
		if DisplayServer.get_name() != "headless" and ((event.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0 or not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)):
			_finish_title_drag()
			set_input_as_handled()
			return
		_move_title_drag(_cursor_screen_position(event))
		set_input_as_handled()


func _move_title_drag(cursor: Vector2i) -> void:
	if _title_drag_pending and Vector2(cursor).distance_to(Vector2(_title_press_position)) >= 5.0:
		_title_drag_pending = false
		_title_dragging = true
		if _maximized:
			var ratio := clampf(float(_title_pointer_offset.x) / maxf(float(size.x), 1.0), 0.0, 1.0)
			var scale := content_scale_factor if content_scale_factor > 0.0 else 1.0
			var top_offset := clampi(_title_pointer_offset.y, roundi(8.0 * scale), roundi(36.0 * scale))
			var restored_size := _restore_rect.size if _restore_rect.has_area() else size
			var next_offset := Vector2i(roundi(float(restored_size.x) * ratio), top_offset)
			_restore_window(cursor - next_offset)
			_title_pointer_offset = Vector2i(roundi(float(size.x) * ratio), top_offset)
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
	_preserve_views(_capture_views())
	_restore_rect = WindowSnapPreview.compute_restore_rect(start_rect, Rect2i(position, size), WindowSnapPreview.screen_usable_rect(screen_idx))
	_maximized = true
	_apply_maximized_bounds(screen_idx)
	_sync_window_controls()
	window_geometry_changed.emit(window_id)


func _toggle_maximized() -> void:
	if _maximized:
		_restore_window()
	else:
		_preserve_views(_capture_views())
		_restore_rect = Rect2i(position, size)
		_maximized = true
		_apply_maximized_bounds()
	_sync_window_controls()
	window_geometry_changed.emit(window_id)


func _restore_window(target_position: Variant = null) -> void:
	_preserve_views(_capture_views())
	var was_visible := visible
	var needs_native_reset := was_visible and mode != Window.MODE_WINDOWED and DisplayServer.get_name() != "headless"
	_maximized = false
	if needs_native_reset:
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


func _apply_maximized_bounds(screen_idx: int = -1) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var target_screen := screen_idx if screen_idx >= 0 else current_screen
	var work_area := DisplayServer.screen_get_usable_rect(target_screen)
	if work_area.has_area():
		position = work_area.position
		size = work_area.size


func _minimize_window() -> void:
	if mode != Window.MODE_MINIMIZED:
		_mode_before_minimize = Window.MODE_WINDOWED if _maximized else mode
	_minimized_views = _capture_views()
	mode = Window.MODE_MINIMIZED


func _on_size_changed() -> void:
	_sync_window_controls()
	sync_chrome_reservations()
	if _has_shown and visible and mode == Window.MODE_WINDOWED and not _maximized:
		window_geometry_changed.emit(window_id)


func _on_focus_entered() -> void:
	_window_focused_state = true
	_sync_window_rim()
	window_focused.emit(window_id)


func _on_focus_exited() -> void:
	_window_focused_state = false
	_sync_window_rim()
	if (_title_drag_pending or _title_dragging) and DisplayServer.get_name() != "headless" and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_finish_title_drag()


func _sync_window_rim() -> void:
	if not is_instance_valid(_window_rim):
		return
	_window_rim.visible = not _maximized
	var rim_color := WorkspaceTheme.WINDOW_RIM_FOCUS if _window_focused_state else WorkspaceTheme.WINDOW_RIM
	var rim_style := WorkspaceTheme.surface(Color.TRANSPARENT, rim_color, 0, Vector2.ZERO, 1)
	_window_rim.add_theme_stylebox_override("panel", rim_style)
	_window_rim.queue_redraw()


func _draw_window_rim_highlight() -> void:
	if not is_instance_valid(_window_rim) or _maximized:
		return
	var w := _window_rim.size.x
	if w <= 2.0:
		return
	_window_rim.draw_line(Vector2(1.0, 1.5), Vector2(w - 1.0, 1.5), WorkspaceTheme.INNER_HIGHLIGHT, 1.0)


func _sync_window_controls() -> void:
	if not is_instance_valid(_maximize_button):
		return
	if _maximize_button is CaptionButton:
		(_maximize_button as CaptionButton).set_maximized(_maximized)
	else:
		_maximize_button.glyph = "restore" if _maximized else "maximize"
		_maximize_button.queue_redraw()
	_maximize_button.tooltip_text = "还原" if _maximized else "最大化"
	_sync_window_rim()
	if mode != Window.MODE_MINIMIZED:
		_mode_before_minimize = Window.MODE_WINDOWED if _maximized else mode
	for grip in _resize_grips:
		if is_instance_valid(grip):
			grip.visible = mode == Window.MODE_WINDOWED and not _maximized


func _capture_views() -> Dictionary:
	var views := {}
	if not is_instance_valid(_dock_area):
		return views
	for canvas in _dock_area.find_children("*", "GraphEdit", true, false):
		if is_instance_valid(canvas):
			views[canvas] = canvas.scroll_offset
	for scroll in _dock_area.find_children("*", "ScrollContainer", true, false):
		if is_instance_valid(scroll) and scroll.name != "TabStripScroll":
			views[scroll] = Vector2i(scroll.scroll_horizontal, scroll.scroll_vertical)
	return views


func _preserve_views(views: Dictionary) -> void:
	_clear_view_pins()
	_view_generation += 1
	for control in views:
		if not is_instance_valid(control):
			continue
		var callback := Callable(self, "_pin_view").bind(control, views[control])
		control.resized.connect(callback)
		_view_pins[control] = callback
		_pin_view(control, views[control])
	if not _view_pins.is_empty() and is_inside_tree():
		get_tree().create_timer(0.25).timeout.connect(
			Callable(self, "_release_view_pins").bind(_view_generation),
			CONNECT_ONE_SHOT
		)


func _pin_view(control: Control, offset: Variant) -> void:
	if not is_instance_valid(control):
		return
	if control is GraphEdit:
		control.set_deferred("scroll_offset", offset)
	elif control is ScrollContainer:
		control.set_deferred("scroll_horizontal", offset.x)
		control.set_deferred("scroll_vertical", offset.y)


func _release_view_pins(generation: int) -> void:
	if generation == _view_generation:
		_clear_view_pins()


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


func _on_close_requested() -> void:
	_cancel_title_drag()
	window_close_requested.emit(window_id)


func _on_window_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		if is_point_in_chrome(event.position):
			return
		for gid in _group_views:
			var view: DockTabGroup = _group_views[gid]
			if is_instance_valid(view) and view.get_pane_rect_in_window().has_point(event.position):
				if gid != focused_group_id:
					set_focused_group(gid)
					group_focused.emit(window_id, gid)
				break
		return

	if not event is InputEventKey or not event.pressed or event.echo or event.alt_pressed:
		return

	var key_event := event as InputEventKey
	var code := key_event.keycode
	if not (event.ctrl_pressed or event.meta_pressed):
		if code == KEY_DELETE:
			var delete_tab_id := get_focused_tab_id()
			if shortcut_dispatcher.is_valid():
				var delete_handled: Variant = shortcut_dispatcher.call(window_id, delete_tab_id, key_event)
				if delete_handled is bool and delete_handled:
					set_input_as_handled()
		return

	if not (code in [KEY_S, KEY_Z, KEY_Y, KEY_W, KEY_TAB, KEY_K, KEY_F]):
		return
	if code == KEY_K and not key_event.shift_pressed:
		return
	if code in [KEY_Z, KEY_Y]:
		var focus := gui_get_focus_owner()
		if focus is LineEdit or focus is TextEdit:
			return

	var active_tab_id := get_focused_tab_id()
	if shortcut_dispatcher.is_valid():
		var handled: Variant = shortcut_dispatcher.call(window_id, active_tab_id, key_event)
		if handled is bool and handled:
			set_input_as_handled()
			return

	if code == KEY_W and not key_event.shift_pressed:
		if not active_tab_id.is_empty():
			tab_close_requested.emit(active_tab_id)
			set_input_as_handled()
	elif code == KEY_TAB:
		var gid := get_focused_group_id()
		var group := dock_tree.find_group_by_id(gid)
		if group != null and group.tab_ids.size() > 1:
			var cur_idx := group.tab_ids.find(group.active_tab_id)
			if cur_idx < 0:
				cur_idx = 0
			var next_idx := posmod(cur_idx + (-1 if key_event.shift_pressed else 1), group.tab_ids.size())
			var next_tab_id := group.tab_ids[next_idx]
			activate_tab_visual(gid, next_tab_id)
			tab_selected.emit(window_id, gid, next_tab_id)
			set_input_as_handled()
