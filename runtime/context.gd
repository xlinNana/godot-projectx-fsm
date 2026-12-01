class_name PXFsmContext
extends RefCounted
## One context belongs to exactly one FSM. Capabilities and parameters are per entity.

const SystemState = preload("res://addons/projectx_fsm/resources/behaviors/system_state.gd")
const MOVEMENT_INPUT_PARAMS: Array[StringName] = [&"move_x", &"move_y", &"move_speed"]

var parameters: Dictionary = {}
var capabilities: Dictionary = {}
var event_capacity: int = 256
var active_execution_id: int = 0
var cancel_requested: bool = false
var error_message: String = ""
var _events: Array[Dictionary] = []
var _tags: Dictionary = {}
var _system_states: Dictionary = {}
var _queued_inputs: Dictionary = {}
var _active_inputs: Dictionary = {}
var _last_queued_input: StringName = &""
var _last_active_input: StringName = &""
var _buffered_input: StringName = &""
var _in_input_tick: bool = false
var _raw_movement_params: Dictionary = {}
var _has_ground_override: bool = false
var _on_ground_override: bool = false
var _has_ground_distance_override: bool = false
var _ground_distance_override: float = NAN
var _has_action_playback: bool = false
var _action_playback_progress: float = NAN
var _action_playback_seconds: float = NAN
var _action_playback_looping: bool = false
var _sequence: int = 0
var _next_execution: int = 0
var _completed_execution_id: int = 0
var _owner_id: int = 0


func claim(owner: Object) -> bool:
	if _owner_id != 0 and _owner_id != owner.get_instance_id():
		return false
	_owner_id = owner.get_instance_id()
	return true


func release(owner: Object) -> void:
	if _owner_id == owner.get_instance_id():
		_owner_id = 0


func new_execution() -> int:
	_next_execution += 1
	active_execution_id = _next_execution
	cancel_requested = false
	return active_execution_id


func complete_action(execution_id: int) -> void:
	if execution_id == active_execution_id:
		_completed_execution_id = execution_id


func is_action_completed() -> bool:
	return active_execution_id != 0 and active_execution_id == _completed_execution_id


func set_action_playback(progress: float, elapsed_seconds: float, looping: bool = false) -> void:
	if not is_finite(progress) or not is_finite(elapsed_seconds):
		clear_action_playback()
		return
	_has_action_playback = true
	_action_playback_progress = clampf(progress, 0.0, 1.0)
	_action_playback_seconds = maxf(0.0, elapsed_seconds)
	_action_playback_looping = looping


func clear_action_playback() -> void:
	_has_action_playback = false
	_action_playback_progress = NAN
	_action_playback_seconds = NAN
	_action_playback_looping = false


func has_action_playback() -> bool:
	return _has_action_playback


func is_action_looping() -> bool:
	return _has_action_playback and _action_playback_looping


func get_action_playback_progress() -> float:
	return _action_playback_progress if _has_action_playback else NAN


func get_action_playback_seconds() -> float:
	return _action_playback_seconds if _has_action_playback else NAN


func send_event(name: StringName, payload: Dictionary = {}, execution_id: int = 0) -> bool:
	if execution_id != 0 and execution_id != active_execution_id:
		return false
	if name.is_empty():
		fail("Event name is required")
		return false
	if _events.size() >= maxi(1, event_capacity):
		fail("Event queue overflow")
		return false
	_sequence += 1
	_events.append({"name": name, "payload": payload.duplicate(true),
		"execution_id": execution_id, "sequence": _sequence, "sender": get_instance_id()})
	return true


func take_events() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for event in _events:
		if event.execution_id == 0 or event.execution_id == active_execution_id:
			result.append(event)
	_events.clear()
	return result


func reset_runtime() -> void:
	_events.clear()
	_tags.clear()
	_restore_movement_input_params()
	_system_states.clear()
	clear_inputs()
	clear_on_ground()
	clear_action_playback()
	_completed_execution_id = 0
	active_execution_id = 0
	cancel_requested = false
	error_message = ""


