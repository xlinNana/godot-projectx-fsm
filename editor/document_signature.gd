@tool
extends RefCounted
## Compare stored values, not resource identity, when tracking unsaved changes.


static func signature(resource: Resource) -> String:
	return var_to_str(_stored_value(resource, {})).sha256_text()


static func _stored_value(value: Variant, ancestors: Dictionary) -> Variant:
	if value is PackedScene: return {"scene": value.resource_path if not value.resource_path.is_empty() else str(value.get_instance_id())}
	if value is Resource:
		if ancestors.has(value.get_instance_id()): return "<cycle>"
		var path := ancestors.duplicate()
		path[value.get_instance_id()] = true
		var result := {}
		var script: Script = value.get_script()
		result["script"] = script.resource_path if script != null else value.get_class()
		for property in value.get_property_list():
			if (property.usage & PROPERTY_USAGE_STORAGE) != 0 and property.name != &"script":
				result[property.name] = _stored_value(value.get(property.name), path)
		return result
	if value is Array:
		var result: Array = []
		for item in value: result.append(_stored_value(item, ancestors))
		return result
	if value is Dictionary:
		var result := {}
		for key in value: result[key] = _stored_value(value[key], ancestors)
		return result
	return value
