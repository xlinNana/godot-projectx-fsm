@tool
class_name PXFrameEvent
extends Resource

const Behavior = preload("res://addons/projectx_fsm/resources/action_behavior.gd")
@export var id: StringName
@export var frame: int = 0
@export var track: int = 0
@export var behavior: Behavior
