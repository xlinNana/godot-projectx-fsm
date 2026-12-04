@tool
extends VBoxContainer
## A temporary, isolated 3D scene. Only skeletal sampling is executed.

const StageScene = preload("res://addons/projectx_fsm/editor/preview_stage.tscn")
const CameraView = preload("res://addons/projectx_fsm/editor/preview_camera_view.gd")
const ProfileRig = preload("res://addons/projectx_fsm/animation/profile_character_rig.gd")
const Signature = preload("res://addons/projectx_fsm/editor/document_signature.gd")
const EMPTY_STATUS := "选择动作进行无副作用预览"
const CAMERA_HELP := "左键旋转 · 中键平移 · 滚轮缩放 · 右键 + WASD / QE 自由移动\nShift 加速 · Ctrl 慢速 · 右键时滚轮调速 · F 聚焦 · Esc 释放相机"
var entity_profile: Resource

signal frame_changed(frame: float)
var minimum_view_size := Vector2(300, 260)
var compact_mode: bool = false
var rig: Node3D
var clip: Resource
var blend_space: Resource
var preview_parameters: Dictionary = {}
var playing: bool = false
var frame: float = 0.0
var _time: float = 0.0
var _label: Label
var _play_button: Button
var _focus_button: Button
var _reset_button: Button
var _tools: Control
var _binding: Array = []
var _world: Node3D
var _rig_kind: String = ""
var _stage: Node3D
var _view: CameraView
var _viewport: SubViewport
var _camera: Camera3D
var _focus_pending: bool = false
var _help: Label
var _configuration_errors: PackedStringArray = []


func _ready() -> void:
	_ensure_scene()


func _ensure_scene() -> bool:
	if is_instance_valid(_stage):
		_ensure_compact_tools()
		return false
	# Hot reload replaces only disposable children, preserving the FSM draft.
	for child in get_children():
		remove_child(child)
		child.queue_free()
	rig = null
	_help = null
	_rig_kind = ""
	_binding.clear()
	_view = CameraView.new()
	_view.name = "CameraViewport"
	_view.custom_minimum_size = minimum_view_size
	_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_view)
	_viewport = SubViewport.new()
	_viewport.name = "TemporaryWorld"
	_viewport.size = Vector2i(400, 320)
	_viewport.own_world_3d = true
	_viewport.handle_input_locally = true
	_view.add_child(_viewport)
	_stage = StageScene.instantiate()
	_viewport.add_child(_stage)
	_world = _stage
	_camera = _stage.camera
	_view.camera = _camera
	_view.focus_requested.connect(focus_character)
	_viewport.size_changed.connect(_view.viewport_resized)
	var tools_margin := MarginContainer.new()
	tools_margin.name = "PreviewToolsMargin"
	tools_margin.add_theme_constant_override("margin_left", 8)
	tools_margin.add_theme_constant_override("margin_right", 8)
	tools_margin.add_theme_constant_override("margin_top", 2)
	tools_margin.add_theme_constant_override("margin_bottom", 2)
	add_child(tools_margin)
	var tools := HFlowContainer.new()
	tools.name = "PreviewTools"
	_tools = tools
	tools_margin.add_child(tools)
	_play_button = Button.new()
	_play_button.text = "播放 / 暂停"
	_play_button.focus_mode = Control.FOCUS_NONE
	_play_button.theme_type_variation = "ToolbarButton"
	_play_button.pressed.connect(_toggle_playback)
	tools.add_child(_play_button)
	_focus_button = Button.new()
	_focus_button.text = "聚焦 F"
	_focus_button.focus_mode = Control.FOCUS_NONE
	_focus_button.tooltip_text = "聚焦预览角色（快捷键 F）"
	_focus_button.pressed.connect(focus_character.bind(false))
	tools.add_child(_focus_button)
	_reset_button = Button.new()
	_reset_button.text = "重置视角"
	_reset_button.focus_mode = Control.FOCUS_NONE
	_reset_button.tooltip_text = "重置相机视角与方向"
	_reset_button.pressed.connect(focus_character.bind(true))
	tools.add_child(_reset_button)
	_label = Label.new()
	_label.text = EMPTY_STATUS
	_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_label)
	_ensure_compact_tools()
	_apply_compact_mode()
	return true


