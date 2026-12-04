@tool
class_name PXAnimationBlendRule
extends Resource
## Single From -> To animation blend rule. Empty or "*" keys act as Any wildcard.

enum BlendCurve {
	LINEAR = 0,
	SMOOTH = 1,
	EASE_IN = 2,
	EASE_OUT = 3,
	CUSTOM = 4,
}

@export var from_key: StringName = &""
@export var to_key: StringName = &""
@export_range(0.0, 10.0, 0.01, "or_greater") var blend_seconds: float = 0.1
@export var blend_curve: BlendCurve = BlendCurve.SMOOTH
@export var custom_curve: Curve


static func normalize_key(key: StringName) -> StringName:
	var text := String(key).strip_edges()
	if text.is_empty() or text == "*":
		return &""
	return StringName(text)


static func is_valid_curve(curve_mode: int) -> bool:
	return curve_mode >= BlendCurve.LINEAR and curve_mode <= BlendCurve.CUSTOM


static func curve_name(curve_mode: int) -> String:
	match curve_mode:
		BlendCurve.LINEAR:
			return "线性"
		BlendCurve.SMOOTH:
			return "平滑"
		BlendCurve.EASE_IN:
			return "缓入"
		BlendCurve.EASE_OUT:
			return "缓出"
		BlendCurve.CUSTOM:
			return "自定义"
	return "平滑"


static func evaluate_curve(weight: float, curve_mode: int, custom: Curve = null) -> float:
	var w := clampf(weight if is_finite(weight) else 1.0, 0.0, 1.0)
	match curve_mode:
		BlendCurve.LINEAR:
			return w
		BlendCurve.SMOOTH:
			return w * w * (3.0 - 2.0 * w)
		BlendCurve.EASE_IN:
			return w * w
		BlendCurve.EASE_OUT:
			var inv := 1.0 - w
			return 1.0 - inv * inv
		BlendCurve.CUSTOM:
			if custom != null:
				return clampf(custom.sample_baked(w), 0.0, 1.0)
			return w * w * (3.0 - 2.0 * w)
	return w * w * (3.0 - 2.0 * w)


func normalized_from_key() -> StringName:
	return normalize_key(from_key)


func normalized_to_key() -> StringName:
	return normalize_key(to_key)


func is_wildcard_from() -> bool:
	return normalized_from_key().is_empty()


func is_wildcard_to() -> bool:
	return normalized_to_key().is_empty()


func validate() -> PackedStringArray:
	var errors := PackedStringArray()
	if not is_finite(blend_seconds) or blend_seconds < 0.0:
		errors.append("Blend rule has an invalid blend duration: %s -> %s" % [
			String(normalized_from_key()) if not is_wildcard_from() else "*",
			String(normalized_to_key()) if not is_wildcard_to() else "*",
		])
	if not is_valid_curve(int(blend_curve)):
		errors.append("Blend rule has an invalid blend curve: %d" % int(blend_curve))
	return errors
