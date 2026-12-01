@tool
extends RefCounted
## A resource draft is saved by its owning PackedScene, never by a :: path.
const Profile = preload("res://addons/projectx_fsm/resources/entity_profile.gd")
const Copy = preload("res://addons/projectx_fsm/editor/document_copy.gd")
const Store = preload("res://addons/projectx_fsm/editor/document_store.gd")
var scene_path: String = ""
var node_path: NodePath = NodePath(".")
var source_node: WeakRef
var source_root: WeakRef
var baseline: String = ""
var last_error: String = ""
var requires_scene_switch: bool = false
var _file_baseline: String = ""
var _file_mtime: int = 0
var _disk_profile_baseline: String = ""
var _pending_disk_visual_refresh: bool = false
var _source_external_paths: Dictionary = {}
var _visual_baseline: String = ""
var _non_visual_baseline: String = ""

static func profile_of(node: Node) -> Resource:
	return node.get_entity_profile() if is_instance_valid(node) and node.has_method("get_entity_profile") else null


static func resolve_owner_location(node: Node) -> Dictionary:
	var root := EditorInterface.get_edited_scene_root()
	if not is_instance_valid(node) or root == null or (root != node and not root.is_ancestor_of(node)):
		return {}
	if node != root:
		if not node.scene_file_path.is_empty():
			return {"scene_path": node.scene_file_path, "node_path": NodePath("."), "live": false}
		var current: Node = node.owner
		while current != null and current != root:
			if not current.scene_file_path.is_empty():
				return {"scene_path": current.scene_file_path, "node_path": current.get_path_to(node), "live": false}
			current = current.owner
	return {"scene_path": root.scene_file_path, "node_path": root.get_path_to(node), "live": true}

func bind_live(node: Node, path: String = "") -> bool:
	var profile := profile_of(node)
	if not profile is Profile: return _fail("请选择对象预制体节点。")
	var root := EditorInterface.get_edited_scene_root()
	if root == null or (root != node and not root.is_ancestor_of(node)):
		return _fail("请先打开对象所属场景，再从节点进入编辑器。")
	if not path.is_empty() and not root.scene_file_path.is_empty() and path != root.scene_file_path:
		return _fail("请选择对象实际所属的场景，不能将关卡实例写回其他预制体。")
	scene_path = path if not path.is_empty() else root.scene_file_path
	node_path = root.get_path_to(node)
	source_node = weakref(node)
	source_root = weakref(root)
	_remember_source_paths(profile)
	baseline = _source_signature(profile)
	_remember_animation_baselines(profile)
	_file_baseline = file_hash()
	_file_mtime = file_mtime()
	_pending_disk_visual_refresh = false
	_disk_profile_baseline = baseline
	if not scene_path.is_empty() and FileAccess.file_exists(scene_path):
		var disk_scene := ResourceLoader.load(scene_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE_DEEP) as PackedScene
		var disk_profile := packed_profile(disk_scene, node_path) if disk_scene != null else null
		if disk_profile is Profile:
			_disk_profile_baseline = signature(disk_profile)
	return true

func bind_file(path: String, target_path: NodePath = NodePath(".")) -> Resource:
	scene_path = path
	node_path = target_path
	var root := EditorInterface.get_edited_scene_root()
	if root != null and root.scene_file_path == path:
		var node := root.get_node_or_null(target_path)
		if not bind_live(node, path): return null
		return profile_of(node)
	var scene := ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE_DEEP) as PackedScene
	if scene == null:
		_fail("无法加载对象预制体场景：" + path)
		return null
	var profile := packed_profile(scene, target_path)
	if not profile is Profile:
		_fail("场景目标未保存对象配置。请打开该场景并选择对象预制体节点。")
		return null
	_remember_source_paths(profile)
	baseline = _source_signature(profile)
	_remember_animation_baselines(profile)
	_file_baseline = file_hash()
	_file_mtime = file_mtime()
	_pending_disk_visual_refresh = false
	_disk_profile_baseline = baseline
	return profile

static func packed_profile(scene: PackedScene, target_path: NodePath) -> Resource:
	var state := scene.get_state()
	for index in range(state.get_node_count()):
		if state.get_node_path(index) != target_path: continue
		for property in range(state.get_node_property_count(index)):
			if state.get_node_property_name(index, property) == &"entity_profile":
				return state.get_node_property_value(index, property) as Resource
	return null

