@tool
class_name PXActionTrack
extends Resource
## Track classification and display. Ordering still uses each item's track index.

@export var display_name: String = ""
enum Kind { BEHAVIOR, BLUEPRINT, TAG, STATE }
@export var kind: Kind = Kind.BEHAVIOR
@export var enabled: bool = true


static func kind_description(value: int) -> String:
	match value:
		Kind.STATE: return "按帧区间标记内置系统状态（前摇、释放、后摇、输入/根位移/重力控制与预输入）。"
		Kind.BEHAVIOR: return "承载需要参数配置的区间行为（如角色运动策略）与一次性帧事件。"
		Kind.BLUEPRINT: return "在指定帧区间内启动并运行动作蓝图，区间结束或打断时自动终止清理。"
		Kind.TAG: return "按帧区间激活项目级托管 Tag，供 FSM 跳转条件与能力组件查询。"
	return ""
