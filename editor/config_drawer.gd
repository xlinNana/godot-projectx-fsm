@tool
extends PanelContainer
## Reusable top-left floating configuration drawer for FSM, Action Timeline,
## and Blueprint editors. Works independently of EditorInterface and
## DocumentWorkspace so standalone previews and headless tests stay clean.

const WorkspaceTheme = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")

const DEFAULT_WIDTH: float = 370.0
const MIN_WIDTH: float = 300.0
const MAX_WIDTH: float = 640.0
const MIN_HEIGHT: float = 120.0
const FILL_MIN_HEIGHT: float = 240.0
const LEFT_MARGIN: float = 12.0
const DEFAULT_TOP_OFFSET: float = 12.0
const FALLBACK_GRAPH_MENU_TOP_OFFSET: float = 52.0
const DEFAULT_BOTTOM_MARGIN: float = 16.0
const RESIZE_HANDLE_WIDTH: float = 6.0
const ANIM_DURATION: float = 0.12

signal closed
signal content_detached(content: Control)

var _open: bool = false
var _docked: bool = false
var _fill_height: bool = true
var _drawer_width: float = DEFAULT_WIDTH
var _top_offset: float = DEFAULT_TOP_OFFSET
var _bottom_margin: float = DEFAULT_BOTTOM_MARGIN
var _accent_color: Color = WorkspaceTheme.ACCENT
var _title_text: String = "配置"
var _subtitle_text: String = ""

var _avoid_graph: GraphEdit
var _avoid_menu_control: Control
var _parent_connected: Control
var _content: Control

var _shell: HBoxContainer
var _main_vbox: VBoxContainer
var _header_panel: PanelContainer
var _accent_bar: Panel
var _accent_style: StyleBoxFlat
var _title_label: Label
var _subtitle_label: Label
var _close_button: Button
var _direct_body: VBoxContainer
var _scroll_body: ScrollContainer
var _scroll_inner: MarginContainer
var _empty_hint_wrap: MarginContainer
var _empty_hint: Label
var _resize_handle: Control

var _resizing: bool = false
var _resize_start_x: float = 0.0
var _resize_start_width: float = DEFAULT_WIDTH
var _anim_tween: Tween
var _geometry_pending: bool = false


func _init() -> void:
	name = "ConfigDrawer"
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_NONE
	clip_contents = false
	visible = false
	anchor_left = 0.0
	anchor_top = 0.0
	anchor_right = 0.0
	anchor_bottom = 0.0


func _ready() -> void:
	_ensure_ui()
	_connect_parent_resize()
	_update_geometry()


func _enter_tree() -> void:
	_ensure_ui()
	_connect_parent_resize()
	if _open:
		_queue_geometry_update()


func _exit_tree() -> void:
	_stop_tween()
	_resizing = false
	_disconnect_parent_resize()
	if is_queued_for_deletion() and _content != null:
		detach_content()


