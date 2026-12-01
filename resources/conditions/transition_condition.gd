@tool
class_name PXTransitionCondition
extends "res://addons/projectx_fsm/resources/condition.gd"

const SystemState = preload("res://addons/projectx_fsm/resources/behaviors/system_state.gd")
const InputMapping = preload("res://addons/projectx_fsm/runtime/input_map.gd")
const TagCatalog = preload("res://addons/projectx_fsm/resources/tag_catalog_access.gd")

enum Kind { ACTION_COMPLETED, EVENT, CONTINUOUS, SYSTEM_STATE, ACTION_TAG, INPUT_PRESSED, ON_GROUND, ACTION_PHASE, GROUND_DISTANCE, PLAYBACK_DURATION }
enum CompareOperator { EQUAL, NOT_EQUAL, LESS, LESS_EQUAL, GREATER, GREATER_EQUAL }
enum PlaybackDurationMode { PERCENTAGE, SECONDS }

@export var kind: Kind = Kind.ACTION_COMPLETED
@export var event_name: StringName
@export var required_state: SystemState.State = SystemState.State.WINDUP
@export var required_phases: PackedInt32Array = PackedInt32Array([SystemState.State.WINDUP])
@export var required_tag: StringName
@export var input_action: StringName
@export var ground_distance_operator: CompareOperator = CompareOperator.GREATER_EQUAL
@export var ground_distance: float = 1.0
@export var playback_duration_mode: PlaybackDurationMode = PlaybackDurationMode.PERCENTAGE
@export var playback_duration_operator: CompareOperator = CompareOperator.GREATER
@export var playback_duration: float = 0.3


func _handles_negation_in_evaluate() -> bool:
	return true


func evaluate(context: RefCounted, event: Dictionary = {}) -> bool:
	var matched := _evaluate_raw(context, event)
	return not matched if negated else matched


func _evaluate_raw(context: RefCounted, event: Dictionary = {}) -> bool:
	match kind:
		Kind.ACTION_COMPLETED:
			return context.is_action_completed()
		Kind.EVENT:
			return not event.is_empty() and event.get("name", &"") == event_name
		Kind.CONTINUOUS:
			return true
		Kind.SYSTEM_STATE:
			return context.has_state(required_state)
		Kind.ACTION_PHASE:
			for phase in required_phases:
				if SystemState.is_action_phase(phase) and context.has_state(phase):
					return true
			return false
		Kind.ACTION_TAG:
			return context.has_tag(required_tag)
		Kind.INPUT_PRESSED:
			return not input_action.is_empty() and context.is_input_pressed(input_action)
		Kind.ON_GROUND:
			return context.is_on_ground()
		Kind.GROUND_DISTANCE:
			return _evaluate_ground_distance(context)
		Kind.PLAYBACK_DURATION:
			return _evaluate_playback_duration(context)
	return false


func _evaluate_ground_distance(context: RefCounted) -> bool:
	if not is_finite(ground_distance) or ground_distance < 0.0:
		return false
	var probe_limit := maxf(100.0, ground_distance + 1.0)
	var actual: float = context.get_ground_distance(probe_limit)
	if is_nan(actual):
		return false
	match ground_distance_operator:
		CompareOperator.EQUAL:
			return not is_inf(actual) and is_equal_approx(actual, ground_distance)
		CompareOperator.NOT_EQUAL:
			return is_inf(actual) or not is_equal_approx(actual, ground_distance)
		CompareOperator.LESS:
			return actual < ground_distance
		CompareOperator.LESS_EQUAL:
			return actual <= ground_distance
		CompareOperator.GREATER:
			return actual > ground_distance
		CompareOperator.GREATER_EQUAL:
			return actual >= ground_distance
	return false


func _evaluate_playback_duration(context: RefCounted) -> bool:
	if not is_finite(playback_duration) or playback_duration < 0.0:
		return false
	var actual: float = NAN
	if playback_duration_mode == PlaybackDurationMode.PERCENTAGE:
		if playback_duration > 1.0:
			return false
		actual = context.get_action_playback_progress()
	elif playback_duration_mode == PlaybackDurationMode.SECONDS:
		actual = context.get_action_playback_seconds()
	else:
		return false
	if is_nan(actual) or not is_finite(actual):
		return false
	var equal := is_equal_approx(actual, playback_duration)
	match playback_duration_operator:
		CompareOperator.EQUAL:
			return equal
		CompareOperator.NOT_EQUAL:
			return not equal
		CompareOperator.LESS:
			return actual < playback_duration and not equal
		CompareOperator.LESS_EQUAL:
			return actual <= playback_duration or equal
		CompareOperator.GREATER:
			return actual > playback_duration and not equal
		CompareOperator.GREATER_EQUAL:
			return actual >= playback_duration or equal
	return false


func selected_phase_names() -> PackedStringArray:
	var names := PackedStringArray()
	for phase in SystemState.normalize_action_phases(required_phases):
		names.append(SystemState.state_name(phase))
	return names


func validate() -> PackedStringArray:
	match kind:
		Kind.EVENT:
			if event_name.is_empty(): return ["Event condition needs an event name"]
		Kind.SYSTEM_STATE:
			if not SystemState.is_valid(required_state): return ["System state condition needs a valid state"]
		Kind.ACTION_PHASE:
			if required_phases.is_empty(): return ["Action phase condition needs at least one phase"]
			for phase in required_phases:
				if not SystemState.is_action_phase(phase): return ["Action phase condition contains an invalid phase"]
		Kind.ACTION_TAG:
			if required_tag.is_empty(): return ["Action tag condition needs a tag"]
			if TagCatalog.catalog() == null: return ["Action tag condition requires the ProjectX Tags addon"]
			if not TagCatalog.has_tag(required_tag): return ["Action tag condition references a missing tag: %s" % required_tag]
		Kind.INPUT_PRESSED:
			if input_action.is_empty(): return ["Input condition needs an input action"]
			if not InputMapping.has_action(input_action): return ["Input condition references an unknown action: %s" % input_action]
		Kind.GROUND_DISTANCE:
			if ground_distance_operator not in [
				CompareOperator.EQUAL, CompareOperator.NOT_EQUAL,
				CompareOperator.LESS, CompareOperator.LESS_EQUAL,
				CompareOperator.GREATER, CompareOperator.GREATER_EQUAL,
			]:
				return ["Ground distance condition needs a valid comparison operator"]
			if not is_finite(ground_distance) or ground_distance < 0.0:
				return ["Ground distance must be finite and nonnegative"]
		Kind.PLAYBACK_DURATION:
			if playback_duration_mode not in [PlaybackDurationMode.PERCENTAGE, PlaybackDurationMode.SECONDS]:
				return ["Playback duration condition needs a valid mode"]
			if playback_duration_operator not in [
				CompareOperator.EQUAL, CompareOperator.NOT_EQUAL,
				CompareOperator.LESS, CompareOperator.LESS_EQUAL,
				CompareOperator.GREATER, CompareOperator.GREATER_EQUAL,
			]:
				return ["Playback duration condition needs a valid comparison operator"]
			if playback_duration_mode == PlaybackDurationMode.PERCENTAGE:
				if not is_finite(playback_duration) or playback_duration < 0.0 or playback_duration > 1.0:
					return ["Playback duration percentage must be between 0 and 1"]
			else:
				if not is_finite(playback_duration) or playback_duration < 0.0:
					return ["Playback duration seconds must be finite and nonnegative"]
		Kind.ACTION_COMPLETED, Kind.CONTINUOUS, Kind.ON_GROUND:
			pass
		_:
			return ["Invalid transition condition type"]
	return []