func set_parameter(key: StringName, value: Variant) -> void:
	if key in MOVEMENT_INPUT_PARAMS and has_state(SystemState.State.DISABLE_MOVEMENT_INPUT):
		_raw_movement_params[key] = value
		parameters[key] = _zeroed_movement_value(value)
		return
	_raw_movement_params.erase(key)
	parameters[key] = value


func get_effective_parameter(key: StringName) -> Variant:
	var value: Variant = parameters.get(key)
	if key in MOVEMENT_INPUT_PARAMS and has_state(SystemState.State.DISABLE_MOVEMENT_INPUT):
		return _zeroed_movement_value(value)
	return value


static func _zeroed_movement_value(value: Variant) -> Variant:
	if value is float:
		return 0.0
	if value is int:
		return 0
	return value


func _suppress_movement_input_params() -> void:
	for key in MOVEMENT_INPUT_PARAMS:
		if parameters.has(key):
			var current: Variant = parameters[key]
			_raw_movement_params[key] = current
			parameters[key] = _zeroed_movement_value(current)


func _restore_movement_input_params() -> void:
	for key in _raw_movement_params:
		parameters[key] = _raw_movement_params[key]
	_raw_movement_params.clear()


func press_input(action: StringName) -> void:
	if action.is_empty():
		return
	_queued_inputs[action] = true
	_last_queued_input = action
	if not _in_input_tick and has_state(SystemState.State.PRE_INPUT):
		_buffered_input = action


func begin_input_tick() -> void:
	_active_inputs = _queued_inputs.duplicate()
	_last_active_input = _last_queued_input
	_queued_inputs.clear()
	_last_queued_input = &""
	_in_input_tick = true
	if not _last_active_input.is_empty() and has_state(SystemState.State.PRE_INPUT):
		_buffered_input = _last_active_input


func end_input_tick() -> void:
	_active_inputs.clear()
	_last_active_input = &""
	_in_input_tick = false


func consume_inputs() -> void:
	_active_inputs.clear()
	_last_active_input = &""
	_buffered_input = &""


func is_input_pressed(action: StringName) -> bool:
	if action.is_empty():
		return false
	if _buffered_input == action:
		return true
	if _in_input_tick:
		return _active_inputs.has(action)
	return _active_inputs.has(action) or _queued_inputs.has(action)


func get_buffered_input() -> StringName:
	return _buffered_input


func has_buffered_input() -> bool:
	return not _buffered_input.is_empty()


func clear_buffered_input() -> void:
	_buffered_input = &""


func clear_inputs() -> void:
	_queued_inputs.clear()
	_active_inputs.clear()
	_last_queued_input = &""
	_last_active_input = &""
	_buffered_input = &""
	_in_input_tick = false


func set_on_ground(grounded: bool) -> void:
	_has_ground_override = true
	_on_ground_override = grounded


func clear_on_ground() -> void:
	_has_ground_override = false
	_on_ground_override = false
	clear_ground_distance()


func set_ground_distance(distance: float) -> void:
	if is_nan(distance) or distance < 0.0:
		clear_ground_distance()
		return
	_has_ground_distance_override = true
	_ground_distance_override = distance


func clear_ground_distance() -> void:
	_has_ground_distance_override = false
	_ground_distance_override = NAN


func get_ground_distance(max_distance: float = 100.0) -> float:
	if _has_ground_distance_override:
		return _ground_distance_override
	if _has_ground_override and _on_ground_override:
		return 0.0
	var motor: Variant = capabilities.get(&"motor")
	if motor is Object and is_instance_valid(motor):
		if motor.has_method("get_ground_distance"):
			return float(motor.get_ground_distance(max_distance))
		if motor is CharacterBody3D:
			return _measure_body_ground_distance(motor as CharacterBody3D, max_distance)
		var motor_body: Variant = motor.get("body")
		if motor_body is CharacterBody3D and is_instance_valid(motor_body):
			return _measure_body_ground_distance(motor_body as CharacterBody3D, max_distance)
	var body: Variant = capabilities.get(&"body")
	if body is Object and is_instance_valid(body):
		if body.has_method("get_ground_distance"):
			return float(body.get_ground_distance(max_distance))
		if body is CharacterBody3D:
			return _measure_body_ground_distance(body as CharacterBody3D, max_distance)
	return NAN