func _ensure_ui() -> void:
	if is_instance_valid(_shell):
		return
	theme = WorkspaceTheme.workspace()
	add_theme_stylebox_override("panel", _drawer_surface_style())

	_shell = HBoxContainer.new()
	_shell.name = "DrawerShell"
	_shell.add_theme_constant_override("separation", 0)
	_shell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_shell.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_shell)

	_main_vbox = VBoxContainer.new()
	_main_vbox.name = "DrawerMain"
	_main_vbox.add_theme_constant_override("separation", 0)
	_main_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_main_vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_shell.add_child(_main_vbox)

	_header_panel = PanelContainer.new()
	_header_panel.name = "DrawerHeader"
	_header_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_header_panel.add_theme_stylebox_override("panel", _header_surface_style())
	_main_vbox.add_child(_header_panel)

	var header_row := HBoxContainer.new()
	header_row.add_theme_constant_override("separation", 8)
	_header_panel.add_child(header_row)

	_accent_bar = Panel.new()
	_accent_bar.name = "DrawerAccentBar"
	_accent_bar.custom_minimum_size = Vector2(3, 18)
	_accent_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_accent_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_accent_style = WorkspaceTheme.surface(_accent_color, Color.TRANSPARENT, 2, Vector2.ZERO, 0)
	_accent_bar.add_theme_stylebox_override("panel", _accent_style)
	header_row.add_child(_accent_bar)

	var titles := VBoxContainer.new()
	titles.add_theme_constant_override("separation", 1)
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	titles.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	titles.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header_row.add_child(titles)

	_title_label = Label.new()
	_title_label.name = "DrawerTitle"
	_title_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_title_label.theme_type_variation = &"PanelHeading"
	_title_label.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_HEADING)
	_title_label.clip_text = true
	_title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	titles.add_child(_title_label)

	_subtitle_label = Label.new()
	_subtitle_label.name = "DrawerSubtitle"
	_subtitle_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_subtitle_label.theme_type_variation = &"TimelineMutedLabel"
	_subtitle_label.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
	_subtitle_label.clip_text = true
	_subtitle_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_subtitle_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_subtitle_label.visible = false
	titles.add_child(_subtitle_label)

	_close_button = Button.new()
	_close_button.name = "DrawerCloseButton"
	_close_button.text = "×"
	_close_button.tooltip_text = "关闭配置抽屉 (Esc)"
	_close_button.focus_mode = Control.FOCUS_NONE
	_close_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_close_button.custom_minimum_size = Vector2(24, 24)
	_close_button.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_TITLE)
	_close_button.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
	_close_button.add_theme_color_override("font_hover_color", Color.WHITE)
	_close_button.add_theme_color_override("font_pressed_color", Color.WHITE)
	_close_button.add_theme_stylebox_override("normal", WorkspaceTheme.surface(Color.TRANSPARENT, Color.TRANSPARENT, WorkspaceTheme.RADIUS_SM, Vector2.ZERO, 0))
	_close_button.add_theme_stylebox_override("hover", WorkspaceTheme.surface(WorkspaceTheme.CLOSE_HOVER, Color.TRANSPARENT, WorkspaceTheme.RADIUS_SM, Vector2.ZERO, 0))
	_close_button.add_theme_stylebox_override("pressed", WorkspaceTheme.surface(WorkspaceTheme.CLOSE_HOVER.darkened(0.18), Color.TRANSPARENT, WorkspaceTheme.RADIUS_SM, Vector2.ZERO, 0))
	_close_button.pressed.connect(func() -> void: close_drawer(true))
	header_row.add_child(_close_button)

	_direct_body = VBoxContainer.new()
	_direct_body.name = "DrawerDirectBody"
	_direct_body.add_theme_constant_override("separation", 0)
	_direct_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_direct_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_direct_body.clip_contents = true
	_main_vbox.add_child(_direct_body)

	_scroll_body = ScrollContainer.new()
	_scroll_body.name = "DrawerScrollBody"
	_scroll_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll_body.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll_body.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_scroll_body.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	_scroll_body.visible = false
	_main_vbox.add_child(_scroll_body)

	_scroll_inner = MarginContainer.new()
	_scroll_inner.name = "DrawerScrollContent"
	_scroll_inner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll_inner.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_scroll_inner.add_theme_constant_override("margin_left", 10)
	_scroll_inner.add_theme_constant_override("margin_right", 10)
	_scroll_inner.add_theme_constant_override("margin_top", 10)
	_scroll_inner.add_theme_constant_override("margin_bottom", 10)
	_scroll_body.add_child(_scroll_inner)

	_empty_hint_wrap = MarginContainer.new()
	_empty_hint_wrap.name = "DrawerEmptyHintWrap"
	_empty_hint_wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_empty_hint_wrap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_empty_hint_wrap.add_theme_constant_override("margin_left", 16)
	_empty_hint_wrap.add_theme_constant_override("margin_right", 16)
	_empty_hint_wrap.add_theme_constant_override("margin_top", 16)
	_empty_hint_wrap.add_theme_constant_override("margin_bottom", 16)
	_empty_hint_wrap.visible = false
	_main_vbox.add_child(_empty_hint_wrap)

	_empty_hint = Label.new()
	_empty_hint.name = "DrawerEmptyHint"
	_empty_hint.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_empty_hint.text = "在时间轴中选择动作、轨道区间或帧事件，即可在此编辑配置。"
	_empty_hint.theme_type_variation = &"TimelineMutedLabel"
	_empty_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_hint.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_empty_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_empty_hint.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_empty_hint.visible = false
	_empty_hint_wrap.add_child(_empty_hint)

	_resize_handle = Control.new()
	_resize_handle.name = "DrawerResizeHandle"
	_resize_handle.custom_minimum_size = Vector2(RESIZE_HANDLE_WIDTH, 0)
	_resize_handle.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_resize_handle.mouse_filter = Control.MOUSE_FILTER_STOP
	_resize_handle.mouse_default_cursor_shape = Control.CURSOR_HSIZE
	_resize_handle.tooltip_text = "左右拖动调整抽屉宽度"
	_resize_handle.gui_input.connect(_on_resize_handle_input)
	_shell.add_child(_resize_handle)

	_apply_header()


