class_name PXActionPlayer
extends RefCounted
## A forward-only action clock. It owns tokens, never gameplay capabilities.

const ActionClip = preload("res://addons/projectx_fsm/resources/action_clip.gd")
const Context = preload("res://addons/projectx_fsm/runtime/context.gd")
const SystemState = preload("res://addons/projectx_fsm/resources/behaviors/system_state.gd")
signal boundary_processed(frame: int)
signal completed
signal looped(iteration: int)
signal activated(execution_id: int)
signal deactivated(execution_id: int, reason: StringName)

var frame: float = 0.0
## Processed action-clock time, including loops; scales with playback speed.
var elapsed_seconds: float = 0.0
## Real-world playing time; excludes paused (0x speed) ticks and unprocessed debt.
var real_elapsed_seconds: float = 0.0
var iteration: int = 0
var finished: bool = false
var running: bool = false
var playback_speed: float = 1.0
var speed_scale_provider: Callable
var before_boundary: Callable
var max_boundaries_per_advance: int = 256
var pending_frames: float = 0.0
var execution_id: int = 0
var clip: ActionClip
var context: Context
var _boundaries: Array[int] = []
var _operations: Dictionary = {}
var _active: Array[Dictionary] = []
var _next_boundary: int = 1
var _advancing: bool = false
var _deferred_cancel: StringName
var _lifecycle_active: bool = false


func play(definition: ActionClip, owner_context: Context) -> bool:
	if running or _advancing:
		return false
	if definition == null or not definition.validate().is_empty():
		return false
	clip = definition
	context = owner_context
	execution_id = context.new_execution()
	frame = 0.0
	elapsed_seconds = 0.0
	real_elapsed_seconds = 0.0
	iteration = 0
	finished = false
	running = true
	_lifecycle_active = true
	pending_frames = 0.0
	playback_speed = clip.speed
	_next_boundary = 1
	_compile()
	_sync_context_playback()
	_advancing = true
	activated.emit(execution_id)
	_process_boundary(0)
	_advancing = false
	_flush_cancel()
	return true


func effective_playback_speed() -> float:
	if not is_finite(playback_speed) or playback_speed < 0.0:
		return NAN
	var scale := 1.0
	if speed_scale_provider.is_valid():
		scale = float(speed_scale_provider.call())
	if not is_finite(scale) or scale < 0.0:
		return NAN
	var result := playback_speed * scale
	return result if is_finite(result) and result >= 0.0 else NAN


func advance(delta: float) -> void:
	if _advancing or not running or finished or context.cancel_requested:
		return
	var effective_speed := effective_playback_speed()
	if not is_finite(delta) or delta < 0.0 or not is_finite(effective_speed) or effective_speed < 0.0:
		context.fail("Action time and speed must be finite and nonnegative")
		return
	# Pausing also freezes accumulated work from an earlier over-budget update.
	if effective_speed == 0.0:
		return
	var added_frames := delta * clip.frames_per_second * effective_speed
	if not is_finite(added_frames) or not is_finite(pending_frames + added_frames):
		context.fail("Action time overflow")
		return
	pending_frames += added_frames
	_advancing = true
	var processed := 0
	while running and not finished and not context.cancel_requested and pending_frames > 0.0:
		if processed >= maxi(1, max_boundaries_per_advance):
			break
		var boundary := _boundaries[_next_boundary]
		var distance := maxf(0.0, boundary - frame)
		var step := minf(pending_frames, distance)
		var previous := frame
		frame += step
		elapsed_seconds = (float(iteration) * float(clip.total_frames) + frame) / clip.frames_per_second
		real_elapsed_seconds += step / (clip.frames_per_second * effective_speed)
		pending_frames = maxf(0.0, pending_frames - step)
		_sync_context_playback()
		_update_intervals(previous, frame)
		if context.cancel_requested:
			break
		if frame + 0.00000001 < boundary:
			break
		frame = float(boundary)
		elapsed_seconds = (float(iteration) * float(clip.total_frames) + frame) / clip.frames_per_second
		_sync_context_playback()
		_process_boundary(boundary)
		processed += 1
		if context.cancel_requested:
			break
		# Completion must participate in the same arbitration as final-frame events.
		if boundary == clip.total_frames and not clip.looping:
			finished = true
			context.complete_action(execution_id)
			pending_frames = 0.0
			_deactivate(&"completed")
			completed.emit()
			if not context.cancel_requested:
				boundary_processed.emit(boundary)
			break
		boundary_processed.emit(boundary)
		if context.cancel_requested:
			break
		if boundary == clip.total_frames:
			iteration += 1
			looped.emit(iteration)
			if context.cancel_requested:
				break
			context.clear_buffered_input()
			frame = 0.0
			elapsed_seconds = (float(iteration) * float(clip.total_frames)) / clip.frames_per_second
			_sync_context_playback()
			_next_boundary = 1
			_process_boundary(0)
			if not context.cancel_requested:
				boundary_processed.emit(0)
		else:
			_next_boundary += 1
	_advancing = false
	_flush_cancel()


