@tool
class_name PXConditionGroup
extends "res://addons/projectx_fsm/resources/condition.gd"

const Condition = preload("res://addons/projectx_fsm/resources/condition.gd")
enum Mode { ALL, ANY, NOT }
@export var mode: Mode = Mode.ALL
@export var children: Array[Condition] = []


func _handles_negation_in_evaluate() -> bool:
	return true


func evaluate(context: RefCounted, event: Dictionary = {}) -> bool:
	var matched := _evaluate_raw(context, event)
	return not matched if negated else matched


func _evaluate_raw(context: RefCounted, event: Dictionary = {}) -> bool:
	if mode == Mode.NOT:
		return children.size() == 1 and not children[0].evaluate_effective(context, event)
	for child in children:
		var result: bool = child.evaluate_effective(context, event)
		if mode == Mode.ALL and not result:
			return false
		if mode == Mode.ANY and result:
			return true
	return mode == Mode.ALL


func validate() -> PackedStringArray:
	var errors := PackedStringArray()
	if mode == Mode.NOT and children.size() != 1:
		errors.append("NOT requires exactly one child")
	if mode == Mode.ANY and children.is_empty():
		errors.append("ANY requires at least one child")
	return errors