func _drawer_surface_style() -> StyleBoxFlat:
	var style := WorkspaceTheme.surface(
		WorkspaceTheme.DRAWER_BG,
		WorkspaceTheme.LINE,
		WorkspaceTheme.RADIUS_LG,
		Vector2.ZERO,
		1,
		14
	)
	style.shadow_color = Color(0.0, 0.0, 0.0, 0.52)
	style.shadow_offset = Vector2(0, 6)
	return style


func _docked_surface_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = WorkspaceTheme.DRAWER_BG
	style.border_color = WorkspaceTheme.BORDER_SUBTLE
	style.border_width_left = 1
	style.border_width_right = 0
	style.border_width_top = 0
	style.border_width_bottom = 0
	style.set_corner_radius_all(0)
	return style


func _header_surface_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = WorkspaceTheme.SURFACE_ELEVATED
	style.border_color = WorkspaceTheme.BORDER_SUBTLE
	style.border_width_left = 0
	style.border_width_right = 0
	style.border_width_top = 0
	style.border_width_bottom = 1
	var top_radius := 0 if _docked else WorkspaceTheme.RADIUS_LG
	style.corner_radius_top_left = top_radius
	style.corner_radius_top_right = top_radius
	style.corner_radius_bottom_left = 0
	style.corner_radius_bottom_right = 0
	style.content_margin_left = 12
	style.content_margin_right = 8
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	return style


func bind_graph_menu_avoidance(graph_edit: GraphEdit) -> void:
	if _avoid_graph == graph_edit:
		_queue_geometry_update()
		return
	_disconnect_graph_avoidance()
	_avoid_graph = graph_edit
	if is_instance_valid(_avoid_graph):
		if not _avoid_graph.resized.is_connected(_queue_geometry_update):
			_avoid_graph.resized.connect(_queue_geometry_update)
		var menu_hbox := _avoid_graph.get_menu_hbox()
		if is_instance_valid(menu_hbox):
			var menu_ctrl: Control = menu_hbox.get_parent() as Control if menu_hbox.get_parent() is PanelContainer else menu_hbox
			_avoid_menu_control = menu_ctrl
			if is_instance_valid(_avoid_menu_control):
				if not _avoid_menu_control.resized.is_connected(_queue_geometry_update):
					_avoid_menu_control.resized.connect(_queue_geometry_update)
				if not _avoid_menu_control.visibility_changed.is_connected(_queue_geometry_update):
					_avoid_menu_control.visibility_changed.connect(_queue_geometry_update)
	_queue_geometry_update()


