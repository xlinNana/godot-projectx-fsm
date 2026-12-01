@tool
extends RefCounted
## Formats PXTransition condition rules into structured multi-line card models
## and measures their logical dimensions for label-aware curve routing and rendering.

const Rules = preload("res://addons/projectx_fsm/resources/transition_rules.gd")
const Rule = preload("res://addons/projectx_fsm/resources/conditions/transition_condition.gd")
const ValueCondition = preload("res://addons/projectx_fsm/resources/conditions/value_condition.gd")
const ConditionGroup = preload("res://addons/projectx_fsm/resources/conditions/condition_group.gd")
const TagBridge = preload("res://addons/projectx_fsm/editor/tag_bridge.gd")
const InputMapping = preload("res://addons/projectx_fsm/runtime/input_map.gd")
const SystemState = preload("res://addons/projectx_fsm/resources/behaviors/system_state.gd")

const OPERATORS := ["==", "!=", "<", "<=", ">", ">="]

const HEADER_FONT_SIZE: int = 11
const ROW_FONT_SIZE: int = 12
const BADGE_FONT_SIZE: int = 10
const PAD_X: float = 10.0
const PAD_Y: float = 6.0
const ROW_GAP: float = 3.0
const HEADER_DIVIDER_GAP: float = 6.0
const INDENT_STEP: float = 12.0
const BADGE_GAP: float = 8.0
const BADGE_PAD_X: float = 5.0
const MAX_ROW_TEXT_WIDTH: float = 236.0


static func build_card(edge: Resource, font: Font = null) -> Dictionary:
	var raw := format_transition(edge)
	return measure_card(raw, font)


static func format_transition(edge: Resource) -> Dictionary:
	if edge == null:
		return {
			"has_header": false,
			"header_left": "",
			"header_right": "",
			"inline_badge": "",
			"paused": true,
			"rows": [{"text": "无效转换", "indent": 0, "is_group": false, "bullet": false}],
		}
	var prio_val: int = int(edge.get("priority"))
	var prio_text: String = "优先级 %d" % prio_val if prio_val != 0 else ""
	var rules: Rules = edge.call("editable_rules") as Rules
	if rules == null or rules.conditions.is_empty():
		return {
			"has_header": false,
			"header_left": "",
			"header_right": "",
			"inline_badge": prio_text,
			"paused": true,
			"rows": [{"text": "未设条件（已暂停）", "indent": 0, "is_group": false, "bullet": false}],
		}

	if rules.conditions.size() == 1:
		var single: Resource = rules.conditions[0]
		if single is ConditionGroup:
			var group := single as ConditionGroup
			if group.mode == ConditionGroup.Mode.NOT and not group.negated and group.children.size() == 1 and not (group.children[0] is ConditionGroup):
				return {
					"has_header": false,
					"header_left": "",
					"header_right": "",
					"inline_badge": prio_text,
					"paused": false,
					"rows": [{"text": "非 · " + _format_leaf(group.children[0]), "indent": 0, "is_group": false, "bullet": false}],
				}
			var group_rows: Array[Dictionary] = []
			if group.children.is_empty():
				var empty_msg := "恒成立（空组合）" if group.mode == ConditionGroup.Mode.ALL else "未添加子条件"
				group_rows.append({"text": empty_msg, "indent": 0, "is_group": false, "bullet": true})
			else:
				_append_condition_rows(group.children, 0, group_rows)
			return {
				"has_header": true,
				"header_left": _group_header_text(group),
				"header_right": prio_text,
				"inline_badge": "",
				"paused": false,
				"rows": group_rows,
			}
		return {
			"has_header": false,
			"header_left": "",
			"header_right": "",
			"inline_badge": prio_text,
			"paused": false,
			"rows": [{"text": _format_leaf(single), "indent": 0, "is_group": false, "bullet": false}],
		}

	var multi_rows: Array[Dictionary] = []
	_append_condition_rows(rules.conditions, 0, multi_rows)
	return {
		"has_header": true,
		"header_left": "全部满足" if rules.mode == Rules.Mode.ALL else "任一满足",
		"header_right": prio_text,
		"inline_badge": "",
		"paused": false,
		"rows": multi_rows,
	}


