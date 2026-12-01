@tool
extends VBoxContainer
## A separate workspace; the owning FSM document still owns every edit.

const Timeline = preload("res://addons/projectx_fsm/editor/action_timeline.gd")
const Preview = preload("res://addons/projectx_fsm/editor/animation_preview.gd")
const AnimationPicker = preload("res://addons/projectx_fsm/editor/animation_picker.gd")
const WorkspaceTheme = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")
const Track = preload("res://addons/projectx_fsm/resources/action_track.gd")
const TagBridge = preload("res://addons/projectx_fsm/editor/tag_bridge.gd")
const LEGACY_TOOL_LABELS := ["新增帧事件", "新增区间", "删除所选项", "删除所选轨道项", "新增轨道", "新增蓝图轨道", "新增蓝图区间"]
enum AddItem { BEHAVIOR_TRACK, FRAME_EVENT, BLUEPRINT_TRACK, TAG_TRACK, STATE_TRACK }
signal animation_selected(animation_name: StringName)
var animation_picker: Control
signal back_requested
signal save_requested
signal always_on_top_requested(enabled: bool)
signal add_event_requested
signal track_create_requested(kind: int)
signal inspect_state_requested
signal inspect_action_requested
signal sync_timing_requested(fps: float)
var timeline: Control
var preview: Control
var tools: HBoxContainer
var _timing_toggle: Button
var _timing_expanded: bool = false
var _timing_tools: HFlowContainer
var _timing_fps: SpinBox
var _sync_timing: Button
var _timing_summary: Label
var _split: VSplitContainer
var _track_area: Control
var _timeline_scroll: ScrollContainer
var _maximize_button: Button
var _timeline_maximized: bool = false
var _blend_mode := false
var _normal_split_offset: int = 0
var _normal_scroll: Vector2i = Vector2i.ZERO
var _layout_revision: int = 0
var _workspace_surface: StyleBoxFlat
var _toolbar_surface: StyleBoxFlat
var _toolbar_style_pending: bool = false
var _add_menu_button: MenuButton
var _timeline_palette_revision: int = 0


func _ready() -> void:
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	theme = WorkspaceTheme.workspace()
	add_theme_constant_override("separation", 6)
	var split := VSplitContainer.new()
	_split = split
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(split)
	preview = Preview.new()
	preview.minimum_view_size = Vector2(240, 140)
	preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_child(preview)
	var bottom := VBoxContainer.new()
	_track_area = bottom
	split.add_child(bottom)
	tools = HBoxContainer.new()
	bottom.add_child(tools)
	var scroll := ScrollContainer.new()
	_timeline_scroll = scroll
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	bottom.add_child(scroll)
	timeline = Timeline.new()
	timeline.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(timeline)
	timeline.scrubbed.connect(func(frame: float) -> void:
		preview.playing = false
		preview.seek(frame))
	preview.frame_changed.connect(func(frame: float) -> void:
		timeline.playhead = frame
		timeline.queue_redraw())
	animation_picker = AnimationPicker.new()
	animation_picker.name = "TimelineAnimationPicker"
	add_child(animation_picker)
	move_child(animation_picker, 0)
	animation_picker.selected.connect(func(value: StringName) -> void: animation_selected.emit(value))
	_ensure_timing_tools()
	ensure_timeline_layout()

func set_entity_profile(profile: Resource, clip: Resource) -> void:
	preview.set_entity_profile(profile)
	if animation_picker != null: animation_picker.configure(profile, clip)


func refresh_animations(force: bool = false) -> void:
	if is_instance_valid(animation_picker): animation_picker.refresh(force)


func set_heading(state: Resource, clip: Resource) -> void:
	_ensure_timing_tools()
	ensure_timeline_layout()
	_blend_mode = state.kind == 3
	animation_picker.visible = not _blend_mode
	var state_label: String = state.display_name if not state.display_name.is_empty() else "未命名状态"
	var clip_label: String = clip.display_name if not clip.display_name.is_empty() else String(clip.id)
	animation_picker.tooltip_text = "所属 State：%s\n关联动作：%s" % [state_label, clip_label]
	_process(0)