static func signature(profile: Resource) -> String:
	return Store.new().file_signature(profile)


func _remember_source_paths(profile: Resource) -> void:
	var previous := _source_external_paths
	_source_external_paths = {}
	_collect_source_paths(profile, profile, {}, previous)


func _collect_source_paths(value: Variant, root: Resource, visited: Dictionary, previous: Dictionary) -> void:
	if value is Script or value is PackedScene: return
	if value is Resource:
		if visited.has(value.get_instance_id()): return
		visited[value.get_instance_id()] = true
		var path: String = value.resource_path
		if path.is_empty(): path = previous.get(value, "")
		if value != root and path.begins_with("res://") and not path.contains("::"):
			_source_external_paths[value] = path
			return
		for property in value.get_property_list():
			if property.name != &"script" and (property.usage & PROPERTY_USAGE_STORAGE) != 0:
				_collect_source_paths(value.get(property.name), root, visited, previous)
	elif value is Array:
		for item in value: _collect_source_paths(item, root, visited, previous)
	elif value is Dictionary:
		for item in value.values(): _collect_source_paths(item, root, visited, previous)


func _source_signature(profile: Resource) -> String:
	var source_store := Store.new()
	# Saving an isolated file draft takes over its cached path. Godot then
	# clears that path on the old Resource still referenced by the live scene.
	# Its original file binding has not changed. Preserve that identity only
	# for the exact old Resource when its path was cleared; replacements and
	# resources with a real new path still participate in conflict detection.
	for resource in _source_external_paths:
		if resource.resource_path.is_empty(): source_store.paths[resource] = _source_external_paths[resource]
	return source_store.file_signature(profile)


func _remember_animation_baselines(profile: Resource) -> void:
	_visual_baseline = _source_signature(profile.visual_profile)
	_non_visual_baseline = _non_visual_signature(profile)


func _non_visual_signature(profile: Resource) -> String:
	var copy := profile.duplicate(false)
	copy.visual_profile = null
	return _source_signature(copy)


func live_source_profile() -> Resource:
	var root := EditorInterface.get_edited_scene_root()
	if root != null and root.scene_file_path == scene_path:
		return profile_of(root.get_node_or_null(node_path))
	var node: Node = source_node.get_ref() if source_node != null else null
	var owner_root: Node = source_root.get_ref() if source_root != null else null
	if is_instance_valid(node) and is_instance_valid(owner_root) and owner_root.scene_file_path == scene_path:
		return profile_of(node)
	return null


func can_refresh_visual(source: Resource, draft_visual_signature: String) -> bool:
	if source == null or _source_signature(source.visual_profile) == _visual_baseline: return false
	# Only absorb presentation changes. Other scene edits and a locally edited
	# visual draft keep the usual conflict checks and require an explicit merge.
	return file_hash() == _file_baseline and draft_visual_signature == _visual_baseline \
		and _non_visual_signature(source) == _non_visual_baseline


func refresh_source_identity(source: Resource) -> void:
	# An offline document can later be opened as a live scene. Equal stored
	# content may now use different Resource instances; remember those before
	# saving external drafts can take over their cached paths.
	if source != null and file_hash() == _file_baseline and _source_signature(source) == baseline:
		_remember_source_paths(source)


func accept_visual_context(source: Resource, disk_synced: bool = false) -> void:
	_remember_source_paths(source)
	baseline = _source_signature(source)
	_remember_animation_baselines(source)
	if disk_synced:
		_disk_profile_baseline = baseline
		_file_mtime = file_mtime()
		_pending_disk_visual_refresh = false


func accept_clean_source(source: Resource, disk_synced: bool = true) -> void:
	if source == null: return
	_remember_source_paths(source)
	baseline = _source_signature(source)
	_remember_animation_baselines(source)
	var current_hash := file_hash()
	if disk_synced or current_hash != _file_baseline:
		_file_baseline = current_hash
		_file_mtime = file_mtime()
		_disk_profile_baseline = baseline
		_pending_disk_visual_refresh = false


