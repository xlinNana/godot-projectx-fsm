@tool
extends EditorPlugin

const DocumentWorkspace = preload("res://addons/projectx_fsm/editor/document_workspace.gd")
const Definition = preload("res://addons/projectx_fsm/resources/fsm_definition.gd")
const Profile = preload("res://addons/projectx_fsm/resources/entity_profile.gd")
const ActionClip = preload("res://addons/projectx_fsm/resources/action_clip.gd")
const BlendConfig = preload("res://addons/projectx_fsm/resources/animation_blend_config.gd")
const Interval = preload("res://addons/projectx_fsm/resources/action_interval.gd")
const BlueprintBehavior = preload("res://addons/projectx_blueprint/interval_behavior.gd")
const BlueprintGraph = preload("res://addons/projectx_blueprint/graph_definition.gd")
## Labels and enum captions are localized without changing stored resources.
const InspectorLocalization = preload("res://addons/projectx_fsm/editor/inspector_localization.gd")
const InputMapExport = preload("res://addons/projectx_fsm/editor/input_map_export_plugin.gd")
var panel: Control
var inspector_localization: EditorInspectorPlugin
var prefab_inspector: EditorInspectorPlugin
var _prefab_test: RefCounted
var _native_save_pending: bool = false
var _pending_scene_saves: PackedStringArray = []
var blackboard_debugger: EditorDebuggerPlugin
var entity_monitor_window: Window:
	get: return workspace.get_entity_monitor_window() if is_instance_valid(workspace) else null
var workspace: Node
var prefab_context_menu: EditorContextMenuPlugin
var prefab_generation_dialog: ConfirmationDialog
var input_map_window: Window:
	get: return workspace.get_input_map_window() if is_instance_valid(workspace) else null
var animation_blend_window: Window:
	get: return workspace.get_animation_blend_window() if is_instance_valid(workspace) else null
var _input_map_exporter: EditorExportPlugin
var _pending_generated_prefab_path: String = ""
var _pending_generated_entity_path: NodePath = NodePath(".")
var _generated_prefab_scan_started: bool = false
var _animation_context_poll: float = 0.0


func _enter_tree() -> void:
	add_to_group("projectx_fsm_plugin")
	_ensure_project_settings()
	_ensure_workspace()
	_ensure_inspector_localization()
	prefab_inspector = preload("res://addons/projectx_fsm/editor/prefab_inspector.gd").new()
	prefab_inspector.workspace_provider = func() -> Node: return workspace
	add_inspector_plugin(prefab_inspector)
	prefab_context_menu = preload("res://addons/projectx_fsm/editor/prefab_context_menu.gd").new()
	prefab_context_menu.source_selected.connect(_open_prefab_generator)
	add_context_menu_plugin(EditorContextMenuPlugin.CONTEXT_SLOT_FILESYSTEM, prefab_context_menu)
	prefab_generation_dialog = preload("res://addons/projectx_fsm/editor/prefab_generation_dialog.gd").new()
	prefab_generation_dialog.generated.connect(_on_prefab_generated)
	add_child(prefab_generation_dialog)
	if OS.get_cmdline_user_args().has("--projectx-prefab-editor-test"):
		call_deferred("_run_prefab_editor_test")
	if OS.get_cmdline_user_args().has("--projectx-timeline-window-test"):
		call_deferred("_run_timeline_window_test")
	blackboard_debugger = preload("res://addons/projectx_blueprint/debug/editor_bridge.gd").new()
	blackboard_debugger.snapshots_changed.connect(_runtime_snapshots_changed)
	blackboard_debugger.selected_actor_changed.connect(_runtime_actor_changed)
	add_debugger_plugin(blackboard_debugger)
	EditorInterface.get_inspector().property_edited.connect(_inspector_edited)
	add_undo_redo_inspector_hook_callback(_track_interval_parameter_edit)
	add_tool_menu_item("FSM / 蓝图编辑器", workspace.show_workspace)
	add_tool_menu_item("实体运行监控", func() -> void: open_entity_monitor())
	add_tool_menu_item("按键映射表", open_input_map_editor)
	add_tool_menu_item("动画融合配置", _open_animation_blend_editor)
	Engine.set_meta(&"projectx_input_map_open_editor", Callable(self, "open_input_map_editor"))
	Engine.set_meta(&"projectx_animation_blend_open_editor", Callable(self, "_open_animation_blend_editor_with_context"))
	_input_map_exporter = InputMapExport.new()
	add_export_plugin(_input_map_exporter)
	scene_saved.connect(_on_native_scene_saved)
	set_process(true)