func _disconnect_graph_avoidance() -> void:
	if is_instance_valid(_avoid_graph) and _avoid_graph.resized.is_connected(_queue_geometry_update):
		_avoid_graph.resized.disconnect(_queue_geometry_update)
	if is_instance_valid(_avoid_menu_control):
		if _avoid_menu_control.resized.is_connected(_queue_geometry_update):
			_avoid_menu_control.resized.disconnect(_queue_geometry_update)
		if _avoid_menu_control.visibility_changed.is_connected(_queue_geometry_update):
			_avoid_menu_control.visibility_changed.disconnect(_queue_geometry_update)
	_avoid_graph = null
	_avoid_menu_control = null


func set_top_offset(px: float) -> void:
	_top_offset = maxf(0.0, px)
	_queue_geometry_update()


func set_bottom_margin(px: float) -> void:
	_bottom_margin = maxf(0.0, px)
	_queue_geometry_update()


func set_drawer_width(px: float) -> void:
	_drawer_width = clampf(px, MIN_WIDTH, MAX_WIDTH)
	_queue_geometry_update()


func set_docked(enabled: bool) -> void:
	_ensure_ui()
	var changed := _docked != enabled
	_docked = enabled
	if _docked:
		size_flags_vertical = Control.SIZE_EXPAND_FILL
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		size_flags_stretch_ratio = 1.0
		custom_minimum_size = Vector2(MIN_WIDTH, 0.0)
		add_theme_stylebox_override("panel", _docked_surface_style())
		_header_panel.add_theme_stylebox_override("panel", _header_surface_style())
		_close_button.visible = false
		_resize_handle.visible = false
		visible = true
		_sync_empty_state()
		if changed:
			var parent_container := get_parent() as Container
			if is_instance_valid(parent_container):
				parent_container.queue_sort()
	else:
		custom_minimum_size = Vector2.ZERO
		size_flags_horizontal = Control.SIZE_FILL
		size_flags_vertical = Control.SIZE_FILL
		add_theme_stylebox_override("panel", _drawer_surface_style())
		_header_panel.add_theme_stylebox_override("panel", _header_surface_style())
		_close_button.visible = true
		_resize_handle.visible = true
		visible = _open
		_sync_empty_state()
		_queue_geometry_update()


func is_docked() -> bool:
	return _docked


func _sync_empty_state() -> void:
	var show_empty := _docked and _content == null
	if is_instance_valid(_empty_hint):
		_empty_hint.visible = show_empty
	if is_instance_valid(_empty_hint_wrap):
		_empty_hint_wrap.visible = show_empty
	if show_empty:
		if is_instance_valid(_direct_body):
			_direct_body.visible = false
		if is_instance_valid(_scroll_body):
			_scroll_body.visible = false
		set_header("配置", "", WorkspaceTheme.ACCENT)


func open_content(
	title: String,
	subtitle: String,
	content: Control,
	accent_color: Color = WorkspaceTheme.ACCENT,
	fill_height: bool = true
) -> void:
	_ensure_ui()
	var was_open := _open
	var target_parent_changed := (_fill_height != fill_height)
	if _content != null and _content != content:
		detach_content()
	_fill_height = fill_height
	set_header(title, subtitle, accent_color)
	_direct_body.visible = _fill_height
	_scroll_body.visible = not _fill_height

	if is_instance_valid(content):
		var target_host: Control = _direct_body if _fill_height else _scroll_inner
		if _content != content or target_parent_changed or content.get_parent() != target_host:
			if content.get_parent() != null and content.get_parent() != target_host:
				content.get_parent().remove_child(content)
			if content.get_parent() != target_host:
				target_host.add_child(content)
			content.owner = null
			content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			content.size_flags_vertical = Control.SIZE_EXPAND_FILL if _fill_height else Control.SIZE_SHRINK_BEGIN
			content.show()
			if not content.minimum_size_changed.is_connected(_queue_geometry_update):
				content.minimum_size_changed.connect(_queue_geometry_update)
		_content = content

	_open = true
	show()
	if not _docked:
		move_to_front()
		_update_geometry()
		_queue_geometry_update()
		if not was_open:
			_play_open_transition()
	_sync_empty_state()


