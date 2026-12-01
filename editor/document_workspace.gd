@tool
extends Node
## Native, tabbed views over shared file drafts and file-scoped undo histories.

const FsmEditor = preload("res://addons/projectx_fsm/editor/fsm_editor.gd")
const DocumentWindow = preload("res://addons/projectx_fsm/editor/document_window.gd")
const BlueprintView = preload("res://addons/projectx_blueprint/editor/document_view.gd")
const Store = preload("res://addons/projectx_fsm/editor/document_store.gd")
const PrefabBinding = preload("res://addons/projectx_fsm/editor/prefab_binding.gd")
const Profile = preload("res://addons/projectx_fsm/resources/entity_profile.gd")
const Definition = preload("res://addons/projectx_fsm/resources/fsm_definition.gd")
const Graph = preload("res://addons/projectx_blueprint/graph_definition.gd")
const Copy = preload("res://addons/projectx_fsm/editor/document_copy.gd")
const PropertyPanel = preload("res://addons/projectx_fsm/editor/property_panel.gd")

signal runtime_actor_selected(actor_key: String)
signal entity_monitor_requested(actor_key: String)

var undo_manager: EditorUndoRedoManager
var document_window: Window
var property_panel: Control
var active_blackboard: Control
var _active_blackboard_home: WeakRef
var _blackboard_placeholder: Label
var _sidebar_switching: bool = false
var _last_properties: Dictionary = {}
# Keep existing editor integrations referring to the same unified window.
var fsm_window: Window:
	get: return document_window
var blueprint_window: Window:
	get: return document_window
var store := Store.new()
var records: Dictionary = {}
var histories: Dictionary = {}
var owners: Array[Control] = []
var inspection_owner: Control
var _syncing: bool = false
var _close_dialog: ConfirmationDialog
var _pending_close: String = ""
var _save_dialog: EditorFileDialog
var _pending_save: String = ""
var _switch_scene_dialog: ConfirmationDialog
var _pending_switch_save: Dictionary = {}
var _awaiting_scene_switch: bool = false
var _scene_switch_elapsed: float = 0.0
var _edit_sequence: int = 0
var _scope_revision: int = 0
var _scope_cache_revision: int = -1
var _scope_cache: Dictionary = {}
var _open_resource_cache: Dictionary = {}
var _inspector_ctx_key: Array = []
var _inspector_ctx_cache: Dictionary = {}
var _inspection_contexts: Dictionary = {}
var _inspection_depth: int = 0
var saving_prefab: bool = false
var _runtime_snapshots: Array = []
var _selected_runtime_actor: String = ""


func _exit_tree() -> void:
	# All controls remain under this workspace's scene tree, including the
	# mounted blackboard. Let normal teardown free them without reparenting.
	active_blackboard = null
	_active_blackboard_home = null
	if is_instance_valid(property_panel) and is_instance_valid(property_panel.inspector): property_panel.inspector.edit(null)
	# Undo actions retain resource snapshots. Release them before the editor
	# controls and their Inspector proxies leave the scene tree.
	for history in histories.values():
		history.clear_history()
		history.free()
	histories.clear()
	records.clear()
	store.resources.clear()
	store.paths.clear()
	store.baselines.clear()
	store.embedded_sources.clear()
	store.embedded_baselines.clear()
	_inspection_contexts.clear()
	_last_properties.clear()
	_scope_cache.clear()
	_open_resource_cache.clear()
	_inspector_ctx_cache.clear()
	_inspector_ctx_key.clear()
	_pending_switch_save.clear()
	_awaiting_scene_switch = false


func _ready() -> void:
	add_to_group("projectx_document_workspace")
	document_window = _make_window()
	_ensure_property_panel()
	_close_dialog = ConfirmationDialog.new()
	_close_dialog.title = "关闭未保存的文档"
	_close_dialog.get_ok_button().text = "保存并关闭"
	_close_dialog.add_button("不保存", false, "discard")
	_close_dialog.confirmed.connect(func() -> void:
		var key := _pending_close
		if save_record(key): _close_record(key))
	_close_dialog.custom_action.connect(func(action: StringName) -> void:
		if action == &"discard":
			_close_dialog.hide()
			_discard_record(_pending_close)
			_close_record(_pending_close))
	document_window.add_child(_close_dialog)
	_save_dialog = EditorFileDialog.new()
	_save_dialog.access = EditorFileDialog.ACCESS_RESOURCES
	_save_dialog.file_mode = EditorFileDialog.FILE_MODE_SAVE_FILE
	_save_dialog.filters = PackedStringArray(["*.tres ; ProjectX Resource"])
	_save_dialog.file_selected.connect(_save_as_selected)
	document_window.add_child(_save_dialog)
	_switch_scene_dialog = ConfirmationDialog.new()
	_switch_scene_dialog.title = "切回预制体场景并保存"
	_switch_scene_dialog.get_ok_button().text = "切换并保存"
	_switch_scene_dialog.confirmed.connect(_confirm_switch_and_save)
	_switch_scene_dialog.canceled.connect(_cancel_switch_and_save)
	document_window.add_child(_switch_scene_dialog)
	set_process(false)


func _make_window() -> Window:
	var window := DocumentWindow.new()
	window.configure("FSM / 蓝图编辑器")
	add_child(window)
	window.document_selected.connect(_selected)
	window.document_close_requested.connect(request_close)
	window.save_requested.connect(save_record)
	window.save_all_requested.connect(save_all)
	window.undo_requested.connect(undo_record)
	window.workspace_hidden.connect(_window_hidden)
	window.entity_monitor_requested.connect(func() -> void: entity_monitor_requested.emit(_selected_runtime_actor))
	return window


func show_workspace() -> void:
	document_window.show_workspace()


func show_fsm(editor: Control = null) -> void:
	if editor != null:
		var found := false
		for key in records:
			if records[key].kind == "fsm" and (records[key].owner == editor or _same_path(records[key].path, editor.document_file(), records[key].root, editor.document_root())):
				document_window.select_document(key)
				found = true
				break
		if not found and not editor.document_file().is_empty():
			var key := _key("fsm", editor.document_file(), editor.document_root())
			records[key] = {"kind": "fsm", "path": editor.document_file(), "root": editor.document_root(), "owner": editor, "view": editor,
				"baseline": store.file_signature(editor.document_root())}
			_add_document(key)
	show_workspace()


func show_blueprints() -> void:
	show_workspace()


func open_prefab(node: Node, path: String = "") -> Control:
	if path.is_empty():
		var owner_location: Dictionary = PrefabBinding.resolve_owner_location(node)
		if not owner_location.is_empty() and not owner_location.get("live", true):
			var owner_scene: String = owner_location.get("scene_path", "")
			if not owner_scene.is_empty():
				return open_prefab_path(owner_scene, owner_location.get("node_path", NodePath(".")))
	var binding := PrefabBinding.new()
	if not binding.bind_live(node, path): return null
	return _open_prefab_binding(binding, node.get_entity_profile())


func open_prefab_path(path: String, node_path: NodePath = NodePath(".")) -> Control:
	var binding := PrefabBinding.new()
	var profile: Resource = binding.bind_file(path, node_path)
	if profile == null: return null
	return _open_prefab_binding(binding, profile)


func _open_prefab_binding(binding: RefCounted, profile: Resource) -> Control:
	for key in records:
		var owner: Control = records[key].owner
		if records[key].kind == "fsm" and owner.prefab_binding != null and owner.prefab_binding.key() == binding.key():
			if not sync_clean_prefab_context(owner, profile):
				refresh_prefab_animation_context(owner, profile)
			document_window.select_document(key)
			show_workspace()
			return owner
	var editor := _new_owner()
	editor._set_entity_document(profile, "")
	editor.profile_path = ""
	editor.prefab_binding = binding
	return _register_fsm_editor(editor)


func _has_unsaved_embedded_changes(editor: Control) -> bool:
	if editor == null or editor.prefab_binding == null or editor.entity_profile == null:
		return false
	if store.file_signature(editor.entity_profile) != editor.prefab_binding.baseline:
		return true
	for record in records.values():
		if record.owner != editor or record.kind != "blueprint": continue
		if store.path_for(record.root).is_empty() and store.file_signature(record.root) != record.baseline:
			return true
		if is_instance_valid(record.view) and is_instance_valid(record.view.blackboard_panel):
			var schema: Resource = record.view.blackboard_panel.schema
			if schema != null and store.path_for(schema).is_empty() and store.is_dirty(schema):
				return true
	return false


