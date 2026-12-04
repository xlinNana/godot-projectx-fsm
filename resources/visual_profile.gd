@tool
class_name PXVisualProfile
extends Resource
## Reusable presentation assets. Contains no entity behavior or live nodes.

const BlendConfig = preload("res://addons/projectx_fsm/resources/animation_blend_config.gd")

@export var visual_scene: PackedScene
@export var visual_offset: Vector3 = Vector3.ZERO
@export var visual_rotation_y: float = PI
@export var visual_scale: Vector3 = Vector3.ONE
@export var animation_libraries: Dictionary[StringName, AnimationLibrary] = {}
@export var animation_sources: Array[PackedScene] = []
@export var animation_blend_config: BlendConfig
## Extraction errors are read by the rig; never save runtime/editor diagnostics.
var last_error: String = ""
static var _source_library_cache: Dictionary = {}


static func _prune_source_cache() -> void:
	for id in _source_library_cache.keys():
		if _source_library_cache[id].ref.get_ref() == null:
			_source_library_cache.erase(id)


func libraries() -> Dictionary:
	last_error = ""
	_prune_source_cache()
	# Explicit libraries already use paths relative to the prefab's rig root.
	var result: Dictionary = animation_libraries.duplicate()
	for source in animation_sources:
		if source == null: continue
		var src_id := source.get_instance_id()
		var src_path := source.resource_path
		var file_mtime: int = FileAccess.get_modified_time(src_path) if not src_path.is_empty() and not src_path.contains("::") else 0
		var import_mtime: int = FileAccess.get_modified_time(src_path + ".import") if not src_path.is_empty() and not src_path.contains("::") else 0
		var cache_key := [src_id, src_path, file_mtime, import_mtime]
		var cached: Dictionary = _source_library_cache.get(src_id, {})
		if not cached.is_empty() and cached.ref.get_ref() == source and cached.key == cache_key:
			if not String(cached.error).is_empty():
				_source_error(source, cached.error)
			else:
				for lib_key in cached.libraries:
					result[lib_key] = cached.libraries[lib_key]
			continue
		var extracted_libs := {}
		var extracted_error := ""
		var node := source.instantiate()
		if node == null:
			extracted_error = "无法实例化动画源场景"
			_source_error(source, extracted_error)
		else:
			var player := _find_player(node)
			if player != null:
				var animation_root: Node
				if not player.root_node.is_absolute(): animation_root = player.get_node_or_null(player.root_node)
				if animation_root == null:
					extracted_error = "AnimationPlayer 的动画根节点无法解析：" + String(player.root_node)
					_source_error(source, extracted_error)
				else:
					var before_err := last_error
					for key in player.get_animation_library_list():
						var name := src_path.get_file().get_basename() + ("_" + String(key) if not key.is_empty() else "")
						var library := _source_library(player.get_animation_library(key), node, animation_root, source)
						if library != null:
							extracted_libs[StringName(name)] = library
							result[StringName(name)] = library
					if last_error != before_err:
						extracted_error = ""
			else:
				extracted_error = "动画源场景没有 AnimationPlayer"
				_source_error(source, extracted_error)
			node.free()
		if last_error.is_empty() or not extracted_error.is_empty():
			_source_library_cache[src_id] = {
				"ref": weakref(source),
				"key": cache_key,
				"libraries": extracted_libs,
				"error": extracted_error,
			}
	return result


## Imported animations are relative to their original AnimationPlayer root.
## The prefab adds one Model node beneath the rig, so rebase using actual node
## identities, not a string prefix. Copy every animation before changing paths.
func _source_library(original: AnimationLibrary, source_root: Node, animation_root: Node, source: PackedScene) -> AnimationLibrary:
	if original == null: return null
	var library := AnimationLibrary.new()
	library.resource_name = original.resource_name
	for animation_name in original.get_animation_list():
		var animation := original.get_animation(animation_name).duplicate(true) as Animation
		for index in animation.get_track_count():
			var path := animation.track_get_path(index)
			var target: Node
			if not path.is_absolute():
				var names := String(path.get_concatenated_names())
				target = animation_root.get_node_or_null(NodePath(names if not names.is_empty() else "."))
			if target == null:
				_source_error(source, "动画 %s 的轨道目标无法解析：%s" % [animation_name, path])
				return null
			var rebased := _model_path(source_root, target)
			if rebased.is_empty():
				_source_error(source, "动画 %s 的轨道目标不在源模型内：%s" % [animation_name, path])
				return null
			var properties := String(path.get_concatenated_subnames())
			if not properties.is_empty(): rebased += ":" + properties
			animation.track_set_path(index, NodePath(rebased))
		library.add_animation(animation_name, animation)
	return library


func _model_path(source_root: Node, target: Node) -> String:
	var parts := PackedStringArray()
	var current := target
	while current != source_root:
		if current == null: return ""
		parts.insert(0, String(current.name))
		current = current.get_parent()
	return "Model" + ("/" + "/".join(parts) if not parts.is_empty() else "")


func _source_error(source: PackedScene, message: String) -> void:
	if not last_error.is_empty(): last_error += "\n"
	last_error += "%s：%s" % [source.resource_path if not source.resource_path.is_empty() else "动画源", message]


func animation_names() -> PackedStringArray:
	var names := PackedStringArray()
	var sources := libraries()
	for key in sources:
		var library: AnimationLibrary = sources[key]
		if library == null: continue
		for name in library.get_animation_list():
			if name == &"RESET": continue
			names.append((String(key) + "/" if not String(key).is_empty() else "") + String(name))
	names.sort()
	return names


func _find_player(node: Node) -> AnimationPlayer:
	if node is AnimationPlayer: return node
	for child in node.get_children():
		var found := _find_player(child)
		if found != null: return found
	return null
