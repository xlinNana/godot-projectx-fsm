@tool
extends VBoxContainer
## UE-style custom tab strip and content stack representing one DockTabGroupNode leaf.
## Uses custom tab pills instead of TabBar.drag_to_rearrange_enabled so dragging
## out across separate native windows works reliably on Windows.

const WorkspaceTheme = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")
const DockTree = preload("res://addons/projectx_fsm/editor/dock/dock_tree.gd")
const DockTab = preload("res://addons/projectx_fsm/editor/dock/dock_tab.gd")

const DRAG_THRESHOLD_PX := 6.0
const HEADER_HEIGHT := 38
const TAB_MIN_WIDTH := 88.0
const TAB_MAX_WIDTH := 280.0
const CLOSE_SIZE := 18.0

const MENU_TEAR_OFF := 1
const MENU_CLOSE_TAB := 2
const MENU_RESET_LAYOUT := 3

signal tab_selected(group_id: String, tab_id: String)
signal tab_close_requested(tab_id: String)
signal tab_drag_requested(group_id: String, tab_id: String, screen_pos: Vector2i, grab_offset: Vector2)
signal tab_tear_off_requested(tab_id: String)
signal reset_layout_requested()
signal group_focused(group_id: String)
signal title_drag_input(event: InputEvent)


