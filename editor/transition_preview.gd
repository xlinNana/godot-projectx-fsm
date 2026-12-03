@tool
extends VBoxContainer
## Pose-only transition inspection using the same adapter as runtime playback.

const Canvas = preload("res://addons/projectx_fsm/editor/blend_space_canvas.gd")
const Signature = preload("res://addons/projectx_fsm/editor/document_signature.gd")
const Preview = preload("res://addons/projectx_fsm/editor/animation_preview.gd")
const WorkspaceTheme = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")
var definition: Resource
var definition_provider: Callable
var entity_profile_provider: Callable
var viewer_provider: Callable
var apply_edit: Callable
var edge: Resource
var source_clip: Resource
var target_clip: Resource
var _source_space: Resource
var _target_space: Resource
var _source_position := Vector2.ZERO
var _target_position := Vector2.ZERO
var _coordinate_row: HBoxContainer
var _source_coordinates: Control
var _target_coordinates: Control
var elapsed: float = 0.0
var playing: bool = false:
	set(value):
		playing = value
		_sync_play_button()
var available: bool = false
var _viewer: Control
var _summary: Label
var _caption: Label
var _source_choice: OptionButton
var _source_frame_edit: SpinBox
var _progress: HSlider
var _play: Button
var _blend_seconds: SpinBox
var _blend_curve: OptionButton
var _key: Array = []
var _sources: Array[Resource] = []
var _source_id: StringName
var _source_frame: float = 0.0
var _duration: float = 0.0


func _ready() -> void:
	name = "TransitionBlendPreview"
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 5)
	if apply_edit.is_valid():
		_add_blend_settings()
	else:
		var title := Label.new()
		title.text = "动画融合预览"
		title.theme_type_variation = "TimelineTitle"
		title.add_theme_font_size_override("font_size", 12)
		add_child(title)
	_summary = Label.new()
	_summary.name = "TransitionBlendSummary"
	_summary.add_theme_font_size_override("font_size", 11)
	_summary.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_summary)

	var playback_row := HBoxContainer.new()
	playback_row.name = "TransitionPlaybackRow"
	playback_row.add_theme_constant_override("separation", 6)
	add_child(playback_row)
	_play = Button.new()
	_play.name = "TransitionPlayButton"
	_play.text = "播放"
	_play.focus_mode = Control.FOCUS_NONE
	_play.theme_type_variation = "ToolbarButton"
	_play.custom_minimum_size = Vector2(44, 24)
	_play.add_theme_font_size_override("font_size", 11)
	_play.tooltip_text = "播放 / 暂停融合预览"
	_play.pressed.connect(func() -> void:
		if elapsed >= _duration: seek(0.0)
		playing = not playing)
	playback_row.add_child(_play)
	_progress = HSlider.new()
	_progress.step = 0.001
	_progress.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_progress.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_progress.tooltip_text = "拖动查看融合与目标动作进度；不执行帧事件或区间行为。"
	_progress.value_changed.connect(func(value: float) -> void:
		playing = false
		seek(value))
	playback_row.add_child(_progress)

	_caption = Label.new()
	_caption.name = "TransitionBlendCaption"
	_caption.add_theme_font_size_override("font_size", 11)
	_caption.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
	_caption.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	add_child(_caption)

	var source_row := HBoxContainer.new()
	source_row.name = "TransitionSourceRow"
	source_row.add_theme_constant_override("separation", 6)
	add_child(source_row)
	_source_choice = OptionButton.new()
	_source_choice.name = "TransitionSourceChoice"
	_source_choice.clip_text = true
	_source_choice.focus_mode = Control.FOCUS_NONE
	_source_choice.custom_minimum_size = Vector2(88, 24)
	_source_choice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_source_choice.add_theme_font_size_override("font_size", 11)
	_source_choice.tooltip_text = "选择用于预览融合效果的来源状态。"
	_source_choice.item_selected.connect(func(index: int) -> void:
		_source_id = _sources[index].id
		_source_frame = 0.0
		refresh_configuration(true))
	source_row.add_child(_source_choice)
	var label := Label.new()
	label.text = "来源帧"
	label.theme_type_variation = "TimelineMutedLabel"
	label.add_theme_font_size_override("font_size", 11)
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	source_row.add_child(label)
	_source_frame_edit = SpinBox.new()
	_source_frame_edit.name = "TransitionSourceFrame"
	_source_frame_edit.step = 1.0
	_source_frame_edit.custom_minimum_size = Vector2(72, 24)
	_source_frame_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_source_frame_edit.tooltip_text = "来源动作在此帧离开，以该姿态开始融合；仅影响预览。"
	_source_frame_edit.value_changed.connect(func(value: float) -> void:
		_source_frame = value
		playing = false
		_seed_pose()
		seek(elapsed))
	source_row.add_child(_source_frame_edit)
	_sync_play_button()
	refresh_configuration(true)


