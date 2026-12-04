@tool
class_name PXAnimationBlendConfig
extends Resource
## Centralized animation-to-animation blend table.
## Used for both per-character configs (on PXVisualProfile) and the project global default table.

const Rule = preload("res://addons/projectx_fsm/resources/animation_blend_rule.gd")

@export var use_default_override: bool = false
@export_range(0.0, 10.0, 0.01, "or_greater") var default_blend_seconds: float = 0.1
@export var default_blend_curve: Rule.BlendCurve = Rule.BlendCurve.SMOOTH
@export var default_custom_curve: Curve
@export var rules: Array[Rule] = []


func find_rule(from_key: StringName, to_key: StringName) -> Rule:
	var from_n := Rule.normalize_key(from_key)
	var to_n := Rule.normalize_key(to_key)
	for rule in rules:
		if rule == null:
			continue
		if rule.normalized_from_key() == from_n and rule.normalized_to_key() == to_n:
			return rule
	return null


func set_rule(
	from_key: StringName,
	to_key: StringName,
	seconds: float,
	curve: int = Rule.BlendCurve.SMOOTH,
	custom_curve: Curve = null
) -> Rule:
	var from_n := Rule.normalize_key(from_key)
	var to_n := Rule.normalize_key(to_key)
	var rule := find_rule(from_n, to_n)
	if rule == null:
		rule = Rule.new()
		rules.append(rule)
	rule.from_key = from_n
	rule.to_key = to_n
	rule.blend_seconds = maxf(0.0, seconds) if is_finite(seconds) else 0.1
	rule.blend_curve = (curve as Rule.BlendCurve) if Rule.is_valid_curve(curve) else Rule.BlendCurve.SMOOTH
	rule.custom_curve = custom_curve
	emit_changed()
	return rule


func remove_rule(from_key: StringName, to_key: StringName) -> bool:
	var from_n := Rule.normalize_key(from_key)
	var to_n := Rule.normalize_key(to_key)
	var removed := false
	for index in range(rules.size() - 1, -1, -1):
		var rule := rules[index]
		if rule != null and rule.normalized_from_key() == from_n and rule.normalized_to_key() == to_n:
			rules.remove_at(index)
			removed = true
	if removed:
		emit_changed()
	return removed


func collect_keys() -> PackedStringArray:
	var unique := {}
	for rule in rules:
		if rule == null:
			continue
		var from_n := rule.normalized_from_key()
		var to_n := rule.normalized_to_key()
		if not from_n.is_empty():
			unique[String(from_n)] = true
		if not to_n.is_empty():
			unique[String(to_n)] = true
	var keys := PackedStringArray()
	for key in unique:
		keys.append(String(key))
	keys.sort()
	return keys


func validate() -> PackedStringArray:
	var errors := PackedStringArray()
	if not is_finite(default_blend_seconds) or default_blend_seconds < 0.0:
		errors.append("Blend config has an invalid default blend duration")
	if not Rule.is_valid_curve(int(default_blend_curve)):
		errors.append("Blend config has an invalid default blend curve")
	var seen := {}
	for index in range(rules.size()):
		var rule := rules[index]
		if rule == null:
			errors.append("Blend config has a null rule at index %d" % index)
			continue
		errors.append_array(rule.validate())
		var from_n := rule.normalized_from_key()
		var to_n := rule.normalized_to_key()
		var pair_key := "%s->%s" % [String(from_n), String(to_n)]
		if seen.has(pair_key):
			errors.append("Duplicate blend rule: %s -> %s" % [
				String(from_n) if not from_n.is_empty() else "*",
				String(to_n) if not to_n.is_empty() else "*",
			])
		else:
			seen[pair_key] = true
	return errors