class _DockTabPill extends Control:
	signal pressed_tab(tab_id: String)
	signal close_clicked(tab_id: String)
	signal drag_triggered(tab_id: String, screen_pos: Vector2i, grab_offset: Vector2)
	signal context_requested(tab_id: String, local_pos: Vector2)

	var tab_id: String = ""
	var title: String = ""
	var icon: Texture2D = null
	var dirty: bool = false
	var closable: bool = true
	var is_active: bool = false
	var is_pane_focused: bool = false

	var _hovered: bool = false
	var _close_hovered: bool = false
	var _drag_pending: bool = false
	var _close_press_pending: bool = false
	var _press_screen_pos := Vector2i.ZERO
	var _press_local_offset := Vector2.ZERO

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_STOP
		focus_mode = Control.FOCUS_NONE
		size_flags_vertical = Control.SIZE_EXPAND_FILL
		mouse_entered.connect(func() -> void:
			_hovered = true
			queue_redraw())
		mouse_exited.connect(func() -> void:
			_hovered = false
			_close_hovered = false
			queue_redraw())

	func configure(tab: RefCounted, active: bool, pane_focused: bool) -> void:
		tab_id = tab.tab_id
		title = tab.title
		icon = tab.icon
		dirty = tab.dirty
		closable = tab.closable
		is_active = active
		is_pane_focused = pane_focused
		tooltip_text = tab.tooltip if not tab.tooltip.is_empty() else tab.title
		_update_min_size()
		queue_redraw()

	func _update_min_size() -> void:
		var base_font := get_theme_default_font()
		var font := WorkspaceTheme.semibold_font(base_font) if is_active else base_font
		var font_size := get_theme_default_font_size()
		if font_size <= 0:
			font_size = 12
		var text_w := 60.0
		if font != null:
			text_w = font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size).x
		var extra := 11.0 + 8.0 + 2.0
		if icon != null:
			extra += 15.0 + 6.0
		if dirty:
			extra += 12.0
		if closable:
			extra += CLOSE_SIZE + 8.0
		var w := clampf(text_w + extra, TAB_MIN_WIDTH, TAB_MAX_WIDTH)
		custom_minimum_size = Vector2(w, HEADER_HEIGHT - 4)

	func _close_rect() -> Rect2:
		if not closable:
			return Rect2()
		return Rect2(
			Vector2(size.x - CLOSE_SIZE - 7.0, (size.y - CLOSE_SIZE) * 0.5),
			Vector2(CLOSE_SIZE, CLOSE_SIZE)
		)

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseMotion:
			var over_close := closable and _close_rect().has_point(event.position)
			if over_close != _close_hovered:
				_close_hovered = over_close
				queue_redraw()
			if _drag_pending:
				var screen_pos := DisplayServer.mouse_get_position()
				if Vector2(screen_pos - _press_screen_pos).length() >= DRAG_THRESHOLD_PX:
					_drag_pending = false
					drag_triggered.emit(tab_id, screen_pos, _press_local_offset)
					accept_event()
		elif event is InputEventMouseButton:
			if event.button_index == MOUSE_BUTTON_LEFT:
				if event.pressed:
					if closable and _close_rect().has_point(event.position):
						_close_press_pending = true
						_drag_pending = false
					else:
						_close_press_pending = false
						_drag_pending = true
						_press_screen_pos = DisplayServer.mouse_get_position()
						_press_local_offset = event.position
						pressed_tab.emit(tab_id)
					accept_event()
				else:
					if _close_press_pending and closable and _close_rect().has_point(event.position):
						_close_press_pending = false
						close_clicked.emit(tab_id)
					_close_press_pending = false
					_drag_pending = false
					accept_event()
			elif event.button_index == MOUSE_BUTTON_MIDDLE and event.pressed:
				if closable:
					close_clicked.emit(tab_id)
					accept_event()
			elif event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
				pressed_tab.emit(tab_id)
				context_requested.emit(tab_id, event.position)
				accept_event()

	func _draw() -> void:
		var rect := Rect2(Vector2.ZERO, size)
		if is_active:
			var style := StyleBoxFlat.new()
			style.bg_color = WorkspaceTheme.SURFACE
			style.corner_radius_top_left = WorkspaceTheme.RADIUS_SM
			style.corner_radius_top_right = WorkspaceTheme.RADIUS_SM
			style.corner_radius_bottom_left = 0
			style.corner_radius_bottom_right = 0
			style.border_color = WorkspaceTheme.BORDER_SUBTLE
			style.border_width_left = 1
			style.border_width_right = 1
			style.border_width_top = 1
			style.border_width_bottom = 0
			draw_style_box(style, rect)

			var accent := WorkspaceTheme.ACCENT if is_pane_focused else Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.45)
			draw_rect(Rect2(Vector2(2.0, 0.0), Vector2(maxf(0.0, size.x - 4.0), 2.0)), accent, true)
		elif _hovered:
			var hover_rect := Rect2(Vector2(1.0, 3.0), Vector2(maxf(0.0, size.x - 2.0), maxf(0.0, size.y - 6.0)))
			var hover_style := WorkspaceTheme.surface(Color(1.0, 1.0, 1.0, 0.04), Color.TRANSPARENT, WorkspaceTheme.RADIUS_SM, Vector2.ZERO)
			draw_style_box(hover_style, hover_rect)

		var x := 11.0
		var right_limit := size.x - 8.0
		if closable:
			right_limit -= CLOSE_SIZE + 8.0

		if icon != null:
			var icon_size := 15.0
			draw_texture_rect(icon, Rect2(Vector2(x, (size.y - icon_size) * 0.5), Vector2(icon_size, icon_size)), false)
			x += icon_size + 6.0

		if dirty:
			right_limit -= 12.0

		var base_font := get_theme_default_font()
		var font := WorkspaceTheme.semibold_font(base_font) if is_active else base_font
		var font_size := get_theme_default_font_size()
		if font_size <= 0:
			font_size = 12
		var avail_w := maxf(8.0, right_limit - x)
		var ink := WorkspaceTheme.TEXT if is_active else (WorkspaceTheme.TEXT_SECONDARY if _hovered else WorkspaceTheme.MUTED)
		if font != null:
			var ascent := font.get_ascent(font_size)
			var height := font.get_height(font_size)
			var baseline := (size.y - height) * 0.5 + ascent
			draw_string(font, Vector2(x, baseline), title, HORIZONTAL_ALIGNMENT_LEFT, avail_w, font_size, ink, TextServer.JUSTIFICATION_NONE, TextServer.DIRECTION_AUTO, TextServer.ORIENTATION_HORIZONTAL, 0.0)
			if dirty:
				var text_w := minf(font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size).x, avail_w)
				var dot_pos := Vector2(x + text_w + 7.0, size.y * 0.5)
				draw_circle(dot_pos, 4.8, Color(WorkspaceTheme.AMBER.r, WorkspaceTheme.AMBER.g, WorkspaceTheme.AMBER.b, 0.22))
				draw_circle(dot_pos, 3.0, WorkspaceTheme.AMBER)
		elif dirty:
			var dot_pos := Vector2(right_limit + 5.0, size.y * 0.5)
			draw_circle(dot_pos, 4.8, Color(WorkspaceTheme.AMBER.r, WorkspaceTheme.AMBER.g, WorkspaceTheme.AMBER.b, 0.22))
			draw_circle(dot_pos, 3.0, WorkspaceTheme.AMBER)

		if closable and (is_active or _hovered):
			var cr := _close_rect()
			if _close_hovered:
				var h_style := StyleBoxFlat.new()
				h_style.bg_color = WorkspaceTheme.CLOSE_HOVER
				h_style.set_corner_radius_all(WorkspaceTheme.RADIUS_SM)
				draw_style_box(h_style, cr)
			var c_ink := Color.WHITE if _close_hovered else (WorkspaceTheme.TEXT_SECONDARY if is_active else WorkspaceTheme.MUTED)
			var center := cr.get_center()
			draw_line(center + Vector2(-3.5, -3.5), center + Vector2(3.5, 3.5), c_ink, 1.35, true)
			draw_line(center + Vector2(-3.5, 3.5), center + Vector2(3.5, -3.5), c_ink, 1.35, true)