func _clear_memory_history(resource: Resource) -> void:
	if resource == null: return
	var memory_key := "memory:%s" % resource.get_instance_id()
	if histories.has(memory_key):
		histories[memory_key].clear_history()
		histories[memory_key].free()
		histories.erase(memory_key)


func _invalidate_scope_cache() -> void:
	_scope_revision += 1
	_open_resource_cache.clear()
	_inspector_ctx_key.clear()
	_inspector_ctx_cache.clear()
	if is_instance_valid(property_panel) and property_panel.has_method("invalidate_owns_cache"):
		property_panel.invalidate_owns_cache()


func sync_clean_prefab_context(editor: Control, source: Resource = null, check_hash: bool = false) -> bool:
	if saving_prefab or editor == null or editor.prefab_binding == null or editor.entity_profile == null:
		return false
	var binding: RefCounted = editor.prefab_binding
	binding.refresh_source_location()
	var live_source: Resource = binding.live_source_profile()
	var disk_synced: bool = live_source == null
	if source == null and live_source == null:
		if binding.scene_path in EditorInterface.get_open_scenes():
			return false
		if not check_hash and binding._file_mtime > 0 and binding.file_mtime() == binding._file_mtime:
			return false
	if _has_unsaved_embedded_changes(editor):
		return false
	var current_hash: String = binding.file_hash()
	if source == null:
		source = live_source
		if source == null:
			if current_hash == binding._file_baseline:
				binding._file_mtime = binding.file_mtime()
				return false
			source = binding.source_profile()
	else:
		disk_synced = (live_source == null)
	if not source is Profile:
		return false
	binding.refresh_source_identity(source)
	var source_sig: String = binding._source_signature(source)
	if source_sig == binding.baseline and current_hash == binding._file_baseline:
		if disk_synced:
			binding._file_mtime = binding.file_mtime()
		return false
	if source_sig == binding.baseline:
		binding.accept_clean_source(source, disk_synced)
		return true
	var copy := Copy.clone(source)
	binding.restore_external_paths(source, copy.draft, copy.external)
	var adopted := store.adopt(copy.draft, "", copy.external)
	var next_profile: Resource = adopted.root
	editor._external_paths.merge(adopted.external)
	var existing_schema: Resource = editor.entity_profile.blackboard_schema
	var next_schema: Resource = next_profile.blackboard_schema
	if existing_schema != null and next_schema != null and store.path_for(existing_schema).is_empty() and store.path_for(next_schema).is_empty():
		for property in next_schema.get_property_list():
			if property.name != &"script" and (property.usage & PROPERTY_USAGE_STORAGE) != 0:
				existing_schema.set(property.name, next_schema.get(property.name))
		next_profile.blackboard_schema = existing_schema
		_clear_memory_history(existing_schema)
		if store.embedded_baselines.has(existing_schema):
			store.embedded_sources[existing_schema] = store._saved_copy(existing_schema)
			store.embedded_baselines[existing_schema] = store.file_signature(existing_schema)
	var previous_fsm: Resource = editor.entity_profile.fsm
	for property in next_profile.get_property_list():
		if property.name != &"script" and (property.usage & PROPERTY_USAGE_STORAGE) != 0:
			editor.entity_profile.set(property.name, next_profile.get(property.name))
	if editor.entity_profile.fsm != null:
		if previous_fsm != null and previous_fsm != editor.entity_profile.fsm and store.path_for(previous_fsm).is_empty():
			_clear_memory_history(previous_fsm)
		editor.definition = editor.entity_profile.fsm
	store.embedded_sources[editor.entity_profile] = store._saved_copy(editor.entity_profile)
	store.embedded_baselines[editor.entity_profile] = store.file_signature(editor.entity_profile)
	for record in records.values():
		if record.kind == "fsm" and record.owner == editor:
			record.baseline = store.file_signature(editor.entity_profile)
			record.saved_copy = Copy.clone(editor.entity_profile).draft
	binding.accept_clean_source(source, disk_synced)
	_invalidate_scope_cache()
	if is_instance_valid(editor.preview): editor.preview.invalidate_animation_context()
	if is_instance_valid(editor._shared_transition_viewer): editor._shared_transition_viewer.invalidate_animation_context()
	if is_instance_valid(editor._blend_page):
		editor._blend_page.preview.invalidate_animation_context()
		editor._blend_page.refresh(true)
	editor.call_deferred("refresh")
	return true


func poll_live_prefab_contexts() -> Array[Control]:
	var updated: Array[Control] = []
	if saving_prefab: return updated
	var edited_root := EditorInterface.get_edited_scene_root()
	if edited_root == null or edited_root.scene_file_path.is_empty(): return updated
	for owner in owners:
		if not is_instance_valid(owner) or owner.prefab_binding == null: continue
		owner.prefab_binding.refresh_source_location()
		if owner.prefab_binding.scene_path != edited_root.scene_file_path: continue
		if sync_clean_prefab_context(owner) or refresh_prefab_animation_context(owner):
			updated.append(owner)
	return updated


func refresh_prefab_animation_context(editor: Control, source: Resource = null) -> bool:
	if saving_prefab or editor == null or editor.prefab_binding == null or editor.entity_profile == null: return false
	if sync_clean_prefab_context(editor, source): return true
	var binding: RefCounted = editor.prefab_binding
	var live_source: Resource = binding.live_source_profile()
	var disk_synced := false
	if source == null:
		source = live_source
		if source == null and binding._pending_disk_visual_refresh and not (binding.scene_path in EditorInterface.get_open_scenes()):
			source = binding.source_profile()
			disk_synced = true
	else:
		disk_synced = (live_source == null and not (binding.scene_path in EditorInterface.get_open_scenes()))
	if source == null: return false
	binding.refresh_source_identity(source)
	if not binding.can_refresh_visual(source, store.file_signature(editor.entity_profile.visual_profile)): return false
	var visual: Resource
	if source.visual_profile != null:
		var copy := Copy.clone(source.visual_profile)
		# Cached source libraries may have lost their path when a separate file
		# draft was saved. Preserve their original external-file identity too.
		for name in source.visual_profile.animation_libraries:
			var original: Resource = source.visual_profile.animation_libraries[name]
			var path: String = binding.source_file_for(original)
			if path.begins_with("res://") and not path.contains("::"):
				copy.external[copy.draft.animation_libraries[name]] = path
		var adopted := store.adopt(copy.draft, "", copy.external)
		visual = adopted.root
		editor._external_paths.merge(adopted.external)
	editor.entity_profile.visual_profile = visual
	# Advance just the saved presentation snapshot. Behavior/blackboard drafts
	# and their undo histories remain intact, including unsaved FSM edits.
	var saved: Resource = store.embedded_sources.get(editor.entity_profile)
	if saved != null:
		saved.visual_profile = store._saved_copy(visual) if visual != null else null
		store.embedded_baselines[editor.entity_profile] = store.file_signature(saved)
		for record in records.values():
			if record.kind == "fsm" and record.owner == editor:
				record.baseline = store.file_signature(saved)
				record.saved_copy = store._saved_copy(saved)
	binding.accept_visual_context(source, disk_synced)
	_invalidate_scope_cache()
	if is_instance_valid(editor.preview): editor.preview.invalidate_animation_context()
	if is_instance_valid(editor._shared_transition_viewer): editor._shared_transition_viewer.invalidate_animation_context()
	if is_instance_valid(editor._blend_page):
		editor._blend_page.preview.invalidate_animation_context()
		editor._blend_page.refresh(true)
	editor.call_deferred("refresh")
	return true


func note_native_scene_saved(path: String) -> void:
	if saving_prefab: return
	for owner in owners:
		if owner.prefab_binding == null: continue
		owner.prefab_binding.refresh_source_location()
		if owner.prefab_binding.scene_path == path: owner.prefab_binding.note_scene_saved()


func flush_native_scene_saved(path: String) -> void:
	if saving_prefab: return
	note_native_scene_saved(path)
	for key in records.keys():
		var record: Dictionary = records[key]
		if record.kind == "fsm" and record.owner.prefab_binding != null and record.owner.prefab_binding.scene_path == path:
			sync_clean_prefab_context(record.owner)
			refresh_prefab_animation_context(record.owner)
			if _record_dirty(record): save_prefab_editor(record.owner)
	_refresh_all()


func unsaved_status(for_scene: String = "") -> String:
	for record in records.values():
		if not for_scene.is_empty() and (record.owner.prefab_binding == null or record.owner.prefab_binding.scene_path != for_scene): continue
		if _record_dirty(record): return "FSM / 蓝图工作区有未保存的对象配置或行为修改。"
	return ""