func _sync_play_button() -> void:
	if not is_instance_valid(_play):
		return
	_play.text = "暂停" if playing else "播放"


func _add_blend_settings() -> void:
	var settings := HBoxContainer.new()
	settings.name = "TransitionBlendSettings"
	settings.add_theme_constant_override("separation", 6)
	add_child(settings)
	var caption := Label.new()
	caption.text = "融合"
	caption.theme_type_variation = "TimelineMutedLabel"
	caption.add_theme_font_size_override("font_size", 12)
	caption.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	caption.tooltip_text = "动画融合预览参数"
	settings.add_child(caption)
	_blend_seconds = SpinBox.new()
	_blend_seconds.step = 0.001
	_blend_seconds.allow_greater = true
	_blend_seconds.suffix = "s"
	_blend_seconds.custom_minimum_size = Vector2(76, 24)
	_blend_seconds.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_blend_seconds.size_flags_stretch_ratio = 0.85
	_blend_seconds.tooltip_text = "融合时长（秒）"
	_blend_seconds.name = "TransitionBlendSeconds"
	_blend_seconds.value_changed.connect(func(value: float) -> void:
		if value != edge.blend_seconds: apply_edit.call(edge, {"blend_seconds": value}, "修改融合时长"))
	settings.add_child(_blend_seconds)
	_blend_curve = OptionButton.new()
	_blend_curve.name = "TransitionBlendCurve"
	_blend_curve.clip_text = true
	_blend_curve.focus_mode = Control.FOCUS_NONE
	_blend_curve.custom_minimum_size = Vector2(84, 24)
	_blend_curve.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_blend_curve.size_flags_stretch_ratio = 1.15
	_blend_curve.add_theme_font_size_override("font_size", 12)
	_blend_curve.add_item("线性融合")
	_blend_curve.add_item("平滑融合")
	_blend_curve.tooltip_text = "融合曲线"
	_blend_curve.item_selected.connect(func(index: int) -> void:
		if index != edge.blend_curve: apply_edit.call(edge, {"blend_curve": index}, "修改融合曲线"))
	settings.add_child(_blend_curve)


func _configuration_key() -> Array:
	var values: Array = [definition, edge]
	if edge != null: values.append_array([edge.source, edge.target, edge.blend_seconds, edge.blend_curve])
	if definition != null:
		for state in definition.states:
			if state == null: continue
			values.append_array([state.id, state.display_name, state.action, state.kind, state.alias_mode, state.alias_states.duplicate(), Signature.signature(state.blend_space) if state.blend_space != null else ""])
			if state.action != null:
				var clip: Resource = state.action
				values.append_array([clip.animation_name, clip.root_motion_track, clip.frames_per_second, clip.total_frames, clip.speed, clip.looping])
		for transition in definition.transitions:
			if transition != null: values.append_array([transition.source, transition.target])
	return values


