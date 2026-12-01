@tool
extends RefCounted
## One editable resource per file, shared by all open document views.

const Copy = preload("res://addons/projectx_fsm/editor/document_copy.gd")
const Graph = preload("res://addons/projectx_blueprint/graph_definition.gd")
var resources: Dictionary = {}
var paths: Dictionary = {}
var baselines: Dictionary = {}
var embedded_sources: Dictionary = {}
var embedded_baselines: Dictionary = {}
const UNSAVED_EMBEDDED = "<unsaved embedded resource>"


static func file_key(path: String) -> String:
	return path.simplify_path().to_lower()


func adopt(root: Resource, path: String, external: Dictionary) -> Dictionary:
	var replacements := {}
	for draft in external:
		var dependency_path: String = external[draft]
		var key := file_key(dependency_path)
		if not resources.has(key): _remember(draft, dependency_path)
		replacements[draft] = resources[key]
	if not path.is_empty():
		var key := file_key(path)
		if not resources.has(key): _remember(root, path)
		replacements[root] = resources[key]
	root = _rewrite(root, replacements, {})
	var mapped := {}
	for draft in external: mapped[replacements.get(draft, draft)] = external[draft]
	return {"root": root, "external": mapped}


func _remember(resource: Resource, path: String) -> void:
	var key := file_key(path)
	resources[key] = resource
	paths[resource] = path
	var saved: Resource = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) if ResourceLoader.exists(path) else resource
	baselines[key] = file_signature(saved)


func path_for(resource: Resource) -> String:
	return paths.get(resource, "")


func remember_embedded(resource: Resource, saved: Resource = null) -> void:
	if resource == null or not path_for(resource).is_empty() or embedded_baselines.has(resource): return
	embedded_sources[resource] = _saved_copy(saved) if saved != null else null
	embedded_baselines[resource] = file_signature(saved) if saved != null else UNSAVED_EMBEDDED


func is_dirty(resource: Resource) -> bool:
	var path := path_for(resource)
	if path.is_empty():
		return embedded_baselines.has(resource) and file_signature(resource) != embedded_baselines[resource]
	return not path.is_empty() and (not FileAccess.file_exists(path) or file_signature(resource) != baselines.get(file_key(path), ""))


func dirty_dependencies(root: Resource) -> Array[Resource]:
	var result: Array[Resource] = []
	for resource in paths:
		if resource != root and is_dirty(resource) and Copy._references(root, resource, {}): result.append(resource)
	return result


func mark_saved(root: Resource, include_dependencies: bool = true) -> void:
	for resource in paths:
		if resource == root or (include_dependencies and Copy._references(root, resource, {})):
			baselines[file_key(paths[resource])] = file_signature(resource)
	for resource in embedded_baselines:
		if resource == root or (include_dependencies and Copy._references(root, resource, {})):
			embedded_sources[resource] = _saved_copy(resource)
			embedded_baselines[resource] = file_signature(resource)


func revert(resource: Resource, retained: Array[Resource] = [], fallback: Resource = null) -> void:
	var path := path_for(resource)
	var loaded: Resource = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) if not path.is_empty() and ResourceLoader.exists(path) else embedded_sources.get(resource)
	if loaded == null: loaded = fallback
	if loaded == null: return
	# Retained embedded views may contain unsaved changes. The baseline must
	# describe the saved source, before those live resources are grafted back in.
	var saved_signature := file_signature(loaded)
	var copy := Copy.clone(loaded)
	var replacements := {}
	for draft in copy.external:
		var key := file_key(copy.external[draft])
		if resources.has(key): replacements[draft] = resources[key]
	_collect_canonical_pairs(loaded, copy.draft, replacements, {})
	replacements.erase(copy.draft)
	_collect_retained(copy.draft, retained, replacements, {})
	var restored: Resource = _rewrite(copy.draft, replacements, {})
	for property in restored.get_property_list():
		if property.name != &"script" and (property.usage & PROPERTY_USAGE_STORAGE) != 0:
			resource.set(property.name, restored.get(property.name))
	if not path.is_empty(): baselines[file_key(path)] = saved_signature
	elif embedded_baselines.has(resource):
		embedded_sources[resource] = _saved_copy(loaded)
		embedded_baselines[resource] = saved_signature
	resource.emit_changed()