var group_id: String = ""
var is_top_edge: bool = false
var _pane_focused: bool = false
var _tab_order: Array[String] = []
var _active_tab_id: String = ""
var _can_tear_off: bool = true

var _header_panel: PanelContainer
var _header_hbox: HBoxContainer
var _leading_spacer: Control
var _scroll: ScrollContainer
var _tab_strip: HBoxContainer
var _strip_spacer: Control
var _top_drag_handle: Control
var _trailing_spacer: Control
var _content_frame: PanelContainer
var _content_host: Control
var _pills: Dictionary = {}
var _mounted_contents: Dictionary = {}
var _context_menu: PopupMenu
var _context_tab_id: String = ""


func _init() -> void:
	name = "DockTabGroup"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 0)
	_build_ui()


func _build_ui() -> void:
	if is_instance_valid(_header_panel):
		return
	_header_panel = PanelContainer.new()
	_header_panel.name = "TabHeader"
	_header_panel.custom_minimum_size.y = HEADER_HEIGHT
	_header_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var header_style := WorkspaceTheme.surface(WorkspaceTheme.BG_DEEP, Color.TRANSPARENT, 0, Vector2.ZERO)
	header_style.content_margin_left = 4
	header_style.content_margin_right = 4
	header_style.content_margin_top = 4
	header_style.content_margin_bottom = 0
	_header_panel.add_theme_stylebox_override("panel", header_style)
	_header_panel.draw.connect(_draw_header_hairline)
	add_child(_header_panel)

	_header_hbox = HBoxContainer.new()
	_header_hbox.add_theme_constant_override("separation", 2)
	_header_hbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_header_hbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_header_panel.add_child(_header_hbox)

	_leading_spacer = Control.new()
	_leading_spacer.name = "LeadingChromeSpacer"
	_leading_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_leading_spacer.visible = false
	_header_hbox.add_child(_leading_spacer)

	_scroll = ScrollContainer.new()
	_scroll.name = "TabStripScroll"
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.follow_focus = false
	_scroll.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	_scroll.gui_input.connect(_on_strip_scroll_input)
	_header_hbox.add_child(_scroll)

	var strip_row := HBoxContainer.new()
	strip_row.add_theme_constant_override("separation", 2)
	strip_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	strip_row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.add_child(strip_row)

	_tab_strip = HBoxContainer.new()
	_tab_strip.name = "TabStrip"
	_tab_strip.add_theme_constant_override("separation", 2)
	_tab_strip.size_flags_vertical = Control.SIZE_EXPAND_FILL
	strip_row.add_child(_tab_strip)

	_strip_spacer = Control.new()
	_strip_spacer.name = "TabStripSpacer"
	_strip_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_strip_spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_strip_spacer.mouse_filter = Control.MOUSE_FILTER_STOP
	_strip_spacer.gui_input.connect(_on_spacer_input)
	strip_row.add_child(_strip_spacer)

	_top_drag_handle = Control.new()
	_top_drag_handle.name = "TopEdgeDragHandle"
	_top_drag_handle.custom_minimum_size.x = 24.0
	_top_drag_handle.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_top_drag_handle.mouse_filter = Control.MOUSE_FILTER_STOP
	_top_drag_handle.visible = false
	_top_drag_handle.gui_input.connect(_on_spacer_input)
	_header_hbox.add_child(_top_drag_handle)

	_trailing_spacer = Control.new()
	_trailing_spacer.name = "TrailingChromeSpacer"
	_trailing_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_trailing_spacer.visible = false
	_header_hbox.add_child(_trailing_spacer)

	_content_frame = PanelContainer.new()
	_content_frame.name = "TabContentFrame"
	_content_frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content_frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_content_frame.clip_contents = true
	add_child(_content_frame)

	_content_host = Control.new()
	_content_host.name = "TabContentHost"
	_content_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_content_host.clip_contents = true
	_content_frame.add_child(_content_host)

	_context_menu = PopupMenu.new()
	_context_menu.name = "TabContextMenu"
	_context_menu.id_pressed.connect(_on_context_menu_id_pressed)
	add_child(_context_menu)

	_sync_focus_border()


