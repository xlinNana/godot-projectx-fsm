@tool
class_name PXValueCondition
extends "res://addons/projectx_fsm/resources/condition.gd"
## Values are type checked; strings are not converted to numbers implicitly.

enum Source { PARAMETER, EVENT_PAYLOAD, ACTION_TAG }
enum Operator { EQUAL, NOT_EQUAL, LESS, LESS_EQUAL, GREATER, GREATER_EQUAL, EXISTS }
enum ValueType { BOOL, INT, FLOAT, STRING }
@export var source: Source = Source.PARAMETER
@export var key: StringName
@export var operator: Operator = Operator.EQUAL
@export var value_type: ValueType = ValueType.BOOL
@export var bool_value: bool = true
@export var int_value: int = 0
@export var float_value: float = 0.0
@export var string_value: String = ""


func _handles_negation_in_evaluate() -> bool:
	return true


func evaluate(context: RefCounted, event: Dictionary = {}) -> bool:
	var matched := _evaluate_raw(context, event)
	return not matched if negated else matched


func _evaluate_raw(context: RefCounted, event: Dictionary = {}) -> bool:
	var values: Dictionary = context.parameters
	if source == Source.EVENT_PAYLOAD:
		values = event.get("payload", {})
	elif source == Source.ACTION_TAG:
		if operator == Operator.EXISTS:
			return context.has_tag(key)
		values = {key: context.has_tag(key)}
	if operator == Operator.EXISTS:
		return values.has(key)
	if not values.has(key):
		return false
	var actual: Variant = context.get_effective_parameter(key) if source == Source.PARAMETER and context.has_method("get_effective_parameter") else values[key]
	var expected: Variant
	match value_type:
		ValueType.BOOL: expected = bool_value
		ValueType.INT: expected = int_value
		ValueType.FLOAT: expected = float_value
		ValueType.STRING: expected = string_value
	var numeric := (actual is int or actual is float) and (expected is int or expected is float)
	if not numeric and typeof(actual) != typeof(expected):
		return false
	match operator:
		Operator.EQUAL: return actual == expected
		Operator.NOT_EQUAL: return actual != expected
		Operator.LESS: return numeric and actual < expected
		Operator.LESS_EQUAL: return numeric and actual <= expected
		Operator.GREATER: return numeric and actual > expected
		Operator.GREATER_EQUAL: return numeric and actual >= expected
	return false


func validate() -> PackedStringArray:
	var errors := PackedStringArray()
	if key.is_empty():
		errors.append("Condition key is required")
	if operator >= Operator.LESS and operator <= Operator.GREATER_EQUAL:
		if value_type != ValueType.INT and value_type != ValueType.FLOAT:
			errors.append("Ordered comparisons require a numeric value")
	if value_type == ValueType.FLOAT and not is_finite(float_value):
		errors.append("Condition float value must be finite")
	return errors


func validate_against_schema(fields: Dictionary) -> PackedStringArray:
	var errors := PackedStringArray()
	if source != Source.PARAMETER or operator == Operator.EXISTS or key.is_empty():
		return errors
	var field_info: Variant = fields.get(String(key))
	if field_info == null:
		field_info = fields.get(key)
	if not field_info is Dictionary:
		return errors
	var field_type := int((field_info as Dictionary).get("type", TYPE_NIL))
	if is_compatible_with_variant_type(field_type):
		return errors
	errors.append("Parameter condition '%s' uses %s but blackboard defines %s" % [String(key), _value_type_name(value_type), _variant_type_name(field_type)])
	return errors


static func _value_type_name(vtype: int) -> String:
	match vtype:
		ValueType.BOOL: return "bool"
		ValueType.INT: return "int"
		ValueType.FLOAT: return "float"
		ValueType.STRING: return "String"
	return "unknown"


static func _variant_type_name(vtype: int) -> String:
	match vtype:
		TYPE_BOOL: return "bool"
		TYPE_INT: return "int"
		TYPE_FLOAT: return "float"
		TYPE_STRING: return "String"
		TYPE_VECTOR2: return "Vector2"
		TYPE_VECTOR3: return "Vector3"
	return "Variant(%d)" % vtype


func is_compatible_with_variant_type(variant_type: int) -> bool:
	match variant_type:
		TYPE_BOOL:
			return value_type == ValueType.BOOL
		TYPE_INT, TYPE_FLOAT:
			return value_type == ValueType.INT or value_type == ValueType.FLOAT
		TYPE_STRING:
			return value_type == ValueType.STRING
	return false
