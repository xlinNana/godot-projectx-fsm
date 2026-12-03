@tool
extends VBoxContainer
## State activation and shared state/transition/action editing with undo.

const Definition = preload("res://addons/projectx_fsm/resources/fsm_definition.gd")
const State = preload("res://addons/projectx_fsm/resources/state.gd")
const Edge = preload("res://addons/projectx_fsm/resources/transition.gd")
const Clip = preload("res://addons/projectx_fsm/resources/action_clip.gd")
const FrameEvent = preload("res://addons/projectx_fsm/resources/frame_event.gd")
const Interval = preload("res://addons/projectx_fsm/resources/action_interval.gd")
const Track = preload("res://addons/projectx_fsm/resources/action_track.gd")
const Send = preload("res://addons/projectx_fsm/resources/behaviors/send_event.gd")
const Tag = preload("res://addons/projectx_fsm/resources/behaviors/action_tag.gd")
const Movement = preload("res://addons/projectx_fsm/resources/behaviors/movement_policy.gd")
const SystemState = preload("res://addons/projectx_fsm/resources/behaviors/system_state.gd")
const InputMapping = preload("res://addons/projectx_fsm/runtime/input_map.gd")
const TagBridge = preload("res://addons/projectx_fsm/editor/tag_bridge.gd")
const Timeline = preload("res://addons/projectx_fsm/editor/action_timeline.gd")
const Signature = preload("res://addons/projectx_fsm/editor/document_signature.gd")
const StateGraph = preload("res://addons/projectx_fsm/editor/state_graph.gd")
const ActionEditor = preload("res://addons/projectx_fsm/editor/action_editor.gd")
const BlendEditor = preload("res://addons/projectx_fsm/editor/blend_space_editor.gd")
const BlendSpace = preload("res://addons/projectx_fsm/resources/blend_space_2d.gd")
const TimelineWindow = preload("res://addons/projectx_fsm/editor/timeline_window.gd")
const ConditionPanel = preload("res://addons/projectx_fsm/editor/transition_condition_panel.gd")
const WorkspaceTheme = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")
const ConfigDrawer = preload("res://addons/projectx_fsm/editor/config_drawer.gd")
const PropertyPanel = preload("res://addons/projectx_fsm/editor/property_panel.gd")
const ActionTiming = preload("res://addons/projectx_fsm/editor/action_timing.gd")
const BlueprintBehavior = preload("res://addons/projectx_blueprint/interval_behavior.gd")
const BlueprintGraph = preload("res://addons/projectx_blueprint/graph_definition.gd")
const BlackboardSchema = preload("res://addons/projectx_blueprint/blackboard_schema.gd")
const BlackboardPanel = preload("res://addons/projectx_blueprint/editor/blackboard_panel.gd")
const BlueprintEditor = preload("res://addons/projectx_blueprint/editor/graph_editor.gd")
const PrefabBinding = preload("res://addons/projectx_fsm/editor/prefab_binding.gd")
const Profile = preload("res://addons/projectx_fsm/resources/entity_profile.gd")
const DocumentCopy = preload("res://addons/projectx_fsm/editor/document_copy.gd")
var entity_profile: Resource
var profile_path: String = ""
var prefab_binding: RefCounted
var _resolved_prefab_path: String = ""
var _profile_dialog: EditorFileDialog
var _profile_label: Label
var _profile_graph_context: Resource
signal document_changed
signal document_saved(path: String)
signal document_edit_committed(resource: Resource, context: Resource)
signal graph_open_requested(resource: Resource, context: String)
signal role_graph_open_requested
signal runtime_actor_selected(actor_key: String)
signal entity_monitor_requested(actor_key: String)
var document_host: Node
var history_provider: Callable
var dirty_provider: Callable
var _external_paths: Dictionary = {}
var _standalone_graph: Resource
var _standalone_path: String = ""
var _standalone_external: Dictionary = {}
var _standalone_saved: String = ""
var _standalone_dirty: bool = false
var _editing_standalone: bool = false
var _standalone_owned: bool = false
var _context_menu: PopupMenu
var _context_point: Vector2
var _context_state: StringName
var _new_position: Vector2 = Vector2.INF
var _document_toolbar: Control
var _toolbar_extra_box: HBoxContainer
var _status_bar: PanelContainer
var _inspecting_internal: bool = false

var undo_manager: EditorUndoRedoManager
var definition: Definition
var document_path: String = ""
var dirty: bool = false
var graph: GraphEdit
var timeline: Control
var preview: Control
var _edges: ItemList
var _status: Label
var _title: Label
var _selected_state: State
var _selected_item: Resource
var _selected_track: Resource
var _clip: Clip
var _node_ids: Dictionary = {}
var _load_dialog: EditorFileDialog
var _save_dialog: EditorFileDialog
var _confirm: ConfirmationDialog
var _pending_document: Resource
var _pending_path: String
var _reset_graph_view: bool = false
var _saved_signature: String = ""
var _selected_transition: Edge
var _transition_menu: PopupMenu
var _menu_actions: Dictionary = {}
var _timeline_clipboard: Dictionary = {}
var _graph_page: HSplitContainer
var _action_page: Control
var _action_window: Window
var _action_window_pinned: bool = false
var _action_state: State
var _action_tab_id: String = ""
var _blend_window: Window
var _blend_page: Control
var _blend_state: State
var _blend_tab_id: String = ""
var _condition_window: Window
var _condition_panel: Control
var _condition_edge: Edge
var _condition_definition: Resource
var _condition_window_pinned: bool = false
var _condition_tab_id: String = ""
var _reparent_graph_scroll := Vector2.ZERO
var _reparent_graph_zoom: float = 1.0
var _has_reparent_graph_state: bool = false
var _workspace: VBoxContainer
var _pages: VBoxContainer
var blackboard_panel: Control
## Inactive blackboards stay with their editor while the shared sidebar hosts
## the active one. This hidden parent never takes space in the document view.
var blackboard_home: Control
var _transition_viewer_home: Control
var _shared_transition_viewer: Control
var _graph_overlay_host: Control
var config_drawer: Control
var _standalone_property_panel: Control
var _standalone_property_parking: Control
var _inspect_prefers_timeline: bool = false
var _rebuilding_graph: bool = false
var blueprint_page: Control
var _blueprint_item: Resource
var _transition_dialog: AcceptDialog
var _transition_edit_button: Button
var _transition_focus_button: Button
var _transition_delete_button: Button
var _blueprint_menu: PopupMenu
var _blueprint_load: EditorFileDialog
var _blueprint_save: EditorFileDialog
var _blueprint_target: Dictionary = {}
var _blueprint_extraction: Dictionary = {}
var _role_load: EditorFileDialog
var _role_empty: VBoxContainer
var _editing_role: bool = false
var _top_role_mode: bool = false
var _role_return_action: bool = false
var _role_return_blueprint: Resource
var _debug_bar: PanelContainer
var _debug_instances: OptionButton
var _debug_state_label: Label
var _debug_progress: ProgressBar
var _debug_transition_label: Label
var _debug_history_box: HBoxContainer
var _debug_snapshots: Array = []
var _debug_candidates: Array = []
var _debug_selected_actor: String = ""
var _debug_last_history_sig: String = ""
var _history_hud: PanelContainer
var _history_hud_rows: VBoxContainer
var _history_hud_toggle: Button
var _history_hud_count: Label
var _history_hud_collapsed: bool = false
var _history_hud_sig: String = ""


func _ready() -> void:
	add_to_group("projectx_fsm_editor")
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 0)

	var toolbar_strip := PanelContainer.new()
	toolbar_strip.name = "DocumentToolbarStrip"
	toolbar_strip.theme_type_variation = &"ToolbarStrip"
	_document_toolbar = toolbar_strip
	add_child(toolbar_strip)

	var toolbar := HBoxContainer.new()
	toolbar.add_theme_constant_override("separation", 6)
	toolbar_strip.add_child(toolbar)

	_button(toolbar, "保存", save_document, &"TimelinePrimaryButton")
	_button(toolbar, "校验", validate_document, &"ToolbarButton")
	toolbar.add_child(VSeparator.new())
	_button(toolbar, "对象配置…", _choose_entity_profile, &"ToolbarButton")
	_button(toolbar, "配置属性", func() -> void:
		var target: Resource = entity_profile if entity_profile != null else definition
		if target != null: _inspect(target, null, true), &"ToolbarButton")

	_toolbar_extra_box = HBoxContainer.new()
	_toolbar_extra_box.add_theme_constant_override("separation", 4)
	toolbar.add_child(_toolbar_extra_box)

	var toolbar_spacer := Control.new()
	toolbar_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	toolbar_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	toolbar.add_child(toolbar_spacer)

	var profile_pill := PanelContainer.new()
	profile_pill.name = "EntityProfilePill"
	profile_pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	profile_pill.add_theme_stylebox_override("panel", WorkspaceTheme.pill_surface(WorkspaceTheme.SURFACE_ELEVATED, WorkspaceTheme.BORDER_SUBTLE, Vector2(9, 2)))
	toolbar.add_child(profile_pill)

	_profile_label = Label.new()
	_profile_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_profile_label.add_theme_font_size_override("font_size", 12)
	_profile_label.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
	profile_pill.add_child(_profile_label)

	toolbar.add_child(VSeparator.new())

	_title = Label.new()
	_title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_title.theme_type_variation = &"SectionTitle"
	_title.add_theme_color_override("font_color", WorkspaceTheme.TEXT)
	_title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	toolbar.add_child(_title)

	var split := HSplitContainer.new()
	_graph_page = split
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(split)
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override("separation", 0)
	split.add_child(left)
	var tools := HBoxContainer.new()
	left.add_child(tools)
	tools.hide()
	_build_runtime_debug_bar(left)
	_graph_overlay_host = Control.new()
	_graph_overlay_host.name = "FsmGraphOverlayHost"
	_graph_overlay_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_graph_overlay_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_graph_overlay_host.clip_contents = true
	left.add_child(_graph_overlay_host)
	graph = StateGraph.new()
	graph.custom_minimum_size = Vector2(360, 250)
	graph.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	graph.size_flags_vertical = Control.SIZE_EXPAND_FILL
	graph.right_disconnects = false
	_graph_overlay_host.add_child(graph)
	graph.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	config_drawer = ConfigDrawer.new()
	config_drawer.name = "FsmConfigDrawer"
	config_drawer.bind_graph_menu_avoidance(graph)
	_graph_overlay_host.add_child(config_drawer)
	graph.register_overlay_exclusion(config_drawer)
	_ensure_history_hud()
	graph.connection_request.connect(_connect_states)
	graph.disconnection_request.connect(_disconnect_states)
	graph.delete_nodes_request.connect(_delete_states)
	graph.context_requested.connect(_show_state_context)
	_context_menu = PopupMenu.new()
	_context_menu.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_context_menu.id_pressed.connect(_state_context_action)
	add_child(_context_menu)
	var right := VBoxContainer.new()
	right.custom_minimum_size.x = 180
	split.add_child(right)
	var hint := Label.new()
	hint.text = "单击状态或连线，在属性配置窗口编辑。\n双击状态图块，在独立窗口编辑轨道与动画。"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.theme_type_variation = &"TimelineMutedLabel"
	right.add_child(hint)
	_edges = ItemList.new()
	_edges.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_edges.custom_minimum_size.y = 130
	right.add_child(_edges)
	_edges.item_selected.connect(_on_transition_list_selected)
	_edges.item_activated.connect(_on_transition_list_activated)
	_action_page = ActionEditor.new()
	add_child(_action_page)
	_action_page.animation_picker.profile_provider = animation_profile
	_action_page.hide()
	timeline = _action_page.timeline
	preview = _action_page.preview
	_action_page.back_requested.connect(_show_graph_page)
	_action_page.animation_selected.connect(_select_character_animation)
	ensure_timeline_interaction()

	_status_bar = PanelContainer.new()
	_status_bar.name = "FsmStatusBar"
	var status_style := StyleBoxFlat.new()
	status_style.bg_color = WorkspaceTheme.BG_DEEP
	status_style.border_color = WorkspaceTheme.BORDER_SUBTLE
	status_style.border_width_top = 1
	status_style.border_width_left = 0
	status_style.border_width_right = 0
	status_style.border_width_bottom = 0
	status_style.content_margin_left = 12
	status_style.content_margin_right = 12
	status_style.content_margin_top = 5
	status_style.content_margin_bottom = 5
	_status_bar.add_theme_stylebox_override("panel", status_style)
	add_child(_status_bar)

	_status = Label.new()
	_status.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.theme_type_variation = &"TimelineMutedLabel"
	_status_bar.add_child(_status)

	if Engine.is_editor_hint():
		_load_dialog = EditorFileDialog.new()
		_load_dialog.access = EditorFileDialog.ACCESS_RESOURCES
		_load_dialog.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
		_load_dialog.filters = PackedStringArray(["*.tres ; FSM Resource"])
		_load_dialog.file_selected.connect(func(path: String) -> void:
			var resource := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
			if resource is Definition: offer_document(resource, path)
			else: _status.text = "请选择 PXFsmDefinition 资源")
		add_child(_load_dialog)
		_save_dialog = EditorFileDialog.new()
		_save_dialog.access = EditorFileDialog.ACCESS_RESOURCES
		_save_dialog.file_mode = EditorFileDialog.FILE_MODE_SAVE_FILE
		_save_dialog.filters = PackedStringArray(["*.tres ; FSM Resource"])
		_save_dialog.current_file = "fsm.tres"
		_save_dialog.file_selected.connect(_save_to)
		add_child(_save_dialog)
	_confirm = ConfirmationDialog.new()
	_confirm.theme = WorkspaceTheme.workspace()
	_confirm.dialog_text = "当前 FSM 有未保存修改，是否丢弃并打开另一份配置？"
	_confirm.get_ok_button().theme_type_variation = &"DangerButton"
	_confirm.get_cancel_button().theme_type_variation = &"ToolbarButton"
	_confirm.confirmed.connect(func() -> void:
		if _pending_document is BlueprintGraph: _set_standalone_graph(_pending_document, _pending_path)
		else: _set_document(_pending_document, _pending_path)
		_pending_document = null)
	_confirm.canceled.connect(func() -> void: _pending_document = null)
	add_child(_confirm)
	_set_document(Definition.new(), "")


func _button(parent: Node, text: String, callback: Callable, variation: StringName = &"ToolbarButton") -> Button:
	var button := Button.new()
	button.text = text
	if not variation.is_empty():
		button.theme_type_variation = variation
	button.focus_mode = Control.FOCUS_NONE
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	button.pressed.connect(callback)
	parent.add_child(button)
	return button


func document_root() -> Resource:
	return entity_profile if entity_profile != null else definition


func document_file() -> String:
	return prefab_binding.scene_path if prefab_binding != null else profile_path if entity_profile != null else document_path


func shared_schema() -> Resource:
	return entity_profile.blackboard_schema if entity_profile != null else null


func animation_profile() -> Resource:
	if is_instance_valid(document_host): document_host.refresh_prefab_animation_context(self)
	return entity_profile


func object_blueprint() -> Resource:
	return entity_profile.object_blueprint if entity_profile != null else null


func resolve_profile(path: String = "", dependency_path: String = "") -> Resource:
	_resolved_prefab_path = ""
	if not path.is_empty() and ResourceLoader.exists(path):
		var resource := load(path)
		if resource is Profile: return resource
	if not dependency_path.is_empty() and Engine.is_editor_hint():
		var matches: Array[Resource] = []
		_find_profiles(EditorInterface.get_resource_filesystem().get_filesystem(), dependency_path, matches)
		if matches.size() == 1:
			if matches[0].resource_path.contains("::"):
				_resolved_prefab_path = matches[0].resource_path.get_slice("::", 0)
			return matches[0]
	return null


func _find_profiles(directory: EditorFileSystemDirectory, dependency_path: String, matches: Array[Resource]) -> void:
	if directory == null: return
	for index in range(directory.get_file_count()):
		var path := directory.get_file_path(index)
		var profile: Resource
		if path.get_extension().to_lower() in ["tscn", "scn"]:
			var scene := ResourceLoader.load(path, "PackedScene") as PackedScene
			if scene != null: profile = PrefabBinding.packed_profile(scene, NodePath("."))
		elif path.get_extension() == "tres":
			var file := FileAccess.open(path, FileAccess.READ)
			if file == null or not file.get_line().contains('script_class="PXEntityProfile"'): continue
			profile = load(path) as Profile
		if profile == null: continue
		if profile.fsm != null and profile.fsm.resource_path == dependency_path:
			matches.append(profile)
		elif profile.object_blueprint != null and profile.object_blueprint.resource_path == dependency_path:
			matches.append(profile)
		elif profile.fsm != null:
			for state in profile.fsm.states:
				if state == null or state.action == null: continue
				for interval in state.action.intervals:
					if interval != null and interval.behavior is BlueprintBehavior and interval.behavior.graph != null and interval.behavior.graph.resource_path == dependency_path:
						if not matches.has(profile): matches.append(profile)
	for index in range(directory.get_subdir_count()): _find_profiles(directory.get_subdir(index), dependency_path, matches)


func _choose_entity_profile(graph_context: Resource = null) -> void:
	_profile_graph_context = graph_context
	if not is_instance_valid(_profile_dialog):
		_profile_dialog = EditorFileDialog.new()
		_profile_dialog.access = EditorFileDialog.ACCESS_RESOURCES
		_profile_dialog.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
		_profile_dialog.filters = PackedStringArray(["*.tscn,*.scn ; Object Prefab", "*.tres ; Entity Profile"])
		_profile_dialog.file_selected.connect(func(path: String) -> void:
			if path.get_extension().to_lower() in ["tscn", "scn"] and is_instance_valid(document_host):
				var selected_graph: Resource = _profile_graph_context
				var owner: Control = document_host.open_prefab_path(path)
				if owner != null and selected_graph != null: document_host.open_graph(selected_graph, document_host.store.path_for(selected_graph), owner)
				_profile_graph_context = null
				return
			var profile := load(path) as Profile
			if profile == null:
				_status.text = "请选择 PXEntityProfile 对象配置。"
				return
			if is_instance_valid(document_host) and _profile_graph_context != null:
				var selected_graph: Resource = _profile_graph_context
				var owner: Control = document_host.open_entity(profile, path)
				document_host.open_graph(selected_graph, document_host.store.path_for(selected_graph), owner)
			elif is_instance_valid(document_host) and not _editing_standalone:
				document_host.open_entity(profile, path)
			else:
				set_entity_profile(profile)
			_profile_graph_context = null)
		add_child(_profile_dialog)
	_profile_dialog.popup_centered_ratio(0.6)


func set_entity_profile(profile: Resource) -> void:
	if profile == null:
		entity_profile = null
		profile_path = ""
		_external_paths.clear()
	elif _editing_standalone:
		var copy := DocumentCopy.clone(profile)
		entity_profile = copy.draft
		profile_path = profile.resource_path
		_external_paths = copy.external
		if is_instance_valid(document_host): document_host._intern_owner(self)
	else:
		_set_entity_document(profile, profile.resource_path)
	refresh()
	if is_instance_valid(document_host): document_host._refresh_all()


func _set_entity_document(profile: Resource, path: String = "") -> void:
	prefab_binding = null
	_set_document(profile.fsm if profile.fsm != null else Definition.new(), "", false)
	var copy := DocumentCopy.clone(profile)
	entity_profile = copy.draft
	profile_path = path if not path.is_empty() else profile.resource_path
	definition = entity_profile.fsm if entity_profile.fsm != null else Definition.new()
	if entity_profile.fsm == null: entity_profile.fsm = definition
	_external_paths = copy.external
	document_path = _external_paths.get(definition, "")
	_saved_signature = Signature.signature(entity_profile)
	_close_config_drawer(false)
	refresh()
	_inspect(entity_profile, null, false)


func offer_graph(resource: Resource, path: String) -> void:
	if _standalone_graph != null and path == _standalone_path and (not _standalone_owned or _contains_resource(document_root(), _standalone_graph, {})):
		show_role_workspace()
		return
	for draft in _external_paths:
		if draft is BlueprintGraph and _external_paths[draft] == path and not _standalone_dirty and _contains_resource(document_root(), draft, {}):
			_set_standalone_graph(resource, path)
			return
	if dirty or _standalone_dirty:
		_pending_document = resource
		_pending_path = path
		_confirm.dialog_text = "当前文档有未保存修改，是否丢弃并打开另一份资源？"
		_confirm.popup_centered()
	else: _set_standalone_graph(resource, path)