func _ensure_navigation() -> void:
	# Expanding the track area is a content tool, distinct from maximizing
	# the native window. Keep it beside the timeline's other editing tools.
	if not is_instance_valid(tools): return
	var legacy_navigation := get_node_or_null("TimelineNavigationMargin")
	if legacy_navigation != null:
		if is_instance_valid(_maximize_button) and legacy_navigation.is_ancestor_of(_maximize_button):
			_maximize_button.reparent(tools)
		remove_child(legacy_navigation)
		legacy_navigation.queue_free()
	if not is_instance_valid(_maximize_button):
		_maximize_button = Button.new()
		_maximize_button.name = "MaximizeTimeline"
		_maximize_button.toggle_mode = true
		_maximize_button.toggled.connect(set_timeline_maximized)
		tools.add_child(_maximize_button)
	_maximize_button.text = "恢复动画预览" if _timeline_maximized else "时间轴最大化"
	_maximize_button.focus_mode = Control.FOCUS_NONE
	_maximize_button.theme_type_variation = "TimelineQuietButton"
	_maximize_button.tooltip_text = "展开轨道编辑区；再次点击恢复预览与原分隔位置。"
	_maximize_button.set_pressed_no_signal(_timeline_maximized)


func _ensure_header_margins() -> void:
	for entry in [[animation_picker, "TimelineAnimationMargin"]]:
		var content: Control = entry[0]
		if not is_instance_valid(content): continue
		var margin: MarginContainer
		if content.get_parent() == self:
			var index := content.get_index()
			margin = MarginContainer.new()
			margin.name = entry[1]
			add_child(margin)
			move_child(margin, index)
			content.reparent(margin)
		else:
			margin = content.get_parent() as MarginContainer
		if margin == null: continue
		margin.add_theme_constant_override("margin_left", 12)
		margin.add_theme_constant_override("margin_right", 12)
		margin.add_theme_constant_override("margin_top", 0)
		margin.add_theme_constant_override("margin_bottom", 2)


func ensure_timeline_layout() -> void:
	# Also upgrade an existing page after editor script reload, without rebuilding
	# the timeline or replacing its selection, scroll container or document.
	if not is_instance_valid(preview) or not is_instance_valid(timeline): return
	if not is_instance_valid(_split): _split = preview.get_parent() as VSplitContainer
	if not is_instance_valid(_timeline_scroll): _timeline_scroll = timeline.get_parent() as ScrollContainer
	if not is_instance_valid(_split) or not is_instance_valid(_timeline_scroll): return
	_track_area = _timeline_scroll.get_parent() as Control
	preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview.size_flags_stretch_ratio = 2.0
	preview.minimum_view_size = Vector2(240, 140)
	if is_instance_valid(preview._view): preview._view.custom_minimum_size = preview.minimum_view_size
	_track_area.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_track_area.size_flags_stretch_ratio = 3.0
	_track_area.custom_minimum_size.y = 200
	_timeline_scroll.custom_minimum_size.y = 160
	timeline.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var hide_hint := Callable(self, "_on_timeline_scrolled")
	for bar in [_timeline_scroll.get_h_scroll_bar(), _timeline_scroll.get_v_scroll_bar()]:
		if is_instance_valid(bar) and not bar.value_changed.is_connected(hide_hint):
			bar.value_changed.connect(hide_hint)
	_split.add_theme_constant_override("autohide", 0)
	_split.add_theme_constant_override("separation", 12)
	_split.add_theme_constant_override("minimum_grab_thickness", 12)
	_split.get_drag_area_control().tooltip_text = "上下拖动，调整动画预览与轨道编辑区的高度。"
	_ensure_navigation()
	_apply_timeline_layout()
	_ensure_workspace_style()


