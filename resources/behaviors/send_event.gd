@tool
class_name PXSendEvent
extends "res://addons/projectx_fsm/resources/action_behavior.gd"

@export var event_name: StringName
@export var payload: Dictionary = {}


func fire(context: RefCounted, info: Dictionary) -> void:
	context.send_event(event_name, payload, info.execution_id)


func validate() -> PackedStringArray:
	return PackedStringArray(["Event name is required"]) if event_name.is_empty() else PackedStringArray()


func brief_description() -> String:
	if event_name.is_empty():
		return "到达触发帧时向 FSM 上下文发送指定事件（尚未填写事件名称）。"
	return "到达触发帧时发送事件「%s」，可触发对应的 FSM 事件转换。" % event_name