func _set_standalone_graph(resource: Resource, path: String) -> void:
	_standalone_owned = false
	_standalone_path = path
	_standalone_dirty = false
	for draft in _external_paths:
		if draft is BlueprintGraph and _external_paths[draft] == path and _contains_resource(document_root(), draft, {}):
			_standalone_graph = draft
			_standalone_owned = true
			break
	if not _standalone_owned:
		var copy := DocumentCopy.clone(resource)
		_standalone_graph = copy.draft
		_standalone_external = copy.external
		entity_profile = null
		profile_path = ""
		var profile := resolve_profile("", path)
		if profile != null:
			var profile_copy := DocumentCopy.clone(profile)
			entity_profile = profile_copy.draft
			profile_path = profile.resource_path
			_external_paths = profile_copy.external
			if not _resolved_prefab_path.is_empty():
				var binding := PrefabBinding.new()
				if binding.bind_file(_resolved_prefab_path) != null:
					prefab_binding = binding
					profile_path = ""
	_standalone_saved = Signature.signature(_standalone_graph)
	show_role_workspace()
	_inspect(_standalone_graph, null, false)


func _graph_schema() -> Resource:
	return shared_schema()


func refresh_standalone() -> void:
	if _standalone_graph == null: return
	blueprint_page.set_graph(_standalone_graph, _graph_schema(), ("* " if (_standalone_dirty or (_standalone_owned and dirty)) else "") + _standalone_path.get_file())
	blackboard_panel.set_schema(_graph_schema())
	blackboard_panel.set_runtime_context("", profile_path, String(_standalone_graph.graph_id))
	blackboard_panel.set_prefab_context(prefab_binding.scene_path if prefab_binding != null else "", String(prefab_binding.node_path) if prefab_binding != null else ".")


func save_standalone() -> bool:
	if _standalone_graph == null or _standalone_path.is_empty() or _standalone_path.contains("::"):
		_status.text = "请先在文件系统保存为独立蓝图资源"
		return false
	if not blueprint_page.validate_graph().is_empty(): return false
	var dependencies: Dictionary = _standalone_external.duplicate()
	if entity_profile != null and shared_schema() != null:
		var schema_path: String = _external_paths.get(shared_schema(), "")
		if schema_path.is_empty():
			_status.text = "共享黑板保存在对象配置中，请先保存对象配置。"
			return false
		dependencies[shared_schema()] = schema_path
	var result := DocumentCopy.save_dependencies(dependencies)
	if result == OK: result = ResourceSaver.save(_standalone_graph, _standalone_path)
	if result != OK:
		_status.text = "蓝图保存失败：" + error_string(result)
		return false
	# Refresh native file/Inspector references as well as the isolated draft.
	ResourceLoader.load(_standalone_path, "", ResourceLoader.CACHE_MODE_REPLACE)
	_standalone_saved = Signature.signature(_standalone_graph)
	_standalone_dirty = false
	_status.text = "已保存蓝图：" + _standalone_path
	document_saved.emit(_standalone_path)
	return true


func _show_state_context(node_name: StringName, position: Vector2) -> void:
	_context_state = node_name
	_context_point = position
	_context_menu.clear()
	if node_name.is_empty():
		for entry in [["新增状态", 0], ["新增 2D 动画混合状态", 7], ["新增状态别名", 1], ["新增导管", 2]]: _context_menu.add_item(entry[0], entry[1])
	else:
		var state := definition.find_state(_node_ids.get(node_name, &""))
		if state == null: return
		_select_state(state)
		_context_menu.add_item("创建转换", 8)
		_context_menu.add_separator()
		_context_menu.add_item("设为入口", 3)
		_context_menu.add_item("编辑节点配置", 4)
		if state.is_concrete(): _context_menu.add_item("编辑 2D 动画混合" if state.kind == State.Kind.BLEND_2D else "编辑动作", 5)
		_context_menu.add_separator()
		_context_menu.add_item("删除节点及关联转换", 6)
	_context_menu.position = Vector2i(graph.get_screen_transform() * position)
	_context_menu.popup()


func _state_context_action(id: int) -> void:
	if id in [0, 1, 2, 7]:
		_new_position = (graph.scroll_offset + _context_point) / graph.zoom
		if id == 0: add_state()
		elif id == 1: add_alias()
		elif id == 7: add_blend_state()
		else: add_conduit()
	elif id == 3: _set_entry()
	elif id == 4: _inspect(_selected_state)
	elif id == 5: _edit_action()
	elif id == 8:
		graph.start_connection_from(_context_state)
		var source_state := definition.find_state(_node_ids.get(_context_state, &""))
		if source_state != null:
			var caption := source_state.display_name if not source_state.display_name.is_empty() else String(source_state.id)
			_status.text = "正在从「%s」创建转换：点击目标图块完成连线，右键或 Esc 取消。" % caption
	elif id == 6:
		var names: Array[StringName] = [_context_state]
		_delete_states(names)


func _select_character_animation(animation_name: StringName) -> void:
	if _clip != null: _edit_properties(_clip, {"animation_name": animation_name}, "选择角色动画")


func ensure_workspace() -> void:
	if is_instance_valid(_workspace) or not is_instance_valid(_graph_page) or not is_instance_valid(_action_page): return
	_workspace = VBoxContainer.new()
	_workspace.name = "SharedWorkspace"
	_workspace.add_theme_constant_override("separation", 0)
	_workspace.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_workspace)
	move_child(_workspace, 1)
	_pages = VBoxContainer.new()
	_pages.add_theme_constant_override("separation", 0)
	_pages.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pages.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_workspace.add_child(_pages)
	_transition_dialog = AcceptDialog.new()
	_transition_dialog.theme = WorkspaceTheme.workspace()
	_transition_dialog.title = "转换管理"
	_transition_dialog.size = Vector2i(640, 440)
	_transition_dialog.get_ok_button().text = "关闭"
	_transition_dialog.get_ok_button().theme_type_variation = &"ToolbarButton"
	add_child(_transition_dialog)
	var dlg_margin := MarginContainer.new()
	dlg_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dlg_margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	dlg_margin.add_theme_constant_override("margin_left", 12)
	dlg_margin.add_theme_constant_override("margin_right", 12)
	dlg_margin.add_theme_constant_override("margin_top", 10)
	dlg_margin.add_theme_constant_override("margin_bottom", 8)
	_transition_dialog.add_child(dlg_margin)
	var dlg_box := VBoxContainer.new()
	dlg_box.add_theme_constant_override("separation", 10)
	dlg_margin.add_child(dlg_box)
	var dlg_header := HBoxContainer.new()
	dlg_header.add_theme_constant_override("separation", 8)
	dlg_box.add_child(dlg_header)
	var dlg_title := Label.new()
	dlg_title.text = "状态转换列表"
	dlg_title.theme_type_variation = &"SectionTitle"
	dlg_header.add_child(dlg_title)
	var dlg_hint := Label.new()
	dlg_hint.text = "单击定位连线 · 双击编辑跳转条件"
	dlg_hint.theme_type_variation = &"TimelineMutedLabel"
	dlg_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dlg_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	dlg_header.add_child(dlg_hint)
	_edges.reparent(dlg_box)
	_edges.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_edges.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_edges.custom_minimum_size = Vector2(560, 260)
	var dlg_actions := HBoxContainer.new()
	dlg_actions.add_theme_constant_override("separation", 8)
	dlg_box.add_child(dlg_actions)
	_transition_edit_button = _button(dlg_actions, "编辑跳转条件", func() -> void:
		if _selected_transition != null:
			open_condition_window(_selected_transition), &"TimelinePrimaryButton")
	_transition_focus_button = _button(dlg_actions, "定位源状态", func() -> void:
		if _selected_transition != null and is_instance_valid(graph):
			var src_node := _node_name(_selected_transition.source)
			if not src_node.is_empty():
				graph.focus_node(src_node), &"ToolbarButton")
	var dlg_spacer := Control.new()
	dlg_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dlg_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dlg_actions.add_child(dlg_spacer)
	_transition_delete_button = _button(dlg_actions, "删除转换", _delete_selected_transition, &"DangerButton")
	_sync_transition_dialog_actions()
	# Replace the old help/list column, not Godot's native Inspector.
	if _graph_page.get_child_count() > 1:
		var obsolete := _graph_page.get_child(1)
		_graph_page.remove_child(obsolete)
		obsolete.queue_free()
	_graph_page.reparent(_pages)
	ensure_action_window()
	blueprint_page = BlueprintEditor.new()
	blueprint_page.name = "BlueprintPage"
	_pages.add_child(blueprint_page)
	blueprint_page.hide()
	blueprint_page.back_requested.connect(_show_action_page)
	blueprint_page.inspect_requested.connect(_inspect)
	blueprint_page.edit_requested.connect(_edit_properties)
	blueprint_page.back_requested.disconnect(_show_action_page)
	blueprint_page.back_requested.connect(_blueprint_back)
	_role_empty = VBoxContainer.new()
	_role_empty.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_role_empty.alignment = BoxContainer.ALIGNMENT_CENTER
	_pages.add_child(_role_empty)
	var role_center := CenterContainer.new()
	role_center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	role_center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_role_empty.add_child(role_center)
	var role_card := PanelContainer.new()
	role_card.theme_type_variation = &"SurfaceCard"
	role_card.custom_minimum_size = Vector2(420, 0)
	role_center.add_child(role_card)
	var role_box := VBoxContainer.new()
	role_box.add_theme_constant_override("separation", 8)
	role_card.add_child(role_box)
	var role_title := Label.new()
	role_title.text = "对象蓝图"
	role_title.theme_type_variation = &"SectionTitle"
	role_box.add_child(role_title)
	var role_hint := Label.new()
	role_hint.text = "双击文件系统中的蓝图资源开始编辑。\n对象和蓝图的绑定在对象配置资源中完成。\nCtrl+S 保存 · Ctrl+Shift+K 校验"
	role_hint.theme_type_variation = &"TimelineMutedLabel"
	role_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	role_box.add_child(role_hint)
	_role_empty.hide()
	blackboard_panel = BlackboardPanel.new()
	blackboard_panel.name = "SharedBlackboard"
	blackboard_home = VBoxContainer.new()
	blackboard_home.name = "BlackboardParking"
	blackboard_home.hide()
	add_child(blackboard_home)
	blackboard_home.add_child(blackboard_panel)
	blackboard_panel.create_requested.connect(_create_blackboard)
	blackboard_panel.edit_requested.connect(_edit_properties)
	var toolbar_target: Node = _toolbar_extra_box if is_instance_valid(_toolbar_extra_box) else get_child(0)
	_button(toolbar_target, "转换管理", func() -> void:
		_sync_transition_dialog_actions()
		_transition_dialog.popup_centered(), &"ToolbarButton")
	_button(toolbar_target, "对象蓝图", func() -> void: show_role_workspace(), &"ToolbarButton")
	_blueprint_menu = PopupMenu.new()
	_blueprint_menu.add_item("新建蓝图", 0)
	_blueprint_menu.add_item("引用已有蓝图", 1)
	_blueprint_menu.id_pressed.connect(func(id: int) -> void:
		if id == 0: _request_action_blueprint_file("新建动作蓝图", "新蓝图")
		else:
			_prepare_action_dialog(_blueprint_load)
			_blueprint_load.popup_centered_ratio(0.6))
	add_child(_blueprint_menu)
	if Engine.is_editor_hint():
		_blueprint_load = EditorFileDialog.new()
		_blueprint_load.access = EditorFileDialog.ACCESS_RESOURCES
		_blueprint_load.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
		_blueprint_load.filters = PackedStringArray(["*.tres ; Blueprint Graph"])
		_blueprint_load.file_selected.connect(func(path: String) -> void:
			var resource := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
			if resource is BlueprintGraph: _finish_blueprint_interval(resource)
			else: _status.text = "请选择蓝图资源")
		_blueprint_load.canceled.connect(func() -> void: _blueprint_target.clear())
		add_child(_blueprint_load)
		_blueprint_save = EditorFileDialog.new()
		_blueprint_save.access = EditorFileDialog.ACCESS_RESOURCES
		_blueprint_save.file_mode = EditorFileDialog.FILE_MODE_SAVE_FILE
		_blueprint_save.mode_overrides_title = false
		_blueprint_save.filters = PackedStringArray(["*.tres ; Blueprint Graph"])
		_blueprint_save.file_selected.connect(_action_blueprint_file_selected)
		_blueprint_save.canceled.connect(func() -> void:
			_blueprint_target.clear()
			_blueprint_extraction.clear())
		add_child(_blueprint_save)
		_role_load = EditorFileDialog.new()
		_role_load.access = EditorFileDialog.ACCESS_RESOURCES
		_role_load.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
		_role_load.filters = PackedStringArray(["*.tres ; Blueprint Graph"])
		_role_load.file_selected.connect(func(path: String) -> void:
			var resource := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
			if resource is BlueprintGraph: _bind_object_blueprint(resource)
			else: _status.text = "请选择蓝图资源")
		add_child(_role_load)


func park_blackboard() -> void:
	if not is_instance_valid(blackboard_home) or not is_instance_valid(blackboard_panel): return
	if blackboard_panel.get_parent() != blackboard_home: blackboard_panel.reparent(blackboard_home)
	blackboard_home.hide()


func show_role_workspace() -> void:
	if is_instance_valid(document_host) and not _editing_standalone:
		role_graph_open_requested.emit()
		return
	ensure_workspace()
	_document_toolbar.show()
	blackboard_panel.show()
	if _standalone_graph != null:
		_editing_standalone = true
		_editing_role = false
		_top_role_mode = true
		_close_action_window()
		_close_blend_window()
		close_condition_window()
		_graph_page.hide()
		_role_empty.hide()
		blueprint_page.show()
		blueprint_page.set_back_label("← 返回 FSM")
		refresh_standalone()
		return
	if not _top_role_mode:
		_role_return_action = _action_page.visible
		_role_return_blueprint = _blueprint_item if blueprint_page.visible and not _editing_role else null
	_top_role_mode = true
	_editing_role = true
	_close_action_window()
	_close_blend_window()
	close_condition_window()
	_graph_page.hide()
	if object_blueprint() != null:
		_role_empty.hide()
		blueprint_page.show()
		var previous_graph: Resource = blueprint_page.document
		blueprint_page.set_graph(object_blueprint(), shared_schema(), "对象蓝图")
		blueprint_page.set_back_label("← 返回 FSM")
		if previous_graph != object_blueprint(): _inspect(object_blueprint(), null, false)
	else:
		blueprint_page.hide()
		_role_empty.show()
	blackboard_panel.set_schema(shared_schema())


func leave_role_workspace() -> void:
	_editing_standalone = false
	_document_toolbar.show()
	_top_role_mode = false
	_editing_role = false
	_role_empty.hide()
	if _role_return_blueprint != null and _clip != null and _clip.intervals.has(_role_return_blueprint): _open_blueprint(_role_return_blueprint)
	elif _role_return_action: _show_action_page()
	else: _show_graph_page()


func _new_object_blueprint() -> void:
	if entity_profile == null:
		_status.text = "请先选择对象配置，再创建对象蓝图。"
		_choose_entity_profile()
		return
	ensure_workspace()
	_blueprint_extraction.clear()
	# Reuse the action-graph file chooser, but keep the owner until a new file
	# is selected. Canceling must not replace the object's existing binding.
	_blueprint_target = {"object_profile": entity_profile}
	_request_action_blueprint_file("新建对象蓝图", "对象蓝图")


func _bind_object_blueprint(resource: Resource) -> void:
	resource = _graph_draft(resource)
	if entity_profile == null:
		_status.text = "请先选择对象配置，再绑定对象蓝图。"
		_choose_entity_profile()
		return
	var changes := {"object_blueprint": resource}
	if shared_schema() == null: changes.blackboard_schema = _new_blackboard()
	_edit_properties(entity_profile, changes, "绑定对象蓝图")
	show_role_workspace()


func _graph_draft(resource: Resource) -> Resource:
	if resource == null or resource.resource_path.is_empty() or _owns_resource(resource): return resource
	for draft in _external_paths:
		if draft is BlueprintGraph and _external_paths[draft] == resource.resource_path and _contains_resource(document_root(), draft, {}): return draft
	var copy := DocumentCopy.clone(resource)
	_external_paths.merge(copy.external)
	_external_paths[copy.draft] = resource.resource_path
	return copy.draft


func _blueprint_back() -> void:
	if is_instance_valid(document_host): document_host.show_fsm(self)
	elif _editing_role or _editing_standalone: leave_role_workspace()
	else: _show_action_page()


func _new_blackboard() -> Resource:
	return BlackboardSchema.new()


func _create_blackboard(context: Resource = null) -> void:
	if entity_profile == null:
		_status.text = "请先选择对象配置；共享黑板保存在对象配置中。"
		_choose_entity_profile()
		return
	if shared_schema() != null:
		_inspect(shared_schema(), context)
		return
	_edit_properties(entity_profile, {"blackboard_schema": _new_blackboard()}, "新建对象共享黑板", context)


func _choose_blueprint_interval(row: int, frame: int) -> void:
	if _clip == null or row < 0 or row >= _clip.tracks.size(): return
	if _new_interval_bounds(row, frame).x < 0: return
	_blueprint_extraction.clear()
	_blueprint_target = {"clip": _clip, "track": _clip.tracks[row], "frame": frame}
	_prepare_action_dialog(_blueprint_menu)
	_blueprint_menu.position = Vector2i(timeline.get_screen_transform() * timeline.get_local_mouse_position())
	_blueprint_menu.popup()


func _blueprint_target_row() -> int:
	if _clip == null or _blueprint_target.get("clip") != _clip: return -1
	var row := _clip.tracks.find(_blueprint_target.track)
	if row < 0 or _clip.tracks[row].kind != Track.Kind.BLUEPRINT: return -1
	return row


func _finish_blueprint_interval(resource: BlueprintGraph) -> void:
	var row := _blueprint_target_row()
	var target := _blueprint_target
	_blueprint_target = {}
	if row < 0: return
	_add_blueprint_interval(resource, row, target.frame)


func _request_action_blueprint_file(title: String, graph_name: String) -> void:
	_prepare_action_dialog(_blueprint_save)
	_blueprint_save.title = title
	_blueprint_save.current_file = "%s.tres" % (graph_name if not graph_name.is_empty() else "新蓝图").validate_filename()
	_blueprint_save.popup_centered_ratio(0.6)


func _action_host_window() -> Window:
	if is_instance_valid(_action_page) and _action_page.has_method("get_host_window"):
		var host: Window = _action_page.get_host_window()
		if is_instance_valid(host): return host
	if _uses_dock_host() and not _action_tab_id.is_empty():
		var win: Window = document_host.get_sub_editor_window(_action_tab_id)
		if is_instance_valid(win): return win
	if is_instance_valid(_action_window) and _action_window.visible:
		return _action_window
	return get_window()


func _prepare_action_dialog(dialog: Window) -> void:
	if not is_instance_valid(dialog): return
	var host := _action_host_window()
	var target: Node = host if is_instance_valid(host) else self
	if dialog.get_parent() != target:
		if dialog.get_parent() != null:
			dialog.reparent(target, false)
		else:
			target.add_child(dialog)


func _park_action_popups() -> void:
	for popup in [_blueprint_menu, _blueprint_load, _blueprint_save]:
		if is_instance_valid(popup):
			if popup.visible: popup.hide()
			if popup.get_parent() != self:
				if popup.get_parent() != null:
					popup.reparent(self, false)
				else:
					add_child(popup)


