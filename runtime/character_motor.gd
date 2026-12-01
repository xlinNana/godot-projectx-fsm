class_name PXCharacterMotor
extends Node
## Accumulates timeline movement policies before moving one physical actor once.

const Policy = preload("res://addons/projectx_fsm/resources/behaviors/movement_policy.gd")
const SystemState = preload("res://addons/projectx_fsm/resources/behaviors/system_state.gd")
const INITIAL_GROUND_PROBE_DISTANCE := 0.05

class ActivePolicy:
	var policy: Policy
	var forward: Vector3

@export var body: CharacterBody3D

var _context: PXFsmContext
var _input_world := Vector3.ZERO
var _heading := Basis.IDENTITY
var _motion := Vector3.ZERO
var _gravity_velocity := 0.0
var _step_action_seconds := 0.0
var _step_ignore_gravity_seconds := 0.0
var _has_moved := false
var _next_token := 0
var _active_token := 0
var _policies: Dictionary[int, ActivePolicy] = {}


func begin_step(direction: Vector2, heading: Basis, context: PXFsmContext) -> void:
	_context = context
	_input_world = heading * Vector3(direction.x, 0.0, direction.y)
	_heading = heading
	_motion = Vector3.ZERO
	_step_action_seconds = 0.0
	_step_ignore_gravity_seconds = 0.0


func record_step_timing(action_seconds: float, ignore_gravity: bool) -> void:
	if action_seconds <= 0.0:
		return
	_step_action_seconds += action_seconds
	if ignore_gravity:
		_step_ignore_gravity_seconds += action_seconds


func has_active_policy() -> bool:
	return _active_token != 0


func is_policy_ignoring_gravity() -> bool:
	if _active_token == 0 or not _policies.has(_active_token):
		return false
	var policy := _policies[_active_token].policy
	return policy.mode == Policy.Mode.ROOT_MOTION and policy.root_motion_vertical


func finish_step(delta: float) -> void:
	if delta <= 0.0: return
	var step_velocity := _motion / delta
	var velocity := body.velocity
	velocity.x = step_velocity.x
	velocity.z = step_velocity.z
	var gravity_ratio := _step_gravity_ratio()
	if gravity_ratio <= 0.0001:
		_gravity_velocity = 0.0
		velocity.y = step_velocity.y
	else:
		_gravity_velocity += body.get_gravity().y * delta * gravity_ratio
		velocity.y = _gravity_velocity + step_velocity.y
	body.velocity = velocity
	body.move_and_slide()
	if body.is_on_floor() and _gravity_velocity < 0.0:
		_gravity_velocity = 0.0
	elif body.is_on_ceiling() and _gravity_velocity > 0.0:
		_gravity_velocity = 0.0
	_has_moved = true


func _step_gravity_ratio() -> float:
	if _step_action_seconds > 0.0:
		return clampf(1.0 - _step_ignore_gravity_seconds / _step_action_seconds, 0.0, 1.0)
	if _context != null and _context.has_state(SystemState.State.IGNORE_GRAVITY):
		return 0.0
	return 1.0


func reset_ground_state() -> void:
	_has_moved = false
	_gravity_velocity = 0.0


func is_on_ground() -> bool:
	if not is_instance_valid(body):
		return false
	if body.motion_mode != CharacterBody3D.MOTION_MODE_GROUNDED:
		return false
	if _has_moved:
		return body.is_on_floor()
	return _probe_standable_ground()


func _probe_standable_ground() -> bool:
	if not is_instance_valid(body) or not body.is_inside_tree():
		return false
	var up := body.up_direction
	up = Vector3.UP if up.is_zero_approx() else up.normalized()
	if body.velocity.dot(up) > 0.001:
		return false
	var probe_distance := maxf(body.safe_margin * 2.0, INITIAL_GROUND_PROBE_DISTANCE)
	var collision := KinematicCollision3D.new()
	if not body.test_move(body.global_transform, -up * probe_distance, collision, body.safe_margin, false, 4):
		return false
	for i in range(collision.get_collision_count()):
		var normal := collision.get_normal(i)
		if not normal.is_zero_approx() and normal.angle_to(up) <= body.floor_max_angle + 0.001:
			return true
	return false