func _collect_prefab_dependencies(editor: Control) -> Dictionary:
	var dependencies := {}
	for dependency in editor._external_paths:
		var path: String = editor._external_paths[dependency]
		if not dependency is PackedScene and not path.contains("::") and Copy.editable_file(path) and Copy._references(editor.entity_profile, dependency, {}):
			dependencies[dependency] = path
	for dependency in store.paths:
		var path: String = store.paths[dependency]
		if not dependencies.has(dependency) and not dependency is PackedScene and not path.contains("::") and Copy.editable_file(path) and Copy._references(editor.entity_profile, dependency, {}):
			dependencies[dependency] = path
	return dependencies


func _needs_prefab_scene_save(editor: Control, binding: RefCounted, target: String) -> bool:
	if target.is_empty() or target != binding.scene_path or not FileAccess.file_exists(target):
		return true
	var profile_sig := store.file_signature(editor.entity_profile)
	if profile_sig != binding.baseline:
		return true
	var edited_root := EditorInterface.get_edited_scene_root()
	if edited_root != null and edited_root.scene_file_path == binding.scene_path \
		and binding.file_hash() == binding._file_baseline \
		and not binding._disk_profile_baseline.is_empty() \
		and profile_sig != binding._disk_profile_baseline:
		return true
	return false


func _is_automated_test() -> bool:
	var args := OS.get_cmdline_user_args()
	return args.has("--projectx-prefab-editor-test") or args.has("--projectx-timeline-window-test")


func _sync_property_status(editor: Control, is_error: bool) -> void:
	if is_instance_valid(property_panel) and property_panel.owner_editor == editor and is_instance_valid(editor._status):
		property_panel.set_status(editor._status.text, is_error)


func _mark_prefab_records_saved(editor: Control, binding: RefCounted, status_text: String) -> void:
	store.mark_saved(editor.entity_profile)
	for record in records.values():
		if record.owner == editor and record.kind == "fsm":
			record.path = binding.scene_path
			record.baseline = store.file_signature(editor.entity_profile)
			record.saved_copy = Copy.clone(editor.entity_profile).draft
		elif record.owner == editor and record.kind == "blueprint" and store.path_for(record.root).is_empty():
			store.remember_embedded(record.root, record.root)
			store.mark_saved(record.root)
			record.baseline = store.file_signature(record.root)
			record.saved_copy = Copy.clone(record.root).draft
	_refresh_all()
	editor._status.text = status_text
	_sync_property_status(editor, false)


func _offer_switch_and_save(editor: Control, target: String, binding: RefCounted, status_view: Control = null) -> void:
	if not is_instance_valid(_switch_scene_dialog) or not is_instance_valid(document_window) or not document_window.visible or _is_automated_test():
		return
	var edited_root := EditorInterface.get_edited_scene_root()
	var previous_scene: String = edited_root.scene_file_path if edited_root != null else ""
	_pending_switch_save = {
		"editor": editor,
		"destination": target,
		"scene_path": binding.scene_path,
		"previous_scene": previous_scene,
		"status_view": status_view,
	}
	_switch_scene_dialog.dialog_text = "当前修改包含保存在预制体场景中的配置（如共享黑板或表现配置），\n而预制体所属场景「%s」（%s）正在后台标签页中打开。\n\n是否自动切换到该场景并保存（会保留该场景当前的未保存改动）？" % [
		binding.scene_path.get_file(),
		binding.scene_path,
	]
	if _switch_scene_dialog.visible:
		_switch_scene_dialog.grab_focus()
	else:
		_switch_scene_dialog.popup_centered()


func _confirm_switch_and_save() -> void:
	if _pending_switch_save.is_empty(): return
	var scene_path: String = _pending_switch_save.get("scene_path", "")
	if scene_path.is_empty():
		_pending_switch_save.clear()
		return
	EditorInterface.open_scene_from_path(scene_path)
	_awaiting_scene_switch = true
	_scene_switch_elapsed = 0.0
	set_process(true)
	_try_complete_switch_save()


func _cancel_switch_and_save() -> void:
	_pending_switch_save.clear()
	_awaiting_scene_switch = false
	_pending_close = ""
	set_process(false)


func _process(delta: float) -> void:
	if not _awaiting_scene_switch:
		set_process(false)
		return
	_scene_switch_elapsed += delta
	if _try_complete_switch_save():
		return
	if _scene_switch_elapsed >= 3.0:
		var editor: Control = _pending_switch_save.get("editor")
		var scene_path: String = _pending_switch_save.get("scene_path", "")
		var status_view: Control = _pending_switch_save.get("status_view")
		var message := "未能切换到预制体场景「%s」，请手动切回该场景后重试。" % scene_path.get_file()
		if is_instance_valid(editor): editor._status.text = message
		if is_instance_valid(status_view) and status_view.has_method("set_status"): status_view.set_status(message, true)
		_cancel_switch_and_save()


func _try_complete_switch_save() -> bool:
	if _pending_switch_save.is_empty():
		_awaiting_scene_switch = false
		set_process(false)
		return true
	var scene_path: String = _pending_switch_save.get("scene_path", "")
	var edited_root := EditorInterface.get_edited_scene_root()
	if edited_root == null or edited_root.scene_file_path != scene_path:
		return false
	var payload := _pending_switch_save.duplicate()
	_pending_switch_save.clear()
	_awaiting_scene_switch = false
	set_process(false)
	var editor: Control = payload.get("editor")
	var destination: String = payload.get("destination", "")
	var previous_scene: String = payload.get("previous_scene", "")
	var status_view: Control = payload.get("status_view")
	var saved := false
	if is_instance_valid(editor):
		saved = save_prefab_editor(editor, destination, status_view)
		if is_instance_valid(status_view) and status_view.has_method("set_status"):
			status_view.set_status("已保存蓝图及预制体共享黑板。" if saved else editor._status.text, not saved)
	if saved and not _pending_close.is_empty() and records.has(_pending_close) and not _record_dirty(records[_pending_close]):
		_close_record(_pending_close)
	elif not saved:
		_pending_close = ""
	if not previous_scene.is_empty() and previous_scene != scene_path and previous_scene in EditorInterface.get_open_scenes():
		EditorInterface.open_scene_from_path(previous_scene)
	if is_instance_valid(document_window) and document_window.visible:
		document_window.grab_focus()
	return true


func save_prefab_editor(editor: Control, destination: String = "", status_view: Control = null) -> bool:
	if saving_prefab or editor.prefab_binding == null: return false
	if is_instance_valid(editor.timeline) and editor.timeline.has_method("_finish_rename"):
		editor.timeline._finish_rename(true)
	if editor.has_method("commit_condition_edits"):
		editor.commit_condition_edits()
	sync_clean_prefab_context(editor, null, true)
	refresh_prefab_animation_context(editor)
	var errors: PackedStringArray = editor.validate_document()
	if not errors.is_empty():
		_sync_property_status(editor, true)
		return false
	var binding: RefCounted = editor.prefab_binding
	var target: String = destination if not destination.is_empty() else binding.scene_path
	if target.is_empty():
		editor._status.text = "请先保存预制体场景。"
		_sync_property_status(editor, true)
		return false
	# Scene::subresources are owned by PackedScene; only real external files
	# belong to the dependency saver.
	var dependencies := _collect_prefab_dependencies(editor)
	if not _needs_prefab_scene_save(editor, binding, target):
		var dirty_dependencies := {}
		for dependency in dependencies:
			var dep_path: String = dependencies[dependency]
			if store.is_dirty(dependency) or not FileAccess.file_exists(dep_path):
				dirty_dependencies[dependency] = dep_path
		if not dirty_dependencies.is_empty():
			var ext_result := Copy.save_dependencies_preserving_cache(dependencies, dirty_dependencies)
			if ext_result != OK:
				editor._status.text = "关联资源保存失败：" + error_string(ext_result)
				_sync_property_status(editor, true)
				return false
			var saved_names := PackedStringArray()
			var fs := EditorInterface.get_resource_filesystem()
			for dep_path in dirty_dependencies.values():
				if fs != null: fs.update_file(dep_path)
				saved_names.append(dep_path.get_file())
			_mark_prefab_records_saved(editor, binding, "已保存：" + ", ".join(saved_names))
		else:
			_mark_prefab_records_saved(editor, binding, "已是最新状态：" + binding.scene_path.get_file())
		return true
	if not binding.can_save(target):
		editor._status.text = binding.last_error
		_sync_property_status(editor, true)
		if binding.requires_scene_switch:
			_offer_switch_and_save(editor, target, binding, status_view)
		return false
	binding.refresh_source_identity(binding.live_source_profile())
	var result := Copy.save_dependencies_preserving_cache(dependencies)
	if result != OK:
		editor._status.text = "关联资源保存失败：" + error_string(result)
		_sync_property_status(editor, true)
		return false
	var fs := EditorInterface.get_resource_filesystem()
	if fs != null:
		for dep_path in dependencies.values():
			fs.update_file(dep_path)
	saving_prefab = true
	var saved: bool = binding.save(editor.entity_profile, target, dependencies)
	saving_prefab = false
	if not saved:
		editor._status.text = binding.last_error
		_sync_property_status(editor, true)
		return false
	for owner in owners:
		if owner != editor and owner.prefab_binding != null and owner.prefab_binding.scene_path == binding.scene_path:
			owner.prefab_binding.note_scene_saved()
	_mark_prefab_records_saved(editor, binding, "已保存预制体：" + binding.scene_path)
	return true