func _action_blueprint_file_selected(path: String) -> void:
	if not path.begins_with("res://") or path.get_extension().to_lower() != "tres":
		_status.text = "请在项目内选择蓝图 .tres 文件。"
		return
	path = path.simplify_path()
	var fsm_path: String = _blueprint_extraction.get("fsm_path", document_path)
	var staged: Dictionary = _blueprint_extraction.get("paths", {})
	var known_paths := _external_paths.values() + staged.values()
	var reserved := known_paths.any(func(existing: String) -> bool: return _same_file(path, existing))
	if FileAccess.file_exists(path) or DirAccess.dir_exists_absolute(path) or reserved or _same_file(path, fsm_path):
		_status.text = "请选择新的蓝图文件名。绑定已有文件请使用「引用已有蓝图」。"
		return
	if not _blueprint_extraction.is_empty():
		var embedded: BlueprintGraph = _blueprint_extraction.graph
		staged[embedded] = path
		_save_to.call_deferred(fsm_path)
		return
	if _blueprint_target.has("object_profile"):
		if _blueprint_target.object_profile != entity_profile:
			_blueprint_target.clear()
			_status.text = "对象上下文已改变，请重新新建对象蓝图。"
			return
		var object_graph := _create_blueprint_file(path)
		if object_graph == null: return
		_blueprint_target.clear()
		_bind_object_blueprint(object_graph)
		return
	var row := _blueprint_target_row()
	if row < 0 or _new_interval_bounds(row, _blueprint_target.frame).x < 0:
		_blueprint_target.clear()
		return
	var graph_resource := _create_blueprint_file(path)
	if graph_resource != null: _finish_blueprint_interval(graph_resource)


func _create_blueprint_file(path: String) -> BlueprintGraph:
	var graph_resource := BlueprintGraph.new()
	graph_resource.display_name = path.get_file().get_basename()
	graph_resource.nodes.assign([
		{"id": "enter", "type": "entry", "config": {"event": "enter"}, "position": Vector2(60, 80)},
		{"id": "exit", "type": "entry", "config": {"event": "exit"}, "position": Vector2(60, 280)}])
	var result := ResourceSaver.save(graph_resource, path)
	if result != OK:
		_status.text = "蓝图保存失败：" + error_string(result)
		return null
	graph_resource.take_over_path(path)
	EditorInterface.get_resource_filesystem().update_file(path)
	return graph_resource


func _add_blueprint_interval(resource: BlueprintGraph, row: int = -1, frame: int = -1) -> void:
	if _clip == null or _clip.total_frames < 1: return
	if _action_blueprint_path(resource).is_empty():
		_status.text = "请选择已保存的独立蓝图文件。"
		return
	var tracks := _clip.materialized_tracks()
	if row < 0: row = timeline.active_track()
	if row >= tracks.size() or tracks[row].kind != Track.Kind.BLUEPRINT:
		var track := Track.new()
		track.kind = Track.Kind.BLUEPRINT
		track.display_name = "蓝图"
		row = tracks.size()
		tracks.append(track)
	if frame < 0: frame = roundi(timeline.playhead)
	var bounds := _new_interval_bounds(row, frame)
	if bounds.x < 0: return
	var item := Interval.new()
	item.id = StringName("blueprint_interval_" + Resource.generate_scene_unique_id())
	item.track = row
	item.start_frame = bounds.x
	item.end_frame = bounds.y
	item.behavior = BlueprintBehavior.new()
	item.behavior.graph = _graph_draft(resource)
	_insert_interval(item, tracks, "新增蓝图区间")


func _open_blueprint(item: Resource) -> void:
	if _clip == null or not _clip.intervals.has(item) or not item.behavior is BlueprintBehavior or item.behavior.graph == null: return
	if is_instance_valid(document_host):
		graph_open_requested.emit(item.behavior.graph, "%s / %s" % [_action_state.display_name, _clip.display_name])
		return
	_blueprint_item = item
	_editing_role = false
	_document_toolbar.show()
	_close_action_window()
	_close_blend_window()
	close_condition_window()
	_graph_page.hide()
	blueprint_page.show()
	blackboard_panel.show()
	blueprint_page.set_graph(item.behavior.graph, shared_schema(), "%s / %s [%s–%s]" % [_action_state.display_name, _clip.display_name, item.start_frame, item.end_frame])
	blueprint_page.set_back_label("← 返回动作时间轴")
	_inspect(item.behavior.graph)


func offer_document(resource: Definition, path: String) -> void:
	if dirty or _standalone_dirty:
		_pending_document = resource
		_pending_path = path
		_confirm.popup_centered()
	else:
		_set_document(resource, path)


func _set_document(resource: Definition, path: String, resolve_context: bool = true) -> void:
	if resolve_context:
		var profile := resolve_profile("", path)
		if profile != null:
			var source_scene := _resolved_prefab_path
			_set_entity_document(profile, "" if not source_scene.is_empty() else profile.resource_path)
			if not source_scene.is_empty():
				var binding := PrefabBinding.new()
				if binding.bind_file(source_scene) != null:
					prefab_binding = binding
					profile_path = ""
			return
	prefab_binding = null
	_timeline_clipboard.clear()
	_blueprint_target.clear()
	_blueprint_extraction.clear()
	_editing_standalone = false
	_standalone_graph = null
	_standalone_dirty = false
	close_condition_window()
	_show_graph_page()
	var copy := DocumentCopy.clone(resource)
	definition = copy.draft
	_external_paths = copy.external
	entity_profile = null
	profile_path = ""
	for state in definition.states:
		if state != null and state.action != null:
			state.action.tracks = state.action.materialized_tracks()
	document_path = path
	_selected_state = null
	_action_state = null
	_selected_item = null
	_selected_track = null
	_selected_transition = null
	_clip = null
	dirty = false
	_saved_signature = Signature.signature(document_root())
	_reset_graph_view = true
	_close_config_drawer(false)
	refresh()
	_inspect(definition, null, false)
	if _top_role_mode: show_role_workspace()


func refresh() -> void:
	if entity_profile != null and entity_profile.fsm != null:
		definition = entity_profile.fsm
		document_path = _external_paths.get(definition, definition.resource_path)
	if is_instance_valid(_profile_label):
		_profile_label.text = "对象：" + entity_profile.display_name if entity_profile != null else "未选择对象配置（仅编辑结构）"
	if _editing_standalone:
		refresh_standalone()
		return
	if not is_instance_valid(graph): return
	ensure_graph_interaction()
	graph.minimap_enabled = false
	graph.clear_transitions()
	_rebuilding_graph = true
	for child in graph.get_children():
		if child is GraphNode:
			graph.remove_child(child)
			child.queue_free()
	_node_ids.clear()
	for index in range(definition.states.size()):
		var state := definition.states[index]
		if state == null: continue
		var node := GraphNode.new()
		node.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		node.name = "State_%s" % index
		node.custom_minimum_size.x = 164
		node.title = _state_title(state)
		node.tooltip_text = "双击状态图块打开动作编辑；从左右边缘锚点拉线（或右键「创建转换」），上下边缘进线。" if state.is_concrete() else "点击配置此图块；从左右边缘锚点拉线或右键「创建转换」连出。只有 Single 别名允许从上下边缘连入。"
		if state.kind == State.Kind.CONDUIT:
			node.tooltip_text += "\n公共条件 → 按优先级选择出口"
		node.position_offset = state.editor_position
		if state.kind != State.Kind.CONDUIT:
			var body := VBoxContainer.new()
			node.add_child(body)
			var action_label := Label.new()
			action_label.name = "ActionName"
			action_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
			action_label.add_theme_font_size_override("font_size", 11)
			action_label.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
			action_label.tooltip_text = "双击打开动作编辑：轨道、帧事件、区间与动画预览。"
			if state.kind == State.Kind.STATE:
				var has_animation := state.action != null and not state.action.animation_name.is_empty()
				if has_animation:
					action_label.text = String(state.action.animation_name)
				elif state.action != null and not state.action.display_name.is_empty() and state.action.display_name != state.display_name:
					action_label.text = state.action.display_name
				else:
					action_label.text = "未绑定动画"
					action_label.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
			elif state.kind == State.Kind.BLEND_2D:
				action_label.text = "%s / %s · %d 个采样点" % [state.blend_space.x_parameter, state.blend_space.y_parameter, state.blend_space.points.size()] if state.blend_space != null else "双击配置二维动画混合"
				if state.blend_space == null:
					action_label.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
				action_label.tooltip_text = "双击编辑二维动画混合空间与预览；动作时间轴管理同一状态的事件和区间。"
			elif state.kind == State.Kind.ALIAS:
				var member_names := PackedStringArray()
				for member in state.alias_states:
					var selected := definition.find_state(member)
					member_names.append(_state_title(selected) if selected != null else "已失效状态")
				action_label.text = ["Single", "AnyState", "Normal"][state.alias_mode] if state.alias_mode in [0, 1, 2] else "无效模式"
				action_label.text += " · 全部状态" if state.alias_mode == State.AliasMode.ANYSTATE else " · " + ("、".join(member_names) if not member_names.is_empty() else "请选择状态")
				action_label.tooltip_text = "在 Inspector 中选择模式与引用状态；别名不持有独立动作。"
			else:
				action_label.text = "无效状态"
				action_label.add_theme_color_override("font_color", WorkspaceTheme.DANGER)
			body.add_child(action_label)
		var category: String = ["state", "alias", "conduit", "blend"][state.kind] if state.kind in [0, 1, 2, 3] else "state"
		graph.add_child(node)
		preload("res://addons/projectx_fsm/editor/node_style.gd").apply(node, category, {"entry": state.id == definition.initial_state})
		graph.set_node_metadata(node.name, state.accepts_incoming(), category)
		_node_ids[node.name] = state.id
		node.node_selected.connect(_on_graph_node_selected.bind(state))
		node.node_deselected.connect(_on_graph_node_deselected.bind(state))
		node.dragged.connect(func(from: Vector2, to: Vector2) -> void:
			if from != to: _edit_properties(state, {"editor_position": to}, "移动状态"))
	_rebuilding_graph = false
	var visual_transitions: Array[Dictionary] = []
	for edge in definition.transitions:
		if edge == null: continue
		var source := _node_name(edge.source)
		var target := _node_name(edge.target)
		var target_state := definition.find_state(edge.target)
		var source_state := definition.find_state(edge.source)
		if not source.is_empty() and not target.is_empty() and target_state != null and target_state.accepts_incoming():
			var src_category: String = ["state", "alias", "conduit", "blend"][source_state.kind] if source_state != null and source_state.kind in [0, 1, 2, 3] else "state"
			visual_transitions.append({
				"edge": edge,
				"id": edge.id,
				"from_node": source,
				"to_node": target,
				"label": _transition_label(edge),
				"category": src_category,
				"paused": edge.rules != null and edge.rules.conditions.is_empty(),
				"priority": edge.priority,
			})
	graph.set_transitions(visual_transitions)
	if _reset_graph_view:
		graph.set_deferred("scroll_offset", Vector2.ZERO)
		_reset_graph_view = false
	_edges.clear()
	for edge in definition.transitions:
		_edges.add_item(_transition_label(edge) if edge != null else "无效转换")
	graph.clear_connection_selection(false)
	if _selected_transition != null:
		if definition.transitions.has(_selected_transition):
			_highlight_transition(_selected_transition)
		else:
			_selected_transition = null
			_close_config_drawer(false)
	_sync_transition_dialog_actions()
	if _selected_state != null and not definition.states.has(_selected_state):
		_selected_state = null
		_close_config_drawer(false)
	if _blend_state != null:
		if not definition.states.has(_blend_state) or _blend_state.kind != State.Kind.BLEND_2D or _blend_state.blend_space == null:
			_close_blend_window()
		else:
			_blend_page.configure(_blend_state, entity_profile, edit_node_configuration)
			_update_blend_title()
	if _action_state != null and (not definition.states.has(_action_state) or not _action_state.is_concrete() or _action_state.action == null):
		_close_action_window()
		_action_state = null
	refresh_condition_window()
	var clip_state := _action_state if _action_state != null else _selected_state
	_clip = clip_state.action if clip_state != null and clip_state.is_concrete() else null
	timeline.set_clip(_clip)
	_sync_timeline_selection()
	if is_instance_valid(_action_page) and _action_page.visible:
		_action_page.set_entity_profile(entity_profile, _clip)
		_set_action_preview()
	if is_instance_valid(blackboard_panel): blackboard_panel.set_schema(shared_schema())
	if is_instance_valid(blackboard_panel):
		blackboard_panel.set_runtime_context(document_path, profile_path)
		blackboard_panel.set_prefab_context(prefab_binding.scene_path if prefab_binding != null else "", String(prefab_binding.node_path) if prefab_binding != null else ".")
	if is_instance_valid(blueprint_page) and blueprint_page.visible and not _editing_role:
		if _clip != null and _clip.intervals.has(_blueprint_item) and _blueprint_item.behavior is BlueprintBehavior:
			blueprint_page.set_graph(_blueprint_item.behavior.graph, shared_schema(), "%s / %s [%s–%s]" % [clip_state.display_name, _clip.display_name, _blueprint_item.start_frame, _blueprint_item.end_frame])
		else: _show_action_page()
	if is_instance_valid(_action_page) and _clip != null and clip_state != null:
		_action_page.set_heading(clip_state, _clip)
		_update_action_window_title()
	elif is_instance_valid(_action_page) and _action_page.visible:
		_show_graph_page()
	_title.text = ("* " if dirty else "") + (document_file().get_file() if not document_file().is_empty() else "未保存对象配置" if entity_profile != null else "未保存 FSM")
	_status.text = "从状态左右锚点拉线或右键「创建转换」（统一左右出线、上下进线）；单击连线预览融合，双击或右键配置跳转条件。"
	if _selected_transition != null: _status.text = "已选中转换：" + _transition_label(_selected_transition)
	if is_action_window_open() and _selected_transition == null:
		_status.text = "Timeline 已打开，可自由停靠分屏或独立显示；双击另一状态切换时间轴。"
	if is_instance_valid(blueprint_page) and blueprint_page.visible:
		_status.text = "蓝图与动作时间轴共用保存入口和撤销历史。"
	if _top_role_mode: show_role_workspace()
	_refresh_runtime_debug_overlay()


func _on_state_open_requested(node_name: StringName) -> void:
	if not _node_ids.has(node_name): return
	for state in definition.states:
		if state != null and state.id == _node_ids[node_name]:
			_select_state(state)
			_edit_action()
			return


func _on_action_label_input(event: InputEvent, state: State) -> void:
	# Keep callbacks on existing nodes valid during an editor script reload.
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and event.double_click:
		_on_state_open_requested(_node_name(state.id))


func _show_graph_page() -> void:
	if is_instance_valid(_document_toolbar): _document_toolbar.visible = not _top_role_mode
	if is_instance_valid(_role_empty): _role_empty.hide()
	if is_instance_valid(blueprint_page): blueprint_page.hide()
	_close_action_window()
	_close_blend_window()
	if is_instance_valid(_graph_page): _graph_page.show()
	if is_instance_valid(blackboard_panel): blackboard_panel.show()
	if is_instance_valid(_status): _status.text = "单击状态或连线在左上角抽屉编辑配置；双击 State 编辑 Timeline；右侧可查看共享黑板。"


func _uses_dock_host() -> bool:
	return is_instance_valid(document_host) and document_host.has_method("open_sub_editor_tab")


func is_action_window_open() -> bool:
	if _uses_dock_host() and not _action_tab_id.is_empty():
		return document_host.is_sub_editor_open(_action_tab_id)
	return is_instance_valid(_action_window) and _action_window.visible


func is_blend_window_open() -> bool:
	if _uses_dock_host() and not _blend_tab_id.is_empty():
		return document_host.is_sub_editor_open(_blend_tab_id)
	return is_instance_valid(_blend_window) and _blend_window.visible


func is_condition_window_open() -> bool:
	if _uses_dock_host() and not _condition_tab_id.is_empty():
		return document_host.is_sub_editor_open(_condition_tab_id)
	return is_instance_valid(_condition_window) and _condition_window.visible


func prepare_for_reparent() -> void:
	for popup in [_context_menu, _transition_menu]:
		if is_instance_valid(popup) and popup.visible:
			popup.hide()
	if is_instance_valid(graph):
		_reparent_graph_scroll = graph.scroll_offset
		_reparent_graph_zoom = graph.zoom
		_has_reparent_graph_state = true
	if is_instance_valid(preview):
		preview.release_camera()
	if is_instance_valid(_shared_transition_viewer):
		_shared_transition_viewer.release_camera()


func after_reparent() -> void:
	owner = null
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	if _has_reparent_graph_state and is_instance_valid(graph):
		var saved_zoom := _reparent_graph_zoom
		var saved_scroll := _reparent_graph_scroll
		_has_reparent_graph_state = false
		graph.zoom = saved_zoom
		graph.scroll_offset = saved_scroll
		graph.call_deferred("set", "zoom", saved_zoom)
		graph.call_deferred("set", "scroll_offset", saved_scroll)
		graph.queue_redraw()


func _action_tab_title() -> String:
	var doc_label := document_file().get_file() if not document_file().is_empty() else "未保存对象配置" if entity_profile != null else "未保存 FSM"
	var state_label := _state_title(_action_state) if _action_state != null else "动作"
	return "Timeline · %s · %s" % [state_label, doc_label]


func _show_action_page() -> void:
	if _clip == null or not is_instance_valid(_action_page): return
	if _action_state == null: _action_state = _selected_state
	_document_toolbar.visible = not _top_role_mode
	if is_instance_valid(blueprint_page): blueprint_page.hide()
	_graph_page.show()
	if is_instance_valid(_role_empty): _role_empty.hide()
	_action_page.set_entity_profile(entity_profile, _clip)
	_set_action_preview()
	_action_page.set_heading(_action_state, _clip)
	_action_page.show()
	if _uses_dock_host():
		_action_tab_id = document_host.open_sub_editor_tab(
			self,
			"action",
			_action_page,
			_action_tab_title(),
			"action_timeline",
			Vector2i(1100, 800),
			Vector2i(720, 560),
			{
				"tooltip": _action_tab_title(),
				"on_activated": func() -> void:
					if is_instance_valid(_action_page) and _action_page.has_method("resume_preview"):
						_action_page.resume_preview(),
				"on_deactivated": func() -> void:
					if is_instance_valid(_action_page) and _action_page.has_method("suspend_preview"):
						_action_page.suspend_preview(true),
				"on_before_reparent": _prepare_action_reparent,
				"on_after_reparent": _after_action_reparent,
				"on_closed": _on_action_tab_closed,
				"on_shortcut": _handle_action_shortcut,
			}
		)
		_update_action_window_title()
	else:
		ensure_action_window()
		_update_action_window_title()
		_action_window.show_workspace()
	if is_instance_valid(blackboard_panel): blackboard_panel.show()
	if is_instance_valid(_status): _status.text = "Timeline 已打开，可自由停靠分屏或独立显示；双击另一状态切换时间轴。"


func _prepare_action_reparent() -> void:
	_park_action_popups()
	if is_instance_valid(_action_page) and _action_page.has_method("prepare_for_reparent"):
		_action_page.prepare_for_reparent()


func _after_action_reparent() -> void:
	if is_instance_valid(_action_page) and _action_page.has_method("after_reparent"):
		_action_page.after_reparent()


func _on_action_tab_closed() -> void:
	_park_action_popups()
	_action_tab_id = ""
	if is_instance_valid(_action_page):
		_action_page.suspend()
		_action_page.hide()
		if _action_page.get_parent() != self:
			if _action_page.get_parent() != null:
				_action_page.reparent(self, false)
			else:
				add_child(_action_page)


func _handle_action_shortcut(event: InputEventKey) -> bool:
	if event.keycode == KEY_S:
		if event.shift_pressed and is_instance_valid(document_host) and document_host.has_method("save_all"):
			timeline._finish_rename(true)
			document_host.save_all()
			return true
		timeline._finish_rename(true)
		save_document()
		return true
	if event.shift_pressed and event.keycode == KEY_K:
		validate_document()
		return true
	if event.keycode in [KEY_Z, KEY_Y]:
		if undo_manager == null and not is_instance_valid(document_host):
			return false
		if is_instance_valid(document_host):
			document_host.undo_editor(self, event.keycode == KEY_Y or event.shift_pressed)
			return true
		var history: UndoRedo = history_provider.call(_clip if _clip != null else definition) if history_provider.is_valid() else undo_manager.get_history_undo_redo(undo_manager.get_object_history_id(self))
		if event.keycode == KEY_Y or event.shift_pressed:
			if history.has_redo(): history.redo()
		elif history.has_undo(): history.undo()
		return true
	return false