func restore_external_paths(source: Variant, draft: Variant, external: Dictionary, root: Resource = null, visited: Dictionary = {}) -> void:
	if source is Script or source is PackedScene: return
	if source is Resource and draft is Resource:
		if root == null: root = source
		if visited.has(source.get_instance_id()): return
		visited[source.get_instance_id()] = true
		if source != root:
			var path := source_file_for(source)
			if path.begins_with("res://") and not path.contains("::"):
				external[draft] = path
				if not Copy.editable_file(path): return
		for property in source.get_property_list():
			if property.name != &"script" and (property.usage & PROPERTY_USAGE_STORAGE) != 0:
				restore_external_paths(source.get(property.name), draft.get(property.name), external, root, visited)
	elif source is Array and draft is Array:
		for index in range(mini(source.size(), draft.size())):
			restore_external_paths(source[index], draft[index], external, root, visited)
	elif source is Dictionary and draft is Dictionary:
		for key in source:
			if draft.has(key):
				restore_external_paths(source[key], draft[key], external, root, visited)


func source_file_for(resource: Resource) -> String:
	if resource == null: return ""
	return resource.resource_path if not resource.resource_path.is_empty() else _source_external_paths.get(resource, "")

func file_hash() -> String:
	return FileAccess.get_sha256(scene_path) if not scene_path.is_empty() and FileAccess.file_exists(scene_path) else ""

func file_mtime() -> int:
	return FileAccess.get_modified_time(scene_path) if not scene_path.is_empty() else 0

func refresh_source_location() -> void:
	var root: Node = source_root.get_ref() if source_root != null else null
	if scene_path.is_empty() and is_instance_valid(root) and not root.scene_file_path.is_empty():
		scene_path = root.scene_file_path
		_file_baseline = file_hash()
		_file_mtime = file_mtime()
		_disk_profile_baseline = baseline


func key() -> String:
	refresh_source_location()
	var root: Node = source_root.get_ref() if source_root != null else null
	return scene_path + "#" + String(node_path) + (":" + str(root.get_instance_id()) if scene_path.is_empty() and is_instance_valid(root) else "")

func source_profile() -> Resource:
	var root := EditorInterface.get_edited_scene_root()
	if root != null and root.scene_file_path == scene_path:
		return profile_of(root.get_node_or_null(node_path))
	if scene_path.is_empty():
		return profile_of(source_node.get_ref()) if source_node != null else null
	var scene := ResourceLoader.load(scene_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE_DEEP) as PackedScene
	return packed_profile(scene, node_path) if scene != null else null

func note_scene_saved() -> void:
	# Another document in this workspace may own a different prefab node in
	# this same scene. Its private authoring draft remains independent.
	var current := source_profile()
	if current != null and (_source_signature(current) == baseline or _non_visual_signature(current) == _non_visual_baseline):
		_file_baseline = file_hash()
		_file_mtime = file_mtime()
		if _source_signature(current) == baseline:
			_disk_profile_baseline = baseline
			_pending_disk_visual_refresh = false
		else:
			_pending_disk_visual_refresh = true


func _preflight_without_scene_switch(destination: String = "") -> bool:
	last_error = ""
	requires_scene_switch = false
	refresh_source_location()
	var root: Node = source_root.get_ref() if source_root != null else null
	if is_instance_valid(root) and not scene_path.is_empty() and root.scene_file_path != scene_path:
		return _fail("源场景已另存，请关闭此文档并从新场景重新打开；旧预制体未被修改。")
	if not scene_path.is_empty() and not destination.is_empty() and destination != scene_path:
		return _fail("请关闭工作区文档后使用 Godot 场景另存为，再从新预制体打开编辑器。")
	var target_path := destination if not destination.is_empty() else scene_path
	if target_path.is_empty() or target_path.contains("::") or target_path.get_extension().to_lower() not in ["tscn", "scn"]:
		return _fail("请将对象预制体保存为 .tscn 场景。")
	if file_hash() != _file_baseline:
		return _fail("预制体文件已由其他编辑入口修改，请重新打开后合并更改。")
	var live_current := live_source_profile()
	var current := live_current if live_current != null else source_profile()
	refresh_source_identity(current)
	if current == null or _source_signature(current) != baseline:
		return _fail("预制体配置已在场景中修改，请重新打开后合并更改。")
	return true


