@tool
extends RefCounted
## Record external dependency destinations while editing isolated deep copies.
static func clone(source: Resource) -> Dictionary:
	var external := {}
	var draft: Resource = _clone_value(source, source, external, {})
	return {"draft": draft, "external": external}

static func _clone_value(value: Variant, root: Resource, external: Dictionary, copies: Dictionary) -> Variant:
	if value is Script or value is PackedScene: return value
	if value is Resource:
		var path: String = value.resource_path
		if path.begins_with("res://") and not path.contains("::") and not editable_file(path): return value
		if copies.has(value.get_instance_id()): return copies[value.get_instance_id()]
		var draft: Resource = value.duplicate(false)
		copies[value.get_instance_id()] = draft
		if value != root and path.begins_with("res://") and not path.contains("::"): external[draft] = path
		for property in value.get_property_list():
			if property.name != &"script" and (property.usage & PROPERTY_USAGE_STORAGE) != 0:
				draft.set(property.name, _clone_value(value.get(property.name), root, external, copies))
		return draft
	if value is Array:
		var result: Array = value.duplicate()
		for index in range(value.size()): result[index] = _clone_value(value[index], root, external, copies)
		return result
	if value is Dictionary:
		var result: Dictionary = value.duplicate()
		for key in value: result[key] = _clone_value(value[key], root, external, copies)
		return result
	return value

static func _pair(source: Variant, draft: Variant, root: Resource, external: Dictionary, visited: Dictionary) -> void:
	if source is Resource and draft is Resource:
		if visited.has(source.get_instance_id()): return
		visited[source.get_instance_id()] = true
		if source != root and source.resource_path.begins_with("res://") and not source.resource_path.contains("::"):
			external[draft] = source.resource_path
			if not editable_file(source.resource_path): return
		for property in source.get_property_list():
			if property.name == "script" or (property.usage & PROPERTY_USAGE_STORAGE) == 0: continue
			_pair(source.get(property.name), draft.get(property.name), root, external, visited)
	elif source is Array and draft is Array:
		for i in range(source.size()): _pair(source[i], draft[i], root, external, visited)
	elif source is Dictionary and draft is Dictionary:
		for key in source: _pair(source[key], draft[key], root, external, visited)

static func save_dependencies(external: Dictionary) -> Error:
	# Dependencies first, so saving the parent preserves ext_resource references.
	var remaining: Array = []
	for resource in external:
		var path: String = external[resource]
		if resource is PackedScene or path.contains("::") or not editable_file(path): return ERR_INVALID_PARAMETER
		remaining.append(resource)
	for _pass in range(remaining.size() + 1):
		if remaining.is_empty(): return OK
		for resource in remaining.duplicate():
			var dependent := false
			for other in remaining:
				if other != resource and _references(resource, other, {}): dependent = true
			if dependent: continue
			var result := ResourceSaver.save(resource, external[resource])
			if result != OK: return result
			# Parent serialization needs a persistent path for ext_resource links.
			resource.take_over_path(external[resource])
			remaining.erase(resource)
	return ERR_CYCLIC_LINK


static func save_dependencies_preserving_cache(external: Dictionary, dirty_only: Dictionary = {}) -> Error:
	# Save external drafts in dependency order without calling take_over_path()
	# on isolated drafts, so cached resources referenced by open scene tabs
	# keep their resource_path and refresh in place via CACHE_MODE_REPLACE.
	var targets: Dictionary = dirty_only if not dirty_only.is_empty() else external
	var remaining: Array = []
	for resource in targets:
		var path: String = targets[resource]
		if resource is PackedScene or path.contains("::") or not editable_file(path): return ERR_INVALID_PARAMETER
		remaining.append(resource)
	var cached_map := {}
	for _pass in range(remaining.size() + 1):
		if remaining.is_empty(): return OK
		for resource in remaining.duplicate():
			var dependent := false
			for other in remaining:
				if other != resource and _references(resource, other, {}): dependent = true
			if dependent: continue
			var path: String = targets[resource]
			var materialized: Resource = _clone_for_save(resource, resource, external, cached_map, {})
			var result := ResourceSaver.save(materialized, path)
			if result != OK: return result
			var cached: Resource = resource if resource.resource_path == path else ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)
			if cached != null: cached_map[resource] = cached
			remaining.erase(resource)
	return ERR_CYCLIC_LINK


static func _clone_for_save(value: Variant, root: Resource, external: Dictionary, cached_map: Dictionary, copies: Dictionary) -> Variant:
	if value is Script or value is PackedScene: return value
	if value is Resource:
		if value != root:
			if cached_map.has(value): return cached_map[value]
			if external.has(value):
				var ext_path: String = external[value]
				if ResourceLoader.exists(ext_path):
					var loaded := ResourceLoader.load(ext_path)
					if loaded != null: return loaded
			var path: String = value.resource_path
			if path.begins_with("res://") and not path.contains("::"): return value
		if copies.has(value.get_instance_id()): return copies[value.get_instance_id()]
		var draft: Resource = value.duplicate(false)
		copies[value.get_instance_id()] = draft
		for property in value.get_property_list():
			if property.name != &"script" and (property.usage & PROPERTY_USAGE_STORAGE) != 0:
				draft.set(property.name, _clone_for_save(value.get(property.name), root, external, cached_map, copies))
		return draft
	if value is Array:
		var result: Array = value.duplicate()
		for index in range(value.size()): result[index] = _clone_for_save(value[index], root, external, cached_map, copies)
		return result
	if value is Dictionary:
		var result: Dictionary = value.duplicate()
		for key in value: result[key] = _clone_for_save(value[key], root, external, cached_map, copies)
		return result
	return value

static func _references(value: Variant, target: Resource, visited: Dictionary) -> bool:
	if value is PackedScene: return false
	if value is Resource:
		if visited.has(value.get_instance_id()): return false
		visited[value.get_instance_id()] = true
		for property in value.get_property_list():
			if property.name == "script" or (property.usage & PROPERTY_USAGE_STORAGE) == 0: continue
			var item: Variant = value.get(property.name)
			if (item is Resource and item == target) or _references(item, target, visited): return true
	elif value is Array:
		for item in value:
			if (item is Resource and item == target) or _references(item, target, visited): return true
	elif value is Dictionary:
		for item in value.values():
			if (item is Resource and item == target) or _references(item, target, visited): return true
	return false


static func editable_file(path: String) -> bool:
	return path.get_extension().to_lower() in ["tres", "res", "tscn", "scn"]


static func _replace_imports(value: Variant, replacements: Dictionary, visited: Dictionary) -> Variant:
	if value is PackedScene: return value
	if value is Resource:
		if replacements.has(value): return replacements[value]
		if visited.has(value.get_instance_id()): return value
		visited[value.get_instance_id()] = true
		for property in value.get_property_list():
			if property.name != &"script" and (property.usage & PROPERTY_USAGE_STORAGE) != 0:
				var current: Variant = value.get(property.name)
				if current is Resource or current is Array or current is Dictionary:
					value.set(property.name, _replace_imports(current, replacements, visited))
	elif value is Array:
		for index in range(value.size()): value[index] = _replace_imports(value[index], replacements, visited)
	elif value is Dictionary:
		for key in value: value[key] = _replace_imports(value[key], replacements, visited)
	return value
