@tool
class_name PXMovementPolicy
extends "res://addons/projectx_fsm/resources/action_behavior.gd"
## A scoped request; only the per-character motor owns mutable activation data.

enum Mode { INPUT, STOP, FORCED, ROOT_MOTION }
@export var mode: Mode = Mode.INPUT
@export var speed: float = 0.0
@export var speed_multiplier: float = 1.0
@export var forced_speed: float = 19.0
@export var root_motion_scale: float = 1.0
@export var root_motion_vertical: bool = false
@export var root_motion_rotation: bool = true
@export var allow_turning: bool = true
@export var priority: int = 0


static func mode_name(value: int) -> String:
	match value:
		Mode.INPUT: return "事件输入移动"
		Mode.STOP: return "停止"
		Mode.FORCED: return "强制位移"
		Mode.ROOT_MOTION: return "动画 Root Motion"
	return "无效运动方式"


static func mode_description(value: int) -> String:
	match value:
		Mode.INPUT: return "覆盖默认根位移，按当前配置的事件移动速度与倍率沿输入方向移动。"
		Mode.STOP: return "覆盖默认运动，区间内清空平面移动速度，不产生平面位移。"
		Mode.FORCED: return "覆盖默认运动，按配置的强制位移速度沿进入区间时的朝向持续位移（随动作变速缩放）。"
		Mode.ROOT_MOTION: return "按自定义根位移倍率与垂直/转向开关驱动动画根骨位移，覆盖默认 Root Motion 行为。"
	return "无效的运动策略模式，请重新选择有效的运动方式。"


func brief_description() -> String:
	if mode in [Mode.INPUT, Mode.STOP, Mode.FORCED, Mode.ROOT_MOTION]:
		return "%s：%s" % [mode_name(mode), mode_description(mode)]
	return mode_description(mode)


func begin(context: RefCounted, _info: Dictionary) -> Variant:
	var motor: Node = context.capabilities.get(&"motor")
	if not is_instance_valid(motor):
		context.fail("Movement policy requires a character motor")
		return null
	return motor.acquire_policy(self)


func update(context: RefCounted, token: Variant, info: Dictionary, from_seconds: float, to_seconds: float) -> void:
	var motor: Node = context.capabilities.get(&"motor")
	if not is_instance_valid(motor) or token == null: return
	if mode in [Mode.INPUT, Mode.STOP, Mode.FORCED]:
		motor.integrate_event_motion(token, to_seconds - from_seconds)
	elif mode == Mode.ROOT_MOTION:
		var adapter: Node = context.capabilities.get(&"animation")
		if not is_instance_valid(adapter):
			context.fail("Root Motion requires an animation capability")
			return
		var motion: Transform3D = adapter.root_motion_delta(from_seconds, to_seconds)
		if not adapter.last_error.is_empty():
			context.fail(adapter.last_error)
			return
		motor.integrate_root_motion(token, motion, to_seconds - from_seconds)


func end(context: RefCounted, token: Variant, _info: Dictionary) -> void:
	var motor: Node = context.capabilities.get(&"motor")
	if is_instance_valid(motor) and token != null: motor.release_policy(token)


func validate() -> PackedStringArray:
	var errors := PackedStringArray()
	if not is_finite(speed_multiplier) or speed_multiplier < 0: errors.append("Movement multiplier must be finite and nonnegative")
	if not is_finite(forced_speed) or forced_speed < 0: errors.append("Forced speed must be finite and nonnegative")
	if not is_finite(speed) or speed < 0: errors.append("Event movement speed must be finite and nonnegative")
	if not is_finite(root_motion_scale) or root_motion_scale < 0: errors.append("Root motion scale must be finite and nonnegative")
	return errors
