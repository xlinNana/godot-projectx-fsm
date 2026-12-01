@tool
class_name PXInputMap
extends RefCounted
## Project-wide logical input action mapping table with runtime player rebinding support.
## Developer defaults live in res://data/projectx_input_map.json.
## Player runtime overrides live in user://projectx_input_bindings.json.

const DEFAULT_DATA_PATH := "res://data/projectx_input_map.json"
const DEFAULT_USER_OVERRIDE_PATH := "user://projectx_input_bindings.json"
const FORMAT_VERSION := 1

const ACTION_NORMAL_ATTACK := &"normal_attack"
const ACTION_JUMP := &"jump"
const ACTION_DODGE := &"dodge"

const MOUSE_BUTTON_NAMES := {
	MOUSE_BUTTON_LEFT: "鼠标左键",
	MOUSE_BUTTON_RIGHT: "鼠标右键",
	MOUSE_BUTTON_MIDDLE: "鼠标中键",
	MOUSE_BUTTON_WHEEL_UP: "滚轮上滑",
	MOUSE_BUTTON_WHEEL_DOWN: "滚轮下滑",
	MOUSE_BUTTON_WHEEL_LEFT: "滚轮左拨",
	MOUSE_BUTTON_WHEEL_RIGHT: "滚轮右拨",
	MOUSE_BUTTON_XBUTTON1: "鼠标侧键1",
	MOUSE_BUTTON_XBUTTON2: "鼠标侧键2",
}

const JOY_BUTTON_NAMES := {
	JOY_BUTTON_A: "手柄 A / ×",
	JOY_BUTTON_B: "手柄 B / ○",
	JOY_BUTTON_X: "手柄 X / □",
	JOY_BUTTON_Y: "手柄 Y / △",
	JOY_BUTTON_BACK: "手柄 Back",
	JOY_BUTTON_GUIDE: "手柄 Guide",
	JOY_BUTTON_START: "手柄 Start",
	JOY_BUTTON_LEFT_STICK: "手柄 L3",
	JOY_BUTTON_RIGHT_STICK: "手柄 R3",
	JOY_BUTTON_LEFT_SHOULDER: "手柄 LB / L1",
	JOY_BUTTON_RIGHT_SHOULDER: "手柄 RB / R1",
	JOY_BUTTON_DPAD_UP: "手柄 方向上",
	JOY_BUTTON_DPAD_DOWN: "手柄 方向下",
	JOY_BUTTON_DPAD_LEFT: "手柄 方向左",
	JOY_BUTTON_DPAD_RIGHT: "手柄 方向右",
}

const JOY_AXIS_NAMES := {
	JOY_AXIS_LEFT_X: "左摇杆 X",
	JOY_AXIS_LEFT_Y: "左摇杆 Y",
	JOY_AXIS_RIGHT_X: "右摇杆 X",
	JOY_AXIS_RIGHT_Y: "右摇杆 Y",
	JOY_AXIS_TRIGGER_LEFT: "手柄 LT / L2",
	JOY_AXIS_TRIGGER_RIGHT: "手柄 RT / R2",
}

const SPECIAL_KEY_NAMES := {
	KEY_SPACE: "Space",
	KEY_SHIFT: "Shift",
	KEY_CTRL: "Ctrl",
	KEY_ALT: "Alt",
	KEY_TAB: "Tab",
	KEY_ENTER: "Enter",
	KEY_KP_ENTER: "小键盘 Enter",
	KEY_ESCAPE: "Esc",
	KEY_BACKSPACE: "Backspace",
	KEY_CAPSLOCK: "CapsLock",
	KEY_UP: "↑",
	KEY_DOWN: "↓",
	KEY_LEFT: "←",
	KEY_RIGHT: "→",
}