func open_entity(profile: Resource, path: String = "") -> Control:
	if path.is_empty(): path = profile.resource_path
	for key in records:
		if records[key].kind == "fsm" and _same_path(records[key].path, path, records[key].root, profile):
			document_window.select_document(key)
			show_workspace()
			records[key].owner._inspect(records[key].root)
			return records[key].owner
	var editor := _new_owner()
	editor._set_entity_document(profile, path)
	return _register_fsm_editor(editor)


func open_fsm(resource: Resource, path: String = "", profile: Resource = null) -> Control:
	if path.is_empty(): path = resource.resource_path
	if path.contains("::") and path.get_slice("::", 0).get_extension().to_lower() in ["tscn", "scn"]:
		return open_prefab_path(path.get_slice("::", 0))
	if profile != null: return open_entity(profile, profile.resource_path)
	if path.is_empty(): path = resource.resource_path
	var live := _live_fsm_context(resource, path)
	if live != null: return open_prefab(live)
	# A direct FSM view has no implicit ownership when several objects use it.
	for key in records:
		if records[key].kind == "fsm" and _same_path(records[key].path, path, records[key].root, resource):
			document_window.select_document(key)
			show_workspace()
			return records[key].owner
	var editor := _new_owner()
	editor._set_document(resource, path)
	return _register_fsm_editor(editor)


func _live_fsm_context(resource: Resource, path: String) -> Node:
	var matches: Array[Node] = []
	_collect_live_fsm_contexts(EditorInterface.get_edited_scene_root(), resource, path, matches)
	for selected in EditorInterface.get_selection().get_selected_nodes():
		var candidate: Node = selected
		while candidate != null:
			if matches.has(candidate): return candidate
			candidate = candidate.get_parent()
	return matches[0] if matches.size() == 1 else null


func _collect_live_fsm_contexts(node: Node, resource: Resource, path: String, matches: Array[Node]) -> void:
	if node == null: return
	if node.has_method("get_entity_profile"):
		var profile: Resource = node.get_entity_profile()
		if profile != null and profile.fsm != null and (profile.fsm == resource \
			or (not path.is_empty() and _same_path(profile.fsm.resource_path, path, profile.fsm, resource))):
			matches.append(node)
	for child in node.get_children(): _collect_live_fsm_contexts(child, resource, path, matches)


func _register_fsm_editor(editor: Control) -> Control:
	_intern_owner(editor)
	var root: Resource = editor.document_root()
	var path: String = editor.document_file()
	var key := _key("fsm", path, root) + ("#" + String(editor.prefab_binding.node_path) if editor.prefab_binding != null else "")
	# Direct FSM opening may have resolved the same unique object context.
	if records.has(key):
		owners.erase(editor)
		editor.queue_free()
		var existing_owner: Control = records[key].owner
		if existing_owner.prefab_binding != null:
			if not sync_clean_prefab_context(existing_owner):
				refresh_prefab_animation_context(existing_owner)
		document_window.select_document(key)
		show_workspace()
		return existing_owner
	records[key] = {"kind": "fsm", "path": path, "root": root, "owner": editor, "view": editor,
		"baseline": store.file_signature(root), "saved_copy": Copy.clone(root).draft}
	_attach_owner(editor)
	_add_document(key)
	editor.refresh()
	_refresh_all()
	show_workspace()
	return editor


func _live_prefab_owner(node: Node, resource: Resource) -> Node:
	if node == null: return null
	if node.has_method("get_entity_profile"):
		var profile: Resource = node.get_entity_profile()
		if profile == resource or Copy._references(profile, resource, {}): return node
	for child in node.get_children():
		var found := _live_prefab_owner(child, resource)
		if found != null: return found
	return null


func open_graph(resource: Resource, path: String = "", preferred_owner: Control = null, context: String = "") -> Control:
	if preferred_owner == null:
		var live_owner := _live_prefab_owner(EditorInterface.get_edited_scene_root(), resource)
		if live_owner != null: preferred_owner = open_prefab(live_owner)
	if preferred_owner != null and preferred_owner.prefab_binding != null:
		for graph_resource in preferred_owner.entity_profile.blueprint_graphs():
			if graph_resource != null and graph_resource.graph_id == resource.graph_id:
				resource = graph_resource
				break
	var source_path: String = path if not path.is_empty() else resource.resource_path
	if source_path.contains("::") and source_path.get_slice("::", 0).get_extension().to_lower() in ["tscn", "scn"]:
		if preferred_owner == null: preferred_owner = open_prefab_path(source_path.get_slice("::", 0))
		if preferred_owner == null: return null
		for graph_resource in preferred_owner.entity_profile.blueprint_graphs():
			if graph_resource != null and graph_resource.graph_id == resource.graph_id:
				resource = graph_resource
				break
		path = ""
	if path.is_empty(): path = store.path_for(resource)
	if path.is_empty() and not resource.resource_path.contains("::"): path = resource.resource_path
	for key in records:
		if records[key].kind == "blueprint" and _same_path(records[key].path, path, records[key].root, resource):
			if preferred_owner != null and records[key].owner != preferred_owner:
				records[key].owner = preferred_owner
				records[key].view.configure(preferred_owner, records[key].root, records[key].path, false)
			document_window.select_document(key)
			show_workspace()
			records[key].owner._inspect(records[key].root, records[key].root)
			return records[key].view
	var editor := preferred_owner if preferred_owner != null else owner_for_resource(resource)
	var draft: Resource = resource
	var standalone := false
	if not path.is_empty() and store.resources.has(Store.file_key(path)):
		draft = store.resources[Store.file_key(path)]
		if editor == null: editor = owner_for_resource(draft)
	if editor == null:
		editor = _new_owner()
		editor._set_standalone_graph(resource, path)
		_intern_owner(editor)
		draft = editor._standalone_graph
		standalone = true
		_attach_owner(editor)
	else:
		standalone = editor._editing_standalone and not editor._standalone_owned
	var key := _key("blueprint", path, draft)
	var view := BlueprintView.new()
	view.configure(editor, draft, path, standalone)
	view.owner_fsm_requested.connect(show_fsm)
	view.runtime_actor_selected.connect(func(actor_key: String) -> void: runtime_actor_selected.emit(actor_key))
	view.entity_monitor_requested.connect(func(actor_key: String) -> void: entity_monitor_requested.emit(actor_key))
	records[key] = {"kind": "blueprint", "path": path, "root": draft, "owner": editor, "view": view,
		"baseline": store.file_signature(draft), "context": context,
		"saved_copy": Copy.clone(draft).draft if path.is_empty() else null}
	_add_document(key)
	if not _runtime_snapshots.is_empty():
		view.set_runtime_snapshots(_runtime_snapshots, _selected_runtime_actor)
	_refresh_all()
	show_workspace()
	editor._inspect(draft, draft)
	return view


func _add_document(key: String) -> void:
	_invalidate_scope_cache()
	var record: Dictionary = records[key]
	var icon_name := "AnimationTree" if record.kind == "fsm" else "VisualShader"
	var icon := EditorInterface.get_base_control().get_theme_icon(icon_name, "EditorIcons")
	document_window.add_document(key, record.view, _label(record), _tooltip(record), icon)


func _new_owner() -> Control:
	var editor := FsmEditor.new()
	editor.undo_manager = undo_manager
	add_child(editor)
	editor.document_host = self
	editor.hide()
	owners.append(editor)
	return editor