func cancel(reason: StringName = &"interrupted") -> void:
	if not running:
		return
	context.cancel_requested = true
	if _advancing:
		_deferred_cancel = reason
		return
	running = false
	pending_frames = 0.0
	# Detach first: callbacks can request another stop without double-cleaning.
	var entries := _active.duplicate()
	_active.clear()
	entries.reverse()
	for entry in entries:
		var info := _info(entry.item)
		info["reason"] = reason
		entry.item.behavior.cancel(context, entry.token, info)
	_deactivate(reason)
	if context.active_execution_id == execution_id:
		context.active_execution_id = 0
		context.clear_action_playback()


func _sync_context_playback() -> void:
	if context == null or clip == null or clip.total_frames <= 0:
		return
	var progress := clampf(frame / float(clip.total_frames), 0.0, 1.0)
	context.set_action_playback(progress, real_elapsed_seconds, clip.looping)


func _deactivate(reason: StringName) -> void:
	if not _lifecycle_active: return
	_lifecycle_active = false
	deactivated.emit(execution_id, reason)


func _flush_cancel() -> void:
	if not _deferred_cancel.is_empty():
		var reason := _deferred_cancel
		_deferred_cancel = &""
		cancel(reason)


func snapshot() -> Dictionary:
	var active_ids: Array[StringName] = []
	for entry in _active:
		active_ids.append(entry.item.id)
	var eff := effective_playback_speed()
	return {"frame": frame, "iteration": iteration, "completed": finished,
		"elapsed_seconds": elapsed_seconds,
		"real_elapsed_seconds": real_elapsed_seconds,
		"playback_speed": eff if is_finite(eff) else playback_speed,
		"execution_id": execution_id, "pending_frames": pending_frames,
		"behind": pending_frames > 0.00000001, "active_intervals": active_ids}


func _compile() -> void:
	_operations.clear()
	_boundaries.clear()
	_operations[0] = []
	_operations[clip.total_frames] = []
	for item in clip.events:
		if not clip.is_track_enabled(item.track): continue
		_add_operation(item.frame, 1, item)
	for item in clip.intervals:
		if not clip.is_track_enabled(item.track): continue
		_add_operation(item.start_frame, 2, item)
		_add_operation(item.end_frame, 0, item)
	for position in _operations:
		_boundaries.append(position)
		_operations[position].sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			if a.order != b.order:
				return a.order < b.order
			if a.item.track != b.item.track:
				return a.item.track < b.item.track
			return String(a.item.id) < String(b.item.id))
	_boundaries.sort()


func _add_operation(position: int, order: int, item: Resource) -> void:
	if not _operations.has(position):
		_operations[position] = []
	_operations[position].append({"order": order, "item": item})


func _process_boundary(position: int) -> void:
	var ops: Array = _operations[position]
	if ops.is_empty():
		return
	if before_boundary.is_valid():
		before_boundary.call(frame, elapsed_seconds)
		if context.cancel_requested:
			return
	for operation in ops:
		if context.cancel_requested:
			break
		var item: Resource = operation.item
		match operation.order:
			0:
				for index in range(_active.size()):
					if _active[index].item == item:
						var entry: Dictionary = _active[index]
						_active.remove_at(index)
						item.behavior.end(context, entry.token, _info(item))
						break
			1:
				item.behavior.fire(context, _info(item))
			2:
				var entry := {"item": item, "token": null}
				_active.append(entry)
				entry.token = item.behavior.begin(context, _info(item))


func _update_intervals(from_frame: float, to_frame: float) -> void:
	if to_frame <= from_frame:
		return
	var from_seconds := from_frame / clip.frames_per_second
	var to_seconds := to_frame / clip.frames_per_second
	for entry in _active:
		if context.cancel_requested:
			break
		entry.item.behavior.update(context, entry.token, _info(entry.item),
			from_seconds, to_seconds)
	if not context.cancel_requested:
		_integrate_default_motion(from_seconds, to_seconds)


func _integrate_default_motion(from_seconds: float, to_seconds: float) -> void:
	var motor: Variant = context.capabilities.get(&"motor")
	if not (motor is Object and is_instance_valid(motor)):
		return
	var duration := to_seconds - from_seconds
	var ignore_gravity: bool = context.has_state(SystemState.State.IGNORE_GRAVITY) or (
		motor.has_method("is_policy_ignoring_gravity") and bool(motor.is_policy_ignoring_gravity()))
	if motor.has_method("record_step_timing"):
		motor.record_step_timing(duration, ignore_gravity)
	if motor.has_method("has_active_policy") and bool(motor.has_active_policy()):
		return
	if motor.has_method("apply_default_facing"):
		motor.apply_default_facing()
	if context.has_state(SystemState.State.IGNORE_ROOT_MOTION):
		return
	var adapter: Variant = context.capabilities.get(&"animation")
	if not (adapter is Object and is_instance_valid(adapter)):
		return
	if adapter.has_method("has_root_motion") and not bool(adapter.has_root_motion()):
		return
	if not motor.has_method("integrate_default_root_motion"):
		return
	var motion: Transform3D = adapter.root_motion_delta(from_seconds, to_seconds)
	if not adapter.last_error.is_empty():
		context.fail(adapter.last_error)
		return
	motor.integrate_default_root_motion(motion)


func _info(item: Resource) -> Dictionary:
	var eff := effective_playback_speed()
	return {"execution_id": execution_id, "action_id": clip.id, "item_id": item.id,
		"frame": frame, "iteration": iteration,
		"playback_speed": eff if is_finite(eff) else playback_speed, "track": item.track}