static func _measure_body_ground_distance(body: CharacterBody3D, max_distance: float) -> float:
	if body.motion_mode != CharacterBody3D.MOTION_MODE_GROUNDED:
		return INF
	if body.is_on_floor():
		return 0.0
	if not body.is_inside_tree():
		return NAN
	var limit := maxf(max_distance, 0.05)
	var up := body.up_direction
	up = Vector3.UP if up.is_zero_approx() else up.normalized()
	var collision := KinematicCollision3D.new()
	if not body.test_move(body.global_transform, -up * limit, collision, body.safe_margin, false, 4):
		return INF
	for i in range(collision.get_collision_count()):
		var normal := collision.get_normal(i)
		if not normal.is_zero_approx() and normal.angle_to(up) <= body.floor_max_angle + 0.001:
			return maxf(0.0, (-collision.get_travel()).dot(up))
	return INF


func is_on_ground() -> bool:
	if _has_ground_override:
		return _on_ground_override
	var motor: Variant = capabilities.get(&"motor")
	if motor is Object and is_instance_valid(motor):
		if motor.has_method("is_on_ground"):
			return bool(motor.is_on_ground())
		if motor is CharacterBody3D:
			return _is_body_on_ground(motor as CharacterBody3D)
		var motor_body: Variant = motor.get("body")
		if motor_body is CharacterBody3D and is_instance_valid(motor_body):
			return _is_body_on_ground(motor_body as CharacterBody3D)
	var body: Variant = capabilities.get(&"body")
	if body is Object and is_instance_valid(body):
		if body.has_method("is_on_ground"):
			return bool(body.is_on_ground())
		if body is CharacterBody3D:
			return _is_body_on_ground(body as CharacterBody3D)
	return false


static func _is_body_on_ground(body: CharacterBody3D) -> bool:
	return body.motion_mode == CharacterBody3D.MOTION_MODE_GROUNDED and body.is_on_floor()


func acquire_tag(tag: StringName) -> void:
	_tags[tag] = int(_tags.get(tag, 0)) + 1


func release_tag(tag: StringName) -> void:
	var count: int = int(_tags.get(tag, 0)) - 1
	if count <= 0:
		_tags.erase(tag)
	else:
		_tags[tag] = count


func has_tag(tag: StringName) -> bool:
	return _tags.has(tag)


func acquire_state(state: int) -> void:
	var previous: int = int(_system_states.get(state, 0))
	_system_states[state] = previous + 1
	if previous == 0:
		if state == SystemState.State.DISABLE_MOVEMENT_INPUT:
			_suppress_movement_input_params()
		elif state == SystemState.State.PRE_INPUT:
			if _in_input_tick and not _last_active_input.is_empty():
				_buffered_input = _last_active_input


func release_state(state: int) -> void:
	var previous: int = int(_system_states.get(state, 0))
	var count: int = previous - 1
	if count <= 0:
		_system_states.erase(state)
		if previous > 0 and state == SystemState.State.DISABLE_MOVEMENT_INPUT:
			_restore_movement_input_params()
	else:
		_system_states[state] = count


func has_state(state: int) -> bool:
	return _system_states.has(state)


func active_tags() -> Dictionary:
	return _tags.duplicate()


func active_system_states() -> Dictionary:
	return _system_states.duplicate()


func active_inputs() -> Array[StringName]:
	var result: Array[StringName] = []
	for action in _active_inputs:
		if not result.has(action): result.append(action)
	for action in _queued_inputs:
		if not result.has(action): result.append(action)
	return result


func fail(message: String) -> void:
	if error_message.is_empty():
		error_message = message
	cancel_requested = true