static var storage_path: String = DEFAULT_DATA_PATH
static var user_override_path: String = DEFAULT_USER_OVERRIDE_PATH
static var _loaded_path: String = ""
static var _loaded_modified: int = -1
static var _loaded: bool = false
static var _default_actions: Array[Dictionary] = []
static var _user_overrides: Dictionary = {}
static var _runtime_initialized: bool = false
static var _last_error: String = ""
static var _revision: int = 0


static func builtin_default_actions() -> Array[Dictionary]:
	return [
		{
			"id": String(ACTION_NORMAL_ATTACK),
			"display_name": "普攻",
			"bindings": [
				{"type": "mouse_button", "button_index": MOUSE_BUTTON_LEFT},
			],
		},
		{
			"id": String(ACTION_JUMP),
			"display_name": "跳跃",
			"bindings": [
				{"type": "key", "physical_keycode": KEY_SPACE, "key_name": "Space"},
			],
		},
		{
			"id": String(ACTION_DODGE),
			"display_name": "闪避",
			"bindings": [
				{"type": "key", "physical_keycode": KEY_SHIFT, "key_name": "Shift"},
			],
		},
	]


static func default_action_id() -> StringName:
	var actions := get_actions()
	if not actions.is_empty():
		return StringName(actions[0].get("id", String(ACTION_NORMAL_ATTACK)))
	return ACTION_NORMAL_ATTACK


static func get_last_error() -> String:
	return _last_error


static func get_revision() -> int:
	return _revision


static func reload_mapping() -> bool:
	_loaded = false
	var ok := _load_defaults()
	if not Engine.is_editor_hint() and _runtime_initialized:
		sync_to_godot_input_map()
	return ok


static func reset_state_for_tests() -> void:
	storage_path = DEFAULT_DATA_PATH
	user_override_path = DEFAULT_USER_OVERRIDE_PATH
	_loaded_path = ""
	_loaded_modified = -1
	_loaded = false
	_default_actions.clear()
	_user_overrides.clear()
	_runtime_initialized = false
	_last_error = ""
	_revision += 1


## Ensures defaults and saved player overrides are loaded and synced into Godot's InputMap.
static func ensure_runtime_loaded() -> void:
	_load_defaults()
	if Engine.is_editor_hint():
		return
	if not _runtime_initialized:
		_runtime_initialized = true
		load_user_overrides(user_override_path)
	sync_to_godot_input_map()


## Returns effective actions. In the editor this is the developer default table;
## at runtime this merges player overrides on top of defaults.
static func get_actions() -> Array[Dictionary]:
	_load_defaults()
	var result: Array[Dictionary] = []
	var apply_overrides := not Engine.is_editor_hint()
	for action in _default_actions:
		var copy: Dictionary = action.duplicate(true)
		var id_str: String = String(copy.get("id", ""))
		if apply_overrides and _user_overrides.has(id_str):
			copy["bindings"] = _user_overrides[id_str].duplicate(true)
			copy["customized"] = true
		else:
			copy["customized"] = false
		result.append(copy)
	return result


static func get_default_actions() -> Array[Dictionary]:
	_load_defaults()
	return _default_actions.duplicate(true)


static func get_action(action_id: StringName) -> Dictionary:
	var target := String(action_id)
	if target.is_empty():
		return {}
	for action in get_actions():
		if String(action.get("id", "")) == target:
			return action
	return {}


static func has_action(action_id: StringName) -> bool:
	return not get_action(action_id).is_empty()


static func get_action_display_name(action_id: StringName) -> String:
	var action := get_action(action_id)
	if action.is_empty():
		return String(action_id)
	var label := String(action.get("display_name", ""))
	return label if not label.is_empty() else String(action_id)


static func get_bindings(action_id: StringName) -> Array[Dictionary]:
	var action := get_action(action_id)
	var result: Array[Dictionary] = []
	if action.is_empty():
		return result
	var raw: Variant = action.get("bindings", [])
	if raw is Array:
		for item in raw:
			if item is Dictionary:
				result.append(item.duplicate(true))
	return result