func _ensure_workspace_style() -> void:
	theme = WorkspaceTheme.workspace()
	add_theme_constant_override("separation", 6)
	_ensure_header_margins()
	if _workspace_surface == null:
		_workspace_surface = WorkspaceTheme.surface(WorkspaceTheme.BG, Color.TRANSPARENT, 0)
		_toolbar_surface = WorkspaceTheme.surface(WorkspaceTheme.SURFACE, WorkspaceTheme.LINE, 8)
	_workspace_surface.bg_color = WorkspaceTheme.BG
	_workspace_surface.set_border_width_all(0)
	_workspace_surface.set_corner_radius_all(0)
	_toolbar_surface.bg_color = WorkspaceTheme.SURFACE
	_toolbar_surface.border_color = WorkspaceTheme.LINE
	if is_instance_valid(animation_picker):
		animation_picker.add_theme_constant_override("separation", 8)
	if is_instance_valid(preview) and is_instance_valid(preview._stage) and preview._stage.has_method("apply_palette"):
		preview._stage.apply_palette()
	if is_instance_valid(_timing_tools):
		_timing_tools.add_theme_constant_override("h_separation", 8)
		_timing_tools.add_theme_constant_override("v_separation", 4)
	if is_instance_valid(_timing_summary): _timing_summary.theme_type_variation = "TimelineMutedLabel"
	if is_instance_valid(tools):
		tools.custom_minimum_size.y = 42
		tools.add_theme_constant_override("separation", 6)
		if not tools.child_entered_tree.is_connected(_queue_toolbar_style): tools.child_entered_tree.connect(_queue_toolbar_style)
		if not tools.child_order_changed.is_connected(_queue_toolbar_style): tools.child_order_changed.connect(_queue_toolbar_style)
		_apply_toolbar_style()
	for control in [self, _track_area, tools]:
		if is_instance_valid(control) and not control.item_rect_changed.is_connected(queue_redraw): control.item_rect_changed.connect(queue_redraw)
	if is_instance_valid(timeline):
		if _timeline_palette_revision != WorkspaceTheme.PALETTE_REVISION:
			timeline._styles.clear()
			_timeline_palette_revision = WorkspaceTheme.PALETTE_REVISION
		timeline.queue_redraw()
	queue_redraw()


func _queue_toolbar_style(_child: Node = null) -> void:
	if _toolbar_style_pending: return
	_toolbar_style_pending = true
	call_deferred("_apply_toolbar_style")


func _apply_toolbar_style() -> void:
	if not is_instance_valid(tools):
		_toolbar_style_pending = false
		return
	_toolbar_style_pending = true
	# Open action pages can still contain the buttons from the previous toolbar.
	for child in tools.get_children():
		if child is Button and not child is MenuButton and child.text in LEGACY_TOOL_LABELS:
			tools.remove_child(child)
			child.queue_free()
	var title := tools.get_node_or_null("TimelineToolbarTitle") as Label
	if title == null:
		title = Label.new()
		title.name = "TimelineToolbarTitle"
		title.text = "时间轴"
		title.theme_type_variation = "TimelineTitle"
		title.custom_minimum_size.x = 62
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		tools.add_child(title)
	var separator := tools.get_node_or_null("TimelineToolbarDivider") as VSeparator
	if separator == null:
		separator = VSeparator.new()
		separator.name = "TimelineToolbarDivider"
		separator.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		separator.custom_minimum_size.y = 18
		tools.add_child(separator)
	if title.get_index() != 0: tools.move_child(title, 0)
	if separator.get_index() != 1: tools.move_child(separator, 1)
	_ensure_add_menu()
	_toolbar_style_pending = false
	queue_redraw()


func _ensure_add_menu() -> void:
	if not is_instance_valid(_add_menu_button):
		_add_menu_button = tools.get_node_or_null("TimelineAddMenu") as MenuButton
		if _add_menu_button == null:
			_add_menu_button = MenuButton.new()
			_add_menu_button.name = "TimelineAddMenu"
			_add_menu_button.text = "新增 ▾"
			_add_menu_button.theme_type_variation = "TimelinePrimaryButton"
			tools.add_child(_add_menu_button)
	var menu := _add_menu_button.get_popup()
	if not menu.about_to_popup.is_connected(_refresh_add_menu):
		menu.about_to_popup.connect(_refresh_add_menu)
	if not menu.id_pressed.is_connected(_on_add_item_selected):
		menu.id_pressed.connect(_on_add_item_selected)
	_refresh_add_menu()
	if _add_menu_button.get_index() != 2:
		tools.move_child(_add_menu_button, 2)