func refresh_configuration(force: bool = false) -> void:
	if definition_provider.is_valid(): definition = definition_provider.call()
	var current := _configuration_key()
	if not force and current == _key: return
	_key = current
	available = false
	playing = false
	_source_choice.hide()
	_play.disabled = true
	_progress.editable = false
	_source_frame_edit.editable = false
	if is_instance_valid(_blend_seconds) and edge != null:
		_blend_seconds.set_value_no_signal(edge.blend_seconds)
		_blend_curve.select(edge.blend_curve)
	source_clip = null
	target_clip = null
	_source_space = null
	_target_space = null
	if is_instance_valid(_coordinate_row): _coordinate_row.hide()
	if definition == null or edge == null or not definition.transitions.has(edge):
		_unavailable("请先在 FSM 中打开此转换所属的配置。")
		return
	_sources.clear()
	_source_choice.clear()
	var source_state: Resource
	var target_state: Resource = definition.find_state(definition.resolve_state(edge.target))
	for state in definition.preview_sources(edge.source):
		if state.action != null:
			var label_text: String = state.display_name if not state.display_name.is_empty() else "未命名状态"
			_source_choice.add_item("来源: " + label_text)
			_source_choice.set_item_tooltip(_source_choice.item_count - 1, "预览来源状态：" + label_text)
			_sources.append(state)
	var show_source_choice: bool = _sources.size() > 1 or edge.source.is_empty()
	_source_choice.visible = show_source_choice
	_source_frame_edit.size_flags_horizontal = Control.SIZE_SHRINK_END if show_source_choice else Control.SIZE_EXPAND_FILL
	if show_source_choice:
		for state in _sources:
			if state.id == _source_id: source_state = state
		if source_state == null and not _sources.is_empty(): source_state = _sources[0]
		if source_state != null:
			_source_id = source_state.id
			_source_choice.select(_sources.find(source_state))
	elif _sources.size() == 1:
		source_state = _sources[0]
	source_clip = source_state.action if source_state != null else null
	target_clip = target_state.action if target_state != null else null
	_source_space = source_state.blend_space if source_state != null and source_state.kind == 3 else null
	_target_space = target_state.blend_space if target_state != null and target_state.kind == 3 else null
	if source_clip == null or target_clip == null:
		var target_node: Resource = definition.find_state(edge.target)
		if target_node != null and target_node.kind == 2:
			_unavailable("导管不持有动画。请选择通往真实状态的导管出口连线，预览最终融合。")
		else:
			_unavailable("来源和目标状态均需绑定动作，才能预览融合。")
		return
	for clip in [source_clip, target_clip]:
		if clip.total_frames <= 0 or not is_finite(clip.frames_per_second) or clip.frames_per_second <= 0 or not is_finite(clip.speed) or clip.speed < 0:
			_unavailable("请先配置有效的动作帧数、帧率与播放倍率。")
			return
	if not is_finite(edge.blend_seconds) or edge.blend_seconds < 0:
		_unavailable("请先配置有效的融合时长。")
		return
	_ensure_viewer()
	if entity_profile_provider.is_valid(): _viewer.set_entity_profile(entity_profile_provider.call())
	if not _viewer.ensure_rig_for_clip(source_clip):
		_unavailable("未找到可用的预览骨架与动画资源。")
		return
	var errors: PackedStringArray = _viewer.rig.adapter.validate_clip(source_clip, _source_space)
	errors.append_array(_viewer.rig.adapter.validate_clip(target_clip, _target_space))
	if not errors.is_empty():
		_unavailable("动画无法绑定到当前预览骨架：\n" + "\n".join(errors))
		return
	available = true
	_configure_coordinates()
	_viewer.show()
	_play.disabled = false
	_progress.editable = true
	_source_frame_edit.editable = true
	_source_frame = clampf(_source_frame, 0, source_clip.total_frames)
	_source_frame_edit.max_value = source_clip.total_frames
	_source_frame_edit.set_value_no_signal(_source_frame)
	_duration = target_clip.duration_seconds()
	_progress.max_value = _duration
	var source_anim: String = "2D 混合" if _source_space != null else String(source_clip.animation_name)
	var target_anim: String = "2D 混合" if _target_space != null else String(target_clip.animation_name)
	var clamped: bool = edge.blend_seconds > _duration
	_summary.autowrap_mode = TextServer.AUTOWRAP_OFF
	_summary.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	if clamped:
		_summary.text = "%s → %s · 限 %.2fs" % [source_anim, target_anim, _duration]
		_summary.add_theme_color_override("font_color", WorkspaceTheme.AMBER)
		_summary.tooltip_text = "%s → %s\n融合 %.3f 秒（按目标动作长度限制为 %.3f 秒） · %s" % [
			source_anim, target_anim, edge.blend_seconds, _duration, "线性" if edge.blend_curve == 0 else "平滑"]
	else:
		_summary.text = "%s → %s" % [source_anim, target_anim]
		_summary.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
		_summary.tooltip_text = "%s → %s\n融合 %.3f 秒 · %s" % [
			source_anim, target_anim, edge.blend_seconds, "线性" if edge.blend_curve == 0 else "平滑"]
	_caption.visible = true
	_seed_pose()
	seek(0.0)


func _unavailable(message: String) -> void:
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	_summary.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
	_summary.text = message
	_summary.tooltip_text = message
	_caption.text = ""
	_caption.visible = false
	if _viewer != null: _viewer.hide()