static func get_input_events(action_id: StringName) -> Array[InputEvent]:
	var events: Array[InputEvent] = []
	for binding in get_bindings(action_id):
		var ev := binding_to_event(binding)
		if ev != null:
			events.append(ev)
	return events


static func is_action_customized(action_id: StringName) -> bool:
	return _user_overrides.has(String(action_id))


## Developer config API (saves to res://data/projectx_input_map.json).
static func set_default_bindings(action_id: StringName, bindings: Array) -> bool:
	_load_defaults()
	var normalized := _normalize_binding_list(bindings)
	if not _last_error.is_empty():
		return false
	var target := String(action_id)
	var proposed := _default_actions.duplicate(true)
	var found := false
	for action in proposed:
		if String(action.get("id", "")) == target:
			action["bindings"] = normalized
			found = true
			break
	if not found:
		_last_error = "未找到按键动作：%s" % target
		return false
	return _save_defaults(proposed)


static func add_default_binding(action_id: StringName, binding: Dictionary) -> bool:
	_load_defaults()
	var normalized := normalize_binding(binding)
	if normalized.is_empty():
		_last_error = "无效的按键绑定。"
		return false
	var target := String(action_id)
	var proposed := _default_actions.duplicate(true)
	var found := false
	for action in proposed:
		if String(action.get("id", "")) == target:
			var list: Array = action.get("bindings", [])
			for existing in list:
				if bindings_equal(existing, normalized):
					_last_error = ""
					return true
			list.append(normalized)
			action["bindings"] = list
			found = true
			break
	if not found:
		_last_error = "未找到按键动作：%s" % target
		return false
	return _save_defaults(proposed)


static func replace_default_binding(action_id: StringName, index: int, binding: Dictionary) -> bool:
	_load_defaults()
	var normalized := normalize_binding(binding)
	if normalized.is_empty():
		_last_error = "无效的按键绑定。"
		return false
	var target := String(action_id)
	var proposed := _default_actions.duplicate(true)
	var found := false
	for action in proposed:
		if String(action.get("id", "")) == target:
			var list: Array = action.get("bindings", [])
			if index < 0 or index >= list.size():
				_last_error = "按键槽位索引超出范围。"
				return false
			# Remove duplicate if the new binding already exists in another slot.
			var deduped: Array = []
			for i in range(list.size()):
				if i == index:
					deduped.append(normalized)
				elif not bindings_equal(list[i], normalized):
					deduped.append(list[i])
			action["bindings"] = deduped
			found = true
			break
	if not found:
		_last_error = "未找到按键动作：%s" % target
		return false
	return _save_defaults(proposed)


static func remove_default_binding(action_id: StringName, index: int) -> bool:
	_load_defaults()
	var target := String(action_id)
	var proposed := _default_actions.duplicate(true)
	var found := false
	for action in proposed:
		if String(action.get("id", "")) == target:
			var list: Array = action.get("bindings", [])
			if index < 0 or index >= list.size():
				_last_error = "按键槽位索引超出范围。"
				return false
			list.remove_at(index)
			action["bindings"] = list
			found = true
			break
	if not found:
		_last_error = "未找到按键动作：%s" % target
		return false
	return _save_defaults(proposed)


static func reset_default_action(action_id: StringName) -> bool:
	var target := String(action_id)
	for builtin in builtin_default_actions():
		if String(builtin.get("id", "")) == target:
			return set_default_bindings(action_id, builtin.get("bindings", []))
	_last_error = "未找到内置默认动作：%s" % target
	return false


static func reset_all_to_builtin_defaults() -> bool:
	return _save_defaults(builtin_default_actions())


static func restore_defaults_table(actions: Array) -> bool:
	var proposed: Array[Dictionary] = []
	for item in actions:
		if not item is Dictionary:
			_last_error = "按键映射数据无效。"
			return false
		proposed.append(item.duplicate(true))
	return _save_defaults(proposed)


