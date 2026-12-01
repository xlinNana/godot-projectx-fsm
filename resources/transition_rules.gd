@tool
class_name PXTransitionRules
extends Resource

const Condition = preload("res://addons/projectx_fsm/resources/condition.gd")

enum Mode { ALL, ANY }

@export var mode: Mode = Mode.ALL
@export var conditions: Array[Condition] = []


func evaluate(context: RefCounted, event: Dictionary) -> bool:
	if conditions.is_empty(): return false
	for condition in conditions:
		var matched := condition.evaluate_effective(context, event)
		if mode == Mode.ALL and not matched: return false
		if mode == Mode.ANY and matched: return true
	return mode == Mode.ALL