func set_header(title: String, subtitle: String = "", accent_color: Color = WorkspaceTheme.ACCENT) -> void:
	_title_text = title
	_subtitle_text = subtitle
	_accent_color = accent_color
	_apply_header()


func _apply_header() -> void:
	if not is_instance_valid(_title_label):
		return
	_title_label.text = _title_text if not _title_text.is_empty() else "配置"
	_title_label.tooltip_text = _title_label.text
	_subtitle_label.text = _subtitle_text
	_subtitle_label.tooltip_text = _subtitle_text
	_subtitle_label.visible = not _subtitle_text.is_empty()
	if _accent_style != null:
		_accent_style.bg_color = _accent_color


func get_content() -> Control:
	return _content if is_instance_valid(_content) else null


func detach_content() -> Control:
	if _content == null:
		return null
	var old := _content
	_content = null
	if is_instance_valid(old):
		if old.minimum_size_changed.is_connected(_queue_geometry_update):
			old.minimum_size_changed.disconnect(_queue_geometry_update)
		var p := old.get_parent()
		if p == _direct_body or p == _scroll_inner:
			p.remove_child(old)
		content_detached.emit(old)
		_sync_empty_state()
		return old
	_sync_empty_state()
	return null


func close_drawer(emit_signal: bool = true) -> void:
	_stop_tween()
	_resizing = false
	var was_open := _open
	_open = false
	if not _docked:
		visible = false
	modulate.a = 1.0
	if _content != null:
		detach_content()
	_sync_empty_state()
	if emit_signal and was_open:
		closed.emit()


func is_open() -> bool:
	return _open and visible


func handle_escape() -> bool:
	if _docked:
		return false
	if not is_open() or not is_visible_in_tree():
		return false
	var vp := get_viewport()
	if vp != null:
		var focus := vp.gui_get_focus_owner()
		if is_instance_valid(focus):
			if focus is LineEdit or focus is TextEdit or focus is CodeEdit:
				return false
			if focus.get_parent() is SpinBox:
				return false
	if _has_visible_popup(self):
		return false
	close_drawer(true)
	return true


func _has_visible_popup(node: Node) -> bool:
	if not is_instance_valid(node):
		return false
	for child in node.get_children():
		if child is Popup and (child as Popup).visible:
			return true
		if _has_visible_popup(child):
			return true
	return false


func _effective_top_offset() -> float:
	if is_instance_valid(_avoid_graph):
		if _avoid_graph.show_menu:
			var menu_hbox := _avoid_graph.get_menu_hbox()
			if is_instance_valid(menu_hbox) and menu_hbox.visible:
				var menu_ctrl: Control = menu_hbox.get_parent() as Control if menu_hbox.get_parent() is PanelContainer else menu_hbox
				if is_instance_valid(menu_ctrl) and menu_ctrl.visible and menu_ctrl.size.y > 1.0:
					var bottom_y := menu_ctrl.position.y + menu_ctrl.size.y
					if is_inside_tree() and _avoid_graph.is_inside_tree() and menu_ctrl.is_inside_tree():
						var graph_top := _avoid_graph.get_global_rect().position.y
						var menu_bottom := menu_ctrl.get_global_rect().end.y
						if menu_bottom > graph_top:
							bottom_y = menu_bottom - graph_top
					return maxf(_top_offset, bottom_y + 8.0)
				return maxf(_top_offset, FALLBACK_GRAPH_MENU_TOP_OFFSET)
		return _top_offset
	return _top_offset


func _connect_parent_resize() -> void:
	var parent_ctrl := get_parent() as Control
	if _parent_connected == parent_ctrl:
		return
	_disconnect_parent_resize()
	_parent_connected = parent_ctrl
	if is_instance_valid(_parent_connected) and not _parent_connected.resized.is_connected(_queue_geometry_update):
		_parent_connected.resized.connect(_queue_geometry_update)


