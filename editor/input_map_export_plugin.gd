@tool
extends EditorExportPlugin
## Godot excludes JSON by default; bundle the project input mapping table on export.

const InputMapping = preload("res://addons/projectx_fsm/runtime/input_map.gd")


func _get_name() -> String:
	return "ProjectXInputMap"


func _export_begin(_features: PackedStringArray, _is_debug: bool, _path: String, _flags: int) -> void:
	if FileAccess.file_exists(InputMapping.DEFAULT_DATA_PATH):
		add_file(InputMapping.DEFAULT_DATA_PATH, FileAccess.get_file_as_bytes(InputMapping.DEFAULT_DATA_PATH), false)