func acquire_transition_viewer() -> Control:
	if not is_instance_valid(_transition_viewer_home):
		_transition_viewer_home = Control.new()
		_transition_viewer_home.name = "TransitionViewerHome"
		_transition_viewer_home.hide()
		add_child(_transition_viewer_home)
	if not is_instance_valid(_shared_transition_viewer):
		var PreviewControl = preload("res://addons/projectx_fsm/editor/animation_preview.gd")
		_shared_transition_viewer = PreviewControl.new()
		_shared_transition_viewer.minimum_view_size = Vector2(160, 152)
		_shared_transition_viewer.set_compact_mode(true)
		_transition_viewer_home.add_child(_shared_transition_viewer)
	return _shared_transition_viewer


func park_transition_viewer() -> void:
	if not is_instance_valid(_shared_transition_viewer) or not is_instance_valid(_transition_viewer_home):
		return
	_shared_transition_viewer.playing = false
	_shared_transition_viewer.release_camera()
	_shared_transition_viewer.hide()
	if _shared_transition_viewer.get_parent() != _transition_viewer_home:
		_shared_transition_viewer.reparent(_transition_viewer_home)


func ensure_action_window() -> void:
	if not is_instance_valid(_action_page): return
	if _uses_dock_host():
		return
	var was_open := _action_page.visible
	var previous_rect := Rect2i()
	if is_instance_valid(_action_window) and _action_window.get_script() != TimelineWindow:
		# Upgrade an existing native window after a plugin reload, retaining
		# the live action editor, its draft and its browsing position.
		previous_rect = Rect2i(_action_window.position, _action_window.size)
		var old_window := _action_window
		old_window.hide()
		_action_page.reparent(self)
		if is_instance_valid(_blueprint_menu) and _blueprint_menu.get_parent() == old_window:
			_blueprint_menu.reparent(self)
		_action_window = null
		old_window.queue_free()
	if not is_instance_valid(_action_window):
		_action_window = TimelineWindow.new()
		_action_window.name = "TimelineWindow"
		_action_window.set_caption("Timeline")
		_action_window.close_requested.connect(_close_action_window)
		_action_window.window_input.connect(_on_action_window_input)
		_action_window.focus_exited.connect(preview.release_camera)
		_action_window.pinned_changed.connect(set_action_window_always_on_top)
		add_child(_action_window)
		if previous_rect.has_area():
			_action_window.initial_position = Window.WINDOW_INITIAL_POSITION_ABSOLUTE
			_action_window.position = previous_rect.position
			_action_window.size = previous_rect.size
		_action_window.set_content(_action_page)
		if was_open:
			_action_state = _selected_state if _action_state == null else _action_state
			_action_window.show_workspace()
			_graph_page.show()
	_action_window.set_pinned(_action_window_pinned)
	# Menus opened by a timeline action must use the timeline's native viewport.
	if is_instance_valid(_blueprint_menu) and _blueprint_menu.get_parent() != _action_window:
		_blueprint_menu.reparent(_action_window)


func set_action_window_always_on_top(enabled: bool) -> void:
	_action_window_pinned = enabled
	if _uses_dock_host():
		if not _action_tab_id.is_empty():
			var win: Window = document_host.get_sub_editor_window(_action_tab_id)
			if is_instance_valid(win) and win.has_method("set_pinned"):
				win.set_pinned(enabled)
		return
	ensure_action_window()


func _close_action_window() -> void:
	_park_action_popups()
	if _uses_dock_host() and not _action_tab_id.is_empty():
		var tid := _action_tab_id
		_action_tab_id = ""
		document_host.close_sub_editor_tab(tid, true)
	if is_instance_valid(_action_page):
		_action_page.suspend()
		_action_page.hide()
		if _uses_dock_host() and _action_page.get_parent() != self:
			if _action_page.get_parent() != null:
				_action_page.reparent(self, false)
			else:
				add_child(_action_page)
	if is_instance_valid(_action_window): _action_window.hide()


func _update_action_window_title() -> void:
	if _action_state == null: return
	var clean_title := _action_tab_title()
	if _uses_dock_host() and not _action_tab_id.is_empty():
		document_host.update_sub_editor_tab(_action_tab_id, clean_title, dirty, clean_title)
		return
	if not is_instance_valid(_action_window): return
	_action_window.set_caption(("* " if dirty else "") + clean_title)


func _on_action_window_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo or not (event.ctrl_pressed or event.meta_pressed): return
	if event.keycode == KEY_S:
		timeline._finish_rename(true)
		save_document()
	elif event.shift_pressed and event.keycode == KEY_K:
		validate_document()
	elif event.keycode in [KEY_Z, KEY_Y]:
		var focus := _action_window.gui_get_focus_owner()
		if focus is LineEdit or focus is TextEdit or undo_manager == null: return
		if is_instance_valid(document_host):
			document_host.undo_editor(self, event.keycode == KEY_Y or event.shift_pressed)
			_action_window.set_input_as_handled()
			return
		# Reuse the document history. Forwarding input to the main viewport can
		# route it straight back to the focused native window.
		var history: UndoRedo = history_provider.call(_clip if _clip != null else definition) if history_provider.is_valid() else undo_manager.get_history_undo_redo(undo_manager.get_object_history_id(self))
		if event.keycode == KEY_Y or event.shift_pressed:
			if history.has_redo(): history.redo()
		elif history.has_undo(): history.undo()
	else: return
	_action_window.set_input_as_handled()


func ensure_graph_interaction() -> void:
	ensure_workspace()
	# Upgrade an existing editor panel after a script reload without losing its draft.
	if is_instance_valid(graph) and graph.get_script() != StateGraph:
		graph.set_script(StateGraph)
	if not is_instance_valid(graph): return
	# Populate new tools on an already-open panel after a script reload.
	var tools := graph.get_parent().get_child(0)
	if tools is HBoxContainer:
		for entry in [["新增 2D 动画混合状态", add_blend_state], ["新增状态别名", add_alias], ["新增导管", add_conduit]]:
			var exists := false
			for child in tools.get_children():
				if child is Button and child.text == entry[0]: exists = true
			if not exists: _button(tools, entry[0], entry[1])
	graph.ensure_layers()
	if is_instance_valid(config_drawer):
		config_drawer.bind_graph_menu_avoidance(graph)
		graph.register_overlay_exclusion(config_drawer)
	_ensure_history_hud()
	for binding in [
		[&"connections_picked", _on_connections_picked],
		[&"connection_open_requested", _on_connection_open_requested],
		[&"selected_connection_delete_requested", _delete_selected_transition],
		[&"connection_selection_cleared", _clear_transition_selection],
		[&"pending_connection_canceled", _on_pending_connection_canceled],
		[&"state_open_requested", _on_state_open_requested],
		[&"state_clicked", _on_state_clicked],
		[&"empty_clicked", _on_graph_empty_clicked],
	]:
		if not graph.is_connected(binding[0], binding[1]): graph.connect(binding[0], binding[1])
	if _transition_menu == null:
		_transition_menu = PopupMenu.new()
		_transition_menu.id_pressed.connect(_on_transition_menu_action)
		add_child(_transition_menu)
	# Replace the legacy list callback when updating an already-open panel.
	if is_instance_valid(_edges) and not _edges.item_selected.is_connected(_on_transition_list_selected):
		for connection in _edges.item_selected.get_connections():
			_edges.item_selected.disconnect(connection.callable)
		_edges.item_selected.connect(_on_transition_list_selected)
	if is_instance_valid(_edges) and not _edges.item_activated.is_connected(_on_transition_list_activated):
		_edges.item_activated.connect(_on_transition_list_activated)
	set_process_unhandled_key_input(true)
	ensure_timeline_interaction()


func ensure_timeline_interaction() -> void:
	if not is_instance_valid(timeline): return
	ensure_action_window()
	if is_instance_valid(_action_page):
		for binding in [[&"inspect_state_requested", _inspect_selected_state], [&"inspect_action_requested", _inspect_selected_action], [&"sync_timing_requested", _sync_action_timing],
			[&"track_create_requested", _add_track], [&"add_event_requested", _add_event], [&"save_requested", save_document],
			[&"always_on_top_requested", set_action_window_always_on_top]]:
			if not _action_page.is_connected(binding[0], binding[1]): _action_page.connect(binding[0], binding[1])
	if timeline.get_script() != Timeline: timeline.set_script(Timeline)
	timeline.ensure_interaction()
	if not timeline.blueprint_open_requested.is_connected(_open_blueprint): timeline.blueprint_open_requested.connect(_open_blueprint)
	# Replace the legacy anonymous selection callback after a script reload.
	if not timeline.item_selected.is_connected(_select_timeline_item):
		for binding in timeline.item_selected.get_connections():
			timeline.item_selected.disconnect(binding.callable)
		timeline.item_selected.connect(_select_timeline_item)
	for binding in [[&"track_selected", _select_timeline_track], [&"empty_clicked", _on_timeline_empty_clicked], [&"delete_requested", _delete_item],
		[&"track_reorder_requested", _reorder_track], [&"track_toggle_requested", _toggle_track_enabled],
		[&"copy_requested", _copy_timeline_selection], [&"paste_requested", _paste_timeline_selection],
		[&"interval_create_requested", _add_interval], [&"track_create_requested", _add_track]]:
		if not timeline.is_connected(binding[0], binding[1]): timeline.connect(binding[0], binding[1])
	if not timeline.rename_requested.is_connected(_on_timeline_rename_requested):
		timeline.rename_requested.connect(_on_timeline_rename_requested)
	if not timeline.edit_requested.is_connected(_on_timeline_edit_requested):
		for binding in timeline.edit_requested.get_connections(): timeline.edit_requested.disconnect(binding.callable)
		timeline.edit_requested.connect(_on_timeline_edit_requested)


func _on_timeline_rename_requested(item: Resource, display_name: String) -> void:
	if _clip == null or display_name.is_empty(): return
	if item is Track and _clip.tracks.has(item):
		_edit_properties(item, {"display_name": display_name}, "重命名轨道")
	elif item is Interval and _clip.intervals.has(item):
		_edit_properties(item, {"display_name": display_name}, "重命名区间")


func _on_timeline_edit_requested(item: Resource, changes: Dictionary) -> void:
	if not timeline._contains_item(item): return
	if item is Interval and not _can_move_interval(_clip, item, changes): return
	var title := "移动动作帧事件"
	if item is Interval:
		title = "调整区间长度" if changes.size() == 1 and not changes.has("track") else "移动动作区间"
	_edit_properties(item, changes, title)


func _select_timeline_item(item: Resource) -> void:
	if _clip == null or not timeline._contains_item(item): return
	_clear_transition_selection()
	graph.clear_connection_selection(false)
	_selected_item = item
	_selected_track = null
	_inspect_in_timeline(item)


func _select_timeline_track(index: int) -> void:
	if _clip == null or index < 0 or index >= _clip.track_count(): return
	_clear_transition_selection()
	graph.clear_connection_selection(false)
	if index >= _clip.tracks.size() or _clip.tracks[index] == null:
		_edit_properties(_clip, {"tracks": _clip.materialized_tracks()}, "补齐轨道配置")
	_selected_track = _clip.tracks[index]
	_selected_item = null
	_inspect_in_timeline(_selected_track)


func _on_timeline_empty_clicked() -> void:
	_selected_item = null
	_selected_track = null
	_close_config_drawer(true)


func _sync_timeline_selection() -> void:
	if _selected_item != null and timeline._contains_item(_selected_item):
		timeline.select_item(_selected_item, false)
	elif _selected_track != null and _clip != null and _clip.tracks.has(_selected_track):
		timeline.select_track(_clip.tracks.find(_selected_track), false)
	else:
		var removed := _selected_item != null or _selected_track != null
		_selected_item = null
		_selected_track = null
		timeline.clear_selection()
		if removed: _close_config_drawer(true)


func _on_transition_list_selected(index: int) -> void:
	if index >= 0 and index < definition.transitions.size():
		_select_transition(definition.transitions[index])


func _on_transition_list_activated(index: int) -> void:
	if index >= 0 and index < definition.transitions.size():
		var edge := definition.transitions[index]
		if edge != null:
			_select_transition(edge)
			open_condition_window(edge)


func _on_connection_open_requested(transition_id: StringName) -> void:
	if definition == null or transition_id.is_empty(): return
	for edge in definition.transitions:
		if edge != null and edge.id == transition_id:
			_select_transition(edge)
			open_condition_window(edge)
			return


func _sync_transition_dialog_actions() -> void:
	var has_edge := _selected_transition != null and definition != null and definition.transitions.has(_selected_transition)
	if is_instance_valid(_transition_edit_button):
		_transition_edit_button.disabled = not has_edge
	if is_instance_valid(_transition_focus_button):
		_transition_focus_button.disabled = not has_edge
	if is_instance_valid(_transition_delete_button):
		_transition_delete_button.disabled = not has_edge


func _select_transition(edge: Edge) -> void:
	if edge == null or not definition.transitions.has(edge): return
	if is_instance_valid(blueprint_page): blueprint_page.hide()
	if is_instance_valid(_graph_page): _graph_page.show()
	if is_instance_valid(blackboard_panel): blackboard_panel.show()
	_selected_transition = edge
	_highlight_transition(edge)
	_sync_transition_dialog_actions()
	_status.text = "已选中转换：" + _transition_label(edge)
	_inspect(edge)
	if is_condition_window_open():
		_condition_edge = edge
		if is_instance_valid(_condition_panel):
			if _condition_definition != definition:
				_condition_definition = definition
				_condition_panel.set_definition(definition)
			if _condition_panel.get_transition() != edge:
				_condition_panel.set_transition(edge)
			else:
				_condition_panel.refresh(false)
		_update_condition_window_title()


func _highlight_transition(edge: Edge) -> void:
	var source := _node_name(edge.source)
	var target := _node_name(edge.target)
	graph.select_connection({"edge": edge, "from_node": source, "from_port": 0, "to_node": target, "to_port": 0})
	var index := definition.transitions.find(edge)
	if index >= 0: _edges.select(index)


func _on_pending_connection_canceled() -> void:
	if is_instance_valid(_status):
		_status.text = "已取消创建转换。"


func _clear_transition_selection() -> void:
	_selected_transition = null
	_sync_transition_dialog_actions()
	if is_instance_valid(_edges): _edges.deselect_all()
	if is_instance_valid(_status): _status.text = "点击连线配置跳转条件；选中后可用 Delete 或右键删除转换。"


func _matching_transitions(connections: Array) -> Array[Edge]:
	var result: Array[Edge] = []
	for connection in connections:
		var direct: Edge = connection.get("edge") as Edge
		if direct != null and definition.transitions.has(direct):
			if not result.has(direct): result.append(direct)
			continue
		for edge in definition.transitions:
			if edge == null or result.has(edge): continue
			if edge.source == _node_ids.get(connection.get("from_node", &""), &"") and edge.target == _node_ids.get(connection.get("to_node", &""), &""):
				result.append(edge)
	return result


func _on_connections_picked(connections: Array, position: Vector2, context_menu: bool) -> void:
	var candidates := _matching_transitions(connections)
	if candidates.is_empty(): return
	if candidates.size() == 1:
		_select_transition(candidates[0])
		if not context_menu: return
	_transition_menu.clear()
	_menu_actions.clear()
	for edge in candidates:
		var label := _transition_label(edge)
		if context_menu:
			_add_transition_menu_item("编辑跳转条件：" + label, edge, false, true)
			_add_transition_menu_item("删除转换：" + label, edge, true, false)
		else:
			_add_transition_menu_item("选择转换：" + label, edge, false, false)
	_transition_menu.position = Vector2i(graph.get_screen_transform() * position)
	_transition_menu.popup()


func _add_transition_menu_item(label: String, edge: Edge, remove: bool, open_conditions: bool = false) -> void:
	var id := _menu_actions.size()
	_menu_actions[id] = {"edge": edge, "remove": remove, "open_conditions": open_conditions}
	_transition_menu.add_item(label, id)


func _on_transition_menu_action(id: int) -> void:
	if not _menu_actions.has(id): return
	var action: Dictionary = _menu_actions[id]
	if not definition.transitions.has(action.edge): return
	_select_transition(action.edge)
	if action.remove:
		_delete_selected_transition()
	elif action.get("open_conditions", false):
		graph.connection_open_requested.emit(action.edge.id)


func _state_title(state: State) -> String:
	if state == null: return "无效状态"
	return state.display_name if not state.display_name.is_empty() else "未命名状态"


func _state_caption(state_id: StringName) -> String:
	if state_id.is_empty(): return "AnyState"
	var state := definition.find_state(state_id) if definition != null else null
	return _state_title(state) if state != null else "已失效状态"


func _transition_label(edge: Edge) -> String:
	var source_name := _state_caption(edge.source)
	var target_name := _state_caption(edge.target)
	if edge.rules != null:
		return "%s → %s · %s" % [source_name, target_name, _transition_rule_summary(edge.rules)]
	var trigger := "持续检查"
	if edge.trigger == Edge.Trigger.EVENT: trigger = "事件 " + edge.event_name
	elif edge.trigger == Edge.Trigger.ACTION_COMPLETED: trigger = "动作完成"
	return "%s → %s · %s%s" % [source_name, target_name, trigger, " · 有条件" if edge.condition != null else ""]


func _transition_rule_summary(rules: Edge.Rules) -> String:
	if rules.conditions.is_empty(): return "无跳转条件"
	if rules.conditions.size() > 1:
		var mode := "全部满足" if rules.mode == Edge.Rules.Mode.ALL else "任一满足"
		return "%d 项条件 · %s" % [rules.conditions.size(), mode]
	var single := rules.conditions[0]
	var prefix := "!" if single != null and bool(single.get("negated")) else ""
	var condition := single as Edge.TransitionCondition
	if condition == null: return prefix + "1 项条件"
	match condition.kind:
		Edge.TransitionCondition.Kind.ACTION_COMPLETED: return prefix + "动作完成时"
		Edge.TransitionCondition.Kind.EVENT: return prefix + "事件 " + condition.event_name
		Edge.TransitionCondition.Kind.CONTINUOUS: return prefix + "持续检查"
		Edge.TransitionCondition.Kind.SYSTEM_STATE: return prefix + "系统状态生效时"
		Edge.TransitionCondition.Kind.ACTION_PHASE:
			var phase_names := condition.selected_phase_names()
			return prefix + ("动作阶段 · " + " / ".join(phase_names) if not phase_names.is_empty() else "动作阶段生效时")
		Edge.TransitionCondition.Kind.ACTION_TAG:
			if condition.required_tag.is_empty():
				return prefix + "存在TAG时"
			var tag_label := TagBridge.tag_name(condition.required_tag)
			return prefix + "存在TAG · " + (tag_label if not tag_label.is_empty() else "失效TAG")
		Edge.TransitionCondition.Kind.INPUT_PRESSED:
			return prefix + ("按键按下 " + InputMapping.get_action_display_name(condition.input_action) if not condition.input_action.is_empty() else "检测按键按下")
		Edge.TransitionCondition.Kind.ON_GROUND: return prefix + "当前处于地面"
		Edge.TransitionCondition.Kind.GROUND_DISTANCE:
			var ops := ["==", "!=", "<", "<=", ">", ">="]
			var op_idx := int(condition.ground_distance_operator)
			var op_str: String = ops[op_idx] if op_idx >= 0 and op_idx < ops.size() else ">="
			var val_str := str(int(roundf(condition.ground_distance))) if is_finite(condition.ground_distance) and is_equal_approx(condition.ground_distance, roundf(condition.ground_distance)) else str(snappedf(condition.ground_distance, 0.001))
			return prefix + "距离地面高度 %s %s 米" % [op_str, val_str]
		Edge.TransitionCondition.Kind.PLAYBACK_DURATION:
			var ops := ["==", "!=", "<", "<=", ">", ">="]
			var op_idx := int(condition.playback_duration_operator)
			var op_str: String = ops[op_idx] if op_idx >= 0 and op_idx < ops.size() else ">"
			var val_str := str(int(roundf(condition.playback_duration))) if is_finite(condition.playback_duration) and is_equal_approx(condition.playback_duration, roundf(condition.playback_duration)) else str(snappedf(condition.playback_duration, 0.001))
			if condition.playback_duration_mode == Edge.TransitionCondition.PlaybackDurationMode.PERCENTAGE:
				return prefix + "动画播放时长 %s %s (%d%%)" % [op_str, val_str, roundi(condition.playback_duration * 100.0)]
			return prefix + "动画播放时长 %s %s 秒" % [op_str, val_str]
	return prefix + "1 项条件"