func _run_prefab_editor_test() -> void:
	_prefab_test = load("res://tests/prefab/editor_integration.gd").new()
	_prefab_test.run(self)


func _run_timeline_window_test() -> void:
	_prefab_test = load("res://tests/prefab/timeline_window_tests.gd").new()
	_prefab_test.run(self)


func _ensure_project_settings() -> void:
	var key := ActionClip.DEFAULT_FPS_SETTING
	if not ProjectSettings.has_setting(key):
		ProjectSettings.set_setting(key, ActionClip.FALLBACK_DEFAULT_FPS)
	ProjectSettings.set_initial_value(key, ActionClip.FALLBACK_DEFAULT_FPS)
	ProjectSettings.add_property_info({
		"name": key,
		"type": TYPE_FLOAT,
		"hint": PROPERTY_HINT_RANGE,
		"hint_string": "1,240,1,or_greater",
	})


func _ensure_workspace() -> void:
	if is_instance_valid(workspace): return
	workspace = DocumentWorkspace.new()
	workspace.undo_manager = get_undo_redo()
	workspace.runtime_actor_selected.connect(_on_editor_actor_selected)
	workspace.entity_monitor_requested.connect(open_entity_monitor)
	workspace.input_map_changed.connect(_notify_input_map_changed)
	add_child(workspace)


func open_entity_monitor(preferred_actor_key: String = "") -> void:
	_ensure_workspace()
	if blackboard_debugger != null:
		workspace.set_runtime_snapshots(blackboard_debugger.get_actors(), preferred_actor_key if not preferred_actor_key.is_empty() else blackboard_debugger.selected_actor_key)
	workspace.open_entity_monitor(preferred_actor_key)


func open_input_map_editor() -> void:
	_ensure_workspace()
	workspace.open_input_map_editor()


func _open_animation_blend_editor() -> void:
	open_animation_blend_editor({})


func _open_animation_blend_editor_with_context(context: Dictionary = {}) -> void:
	open_animation_blend_editor(context)


func open_animation_blend_editor(context: Dictionary = {}) -> void:
	_ensure_workspace()
	workspace.open_animation_blend_editor(context)


func _notify_input_map_changed() -> void:
	for editor in get_tree().get_nodes_in_group("projectx_fsm_editor"):
		if editor.has_method("refresh_input_map"):
			editor.call_deferred("refresh_input_map")


func _exit_tree() -> void:
	remove_tool_menu_item("FSM / 蓝图编辑器")
	remove_tool_menu_item("实体运行监控")
	remove_tool_menu_item("按键映射表")
	remove_tool_menu_item("动画融合配置")
	if Engine.has_meta(&"projectx_input_map_open_editor"):
		Engine.remove_meta(&"projectx_input_map_open_editor")
	if Engine.has_meta(&"projectx_animation_blend_open_editor"):
		Engine.remove_meta(&"projectx_animation_blend_open_editor")
	if _input_map_exporter != null:
		remove_export_plugin(_input_map_exporter)
		_input_map_exporter = null
	_pending_generated_prefab_path = ""
	_generated_prefab_scan_started = false
	if prefab_context_menu != null:
		remove_context_menu_plugin(prefab_context_menu)
		prefab_context_menu = null
	if is_instance_valid(prefab_generation_dialog): prefab_generation_dialog.queue_free()
	prefab_generation_dialog = null
	if EditorInterface.get_inspector().property_edited.is_connected(_inspector_edited):
		EditorInterface.get_inspector().property_edited.disconnect(_inspector_edited)
	remove_undo_redo_inspector_hook_callback(_track_interval_parameter_edit)
	if blackboard_debugger != null:
		remove_debugger_plugin(blackboard_debugger)
		blackboard_debugger = null
	if prefab_inspector != null:
		remove_inspector_plugin(prefab_inspector)
		prefab_inspector = null
	if inspector_localization != null:
		remove_inspector_plugin(inspector_localization)
		inspector_localization = null
	if is_instance_valid(workspace): workspace.queue_free()
	workspace = null