## Player runtime rebinding API (saves to user:// and immediately updates Godot InputMap).
static func load_user_overrides(path: String = "") -> bool:
	_last_error = ""
	var target_path := path if not path.is_empty() else user_override_path
	_user_overrides.clear()
	if not FileAccess.file_exists(target_path):
		return true
	var file := FileAccess.open(target_path, FileAccess.READ)
	if file == null:
		_last_error = "无法读取玩家改键配置：%s" % error_string(FileAccess.get_open_error())
		return false
	var json := JSON.new()
	if json.parse(file.get_as_text()) != OK:
		_last_error = "玩家改键配置解析失败（第 %d 行）：%s" % [json.get_error_line(), json.get_error_message()]
		return false
	var data: Variant = json.data
	if not data is Dictionary:
		_last_error = "玩家改键配置格式无效。"
		return false
	var version: Variant = data.get("version")
	if typeof(version) not in [TYPE_INT, TYPE_FLOAT] or float(version) != float(FORMAT_VERSION):
		_last_error = "玩家改键配置版本不受支持。"
		return false
	var raw_overrides: Variant = data.get("overrides", {})
	if not raw_overrides is Dictionary:
		_last_error = "玩家改键配置缺少 overrides 字段。"
		return false
	_load_defaults()
	for raw_id in raw_overrides:
		var action_id := StringName(raw_id)
		if not _has_default_action(action_id):
			continue
		var raw_bindings: Variant = raw_overrides[raw_id]
		if not raw_bindings is Array:
			continue
		var normalized := _normalize_binding_list(raw_bindings)
		if _last_error.is_empty():
			_user_overrides[String(action_id)] = normalized
	_revision += 1
	if not Engine.is_editor_hint():
		sync_to_godot_input_map()
	return true


static func save_user_overrides(path: String = "") -> bool:
	_last_error = ""
	var target_path := path if not path.is_empty() else user_override_path
	var payload := {
		"version": FORMAT_VERSION,
		"overrides": _user_overrides,
	}
	return _write_json_atomic(target_path, payload, "玩家改键配置")


static func rebind_action(action_id: StringName, bindings: Array, auto_save: bool = true) -> bool:
	_load_defaults()
	if not _has_default_action(action_id):
		_last_error = "未知的按键动作：%s" % action_id
		return false
	var normalized := _normalize_binding_list(bindings)
	if not _last_error.is_empty():
		return false
	_user_overrides[String(action_id)] = normalized
	_revision += 1
	if not Engine.is_editor_hint():
		sync_to_godot_input_map()
	if auto_save:
		return save_user_overrides()
	return true


static func rebind_action_from_event(action_id: StringName, event: InputEvent, slot_index: int = 0, auto_save: bool = true) -> bool:
	var binding := binding_from_event(event)
	if binding.is_empty():
		_last_error = "该输入事件不支持作为按键绑定。"
		return false
	var current := get_bindings(action_id)
	var updated: Array = []
	for item in current:
		updated.append(item)
	if slot_index >= 0 and slot_index < updated.size():
		updated[slot_index] = binding
	else:
		updated.append(binding)
	return rebind_action(action_id, updated, auto_save)


static func reset_action_to_default(action_id: StringName, auto_save: bool = true) -> bool:
	_user_overrides.erase(String(action_id))
	_revision += 1
	if not Engine.is_editor_hint():
		sync_to_godot_input_map()
	if auto_save:
		return save_user_overrides()
	return true


static func reset_all_user_overrides(auto_save: bool = true) -> bool:
	_user_overrides.clear()
	_revision += 1
	if not Engine.is_editor_hint():
		sync_to_godot_input_map()
	if auto_save:
		return save_user_overrides()
	return true


static func sync_to_godot_input_map() -> void:
	for action in get_actions():
		var action_name := StringName(action.get("id", ""))
		if action_name.is_empty():
			continue
		if not InputMap.has_action(action_name):
			InputMap.add_action(action_name, 0.5)
		else:
			InputMap.action_erase_events(action_name)
		for binding in action.get("bindings", []):
			var ev := binding_to_event(binding)
			if ev != null:
				InputMap.action_add_event(action_name, ev)


