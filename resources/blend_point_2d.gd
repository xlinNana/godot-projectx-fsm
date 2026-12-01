@tool
class_name PXBlendPoint2D
extends Resource

@export var position: Vector2
@export var animation_name: StringName


func validate() -> PackedStringArray:
	var errors := PackedStringArray()
	if not position.is_finite():
		errors.append("Blend point position must be finite")
	if animation_name.is_empty():
		errors.append("Blend point animation is required")
	return errors
