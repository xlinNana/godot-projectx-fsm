@tool
class_name PXSkeletonAnimationAdapter
extends Node
## Skeleton-only, side-effect-free sampling. The action clock owns time.
## Each transition fades from the visible pose, including interrupted blends.

const Clip = preload("res://addons/projectx_fsm/resources/action_clip.gd")
const BlendSpace = preload("res://addons/projectx_fsm/resources/blend_space_2d.gd")
const BlendRule = preload("res://addons/projectx_fsm/resources/animation_blend_rule.gd")
const BlendConfig = preload("res://addons/projectx_fsm/resources/animation_blend_config.gd")
const BlendResolver = preload("res://addons/projectx_fsm/resources/animation_blend_resolver.gd")

signal direct_animation_finished(animation_name: StringName)

var animation_player: AnimationPlayer
var skeleton: Skeleton3D
var tree: AnimationTree
var blend_config: BlendConfig
var current_blend_key: StringName = &""
var last_resolved_blend: Dictionary = {}
var blend_weight: float = 1.0
var blend_duration: float = 0.0
var last_error: String = ""
var _target: Clip
var _curve: int = BlendRule.BlendCurve.SMOOTH
var _custom_curve: Curve = null
var _library: AnimationLibrary
var _library_name: StringName
var _source_node: AnimationNodeAnimation
var _target_node: AnimationNodeAnimation
var _previous_active: bool
var _blend_space: BlendSpace
var _effective_root_motion_track: NodePath = NodePath()
var _direct_active: bool = false
var _direct_holding: bool = false
var _direct_animation: StringName = &""
var _direct_looping: bool = false
var _direct_speed: float = 1.0
var _direct_elapsed: float = 0.0
var _direct_frame: float = 0.0
var _direct_duration: float = 0.0
var _direct_clip: Clip = null


func _enter_tree() -> void:
	# A detached rig keeps its controller and mixer. Restore the library removed
	# during exit before the owning character starts that same rig again.
	if is_instance_valid(animation_player) and _library != null:
		animation_player.active = false
		if not animation_player.has_animation_library(_library_name):
			animation_player.add_animation_library(_library_name, _library)


func setup(source_player: AnimationPlayer, target_skeleton: Skeleton3D) -> bool:
	if tree != null or source_player == null or target_skeleton == null:
		last_error = "Adapter needs one AnimationPlayer and one Skeleton3D"
		return false
	if not is_inside_tree() or not source_player.is_inside_tree() or not target_skeleton.is_inside_tree():
		last_error = "Add adapter and rig to the scene tree before setup"
		return false
	animation_player = source_player
	skeleton = target_skeleton
	_previous_active = animation_player.active
	animation_player.stop()
	animation_player.active = false
	_library_name = StringName("_px_pose_%s" % get_instance_id())
	_library = AnimationLibrary.new()
	_library.add_animation(&"snapshot", _capture_pose())
	animation_player.add_animation_library(_library_name, _library)
	var graph := AnimationNodeBlendTree.new()
	_source_node = AnimationNodeAnimation.new()
	_source_node.animation = StringName(String(_library_name) + "/snapshot")
	_target_node = AnimationNodeAnimation.new()
	_target_node.animation = _source_node.animation
	graph.add_node(&"source", _source_node)
	graph.add_node(&"target", _target_node)
	graph.add_node(&"seek", AnimationNodeTimeSeek.new())
	graph.add_node(&"blend", AnimationNodeBlend2.new())
	graph.connect_node(&"seek", 0, &"target")
	graph.connect_node(&"blend", 0, &"source")
	graph.connect_node(&"blend", 1, &"seek")
	graph.connect_node(&"output", 0, &"blend")
	tree = AnimationTree.new()
	tree.name = "ActionPoseMixer"
	tree.tree_root = graph
	add_child(tree)
	tree.anim_player = tree.get_path_to(animation_player)
	tree.root_node = tree.get_path_to(animation_player.get_node(animation_player.root_node))
	tree.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	tree.active = false
	return true


func validate_definition(definition: Resource) -> PackedStringArray:
	var errors := PackedStringArray()
	if tree == null:
		errors.append("Animation adapter is not configured")
		return errors
	for state in definition.states:
		if state.action != null:
			errors.append_array(validate_clip(state.action, state.blend_space))
	return errors