func _transitions_without(selected: Edge) -> Array[Edge]:
	var remaining: Array[Edge] = []
	for edge in definition.transitions:
		if edge != selected: remaining.append(edge)
	return remaining


func _delete_selected_transition() -> void:
	if _selected_transition == null or not definition.transitions.has(_selected_transition): return
	_edit_properties(definition, {"transitions": _transitions_without(_selected_transition)}, "删除状态转换")
	_clear_transition_selection()
	graph.clear_connection_selection(false)
	_close_config_drawer(false)


func _unhandled_key_input(event: InputEvent) -> void:
	if is_visible_in_tree() and event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE and not event.ctrl_pressed and not event.meta_pressed and not event.alt_pressed:
			if is_instance_valid(config_drawer) and config_drawer.handle_escape():
				get_viewport().set_input_as_handled()
				return
		if event.ctrl_pressed or event.meta_pressed:
			if event.keycode == KEY_S:
				save_document()
				get_viewport().set_input_as_handled()
				return
			if event.shift_pressed and event.keycode == KEY_K:
				if _editing_standalone: blueprint_page.validate_graph()
				else: validate_document()
				get_viewport().set_input_as_handled()
				return
	if not is_visible_in_tree() or not is_instance_valid(_edges) or not _edges.has_focus(): return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_DELETE and _selected_transition != null:
		get_viewport().set_input_as_handled()
		_delete_selected_transition()


func _node_name(id: StringName) -> StringName:
	for name in _node_ids:
		if _node_ids[name] == id: return name
	return &""


func _on_graph_node_selected(state: State) -> void:
	if _rebuilding_graph: return
	if is_instance_valid(graph) and graph.get_selected_node_names().size() > 1:
		_clear_transition_selection()
		graph.clear_connection_selection(false)
		_selected_state = null
		_close_config_drawer(false)
		return
	_select_state(state)


func _on_graph_node_deselected(_state: State) -> void:
	if _rebuilding_graph: return
	call_deferred("_sync_graph_deselection")


func _sync_graph_deselection() -> void:
	if _rebuilding_graph or not is_instance_valid(graph): return
	if graph.get_selected_node_names().is_empty() and _selected_transition == null:
		_selected_state = null
		_close_config_drawer(false)


func _on_state_clicked(node_name: StringName) -> void:
	if not _node_ids.has(node_name) or definition == null: return
	var state := definition.find_state(_node_ids[node_name])
	if state != null:
		_select_state(state)


func _on_graph_empty_clicked() -> void:
	_selected_state = null
	_clear_transition_selection()
	if is_instance_valid(graph):
		for child in graph.get_children():
			if child is GraphNode:
				child.selected = false
	_close_config_drawer(false)


func _select_state(state: State) -> void:
	_clear_transition_selection()
	graph.clear_connection_selection(false)
	_selected_state = state
	# Selecting graph nodes must not retarget an already-open timeline.
	if (_action_state != null and is_action_window_open()) or (_blend_state != null and is_blend_window_open()):
		_inspect(state, null, true)
		return
	_action_state = null
	_clip = state.action if state.is_concrete() else null
	_selected_item = null
	_selected_track = null
	timeline.clear_selection()
	timeline.set_clip(_clip)
	if is_instance_valid(_action_page) and _action_page.visible:
		_action_page.set_entity_profile(entity_profile, _clip)
		_set_action_preview()
	_inspect(state, null, true)


func get_config_drawer(resource: Resource = null) -> Control:
	if is_instance_valid(_action_page) and is_action_window_open():
		if _inspect_prefers_timeline:
			return _action_page.get_config_drawer()
		if resource != null and (resource is Clip or resource is Track or resource is Interval or resource is FrameEvent \
				or (_clip != null and _contains_resource(_clip, resource, {}))):
			return _action_page.get_config_drawer()
	return config_drawer


func close_config_drawer(prefer_timeline: bool = false) -> void:
	_close_config_drawer(prefer_timeline)


func _close_config_drawer(prefer_timeline: bool = false) -> void:
	if prefer_timeline:
		if is_instance_valid(_action_page):
			var drawer: Control = _action_page.get_config_drawer()
			if is_instance_valid(drawer) and drawer.is_open():
				drawer.close_drawer(true)
		return
	if is_instance_valid(config_drawer) and config_drawer.is_open():
		config_drawer.close_drawer(true)


func _inspect_in_timeline(resource: Resource, context: Resource = null, reveal: bool = true) -> void:
	var prev := _inspect_prefers_timeline
	_inspect_prefers_timeline = true
	_inspect(resource, context, reveal)
	_inspect_prefers_timeline = prev


func _inspect(resource: Resource, context: Resource = null, reveal: bool = true) -> void:
	if resource == null: return
	if is_instance_valid(document_host):
		document_host.inspect_resource(self, resource, context, reveal)
		return
	if not reveal:
		return
	var target_drawer := get_config_drawer(resource)
	if is_instance_valid(target_drawer):
		_inspect_in_local_drawer(target_drawer, resource, context)
		return
	if Engine.is_editor_hint():
		_inspecting_internal = true
		EditorInterface.edit_resource(resource)
		_inspecting_internal = false


func _ensure_standalone_property_panel() -> Control:
	if not is_instance_valid(_standalone_property_parking):
		_standalone_property_parking = Control.new()
		_standalone_property_parking.name = "StandalonePropertyParking"
		_standalone_property_parking.hide()
		add_child(_standalone_property_parking)
	if not is_instance_valid(_standalone_property_panel):
		_standalone_property_panel = PropertyPanel.new()
		_standalone_property_panel.set_drawer_mode(true)
		_standalone_property_panel.save_requested.connect(func(_owner: Control) -> void: save_document())
		_standalone_property_panel.inspection_requested.connect(func(_owner: Control, res: Resource, ctx: Resource) -> void:
			_inspect(res, ctx, true))
		_standalone_property_panel.header_changed.connect(func(title: String, subtitle: String, accent: Color) -> void:
			for d in [config_drawer, _action_page.get_config_drawer() if is_instance_valid(_action_page) else null]:
				if is_instance_valid(d) and d.get_content() == _standalone_property_panel:
					d.set_header(title, subtitle, accent))
		_standalone_property_parking.add_child(_standalone_property_panel)
	return _standalone_property_panel


func _inspect_in_local_drawer(target_drawer: Control, resource: Resource, context: Resource = null) -> void:
	var panel := _ensure_standalone_property_panel()
	for d in [config_drawer, _action_page.get_config_drawer() if is_instance_valid(_action_page) else null]:
		if is_instance_valid(d) and d != target_drawer and d.get_content() == panel:
			d.close_drawer(false)
	if not target_drawer.content_detached.is_connected(_on_local_drawer_content_detached):
		target_drawer.content_detached.connect(_on_local_drawer_content_detached)
	panel.set_drawer_mode(true)
	panel.inspect_resource(self, resource, context, false)
	target_drawer.open_content(panel.drawer_title(), panel.drawer_subtitle(), panel, panel.drawer_accent_color(), true)


func _on_local_drawer_content_detached(content: Control) -> void:
	if content == _standalone_property_panel and is_instance_valid(_standalone_property_panel):
		park_transition_viewer()
		_standalone_property_panel.hide()
		if is_instance_valid(_standalone_property_parking) and _standalone_property_panel.get_parent() != _standalone_property_parking:
			if _standalone_property_panel.get_parent() != null:
				_standalone_property_panel.reparent(_standalone_property_parking, false)
			else:
				_standalone_property_parking.add_child(_standalone_property_panel)


func _inspect_selected_state() -> void:
	_inspect_in_timeline(_action_state if _action_state != null else _selected_state, null, true)


func _inspect_selected_action() -> void:
	_inspect_in_timeline(_clip, null, true)


func inspector_edited(_property: StringName) -> void:
	var object := EditorInterface.get_inspector().get_edited_object()
	if object is Resource and _owns_resource(object): _changed()


func _owns_resource(object: Resource) -> bool:
	return _contains_resource(document_root(), object, {}) or (_standalone_graph != null and _contains_resource(_standalone_graph, object, {}))


func _contains_resource(value: Variant, target: Resource, visited: Dictionary) -> bool:
	if value is Resource:
		if value == target: return true
		# Scene/script assets are references in the document, not editable
		# subresource trees. In particular, never scan an FBX's _bundled data.
		if value is PackedScene or value is Script: return false
		if visited.has(value.get_instance_id()): return false
		visited[value.get_instance_id()] = true
		for property in value.get_property_list():
			if (property.usage & PROPERTY_USAGE_STORAGE) != 0 and property.name != &"script":
				if _contains_resource(value.get(property.name), target, visited): return true
	elif value is Array:
		for item in value:
			if _contains_resource(item, target, visited): return true
	elif value is Dictionary:
		for item in value.values():
			if _contains_resource(item, target, visited): return true
	return false


func _edit_properties(object: Object, changes: Dictionary, title: String, context: Resource = null) -> void:
	_edit_batch([{"object": object, "changes": changes}], title, context)


func edit_node_configuration(resource: Resource, changes: Dictionary, title: String, context: Resource = null) -> void:
	if resource is Interval:
		for state in definition.states:
			if state != null and state.action != null and state.action.intervals.has(resource):
				if not _can_move_interval(state.action, resource, changes): return
				break
	var edits: Array = [{"object": resource, "changes": changes}]
	if resource is State and changes.has("alias_mode") and changes.alias_mode != State.AliasMode.SINGLE:
		var remaining: Array[Edge] = []
		for edge in definition.transitions:
			if edge == null or edge.target != resource.id: remaining.append(edge)
		if remaining.size() != definition.transitions.size():
			edits.append({"object": definition, "changes": {"transitions": remaining}})
		if definition.initial_state == resource.id:
			var entry := definition.resolve_state(resource.id)
			edits.append({"object": definition, "changes": {"initial_state": entry}})
	_edit_batch(edits, title, context)


func _edit_batch(edits: Array, title: String, context: Resource = null) -> void:
	var previous: Array[Dictionary] = []
	for edit in edits:
		var values := {}
		for key in edit.changes: values[key] = edit.object.get(key)
		previous.append({"object": edit.object, "changes": values})
	if history_provider.is_valid():
		var history: UndoRedo = history_provider.call(edits[0].object)
		history.create_action(title, UndoRedo.MERGE_DISABLE)
		history.add_do_method(_apply_batch.bind(edits))
		history.add_undo_method(_apply_batch.bind(previous))
		history.commit_action()
		if context == null: context = _standalone_graph if _editing_standalone and not _standalone_owned else document_root()
		document_edit_committed.emit(edits[0].object, context)
		return
	# Keep every operation on this editor's history, including nested resources.
	undo_manager.create_action(title, UndoRedo.MERGE_DISABLE, self)
	undo_manager.add_do_method(self, "_apply_batch", edits)
	undo_manager.add_undo_method(self, "_apply_batch", previous)
	undo_manager.commit_action()


func _apply_batch(edits: Array) -> void:
	for edit in edits:
		for key in edit.changes: edit.object.set(key, edit.changes[key])
		if edit.object is Interval and edit.changes.has("behavior"):
			edit.object.notify_property_list_changed()
	_changed()


func _changed() -> void:
	if _editing_standalone and not _standalone_owned:
		_standalone_dirty = bool(dirty_provider.call()) if dirty_provider.is_valid() else Signature.signature(_standalone_graph) != _standalone_saved
		call_deferred("refresh_standalone")
		document_changed.emit()
		return
	if _saved_signature.is_empty() and ResourceLoader.exists(document_file()):
		_saved_signature = Signature.signature(ResourceLoader.load(document_file(), "", ResourceLoader.CACHE_MODE_IGNORE))
	dirty = bool(dirty_provider.call()) if dirty_provider.is_valid() else Signature.signature(document_root()) != _saved_signature
	definition.emit_changed()
	if not is_instance_valid(document_host) or document_host._syncing:
		call_deferred("refresh")
	document_changed.emit()


func add_state() -> void:
	_add_node(State.Kind.STATE, "新状态", "state")


func add_blend_state() -> void:
	_add_node(State.Kind.BLEND_2D, "新 2D 动画混合状态", "blend")


func add_alias() -> void:
	_add_node(State.Kind.ALIAS, "新状态别名", "alias")


func add_conduit() -> void:
	_add_node(State.Kind.CONDUIT, "新导管", "conduit")


func _add_node(kind: int, title: String, prefix: String) -> void:
	var state := State.new()
	state.kind = kind
	if kind == State.Kind.BLEND_2D:
		state.blend_space = BlendSpace.new()
		state.action = Clip.new()
		state.action.id = StringName("action_" + Resource.generate_scene_unique_id())
		state.action.display_name = title
		state.action.looping = true
	state.id = StringName(prefix + "_" + Resource.generate_scene_unique_id())
	state.display_name = title
	state.editor_position = Vector2(100 + definition.states.size() * 60, 120)
	if _new_position.is_finite():
		state.editor_position = _new_position
		_new_position = Vector2.INF
	var states := definition.states.duplicate()
	states.append(state)
	var changes := {"states": states}
	if definition.initial_state.is_empty() and state.is_concrete(): changes.initial_state = state.id
	_edit_properties(definition, changes, "新增" + title.trim_prefix("新"))
	_select_state(state)


func _set_entry() -> void:
	if _selected_state == null: return
	if definition.resolve_state(_selected_state.id).is_empty():
		_status.text = "入口必须是真实状态或已选择状态的 Single 别名。"
		return
	_edit_properties(definition, {"initial_state": _selected_state.id}, "设置 FSM 入口")


func _edit_action() -> void:
	if _selected_state != null and _selected_state.kind == State.Kind.BLEND_2D:
		_open_blend_space(_selected_state)
		return
	_open_action_timeline()


func _open_action_timeline() -> void:
	ensure_timeline_interaction()
	if _selected_state == null: return
	if not _selected_state.is_concrete():
		_inspect(_selected_state, null, true)
		_status.text = "别名引用已有状态动作；导管仅聚合条件，不持有动作。请在左上角配置抽屉配置。"
		return
	if _action_state == _selected_state and _clip != null and _clip == _selected_state.action:
		_show_action_page()
		return
	_action_state = _selected_state
	_selected_item = null
	_selected_track = null
	timeline.clear_selection()
	if _selected_state.action == null:
		var clip := Clip.new()
		clip.id = StringName("action_" + Resource.generate_scene_unique_id())
		clip.display_name = _selected_state.display_name
		_edit_properties(_selected_state, {"action": clip}, "创建状态动作")
	_clip = _selected_state.action
	timeline.set_clip(_clip)
	_action_page.set_entity_profile(entity_profile, _clip)
	_set_action_preview()
	_show_action_page()
	_close_config_drawer(true)


func _sync_action_timing(fps: float) -> void:
	if _clip == null or preview.clip != _clip: return
	var edits := ActionTiming.sync_edits(_clip, preview.bound_animation_seconds(), fps)
	if edits.is_empty(): return
	var proposed := Clip.new()
	for edit in edits:
		if not edit.object is Interval: continue
		var interval := edit.object.duplicate() as Interval
		interval.start_frame = edit.changes.start_frame
		interval.end_frame = edit.changes.end_frame
		proposed.intervals.append(interval)
	if not proposed.validate_interval_overlaps().is_empty():
		_status.text = "同步后同一轨道的区间会重叠，请提高目标帧率或调整区间。"
		return
	_edit_batch(edits, "按动画时长同步动作时间轴")
	_clip.notify_property_list_changed()


func _connect_states(from: StringName, _from_port: int, to: StringName, _to_port: int) -> void:
	if not _node_ids.has(from) or not _node_ids.has(to): return
	var source := definition.find_state(_node_ids[from])
	var target := definition.find_state(_node_ids[to])
	if source == null or target == null: return
	if not target.accepts_incoming():
		_status.text = "Normal / AnyState 别名仅允许转出；请连接真实状态或 Single 别名。"
		return
	var edge := Edge.new()
	edge.id = StringName("transition_" + Resource.generate_scene_unique_id())
	edge.source = _node_ids[from]
	edge.target = _node_ids[to]
	edge.rules = Edge.Rules.new()
	edge.rules.conditions.append(Edge.TransitionCondition.new())
	var edges := definition.transitions.duplicate()
	edges.append(edge)
	_edit_properties(definition, {"transitions": edges}, "连接状态")
	_select_transition.call_deferred(edge)


func _disconnect_states(from: StringName, _from_port: int, to: StringName, _to_port: int) -> void:
	# Legacy disconnect gestures must never remove an entire parallel edge group.
	var candidates := _matching_transitions([{"from_node": from, "to_node": to}])
	if candidates.size() == 1:
		_select_transition(candidates[0])
		_delete_selected_transition()


func _delete_states(names: Array[StringName]) -> void:
	var ids: Array[StringName] = []
	for name in names:
		if _node_ids.has(name): ids.append(_node_ids[name])
	if ids.is_empty(): return
	var states: Array[State] = []
	var edges: Array[Edge] = []
	for state in definition.states:
		if state.id not in ids: states.append(state)
	for edge in definition.transitions:
		if edge.source not in ids and edge.target not in ids: edges.append(edge)
	var entry := definition.initial_state
	var entry_node := definition.find_state(entry)
	var entry_reference_deleted := entry_node != null and entry_node.kind == State.Kind.ALIAS and entry_node.alias_states.any(func(member: StringName) -> bool: return member in ids)
	if entry in ids or entry_reference_deleted:
		entry = &""
		for state in states:
			if state.is_concrete():
				entry = state.id
				break
	var edits: Array = [{"object": definition, "changes": {"states": states, "transitions": edges, "initial_state": entry}}]
	for state in states:
		if state.kind != State.Kind.ALIAS: continue
		var members: Array[StringName] = []
		for member in state.alias_states:
			if member not in ids: members.append(member)
		if members != state.alias_states:
			edits.append({"object": state, "changes": {"alias_states": members}})
	_edit_batch(edits, "删除图块及引用")
	if _selected_state != null and _selected_state.id in ids:
		_selected_state = null
		_close_config_drawer(false)
	elif _selected_transition != null and not definition.transitions.has(_selected_transition):
		_clear_transition_selection()
		_close_config_drawer(false)


func _add_event() -> void:
	if _clip == null: return
	var row: int = timeline.active_track()
	if row < _clip.tracks.size() and _clip.tracks[row] != null and _clip.tracks[row].kind != Track.Kind.BEHAVIOR:
		_status.text = "帧事件只能放在行为轨道上。"
		return
	var item := FrameEvent.new()
	item.id = StringName("event_" + Resource.generate_scene_unique_id())
	item.frame = roundi(timeline.playhead)
	item.track = timeline.active_track()
	item.behavior = Send.new()
	item.behavior.event_name = &"action_event"
	var events := _clip.events.duplicate()
	events.append(item)
	var tracks := _clip.materialized_tracks()
	if tracks.is_empty(): tracks.append(Track.new())
	_edit_properties(_clip, {"events": events, "tracks": tracks}, "新增动作帧事件")
	timeline.select_item(item)
	timeline.grab_focus()


func _add_interval(row: int = -1, frame: int = -1) -> void:
	if _clip == null or _clip.total_frames < 1: return
	if row < 0: row = timeline.active_track()
	if frame < 0: frame = roundi(timeline.playhead)
	var tracks := _clip.materialized_tracks()
	if tracks.is_empty(): tracks.append(Track.new())
	if row >= tracks.size(): return
	if tracks[row].kind == Track.Kind.BLUEPRINT:
		_choose_blueprint_interval(row, frame)
		return
	if tracks[row].kind == Track.Kind.TAG:
		_add_tag_interval(row, frame)
		return
	var bounds := _new_interval_bounds(row, frame)
	if bounds.x < 0: return
	var item := Interval.new()
	item.id = StringName("interval_" + Resource.generate_scene_unique_id())
	item.start_frame = bounds.x
	item.end_frame = bounds.y
	item.track = row
	item.behavior = SystemState.new() if tracks[row].kind == Track.Kind.STATE else Movement.new()
	_insert_interval(item, tracks, "新增状态区间" if tracks[row].kind == Track.Kind.STATE else "新增行为区间")


