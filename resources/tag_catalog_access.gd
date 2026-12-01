@tool
extends RefCounted
## Optional integration: the combat plugin never preloads the Tag addon.

const CATALOG_PATH := "res://addons/projectx_tags/catalog.gd"


static func catalog() -> Script:
	if not ResourceLoader.exists(CATALOG_PATH): return null
	return load(CATALOG_PATH) as Script


static func tag_name(id: StringName) -> StringName:
	var source := catalog()
	return source.get_tag_name(id) if source != null else &""


static func has_tag(id: StringName) -> bool:
	var source := catalog()
	return source != null and source.has_tag(id)