func _saved_copy(source: Resource) -> Resource:
	var copy := Copy.clone(source)
	var replacements := {}
	for draft in copy.external:
		var key := file_key(copy.external[draft])
		if resources.has(key): replacements[draft] = resources[key]
	_collect_canonical_pairs(source, copy.draft, replacements, {})
	replacements.erase(copy.draft)
	return _rewrite(copy.draft, replacements, {})


func _collect_canonical_pairs(source: Variant, draft: Variant, replacements: Dictionary, visited: Dictionary) -> void:
	if source is PackedScene: return
	if source is Resource and draft is Resource:
		if visited.has(source.get_instance_id()): return
		visited[source.get_instance_id()] = true
		if paths.has(source): replacements[draft] = source
		for property in source.get_property_list():
			if property.name != &"script" and (property.usage & PROPERTY_USAGE_STORAGE) != 0:
				_collect_canonical_pairs(source.get(property.name), draft.get(property.name), replacements, visited)
	elif source is Array and draft is Array:
		for index in range(source.size()): _collect_canonical_pairs(source[index], draft[index], replacements, visited)
	elif source is Dictionary and draft is Dictionary:
		for key in source: _collect_canonical_pairs(source[key], draft[key], replacements, visited)


func _collect_retained(value: Variant, retained: Array[Resource], replacements: Dictionary, visited: Dictionary) -> void:
	if value is PackedScene: return
	if value is Resource:
		if visited.has(value.get_instance_id()): return
		visited[value.get_instance_id()] = true
		# External dependencies keep the canonical draft selected above.
		if not replacements.has(value):
			for candidate in retained:
				if candidate == null or candidate.get_script() != value.get_script(): continue
				var matches: bool = value is Graph and candidate is Graph and value.graph_id == candidate.graph_id
				if not value is Graph:
					matches = not value.resource_scene_unique_id.is_empty() and value.resource_scene_unique_id == candidate.resource_scene_unique_id
				if matches:
					replacements[value] = candidate
					break
		for property in value.get_property_list():
			if property.name != &"script" and (property.usage & PROPERTY_USAGE_STORAGE) != 0:
				_collect_retained(value.get(property.name), retained, replacements, visited)
	elif value is Array:
		for item in value: _collect_retained(item, retained, replacements, visited)
	elif value is Dictionary:
		for item in value.values(): _collect_retained(item, retained, replacements, visited)


func file_signature(root: Resource) -> String:
	return var_to_str(_stored(root, root, {})).sha256_text()


func _stored(value: Variant, root: Resource, visited: Dictionary) -> Variant:
	if value is PackedScene: return {"scene": value.resource_path if not value.resource_path.is_empty() else str(value.get_instance_id())}
	if value is Resource:
		var path: String = paths.get(value, value.resource_path)
		if value != root and path.begins_with("res://") and not path.contains("::"): return {"file": file_key(path)}
		if visited.has(value.get_instance_id()): return "<cycle>"
		var branch := visited.duplicate()
		branch[value.get_instance_id()] = true
		var result := {"script": value.get_script().resource_path if value.get_script() != null else value.get_class()}
		for property in value.get_property_list():
			if property.name != &"script" and (property.usage & PROPERTY_USAGE_STORAGE) != 0:
				result[property.name] = _stored(value.get(property.name), root, branch)
		return result
	if value is Array:
		var result: Array = []
		for item in value: result.append(_stored(item, root, visited))
		return result
	if value is Dictionary:
		var result := {}
		for key in value: result[key] = _stored(value[key], root, visited)
		return result
	return value


func _rewrite(value: Variant, replacements: Dictionary, visited: Dictionary) -> Variant:
	if value is PackedScene: return value
	if value is Resource:
		value = replacements.get(value, value)
		if not value is Script and value.resource_path.begins_with("res://") and not Copy.editable_file(value.resource_path.get_slice("::", 0)): return value
		if visited.has(value.get_instance_id()): return value
		visited[value.get_instance_id()] = true
		for property in value.get_property_list():
			if property.name == &"script" or (property.usage & PROPERTY_USAGE_STORAGE) == 0: continue
			var current: Variant = value.get(property.name)
			if current is Resource or current is Array or current is Dictionary:
				value.set(property.name, _rewrite(current, replacements, visited))
	elif value is Array:
		for index in range(value.size()): value[index] = _rewrite(value[index], replacements, visited)
	elif value is Dictionary:
		for key in value: value[key] = _rewrite(value[key], replacements, visited)
	return value