static func binding_from_event(event: InputEvent) -> Dictionary:
	if event == null:
		return {}
	if event is InputEventKey:
		var key_ev := event as InputEventKey
		var code: int = key_ev.physical_keycode if key_ev.physical_keycode != KEY_NONE else key_ev.keycode
		if code == KEY_NONE:
			return {}
		return {
			"type": "key",
			"physical_keycode": code,
			"key_name": OS.get_keycode_string(code),
		}
	if event is InputEventMouseButton:
		var mouse_ev := event as InputEventMouseButton
		if mouse_ev.button_index <= 0:
			return {}
		return {
			"type": "mouse_button",
			"button_index": int(mouse_ev.button_index),
		}
	if event is InputEventJoypadButton:
		var joy_btn := event as InputEventJoypadButton
		if joy_btn.button_index < 0:
			return {}
		return {
			"type": "joypad_button",
			"button_index": int(joy_btn.button_index),
		}
	if event is InputEventJoypadMotion:
		var joy_axis := event as InputEventJoypadMotion
		if joy_axis.axis < 0 or absf(joy_axis.axis_value) < 0.5:
			return {}
		return {
			"type": "joypad_motion",
			"axis": int(joy_axis.axis),
			"axis_value": 1.0 if joy_axis.axis_value > 0.0 else -1.0,
		}
	return {}


static func binding_to_event(binding: Dictionary) -> InputEvent:
	var norm := normalize_binding(binding)
	if norm.is_empty():
		return null
	match String(norm.get("type", "")):
		"key":
			var ev := InputEventKey.new()
			ev.physical_keycode = int(norm.get("physical_keycode", KEY_NONE)) as Key
			return ev
		"mouse_button":
			var ev := InputEventMouseButton.new()
			ev.button_index = int(norm.get("button_index", 0)) as MouseButton
			return ev
		"joypad_button":
			var ev := InputEventJoypadButton.new()
			ev.button_index = int(norm.get("button_index", 0)) as JoyButton
			return ev
		"joypad_motion":
			var ev := InputEventJoypadMotion.new()
			ev.axis = int(norm.get("axis", 0)) as JoyAxis
			ev.axis_value = float(norm.get("axis_value", 1.0))
			return ev
	return null


static func normalize_binding(binding: Variant) -> Dictionary:
	if not binding is Dictionary:
		return {}
	var kind := String(binding.get("type", ""))
	match kind:
		"key":
			var code := int(binding.get("physical_keycode", 0))
			if code <= 0:
				var key_name := String(binding.get("key_name", ""))
				if not key_name.is_empty():
					code = int(OS.find_keycode_from_string(key_name))
			if code <= 0:
				return {}
			return {
				"type": "key",
				"physical_keycode": code,
				"key_name": OS.get_keycode_string(code),
			}
		"mouse_button":
			var button_index := int(binding.get("button_index", 0))
			if button_index <= 0:
				return {}
			return {
				"type": "mouse_button",
				"button_index": button_index,
			}
		"joypad_button":
			var button_index := int(binding.get("button_index", -1))
			if button_index < 0:
				return {}
			return {
				"type": "joypad_button",
				"button_index": button_index,
			}
		"joypad_motion":
			var axis := int(binding.get("axis", -1))
			var axis_value := float(binding.get("axis_value", 0.0))
			if axis < 0 or is_zero_approx(axis_value):
				return {}
			return {
				"type": "joypad_motion",
				"axis": axis,
				"axis_value": 1.0 if axis_value > 0.0 else -1.0,
			}
	return {}