func _refresh_add_menu() -> void:
	if not is_instance_valid(_add_menu_button): return
	var menu := _add_menu_button.get_popup()
	menu.clear()
	_add_menu_item(menu, "状态轨道", AddItem.STATE_TRACK, Track.kind_description(Track.Kind.STATE))
	_add_menu_item(menu, "行为轨道", AddItem.BEHAVIOR_TRACK, Track.kind_description(Track.Kind.BEHAVIOR))
	_add_menu_item(menu, "帧事件", AddItem.FRAME_EVENT, "在活动行为轨道的播放头位置插入一次性触发的帧事件。")
	_add_menu_item(menu, "蓝图轨道", AddItem.BLUEPRINT_TRACK, Track.kind_description(Track.Kind.BLUEPRINT))
	if TagBridge.is_available():
		_add_menu_item(menu, "Tag轨道", AddItem.TAG_TRACK, Track.kind_description(Track.Kind.TAG))


func _add_menu_item(menu: PopupMenu, label: String, id: int, tip: String) -> void:
	var idx := menu.item_count
	menu.add_item(label, id)
	if not tip.is_empty():
		menu.set_item_tooltip(idx, tip)


func _on_timeline_scrolled(_value: float) -> void:
	if is_instance_valid(timeline) and timeline.has_method("_hide_hover_hint"):
		timeline._hide_hover_hint()


func _on_add_item_selected(id: int) -> void:
	match id:
		AddItem.STATE_TRACK: track_create_requested.emit(Track.Kind.STATE)
		AddItem.BEHAVIOR_TRACK: track_create_requested.emit(Track.Kind.BEHAVIOR)
		AddItem.FRAME_EVENT: add_event_requested.emit()
		AddItem.BLUEPRINT_TRACK: track_create_requested.emit(Track.Kind.BLUEPRINT)
		AddItem.TAG_TRACK:
			if TagBridge.is_available(): track_create_requested.emit(Track.Kind.TAG)


func _draw() -> void:
	if _workspace_surface == null: return
	draw_style_box(_workspace_surface, Rect2(Vector2.ZERO, size))
	if not is_instance_valid(tools) or not tools.is_visible_in_tree(): return
	var to_page := get_global_transform().affine_inverse() * tools.get_global_transform()
	var toolbar_rect: Rect2 = to_page * Rect2(Vector2.ZERO, tools.size)
	draw_style_box(_toolbar_surface, toolbar_rect)


func set_timeline_maximized(enabled: bool) -> void:
	ensure_timeline_layout()
	if enabled == _timeline_maximized or not is_instance_valid(_split): return
	if enabled:
		_normal_split_offset = _split.split_offset
		_normal_scroll = Vector2i(_timeline_scroll.scroll_horizontal, _timeline_scroll.scroll_vertical)
		preview.playing = false
		preview.release_camera()
	_timeline_maximized = enabled
	_layout_revision += 1
	_apply_timeline_layout()
	_restore_timeline_view(_layout_revision, not enabled)


func _apply_timeline_layout() -> void:
	preview.visible = not _timeline_maximized
	if is_instance_valid(animation_picker):
		animation_picker.visible = not _timeline_maximized and not _blend_mode
		if animation_picker.get_parent() is MarginContainer:
			animation_picker.get_parent().visible = not _timeline_maximized
	_apply_timing_visibility()
	if is_instance_valid(_maximize_button):
		_maximize_button.set_pressed_no_signal(_timeline_maximized)
		_maximize_button.text = "恢复动画预览" if _timeline_maximized else "时间轴最大化"


func _restore_timeline_view(revision: int, restore_split: bool) -> void:
	# Split/scroll containers clamp their values during deferred layout. Restore
	# only after both passes, and ignore an earlier rapid toggle's pending work.
	await get_tree().process_frame
	if revision != _layout_revision: return
	if restore_split: _split.split_offset = _normal_split_offset
	await get_tree().process_frame
	if revision != _layout_revision: return
	_timeline_scroll.scroll_horizontal = _normal_scroll.x
	_timeline_scroll.scroll_vertical = _normal_scroll.y


