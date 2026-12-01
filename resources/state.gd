@tool
class_name PXState
extends Resource

const ActionClip = preload("res://addons/projectx_fsm/resources/action_clip.gd")
const Condition = preload("res://addons/projectx_fsm/resources/condition.gd")
const BlendSpace = preload("res://addons/projectx_fsm/resources/blend_space_2d.gd")
enum Kind { STATE, ALIAS, CONDUIT, BLEND_2D }
enum AliasMode { SINGLE, ANYSTATE, NORMAL }
@export_storage var id: StringName
@export var display_name: String
@export_storage var kind: Kind = Kind.STATE
@export var action: ActionClip
@export var blend_space: BlendSpace
@export var alias_mode: AliasMode = AliasMode.SINGLE
@export var alias_states: Array[StringName] = []
@export var conduit_condition: Condition
@export var editor_position: Vector2


func accepts_incoming() -> bool:
	return kind != Kind.ALIAS or alias_mode == AliasMode.SINGLE


func is_concrete() -> bool:
	return kind in [Kind.STATE, Kind.BLEND_2D]
