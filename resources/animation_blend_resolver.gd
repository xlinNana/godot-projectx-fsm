@tool
class_name PXAnimationBlendResolver
extends RefCounted
## Pure-runtime priority resolver for centralized animation blend configs.

const Rule = preload("res://addons/projectx_fsm/resources/animation_blend_rule.gd")
const Config = preload("res://addons/projectx_fsm/resources/animation_blend_config.gd")
const Clip = preload("res://addons/projectx_fsm/resources/action_clip.gd")
const BlendSpace = preload("res://addons/projectx_fsm/resources/blend_space_2d.gd")

const GLOBAL_CONFIG_PATH := "res://data/projectx_animation_blend_defaults.tres"
const FALLBACK_SECONDS := 0.1
const FALLBACK_CURVE := Rule.BlendCurve.SMOOTH

static var _global_cache: Config = null
static var _global_loaded: bool = false


static func global_config(force_reload: bool = false) -> Config:
	if force_reload:
		_global_loaded = false
		_global_cache = null
	if not _global_loaded:
		_global_loaded = true
		if ResourceLoader.exists(GLOBAL_CONFIG_PATH):
			var mode := ResourceLoader.CACHE_MODE_REPLACE if force_reload else ResourceLoader.CACHE_MODE_REUSE
			var loaded := ResourceLoader.load(GLOBAL_CONFIG_PATH, "", mode)
			if loaded is Config:
				_global_cache = loaded as Config
	return _global_cache


static func reload_global_config() -> Config:
	return global_config(true)


static func ensure_global_config_file() -> Config:
	var existing := global_config(true)
	if existing != null:
		return existing
	var created := Config.new()
	created.use_default_override = true
	created.default_blend_seconds = FALLBACK_SECONDS
	created.default_blend_curve = FALLBACK_CURVE
	var dir_path := GLOBAL_CONFIG_PATH.get_base_dir()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir_path))
	var err := ResourceSaver.save(created, GLOBAL_CONFIG_PATH)
	if err == OK:
		created.take_over_path(GLOBAL_CONFIG_PATH)
		_global_cache = created
		_global_loaded = true
	return created


static func key_for_action(clip: Clip, blend_space: BlendSpace = null) -> StringName:
	if blend_space != null:
		return Rule.normalize_key(blend_space.blend_key)
	if clip != null:
		return Rule.normalize_key(clip.animation_name)
	return &""


static func resolve(
	from_key: StringName,
	to_key: StringName,
	table: Config = null,
	override: Dictionary = {},
	global_table: Config = null
) -> Dictionary:
	var from_n := Rule.normalize_key(from_key)
	var to_n := Rule.normalize_key(to_key)
	var result := _resolve_base(from_n, to_n, table, global_table)
	if not override.is_empty():
		_apply_override(result, override)
	return result


static func _resolve_base(
	from_n: StringName,
	to_n: StringName,
	table: Config,
	global_table: Config
) -> Dictionary:
	if table != null:
		var matched := _match_table_rules(table, from_n, to_n, false)
		if not matched.is_empty():
			return matched
		if table.use_default_override:
			return _build_result(
				table.default_blend_seconds,
				int(table.default_blend_curve),
				table.default_custom_curve,
				&"table_default",
				&"",
				&"",
				"角色表默认"
			)
	var resolved_global: Config = global_table if global_table != null else global_config()
	if resolved_global != null:
		if resolved_global != table:
			var matched_global := _match_table_rules(resolved_global, from_n, to_n, true)
			if not matched_global.is_empty():
				return matched_global
		return _build_result(
			resolved_global.default_blend_seconds,
			int(resolved_global.default_blend_curve),
			resolved_global.default_custom_curve,
			&"global_default",
			&"",
			&"",
			"全局默认"
		)
	return _build_result(
		FALLBACK_SECONDS,
		int(FALLBACK_CURVE),
		null,
		&"builtin_default",
		&"",
		&"",
		"内置默认"
	)