func _add_tag_interval(row: int, frame: int) -> void:
	if not TagBridge.is_available():
		_status.text = "请安装并启用 ProjectX Tags 插件后新增 Tag 区间。"
		return
	if _clip == null or _clip.total_frames < 1 or row < 0 or row >= _clip.tracks.size() or _clip.tracks[row].kind != Track.Kind.TAG: return
	var bounds := _new_interval_bounds(row, frame)
	if bounds.x < 0: return
	var item := Interval.new()
	item.id = StringName("tag_interval_" + Resource.generate_scene_unique_id())
	item.start_frame = bounds.x
	item.end_frame = bounds.y
	item.track = row
	item.behavior = Tag.new()
	item.behavior.managed = true
	_insert_interval(item, _clip.materialized_tracks(), "新增 Tag 区间")


func refresh_tag_catalog() -> void:
	if is_instance_valid(timeline): timeline.queue_redraw()
	if is_instance_valid(graph) and graph.has_method("refresh_cards"): graph.refresh_cards()
	if is_instance_valid(_condition_panel): _condition_panel.refresh_tags()
	if definition != null:
		definition.emit_changed()
		if is_instance_valid(_edges) and _edges.item_count == definition.transitions.size():
			for index in range(definition.transitions.size()):
				_edges.set_item_text(index, _transition_label(definition.transitions[index]))
	if Engine.is_editor_hint():
		var inspected := EditorInterface.get_inspector().get_edited_object()
		if inspected is Tag or inspected is Track or inspected is Interval: inspected.notify_property_list_changed()
		if is_instance_valid(document_host) and is_instance_valid(document_host.property_panel) and document_host.property_panel.owner_editor == self:
			var local: Resource = document_host.property_panel.get_edited_resource()
			if local is Tag or local is Track or local is Interval: local.notify_property_list_changed()


func refresh_input_map() -> void:
	if is_instance_valid(graph) and graph.has_method("refresh_cards"): graph.refresh_cards()
	if is_instance_valid(_condition_panel): _condition_panel.refresh_input_map()
	if definition != null:
		definition.emit_changed()
		if is_instance_valid(_edges) and _edges.item_count == definition.transitions.size():
			for index in range(definition.transitions.size()):
				var edge := definition.transitions[index]
				_edges.set_item_text(index, _transition_label(edge) if edge != null else "无效转换")
	if Engine.is_editor_hint():
		var inspected := EditorInterface.get_inspector().get_edited_object()
		if inspected is Edge.TransitionCondition or inspected is Edge: inspected.notify_property_list_changed()
		if is_instance_valid(document_host) and is_instance_valid(document_host.property_panel) and document_host.property_panel.owner_editor == self:
			var local: Resource = document_host.property_panel.get_edited_resource()
			if local is Edge.TransitionCondition or local is Edge: local.notify_property_list_changed()


func _new_interval_bounds(row: int, frame: int) -> Vector2i:
	var start := clampi(frame, 0, _clip.total_frames - 1)
	if not _can_place_interval(_clip, row, start, start + 1): return Vector2i(-1, -1)
	var end := mini(start + 5, _clip.total_frames)
	for item in _clip.intervals:
		if item != null and item.track == row and item.start_frame > start:
			end = mini(end, item.start_frame)
	return Vector2i(start, end)


func _can_place_interval(clip: Clip, row: int, start: int, end: int, ignored: Interval = null) -> bool:
	if start < 0 or start >= end or end > clip.total_frames:
		_status.text = "区间必须位于动作帧范围内，且至少保留 1 帧。"
		return false
	var conflict: Resource = clip.interval_conflict(row, start, end, ignored)
	if conflict != null:
		_status.text = "区间与同轨的「%s」重叠。" % timeline._interval_name(conflict)
		return false
	return true


func _can_move_interval(clip: Clip, item: Interval, changes: Dictionary) -> bool:
	var moves_interval := changes.has("track") or changes.has("start_frame") or changes.has("end_frame")
	if not moves_interval and not changes.has("behavior"): return true
	var row: int = changes.get("track", item.track)
	var tracks := clip.materialized_tracks()
	if row < 0 or row >= tracks.size():
		_status.text = "请选择已有轨道。"
		return false
	var behavior: Resource = changes.get("behavior", item.behavior)
	if tracks[row].kind != TagBridge.behavior_kind(behavior):
		_status.text = "区间类型必须与目标轨道类型一致。"
		return false
	if not moves_interval: return true
	return _can_place_interval(clip, row, changes.get("start_frame", item.start_frame), changes.get("end_frame", item.end_frame), item)


func _insert_interval(item: Interval, tracks: Array, title: String) -> void:
	var intervals := _clip.intervals.duplicate()
	intervals.append(item)
	var edits: Array = [{"object": _clip, "changes": {"intervals": intervals, "tracks": tracks}}]
	if item.behavior is BlueprintBehavior and entity_profile != null and shared_schema() == null:
		edits.append({"object": entity_profile, "changes": {"blackboard_schema": _new_blackboard()}})
	_edit_batch(edits, title)
	timeline.set_clip(_clip)
	timeline.select_item(item)
	timeline.grab_focus()


func _add_track(kind: int = Track.Kind.BEHAVIOR) -> void:
	if _clip == null: return
	if kind not in [Track.Kind.BEHAVIOR, Track.Kind.BLUEPRINT, Track.Kind.TAG, Track.Kind.STATE]: return
	if kind == Track.Kind.TAG and not TagBridge.is_available():
		_status.text = "请安装并启用 ProjectX Tags 插件后新增 Tag 轨道。"
		return
	var tracks := _clip.materialized_tracks()
	var track := Track.new()
	track.kind = kind
	tracks.append(track)
	_edit_properties(_clip, {"tracks": tracks}, "新增动作轨道")
	timeline.select_track(tracks.size() - 1)
	timeline.grab_focus()


func _toggle_track_enabled(row: int, enabled: bool) -> void:
	if _clip == null or row < 0 or row >= _clip.track_count(): return
	var title := "启用动作轨道" if enabled else "禁用动作轨道"
	if row >= _clip.tracks.size() or _clip.tracks[row] == null:
		var tracks := _clip.materialized_tracks()
		if tracks[row].enabled == enabled: return
		tracks[row].enabled = enabled
		_edit_properties(_clip, {"tracks": tracks}, title)
		return
	if _clip.tracks[row].enabled == enabled: return
	_edit_properties(_clip.tracks[row], {"enabled": enabled}, title)


func _reorder_track(from_row: int, to_row: int) -> void:
	if _clip == null or from_row == to_row: return
	var tracks := _clip.materialized_tracks()
	if from_row < 0 or to_row < 0 or from_row >= tracks.size() or to_row >= tracks.size(): return
	var track: Track = tracks[from_row]
	tracks.remove_at(from_row)
	tracks.insert(to_row, track)
	var edits: Array = [{"object": _clip, "changes": {"tracks": tracks}}]
	for item in _clip.events + _clip.intervals:
		if item == null: continue
		var row: int = item.track
		if row == from_row: row = to_row
		elif from_row < row and row <= to_row: row -= 1
		elif to_row <= row and row < from_row: row += 1
		if row != item.track: edits.append({"object": item, "changes": {"track": row}})
	_edit_batch(edits, "调整动作轨道顺序")
	timeline.select_track(to_row)


func _copy_interval(item: Interval) -> Interval:
	var copy := item.duplicate() as Interval
	if item.behavior is BlueprintBehavior:
		# Each interval owns its behavior and runtime instance, with one shared graph definition.
		copy.behavior = item.behavior.duplicate()
	elif item.behavior != null:
		copy.behavior = item.behavior.duplicate_deep(Resource.DEEP_DUPLICATE_ALL)
	return copy


func _copy_timeline_selection() -> void:
	if _clip == null: return
	if timeline.selected_item is Interval and _clip.intervals.has(timeline.selected_item):
		_timeline_clipboard = {"interval": _copy_interval(timeline.selected_item)}
		_status.text = "已复制区间。"
		return
	var row: int = timeline.selected_track
	var tracks := _clip.materialized_tracks()
	if row < 0 or row >= tracks.size(): return
	var events: Array[FrameEvent] = []
	var intervals: Array[Interval] = []
	for item in _clip.events:
		if item != null and item.track == row: events.append(item.duplicate_deep(Resource.DEEP_DUPLICATE_ALL))
	for item in _clip.intervals:
		if item != null and item.track == row: intervals.append(_copy_interval(item))
	_timeline_clipboard = {"track": tracks[row].duplicate(), "events": events, "intervals": intervals}
	_status.text = "已复制轨道和其中的内容。"


func _paste_timeline_selection(row: int, frame: int) -> void:
	if _clip == null: return
	if _timeline_clipboard.has("track"):
		_paste_track()
		return
	var source: Interval = _timeline_clipboard.get("interval")
	if source == null:
		_status.text = "请先复制轨道或区间。"
		return
	var tracks := _clip.materialized_tracks()
	var kind := TagBridge.behavior_kind(source.behavior)
	if kind == Track.Kind.TAG and not TagBridge.is_available():
		_status.text = "请启用 ProjectX Tags 插件后粘贴 Tag 区间。"
		return
	if tracks.is_empty():
		var track := Track.new()
		track.kind = kind
		tracks.append(track)
	if row < 0 or row >= tracks.size() or tracks[row].kind != kind:
		_status.text = "请选择与区间类型一致的轨道。"
		return
	var end := frame + source.end_frame - source.start_frame
	if not _can_place_interval(_clip, row, frame, end): return
	var item := _copy_interval(source)
	item.id = StringName("interval_" + Resource.generate_scene_unique_id())
	item.track = row
	item.start_frame = frame
	item.end_frame = end
	_insert_interval(item, tracks, "粘贴动作区间")


func _paste_track() -> void:
	var track: Track = _timeline_clipboard.track
	if track.kind == Track.Kind.TAG and not TagBridge.is_available():
		_status.text = "请启用 ProjectX Tags 插件后粘贴 Tag 轨道。"
		return
	var proposed := Clip.new()
	proposed.intervals = _timeline_clipboard.intervals
	if not proposed.validate_interval_overlaps().is_empty():
		_status.text = "复制的轨道中存在重叠区间，请先调整后再复制。"
		return
	var tracks := _clip.materialized_tracks()
	var row := tracks.size()
	var events := _clip.events.duplicate()
	var intervals := _clip.intervals.duplicate()
	for source in _timeline_clipboard.events:
		if source.frame < 0 or source.frame > _clip.total_frames:
			_status.text = "目标动作长度不足，无法保留复制轨道的帧事件位置。"
			return
		var event := source.duplicate_deep(Resource.DEEP_DUPLICATE_ALL) as FrameEvent
		event.id = StringName("event_" + Resource.generate_scene_unique_id())
		event.track = row
		events.append(event)
	for source in _timeline_clipboard.intervals:
		if not _can_place_interval(_clip, row, source.start_frame, source.end_frame): return
		var interval := _copy_interval(source)
		interval.id = StringName("interval_" + Resource.generate_scene_unique_id())
		interval.track = row
		intervals.append(interval)
	tracks.append(track.duplicate())
	var edits: Array = [{"object": _clip, "changes": {"tracks": tracks, "events": events, "intervals": intervals}}]
	if track.kind == Track.Kind.BLUEPRINT and not proposed.intervals.is_empty() and entity_profile != null and shared_schema() == null:
		edits.append({"object": entity_profile, "changes": {"blackboard_schema": _new_blackboard()}})
	_edit_batch(edits, "粘贴动作轨道及内容")
	timeline.set_clip(_clip)
	timeline.select_track(row)
	timeline.grab_focus()


func _delete_item() -> void:
	if _clip == null: return
	if _selected_track != null:
		_delete_track()
		return
	if _selected_item is FrameEvent and _clip.events.has(_selected_item):
		var events := _clip.events.duplicate()
		events.erase(_selected_item)
		_edit_properties(_clip, {"events": events}, "删除动作帧事件")
	elif _selected_item is Interval and _clip.intervals.has(_selected_item):
		var intervals := _clip.intervals.duplicate()
		intervals.erase(_selected_item)
		_edit_properties(_clip, {"intervals": intervals}, "删除动作区间")
	else: return
	_selected_item = null
	timeline.clear_selection()
	_close_config_drawer(true)


func _delete_track() -> void:
	var index := _clip.tracks.find(_selected_track)
	if index < 0: return
	var tracks := _clip.materialized_tracks()
	tracks.remove_at(index)
	var events: Array[FrameEvent] = []
	var intervals: Array[Interval] = []
	var edits: Array[Dictionary] = []
	for item in _clip.events:
		if item == null or item.track == index: continue
		events.append(item)
		if item.track > index: edits.append({"object": item, "changes": {"track": item.track - 1}})
	for item in _clip.intervals:
		if item == null or item.track == index: continue
		intervals.append(item)
		if item.track > index: edits.append({"object": item, "changes": {"track": item.track - 1}})
	edits.append({"object": _clip, "changes": {"tracks": tracks, "events": events, "intervals": intervals}})
	_edit_batch(edits, "删除动作轨道及内容")
	_selected_track = null
	_selected_item = null
	timeline.clear_selection()
	_close_config_drawer(true)


func validate_document() -> PackedStringArray:
	var errors := definition.validate()
	var checked_clips := {}
	for state in definition.states:
		if state == null or state.action == null or checked_clips.has(state.action): continue
		checked_clips[state.action] = true
		errors.append_array(state.action.validate_interval_overlaps())
	if entity_profile == null:
		_status.text = "结构校验通过；选择对象配置可校验共享黑板与蓝图。" if errors.is_empty() else "\n".join(errors)
		return errors
	if shared_schema() != null:
		errors.append_array(shared_schema().validate())
		errors.append_array(definition.validate_against_schema(shared_schema().fields))
	for state in definition.states:
		if state != null and state.kind == State.Kind.BLEND_2D and state.blend_space != null:
			errors.append_array(state.blend_space.validate_parameters(shared_schema().fields if shared_schema() != null else {}))
	var compiler := preload("res://addons/projectx_blueprint/compiler.gd").new()
	var registry := preload("res://addons/projectx_blueprint/registry.gd").new()
	var seen := {}
	registry.register_action(&"notify", {"message": TYPE_STRING}, func(_a: Dictionary, _b: Dictionary) -> bool: return true)
	if object_blueprint() != null:
		if shared_schema() == null: errors.append("对象蓝图需要绑定共享黑板")
		else:
			compiler.compile(object_blueprint(), shared_schema().fields, registry.snapshot())
			errors.append_array(compiler.errors)
		seen[object_blueprint().graph_id] = object_blueprint()
	for state in definition.states:
		if state == null or state.action == null: continue
		for interval in state.action.intervals:
			if interval == null or not interval.behavior is BlueprintBehavior or interval.behavior.graph == null: continue
			var graph_resource: Resource = interval.behavior.graph
			if seen.has(graph_resource.graph_id):
				var previous: Resource = seen[graph_resource.graph_id]
				if previous.nodes != graph_resource.nodes or previous.events != graph_resource.events or previous.variables != graph_resource.variables:
					errors.append("不同蓝图使用了相同标识：" + String(graph_resource.graph_id))
			seen[graph_resource.graph_id] = graph_resource
			if shared_schema() == null:
				errors.append("蓝图区间需要绑定共享黑板")
				continue
			compiler.compile(interval.behavior.graph, shared_schema().fields, registry.snapshot())
			errors.append_array(compiler.errors)
	_status.text = "校验通过" if errors.is_empty() else "\n".join(errors)
	return errors


func save_document() -> void:
	commit_condition_edits()
	if _editing_standalone and not _standalone_owned:
		save_standalone()
		return
	if document_file().is_empty() and prefab_binding != null and is_instance_valid(document_host):
		document_host.show_fsm(self)
		for key in document_host.records:
			if document_host.records[key].owner == self and document_host.records[key].kind == "fsm":
				document_host.save_record(key)
				break
	elif document_file().is_empty(): _status.text = "请先在文件系统中创建并保存 FSM 资源"
	else: _save_to(document_file())


func _save_to(path: String) -> void:
	if prefab_binding != null:
		if is_instance_valid(document_host): document_host.save_prefab_editor(self, path)
		return
	if path.contains("::") or path.get_extension().to_lower() not in ["tres", "res"]:
		_status.text = "内嵌配置必须通过拥有它的预制体场景保存。"
		return
	if is_instance_valid(_blueprint_save) and _blueprint_save.visible: return
	if not validate_document().is_empty(): return
	if not _require_action_blueprint_files(path): return
	var referenced_paths := {}
	var new_graph_files := PackedStringArray()
	for resource in _external_paths:
		if not _contains_resource(document_root(), resource, {}): continue
		var dependency_path: String = _external_paths[resource]
		if _same_file(path, dependency_path):
			_status.text = "FSM 文件路径与已引用资源冲突，请选择其他位置。"
			return
		referenced_paths[resource] = dependency_path
		if resource is BlueprintGraph and not FileAccess.file_exists(dependency_path): new_graph_files.append(dependency_path)
	var dependencies := DocumentCopy.save_dependencies(referenced_paths)
	for graph_path in new_graph_files:
		if FileAccess.file_exists(graph_path): EditorInterface.get_resource_filesystem().update_file(graph_path)
	if dependencies != OK:
		_status.text = "关联资源保存失败：" + error_string(dependencies)
		return
	var result := ResourceSaver.save(document_root(), path)
	if result != OK:
		_status.text = "保存失败：%s" % error_string(result)
		return
	ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)
	if entity_profile != null: profile_path = path
	else: document_path = path
	dirty = false
	_saved_signature = Signature.signature(document_root())
	refresh()
	_status.text = "已保存：" + path
	document_saved.emit(path)


func _action_blueprint_path(graph_resource: BlueprintGraph) -> String:
	if graph_resource == null: return ""
	var path: String = _external_paths.get(graph_resource, graph_resource.resource_path)
	return path if path.begins_with("res://") and not path.contains("::") else ""


func _same_file(first: String, second: String) -> bool:
	return first.simplify_path().nocasecmp_to(second.simplify_path()) == 0


func _require_action_blueprint_files(fsm_path: String) -> bool:
	var staged: Dictionary = _blueprint_extraction.get("paths", {}) if _blueprint_extraction.get("fsm_path") == fsm_path else {}
	for state in definition.states:
		if state == null or state.action == null: continue
		for interval in state.action.intervals:
			if interval == null or not interval.behavior is BlueprintBehavior: continue
			var graph_resource: BlueprintGraph = interval.behavior.graph
			if staged.has(graph_resource): continue
			var path := _action_blueprint_path(graph_resource)
			if path.is_empty():
				ensure_workspace()
				_blueprint_target.clear()
				_blueprint_extraction = {"graph": graph_resource, "fsm_path": fsm_path, "paths": staged}
				_status.text = "请为原有内嵌的动作蓝图「%s」选择独立文件。" % graph_resource.display_name
				_request_action_blueprint_file("另存内嵌动作蓝图", graph_resource.display_name)
				return false
			_external_paths[graph_resource] = path
	_external_paths.merge(staged)
	_blueprint_extraction.clear()
	return true



func _set_action_preview() -> void:
	var state := _action_state if _action_state != null else _selected_state
	var space: Resource = state.blend_space if state != null and state.kind == State.Kind.BLEND_2D and state.action == _clip else null
	var parameters := {}
	if space != null:
		parameters = {space.x_parameter: 0.0, space.y_parameter: 0.0}
		if _blend_state == state and is_instance_valid(_blend_page): parameters = _blend_page.preview_parameters()
	preview.set_clip(_clip, space, parameters)
	if is_instance_valid(_action_page.animation_picker): _action_page.animation_picker.visible = space == null