func _has_main_screen() -> bool:
	return false


func _get_plugin_name() -> String:
	return "FSM"


func _get_plugin_icon() -> Texture2D:
	return EditorInterface.get_base_control().get_theme_icon("AnimationTree", "EditorIcons")


func _make_visible(value: bool) -> void:
	pass


func _ensure_inspector_localization() -> void:
	if inspector_localization != null:
		inspector_localization.document_provider = _current_definition
		inspector_localization.document_edit = _edit_document_resource
		inspector_localization.entity_profile_provider = _current_profile
		inspector_localization.context_provider = workspace.inspector_context_for
		inspector_localization.scoped_document_editing = true
		inspector_localization.document_scope = _scoped_resource
		return
	inspector_localization = InspectorLocalization.new()
	inspector_localization.document_provider = _current_definition
	inspector_localization.document_edit = _edit_document_resource
	inspector_localization.entity_profile_provider = _current_profile
	inspector_localization.context_provider = workspace.inspector_context_for
	inspector_localization.scoped_document_editing = true
	inspector_localization.document_scope = _scoped_resource
	add_inspector_plugin(inspector_localization)
	var edited := EditorInterface.get_inspector().get_edited_object()
	if edited != null and inspector_localization._can_handle(edited):
		edited.notify_property_list_changed()


func _current_definition() -> Resource:
	var editor := _inspected_editor()
	return editor.definition if is_instance_valid(editor) else null

func _current_profile() -> Resource:
	var resource := EditorInterface.get_inspector().get_edited_object() as Resource
	if resource != null:
		var owner: Control = workspace.owner_for_resource(resource) if is_instance_valid(workspace) else null
		if owner == null and is_instance_valid(panel) and panel._owns_resource(resource): owner = panel
		return owner.animation_profile() if is_instance_valid(owner) else null
	var editor := _inspected_editor()
	return editor.animation_profile() if is_instance_valid(editor) else null


func _inspected_editor() -> Control:
	var resource := EditorInterface.get_inspector().get_edited_object() as Resource
	var editor: Control = workspace.owner_for_resource(resource) if is_instance_valid(workspace) else null
	if editor != null: return editor
	if is_instance_valid(panel) and resource != null and panel._owns_resource(resource): return panel
	return workspace.active_editor() if is_instance_valid(workspace) else panel


func _scoped_resource(resource: Resource) -> bool:
	return is_instance_valid(workspace) and workspace.is_open_resource(resource)


func _edit_document_resource(resource: Resource, changes: Dictionary, title: String) -> void:
	var editor: Control = workspace.owner_for_resource(resource) if is_instance_valid(workspace) else null
	if editor == null and is_instance_valid(panel) and panel._owns_resource(resource): editor = panel
	if editor == null: return
	if is_instance_valid(workspace) and editor.history_provider.is_valid(): changes = workspace.prepare_changes(editor, changes)
	elif resource is BlueprintBehavior and changes.get("graph") is BlueprintGraph:
		changes = changes.duplicate()
		changes.graph = editor._graph_draft(changes.graph)
	var context: Resource = workspace.inspection_context_for(resource, editor) if is_instance_valid(workspace) else null
	editor.edit_node_configuration(resource, changes, title, context)


func _inspector_edited(property: StringName) -> void:
	var editor := _inspected_editor()
	if is_instance_valid(editor): editor.inspector_edited(property)


