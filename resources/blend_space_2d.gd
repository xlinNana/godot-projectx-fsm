@tool
class_name PXBlendSpace2D
extends Resource
## Animation samples share the owning State's action phase.

const Point = preload("res://addons/projectx_fsm/resources/blend_point_2d.gd")

@export var blend_key: StringName = &""
@export var x_parameter: StringName = &"move_x"
@export var y_parameter: StringName = &"move_y"
@export var min_position := Vector2(-1.0, -1.0)
@export var max_position := Vector2(1.0, 1.0)
@export var points: Array[Point] = []
var last_error: String = ""


func validate() -> PackedStringArray:
	var errors := PackedStringArray()
	if not blend_key.is_empty():
		var trimmed := String(blend_key).strip_edges()
		if trimmed.is_empty() or trimmed == "*":
			errors.append("Blend space blend_key cannot be whitespace or wildcard '*'")
	if x_parameter.is_empty() or y_parameter.is_empty():
		errors.append("Blend space requires numeric X and Y parameter names")
	if not min_position.is_finite() or not max_position.is_finite() \
		or min_position.x >= max_position.x or min_position.y >= max_position.y:
		errors.append("Blend space bounds must be finite and increasing")
	if points.size() < 3 or points.size() > 64:
		errors.append("Blend space requires 3 to 64 sample points")
	var positions := PackedVector2Array()
	for point in points:
		if point == null:
			errors.append("Blend space has a null sample point")
			continue
		errors.append_array(point.validate())
		if not point.position.is_finite():
			continue
		if positions.has(point.position):
			errors.append("Blend space has duplicate sample positions")
		positions.append(point.position)
		if point.position.x < min_position.x or point.position.x > max_position.x \
			or point.position.y < min_position.y or point.position.y > max_position.y:
			errors.append("Blend sample lies outside its configured bounds")
	if positions.size() >= 3 and Geometry2D.triangulate_delaunay(positions).is_empty():
		errors.append("Blend sample positions must form a triangle")
	return errors


func validate_parameters(fields: Dictionary) -> PackedStringArray:
	var errors := PackedStringArray()
	for parameter in [x_parameter, y_parameter]:
		var field: Variant = fields.get(parameter)
		if not field is Dictionary or field.get("type") not in [TYPE_INT, TYPE_FLOAT]:
			errors.append("Blend parameter must name a numeric blackboard field: %s" % parameter)
	return errors


func read_position(parameters: Dictionary) -> Variant:
	last_error = ""
	var values := Vector2.ZERO
	for index in 2:
		var parameter: StringName = x_parameter if index == 0 else y_parameter
		var value: Variant = parameters.get(parameter)
		if not (value is int or value is float) or not is_finite(float(value)):
			last_error = "Blend parameter must supply a finite number: %s" % parameter
			return null
		values[index] = float(value)
	return values.clamp(min_position, max_position)
