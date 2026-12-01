@tool
class_name PXCondition
extends Resource
## Conditions are pure queries. Custom conditions must not mutate the context.

@export var negated: bool = false


func evaluate(_context: RefCounted, _event: Dictionary = {}) -> bool:
	return true


func evaluate_effective(context: RefCounted, event: Dictionary = {}) -> bool:
	var result := evaluate(context, event)
	if not negated or _handles_negation_in_evaluate():
		return result
	return not result


func _handles_negation_in_evaluate() -> bool:
	return false


func validate() -> PackedStringArray:
	return PackedStringArray()
