@tool
extends Node3D
const Mapping = preload("res://addons/projectx_fsm/animation/humanoid_bone_mapping.gd")
const Adapter = preload("res://addons/projectx_fsm/runtime/skeleton_animation_adapter.gd")
const VisualProfile = preload("res://addons/projectx_fsm/resources/visual_profile.gd")
var profile: VisualProfile
## Prefabs may show a static model while running logic-only state machines.
var allow_static_model: bool = false
var skeleton: Skeleton3D
var player: AnimationPlayer
var adapter: Node
var model: Node3D
var last_error: String = ""

func build() -> bool:
	if profile == null or profile.visual_scene == null:
		last_error = "表现配置缺少模型场景"
		return false
	model = profile.visual_scene.instantiate() as Node3D
	if model == null:
		last_error = "角色模型必须为 Node3D 场景"
		return false
	model.name = "Model"
	model.position = profile.visual_offset
	model.scale *= profile.visual_scale
	_stop_imported_mixers(model)
	add_child(model)
	skeleton = Mapping.find_type(model, "Skeleton3D") as Skeleton3D
	if skeleton == null and not allow_static_model:
		last_error = "角色模型缺少 Skeleton3D"
		return false
	player = AnimationPlayer.new()
	player.name = "AnimationPlayer"
	add_child(player)
	player.root_node = NodePath("..")
	var libraries: Dictionary = profile.libraries()
	if not profile.last_error.is_empty():
		last_error = profile.last_error
		return false
	for key in libraries:
		if libraries[key] != null: player.add_animation_library(key, libraries[key])
	if skeleton == null: return true
	adapter = Adapter.new()
	add_child(adapter)
	if not adapter.setup(player, skeleton):
		last_error = adapter.last_error
		return false
	adapter.set_blend_config(profile.animation_blend_config)
	return true

func update_visuals() -> void:
	if skeleton != null: skeleton.force_update_all_bone_transforms()


func _stop_imported_mixers(node: Node) -> void:
	if node is AnimationMixer: node.active = false
	if node is AnimationPlayer:
		node.autoplay = &""
		node.stop()
	for child in node.get_children(): _stop_imported_mixers(child)