func _attach_owner(editor: Control) -> void:
	editor.document_host = self
	editor.history_provider = history_for.bind(editor)
	editor.dirty_provider = editor_is_dirty.bind(editor)
	editor.document_changed.connect(_editor_changed.bind(editor))
	editor.document_saved.connect(_editor_saved.bind(editor))
	editor.document_edit_committed.connect(_history_committed.bind(editor))
	editor.graph_open_requested.connect(func(graph: Resource, context: String) -> void:
		open_graph(graph, store.path_for(graph), editor, context))
	editor.role_graph_open_requested.connect(_open_role.bind(editor))
	editor.runtime_actor_selected.connect(func(actor_key: String) -> void: runtime_actor_selected.emit(actor_key))
	editor.entity_monitor_requested.connect(func(actor_key: String) -> void: entity_monitor_requested.emit(actor_key))
	if not _runtime_snapshots.is_empty():
		editor.set_runtime_snapshots(_runtime_snapshots, _selected_runtime_actor)


func _open_role(editor: Control) -> void:
	if editor.object_blueprint() == null:
		editor._new_object_blueprint()
		return
	open_graph(editor.object_blueprint(), store.path_for(editor.object_blueprint()), editor, "对象蓝图")


func _intern_owner(editor: Control) -> void:
	if editor._editing_standalone and not editor._standalone_owned:
		var graph_adopted := store.adopt(editor._standalone_graph, editor._standalone_path, editor._standalone_external)
		editor._standalone_graph = graph_adopted.root
		editor._standalone_external = graph_adopted.external
	if editor.entity_profile != null:
		var adopted := store.adopt(editor.entity_profile, "" if editor.prefab_binding != null else editor.profile_path, editor._external_paths)
		editor.entity_profile = adopted.root
		editor._external_paths = adopted.external
		if editor.entity_profile.fsm != null: editor.definition = editor.entity_profile.fsm
		if editor.prefab_binding != null and not store.embedded_baselines.has(editor.entity_profile):
			store.remember_embedded(editor.entity_profile, editor.prefab_binding.source_profile())
	elif not editor._editing_standalone:
		var adopted := store.adopt(editor.definition, editor.document_path, editor._external_paths)
		editor.definition = adopted.root
		editor._external_paths = adopted.external
	for resource in store.paths: _transfer_memory_history(resource, store.paths[resource])
	_invalidate_scope_cache()


func owner_for_resource(resource: Resource) -> Control:
	if resource == null: return null
	if is_instance_valid(inspection_owner) and inspection_owner._owns_resource(resource): return inspection_owner
	for editor in owners:
		if is_instance_valid(editor) and editor._owns_resource(resource): return editor
	return null


func is_open_resource(resource: Resource) -> bool:
	if resource == null: return false
	var id := resource.get_instance_id()
	if _open_resource_cache.has(id):
		return _open_resource_cache[id]
	var open := false
	for record in records.values():
		if _record_uses(record, resource):
			open = true
			break
	_open_resource_cache[id] = open
	return open


func _record_uses(record: Dictionary, resource: Resource) -> bool:
	if record.root == resource or Copy._references(record.root, resource, {}): return true
	if record.kind == "blueprint" and is_instance_valid(record.view.blackboard_panel):
		if record.owner.entity_profile != null and record.owner.entity_profile == resource: return true
		var schema: Resource = record.view.blackboard_panel.schema
		if schema == resource or Copy._references(schema, resource, {}): return true
	return false


func note_inspection(editor: Control, resource: Resource, context: Resource = null) -> void:
	inspection_owner = editor
	if context == null: context = editor._standalone_graph if editor._editing_standalone and not editor._standalone_owned else editor.document_root()
	_inspection_contexts[resource] = context


func inspect_resource(editor: Control, resource: Resource, context: Resource = null, reveal: bool = true) -> void:
	# Initial document setup happens before registration. The selected tab
	# will open its properties once scoped editing/history routes are attached.
	var key := _property_record_key(editor, resource, context)
	if key.is_empty(): return
	context = records[key].root
	if document_window.current_document_key() != key:
		_sidebar_switching = true
		document_window.select_document(key)
		_sidebar_switching = false
	_bind_blackboard(records[key])
	note_inspection(editor, resource, context)
	_last_properties[key] = {"resource": resource, "context": context}
	_ensure_property_panel()
	_inspection_depth += 1
	property_panel.inspect_resource(editor, resource, context, reveal)
	_inspection_depth -= 1


func _ensure_property_panel() -> void:
	if is_instance_valid(property_panel) or not is_instance_valid(document_window): return
	property_panel = PropertyPanel.new()
	document_window.properties_page.add_child(property_panel)
	property_panel.inspection_requested.connect(_property_inspection_requested)
	property_panel.save_requested.connect(_property_save_requested)
	property_panel.undo_requested.connect(_property_undo_requested)
	property_panel.reveal_requested.connect(func() -> void: document_window.sidebar_tabs.current_tab = 0)
	_blackboard_placeholder = Label.new()
	_blackboard_placeholder.text = "打开对象或 FSM 后，在这里编辑共享黑板。"
	_blackboard_placeholder.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	document_window.blackboard_page.add_child(_blackboard_placeholder)


func _park_active_blackboard() -> void:
	if is_instance_valid(active_blackboard):
		active_blackboard.hide()
		var home: Control = _active_blackboard_home.get_ref() if _active_blackboard_home != null else null
		if is_instance_valid(home):
			if active_blackboard.get_parent() != home: active_blackboard.reparent(home)
		else:
			active_blackboard.queue_free()
	active_blackboard = null
	_active_blackboard_home = null
	if is_instance_valid(_blackboard_placeholder): _blackboard_placeholder.show()


func _bind_blackboard(record: Dictionary) -> void:
	var view: Control = record.owner if record.kind == "fsm" else record.view
	var panel: Control = view.blackboard_panel
	if panel == active_blackboard and is_instance_valid(panel): return
	_park_active_blackboard()
	if not is_instance_valid(panel) or not is_instance_valid(view.blackboard_home): return
	active_blackboard = panel
	_active_blackboard_home = weakref(view.blackboard_home)
	panel.reparent(document_window.blackboard_page)
	panel.show()
	if is_instance_valid(_blackboard_placeholder): _blackboard_placeholder.hide()


func _sync_sidebar_blackboard() -> void:
	var key: String = document_window.current_document_key()
	if records.has(key): _bind_blackboard(records[key])
	else: _park_active_blackboard()


func _property_record_key(editor: Control, resource: Resource, context: Resource = null) -> String:
	if not is_instance_valid(editor) or resource == null: return ""
	if _scope_cache_revision != _scope_revision:
		_scope_cache_revision = _scope_revision
		_scope_cache.clear()
	var eid := editor.get_instance_id()
	var cid := context.get_instance_id() if context != null else 0
	var rid := resource.get_instance_id()
	var by_editor: Dictionary = _scope_cache.get(eid, {})
	var by_context: Dictionary = by_editor.get(cid, {})
	if by_context.has(rid):
		var cached_key: String = by_context[rid]
		if cached_key.is_empty() or records.has(cached_key):
			return cached_key
	var resolved := _resolve_property_record_key(editor, resource, context)
	if not _scope_cache.has(eid):
		_scope_cache[eid] = {}
	if not _scope_cache[eid].has(cid):
		_scope_cache[eid][cid] = {}
	_scope_cache[eid][cid][rid] = resolved
	return resolved


func _resolve_property_record_key(editor: Control, resource: Resource, context: Resource = null) -> String:
	for key in records:
		var record: Dictionary = records[key]
		if record.owner == editor and record.root == context and _record_uses(record, resource): return key
	if context != null: return ""
	for key in records:
		var record: Dictionary = records[key]
		if record.owner == editor and record.kind == "fsm" and _record_uses(record, resource): return key
	for key in records:
		var record: Dictionary = records[key]
		if record.owner == editor and _record_uses(record, resource): return key
	return ""


func _property_scope(resource: Resource, editor: Control) -> bool:
	return not _property_record_key(editor, resource).is_empty()


func _property_edit(resource: Resource, changes: Dictionary, title: String, editor: Control, context: Resource) -> void:
	if _property_record_key(editor, resource, context).is_empty(): return
	note_inspection(editor, resource, context)
	editor.edit_node_configuration(resource, prepare_changes(editor, changes), title, context)


func _property_inspection_requested(editor: Control, resource: Resource, context: Resource = null) -> void:
	if not _property_scope(resource, editor):
		resource = _prepare_value(editor, resource)
	if _property_scope(resource, editor): inspect_resource(editor, resource, context)


func _property_save_requested(editor: Control) -> void:
	if not is_instance_valid(property_panel): return
	var key := _property_record_key(editor, property_panel.get_edited_resource(), property_panel.inspection_context)
	if not key.is_empty():
		var saved := save_record(key)
		property_panel.set_status(editor._status.text, not saved)