static func bindings_equal(a: Variant, b: Variant) -> bool:
	var na := normalize_binding(a)
	var nb := normalize_binding(b)
	if na.is_empty() or nb.is_empty():
		return false
	if na.get("type") != nb.get("type"):
		return false
	match String(na.get("type", "")):
		"key":
			return int(na.get("physical_keycode", 0)) == int(nb.get("physical_keycode", 0))
		"mouse_button", "joypad_button":
			return int(na.get("button_index", -1)) == int(nb.get("button_index", -1))
		"joypad_motion":
			return int(na.get("axis", -1)) == int(nb.get("axis", -1)) and is_equal_approx(float(na.get("axis_value", 0.0)), float(nb.get("axis_value", 0.0)))
	return false


static func binding_key(binding: Dictionary) -> String:
	var norm := normalize_binding(binding)
	if norm.is_empty():
		return ""
	match String(norm.get("type", "")):
		"key":
			return "key:%d" % int(norm.get("physical_keycode", 0))
		"mouse_button":
			return "mouse:%d" % int(norm.get("button_index", 0))
		"joypad_button":
			return "joy_btn:%d" % int(norm.get("button_index", 0))
		"joypad_motion":
			return "joy_axis:%d:%d" % [int(norm.get("axis", 0)), 1 if float(norm.get("axis_value", 1.0)) > 0.0 else -1]
	return ""


static func format_binding(binding: Dictionary) -> String:
	var norm := normalize_binding(binding)
	if norm.is_empty():
		return "无效按键"
	match String(norm.get("type", "")):
		"key":
			var code := int(norm.get("physical_keycode", 0))
			if SPECIAL_KEY_NAMES.has(code):
				return SPECIAL_KEY_NAMES[code]
			var name := OS.get_keycode_string(code)
			return name if not name.is_empty() else "Key(%d)" % code
		"mouse_button":
			var btn := int(norm.get("button_index", 0))
			return MOUSE_BUTTON_NAMES.get(btn, "鼠标按键 %d" % btn)
		"joypad_button":
			var btn := int(norm.get("button_index", 0))
			return JOY_BUTTON_NAMES.get(btn, "手柄按键 %d" % btn)
		"joypad_motion":
			var axis := int(norm.get("axis", 0))
			var sign_str := "+" if float(norm.get("axis_value", 1.0)) > 0.0 else "-"
			if axis == JOY_AXIS_TRIGGER_LEFT or axis == JOY_AXIS_TRIGGER_RIGHT:
				return JOY_AXIS_NAMES[axis]
			var axis_label: String = JOY_AXIS_NAMES.get(axis, "手柄轴 %d" % axis)
			return "%s %s" % [axis_label, sign_str]
	return "未知按键"


static func format_action_bindings(action_id: StringName) -> String:
	var bindings := get_bindings(action_id)
	if bindings.is_empty():
		return "未绑定"
	var parts := PackedStringArray()
	for binding in bindings:
		parts.append(format_binding(binding))
	return " / ".join(parts)


static func format_action_with_bindings(action_id: StringName) -> String:
	var label := get_action_display_name(action_id)
	var keys := format_action_bindings(action_id)
	return "%s（%s）" % [label, keys]


static func event_matches_binding(event: InputEvent, binding: Dictionary, allow_echo: bool = false) -> bool:
	if event == null:
		return false
	if not allow_echo and event.is_echo():
		return false
	var norm := normalize_binding(binding)
	if norm.is_empty():
		return false
	match String(norm.get("type", "")):
		"key":
			if not event is InputEventKey:
				return false
			var key_ev := event as InputEventKey
			if not key_ev.pressed:
				return false
			var expected := int(norm.get("physical_keycode", 0))
			if key_ev.physical_keycode != KEY_NONE:
				return int(key_ev.physical_keycode) == expected
			return int(key_ev.keycode) == expected
		"mouse_button":
			if not event is InputEventMouseButton:
				return false
			var mouse_ev := event as InputEventMouseButton
			return mouse_ev.pressed and int(mouse_ev.button_index) == int(norm.get("button_index", 0))
		"joypad_button":
			if not event is InputEventJoypadButton:
				return false
			var joy_btn := event as InputEventJoypadButton
			return joy_btn.pressed and int(joy_btn.button_index) == int(norm.get("button_index", -1))
		"joypad_motion":
			if not event is InputEventJoypadMotion:
				return false
			var joy_axis := event as InputEventJoypadMotion
			var expected_sign := float(norm.get("axis_value", 1.0))
			return int(joy_axis.axis) == int(norm.get("axis", -1)) and (joy_axis.axis_value * expected_sign) >= 0.5
	return false


