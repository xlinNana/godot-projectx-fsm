@tool
class_name PXTransition
extends Resource

const Condition = preload("res://addons/projectx_fsm/resources/condition.gd")
const Rules = preload("res://addons/projectx_fsm/resources/transition_rules.gd")
const TransitionCondition = preload("res://addons/projectx_fsm/resources/conditions/transition_condition.gd")
const SystemState = preload("res://addons/projectx_fsm/resources/behaviors/system_state.gd")
enum Trigger { CONTINUOUS, EVENT, ACTION_COMPLETED }
enum Interrupt { ANYTIME, AFTER_COMPLETION, REQUIRE_TAG, REQUIRE_STATE }
enum BlendCurve { LINEAR, SMOOTH }
@export var id: StringName
## Empty source means AnyState.
@export var source: StringName
@export var target: StringName
@export var trigger: Trigger = Trigger.CONTINUOUS
@export var event_name: StringName
@export var condition: Condition
@export var priority: int = 0
@export var interrupt: Interrupt = Interrupt.ANYTIME
@export var required_tag: StringName
@export var required_state: SystemState.State = SystemState.State.WINDUP
@export var force_interrupt: bool = false
@export var allow_self: bool = false
@export var blend_seconds: float = 0.1
@export var blend_curve: BlendCurve = BlendCurve.SMOOTH
## Null keeps the original trigger, predicate and interrupt fields active.
@export var rules: Rules


## Build an editable view without mutating a legacy resource on inspection.
func editable_rules() -> Rules:
	if rules != null: return rules
	var result := Rules.new()
	if trigger == Trigger.EVENT:
		var event_condition := TransitionCondition.new()
		event_condition.kind = TransitionCondition.Kind.EVENT
		event_condition.event_name = event_name
		result.conditions.append(event_condition)
	if trigger == Trigger.ACTION_COMPLETED or (interrupt == Interrupt.AFTER_COMPLETION and not force_interrupt):
		result.conditions.append(TransitionCondition.new())
	if condition != null:
		result.conditions.append(condition)
	if not force_interrupt:
		match interrupt:
			Interrupt.REQUIRE_TAG:
				var tag_condition := TransitionCondition.new()
				tag_condition.kind = TransitionCondition.Kind.ACTION_TAG
				tag_condition.required_tag = required_tag
				result.conditions.append(tag_condition)
			Interrupt.REQUIRE_STATE:
				var state_condition := TransitionCondition.new()
				state_condition.kind = TransitionCondition.Kind.SYSTEM_STATE
				state_condition.required_state = required_state
				result.conditions.append(state_condition)
	if result.conditions.is_empty():
		var continuous_condition := TransitionCondition.new()
		continuous_condition.kind = TransitionCondition.Kind.CONTINUOUS
		result.conditions.append(continuous_condition)
	return result