func _blend_tab_title() -> String:
	var doc_label := document_file().get_file() if not document_file().is_empty() else "未保存对象配置" if entity_profile != null else "未保存 FSM"
	var state_label := _state_title(_blend_state) if _blend_state != null else "混合状态"
	return "2D 动画混合 · %s · %s" % [state_label, doc_label]


func _ensure_blend_page() -> void:
	if is_instance_valid(_blend_page): return
	_blend_page = BlendEditor.new()
	_blend_page.name = "BlendSpaceEditor"
	_blend_page.timeline_requested.connect(func() -> void:
		if _blend_state == null: return
		_select_state(_blend_state)
		_selected_state = _blend_state
		_open_action_timeline())
	_blend_page.save_requested.connect(save_document)
	_blend_page.undo_requested.connect(_undo_blend)
	_blend_page.hide()
	add_child(_blend_page)


func _open_blend_space(state: State) -> void:
	if state.blend_space == null:
		_edit_properties(state, {"blend_space": BlendSpace.new()}, "创建二维动画混合空间")
	if state.action == null:
		var action := Clip.new()
		action.id = StringName("action_" + Resource.generate_scene_unique_id())
		action.display_name = state.display_name
		action.looping = true
		_edit_properties(state, {"action": action}, "创建混合状态动作")
	_blend_state = state
	_ensure_blend_page()
	_blend_page.configure(state, entity_profile, edit_node_configuration)
	_blend_page.show()
	if _uses_dock_host():
		_blend_tab_id = document_host.open_sub_editor_tab(
			self,
			"blend",
			_blend_page,
			_blend_tab_title(),
			"blend_space",
			Vector2i(840, 800),
			Vector2i(720, 560),
			{
				"tooltip": _blend_tab_title(),
				"on_activated": func() -> void:
					if is_instance_valid(_blend_page) and _blend_page.has_method("resume_preview"):
						_blend_page.resume_preview(),
				"on_deactivated": func() -> void:
					if is_instance_valid(_blend_page) and _blend_page.has_method("suspend_preview"):
						_blend_page.suspend_preview(true),
				"on_before_reparent": func() -> void:
					if is_instance_valid(_blend_page) and _blend_page.has_method("prepare_for_reparent"):
						_blend_page.prepare_for_reparent(),
				"on_after_reparent": func() -> void:
					if is_instance_valid(_blend_page) and _blend_page.has_method("after_reparent"):
						_blend_page.after_reparent(),
				"on_closed": _on_blend_tab_closed,
				"on_shortcut": _handle_blend_shortcut,
			}
		)
		_update_blend_title()
		return
	if not is_instance_valid(_blend_window):
		_blend_window = TimelineWindow.new()
		_blend_window.name = "BlendSpaceWindow"
		_blend_window.min_size = Vector2i(840, 800)
		_blend_window.close_requested.connect(_close_blend_window)
		_blend_window.window_input.connect(_on_blend_window_input)
		add_child(_blend_window)
		_blend_window.set_content(_blend_page)
		_blend_window.focus_exited.connect(func() -> void: _blend_page.preview.release_camera())
	_update_blend_title()
	_blend_window.show_workspace()


func _on_blend_tab_closed() -> void:
	_blend_tab_id = ""
	_blend_state = null
	if is_instance_valid(_blend_page):
		_blend_page.suspend()
		_blend_page.hide()
		if _blend_page.get_parent() != self:
			if _blend_page.get_parent() != null:
				_blend_page.reparent(self, false)
			else:
				add_child(_blend_page)


func _handle_blend_shortcut(event: InputEventKey) -> bool:
	if event.keycode == KEY_S:
		if is_instance_valid(_blend_page) and _blend_page.has_method("commit_pending_edits"):
			_blend_page.commit_pending_edits()
		if event.shift_pressed and is_instance_valid(document_host) and document_host.has_method("save_all"):
			document_host.save_all()
			return true
		save_document()
		return true
	if event.keycode in [KEY_Z, KEY_Y]:
		_undo_blend(event.keycode == KEY_Y or event.shift_pressed)
		return true
	if event.shift_pressed and event.keycode == KEY_K:
		validate_document()
		return true
	return false


func _update_blend_title() -> void:
	if _blend_state == null: return
	var clean_title := _blend_tab_title()
	if _uses_dock_host() and not _blend_tab_id.is_empty():
		document_host.update_sub_editor_tab(_blend_tab_id, clean_title, dirty, clean_title)
		return
	if is_instance_valid(_blend_window):
		_blend_window.set_caption(("* " if dirty else "") + clean_title)


func _close_blend_window() -> void:
	if _uses_dock_host() and not _blend_tab_id.is_empty():
		var tid := _blend_tab_id
		_blend_tab_id = ""
		document_host.close_sub_editor_tab(tid, true)
	if is_instance_valid(_blend_page):
		_blend_page.suspend()
		_blend_page.hide()
		if _uses_dock_host() and _blend_page.get_parent() != self:
			if _blend_page.get_parent() != null:
				_blend_page.reparent(self, false)
			else:
				add_child(_blend_page)
	if is_instance_valid(_blend_window): _blend_window.hide()
	_blend_state = null


func _on_blend_window_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo or not (event.ctrl_pressed or event.meta_pressed): return
	if event.keycode == KEY_S:
		save_document()
	elif event.keycode in [KEY_Z, KEY_Y]:
		var focus := _blend_window.gui_get_focus_owner()
		if focus is LineEdit or focus is TextEdit: return
		_undo_blend(event.keycode == KEY_Y or event.shift_pressed)
	else: return
	_blend_window.set_input_as_handled()


func _undo_blend(redo: bool) -> void:
	if is_instance_valid(document_host): document_host.undo_editor(self, redo)
	elif history_provider.is_valid():
		var history: UndoRedo = history_provider.call(definition)
		if redo:
			if history.has_redo(): history.redo()
		elif history.has_undo(): history.undo()


func _condition_tab_title() -> String:
	var doc_label := document_file().get_file() if not document_file().is_empty() else "未保存对象配置" if entity_profile != null else "未保存 FSM"
	if _condition_edge != null and definition != null and definition.transitions.has(_condition_edge):
		var route_label := "%s → %s" % [_state_caption(_condition_edge.source), _state_caption(_condition_edge.target)]
		return "跳转条件 · %s · %s" % [route_label, doc_label]
	return "跳转条件 · %s" % doc_label


func ensure_condition_window() -> void:
	if not is_instance_valid(_condition_panel):
		_condition_panel = ConditionPanel.new()
		_condition_panel.name = "TransitionConditionPanel"
		_condition_definition = definition
		_condition_panel.setup(_condition_panel_context())
		_condition_panel.hide()
		add_child(_condition_panel)
	if _uses_dock_host():
		return
	var previous_rect := Rect2i()
	if is_instance_valid(_condition_window) and _condition_window.get_script() != TimelineWindow:
		previous_rect = Rect2i(_condition_window.position, _condition_window.size)
		var old_window := _condition_window
		old_window.hide()
		if is_instance_valid(_condition_panel) and _condition_panel.get_parent() != self:
			_condition_panel.reparent(self)
		_condition_window = null
		old_window.queue_free()
	if not is_instance_valid(_condition_window):
		_condition_window = TimelineWindow.new()
		_condition_window.name = "ConditionConfigWindow"
		_condition_window.size = Vector2i(640, 580)
		_condition_window.min_size = Vector2i(480, 380)
		_condition_window.configure_chrome("关闭条件配置窗口", "让条件配置窗口保持在其他窗口上方")
		_condition_window.close_requested.connect(hide_condition_window)
		_condition_window.window_input.connect(_on_condition_window_input)
		_condition_window.pinned_changed.connect(set_condition_window_always_on_top)
		add_child(_condition_window)
		if previous_rect.has_area():
			_condition_window.initial_position = Window.WINDOW_INITIAL_POSITION_ABSOLUTE
			_condition_window.position = previous_rect.position
			_condition_window.size = previous_rect.size
	_condition_window.set_content(_condition_panel)
	_condition_window.set_pinned(_condition_window_pinned)


func _condition_panel_context() -> Dictionary:
	return {
		"definition": definition,
		"apply_edit": _apply_condition_edit,
		"undo_redo": _document_history(),
		"on_changed": _changed,
		"on_save": save_document,
		"on_undo": func() -> void: _undo_condition(false),
		"on_redo": func() -> void: _undo_condition(true),
		"on_validate": validate_document,
		"can_undo": _can_undo_document,
		"can_redo": _can_redo_document,
		"entity_profile_provider": animation_profile,
		"inspect_resource": _inspect,
		"on_select_transition": _select_transition_by_id,
	}


func _apply_condition_edit(resource: Resource, changes: Dictionary, title: String) -> void:
	edit_node_configuration(resource, changes, title)


func _document_history() -> Object:
	if history_provider.is_valid():
		return history_provider.call(definition)
	if undo_manager != null:
		return undo_manager.get_history_undo_redo(undo_manager.get_object_history_id(self))
	return null


func _can_undo_document() -> bool:
	if is_instance_valid(document_host) and document_host.has_method("can_undo_editor"):
		return document_host.can_undo_editor(self, false)
	var history := _document_history() as UndoRedo
	return history != null and history.has_undo()


func _can_redo_document() -> bool:
	if is_instance_valid(document_host) and document_host.has_method("can_undo_editor"):
		return document_host.can_undo_editor(self, true)
	var history := _document_history() as UndoRedo
	return history != null and history.has_redo()


func _select_transition_by_id(transition_id: StringName) -> void:
	if definition == null or transition_id.is_empty(): return
	for edge in definition.transitions:
		if edge != null and edge.id == transition_id:
			_select_transition(edge)
			return


func open_condition_window(edge: Resource = null) -> void:
	ensure_condition_window()
	var target_edge: Edge = edge as Edge
	if target_edge == null:
		target_edge = _selected_transition
	if target_edge != null and definition != null and definition.transitions.has(target_edge):
		_condition_edge = target_edge
		if _selected_transition != target_edge:
			_select_transition(target_edge)
	elif _condition_edge != null and (definition == null or not definition.transitions.has(_condition_edge)):
		_condition_edge = null
	if _condition_definition != definition:
		_condition_definition = definition
		_condition_panel.set_definition(definition)
	if _condition_panel.get_transition() != _condition_edge:
		_condition_panel.set_transition(_condition_edge)
	else:
		_condition_panel.refresh(true)
	_condition_panel.show()
	if _uses_dock_host():
		_condition_tab_id = document_host.open_sub_editor_tab(
			self,
			"condition",
			_condition_panel,
			_condition_tab_title(),
			"transition_conditions",
			Vector2i(640, 580),
			Vector2i(480, 380),
			{
				"tooltip": _condition_tab_title(),
				"on_before_reparent": func() -> void:
					if is_instance_valid(_condition_panel) and _condition_panel.has_method("prepare_for_reparent"):
						_condition_panel.prepare_for_reparent(),
				"on_after_reparent": func() -> void:
					if is_instance_valid(_condition_panel) and _condition_panel.has_method("after_reparent"):
						_condition_panel.after_reparent(),
				"on_closed": _on_condition_tab_closed,
				"on_shortcut": _handle_condition_shortcut,
			}
		)
		_update_condition_window_title()
		return
	_update_condition_window_title()
	_condition_window.show_workspace()


func _on_condition_tab_closed() -> void:
	commit_condition_edits()
	_condition_tab_id = ""
	if is_instance_valid(_condition_panel):
		_condition_panel.hide()
		if _condition_panel.get_parent() != self:
			if _condition_panel.get_parent() != null:
				_condition_panel.reparent(self, false)
			else:
				add_child(_condition_panel)


func _handle_condition_shortcut(event: InputEventKey) -> bool:
	if event.keycode == KEY_S:
		commit_condition_edits()
		if event.shift_pressed and is_instance_valid(document_host) and document_host.has_method("save_all"):
			document_host.save_all()
			return true
		save_document()
		return true
	if event.shift_pressed and event.keycode == KEY_K:
		validate_document()
		return true
	if event.keycode in [KEY_Z, KEY_Y]:
		_undo_condition(event.keycode == KEY_Y or event.shift_pressed)
		return true
	return false


func commit_condition_edits() -> void:
	if is_instance_valid(_condition_panel) and _condition_panel.has_method("commit_pending_edits"):
		_condition_panel.commit_pending_edits()


func set_condition_window_always_on_top(enabled: bool) -> void:
	_condition_window_pinned = enabled
	if _uses_dock_host():
		if not _condition_tab_id.is_empty():
			var win: Window = document_host.get_sub_editor_window(_condition_tab_id)
			if is_instance_valid(win) and win.has_method("set_pinned"):
				win.set_pinned(enabled)
		return
	if is_instance_valid(_condition_window):
		_condition_window.set_pinned(enabled)


func hide_condition_window() -> void:
	commit_condition_edits()
	if _uses_dock_host() and not _condition_tab_id.is_empty():
		var tid := _condition_tab_id
		_condition_tab_id = ""
		document_host.close_sub_editor_tab(tid, true)
		if is_instance_valid(_condition_panel):
			_condition_panel.hide()
			if _condition_panel.get_parent() != self:
				if _condition_panel.get_parent() != null:
					_condition_panel.reparent(self, false)
				else:
					add_child(_condition_panel)
		return
	if is_instance_valid(_condition_window):
		_condition_window.hide()


func close_condition_window() -> void:
	commit_condition_edits()
	if _uses_dock_host() and not _condition_tab_id.is_empty():
		var tid := _condition_tab_id
		_condition_tab_id = ""
		document_host.close_sub_editor_tab(tid, true)
	if is_instance_valid(_condition_panel):
		_condition_panel.set_transition(null)
		_condition_panel.hide()
		if _uses_dock_host() and _condition_panel.get_parent() != self:
			if _condition_panel.get_parent() != null:
				_condition_panel.reparent(self, false)
			else:
				add_child(_condition_panel)
	if is_instance_valid(_condition_window):
		_condition_window.hide()
	_condition_edge = null
	_condition_definition = null


func has_condition_window() -> bool:
	if _uses_dock_host():
		return not _condition_tab_id.is_empty() and document_host.is_sub_editor_open(_condition_tab_id)
	return is_instance_valid(_condition_window)


func refresh_condition_window(force: bool = false) -> void:
	if not is_instance_valid(_condition_panel): return
	if _condition_edge != null and (definition == null or not definition.transitions.has(_condition_edge)):
		_condition_edge = null
	if _condition_definition != definition:
		_condition_definition = definition
		_condition_panel.set_definition(definition)
	if _condition_panel.get_transition() != _condition_edge:
		_condition_panel.set_transition(_condition_edge)
	else:
		_condition_panel.refresh(force)
	_update_condition_window_title()


func _update_condition_window_title() -> void:
	var clean_title := _condition_tab_title()
	if _uses_dock_host() and not _condition_tab_id.is_empty():
		document_host.update_sub_editor_tab(_condition_tab_id, clean_title, dirty, clean_title)
		return
	if not is_instance_valid(_condition_window): return
	_condition_window.set_caption(("* " if dirty else "") + clean_title)


func _on_condition_window_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo or not (event.ctrl_pressed or event.meta_pressed): return
	if event.keycode == KEY_S:
		commit_condition_edits()
		save_document()
	elif event.shift_pressed and event.keycode == KEY_K:
		validate_document()
	elif event.keycode in [KEY_Z, KEY_Y]:
		var focus := _condition_window.gui_get_focus_owner()
		if focus is LineEdit or focus is TextEdit: return
		_undo_condition(event.keycode == KEY_Y or event.shift_pressed)
	else: return
	_condition_window.set_input_as_handled()


func _undo_condition(redo: bool) -> void:
	if is_instance_valid(document_host):
		document_host.undo_editor(self, redo)
	elif history_provider.is_valid():
		var history: UndoRedo = history_provider.call(definition)
		if redo:
			if history.has_redo(): history.redo()
		elif history.has_undo(): history.undo()
	elif undo_manager != null:
		var history := undo_manager.get_history_undo_redo(undo_manager.get_object_history_id(self))
		if redo:
			if history.has_redo(): history.redo()
		elif history.has_undo(): history.undo()
	refresh_condition_window(true)


func _build_runtime_debug_bar(parent: VBoxContainer) -> void:
	_debug_bar = PanelContainer.new()
	_debug_bar.name = "FsmRuntimeDebugBar"
	_debug_bar.add_theme_stylebox_override("panel", WorkspaceTheme.toolbar_strip_surface(WorkspaceTheme.SURFACE.lerp(WorkspaceTheme.SUCCESS, 0.06), Color(WorkspaceTheme.SUCCESS.r, WorkspaceTheme.SUCCESS.g, WorkspaceTheme.SUCCESS.b, 0.35), Vector2(12, 7)))
	_debug_bar.hide()
	parent.add_child(_debug_bar)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	_debug_bar.add_child(vbox)

	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 8)
	vbox.add_child(top_row)

	var badge := Label.new()
	badge.text = "● 运行调试"
	badge.add_theme_color_override("font_color", WorkspaceTheme.SUCCESS)
	badge.add_theme_font_size_override("font_size", 12)
	top_row.add_child(badge)

	_debug_instances = OptionButton.new()
	_debug_instances.custom_minimum_size.x = 180
	_debug_instances.fit_to_longest_item = false
	_debug_instances.clip_text = true
	_debug_instances.tooltip_text = "选择当前 FSM 正在运行的实体实例"
	_debug_instances.item_selected.connect(func(index: int) -> void:
		if index >= 0 and index < _debug_candidates.size():
			_debug_selected_actor = String(_debug_candidates[index].get("key", ""))
			runtime_actor_selected.emit(_debug_selected_actor)
			if is_instance_valid(blackboard_panel):
				blackboard_panel.select_runtime_instance(_debug_selected_actor)
			_refresh_runtime_debug_overlay())
	top_row.add_child(_debug_instances)

	_debug_state_label = Label.new()
	_debug_state_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_debug_state_label.clip_text = true
	_debug_state_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_debug_state_label.add_theme_font_size_override("font_size", 12)
	_debug_state_label.add_theme_color_override("font_color", WorkspaceTheme.TEXT)
	top_row.add_child(_debug_state_label)

	_debug_progress = ProgressBar.new()
	_debug_progress.custom_minimum_size = Vector2(124, 14)
	_debug_progress.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_debug_progress.max_value = 100.0
	_debug_progress.show_percentage = false
	_debug_progress.add_theme_stylebox_override("background", WorkspaceTheme.surface(WorkspaceTheme.BG_DEEP, Color(WorkspaceTheme.SUCCESS.r, WorkspaceTheme.SUCCESS.g, WorkspaceTheme.SUCCESS.b, 0.30), WorkspaceTheme.RADIUS_MD, Vector2.ZERO))
	_debug_progress.add_theme_stylebox_override("fill", WorkspaceTheme.surface(WorkspaceTheme.SUCCESS, Color.TRANSPARENT, WorkspaceTheme.RADIUS_MD, Vector2.ZERO))
	top_row.add_child(_debug_progress)

	_debug_transition_label = Label.new()
	_debug_transition_label.add_theme_color_override("font_color", WorkspaceTheme.SUCCESS.lightened(0.28))
	_debug_transition_label.add_theme_font_size_override("font_size", 12)
	top_row.add_child(_debug_transition_label)

	var monitor_btn := Button.new()
	monitor_btn.text = "实体监控"
	monitor_btn.theme_type_variation = &"ToolbarButton"
	monitor_btn.focus_mode = Control.FOCUS_NONE
	monitor_btn.tooltip_text = "打开独立实体监控窗口（属性、Tag、Buff、FSM 历史）"
	monitor_btn.pressed.connect(func() -> void: entity_monitor_requested.emit(_debug_selected_actor))
	top_row.add_child(monitor_btn)

	var history_row := HBoxContainer.new()
	history_row.add_theme_constant_override("separation", 6)
	vbox.add_child(history_row)

	var hist_label := Label.new()
	hist_label.text = "历史动作(8):"
	hist_label.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
	hist_label.add_theme_font_size_override("font_size", 11)
	history_row.add_child(hist_label)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.custom_minimum_size.y = 26
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	history_row.add_child(scroll)

	_debug_history_box = HBoxContainer.new()
	_debug_history_box.add_theme_constant_override("separation", 4)
	scroll.add_child(_debug_history_box)


