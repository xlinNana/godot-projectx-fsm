@tool
extends Node3D
## Instanced only under a private SubViewport. Never saved into the game scene.

const Palette = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")
var content_bounds := AABB()
var has_bounds: bool = false
@onready var camera: Camera3D = $Camera3D


func _ready() -> void:
	$WorldEnvironment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	apply_palette()


func apply_palette() -> void:
	$WorldEnvironment.environment.background_color = Palette.PREVIEW_BG


func measure(subject: Node3D) -> bool:
	apply_palette()
	var result := {"valid": false, "bounds": AABB()}
	for node in subject.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		if mesh_instance.mesh == null or not mesh_instance.is_visible_in_tree(): continue
		_measure_mesh(mesh_instance, result)
	if not result.valid and subject.get("skeleton") is Skeleton3D:
		var skeleton: Skeleton3D = subject.skeleton
		skeleton.force_update_all_bone_transforms()
		for index in range(skeleton.get_bone_count()):
			_include(result, skeleton.global_transform * skeleton.get_bone_global_pose(index).origin)
	has_bounds = result.valid
	content_bounds = result.bounds
	return has_bounds


func _measure_mesh(instance: MeshInstance3D, result: Dictionary) -> void:
	var skeleton := instance.get_node_or_null(instance.skeleton) as Skeleton3D if not instance.skeleton.is_empty() else null
	if instance.skin == null or skeleton == null or not instance.mesh is ArrayMesh:
		_include_box(result, instance.global_transform * instance.get_aabb())
		return
	# Imported FBX geometry can still be Z-up in mesh space. The Skeleton/Skin
	# matrices orient it for rendering, so raw get_aabb() is not a posed bound.
	skeleton.force_update_all_bone_transforms()
	var transforms: Array[Transform3D] = []
	for bind in range(instance.skin.get_bind_count()):
		var bone := instance.skin.get_bind_bone(bind)
		var bone_name := instance.skin.get_bind_name(bind)
		if not bone_name.is_empty(): bone = skeleton.find_bone(bone_name)
		if bone < 0 or bone >= skeleton.get_bone_count():
			_include_box(result, instance.global_transform * instance.get_aabb())
			return
		transforms.append(skeleton.global_transform * skeleton.get_bone_global_pose(bone) * instance.skin.get_bind_pose(bind))
	for bone_idx in range(skeleton.get_bone_count()):
		_include(result, skeleton.global_transform * skeleton.get_bone_global_pose(bone_idx).origin)
	for surface in range(instance.mesh.get_surface_count()):
		var arrays := instance.mesh.surface_get_arrays(surface)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var vertex_count := vertices.size()
		if vertex_count == 0: continue
		var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES] if arrays[Mesh.ARRAY_BONES] != null else PackedInt32Array()
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS] if arrays[Mesh.ARRAY_WEIGHTS] != null else PackedFloat32Array()
		var influences: int = bones.size() / maxi(vertex_count, 1)
		var stride := maxi(1, vertex_count / 512)
		var index := 0
		while index < vertex_count:
			var point := Vector3.ZERO
			var total := 0.0
			var base_slot := index * influences
			for influence in range(influences):
				var slot: int = base_slot + influence
				if slot >= weights.size(): break
				var w := weights[slot]
				if w <= 0.0: continue
				var bind := bones[slot]
				if bind >= 0 and bind < transforms.size():
					point += (transforms[bind] * vertices[index]) * w
					total += w
			_include(result, point / total if total > 0.00001 else instance.global_transform * vertices[index])
			index += stride


func _include_box(result: Dictionary, box: AABB) -> void:
	for index in range(8): _include(result, box.get_endpoint(index))


func _include(result: Dictionary, point: Vector3) -> void:
	if not point.is_finite(): return
	result.bounds = result.bounds.expand(point) if result.valid else AABB(point, Vector3.ZERO)
	result.valid = true