static func event_matches_action(event: InputEvent, action_id: StringName, allow_echo: bool = false) -> bool:
	if event == null or action_id.is_empty():
		return false
	if event is InputEventAction:
		var act_ev := event as InputEventAction
		return act_ev.pressed and act_ev.action == action_id and has_action(action_id)
	for binding in get_bindings(action_id):
		if event_matches_binding(event, binding, allow_echo):
			return true
	return false


static func find_matching_actions(event: InputEvent, allow_echo: bool = false) -> Array[StringName]:
	var matched: Array[StringName] = []
	if event == null:
		return matched
	if event is InputEventAction:
		var act_ev := event as InputEventAction
		if act_ev.pressed and has_action(act_ev.action):
			matched.append(act_ev.action)
		return matched
	for action in get_actions():
		var action_id := StringName(action.get("id", ""))
		for binding in action.get("bindings", []):
			if event_matches_binding(event, binding, allow_echo):
				if not matched.has(action_id):
					matched.append(action_id)
				break
	return matched


## Returns a dictionary of {binding_key: {"label": String, "actions": Array[String]}}
## for bindings shared by 2 or more actions.
static func find_conflicts() -> Dictionary:
	var usage := {}
	for action in get_actions():
		var display := String(action.get("display_name", action.get("id", "")))
		for binding in action.get("bindings", []):
			var bkey := binding_key(binding)
			if bkey.is_empty():
				continue
			if not usage.has(bkey):
				usage[bkey] = {"label": format_binding(binding), "actions": []}
			var list: Array = usage[bkey]["actions"]
			if not list.has(display):
				list.append(display)
	var conflicts := {}
	for bkey in usage:
		if usage[bkey]["actions"].size() >= 2:
			conflicts[bkey] = usage[bkey]
	return conflicts


static func _has_default_action(action_id: StringName) -> bool:
	var target := String(action_id)
	for action in _default_actions:
		if String(action.get("id", "")) == target:
			return true
	return false


static func _load_defaults() -> bool:
	var exists := FileAccess.file_exists(storage_path)
	var modified := int(FileAccess.get_modified_time(storage_path)) if exists else 0
	if _loaded and _loaded_path == storage_path and _loaded_modified == modified:
		return true
	_loaded = true
	_loaded_path = storage_path
	_loaded_modified = modified
	_last_error = ""
	if not exists:
		_default_actions = builtin_default_actions()
		return true
	var file := FileAccess.open(storage_path, FileAccess.READ)
	if file == null:
		_last_error = "无法读取按键映射表：%s" % error_string(FileAccess.get_open_error())
		_default_actions = builtin_default_actions()
		return false
	var json := JSON.new()
	if json.parse(file.get_as_text()) != OK:
		_last_error = "按键映射表解析失败（第 %d 行）：%s" % [json.get_error_line(), json.get_error_message()]
		_default_actions = builtin_default_actions()
		return false
	var data: Variant = json.data
	if not data is Dictionary:
		_last_error = "按键映射表格式无效。"
		_default_actions = builtin_default_actions()
		return false
	var version: Variant = data.get("version")
	if typeof(version) not in [TYPE_INT, TYPE_FLOAT] or float(version) != float(FORMAT_VERSION) or not data.get("actions") is Array:
		_last_error = "按键映射表格式或版本不受支持。"
		_default_actions = builtin_default_actions()
		return false
	var parsed := _parse_and_merge_actions(data.actions)
	if parsed.is_empty():
		_default_actions = builtin_default_actions()
		return false
	_default_actions = parsed
	return true


