@tool
extends RefCounted
## Editor-only names. Reading a dropdown must not instantiate the source scene
## or duplicate every animation track as runtime rig assembly does.

static var _cache: Dictionary = {}
static var _watched: Dictionary = {}
static var _import_dest_cache: Dictionary = {}


static func snapshot(profile: Resource, force: bool = false, check_disk: bool = false) -> Dictionary:
	_prune()
	if profile == null: return _result(PackedStringArray(), "", {})
	var visual = profile.get("visual_profile")
	if not visual is Resource: return _result(PackedStringArray(), "", {})
	var id: int = visual.get_instance_id()
	var previous: Dictionary = _cache.get(id, {})
	if not force and not previous.is_empty():
		var mem_sig := _memory_signature(visual, previous.get("dependencies", []))
		if previous.get("mem_sig") == mem_sig and not check_disk:
			return _result(previous.names, previous.error, previous.get("lengths", {}))
	var signature := _signature(visual, previous.get("dependencies", []))
	if not force and not previous.is_empty() and previous.signature == signature:
		previous["mem_sig"] = _memory_signature(visual, previous.get("dependencies", []))
		return _result(previous.names, previous.error, previous.get("lengths", {}))
	var libraries: Dictionary = visual.get("animation_libraries").duplicate()
	var dependencies: Array[WeakRef] = []
	var source_states := {}
	var errors := PackedStringArray()
	for source in visual.get("animation_sources"):
		if not source is PackedScene: continue
		# Watch the libraries retained by the original PackedScene. Temporary
		# disk reloads below stay local and are never held alive by the cache.
		var original := _source_libraries(source)
		for library in original.get("libraries", {}).values():
			if library is AnimationLibrary:
				_watch(library)
				dependencies.append(weakref(library))
		var current: PackedScene = source
		var path: String = source.resource_path
		var source_id: int = source.get_instance_id()
		var stamp := _file_stamp(path)
		var old: Dictionary = previous.get("source_states", {}).get(source_id, {})
		var revision := _watch(source)
		var read_disk: bool = force or (not old.is_empty() and old.stamp != stamp) \
			or (old.get("read_disk", false) and old.get("revision") == revision)
		if not path.is_empty() and not path.contains("::"):
			if not FileAccess.file_exists(path):
				errors.append("动画源文件不存在：" + path)
				continue
			# First reads can use the already-loaded scene state. Reload only
			# after a file change or an explicit refresh, avoiding new mesh/GPU
			# allocations merely because another prefab opens the same source.
			if read_disk:
				current = ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE_DEEP) as PackedScene
				if current == null:
					errors.append("无法读取动画源：" + path)
					continue
		source_states[source_id] = {"stamp": stamp, "revision": revision, "read_disk": read_disk}
		var extracted := original if current == source else _source_libraries(current)
		if not extracted.error.is_empty():
			errors.append((path if not path.is_empty() else "动画源") + "：" + extracted.error)
			continue
		for key in extracted.libraries:
			var name: String = path.get_file().get_basename() + ("_" + String(key) if not String(key).is_empty() else "")
			# Match PXVisualProfile.libraries(): later sources replace a complete
			# same-name library, including one explicitly mounted in the prefab.
			libraries[StringName(name)] = extracted.libraries[key]
	var unique := {}
	var lengths := {}
	for key in libraries:
		var library = libraries[key]
		if not library is AnimationLibrary: continue
		for animation_name in library.get_animation_list():
			if animation_name == &"RESET": continue
			var full_name := (String(key) + "/" if not String(key).is_empty() else "") + String(animation_name)
			unique[full_name] = true
			var anim: Animation = (library as AnimationLibrary).get_animation(animation_name)
			if anim != null and is_finite(anim.length) and anim.length > 0.0:
				lengths[full_name] = float(anim.length)
	var names := PackedStringArray(unique.keys())
	names.sort()
	var error := "\n".join(errors)
	_cache[id] = {"visual": weakref(visual), "signature": _signature(visual, dependencies),
		"mem_sig": _memory_signature(visual, dependencies),
		"dependencies": dependencies, "source_states": source_states, "names": names.duplicate(),
		"lengths": lengths.duplicate(), "error": error}
	return _result(names, error, lengths)


static func animation_length(profile: Resource, animation_name: StringName, force: bool = false) -> float:
	if profile == null or animation_name.is_empty():
		return 0.0
	var snap := snapshot(profile, force)
	var lengths: Dictionary = snap.get("lengths", {})
	return float(lengths.get(String(animation_name), 0.0))


static func _result(names: PackedStringArray, error: String, lengths: Dictionary = {}) -> Dictionary:
	return {"names": names.duplicate(), "error": error, "lengths": lengths.duplicate()}


static func _memory_signature(visual: Resource, dependencies: Array) -> Array:
	var result: Array = [visual.get_instance_id(), _watch(visual), visual.resource_path]
	var explicit: Dictionary = visual.get("animation_libraries")
	for key in explicit:
		var library = explicit[key]
		result.append([String(key), library.get_instance_id(), _watch(library), library.resource_path, library.get_animation_list()] if library is AnimationLibrary else [String(key), null])
	for source in visual.get("animation_sources"):
		result.append([source.get_instance_id(), _watch(source), source.resource_path] if source is Resource else null)
	for reference in dependencies:
		var library: Resource = reference.get_ref()
		if library is AnimationLibrary:
			result.append([library.get_instance_id(), _watch(library), library.resource_path, library.get_animation_list()])
	return result