func _property_undo_requested(editor: Control, redo: bool) -> void:
	if not is_instance_valid(property_panel): return
	var key := _property_record_key(editor, property_panel.get_edited_resource(), property_panel.inspection_context)
	if key.is_empty(): return
	undo_record(key, redo)
	_refresh_property_panel()
	var resource: Resource = property_panel.get_edited_resource()
	if resource != null: resource.notify_property_list_changed()


func inspector_context_for(object: Object) -> Dictionary:
	if not object is Resource or not is_instance_valid(property_panel) or not property_panel.owns_inspection(object): return {}
	var editor: Control = property_panel.owner_editor
	if not _property_scope(object, editor): return {}
	var context: Resource = property_panel.inspection_context
	var cache_key: Array = [_scope_revision, editor.get_instance_id(), context.get_instance_id() if context != null else 0]
	if cache_key == _inspector_ctx_key and not _inspector_ctx_cache.is_empty():
		return _inspector_ctx_cache
	var inspect_nested := func(resource: Resource) -> void:
		_property_inspection_requested(editor, resource, context)
	var open_condition := func(edge: Resource) -> void:
		editor.open_condition_window(edge)
	_inspector_ctx_key = cache_key
	_inspector_ctx_cache = {"document_provider": func() -> Resource: return editor.definition,
		"document_edit": _property_edit.bind(editor, context),
		"entity_profile_provider": editor.animation_profile,
		"document_scope": _property_scope.bind(editor),
		"inspected_object_provider": property_panel.get_edited_resource,
		"resource_inspection": inspect_nested,
		"open_condition_window": open_condition,
		"transition_viewer_provider": editor.acquire_transition_viewer,
		"scoped_document_editing": true}
	return _inspector_ctx_cache


func _refresh_property_panel() -> void:
	if not is_instance_valid(property_panel): return
	var editor: Control = property_panel.owner_editor
	var resource: Resource = property_panel.get_edited_resource()
	var owner_is_open: bool = false
	for record in records.values():
		if record.owner == editor:
			owner_is_open = true
			break
	if not owner_is_open or (resource != null and _property_record_key(editor, resource, property_panel.inspection_context).is_empty()):
		property_panel.clear_owner(editor)


func inspection_context_for(resource: Resource, editor: Control) -> Resource:
	var context: Resource = _inspection_contexts.get(resource)
	for record in records.values():
		if record.root == context and _record_uses(record, resource): return context
	return editor._standalone_graph if editor._editing_standalone and not editor._standalone_owned else editor.document_root()


func prepare_changes(editor: Control, changes: Dictionary) -> Dictionary:
	var prepared := {}
	for key in changes: prepared[key] = _prepare_value(editor, changes[key])
	return prepared


func _prepare_value(editor: Control, value: Variant) -> Variant:
	if value is Resource and not value is Script:
		if editor._owns_resource(value) or store.paths.has(value): return value
		var path: String = value.resource_path if not value.resource_path.contains("::") else ""
		var copy := Copy.clone(value)
		var adopted := store.adopt(copy.draft, path, copy.external)
		var external: Dictionary = editor._standalone_external if editor._editing_standalone and not editor._standalone_owned else editor._external_paths
		external.merge(adopted.external)
		if not path.is_empty(): external[adopted.root] = path
		return adopted.root
	if value is Array:
		var result: Array = value.duplicate()
		for index in range(result.size()): result[index] = _prepare_value(editor, result[index])
		return result
	if value is Dictionary:
		var result := {}
		for key in value: result[key] = _prepare_value(editor, value[key])
		return result
	return value


func is_internal_inspection() -> bool:
	if _inspection_depth > 0: return true
	for editor in get_tree().get_nodes_in_group("projectx_fsm_editor"):
		if editor._inspecting_internal: return true
	return false


func active_editor() -> Control:
	return inspection_owner if is_instance_valid(inspection_owner) else owners[0] if not owners.is_empty() else null


func history_for(resource: Object, editor: Control) -> UndoRedo:
	var root: Resource = editor.document_root()
	if editor._editing_standalone and not editor._standalone_owned and editor._contains_resource(editor._standalone_graph, resource, {}):
		root = editor._standalone_graph
	# External blueprint/schema fields belong to their own file history, even
	# when edited through an FSM Inspector or a referenced Blueprint tab.
	if store.paths.has(resource): root = resource
	else:
		for record in records.values():
			if record.kind == "blueprint" and (record.root == resource or editor._contains_resource(record.root, resource, {})):
				root = record.root
				break
		for candidate in store.paths:
			if candidate != root and editor._contains_resource(root, candidate, {}) and (candidate == resource or editor._contains_resource(candidate, resource, {})):
				root = candidate
	var path := store.path_for(root)
	var key := Store.file_key(path) if not path.is_empty() else "memory:%s" % root.get_instance_id()
	if not histories.has(key): histories[key] = UndoRedo.new()
	return histories[key]


func _resolve_undo_history(record: Dictionary, redo: bool = false) -> UndoRedo:
	var history: UndoRedo
	var sequence: int = 9223372036854775807 if redo else -1
	var routes: Dictionary = record.get("undo_actions", {})
	for candidate: UndoRedo in routes:
		var index := candidate.get_current_action() + (1 if redo else 0)
		if not routes[candidate].has(index): continue
		if not (candidate.has_redo() if redo else candidate.has_undo()): continue
		var order: int = routes[candidate][index]
		if (order < sequence if redo else order > sequence):
			history = candidate
			sequence = order
	if history == null:
		if record.has("undo_actions"): return null
		history = history_for(record.root, record.owner)
	if redo and not history.has_redo(): return null
	if not redo and not history.has_undo(): return null
	return history


func undo_record(key: String, redo: bool = false) -> void:
	if not records.has(key): return
	var history := _resolve_undo_history(records[key], redo)
	if history == null: return
	if redo: history.redo()
	else: history.undo()


func undo_editor(editor: Control, redo: bool = false) -> void:
	for key in records:
		if records[key].kind == "fsm" and records[key].owner == editor:
			undo_record(key, redo)
			return


func can_undo_editor(editor: Control, redo: bool = false) -> bool:
	for key in records:
		if records[key].kind == "fsm" and records[key].owner == editor:
			return _resolve_undo_history(records[key], redo) != null
	return false


func _history_committed(resource: Resource, context: Resource, editor: Control) -> void:
	var history := history_for(resource, editor)
	var index := history.get_current_action()
	_edit_sequence += 1
	# Preserve the order of graph and blackboard actions within a tab, while
	# keeping each shared file's actual undo history canonical across windows.
	for record in records.values():
		var routes: Dictionary = record.get("undo_actions", {})
		var actions: Dictionary = routes.get(history, {})
		for old_index in actions.keys():
			if old_index >= index: actions.erase(old_index)
		if record.root == context or history_for(record.root, record.owner) == history:
			for candidate: UndoRedo in routes:
				for redo_index in routes[candidate].keys():
					if redo_index > candidate.get_current_action(): routes[candidate].erase(redo_index)
			actions[index] = _edit_sequence
		if not actions.is_empty(): routes[history] = actions
		if not routes.is_empty(): record.undo_actions = routes


func editor_is_dirty(editor: Control) -> bool:
	var root: Resource = editor._standalone_graph if editor._editing_standalone and not editor._standalone_owned else editor.document_root()
	if not store.path_for(root).is_empty(): return store.is_dirty(root) or not store.dirty_dependencies(root).is_empty()
	for record in records.values():
		if record.root == root: return store.file_signature(root) != record.baseline or record.path.is_empty()
	return false


func _record_dirty(record: Dictionary) -> bool:
	var dirty: bool = store.is_dirty(record.root) if not record.path.is_empty() and not (record.kind == "fsm" and record.owner.prefab_binding != null) else store.file_signature(record.root) != record.baseline
	if not store.dirty_dependencies(record.root).is_empty(): dirty = true
	if record.kind == "blueprint" and is_instance_valid(record.view.blackboard_panel):
		var schema: Resource = record.view.blackboard_panel.schema
		if schema != null and store.is_dirty(schema): dirty = true
	return dirty


func _editor_changed(editor: Control) -> void:
	if _syncing: return
	_intern_owner(editor)
	_refresh_all()


func _editor_saved(path: String, editor: Control) -> void:
	_intern_owner(editor)
	var root: Resource = editor._standalone_graph if editor._editing_standalone and not editor._standalone_owned else editor.document_root()
	store.mark_saved(root)
	_transfer_memory_history(root, path)
	for record in records.values():
		if record.root == root:
			record.path = path
			record.baseline = store.file_signature(root)
		elif record.kind == "blueprint" and Copy._references(root, record.root, {}):
			var graph_path := store.path_for(record.root)
			if not graph_path.is_empty():
				record.path = graph_path
				record.view.document_path = graph_path
			record.baseline = store.file_signature(record.root)
			record.saved_copy = Copy.clone(record.root).draft if graph_path.is_empty() else null
	_refresh_all()