func setup_group(group_node: DockTree.DockTabGroupNode, tabs_by_id: Dictionary, pane_focused: bool, can_tear_off: bool = true) -> void:
	group_id = group_node.node_id
	_pane_focused = pane_focused
	_can_tear_off = can_tear_off
	_tab_order.clear()
	_active_tab_id = group_node.active_tab_id

	for child in _tab_strip.get_children():
		_tab_strip.remove_child(child)
		child.queue_free()
	_pills.clear()

	# Detach any contents no longer in this group (never free user content here).
	var wanted := {}
	for tid in group_node.tab_ids:
		wanted[tid] = true
	for existing_id in _mounted_contents.keys():
		if not wanted.has(existing_id):
			var ctrl: Control = _mounted_contents[existing_id]
			if is_instance_valid(ctrl) and ctrl.get_parent() == _content_host:
				_content_host.remove_child(ctrl)
			_mounted_contents.erase(existing_id)

	for tid in group_node.tab_ids:
		if not tabs_by_id.has(tid):
			continue
		var tab = tabs_by_id[tid]
		_tab_order.append(tid)
		var is_active := (tid == _active_tab_id)
		var pill := _DockTabPill.new()
		pill.configure(tab, is_active, _pane_focused)
		pill.pressed_tab.connect(_on_pill_pressed)
		pill.close_clicked.connect(func(id: String) -> void: tab_close_requested.emit(id))
		pill.drag_triggered.connect(func(id: String, sp: Vector2i, off: Vector2) -> void:
			tab_drag_requested.emit(group_id, id, sp, off))
		pill.context_requested.connect(_on_pill_context_requested)
		_tab_strip.add_child(pill)
		_pills[tid] = pill

		if is_instance_valid(tab.content):
			var content: Control = tab.content
			if content.get_parent() != _content_host:
				if content.get_parent() != null:
					content.get_parent().remove_child(content)
				content.owner = null
				_content_host.add_child(content)
			content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			content.size_flags_vertical = Control.SIZE_EXPAND_FILL
			content.visible = is_active
			_mounted_contents[tid] = content

	_sync_focus_border()