func get_ground_distance(max_distance: float = 100.0) -> float:
	if not is_instance_valid(body):
		return NAN
	if body.motion_mode != CharacterBody3D.MOTION_MODE_GROUNDED:
		return INF
	if is_on_ground():
		return 0.0
	if not body.is_inside_tree():
		return NAN
	var limit := maxf(max_distance, INITIAL_GROUND_PROBE_DISTANCE)
	var up := body.up_direction
	up = Vector3.UP if up.is_zero_approx() else up.normalized()
	var collision := KinematicCollision3D.new()
	if not body.test_move(body.global_transform, -up * limit, collision, body.safe_margin, false, 4):
		return INF
	for i in range(collision.get_collision_count()):
		var normal := collision.get_normal(i)
		if not normal.is_zero_approx() and normal.angle_to(up) <= body.floor_max_angle + 0.001:
			return maxf(0.0, (-collision.get_travel()).dot(up))
	return _raycast_standable_ground_distance(up, limit)


func _raycast_standable_ground_distance(up: Vector3, max_distance: float) -> float:
	var world := body.get_world_3d()
	if world == null:
		return INF
	var space_state := world.direct_space_state
	if space_state == null:
		return INF
	var foot := _foot_origin(up)
	var origin := foot + up * 0.1
	var end_point := foot - up * max_distance
	var exclude: Array[RID] = [body.get_rid()]
	for _step in range(8):
		if (origin - end_point).dot(up) <= 0.001:
			break
		var query := PhysicsRayQueryParameters3D.create(origin, end_point, body.collision_mask, exclude)
		query.collide_with_areas = false
		query.collide_with_bodies = true
		query.hit_from_inside = false
		var hit := space_state.intersect_ray(query)
		if hit.is_empty():
			return INF
		var normal: Vector3 = hit.get("normal", Vector3.ZERO)
		var hit_pos: Vector3 = hit.get("position", end_point)
		if not normal.is_zero_approx() and normal.angle_to(up) <= body.floor_max_angle + 0.001:
			return maxf(0.0, (foot - hit_pos).dot(up))
		if (origin - hit_pos).dot(up) < 0.01:
			var hit_rid: Variant = hit.get("rid")
			if hit_rid is RID and (hit_rid as RID).is_valid():
				exclude.append(hit_rid)
		origin = hit_pos - up * 0.02
	return INF


func _foot_origin(up: Vector3) -> Vector3:
	var lowest := 0.0
	var found := false
	for child in body.get_children():
		if not (child is CollisionShape3D):
			continue
		var col := child as CollisionShape3D
		if col.disabled or col.shape == null:
			continue
		var half_height := _shape_half_extent_along_up(col.shape)
		var bottom_along_up := (body.global_basis * col.position).dot(up) - half_height
		if not found or bottom_along_up < lowest:
			lowest = bottom_along_up
			found = true
	return body.global_position + up * (lowest if found else 0.0)


static func _shape_half_extent_along_up(shape: Shape3D) -> float:
	if shape is CapsuleShape3D:
		return (shape as CapsuleShape3D).height * 0.5
	if shape is CylinderShape3D:
		return (shape as CylinderShape3D).height * 0.5
	if shape is BoxShape3D:
		return (shape as BoxShape3D).size.y * 0.5
	if shape is SphereShape3D:
		return (shape as SphereShape3D).radius
	return 0.0


func acquire_policy(policy: Policy) -> int:
	_next_token += 1
	var activation := ActivePolicy.new()
	activation.policy = policy
	activation.forward = -body.global_basis.z.normalized()
	_policies[_next_token] = activation
	if _active_token == 0 or _outranks(_next_token, _active_token):
		_active_token = _next_token
	return _next_token