func _ensure_viewer() -> void:
	if _viewer != null: return
	if viewer_provider.is_valid():
		_viewer = viewer_provider.call()
	if _viewer != null:
		if _viewer.get_parent() != self:
			if _viewer.get_parent() != null:
				_viewer.reparent(self)
			else:
				add_child(_viewer)
	else:
		_viewer = Preview.new()
		_viewer.minimum_view_size = Vector2(160, 152)
		add_child(_viewer)
	_viewer.minimum_view_size = Vector2(160, 152)
	if _viewer.has_method("set_compact_mode"):
		_viewer.set_compact_mode(true)
	move_child(_viewer, _summary.get_index() + 1)
	_viewer._label.hide()
	_viewer._play_button.hide()


func _seed_pose() -> void:
	if not available: return
	var adapter: Node = _viewer.rig.adapter
	adapter.begin_action(source_clip, 0.0, 1, _source_space, _parameters(_source_space, _source_position))
	adapter.sample(_source_frame, _source_frame / source_clip.frames_per_second, _parameters(_source_space, _source_position))
	adapter.begin_action(target_clip, edge.blend_seconds, edge.blend_curve, _target_space, _parameters(_target_space, _target_position))


func seek(seconds: float) -> void:
	if not available: return
	elapsed = clampf(seconds, 0.0, _duration)
	_viewer.rig.adapter.sample(elapsed * target_clip.frames_per_second, elapsed, _parameters(_target_space, _target_position))
	_viewer.rig.update_visuals()
	_progress.set_value_no_signal(elapsed)
	var weight: float = _viewer.rig.adapter.blend_weight
	_caption.text = "%.2f / %.2fs · 源 %.0f%% → 目标 %.0f%%" % [elapsed, _duration, (1.0 - weight) * 100.0, weight * 100.0]
	_caption.tooltip_text = "%.3f / %.3f 秒 · 来源 %.0f%% · 目标 %.0f%%" % [elapsed, _duration, (1.0 - weight) * 100.0, weight * 100.0]


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		playing = false
		return
	refresh_configuration()
	if not available or not playing: return
	seek(elapsed + delta * target_clip.speed)
	if elapsed >= _duration: playing = false


func _parameters(space: Resource, position: Vector2) -> Dictionary:
	return {space.x_parameter: position.x, space.y_parameter: position.y} if space != null else {}


func _configure_coordinates() -> void:
	if _coordinate_row == null:
		_coordinate_row = HBoxContainer.new()
		_coordinate_row.name = "TransitionBlendCoordinates"
		_coordinate_row.add_theme_constant_override("separation", 6)
		add_child(_coordinate_row)
		move_child(_coordinate_row, _summary.get_index() + 1)
		_source_coordinates = _coordinate_control("来源混合坐标", "SourceBlendCoordinates", true)
		_target_coordinates = _coordinate_control("目标混合坐标", "TargetBlendCoordinates", false)
	_source_position = _clamped_position(_source_space, _source_position)
	_target_position = _clamped_position(_target_space, _target_position)
	_coordinate_row.visible = _source_space != null or _target_space != null
	for entry in [[_source_coordinates, _source_space, _source_position], [_target_coordinates, _target_space, _target_position]]:
		entry[0].get_parent().visible = entry[1] != null
		entry[0].blend_space = entry[1]
		entry[0].preview_position = entry[2]
		entry[0].queue_redraw()


func _coordinate_control(caption: String, control_name: String, source: bool) -> Control:
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 2)
	_coordinate_row.add_child(column)
	var label := Label.new()
	label.text = caption
	label.theme_type_variation = "TimelineMutedLabel"
	label.add_theme_font_size_override("font_size", 11)
	column.add_child(label)
	var coordinates := Canvas.new()
	coordinates.name = control_name
	coordinates.custom_minimum_size = Vector2(116, 148)
	column.add_child(coordinates)
	coordinates.preview_changed.connect(func(value: Vector2) -> void:
		if source: _source_position = _clamped_position(_source_space, value)
		else: _target_position = _clamped_position(_target_space, value)
		_configure_coordinates()
		playing = false
		_seed_pose()
		seek(elapsed))
	return coordinates


func _clamped_position(space: Resource, value: Vector2) -> Vector2:
	if space == null: return value
	var actual: Variant = space.read_position(_parameters(space, value))
	return actual if actual is Vector2 else Vector2.ZERO