func _runtime_snapshots_changed(snapshots: Array) -> void:
	var raw_key: Variant = blackboard_debugger.get("selected_actor_key") if blackboard_debugger != null else ""
	var selected_key: String = String(raw_key) if raw_key != null else ""
	if is_instance_valid(workspace) and workspace.has_method("set_runtime_snapshots"):
		workspace.set_runtime_snapshots(snapshots, selected_key)
	else:
		for editor in get_tree().get_nodes_in_group("projectx_fsm_editor"):
			if editor.has_method("set_runtime_snapshots"):
				editor.set_runtime_snapshots(snapshots, selected_key)
			elif is_instance_valid(editor.blackboard_panel):
				editor.blackboard_panel.set_runtime_snapshots(snapshots)


func _runtime_actor_changed(actor_key: String) -> void:
	if is_instance_valid(workspace):
		workspace.select_runtime_actor(actor_key)


func _on_editor_actor_selected(actor_key: String) -> void:
	if blackboard_debugger != null:
		blackboard_debugger.select_actor(actor_key)


func _track_interval_parameter_edit(undo_redo: EditorUndoRedoManager, object: Object, property: String, value: Variant) -> void:
	if not object is Resource: return
	var interval := EditorInterface.get_inspector().get_edited_object() as Interval
	if is_instance_valid(workspace.property_panel) and workspace.property_panel.owns_inspection(object):
		interval = workspace.property_panel.get_edited_resource() as Interval
	if interval == null or object == interval: return
	var editor := _inspected_editor()
	if not is_instance_valid(editor) or not editor._owns_resource(interval) or not editor._contains_resource(interval.behavior, object, {}): return
	if object is BlueprintBehavior and property == "graph" and value is BlueprintGraph:
		# The native picker loads a file resource. Edit the shared document draft instead.
		undo_redo.add_do_property(object, &"graph", editor._graph_draft(value))
	# Parameter edits use Godot's native editors. Update the draft even if selection changes before undo.
	undo_redo.add_do_method(editor, "call_deferred", "_changed")
	undo_redo.add_undo_method(editor, "call_deferred", "_changed")


func _handles(object: Object) -> bool:
	if is_instance_valid(workspace) and workspace.is_internal_inspection(): return false
	return object is Definition or object is Profile or object is BlendConfig or (object is Node and object.has_method("get_entity_profile") and object.has_method("apply_entity_profile"))


func _edit(object: Object) -> void:
	_ensure_workspace()
	if workspace.is_internal_inspection(): return
	if object is BlendConfig:
		var ctx := {}
		if not object.resource_path.is_empty():
			ctx["config_path"] = object.resource_path
		workspace.open_animation_blend_editor(ctx)
		return
	if object is Node and object.has_method("get_entity_profile"):
		# Selecting a scene object keeps the 3D editor visible; its Inspector
		# provides the explicit command that opens the document workspace.
		return
	if object is Resource:
		var source := EditorInterface.get_edited_scene_root()
		var owner_node: Node
		for selected in EditorInterface.get_selection().get_selected_nodes():
			owner_node = _find_prefab_with_profile(selected, object)
			if owner_node != null: break
		if owner_node == null and source != null: owner_node = _find_prefab_with_profile(source, object)
		if owner_node != null:
			panel = workspace.open_prefab(owner_node)
			return
	if object is Resource and object.resource_path.contains("::"):
		var source := EditorInterface.get_edited_scene_root()
		if source != null:
			var node := _find_prefab_with_profile(source, object)
			if node != null:
				panel = workspace.open_prefab(node)
				if object is BlueprintGraph and panel != null: workspace.open_graph(object, object.resource_path, panel)
		if panel == null:
			panel = workspace.open_prefab_path(object.resource_path.get_slice("::", 0))
		return
	if object is Profile:
		panel = workspace.open_entity(object, object.resource_path)
		return
	if object is Definition: panel = workspace.open_fsm(object, object.resource_path)

func _find_prefab_with_profile(node: Node, profile: Resource) -> Node:
	var candidate := node
	while candidate != null:
		if _prefab_references(candidate, profile): return candidate
		candidate = candidate.get_parent()
	var matches: Array[Node] = []
	_collect_prefab_references(node, profile, matches)
	return matches[0] if matches.size() == 1 else null


