@tool
class_name PXSystemState
extends "res://addons/projectx_fsm/resources/action_behavior.gd"
## Built-in, scoped system states. Mutable ownership belongs to each activation.

enum State {
	WINDUP,
	RELEASE,
	RECOVERY_1,
	RECOVERY_2,
	DISABLE_MOVEMENT_INPUT,
	DISABLE_ROTATION_INPUT,
	IGNORE_ROOT_MOTION,
	IGNORE_GRAVITY,
	PRE_INPUT,
}
@export var state: State = State.WINDUP

const ACTION_PHASES: Array[int] = [
	State.WINDUP,
	State.RELEASE,
	State.RECOVERY_1,
	State.RECOVERY_2,
]


static func is_valid(value: int) -> bool:
	return value >= State.WINDUP and value <= State.PRE_INPUT


static func is_action_phase(value: int) -> bool:
	return value in ACTION_PHASES


static func action_phase_states() -> Array[int]:
	return ACTION_PHASES.duplicate()


static func normalize_action_phases(phases: PackedInt32Array) -> PackedInt32Array:
	var result := PackedInt32Array()
	for phase in ACTION_PHASES:
		if phases.has(phase):
			result.append(phase)
	return result


static func state_name(value: int) -> String:
	match value:
		State.WINDUP: return "前摇"
		State.RELEASE: return "释放"
		State.RECOVERY_1: return "后摇1"
		State.RECOVERY_2: return "后摇2"
		State.DISABLE_MOVEMENT_INPUT: return "禁止移动输入"
		State.DISABLE_ROTATION_INPUT: return "禁止旋转输入"
		State.IGNORE_ROOT_MOTION: return "忽略 Root Motion"
		State.IGNORE_GRAVITY: return "忽略重力"
		State.PRE_INPUT: return "预输入"
	return "无效系统状态"


static func state_description(value: int) -> String:
	match value:
		State.WINDUP: return "标记动作起手前摇阶段；可在 FSM 连线条件中控制打断或切换窗口，或供能力组件查询。"
		State.RELEASE: return "标记动作生效释放阶段；可在 FSM 连线条件中限制切换窗口，或供能力组件查询。"
		State.RECOVERY_1: return "标记动作第一段后摇阶段；常用于开放闪避、派生等较早的打断切换窗口。"
		State.RECOVERY_2: return "标记动作第二段后摇阶段；常用于开放移动、跳跃等常规取消返回窗口。"
		State.DISABLE_MOVEMENT_INPUT: return "区间内屏蔽移动输入，输入移动速度及 move_speed / move_x / move_y 反馈归零，退出区间后恢复。"
		State.DISABLE_ROTATION_INPUT: return "区间内禁止根据移动输入转向，角色保持当前朝向，退出区间后恢复。"
		State.IGNORE_ROOT_MOTION: return "区间内跳过动画根位移驱动，避免角色随动画根骨移动。"
		State.IGNORE_GRAVITY: return "区间内不施加重力，适用于滞空、浮空或由动作接管垂直运动的片段。"
		State.PRE_INPUT: return "区间内记录最后按下的逻辑按键；在 FSM 满足条件时参与「检测按键按下」判断，触发跳转或动作结束时清空。"
	return "无效的系统状态配置，请重新选择有效的系统状态。"


func brief_description() -> String:
	return state_description(state)


static func state_names() -> PackedStringArray:
	var names := PackedStringArray()
	for value in range(State.WINDUP, State.PRE_INPUT + 1):
		names.append(state_name(value))
	return names


static func enum_hint_string() -> String:
	var parts := PackedStringArray()
	for value in range(State.WINDUP, State.PRE_INPUT + 1):
		parts.append("%s:%d" % [state_name(value), value])
	return ",".join(parts)


func begin(context: RefCounted, _info: Dictionary) -> Variant:
	if not is_valid(state):
		context.fail("Invalid system state: %s" % state)
		return null
	context.acquire_state(state)
	return {"state": state, "released": false}


func end(context: RefCounted, token: Variant, _info: Dictionary) -> void:
	if not token is Dictionary or token.get("released", true): return
	token.released = true
	context.release_state(token.state)


func validate() -> PackedStringArray:
	return PackedStringArray() if is_valid(state) else PackedStringArray(["Invalid system state: %s" % state])