static func _match_table_rules(
	config: Config,
	from_n: StringName,
	to_n: StringName,
	is_global: bool
) -> Dictionary:
	if config == null or config.rules.is_empty():
		return {}
	if not from_n.is_empty() and not to_n.is_empty():
		var exact := config.find_rule(from_n, to_n)
		if exact != null:
			return _result_from_rule(
				exact,
				&"global_exact" if is_global else &"table_exact",
				from_n,
				to_n,
				("全局精确 %s → %s" if is_global else "精确规则 %s → %s") % [from_n, to_n]
			)
	if not to_n.is_empty():
		var any_to := config.find_rule(&"", to_n)
		if any_to != null:
			return _result_from_rule(
				any_to,
				&"global_any_to" if is_global else &"table_any_to",
				&"",
				to_n,
				("全局任意进入 * → %s" if is_global else "任意进入 * → %s") % to_n
			)
	if not from_n.is_empty():
		var from_any := config.find_rule(from_n, &"")
		if from_any != null:
			return _result_from_rule(
				from_any,
				&"global_from_any" if is_global else &"table_from_any",
				from_n,
				&"",
				("全局任意离开 %s → *" if is_global else "任意离开 %s → *") % from_n
			)
	var any_any := config.find_rule(&"", &"")
	if any_any != null:
		return _result_from_rule(
			any_any,
			&"global_any_any" if is_global else &"table_any_any",
			&"",
			&"",
			"全局通配 * → *" if is_global else "角色表通配 * → *"
		)
	return {}


static func _result_from_rule(
	rule: Rule,
	source: StringName,
	matched_from: StringName,
	matched_to: StringName,
	source_label: String
) -> Dictionary:
	return _build_result(
		rule.blend_seconds,
		int(rule.blend_curve),
		rule.custom_curve,
		source,
		matched_from,
		matched_to,
		source_label
	)


static func _build_result(
	seconds: float,
	curve_mode: int,
	custom_curve: Curve,
	source: StringName,
	matched_from: StringName,
	matched_to: StringName,
	source_label: String
) -> Dictionary:
	var safe_seconds := maxf(0.0, seconds) if is_finite(seconds) else FALLBACK_SECONDS
	var safe_curve := curve_mode if Rule.is_valid_curve(curve_mode) else int(FALLBACK_CURVE)
	var safe_custom: Curve = custom_curve if safe_curve == Rule.BlendCurve.CUSTOM else null
	return {
		"blend_seconds": safe_seconds,
		"blend_curve": safe_curve,
		"custom_curve": safe_custom,
		"source": source,
		"matched_from": matched_from,
		"matched_to": matched_to,
		"source_label": source_label,
	}


static func _apply_override(result: Dictionary, override: Dictionary) -> void:
	var overridden := false
	if override.has("blend_seconds"):
		var sec_val: Variant = override["blend_seconds"]
		if (sec_val is float or sec_val is int) and is_finite(float(sec_val)) and float(sec_val) >= 0.0:
			result["blend_seconds"] = float(sec_val)
			overridden = true
	var curve_overridden := false
	if override.has("blend_curve"):
		var curve_val: Variant = override["blend_curve"]
		if curve_val is int and Rule.is_valid_curve(curve_val):
			result["blend_curve"] = curve_val
			curve_overridden = true
			overridden = true
			if curve_val != Rule.BlendCurve.CUSTOM and not override.has("custom_curve"):
				result["custom_curve"] = null
	if override.has("custom_curve"):
		var custom_val: Variant = override["custom_curve"]
		if custom_val is Curve:
			result["custom_curve"] = custom_val
			if not curve_overridden:
				result["blend_curve"] = Rule.BlendCurve.CUSTOM
			overridden = true
		elif custom_val == null and curve_overridden and int(result["blend_curve"]) == Rule.BlendCurve.CUSTOM:
			result["custom_curve"] = null
	if overridden:
		result["source"] = &"override"
		result["matched_from"] = &""
		result["matched_to"] = &""
		result["source_label"] = "显式覆盖"