func _prefab_references(node: Node, profile: Resource) -> bool:
	if not node.has_method("get_entity_profile"): return false
	var owner_profile: Resource = node.get_entity_profile()
	return owner_profile == profile or preload("res://addons/projectx_fsm/editor/document_copy.gd")._references(owner_profile, profile, {})


func _collect_prefab_references(node: Node, profile: Resource, matches: Array[Node]) -> void:
	if _prefab_references(node, profile): matches.append(node)
	for child in node.get_children(): _collect_prefab_references(child, profile, matches)


func _on_native_scene_saved(path: String) -> void:
	if not is_instance_valid(workspace) or workspace.saving_prefab: return
	workspace.note_native_scene_saved(path)
	_native_save_pending = true
	# Save in the next ordinary process notification. Native progress dialogs
	# may not be opened from a deferred/message-queue callback.
	if not path in _pending_scene_saves: _pending_scene_saves.append(path)


func _process(_delta: float) -> void:
	_animation_context_poll += _delta
	if _animation_context_poll >= 0.3:
		_animation_context_poll = 0.0
		if is_instance_valid(workspace) and workspace.has_method("poll_live_prefab_contexts"):
			var refreshed_owners: Array = workspace.poll_live_prefab_contexts()
			var main_inspected := EditorInterface.get_inspector().get_edited_object() as Resource
			for owner in refreshed_owners:
				var inspected: Resource = main_inspected
				if is_instance_valid(workspace.property_panel) and workspace.property_panel.owner_editor == owner:
					inspected = workspace.property_panel.get_edited_resource()
				if inspected != null and owner._owns_resource(inspected): inspected.notify_property_list_changed()
	if not _pending_scene_saves.is_empty():
		var paths := _pending_scene_saves.duplicate()
		_pending_scene_saves.clear()
		_native_save_pending = false
		if is_instance_valid(workspace):
			for path in paths: workspace.flush_native_scene_saved(path)
	if not _pending_generated_prefab_path.is_empty():
		_open_generated_prefab()


func _open_prefab_generator(source_path: String) -> void:
	if is_instance_valid(prefab_generation_dialog):
		prefab_generation_dialog.open_for_source(source_path)


func _on_prefab_generated(result: Dictionary) -> void:
	_pending_generated_prefab_path = result.get("prefab_path", "")
	_pending_generated_entity_path = NodePath(result.get("entity_node_path", "."))
	_generated_prefab_scan_started = false
	for warning in result.get("warnings", PackedStringArray()):
		print("[实体预制体] ", warning)


func _open_generated_prefab() -> void:
	var filesystem := EditorInterface.get_resource_filesystem()
	# The output directory may be new, so refresh the project tree as well as
	# opening the scene. Wait for that scan before navigating to the new file.
	if filesystem.is_scanning(): return
	if not _generated_prefab_scan_started:
		_generated_prefab_scan_started = true
		filesystem.scan()
		return
	var path := _pending_generated_prefab_path
	_pending_generated_prefab_path = ""
	_generated_prefab_scan_started = false
	# Native scene opening runs in an ordinary process phase.
	EditorInterface.open_scene_from_path(path)
	var root := EditorInterface.get_edited_scene_root()
	if root != null and root.scene_file_path == path:
		var configured_node := root.get_node_or_null(_pending_generated_entity_path)
		if configured_node == null: configured_node = root
		var selection := EditorInterface.get_selection()
		selection.clear()
		selection.add_node(configured_node)
		EditorInterface.edit_node(configured_node)
	EditorInterface.select_file(path)


func _get_unsaved_status(for_scene: String = "") -> String:
	return workspace.unsaved_status(for_scene) if is_instance_valid(workspace) else ""


func _save_external_data() -> void:
	if _native_save_pending: return
	if is_instance_valid(workspace) and workspace.saving_prefab: return
	if is_instance_valid(workspace): workspace.save_all()
	elif is_instance_valid(panel) and (panel.dirty or panel._standalone_dirty): panel.save_document()