static func _append_condition_rows(items: Array, indent: int, out_rows: Array[Dictionary]) -> void:
	for item in items:
		var res := item as Resource
		if res is ConditionGroup:
			var g := res as ConditionGroup
			if g.mode == ConditionGroup.Mode.NOT and not g.negated and g.children.size() == 1 and not (g.children[0] is ConditionGroup):
				out_rows.append({"text": "非 · " + _format_leaf(g.children[0]), "indent": indent, "is_group": false, "bullet": true})
			else:
				out_rows.append({"text": _group_header_text(g), "indent": indent, "is_group": true, "bullet": true})
				if g.children.is_empty():
					var empty_msg := "恒成立（空）" if g.mode == ConditionGroup.Mode.ALL else "未添加子条件"
					out_rows.append({"text": empty_msg, "indent": indent + 1, "is_group": false, "bullet": true})
				else:
					_append_condition_rows(g.children, indent + 1, out_rows)
		else:
			out_rows.append({"text": _format_leaf(res), "indent": indent, "is_group": false, "bullet": true})


static func _group_header_text(group: ConditionGroup) -> String:
	var base := "条件组合"
	match group.mode:
		ConditionGroup.Mode.ALL: base = "全部满足"
		ConditionGroup.Mode.ANY: base = "任一满足"
		ConditionGroup.Mode.NOT: base = "非（不满足）"
	return "!" + base if group.negated else base


static func _format_leaf(condition: Resource) -> String:
	if condition == null:
		return "无效条件"
	var text := _format_leaf_raw(condition)
	return "!" + text if bool(condition.get("negated")) else text


static func _format_leaf_raw(condition: Resource) -> String:
	if condition is Rule:
		var rule := condition as Rule
		match rule.kind:
			Rule.Kind.ACTION_COMPLETED:
				return "动作完成时"
			Rule.Kind.EVENT:
				var ev := String(rule.event_name)
				return "收到事件 · " + (ev if not ev.is_empty() else "未填事件")
			Rule.Kind.CONTINUOUS:
				return "持续检查"
			Rule.Kind.SYSTEM_STATE:
				var st_idx := int(rule.required_state)
				var st_name: String = SystemState.state_name(st_idx) if SystemState.is_valid(st_idx) else "未知状态"
				return "系统状态 · " + st_name
			Rule.Kind.ACTION_PHASE:
				var phase_names := rule.selected_phase_names()
				if phase_names.is_empty():
					return "动作阶段 · 未选阶段"
				return "动作阶段 · " + " / ".join(phase_names)
			Rule.Kind.ACTION_TAG:
				var raw_tag := String(rule.required_tag)
				if raw_tag.is_empty():
					return "存在TAG · 未选TAG"
				var resolved := TagBridge.tag_name(rule.required_tag)
				return "存在TAG · " + (resolved if not resolved.is_empty() else "失效TAG (%s)" % raw_tag)
			Rule.Kind.INPUT_PRESSED:
				if rule.input_action.is_empty():
					return "按键按下 · 未选按键"
				if not InputMapping.has_action(rule.input_action):
					return "按键按下 · 未知按键 (%s)" % rule.input_action
				return "按键按下 · %s (%s)" % [
					InputMapping.get_action_display_name(rule.input_action),
					InputMapping.format_action_bindings(rule.input_action),
				]
			Rule.Kind.ON_GROUND:
				return "当前处于地面"
			Rule.Kind.GROUND_DISTANCE:
				var op_idx := int(rule.ground_distance_operator)
				var op_str: String = OPERATORS[op_idx] if op_idx >= 0 and op_idx < OPERATORS.size() else ">="
				return "距离地面高度 %s %s 米" % [op_str, _format_float(rule.ground_distance)]
			Rule.Kind.PLAYBACK_DURATION:
				var op_idx := int(rule.playback_duration_operator)
				var op_str: String = OPERATORS[op_idx] if op_idx >= 0 and op_idx < OPERATORS.size() else ">"
				if rule.playback_duration_mode == Rule.PlaybackDurationMode.PERCENTAGE:
					return "动画播放时长 %s %s (%d%%)" % [op_str, _format_float(rule.playback_duration), roundi(rule.playback_duration * 100.0)]
				return "动画播放时长 %s %s 秒" % [op_str, _format_float(rule.playback_duration)]
		return "未知条件"

	if condition is ValueCondition:
		var vc := condition as ValueCondition
		var key_str := String(vc.key)
		var lhs := ""
		match vc.source:
			ValueCondition.Source.PARAMETER:
				lhs = key_str if not key_str.is_empty() else "未填黑板键"
			ValueCondition.Source.EVENT_PAYLOAD:
				lhs = "事件." + (key_str if not key_str.is_empty() else "未填参数")
			ValueCondition.Source.ACTION_TAG:
				lhs = "标签." + (key_str if not key_str.is_empty() else "未填标签")
			_:
				lhs = key_str if not key_str.is_empty() else "参数"
		if vc.operator == ValueCondition.Operator.EXISTS:
			if vc.source == ValueCondition.Source.ACTION_TAG:
				return "动作标签 · " + (key_str if not key_str.is_empty() else "未填标签")
			return lhs + " 已存在"
		var op_idx := int(vc.operator)
		var op_str: String = OPERATORS[op_idx] if op_idx >= 0 and op_idx < OPERATORS.size() else "=="
		var rhs := ""
		match vc.value_type:
			ValueCondition.ValueType.BOOL:
				rhs = "true" if vc.bool_value else "false"
			ValueCondition.ValueType.INT:
				rhs = str(vc.int_value)
			ValueCondition.ValueType.FLOAT:
				rhs = _format_float(vc.float_value)
			ValueCondition.ValueType.STRING:
				rhs = "\"%s\"" % vc.string_value
		return "%s %s %s" % [lhs, op_str, rhs]

	return condition.resource_name if not condition.resource_name.is_empty() else "自定义条件"