func validate_clip(clip: Clip, blend_space: BlendSpace = null) -> PackedStringArray:
	if tree == null: return PackedStringArray(["Animation adapter is not configured"])
	if blend_space != null:
		var errors := blend_space.validate()
		for point in blend_space.points:
			if point != null:
				errors.append_array(_validate_animation(point.animation_name))
		if not clip.root_motion_track.is_empty():
			errors.append("2D blend states require in-place animation")
		return errors
	# A timeline may drive only gameplay capabilities. An omitted animation
	# keeps the visible pose; an explicitly named but missing clip is an error.
	if clip.animation_name.is_empty():
		return PackedStringArray() if clip.root_motion_track.is_empty() else PackedStringArray(["Root Motion requires an animation binding"])
	var errors := _validate_animation(clip.animation_name)
	if not errors.is_empty() or clip.root_motion_track.is_empty():
		return errors
	var animation := animation_player.get_animation(clip.animation_name)
	var animation_root := animation_player.get_node(animation_player.root_node)
	var path := clip.root_motion_track
	var node := animation_root.get_node_or_null(NodePath(path.get_concatenated_names()))
	if node != skeleton or path.get_subname_count() != 1 or skeleton.find_bone(path.get_subname(0)) < 0:
		errors.append("Invalid root motion bone: %s" % path)
	elif skeleton.get_bone_parent(skeleton.find_bone(path.get_subname(0))) >= 0:
		errors.append("Root motion requires a parentless root bone: %s" % path)
	elif animation.find_track(path, Animation.TYPE_POSITION_3D) < 0 and animation.find_track(path, Animation.TYPE_ROTATION_3D) < 0:
		errors.append("Missing root motion track: %s" % path)
	return errors


func _validate_animation(animation_name: StringName) -> PackedStringArray:
	var errors := PackedStringArray()
	if tree == null or animation_name.is_empty() or not animation_player.has_animation(animation_name):
		errors.append("Missing animation: %s" % animation_name)
		return errors
	var animation := animation_player.get_animation(animation_name)
	var animation_root := animation_player.get_node(animation_player.root_node)
	for index in range(animation.get_track_count()):
		if not animation.track_is_enabled(index):
			continue
		var type := animation.track_get_type(index)
		var path := animation.track_get_path(index)
		var target := animation_root.get_node_or_null(NodePath(path.get_concatenated_names()))
		if type not in [Animation.TYPE_POSITION_3D, Animation.TYPE_ROTATION_3D, Animation.TYPE_SCALE_3D]:
			errors.append("Only skeletal transform tracks are supported: %s" % path)
		elif target != skeleton or path.get_subname_count() != 1 or skeleton.find_bone(path.get_subname(0)) < 0:
			errors.append("Unresolved skeleton track: %s" % path)
	return errors


func set_blend_config(config: BlendConfig) -> void:
	blend_config = config


func get_blend_config() -> BlendConfig:
	return blend_config


func resolve_blend(to_key: StringName, blend_override: Dictionary = {}, use_blend: bool = true) -> Dictionary:
	if not use_blend:
		return {
			"blend_seconds": 0.0,
			"blend_curve": BlendRule.BlendCurve.SMOOTH,
			"custom_curve": null,
			"source": &"none",
			"matched_from": &"",
			"matched_to": &"",
			"source_label": "无融合",
		}
	return BlendResolver.resolve(current_blend_key, to_key, blend_config, blend_override)