func _ensure_timing_tools() -> void:
	if not is_instance_valid(preview) or not is_instance_valid(animation_picker): return
	# Existing instances did not process before timing was added by hot reload.
	set_process(true)
	if not is_instance_valid(_timing_toggle):
		_timing_toggle = animation_picker.get_node_or_null("AnimationTimingToggle") as Button
		if _timing_toggle == null:
			_timing_toggle = Button.new()
			_timing_toggle.name = "AnimationTimingToggle"
			animation_picker.add_child(_timing_toggle)
		_timing_toggle.toggle_mode = true
		_timing_toggle.theme_type_variation = "TimelineQuietButton"
		_timing_toggle.tooltip_text = "展开动画时长同步设置与时长、实际速度说明。"
	if not _timing_toggle.toggled.is_connected(set_timing_expanded):
		_timing_toggle.toggled.connect(set_timing_expanded)
	if not is_instance_valid(_timing_tools):
		_timing_tools = HFlowContainer.new()
		_timing_tools.name = "AnimationTimingTools"
		add_child(_timing_tools)
		var picker_row: Control = animation_picker if animation_picker.get_parent() == self else animation_picker.get_parent()
		move_child(_timing_tools, picker_row.get_index() + 1)
		var label := Label.new()
		label.text = "同步目标 FPS"
		_timing_tools.add_child(label)
		_timing_fps = SpinBox.new()
		_timing_fps.min_value = 1
		_timing_fps.max_value = 240
		_timing_fps.allow_greater = true
		_timing_fps.value = 60
		_timing_fps.tooltip_text = "点击同步时使用的编辑帧率；60 FPS 动画可在此按 60 帧精度配置事件。修改此数值本身不会改动动作。"
		_timing_tools.add_child(_timing_fps)
		_sync_timing = Button.new()
		_sync_timing.text = "按动画时长同步"
		_sync_timing.tooltip_text = "以绑定动画的秒数和目标 FPS 计算总帧数；事件和区间按比例调整，保留对应动画位置。支持一次撤销，不修改播放倍率或源动画。"
		_sync_timing.pressed.connect(func() -> void: sync_timing_requested.emit(_timing_fps.value))
		_timing_tools.add_child(_sync_timing)
		_timing_summary = Label.new()
		_timing_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_timing_summary.tooltip_text = "整段动画映射到动作时间轴。实际速度 = 动画秒数 ÷ 动作秒数 × 默认播放倍率。FBX 导入的采样 FPS 不决定播放速度。"
		add_child(_timing_summary)
		move_child(_timing_summary, picker_row.get_index() + 2)
	_apply_timing_visibility()
	_process(0)


func set_timing_expanded(expanded: bool) -> void:
	_timing_expanded = expanded
	_apply_timing_visibility()
	if expanded: _process(0)


func _apply_timing_visibility() -> void:
	var expanded := _timing_expanded and not _timeline_maximized
	for control in [_timing_tools, _timing_summary]:
		if is_instance_valid(control): control.visible = expanded
	if is_instance_valid(_timing_toggle):
		_timing_toggle.set_pressed_no_signal(_timing_expanded)
		_timing_toggle.text = "动画同步 ▾" if _timing_expanded else "动画同步 ▸"


func _process(_delta: float) -> void:
	if not is_instance_valid(_timing_toggle): _ensure_timing_tools()
	if not is_instance_valid(_timing_summary) or not is_instance_valid(preview): return
	var seconds: float = preview.bound_animation_seconds()
	var clip: Resource = preview.clip
	_sync_timing.disabled = seconds <= 0.0
	if seconds <= 0.0 or clip == null:
		_timing_summary.text = "先绑定有效动画，再按动画时长同步时间轴。"
		return
	if clip.total_frames <= 0 or not is_finite(clip.frames_per_second) or clip.frames_per_second <= 0:
		_timing_summary.text = "请配置有效的动作总帧数与编辑帧率。"
		return
	var duration: float = clip.duration_seconds()
	_timing_summary.text = "源动画 %.3f 秒 · 动作 %.3f 秒（%s 帧 / %s FPS）· 实际速度 %.3f×" % [seconds, duration, clip.total_frames, clip.frames_per_second, seconds / duration * clip.speed]


func suspend() -> void:
	set_timing_expanded(false)
	timeline._finish_rename(true)
	if timeline.has_method("_hide_hover_hint"): timeline._hide_hover_hint()
	preview.playing = false
	preview.release_camera()
