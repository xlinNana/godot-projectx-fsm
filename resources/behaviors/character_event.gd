@tool
class_name PXCharacterEvent
extends "res://addons/projectx_fsm/resources/action_behavior.gd"
## One-shot, execution-scoped commands to character capability components.

enum Command { JUMP, DASH_STARTED, ATTACK_STARTED, ATTACK_HIT }
@export var command: Command = Command.JUMP
@export var vertical_impulse: float = 8.0


func fire(context: RefCounted, info: Dictionary) -> void:
	var key := &"motor" if command in [Command.JUMP, Command.DASH_STARTED] else &"combat"
	var capability: Node = context.capabilities.get(key)
	if not is_instance_valid(capability):
		context.fail("Missing character capability: " + key)
		return
	match command:
		Command.JUMP: capability.queue_jump(vertical_impulse)
		Command.DASH_STARTED: capability.begin_dash()
		Command.ATTACK_STARTED: capability.begin_attack(info.execution_id)
		Command.ATTACK_HIT: capability.apply_hit(info.execution_id)


func validate() -> PackedStringArray:
	return PackedStringArray(["Vertical impulse must be finite and nonnegative"]) if not is_finite(vertical_impulse) or vertical_impulse < 0 else PackedStringArray()


static func command_name(value: int) -> String:
	match value:
		Command.JUMP: return "跳跃冲量"
		Command.DASH_STARTED: return "开始冲刺冷却"
		Command.ATTACK_STARTED: return "开始攻击冷却"
		Command.ATTACK_HIT: return "攻击伤害判定"
	return "无效指令"


func brief_description() -> String:
	match command:
		Command.JUMP: return "跳跃冲量：到达触发帧时向角色运动组件施加垂直跳跃速度（%.2f m/s）。" % vertical_impulse
		Command.DASH_STARTED: return "开始冲刺冷却：到达触发帧时通知角色运动组件进入冲刺冷却。"
		Command.ATTACK_STARTED: return "开始攻击冷却：到达触发帧时通知角色战斗组件开始本次攻击并进入冷却。"
		Command.ATTACK_HIT: return "攻击伤害判定：到达触发帧时通知角色战斗组件执行本次攻击的伤害判定。"
	return "无效的角色能力指令，请重新选择。"
