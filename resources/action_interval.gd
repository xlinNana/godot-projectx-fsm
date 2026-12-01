@tool
class_name PXActionInterval
extends Resource

const Behavior = preload("res://addons/projectx_fsm/resources/action_behavior.gd")
@export var id: StringName
@export var display_name: String = ""
@export var start_frame: int = 0
@export var end_frame: int = 1
@export var track: int = 0
@export var behavior: Behavior