func refresh_tab(tab: RefCounted) -> void:
	if not _pills.has(tab.tab_id):
		return
	var pill: _DockTabPill = _pills[tab.tab_id]
	if is_instance_valid(pill):
		pill.configure(tab, tab.tab_id == _active_tab_id, _pane_focused)


func set_active_tab(tab_id: String) -> void:
	_active_tab_id = tab_id
	for tid in _pills:
		var pill: _DockTabPill = _pills[tid]
		if is_instance_valid(pill):
			pill.is_active = (tid == _active_tab_id)
			pill.is_pane_focused = _pane_focused
			pill.queue_redraw()
	for tid in _mounted_contents:
		var ctrl: Control = _mounted_contents[tid]
		if is_instance_valid(ctrl):
			ctrl.visible = (tid == _active_tab_id)


func set_pane_focused(focused: bool) -> void:
	if _pane_focused == focused:
		return
	_pane_focused = focused
	for pill in _pills.values():
		if is_instance_valid(pill):
			pill.is_pane_focused = _pane_focused
			pill.queue_redraw()
	_sync_focus_border()


func detach_all_contents() -> Array[Control]:
	var detached: Array[Control] = []
	for tid in _mounted_contents.keys():
		var ctrl: Control = _mounted_contents[tid]
		if is_instance_valid(ctrl) and ctrl.get_parent() == _content_host:
			_content_host.remove_child(ctrl)
			detached.append(ctrl)
	_mounted_contents.clear()
	return detached


func set_top_edge(enabled: bool) -> void:
	is_top_edge = enabled
	var tip := "拖动移动窗口，双击最大化或还原。" if enabled else ""
	if is_instance_valid(_strip_spacer):
		_strip_spacer.tooltip_text = tip
	if is_instance_valid(_top_drag_handle):
		_top_drag_handle.visible = enabled
		_top_drag_handle.tooltip_text = tip


func set_leading_reserved_width(width_px: float) -> void:
	if not is_instance_valid(_leading_spacer):
		return
	var clamped := maxf(0.0, width_px)
	_leading_spacer.custom_minimum_size.x = clamped
	_leading_spacer.visible = clamped > 0.5


func get_leading_reserved_width() -> float:
	if not is_instance_valid(_leading_spacer) or not _leading_spacer.visible:
		return 0.0
	return _leading_spacer.custom_minimum_size.x


func set_trailing_reserved_width(width_px: float) -> void:
	if not is_instance_valid(_trailing_spacer):
		return
	var clamped := maxf(0.0, width_px)
	_trailing_spacer.custom_minimum_size.x = clamped
	_trailing_spacer.visible = clamped > 0.5


func get_trailing_reserved_width() -> float:
	if not is_instance_valid(_trailing_spacer) or not _trailing_spacer.visible:
		return 0.0
	return _trailing_spacer.custom_minimum_size.x


func get_tab_bar_rect_in_window() -> Rect2:
	if is_instance_valid(_scroll):
		var r := _scroll.get_global_rect()
		if is_instance_valid(_top_drag_handle) and _top_drag_handle.visible:
			r = r.merge(_top_drag_handle.get_global_rect())
		return r
	return _header_panel.get_global_rect() if is_instance_valid(_header_panel) else Rect2()


func get_content_rect_in_window() -> Rect2:
	return _content_frame.get_global_rect() if is_instance_valid(_content_frame) else Rect2()


func get_pane_rect_in_window() -> Rect2:
	return get_global_rect()