func release_policy(token: int) -> void:
	_policies.erase(token)
	if token != _active_token:
		return
	_active_token = 0
	for remaining in _policies:
		if _active_token == 0 or _outranks(remaining, _active_token):
			_active_token = remaining


func _outranks(candidate: int, incumbent: int) -> bool:
	var priority := _policies[candidate].policy.priority
	var current_priority := _policies[incumbent].policy.priority
	return priority > current_priority or (priority == current_priority and candidate > incumbent)


func integrate_event_motion(token: int, action_seconds: float) -> void:
	if token != _active_token:
		return
	var activation := _policies[token]
	var policy := activation.policy
	_apply_facing(policy)
	match policy.mode:
		Policy.Mode.INPUT:
			if _context == null or not _context.has_state(SystemState.State.DISABLE_MOVEMENT_INPUT):
				_motion += _input_world * policy.speed * policy.speed_multiplier * action_seconds
		Policy.Mode.FORCED:
			_motion += activation.forward * policy.forced_speed * action_seconds


func apply_default_facing() -> void:
	if not is_instance_valid(body):
		return
	if not _input_world.is_zero_approx() and (_context == null or not _context.has_state(SystemState.State.DISABLE_ROTATION_INPUT)):
		body.global_basis = _heading


func integrate_default_root_motion(motion_delta: Transform3D) -> void:
	if _context != null and _context.has_state(SystemState.State.IGNORE_ROOT_MOTION):
		return
	_apply_root_motion(motion_delta, 1.0, true, true)


func integrate_root_motion(token: int, motion_delta: Transform3D, _action_seconds: float = 0.0) -> void:
	if token != _active_token:
		return
	var policy := _policies[token].policy
	_apply_facing(policy)
	if _context != null and _context.has_state(SystemState.State.IGNORE_ROOT_MOTION):
		return
	_apply_root_motion(motion_delta, policy.root_motion_scale, policy.root_motion_vertical, policy.root_motion_rotation)


func _apply_root_motion(motion_delta: Transform3D, scale: float, include_vertical: bool, include_rotation: bool) -> void:
	if not is_instance_valid(body):
		return
	var skel := _animation_skeleton()
	var local_translation := motion_delta.origin * scale
	if skel != null:
		local_translation *= skel.motion_scale
	var world_translation: Vector3
	if skel != null and skel.is_inside_tree():
		world_translation = skel.global_basis * local_translation
	else:
		world_translation = body.global_basis * local_translation
	if not include_vertical:
		world_translation.y = 0.0
	_motion += world_translation
	if include_rotation:
		var yaw := _extract_root_motion_yaw(motion_delta.basis, skel)
		if absf(yaw) > 0.000001:
			body.global_basis = Basis(Vector3.UP, yaw) * body.global_basis


func _animation_skeleton() -> Skeleton3D:
	if _context == null:
		return null
	var adapter: Variant = _context.capabilities.get(&"animation")
	if adapter is Object and is_instance_valid(adapter):
		var skel: Variant = adapter.get("skeleton")
		if skel is Skeleton3D and is_instance_valid(skel):
			return skel as Skeleton3D
	return null


func _extract_root_motion_yaw(delta_basis: Basis, skel: Skeleton3D) -> float:
	var local_basis := delta_basis.orthonormalized()
	if skel != null and skel.is_inside_tree():
		var skel_to_body := body.global_basis.orthonormalized().inverse() * skel.global_basis.orthonormalized()
		local_basis = skel_to_body * local_basis * skel_to_body.inverse()
	var forward := local_basis * Vector3.FORWARD
	forward.y = 0.0
	if forward.length_squared() < 0.000001:
		return 0.0
	return atan2(-forward.x, -forward.z)


func _apply_facing(policy: Policy) -> void:
	if policy.allow_turning:
		apply_default_facing()