func _disconnect_parent_resize() -> void:
	if is_instance_valid(_parent_connected) and _parent_connected.resized.is_connected(_queue_geometry_update):
		_parent_connected.resized.disconnect(_queue_geometry_update)
	_parent_connected = null


func _queue_geometry_update() -> void:
	if _geometry_pending:
		return
	_geometry_pending = true
	call_deferred("_flush_geometry_update")


func _flush_geometry_update() -> void:
	_geometry_pending = false
	if not is_instance_valid(self):
		return
	_update_geometry()


func _update_geometry() -> void:
	if _docked:
		return
	var parent_ctrl := get_parent() as Control
	var host_size := parent_ctrl.size if is_instance_valid(parent_ctrl) else Vector2.ZERO
	var has_host := host_size.x > 1.0 and host_size.y > 1.0
	var top_y := _effective_top_offset()

	var max_w := MAX_WIDTH
	var min_w := MIN_WIDTH
	if has_host:
		max_w = maxf(160.0, minf(MAX_WIDTH, host_size.x - LEFT_MARGIN * 2.0))
		min_w = minf(MIN_WIDTH, max_w)
	var width := clampf(_drawer_width, min_w, max_w)

	var avail_h := 560.0
	if has_host:
		avail_h = maxf(MIN_HEIGHT, host_size.y - top_y - _bottom_margin)

	var height := avail_h
	if _fill_height:
		height = maxf(minf(FILL_MIN_HEIGHT, avail_h), avail_h)
	else:
		var header_h := _header_panel.get_combined_minimum_size().y if is_instance_valid(_header_panel) else 38.0
		var content_h := 0.0
		if is_instance_valid(_scroll_inner):
			content_h = _scroll_inner.get_combined_minimum_size().y
		elif is_instance_valid(_content):
			content_h = _content.get_combined_minimum_size().y + 20.0
		var desired_h := header_h + content_h + 6.0
		height = clampf(desired_h, minf(MIN_HEIGHT, avail_h), avail_h)

	anchor_left = 0.0
	anchor_top = 0.0
	anchor_right = 0.0
	anchor_bottom = 0.0
	offset_left = LEFT_MARGIN
	offset_top = top_y
	offset_right = LEFT_MARGIN + width
	offset_bottom = top_y + height


func _play_open_transition() -> void:
	_stop_tween()
	if DisplayServer.get_name() == "headless" or not is_inside_tree():
		modulate.a = 1.0
		return
	var target_left := offset_left
	var target_right := offset_right
	var width := target_right - target_left
	modulate.a = 0.0
	offset_left = target_left - 10.0
	offset_right = offset_left + width
	_anim_tween = create_tween()
	_anim_tween.set_parallel(true)
	_anim_tween.set_trans(Tween.TRANS_CUBIC)
	_anim_tween.set_ease(Tween.EASE_OUT)
	_anim_tween.tween_property(self, "modulate:a", 1.0, ANIM_DURATION)
	_anim_tween.tween_property(self, "offset_left", target_left, ANIM_DURATION)
	_anim_tween.tween_property(self, "offset_right", target_right, ANIM_DURATION)


func _stop_tween() -> void:
	if _anim_tween != null and _anim_tween.is_valid():
		_anim_tween.kill()
	_anim_tween = null


func _gui_input(event: InputEvent) -> void:
	# Consume pointer clicks and wheel events so they never bleed into an
	# underlying GraphEdit or ActionTimeline canvas.
	if event is InputEventMouseButton or event is InputEventPanGesture or event is InputEventMagnifyGesture:
		accept_event()


func _on_resize_handle_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_stop_tween()
			_resizing = true
			_resize_start_x = get_global_mouse_position().x
			_resize_start_width = size.x
		else:
			_resizing = false
		_resize_handle.accept_event()
	elif event is InputEventMouseMotion and _resizing:
		if (event.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0:
			_resizing = false
			return
		var dx := get_global_mouse_position().x - _resize_start_x
		set_drawer_width(_resize_start_width + dx)
		_update_geometry()
		_resize_handle.accept_event()