static func _signature(visual: Resource, dependencies: Array) -> Array:
	var result: Array = [_resource_stamp(visual)]
	var explicit: Dictionary = visual.get("animation_libraries")
	for key in explicit:
		var library = explicit[key]
		result.append([String(key), _library_stamp(library)])
	for source in visual.get("animation_sources"):
		result.append(_resource_stamp(source) if source is Resource else null)
	for reference in dependencies:
		var library: Resource = reference.get_ref()
		if library != null: result.append(_library_stamp(library))
	return result


static func _library_stamp(library: Variant) -> Variant:
	if not library is AnimationLibrary: return null
	return [_resource_stamp(library), library.get_animation_list()]


static func _resource_stamp(resource: Resource) -> Array:
	return [resource.get_instance_id(), _watch(resource), resource.resource_path, _file_stamp(resource.resource_path)]


static func _file_stamp(path: String) -> Array:
	if path.is_empty(): return []
	var file := path.get_slice("::", 0)
	var imported := file + ".import"
	var file_mtime := FileAccess.get_modified_time(file)
	var import_mtime := FileAccess.get_modified_time(imported)
	var result: Array = [file_mtime if file_mtime > 0 else -1, import_mtime if import_mtime > 0 else -1]
	# Reimport can rebuild the generated scene without modifying the source FBX.
	if import_mtime > 0:
		var cached_entry: Dictionary = _import_dest_cache.get(imported, {})
		var destinations: PackedStringArray
		if not cached_entry.is_empty() and int(cached_entry.get("mtime", -1)) == import_mtime:
			destinations = cached_entry.get("dests", PackedStringArray())
		else:
			destinations = PackedStringArray()
			var config := ConfigFile.new()
			if config.load(imported) == OK:
				var raw = config.get_value("deps", "dest_files", PackedStringArray())
				if raw is Array or raw is PackedStringArray:
					for item in raw:
						destinations.append(String(item))
			_import_dest_cache[imported] = {"mtime": import_mtime, "dests": destinations}
		for destination in destinations:
			var dest_mtime := FileAccess.get_modified_time(destination)
			result.append([destination, dest_mtime if dest_mtime > 0 else -1])
	return result


static func _watch(resource: Resource) -> int:
	var id := resource.get_instance_id()
	if not _watched.has(id) or _watched[id].reference.get_ref() != resource:
		_watched[id] = {"reference": weakref(resource), "revision": 0}
		resource.changed.connect(_resource_changed.bind(id))
	return _watched[id].revision


static func _resource_changed(id: int) -> void:
	if _watched.has(id): _watched[id].revision += 1


static func _prune() -> void:
	for id in _cache.keys():
		if _cache[id].visual.get_ref() == null: _cache.erase(id)
	for id in _watched.keys():
		if _watched[id].reference.get_ref() == null: _watched.erase(id)


static func _source_libraries(source: PackedScene) -> Dictionary:
	var nodes := {}
	var children := {}
	var error := _expand(source.get_state(), "", nodes, children, {})
	if not error.is_empty(): return {"libraries": {}, "error": error}
	var player := _first_player("", nodes, children)
	if player == null: return {"libraries": {}, "error": "未找到 AnimationPlayer"}
	var libraries := {}
	for key in player:
		if key == &"libraries" and player[key] is Dictionary:
			libraries.merge(player[key], true)
		elif String(key).begins_with("libraries/"):
			var name := StringName(String(key).trim_prefix("libraries/"))
			if player[key] is AnimationLibrary: libraries[name] = player[key]
			else: libraries.erase(name)
	return {"libraries": libraries, "error": ""}


## Expand inherited and instanced scene data before inspecting node order.
## Only properties are read; no user node scripts or lifecycle methods execute.
static func _expand(state: SceneState, prefix: String, nodes: Dictionary, children: Dictionary, ancestors: Dictionary) -> String:
	if state == null: return ""
	var id := state.get_instance_id()
	if ancestors.has(id): return "动画源存在循环场景引用"
	var active := ancestors.duplicate()
	active[id] = true
	var error := _expand(state.get_base_scene_state(), prefix, nodes, children, active)
	if not error.is_empty(): return error
	for index in state.get_node_count():
		var local := String(state.get_node_path(index))
		if local == ".": local = ""
		else: local = local.trim_prefix("./")
		var path := prefix + ("/" if not prefix.is_empty() and not local.is_empty() else "") + local
		var instance := state.get_node_instance(index)
		if instance != null:
			error = _expand(instance.get_state(), path, nodes, children, active)
			if not error.is_empty(): return error
		if not nodes.has(path):
			nodes[path] = {"type": &"", "properties": {}}
			_place_child(path, state.get_node_index(index), children)
		elif state.get_node_index(index) >= 0:
			_place_child(path, state.get_node_index(index), children)
		var type := state.get_node_type(index)
		if not type.is_empty(): nodes[path].type = type
		for property in state.get_node_property_count(index):
			nodes[path].properties[state.get_node_property_name(index, property)] = state.get_node_property_value(index, property)
	return ""


static func _place_child(path: String, index: int, children: Dictionary) -> void:
	if path.is_empty(): return
	var parent := path.get_base_dir()
	if not children.has(parent): children[parent] = []
	var siblings: Array = children[parent]
	if siblings.has(path):
		if index < 0: return
		siblings.erase(path)
	if index < 0 or index >= siblings.size(): siblings.append(path)
	else: siblings.insert(index, path)


static func _first_player(path: String, nodes: Dictionary, children: Dictionary) -> Variant:
	if nodes.has(path):
		var type: StringName = nodes[path].type
		if type == &"AnimationPlayer" or (not type.is_empty() and ClassDB.class_exists(type) and ClassDB.is_parent_class(type, &"AnimationPlayer")):
			return nodes[path].properties
	for child in children.get(path, []):
		var found = _first_player(child, nodes, children)
		if found != null: return found
	return null