func needs_scene_switch(destination: String = "") -> bool:
	var saved_error := last_error
	var saved_flag := requires_scene_switch
	var ok := _preflight_without_scene_switch(destination)
	var edited_root := EditorInterface.get_edited_scene_root()
	var needed := ok and scene_path in EditorInterface.get_open_scenes() and (edited_root == null or edited_root.scene_file_path != scene_path)
	last_error = saved_error
	requires_scene_switch = saved_flag
	return needed


func can_save(destination: String = "") -> bool:
	if not _preflight_without_scene_switch(destination): return false
	var edited_root := EditorInterface.get_edited_scene_root()
	if scene_path in EditorInterface.get_open_scenes() and (edited_root == null or edited_root.scene_file_path != scene_path):
		requires_scene_switch = true
		return _fail("请切回预制体所属场景「%s」再保存，以保留其未保存改动。" % scene_path.get_file())
	return true


func save(profile: Resource, destination: String = "", external: Dictionary = {}) -> bool:
	if not can_save(destination): return false
	last_error = ""
	var target_path := destination if not destination.is_empty() else scene_path
	if target_path.is_empty() or target_path.contains("::") or target_path.get_extension().to_lower() not in ["tscn", "scn"]:
		return _fail("请将对象预制体保存为 .tscn 场景。")
	if file_hash() != _file_baseline:
		return _fail("预制体文件已由其他编辑入口修改，请重新打开后合并更改。")
	var applied: Resource = _materialized_copy(profile, external)
	var root := EditorInterface.get_edited_scene_root()
	var live: bool = root != null and (root.scene_file_path == scene_path or (scene_path.is_empty() and source_node != null and is_instance_valid(source_node.get_ref()) and (root == source_node.get_ref() or root.is_ancestor_of(source_node.get_ref()))))
	if live:
		var node := root.get_node_or_null(node_path)
		var current := profile_of(node)
		refresh_source_identity(current)
		if current == null or _source_signature(current) != baseline:
			return _fail("预制体配置已在场景中修改，请重新打开后合并更改。")
		node.apply_entity_profile(applied)
		if root.scene_file_path == target_path:
			var result := EditorInterface.save_scene()
			if result != OK:
				node.apply_entity_profile(current)
				return _fail("预制体保存失败：" + error_string(result))
		else:
			EditorInterface.save_scene_as(target_path)
			if not FileAccess.file_exists(target_path):
				node.apply_entity_profile(current)
				return _fail("预制体场景另存失败。")
	else:
		if scene_path in EditorInterface.get_open_scenes():
			return _fail("预制体场景「%s」仍在编辑器中打开，请切回该场景后保存，以保留其未保存改动。" % scene_path.get_file())
		var scene := ResourceLoader.load(scene_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE_DEEP) as PackedScene
		if scene == null: return _fail("源预制体场景不存在。")
		var current := packed_profile(scene, node_path)
		if current == null or _source_signature(current) != baseline:
			return _fail("源预制体配置已改变，请重新打开；继承实例请在所属场景中保存。")
		# SceneState properties retain their Resource references. Editing the
		# embedded data and saving PackedScene preserves every unrelated node.
		for property in applied.get_property_list():
			if property.name != &"script" and (property.usage & PROPERTY_USAGE_STORAGE) != 0:
				current.set(property.name, applied.get(property.name))
		var result := ResourceSaver.save(scene, target_path)
		if result != OK: return _fail("预制体保存失败：" + error_string(result))
	scene_path = target_path
	var saved_source := source_profile()
	if saved_source == null: saved_source = applied
	_remember_source_paths(saved_source)
	baseline = _source_signature(saved_source)
	_remember_animation_baselines(saved_source)
	_file_baseline = file_hash()
	_file_mtime = file_mtime()
	_disk_profile_baseline = baseline
	_pending_disk_visual_refresh = false
	if not live: EditorInterface.get_resource_filesystem().update_file(scene_path)
	return true

static func _materialized_copy(profile: Resource, external: Dictionary = {}) -> Resource:
	return Copy._clone_for_save(profile, profile, external, {}, {})


func _fail(message: String) -> bool:
	last_error = message
	return false
