@tool
class_name PXActionBehavior
extends Resource
## Definitions are shared and immutable. Store per-activation data in the token.
## Report execution errors through context.fail(), never in resource fields.

func fire(_context: RefCounted, _info: Dictionary) -> void:
	pass


func begin(_context: RefCounted, _info: Dictionary) -> Variant:
	return null


func update(_context: RefCounted, _token: Variant, _info: Dictionary,
		_from_seconds: float, _to_seconds: float) -> void:
	pass


func end(_context: RefCounted, _token: Variant, _info: Dictionary) -> void:
	pass


func cancel(context: RefCounted, token: Variant, info: Dictionary) -> void:
	end(context, token, info)


func validate() -> PackedStringArray:
	return PackedStringArray()


func brief_description() -> String:
	return ""