func _toggle_playback() -> void:
	if clip == null or not is_instance_valid(rig):
		playing = false
		return
	if not playing and not clip.looping and frame >= float(clip.total_frames) - 0.0001:
		seek(0.0)
	playing = not playing


func set_compact_mode(enabled: bool) -> void:
	compact_mode = enabled
	_apply_compact_mode()


func _apply_compact_mode() -> void:
	add_theme_constant_override("separation", 3 if compact_mode else 4)
	if is_instance_valid(_view):
		_view.custom_minimum_size = minimum_view_size
	if is_instance_valid(_tools) and _tools is HFlowContainer:
		_tools.add_theme_constant_override("h_separation", 4 if compact_mode else 6)
		_tools.add_theme_constant_override("v_separation", 2 if compact_mode else 4)
	if is_instance_valid(_play_button):
		_play_button.theme_type_variation = "ToolbarButton"
	if is_instance_valid(_focus_button):
		_focus_button.theme_type_variation = "ToolbarButton"
		_focus_button.custom_minimum_size.y = 22 if compact_mode else 0
		if compact_mode:
			_focus_button.add_theme_font_size_override("font_size", 11)
		else:
			_focus_button.remove_theme_font_size_override("font_size")
	if is_instance_valid(_reset_button):
		_reset_button.text = "重置" if compact_mode else "重置视角"
		_reset_button.theme_type_variation = "ToolbarButton"
		_reset_button.custom_minimum_size.y = 22 if compact_mode else 0
		if compact_mode:
			_reset_button.add_theme_font_size_override("font_size", 11)
		else:
			_reset_button.remove_theme_font_size_override("font_size")
	if is_instance_valid(_help):
		_help.custom_minimum_size = Vector2(20, 22) if compact_mode else Vector2(24, 0)
		if compact_mode:
			_help.theme_type_variation = "TimelineMutedLabel"
			_help.add_theme_font_size_override("font_size", 11)
		else:
			_help.theme_type_variation = ""
			_help.remove_theme_font_size_override("font_size")


func _ensure_compact_tools() -> void:
	if is_instance_valid(_help) or not is_instance_valid(_label): return
	var tools := _tools if is_instance_valid(_tools) else find_child("PreviewTools", true, false)
	if tools == null: return
	_help = Label.new()
	_help.text = "?"
	_help.custom_minimum_size.x = 24
	_help.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_help.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_help.mouse_filter = Control.MOUSE_FILTER_STOP
	tools.add_child(_help)
	# Upgrade existing previews after hot reload without rebuilding the camera.
	for child in get_children():
		if child is Label and child != _label and child.text == CAMERA_HELP: child.hide()
	var normal_status := "%s    帧 %.1f / %s" % [clip.display_name, frame, clip.total_frames] if clip != null else EMPTY_STATUS
	_set_status(_label.text, _label.text != EMPTY_STATUS and _label.text != normal_status and not _label.text.is_empty())


func _set_status(message: String, is_error: bool = false) -> void:
	_label.text = message
	_label.visible = is_error
	if is_instance_valid(_help): _help.tooltip_text = message + "\n\n" + CAMERA_HELP


func ensure_rig_for_clip(_value: Resource) -> bool:
	_ensure_scene()
	if entity_profile == null or entity_profile.visual_profile == null:
		_view.release_controls()
		if is_instance_valid(rig):
			_world.remove_child(rig)
			rig.queue_free()
		rig = null
		_rig_kind = ""
		return false
	var kind := "profile_%s" % entity_profile.get_instance_id()
	if _rig_kind == kind and is_instance_valid(rig): return true
	_view.release_controls()
	if is_instance_valid(rig):
		_world.remove_child(rig)
		rig.queue_free()
	rig = null
	_rig_kind = ""
	rig = ProfileRig.new()
	rig.profile = entity_profile.visual_profile
	rig.rotation.y = entity_profile.visual_profile.visual_rotation_y
	_world.add_child(rig)
	var built: bool = rig.build()
	if built:
		_rig_kind = kind
		_focus_pending = true
		call_deferred("_initial_focus")
	return built


func set_entity_profile(profile: Resource) -> void:
	if entity_profile == profile: return
	entity_profile = profile
	_binding.clear()
	_rig_kind = ""


func invalidate_animation_context() -> void:
	_binding.clear()
	_rig_kind = ""


func _initial_focus() -> void:
	if not _focus_pending: return
	_focus_pending = false
	focus_character(true)