func compute_tab_insert_index(window_local_pos: Vector2) -> Dictionary:
	var bar_rect := get_tab_bar_rect_in_window()
	if _tab_order.is_empty():
		return {
			"index": 0,
			"indicator_x": bar_rect.position.x + 8.0,
			"bar_rect": bar_rect,
		}
	for i in range(_tab_order.size()):
		var tid := _tab_order[i]
		if not _pills.has(tid):
			continue
		var pill: Control = _pills[tid]
		if not is_instance_valid(pill):
			continue
		var pr := pill.get_global_rect()
		if window_local_pos.x < pr.get_center().x:
			return {
				"index": i,
				"indicator_x": pr.position.x,
				"bar_rect": bar_rect,
			}
	var last_id := _tab_order[_tab_order.size() - 1]
	var end_x := bar_rect.position.x + 8.0
	if _pills.has(last_id) and is_instance_valid(_pills[last_id]):
		end_x = (_pills[last_id] as Control).get_global_rect().end.x + 1.0
	return {
		"index": _tab_order.size(),
		"indicator_x": end_x,
		"bar_rect": bar_rect,
	}


func _draw_header_hairline() -> void:
	if not is_instance_valid(_header_panel):
		return
	var y := _header_panel.size.y - 0.5
	var line_color := WorkspaceTheme.BORDER_SUBTLE
	_header_panel.draw_line(Vector2(0.0, y), Vector2(_header_panel.size.x, y), line_color, 1.0)


func _sync_focus_border() -> void:
	if not is_instance_valid(_content_frame):
		return
	_content_frame.add_theme_stylebox_override("panel", WorkspaceTheme.flat_surface(WorkspaceTheme.BG))
	if is_instance_valid(_header_panel):
		_header_panel.queue_redraw()


func _on_pill_pressed(tab_id: String) -> void:
	group_focused.emit(group_id)
	tab_selected.emit(group_id, tab_id)


func _on_strip_scroll_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_scroll.scroll_horizontal = maxi(0, _scroll.scroll_horizontal - 36)
			_scroll.accept_event()
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_scroll.scroll_horizontal += 36
			_scroll.accept_event()


func _on_spacer_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
			_context_tab_id = ""
			_show_context_menu(false)
			get_viewport().set_input_as_handled()
			return
		if event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				group_focused.emit(group_id)
			if is_top_edge:
				title_drag_input.emit(event)
				get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and is_top_edge:
		title_drag_input.emit(event)


func _on_pill_context_requested(tab_id: String, _local_pos: Vector2) -> void:
	_context_tab_id = tab_id
	var closable := false
	if _pills.has(tab_id) and is_instance_valid(_pills[tab_id]):
		closable = (_pills[tab_id] as _DockTabPill).closable
	_show_context_menu(closable)


func _show_context_menu(closable: bool) -> void:
	if not is_instance_valid(_context_menu):
		return
	_context_menu.clear()
	if not _context_tab_id.is_empty():
		_context_menu.add_item("弹出为独立窗口", MENU_TEAR_OFF)
		_context_menu.set_item_disabled(_context_menu.get_item_index(MENU_TEAR_OFF), not _can_tear_off)
		if closable:
			_context_menu.add_item("关闭标签页", MENU_CLOSE_TAB)
		_context_menu.add_separator()
	_context_menu.add_item("重置布局", MENU_RESET_LAYOUT)
	var host_win := get_window()
	if host_win != null:
		var screen_pos := DisplayServer.mouse_get_position()
		_context_menu.position = screen_pos
	_context_menu.reset_size()
	_context_menu.popup()


func _on_context_menu_id_pressed(id: int) -> void:
	match id:
		MENU_TEAR_OFF:
			if not _context_tab_id.is_empty():
				tab_tear_off_requested.emit(_context_tab_id)
		MENU_CLOSE_TAB:
			if not _context_tab_id.is_empty():
				tab_close_requested.emit(_context_tab_id)
		MENU_RESET_LAYOUT:
			reset_layout_requested.emit()