static func _format_float(value: float) -> String:
	if not is_finite(value):
		return str(value)
	if is_equal_approx(value, roundf(value)):
		return str(int(roundf(value)))
	var text := String.num(snappedf(value, 0.0001), 4)
	while text.contains(".") and (text.ends_with("0") or text.ends_with(".")):
		var ends_dot := text.ends_with(".")
		text = text.left(text.length() - 1)
		if ends_dot:
			break
	return "0" if text == "-0" or text.is_empty() else text


static func measure_card(model: Dictionary, font: Font = null) -> Dictionary:
	var use_font: Font = font if font != null else ThemeDB.fallback_font
	var out := model.duplicate(true)
	var header_h := ceilf(use_font.get_height(HEADER_FONT_SIZE))
	var row_h := ceilf(use_font.get_height(ROW_FONT_SIZE))
	var content_w: float = 48.0

	var has_header: bool = bool(out.get("has_header", false))
	var header_left: String = String(out.get("header_left", ""))
	var header_right: String = String(out.get("header_right", ""))
	var inline_badge: String = String(out.get("inline_badge", ""))

	if has_header:
		var hw := use_font.get_string_size(header_left, HORIZONTAL_ALIGNMENT_LEFT, -1, HEADER_FONT_SIZE).x
		if not header_right.is_empty():
			hw += BADGE_GAP + use_font.get_string_size(header_right, HORIZONTAL_ALIGNMENT_LEFT, -1, BADGE_FONT_SIZE).x + BADGE_PAD_X * 2.0
		content_w = maxf(content_w, hw)

	var rows: Array = out.get("rows", [])
	var measured_rows: Array[Dictionary] = []
	for i in range(rows.size()):
		var row: Dictionary = rows[i]
		var indent_px := float(int(row.get("indent", 0))) * INDENT_STEP
		var prefix := "· " if bool(row.get("bullet", false)) else ""
		var full_text := prefix + String(row.get("text", ""))
		var display_text := _elide_text(use_font, full_text, ROW_FONT_SIZE, MAX_ROW_TEXT_WIDTH - indent_px)
		var rw := indent_px + use_font.get_string_size(display_text, HORIZONTAL_ALIGNMENT_LEFT, -1, ROW_FONT_SIZE).x
		if i == 0 and not has_header and not inline_badge.is_empty():
			rw += BADGE_GAP + use_font.get_string_size(inline_badge, HORIZONTAL_ALIGNMENT_LEFT, -1, BADGE_FONT_SIZE).x + BADGE_PAD_X * 2.0
		content_w = maxf(content_w, rw)
		var r_copy := row.duplicate()
		r_copy["display_text"] = display_text
		r_copy["full_text"] = full_text
		measured_rows.append(r_copy)

	var total_h := PAD_Y * 2.0
	if has_header:
		total_h += header_h + HEADER_DIVIDER_GAP
	if not measured_rows.is_empty():
		total_h += float(measured_rows.size()) * row_h + float(measured_rows.size() - 1) * ROW_GAP

	out["rows"] = measured_rows
	out["header_height"] = header_h
	out["row_height"] = row_h
	out["size"] = Vector2(ceilf(content_w + PAD_X * 2.0), ceilf(total_h))
	return out


static func _elide_text(font: Font, text: String, font_size: int, max_width: float) -> String:
	if max_width <= 24.0:
		return text
	if font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x <= max_width:
		return text
	var ellipsis := "…"
	var low := 1
	var high := text.length()
	var best := ellipsis
	while low <= high:
		var mid := int((low + high) / 2)
		var candidate := text.left(mid) + ellipsis
		if font.get_string_size(candidate, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x <= max_width:
			best = candidate
			low = mid + 1
		else:
			high = mid - 1
	return best
