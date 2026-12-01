@tool
extends EditorContextMenuPlugin
## Native FileSystem menu integration. Eligibility checks must stay lightweight:
## importing/instantiating the model is reserved for the generation service.

const Generator = preload("res://addons/projectx_fsm/editor/entity_prefab_generator.gd")

signal source_selected(path: String)

var _generator: RefCounted = Generator.new()
var _source_path: String = ""


func get_supported_paths(paths: PackedStringArray) -> PackedStringArray:
	var supported := PackedStringArray()
	for path in paths:
		if _generator.is_supported_source(path): supported.append(path)
	return supported


func _popup_menu(paths: PackedStringArray) -> void:
	_source_path = ""
	if paths.size() != 1 or get_supported_paths(paths).size() != 1: return
	_source_path = paths[0]
	add_context_menu_item("一键生成实体配置", _on_generate_requested)


func _on_generate_requested(paths: PackedStringArray = PackedStringArray()) -> void:
	if paths.size() > 1: return
	var source := paths[0] if paths.size() == 1 else _source_path
	if not _generator.is_supported_source(source): return
	source_selected.emit(source)