func begin_action(
	clip: Clip,
	blend_space: BlendSpace = null,
	parameters: Dictionary = {},
	blend_override: Dictionary = {},
	use_blend: bool = true
) -> bool:
	if clip == null:
		last_error = "Action clip is required"
		return false
	var errors := validate_clip(clip, blend_space)
	errors.append_array(clip.validate_timing())
	if not errors.is_empty():
		last_error = "; ".join(errors)
		return false
	if blend_space != null and blend_space.read_position(parameters) == null:
		last_error = blend_space.last_error
		return false
	_clear_direct_state()
	if blend_space == null and clip.animation_name.is_empty():
		hold()
		last_error = ""
		blend_weight = 1.0
		blend_duration = 0.0
		_curve = BlendRule.BlendCurve.SMOOTH
		_custom_curve = null
		last_resolved_blend = resolve_blend(&"", {}, false)
		return true
	var to_key := BlendResolver.key_for_action(clip, blend_space)
	var resolved := resolve_blend(to_key, blend_override, use_blend)
	var resolved_seconds := float(resolved.get("blend_seconds", 0.0))
	var resolved_curve := int(resolved.get("blend_curve", BlendRule.BlendCurve.SMOOTH))
	var resolved_custom: Curve = resolved.get("custom_curve", null) as Curve
	# Capture before replacing the source, so an interrupted fade cannot snap.
	var pose := _capture_pose()
	tree.active = false
	_library.remove_animation(&"snapshot")
	_library.add_animation(&"snapshot", pose)
	_target = clip
	_blend_space = blend_space
	last_error = ""
	_effective_root_motion_track = _resolve_root_motion_track(clip, blend_space)
	if not _effective_root_motion_track.is_empty():
		var root_bone := skeleton.find_bone(_effective_root_motion_track.get_subname(0))
		if root_bone >= 0:
			skeleton.reset_bone_pose(root_bone)
	tree.root_motion_track = _effective_root_motion_track
	var graph := tree.tree_root as AnimationNodeBlendTree
	graph.disconnect_node(&"seek", 0)
	if graph.has_node(&"blend_space"):
		graph.remove_node(&"blend_space")
	if blend_space == null:
		_target_node.animation = clip.animation_name
		graph.connect_node(&"seek", 0, &"target")
	else:
		graph.add_node(&"blend_space", _build_blend_space(blend_space))
		graph.connect_node(&"seek", 0, &"blend_space")
	blend_duration = clampf(resolved_seconds, 0.0, clip.duration_seconds())
	_curve = resolved_curve
	_custom_curve = resolved_custom
	last_resolved_blend = resolved.duplicate()
	current_blend_key = to_key
	tree.active = true
	return sample(0.0, 0.0, parameters)


func play_animation(
	animation_name: StringName,
	looping: bool = false,
	speed: float = 1.0,
	blend_override: Dictionary = {}
) -> bool:
	if tree == null or animation_player == null:
		last_error = "Animation adapter is not configured"
		return false
	if animation_name.is_empty() or not animation_player.has_animation(animation_name):
		last_error = "Missing animation: %s" % animation_name
		return false
	if not is_finite(speed) or speed <= 0.0:
		last_error = "Animation speed must be finite and positive"
		return false
	var errors := _validate_animation(animation_name)
	if not errors.is_empty():
		last_error = "; ".join(errors)
		return false
	var anim := animation_player.get_animation(animation_name)
	var fps := Clip.default_frames_per_second()
	var clip := Clip.new()
	clip.id = StringName("_direct_" + String(animation_name))
	clip.animation_name = animation_name
	clip.frames_per_second = fps
	clip.total_frames = maxi(1, int(round(maxf(anim.length, 1.0 / fps) * fps)))
	clip.looping = looping
	clip.speed = speed
	if not begin_action(clip, null, {}, blend_override, true):
		return false
	_direct_active = true
	_direct_holding = false
	_direct_animation = animation_name
	_direct_looping = looping
	_direct_speed = speed
	_direct_elapsed = 0.0
	_direct_frame = 0.0
	_direct_duration = anim.length
	_direct_clip = clip
	return true


func external_speed_scale() -> float:
	if is_instance_valid(animation_player):
		return float(animation_player.speed_scale)
	return 1.0


func step_direct(delta: float, external_scale: float = 1.0) -> bool:
	if not _direct_active or _direct_clip == null:
		return false
	var player_scale := external_speed_scale()
	if not is_finite(delta) or delta < 0.0 or not is_finite(external_scale) or external_scale < 0.0 or not is_finite(player_scale) or player_scale < 0.0:
		last_error = "Direct animation delta and speed must be finite and nonnegative"
		return false
	var effective_speed := _direct_speed * external_scale * player_scale
	if not is_finite(effective_speed) or effective_speed < 0.0:
		last_error = "Direct animation speed must be finite and nonnegative"
		return false
	if effective_speed == 0.0:
		return false
	var total := float(maxi(1, _direct_clip.total_frames))
	if _direct_holding:
		_direct_elapsed += delta * effective_speed
		sample(total, _direct_elapsed, {})
		return false
	_direct_elapsed += delta * effective_speed
	_direct_frame += delta * _direct_clip.frames_per_second * effective_speed
	if _direct_looping:
		_direct_frame = fposmod(_direct_frame, total)
		sample(_direct_frame, _direct_elapsed, {})
		return false
	if _direct_frame >= total:
		_direct_frame = total
		sample(total, _direct_elapsed, {})
		_direct_holding = true
		direct_animation_finished.emit(_direct_animation)
		return true
	sample(_direct_frame, _direct_elapsed, {})
	return false