static func _parse_and_merge_actions(raw_actions: Array) -> Array[Dictionary]:
	var by_id := {}
	var order: Array[String] = []
	for item in raw_actions:
		if not item is Dictionary:
			_last_error = "按键映射表包含无效条目。"
			return []
		var id_str := String(item.get("id", "")).strip_edges()
		if id_str.is_empty() or by_id.has(id_str):
			_last_error = "按键映射表包含空或重复的动作 ID。"
			return []
		var display := String(item.get("display_name", id_str)).strip_edges()
		if display.is_empty():
			display = id_str
		var raw_bindings: Variant = item.get("bindings", [])
		if not raw_bindings is Array:
			_last_error = "动作 %s 的 bindings 必须为数组。" % id_str
			return []
		var bindings := _normalize_binding_list(raw_bindings)
		if not _last_error.is_empty():
			return []
		by_id[id_str] = {
			"id": id_str,
			"display_name": display,
			"bindings": bindings,
		}
		order.append(id_str)
	# Ensure all built-in open actions are always present.
	var result: Array[Dictionary] = []
	var seen := {}
	for builtin in builtin_default_actions():
		var bid := String(builtin.get("id", ""))
		if by_id.has(bid):
			result.append(by_id[bid])
		else:
			result.append(builtin)
		seen[bid] = true
	for id_str in order:
		if not seen.has(id_str):
			result.append(by_id[id_str])
	return result


static func _normalize_binding_list(raw_bindings: Array) -> Array[Dictionary]:
	_last_error = ""
	var result: Array[Dictionary] = []
	for raw in raw_bindings:
		var norm := normalize_binding(raw)
		if norm.is_empty():
			_last_error = "按键映射包含无效的绑定条目。"
			return []
		var duplicate := false
		for existing in result:
			if bindings_equal(existing, norm):
				duplicate = true
				break
		if not duplicate:
			result.append(norm)
	return result


static func _save_defaults(actions: Array[Dictionary]) -> bool:
	_last_error = ""
	var validated := _parse_and_merge_actions(actions)
	if validated.is_empty():
		return false
	var payload := {
		"version": FORMAT_VERSION,
		"actions": validated,
	}
	if not _write_json_atomic(storage_path, payload, "按键映射表"):
		return false
	_default_actions = validated.duplicate(true)
	_loaded = true
	_loaded_path = storage_path
	_loaded_modified = int(FileAccess.get_modified_time(storage_path))
	_revision += 1
	if not Engine.is_editor_hint():
		sync_to_godot_input_map()
	return true


static func _write_json_atomic(path: String, payload: Dictionary, label: String) -> bool:
	var directory := ProjectSettings.globalize_path(path.get_base_dir())
	var err := DirAccess.make_dir_recursive_absolute(directory)
	if err != OK:
		_last_error = "无法创建%s目录：%s" % [label, error_string(err)]
		return false
	var temporary := path + ".tmp"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		_last_error = "无法保存%s：%s" % [label, error_string(FileAccess.get_open_error())]
		return false
	file.store_string(JSON.stringify(payload, "\t") + "\n")
	file.flush()
	err = file.get_error()
	file.close()
	if err != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(temporary))
		_last_error = "%s写入失败：%s" % [label, error_string(err)]
		return false
	var global_tmp := ProjectSettings.globalize_path(temporary)
	var global_dst := ProjectSettings.globalize_path(path)
	err = DirAccess.rename_absolute(global_tmp, global_dst)
	if err != OK:
		# On Windows, rename over an existing file can fail if locked or unsupported; fall back cleanly.
		if FileAccess.file_exists(path):
			var rm_err := DirAccess.remove_absolute(global_dst)
			if rm_err == OK:
				err = DirAccess.rename_absolute(global_tmp, global_dst)
		if err != OK:
			DirAccess.remove_absolute(global_tmp)
			_last_error = "%s替换失败：%s" % [label, error_string(err)]
			return false
	return true