func set_runtime_snapshots(actors: Array, preferred_actor_key: String = "") -> void:
	_debug_snapshots = actors.duplicate(true)
	if not _debug_candidates is Array: _debug_candidates = []
	if not _debug_selected_actor is String: _debug_selected_actor = ""
	if is_instance_valid(blackboard_panel):
		blackboard_panel.set_runtime_snapshots(actors)
	_debug_candidates.clear()
	for actor in _debug_snapshots:
		if not actor is Dictionary: continue
		if _matches_runtime_actor(actor):
			_debug_candidates.append(actor)
	if not preferred_actor_key.is_empty():
		for candidate in _debug_candidates:
			if String(candidate.get("key", "")) == preferred_actor_key:
				_debug_selected_actor = preferred_actor_key
				break
	var found_selected := false
	for candidate in _debug_candidates:
		if String(candidate.get("key", "")) == _debug_selected_actor:
			found_selected = true
			break
	if not found_selected:
		_debug_selected_actor = String(_debug_candidates[0].get("key", "")) if not _debug_candidates.is_empty() else ""
	if is_instance_valid(_debug_instances):
		_debug_instances.clear()
		for i in range(_debug_candidates.size()):
			var actor: Dictionary = _debug_candidates[i]
			var caption := "%s%s" % [String(actor.get("name", actor.get("path", "实体"))), "（暂停）" if bool(actor.get("paused", false)) else ""]
			_debug_instances.add_item(caption)
			_debug_instances.set_item_tooltip(i, String(actor.get("path", "")))
			if String(actor.get("key", "")) == _debug_selected_actor:
				_debug_instances.select(i)
	if is_instance_valid(blackboard_panel) and not _debug_selected_actor.is_empty():
		blackboard_panel.select_runtime_instance(_debug_selected_actor)
	_refresh_runtime_debug_overlay()


func select_runtime_actor(actor_key: String) -> void:
	if actor_key.is_empty(): return
	for i in range(_debug_candidates.size()):
		if String(_debug_candidates[i].get("key", "")) == actor_key:
			_debug_selected_actor = actor_key
			if is_instance_valid(_debug_instances) and i < _debug_instances.item_count:
				_debug_instances.select(i)
			if is_instance_valid(blackboard_panel):
				blackboard_panel.select_runtime_instance(actor_key)
			_refresh_runtime_debug_overlay()
			return


func _matches_runtime_actor(actor: Dictionary) -> bool:
	if prefab_binding != null and not prefab_binding.scene_path.is_empty():
		var np := String(prefab_binding.node_path)
		if np in ["", "."]:
			if String(actor.get("prefab_scene", "")) == prefab_binding.scene_path or String(actor.get("actor_scene", "")) == prefab_binding.scene_path:
				return true
		elif String(actor.get("scene", "")) == prefab_binding.scene_path and String(actor.get("scene_node", "")) == np:
			return true
	if not profile_path.is_empty() and String(actor.get("profile", "")) == profile_path:
		return true
	if not document_path.is_empty() and String(actor.get("fsm", "")) == document_path:
		return true
	return false


func _selected_runtime_actor() -> Dictionary:
	if not _debug_candidates is Array: return {}
	for candidate in _debug_candidates:
		if String(candidate.get("key", "")) == _debug_selected_actor:
			return candidate
	return {}


func _refresh_runtime_debug_overlay() -> void:
	if not is_instance_valid(graph): return
	var actor := _selected_runtime_actor()
	if actor.is_empty() or _editing_standalone:
		if is_instance_valid(_debug_bar): _debug_bar.hide()
		if is_instance_valid(_history_hud): _history_hud.hide()
		if is_instance_valid(config_drawer): config_drawer.set_bottom_margin(ConfigDrawer.DEFAULT_BOTTOM_MARGIN)
		graph.clear_runtime_debug()
		return
	if is_instance_valid(_debug_bar): _debug_bar.show()
	_ensure_history_hud()
	var fsm_state: Dictionary = actor.get("fsm_state", {})
	var running := bool(fsm_state.get("running", actor.get("running", false)))
	var current_state_id := StringName(String(fsm_state.get("current_state", "")))
	var current_node_name := _node_name(current_state_id) if not current_state_id.is_empty() else &""
	var available_map := {}
	for tid in fsm_state.get("available_transitions", []):
		available_map[String(tid)] = true
	var outgoing_map := {}
	for tid in fsm_state.get("outgoing_transitions", []):
		outgoing_map[String(tid)] = true
	var last_route_map := {}
	for tid in fsm_state.get("last_transition_route", []):
		last_route_map[String(tid)] = true
	var action: Dictionary = fsm_state.get("action", {})
	graph.set_runtime_debug({
		"active": running,
		"paused": bool(actor.get("paused", false)),
		"current_state_id": String(current_state_id),
		"current_node_name": String(current_node_name),
		"state_elapsed": float(fsm_state.get("state_elapsed", 0.0)),
		"action": action,
		"available_transitions": available_map,
		"outgoing_transitions": outgoing_map,
		"last_transition_route": last_route_map,
		"last_transition_msec": int(fsm_state.get("last_transition_msec", 0)),
		"snapshot_time_msec": int(actor.get("time_msec", 0)),
	})
	var state_name := String(fsm_state.get("current_state_name", String(current_state_id)))
	if state_name.is_empty(): state_name = "未运行"
	if bool(action.get("has_action", false)):
		var frame_val := float(action.get("frame", 0.0))
		var total_frames := int(action.get("total_frames", 0))
		var progress := clampf(float(action.get("progress", 0.0)), 0.0, 1.0)
		var action_name := String(action.get("name", ""))
		var title_part := "%s (%s)" % [state_name, action_name] if not action_name.is_empty() and action_name != state_name else state_name
		_debug_state_label.text = "当前：%s · %.1f / %d 帧 (%d%%)" % [title_part, frame_val, total_frames, roundi(progress * 100.0)]
		_debug_progress.value = progress * 100.0
	else:
		_debug_state_label.text = "当前：%s · 驻留 %.2fs" % [state_name, float(fsm_state.get("state_elapsed", 0.0))]
		_debug_progress.value = 100.0 if running else 0.0
	var cur_entry_from := str(fsm_state.get("current_entry_from", ""))
	var cur_entry_cond := str(fsm_state.get("current_entry_condition", ""))
	if not cur_entry_cond.is_empty():
		_debug_state_label.tooltip_text = ("进入来源：%s → %s\n满足条件：%s" % [cur_entry_from, state_name, cur_entry_cond]) if not cur_entry_from.is_empty() else ("进入来源：%s" % cur_entry_cond)
	else:
		_debug_state_label.tooltip_text = ""
	_debug_transition_label.text = "可跳转 %d 条" % available_map.size()
	var recent_list: Array = fsm_state.get("recent_actions", [])
	_rebuild_action_history_chips(recent_list)
	_update_history_hud(fsm_state, recent_list)


func _rebuild_action_history_chips(recent: Array) -> void:
	if not is_instance_valid(_debug_history_box): return
	var sig := ""
	for entry in recent:
		if entry is Dictionary:
			sig += "%s:%.2f:%.3f:%s|" % [str(entry.get("state_id", "")), snappedf(float(entry.get("duration", 0.0)), 0.05), float(entry.get("entered_time", 0.0)), str(entry.get("exit_condition", ""))]
	if sig == _debug_last_history_sig and _debug_history_box.get_child_count() > 0:
		return
	_debug_last_history_sig = sig
	for child in _debug_history_box.get_children():
		_debug_history_box.remove_child(child)
		child.queue_free()
	if recent.is_empty():
		var empty := Label.new()
		empty.text = "暂无历史动作"
		empty.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
		empty.add_theme_font_size_override("font_size", 11)
		_debug_history_box.add_child(empty)
		return
	for i in range(recent.size()):
		var entry: Dictionary = recent[i]
		if i > 0:
			var arrow := Label.new()
			arrow.text = "→"
			arrow.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
			arrow.add_theme_font_size_override("font_size", 11)
			_debug_history_box.add_child(arrow)
		var state_id := StringName(String(entry.get("state_id", "")))
		var state_name := String(entry.get("state_name", String(state_id)))
		var action_name := String(entry.get("action_name", ""))
		var dur := float(entry.get("duration", 0.0))
		var reason := str(entry.get("exit_reason", ""))
		var entry_from := str(entry.get("entry_from_state", ""))
		var entry_cond := str(entry.get("entry_condition", "初始状态"))
		var exit_to := str(entry.get("exit_to_state", ""))
		var exit_cond := str(entry.get("exit_condition", ""))
		var chip := Button.new()
		chip.focus_mode = Control.FOCUS_NONE
		chip.text = "%s (%.2fs)" % [state_name, dur]
		chip.add_theme_font_size_override("font_size", 11)
		var is_latest := i == recent.size() - 1
		var chip_bg := WorkspaceTheme.SURFACE.lerp(WorkspaceTheme.SUCCESS, 0.14) if is_latest else WorkspaceTheme.SURFACE
		var chip_border := Color(WorkspaceTheme.SUCCESS.r, WorkspaceTheme.SUCCESS.g, WorkspaceTheme.SUCCESS.b, 0.58) if is_latest else WorkspaceTheme.LINE
		chip.add_theme_stylebox_override("normal", WorkspaceTheme.surface(chip_bg, chip_border, WorkspaceTheme.RADIUS_SM, Vector2(8, 2)))
		chip.add_theme_stylebox_override("hover", WorkspaceTheme.surface(WorkspaceTheme.SURFACE_HOVER, WorkspaceTheme.SUCCESS, WorkspaceTheme.RADIUS_SM, Vector2(8, 2)))
		var tip_lines := PackedStringArray([
			"历史 #%d · %s" % [i + 1, state_name],
			"动作：%s · 持续 %.2fs" % [action_name if not action_name.is_empty() else "无动作", dur],
			("进入条件（← %s）：%s" % [entry_from, entry_cond]) if not entry_from.is_empty() else ("进入来源：%s" % entry_cond),
		])
		if not exit_to.is_empty():
			tip_lines.append("跳出条件（→ %s）：%s" % [exit_to, exit_cond if not exit_cond.is_empty() else reason])
		elif not reason.is_empty():
			tip_lines.append("退出原因：%s" % reason)
		tip_lines.append("点击定位到该状态")
		chip.tooltip_text = "\n".join(tip_lines)
		chip.pressed.connect(func() -> void:
			var node_name := _node_name(state_id)
			if not node_name.is_empty() and is_instance_valid(graph):
				graph.focus_node(node_name))
		_debug_history_box.add_child(chip)


func _ensure_history_hud() -> void:
	if not is_instance_valid(graph): return
	if is_instance_valid(_history_hud):
		if graph.has_method("register_hud_control"):
			graph.register_hud_control(_history_hud)
		return
	_history_hud = PanelContainer.new()
	_history_hud.name = "FsmTransitionHistoryHud"
	_history_hud.mouse_filter = Control.MOUSE_FILTER_STOP
	_history_hud.anchor_left = 0.0
	_history_hud.anchor_right = 0.0
	_history_hud.anchor_top = 1.0
	_history_hud.anchor_bottom = 1.0
	_history_hud.grow_horizontal = Control.GROW_DIRECTION_END
	_history_hud.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_history_hud.offset_left = 14.0
	_history_hud.offset_right = 354.0
	_history_hud.offset_top = -22.0
	_history_hud.offset_bottom = -22.0
	_history_hud.custom_minimum_size = Vector2(320, 0)
	_history_hud.add_theme_stylebox_override("panel", WorkspaceTheme.elevated_popup_surface(Color(WorkspaceTheme.SURFACE.r, WorkspaceTheme.SURFACE.g, WorkspaceTheme.SURFACE.b, 0.94), Color(WorkspaceTheme.SUCCESS.r, WorkspaceTheme.SUCCESS.g, WorkspaceTheme.SUCCESS.b, 0.36), WorkspaceTheme.RADIUS_MD, Vector2(10, 8)))
	_history_hud.hide()

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	_history_hud.add_child(box)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 6)
	box.add_child(header)

	var title_lbl := Label.new()
	title_lbl.text = "● 状态跳转历史"
	title_lbl.add_theme_font_size_override("font_size", 11)
	title_lbl.add_theme_color_override("font_color", WorkspaceTheme.SUCCESS.lightened(0.28))
	header.add_child(title_lbl)

	_history_hud_count = Label.new()
	_history_hud_count.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_history_hud_count.add_theme_font_size_override("font_size", 11)
	_history_hud_count.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
	header.add_child(_history_hud_count)

	_history_hud_toggle = Button.new()
	_history_hud_toggle.focus_mode = Control.FOCUS_NONE
	_history_hud_toggle.text = "收起"
	_history_hud_toggle.add_theme_font_size_override("font_size", 10)
	_history_hud_toggle.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
	_history_hud_toggle.add_theme_color_override("font_hover_color", WorkspaceTheme.TEXT)
	_history_hud_toggle.add_theme_stylebox_override("normal", WorkspaceTheme.surface(WorkspaceTheme.SURFACE, WorkspaceTheme.BORDER_SUBTLE, WorkspaceTheme.RADIUS_SM, Vector2(6, 2)))
	_history_hud_toggle.add_theme_stylebox_override("hover", WorkspaceTheme.surface(WorkspaceTheme.SURFACE_ELEVATED, WorkspaceTheme.BORDER_STRONG, WorkspaceTheme.RADIUS_SM, Vector2(6, 2)))
	_history_hud_toggle.pressed.connect(_toggle_history_hud)
	header.add_child(_history_hud_toggle)

	_history_hud_rows = VBoxContainer.new()
	_history_hud_rows.add_theme_constant_override("separation", 2)
	box.add_child(_history_hud_rows)

	if graph.has_method("register_hud_control"):
		graph.register_hud_control(_history_hud)
	else:
		graph.add_child(_history_hud)


func _toggle_history_hud() -> void:
	_history_hud_collapsed = not _history_hud_collapsed
	if is_instance_valid(_history_hud_rows):
		_history_hud_rows.visible = not _history_hud_collapsed
	if is_instance_valid(_history_hud_toggle):
		_history_hud_toggle.text = "展开" if _history_hud_collapsed else "收起"
	_fit_history_hud.call_deferred()


func _fit_history_hud() -> void:
	if not is_instance_valid(_history_hud): return
	var min_sz := _history_hud.get_combined_minimum_size()
	var w := clampf(maxf(320.0, min_sz.x), 320.0, 380.0)
	_history_hud.offset_left = 14.0
	_history_hud.offset_right = 14.0 + w
	_history_hud.offset_bottom = -22.0
	_history_hud.offset_top = -22.0 - min_sz.y
	if is_instance_valid(config_drawer):
		config_drawer.set_bottom_margin(maxf(ConfigDrawer.DEFAULT_BOTTOM_MARGIN, min_sz.y + 34.0) if _history_hud.visible else ConfigDrawer.DEFAULT_BOTTOM_MARGIN)


func _update_history_hud(fsm_state: Dictionary, recent: Array) -> void:
	if not is_instance_valid(_history_hud) or not is_instance_valid(_history_hud_rows): return
	_history_hud.show()
	var cur_id := str(fsm_state.get("current_state", ""))
	var cur_name := str(fsm_state.get("current_state_name", cur_id))
	var cur_from := str(fsm_state.get("current_entry_from", ""))
	var cur_cond := str(fsm_state.get("current_entry_condition", "初始状态"))
	if cur_cond.is_empty(): cur_cond = "初始状态"
	var sig := "%s|%s|%s|" % [cur_id, cur_from, cur_cond]
	for entry in recent:
		if entry is Dictionary:
			sig += "%s:%.3f:%s|" % [str(entry.get("state_id", "")), float(entry.get("entered_time", 0.0)), str(entry.get("entry_condition", ""))]
	if is_instance_valid(_history_hud_count):
		_history_hud_count.text = "(%d)" % recent.size()
	if sig == _history_hud_sig and _history_hud_rows.get_child_count() > 0:
		return
	_history_hud_sig = sig
	for child in _history_hud_rows.get_children():
		_history_hud_rows.remove_child(child)
		child.queue_free()
	if not cur_name.is_empty():
		var cur_line := ("▶ %s ← %s · %s" % [cur_name, cur_from, cur_cond]) if not cur_from.is_empty() else ("▶ %s · %s" % [cur_name, cur_cond])
		var cur_tip := "当前状态：%s\n%s\n点击定位到该状态" % [cur_name, ("进入跳转：%s → %s\n满足条件：%s" % [cur_from, cur_name, cur_cond]) if not cur_from.is_empty() else ("进入来源：%s" % cur_cond)]
		_add_history_hud_row(StringName(cur_id), cur_line, cur_tip, WorkspaceTheme.SUCCESS, Color(WorkspaceTheme.SURFACE_ELEVATED.lerp(WorkspaceTheme.SUCCESS, 0.18), 0.85))
	for i in range(recent.size() - 1, -1, -1):
		var entry: Dictionary = recent[i]
		if not entry is Dictionary: continue
		var st_id := StringName(str(entry.get("state_id", "")))
		var st_name := str(entry.get("state_name", String(st_id)))
		var entry_from := str(entry.get("entry_from_state", ""))
		var entry_cond := str(entry.get("entry_condition", "初始状态"))
		if entry_cond.is_empty(): entry_cond = "初始状态"
		var exit_to := str(entry.get("exit_to_state", ""))
		var exit_cond := str(entry.get("exit_condition", ""))
		var dur := float(entry.get("duration", 0.0))
		var idx := recent.size() - i
		var line := ("#%d %s ← %s · %s" % [idx, st_name, entry_from, entry_cond]) if not entry_from.is_empty() else ("#%d %s · %s" % [idx, st_name, entry_cond])
		var tip := "历史 #%d · %s (%.2fs)\n%s" % [
			idx,
			st_name,
			dur,
			("进入跳转：%s → %s\n进入满足条件：%s" % [entry_from, st_name, entry_cond]) if not entry_from.is_empty() else ("进入来源：%s" % entry_cond),
		]
		if not exit_to.is_empty():
			tip += "\n离开跳转：%s → %s\n离开满足条件：%s" % [st_name, exit_to, exit_cond]
		tip += "\n点击定位到该状态"
		var fade := clampf(1.0 - float(idx - 1) * 0.08, 0.52, 0.95)
		var fg := Color(WorkspaceTheme.TEXT.r, WorkspaceTheme.TEXT.g, WorkspaceTheme.TEXT.b, fade)
		_add_history_hud_row(st_id, line, tip, fg, Color(WorkspaceTheme.SURFACE.r, WorkspaceTheme.SURFACE.g, WorkspaceTheme.SURFACE.b, 0.60))
	_history_hud_rows.visible = not _history_hud_collapsed
	_fit_history_hud.call_deferred()


func _add_history_hud_row(state_id: StringName, text: String, tooltip: String, font_color: Color, bg_color: Color) -> void:
	var btn := Button.new()
	btn.focus_mode = Control.FOCUS_NONE
	btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn.clip_text = true
	btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	btn.custom_minimum_size = Vector2(302, 22)
	btn.text = text
	btn.tooltip_text = tooltip
	btn.add_theme_font_size_override("font_size", 11)
	btn.add_theme_color_override("font_color", font_color)
	btn.add_theme_color_override("font_hover_color", WorkspaceTheme.TEXT)
	btn.add_theme_stylebox_override("normal", WorkspaceTheme.surface(bg_color, Color.TRANSPARENT, WorkspaceTheme.RADIUS_SM, Vector2(7, 2)))
	btn.add_theme_stylebox_override("hover", WorkspaceTheme.surface(WorkspaceTheme.SURFACE_HOVER, Color(WorkspaceTheme.SUCCESS.r, WorkspaceTheme.SUCCESS.g, WorkspaceTheme.SUCCESS.b, 0.65), WorkspaceTheme.RADIUS_SM, Vector2(7, 2)))
	btn.pressed.connect(func() -> void:
		var node_name := _node_name(state_id)
		if not node_name.is_empty() and is_instance_valid(graph):
			graph.focus_node(node_name))
	_history_hud_rows.add_child(btn)