func stop_direct_animation() -> void:
	_clear_direct_state()


func is_direct_playing() -> bool:
	return _direct_active


func is_direct_holding() -> bool:
	return _direct_active and _direct_holding


func direct_animation_name() -> StringName:
	return _direct_animation if _direct_active else &""


func _clear_direct_state() -> void:
	_direct_active = false
	_direct_holding = false
	_direct_animation = &""
	_direct_looping = false
	_direct_speed = 1.0
	_direct_elapsed = 0.0
	_direct_frame = 0.0
	_direct_duration = 0.0
	_direct_clip = null


func has_root_motion() -> bool:
	return _target != null and not _effective_root_motion_track.is_empty()


func _resolve_root_motion_track(clip: Clip, blend_space: BlendSpace = null) -> NodePath:
	if clip == null or blend_space != null or clip.animation_name.is_empty():
		return NodePath()
	if not clip.root_motion_track.is_empty():
		return clip.root_motion_track
	if animation_player == null or skeleton == null or not animation_player.has_animation(clip.animation_name):
		return NodePath()
	return _default_root_motion_track(animation_player.get_animation(clip.animation_name))


func _default_root_motion_track(animation: Animation) -> NodePath:
	if animation == null or skeleton == null or animation_player == null:
		return NodePath()
	var root_bone := _find_default_root_bone()
	if root_bone < 0:
		return NodePath()
	var animation_root := animation_player.get_node(animation_player.root_node)
	var candidate := NodePath(str(animation_root.get_path_to(skeleton)) + ":" + skeleton.get_bone_name(root_bone))
	if animation.find_track(candidate, Animation.TYPE_POSITION_3D) >= 0 or animation.find_track(candidate, Animation.TYPE_ROTATION_3D) >= 0:
		return candidate
	return NodePath()


func _find_default_root_bone() -> int:
	var fallback := -1
	for index in range(skeleton.get_bone_count()):
		if skeleton.get_bone_parent(index) >= 0:
			continue
		var bone_name := skeleton.get_bone_name(index)
		if bone_name == "Root":
			return index
		if fallback < 0 and bone_name.to_lower() == "root":
			fallback = index
	return fallback


func _build_blend_space(definition: BlendSpace) -> AnimationNodeBlendSpace2D:
	var space := AnimationNodeBlendSpace2D.new()
	space.auto_triangles = false
	space.min_space = definition.min_position
	space.max_space = definition.max_position
	var positions := PackedVector2Array()
	for index in definition.points.size():
		var point := definition.points[index]
		var node := AnimationNodeAnimation.new()
		node.animation = point.animation_name
		# The action phase controls every sample, including sources of different lengths.
		node.use_custom_timeline = true
		node.timeline_length = 1.0
		node.stretch_time_scale = true
		space.add_blend_point(node, point.position, -1, StringName("sample_%s" % index))
		positions.append(point.position)
	var triangles := Geometry2D.triangulate_delaunay(positions)
	for index in range(0, triangles.size(), 3):
		space.add_triangle(triangles[index], triangles[index + 1], triangles[index + 2])
	return space


func root_motion_delta(from_action_seconds: float, to_action_seconds: float) -> Transform3D:
	# ActionPlayer calls this once per processed interval segment, splitting
	# loops and cancellation boundaries. Visual scrubbing never consumes motion.
	if _target == null:
		last_error = "Root Motion requires an active action"
		return Transform3D.IDENTITY
	if _effective_root_motion_track.is_empty():
		last_error = ""
		return Transform3D.IDENTITY
	if not animation_player.has_animation(_target.animation_name):
		last_error = "Animation binding lost: %s" % _target.animation_name
		return Transform3D.IDENTITY
	last_error = ""
	var animation := animation_player.get_animation(_target.animation_name)
	var ratio := animation.length / _target.duration_seconds()
	var a := _root_pose(animation, clampf(from_action_seconds * ratio, 0, animation.length))
	var b := _root_pose(animation, clampf(to_action_seconds * ratio, 0, animation.length))
	return a.affine_inverse() * b