func _refresh_all() -> void:
	if _syncing: return
	_syncing = true
	for editor in owners:
		if not is_instance_valid(editor): continue
		if editor._editing_standalone: editor._standalone_dirty = editor_is_dirty(editor)
		else: editor.dirty = editor_is_dirty(editor)
		editor.refresh()
	for key in records:
		var record: Dictionary = records[key]
		if record.kind == "blueprint":
			record.view.refresh_view()
			_remember_schema(record)
		document_window.set_document_label(key, _label(record), _tooltip(record))
	_syncing = false
	_refresh_property_panel()
	_sync_sidebar_blackboard()


func _remember_schema(record: Dictionary) -> void:
	var schema: Resource = record.view.blackboard_panel.schema
	if schema == null or not store.path_for(schema).is_empty() or store.embedded_baselines.has(schema): return
	var owner: Control = record.owner
	var source_path: String = owner.profile_path
	var source: Resource = owner.prefab_binding.source_profile() if owner.prefab_binding != null else ResourceLoader.load(source_path, "", ResourceLoader.CACHE_MODE_IGNORE) if not source_path.is_empty() and ResourceLoader.exists(source_path) else null
	store.remember_embedded(schema, source.blackboard_schema if source is Profile else null)


func _selected(key: String) -> void:
	if not records.has(key): return
	var record: Dictionary = records[key]
	if record.kind == "fsm" and record.owner.prefab_binding != null:
		if not sync_clean_prefab_context(record.owner):
			refresh_prefab_animation_context(record.owner)
	inspection_owner = record.owner
	_bind_blackboard(record)
	if _sidebar_switching: return
	var previous: Dictionary = _last_properties.get(key, {})
	var resource: Resource = previous.get("resource", record.root)
	if resource == null or not _record_uses(record, resource): resource = record.root
	inspect_resource(record.owner, resource, record.root, false)


func save_record(key: String) -> bool:
	if not records.has(key): return false
	var record: Dictionary = records[key]
	if record.kind == "fsm" and record.owner.prefab_binding != null:
		record.owner.prefab_binding.refresh_source_location()
		record.path = record.owner.prefab_binding.scene_path
	if record.kind == "fsm" and record.owner.prefab_binding != null and not record.path.is_empty():
		return save_prefab_editor(record.owner)
	if record.kind == "blueprint" and record.path.is_empty() and record.owner.prefab_binding != null:
		return save_prefab_editor(record.owner)
	if record.path.is_empty():
		_save_dialog.filters = PackedStringArray(["*.tscn ; Object Prefab"]) if record.owner.prefab_binding != null and record.kind == "fsm" else PackedStringArray(["*.tres ; ProjectX Resource"])
		_pending_save = key
		_save_dialog.current_file = "entity.tscn" if record.kind == "fsm" and record.owner.prefab_binding != null else "fsm.tres" if record.kind == "fsm" else "blueprint.tres"
		_save_dialog.popup_centered_ratio(0.6)
		return false
	if record.kind == "fsm":
		record.owner.timeline._finish_rename(true)
		record.owner.commit_condition_edits()
		record.owner._save_to(record.path)
		return not _record_dirty(record)
	return _save_graph(record)


func _save_graph(record: Dictionary) -> bool:
	var view: Control = record.view
	if store.resources.has(Store.file_key(record.path)) and store.resources[Store.file_key(record.path)] != record.root:
		view.set_status("此路径已由另一份打开过的文档使用，请选择其他文件名。", true)
		return false
	view.editor._rename(view.editor._name.text)
	if not view.editor.validate_graph().is_empty():
		view.set_status("蓝图校验未通过，未保存。", true)
		return false
	var dependencies := {}
	var schema: Resource = view.blackboard_panel.schema
	if schema != null and store.path_for(schema).is_empty() and store.is_dirty(schema):
		# A prefab owns this shared blackboard even when the graph itself is
		# an external file. Save both through the owner so Save Current also
		# commits blackboard edits made alongside the graph, preserving each
		# resource's file boundary and the prefab's conflict preflight.
		if record.owner.prefab_binding != null and Copy._references(record.owner.entity_profile, record.root, {}):
			var saved := save_prefab_editor(record.owner, "", view)
			view.set_status("已保存蓝图及预制体共享黑板。" if saved else record.owner._status.text, not saved)
			return saved
		view.set_status("共享黑板保存在对象配置中，请先保存对象配置。", true)
		return false
	for resource in store.paths:
		if resource != record.root and (resource == schema or Copy._references(record.root, resource, {})):
			dependencies[resource] = store.paths[resource]
	var result := Copy.save_dependencies(dependencies)
	if result == OK: result = ResourceSaver.save(record.root, record.path)
	if result != OK:
		view.set_status("保存失败：" + error_string(result), true)
		return false
	var adopted := store.adopt(record.root, record.path, dependencies)
	record.root = adopted.root
	record.root.take_over_path(record.path)
	for editor in owners:
		if editor._contains_resource(editor.document_root(), record.root, {}): editor._external_paths[record.root] = record.path
		if editor._standalone_graph == record.root: editor._standalone_path = record.path
	_transfer_memory_history(record.root, record.path)
	store.mark_saved(record.root)
	if schema != null: store.mark_saved(schema)
	record.baseline = store.file_signature(record.root)
	view.document_path = record.path
	ResourceLoader.load(record.path, "", ResourceLoader.CACHE_MODE_REPLACE)
	_refresh_all()
	view.set_status("已保存：" + record.path)
	return true


func _transfer_memory_history(resource: Resource, path: String) -> void:
	var memory_key := "memory:%s" % resource.get_instance_id()
	if histories.has(memory_key) and not path.is_empty():
		var file_key := Store.file_key(path)
		if histories.has(file_key): return
		histories[file_key] = histories[memory_key]
		histories.erase(memory_key)


func _save_as_selected(path: String) -> void:
	if not records.has(_pending_save): return
	if not path.begins_with("res://") or path.contains("::"): return
	if records[_pending_save].kind == "fsm" and records[_pending_save].owner.prefab_binding != null:
		save_prefab_editor(records[_pending_save].owner, path)
		return
	if path.get_extension().to_lower() != "tres": return
	for key in records:
		if key != _pending_save and not records[key].path.is_empty() and Store.file_key(records[key].path) == Store.file_key(path):
			return
	var record: Dictionary = records[_pending_save]
	if store.resources.has(Store.file_key(path)) and store.resources[Store.file_key(path)] != record.root: return
	if record.kind == "fsm": record.owner._save_to(path)
	else:
		record.path = path
		if not _save_graph(record): record.path = ""
	if _pending_close == _pending_save and not _record_dirty(record): _close_record(_pending_close)


func save_all() -> void:
	if saving_prefab: return
	for key in records.keys():
		if records.has(key) and _record_dirty(records[key]) and not save_record(key): return


func request_close(key: String) -> void:
	if not records.has(key): return
	if not _record_dirty(records[key]):
		_close_record(key)
		return
	if _close_dialog.visible:
		_close_dialog.grab_focus()
		return
	_pending_close = key
	var record: Dictionary = records[key]
	_close_dialog.dialog_text = "「%s」有未保存修改。是否保存后关闭？" % _label(record).trim_prefix("* ")
	_close_dialog.popup_centered()


func _discard_record(key: String) -> void:
	if not records.has(key): return
	var record: Dictionary = records[key]
	var targets: Array[Resource] = [record.root]
	targets.append_array(store.dirty_dependencies(record.root))
	if record.kind == "blueprint":
		var schema: Resource = record.view.blackboard_panel.schema
		if schema != null and store.is_dirty(schema) and not targets.has(schema): targets.append(schema)
	for resource in targets:
		var shared_elsewhere := false
		for other_key in records:
			if other_key == key: continue
			var other: Dictionary = records[other_key]
			# A blueprint retains its graph/schema, not unrelated embedded FSM fields.
			# Revert the profile in place while _revert_preserving_views retains those dependencies.
			if resource is Profile and other.kind == "blueprint" and other.owner.entity_profile == resource: continue
			if _record_uses(other, resource): shared_elsewhere = true
		if not shared_elsewhere:
			_revert_preserving_views(resource, key, record.get("saved_copy") if resource == record.root else null)
			var history := history_for(resource, record.owner)
			history.clear_history()
	if record.kind == "blueprint" and record.owner.entity_profile != null:
		var parent_open := false
		for other_key in records:
			if other_key != key and records[other_key].kind == "fsm" and records[other_key].root == record.owner.document_root(): parent_open = true
		if not parent_open and not store.path_for(record.owner.document_root()).is_empty():
			var restored: Array[Resource] = []
			if store.path_for(record.root).is_empty(): restored.append(record.root)
			var schema: Resource = record.view.blackboard_panel.schema
			if schema != null and store.path_for(schema).is_empty(): restored.append(schema)
			_revert_preserving_views(record.owner.document_root(), key, null, restored)
	_refresh_all()