func focus_character(reset_direction: bool = false) -> void:
	if not is_instance_valid(rig) or not is_instance_valid(_stage): return
	rig.update_visuals()
	if _stage.measure(rig): _view.frame_bounds(_stage.content_bounds, reset_direction)


func set_clip(value: Resource, space: Resource = null, parameters: Dictionary = {}) -> void:
	_ensure_scene()
	blend_space = space
	preview_parameters = parameters.duplicate()
	# Pose sampling never executes interval/event behaviors. Keep their errors
	# visible while allowing the author to inspect animation during a repair.
	_configuration_errors = value.validate() if value != null else PackedStringArray()
	var binding: Array = [value, Signature.signature(space) if space != null else ""]
	if value != null: binding.append_array([value.animation_name, value.root_motion_track, value.total_frames, value.frames_per_second])
	if clip == value and binding == _binding:
		if clip != null:
			var timing_errors: PackedStringArray = clip.validate_timing()
			if not timing_errors.is_empty():
				playing = false
				_set_status("; ".join(timing_errors), true)
			else:
				seek(minf(frame, clip.total_frames))
		return
	var same_clip := clip == value
	var previous_frame := frame if same_clip else 0.0
	_binding = binding
	clip = value
	_time = 0.0
	frame = 0.0
	playing = false
	if is_instance_valid(rig) and is_instance_valid(rig.adapter): rig.adapter.hold()
	if clip == null:
		_view.release_controls()
		_set_status(EMPTY_STATUS)
		return
	if not ensure_rig_for_clip(clip):
		var missing_profile := entity_profile == null or entity_profile.visual_profile == null
		_set_status("请配置对象的动画表现；可继续编辑逻辑时间轴。" if missing_profile else "动画预览骨架初始化失败", true)
		clip = null
		return
	var errors: PackedStringArray = clip.validate_timing()
	errors.append_array(rig.adapter.validate_clip(clip, blend_space))
	if not errors.is_empty():
		_set_status("; ".join(errors), true)
		clip = null
		return
	if not rig.adapter.begin_action(clip, blend_space, preview_parameters, {}, false):
		_set_status(rig.adapter.last_error, true)
		clip = null
		return
	seek(previous_frame)
	if _focus_pending: _initial_focus()


func seek(value: float) -> void:
	if clip == null or not is_instance_valid(rig): return
	frame = clampf(value, 0.0, clip.total_frames)
	_time = frame / clip.frames_per_second
	if not rig.adapter.sample(frame, _time, preview_parameters):
		_set_status(rig.adapter.last_error, true)
		playing = false
		return
	rig.update_visuals()
	var status := "%s    帧 %.1f / %s" % [clip.display_name, frame, clip.total_frames]
	if not _configuration_errors.is_empty():
		status += "\n动作配置需要修复（仅预览动画）：" + "; ".join(_configuration_errors)
	_set_status(status, not _configuration_errors.is_empty())
	frame_changed.emit(frame)


func set_preview_parameters(parameters: Dictionary) -> void:
	preview_parameters = parameters.duplicate()
	seek(frame)


func release_camera() -> void:
	if is_instance_valid(_view): _view.release_controls()


func bound_animation_seconds() -> float:
	if clip == null or not is_instance_valid(rig) or not is_instance_valid(rig.player): return 0.0
	var animation_name: StringName = clip.animation_name
	if blend_space != null and not blend_space.points.is_empty() and blend_space.points[0] != null:
		animation_name = blend_space.points[0].animation_name
	if not rig.player.has_animation(animation_name): return 0.0
	return rig.player.get_animation(animation_name).length


func _process(delta: float) -> void:
	var rebuilt := _ensure_scene()
	if rebuilt and clip != null: set_clip(clip, blend_space, preview_parameters)
	if not is_visible_in_tree():
		release_camera()
		return
	if not playing or clip == null or not is_instance_valid(rig): return
	if not is_finite(clip.speed) or clip.speed < 0.0:
		playing = false
		return
	if clip.speed == 0.0:
		return
	_time += delta * clip.speed
	var duration: float = clip.duration_seconds()
	if clip.looping:
		var time := fposmod(_time, duration)
		seek(time * clip.frames_per_second)
	elif _time >= duration:
		seek(clip.total_frames)
		playing = false
	else:
		seek(_time * clip.frames_per_second)