func _root_pose(animation: Animation, time: float) -> Transform3D:
	var position := Vector3.ZERO
	var rotation := Quaternion.IDENTITY
	var track := animation.find_track(_effective_root_motion_track, Animation.TYPE_POSITION_3D)
	if track >= 0 and animation.track_get_key_count(track) > 0:
		position = animation.position_track_interpolate(track, time)
		if time >= animation.length - 0.00000001: position = animation.track_get_key_value(track, animation.track_get_key_count(track) - 1)
	track = animation.find_track(_effective_root_motion_track, Animation.TYPE_ROTATION_3D)
	if track >= 0 and animation.track_get_key_count(track) > 0:
		rotation = animation.rotation_track_interpolate(track, time)
		if time >= animation.length - 0.00000001: rotation = animation.track_get_key_value(track, animation.track_get_key_count(track) - 1)
		var initial: Quaternion = animation.rotation_track_interpolate(track, 0.0)
		rotation = rotation * initial.inverse()
	return Transform3D(Basis(rotation.normalized()), position)


func sample(frame: float, elapsed_seconds: float, parameters: Dictionary = {}) -> bool:
	if _target == null or tree == null:
		return true
	if not is_finite(frame) or not is_finite(elapsed_seconds):
		last_error = "Animation sample time must be finite"
		return false
	var time := clampf(frame / _target.total_frames, 0.0, 1.0)
	if _blend_space != null:
		var position: Variant = _blend_space.read_position(parameters)
		if position == null:
			last_error = _blend_space.last_error
			return false
		for point in _blend_space.points:
			if point == null:
				last_error = "Blend sample point is missing"
				return false
			if not animation_player.has_animation(point.animation_name):
				last_error = "Blend animation binding lost: %s" % point.animation_name
				return false
		tree.set("parameters/blend_space/blend_position", position)
	else:
		if not animation_player.has_animation(_target.animation_name):
			last_error = "Animation binding lost: %s" % _target.animation_name
			return false
		time *= animation_player.get_animation(_target.animation_name).length
	last_error = ""
	if blend_duration > 0.0:
		var raw_weight := clampf(elapsed_seconds / blend_duration, 0.0, 1.0)
		blend_weight = BlendRule.evaluate_curve(raw_weight, _curve, _custom_curve)
	else:
		blend_weight = 1.0
	tree.set("parameters/blend/blend_amount", blend_weight)
	tree.set("parameters/seek/seek_request", time)
	tree.advance(0.0)
	if is_instance_valid(skeleton):
		skeleton.force_update_all_bone_transforms()
	return true


func hold() -> void:
	_clear_direct_state()
	_target = null
	_blend_space = null
	_effective_root_motion_track = NodePath()
	if tree != null:
		tree.root_motion_track = NodePath()
		tree.active = false


func reset() -> void:
	hold()
	current_blend_key = &""
	last_resolved_blend = {}
	blend_weight = 1.0
	blend_duration = 0.0
	_curve = BlendRule.BlendCurve.SMOOTH
	_custom_curve = null


func _capture_pose() -> Animation:
	var animation := Animation.new()
	animation.length = 1.0 / 30.0
	var root_node := animation_player.get_node(animation_player.root_node)
	var skeleton_path := str(root_node.get_path_to(skeleton))
	for index in range(skeleton.get_bone_count()):
		var path := NodePath(skeleton_path + ":" + skeleton.get_bone_name(index))
		var position_track := animation.add_track(Animation.TYPE_POSITION_3D)
		animation.track_set_path(position_track, path)
		animation.position_track_insert_key(position_track, 0.0, skeleton.get_bone_pose_position(index))
		var rotation_track := animation.add_track(Animation.TYPE_ROTATION_3D)
		animation.track_set_path(rotation_track, path)
		animation.rotation_track_insert_key(rotation_track, 0.0, skeleton.get_bone_pose_rotation(index))
		var scale_track := animation.add_track(Animation.TYPE_SCALE_3D)
		animation.track_set_path(scale_track, path)
		animation.scale_track_insert_key(scale_track, 0.0, skeleton.get_bone_pose_scale(index))
	return animation


func _exit_tree() -> void:
	reset()
	if is_instance_valid(animation_player):
		animation_player.active = _previous_active
		if animation_player.has_animation_library(_library_name):
			animation_player.remove_animation_library(_library_name)