func _revert_preserving_views(resource: Resource, excluded_key: String, fallback: Resource = null, extra_retained: Array[Resource] = []) -> void:
	var retained: Array[Resource] = extra_retained.duplicate()
	var retained_schema: Resource
	for other_key in records:
		if other_key == excluded_key: continue
		var other: Dictionary = records[other_key]
		if other.kind != "blueprint": continue
		if store.path_for(other.root).is_empty() and Copy._references(resource, other.root, {}): retained.append(other.root)
		var schema: Resource = other.view.blackboard_panel.schema
		if schema != null and store.path_for(schema).is_empty() and Copy._references(resource, schema, {}):
			if not retained.has(schema): retained.append(schema)
			if resource is Profile and resource.blackboard_schema == schema: retained_schema = schema
	store.revert(resource, retained, fallback)
	if retained_schema != null: resource.blackboard_schema = retained_schema


func _close_record(key: String) -> void:
	if not records.has(key): return
	var record: Dictionary = records[key]
	var view: Control = record.owner if record.kind == "fsm" else record.view
	if active_blackboard == view.blackboard_panel: _park_active_blackboard()
	var content: Control = document_window.remove_document(key)
	records.erase(key)
	_last_properties.erase(key)
	_refresh_property_panel()
	_sync_sidebar_blackboard()
	if record.kind == "fsm":
		record.owner._close_action_window()
		record.owner._close_blend_window()
		record.owner.close_condition_window()
		add_child(content)
		content.hide()
	elif is_instance_valid(content): content.queue_free()
	_prune_closed_owners_and_store()
	_invalidate_scope_cache()
	_pending_close = ""


func _prune_closed_owners_and_store() -> void:
	var active_owners: Array[Control] = []
	for open_record in records.values():
		if is_instance_valid(open_record.owner) and not active_owners.has(open_record.owner):
			active_owners.append(open_record.owner)
	for editor in owners.duplicate():
		if not active_owners.has(editor):
			owners.erase(editor)
			if is_instance_valid(editor):
				editor.prefab_binding = null
	for resource in store.paths.keys():
		var in_use := false
		for open_record in records.values():
			if _record_uses(open_record, resource) or (is_instance_valid(open_record.owner) and open_record.owner._owns_resource(resource)):
				in_use = true
				break
		if not in_use:
			var res_path: String = store.paths[resource]
			var fkey := Store.file_key(res_path)
			if store.resources.get(fkey) == resource:
				store.resources.erase(fkey)
				store.baselines.erase(fkey)
			store.paths.erase(resource)
			if histories.has(fkey):
				histories[fkey].clear_history()
				histories[fkey].free()
				histories.erase(fkey)
	for embedded in store.embedded_baselines.keys():
		var in_use := false
		for open_record in records.values():
			if _record_uses(open_record, embedded) or (is_instance_valid(open_record.owner) and open_record.owner.entity_profile == embedded):
				in_use = true
				break
		if not in_use:
			store.embedded_sources.erase(embedded)
			store.embedded_baselines.erase(embedded)
			_clear_memory_history(embedded)


func _window_hidden() -> void:
	for record in records.values():
		if record.kind == "fsm":
			record.owner.preview.playing = false
			record.owner.preview.release_camera()


func _key(kind: String, path: String, resource: Resource) -> String:
	return kind + ":" + (Store.file_key(path) if not path.is_empty() else "memory:%s" % resource.get_instance_id())


func _same_path(first: String, second: String, first_resource: Resource, second_resource: Resource) -> bool:
	return Store.file_key(first) == Store.file_key(second) if not first.is_empty() and not second.is_empty() else first_resource == second_resource


func _label(record: Dictionary) -> String:
	var name: String = record.path.get_file() if not record.path.is_empty() else record.root.display_name if record.root is Profile or record.root is Graph else "FSM"
	if name.is_empty(): name = "未保存 FSM" if record.kind == "fsm" else "未保存蓝图"
	return ("* " if _record_dirty(record) else "") + name


func _tooltip(record: Dictionary) -> String:
	return ("对象配置 / FSM" if record.kind == "fsm" else "蓝图") + (" · " + record.path if not record.path.is_empty() else " · 未保存文档")


func set_runtime_snapshots(actors: Array, selected_actor_key: String = "") -> void:
	_runtime_snapshots = actors.duplicate(true)
	_selected_runtime_actor = selected_actor_key
	for editor in owners:
		if is_instance_valid(editor) and editor.has_method("set_runtime_snapshots"):
			editor.set_runtime_snapshots(_runtime_snapshots, _selected_runtime_actor)
	for record in records.values():
		if record.kind == "blueprint" and is_instance_valid(record.view) and record.view.has_method("set_runtime_snapshots"):
			record.view.set_runtime_snapshots(_runtime_snapshots, _selected_runtime_actor)


func select_runtime_actor(actor_key: String) -> void:
	_selected_runtime_actor = actor_key
	for editor in owners:
		if is_instance_valid(editor) and editor.has_method("select_runtime_actor"):
			editor.select_runtime_actor(actor_key)
	for record in records.values():
		if record.kind == "blueprint" and is_instance_valid(record.view) and record.view.has_method("select_runtime_actor"):
			record.view.select_runtime_actor(actor_key)


func open_runtime_actor_fsm(actor: Dictionary) -> void:
	if actor.is_empty(): return
	var actor_key := String(actor.get("key", ""))
	if not actor_key.is_empty():
		_selected_runtime_actor = actor_key
	var prefab_scene := String(actor.get("prefab_scene", ""))
	if not prefab_scene.is_empty() and ResourceLoader.exists(prefab_scene):
		var opened := open_prefab_path(prefab_scene)
		if is_instance_valid(opened):
			if not _runtime_snapshots.is_empty():
				opened.set_runtime_snapshots(_runtime_snapshots, _selected_runtime_actor)
			return
	var profile_res_path := String(actor.get("profile", ""))
	if not profile_res_path.is_empty() and not profile_res_path.contains("::") and ResourceLoader.exists(profile_res_path):
		var profile_res := load(profile_res_path) as Profile
		if profile_res != null:
			var opened := open_entity(profile_res, profile_res_path)
			if is_instance_valid(opened) and not _runtime_snapshots.is_empty():
				opened.set_runtime_snapshots(_runtime_snapshots, _selected_runtime_actor)
			return
	var fsm_path := String(actor.get("fsm", ""))
	if not fsm_path.is_empty() and ResourceLoader.exists(fsm_path):
		var fsm_res := load(fsm_path) as Definition
		if fsm_res != null:
			var opened := open_fsm(fsm_res, fsm_path)
			if is_instance_valid(opened) and not _runtime_snapshots.is_empty():
				opened.set_runtime_snapshots(_runtime_snapshots, _selected_runtime_actor)


func open_runtime_actor_blueprint(actor: Dictionary) -> void:
	if actor.is_empty(): return
	var actor_key := String(actor.get("key", ""))
	if not actor_key.is_empty():
		_selected_runtime_actor = actor_key
	var bp_path := String(actor.get("object_blueprint", ""))
	if bp_path.is_empty() or not ResourceLoader.exists(bp_path): return
	var bp_res := load(bp_path) as Graph
	if bp_res == null: return
	var preferred_owner: Control = null
	var prefab_scene := String(actor.get("prefab_scene", ""))
	for record in records.values():
		if record.kind == "fsm" and is_instance_valid(record.owner):
			if record.owner.prefab_binding != null and record.owner.prefab_binding.scene_path == prefab_scene:
				preferred_owner = record.owner
				break
			if not String(actor.get("fsm", "")).is_empty() and record.owner.document_path == String(actor.get("fsm", "")):
				preferred_owner = record.owner
				break
	var view := open_graph(bp_res, bp_path, preferred_owner, "对象蓝图")
	if is_instance_valid(view) and not _runtime_snapshots.is_empty():
		view.set_runtime_snapshots(_runtime_snapshots, _selected_runtime_actor)
