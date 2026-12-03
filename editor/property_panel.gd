@tool
extends PanelContainer
## Embedded configuration tab over the workspace's existing resource drafts.
## The document window owns visibility, focus, shortcuts and panel placement.

const WorkspaceTheme = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")
const Copy = preload("res://addons/projectx_fsm/editor/document_copy.gd")
const State = preload("res://addons/projectx_fsm/resources/state.gd")
const Action = preload("res://addons/projectx_fsm/resources/action_clip.gd")
const ActionTrack = preload("res://addons/projectx_fsm/resources/action_track.gd")
const ActionInterval = preload("res://addons/projectx_fsm/resources/action_interval.gd")
const FrameEvent = preload("res://addons/projectx_fsm/resources/frame_event.gd")
const Transition = preload("res://addons/projectx_fsm/resources/transition.gd")
const BlueprintBehavior = preload("res://addons/projectx_blueprint/interval_behavior.gd")
const BlueprintGraph = preload("res://addons/projectx_blueprint/graph_definition.gd")
const SystemState = preload("res://addons/projectx_fsm/resources/behaviors/system_state.gd")
const TagBehavior = preload("res://addons/projectx_fsm/resources/behaviors/action_tag.gd")

signal save_requested(owner: Control)
signal undo_requested(owner: Control, redo: bool)
signal inspection_requested(owner: Control, resource: Resource, context: Resource)
signal inspection_changed
signal reveal_requested
signal header_changed(title: String, subtitle: String, accent: Color)

const _HIDDEN_BASE_CATEGORY_CLASSES := {
	"Resource": true,
	"RefCounted": true,
	"Object": true,
}
const _HIDDEN_BASE_PROPERTIES := {
	&"resource_local_to_scene": true,
	&"resource_path": true,
	&"resource_name": true,
	&"script": true,
}
const _META_HIDDEN_CHROME := &"_px_hidden_chrome"
const _META_HIDDEN_EMPTY := &"_px_hidden_empty"

var owner_editor: Control
var inspection_context: Resource
var inspector: EditorInspector
var is_building_inspector: bool = false
var search_field: LineEdit

var _resource: Resource
var _history: Array[Dictionary] = []
var _history_index: int = -1
var _history_navigation: bool = false
var _drawer_mode: bool = false
var _toolbar_strip: PanelContainer
var _header_card: PanelContainer
var _margin: MarginContainer
var _content_box: VBoxContainer
var _inspector_frame: PanelContainer
var _heading: Label
var _context_label: Label
var _status: Label
var _back_button: Button
var _save_button: Button
var _undo_button: Button
var _redo_button: Button
var _header_timer: float = 0.0
var _header_key: Array = []
var _owns_cache: Dictionary = {}
var _sanitize_pending: bool = false
var _disposed: bool = false


func _init() -> void:
	name = "FsmPropertyPanel"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL


func _ready() -> void:
	_ensure_ui()


func _enter_tree() -> void:
	if _disposed:
		return
	if is_instance_valid(_heading):
		_sync_after_tree_enter()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		dispose()


func _ensure_ui() -> void:
	if is_instance_valid(_heading): return
	theme = WorkspaceTheme.workspace()
	add_theme_stylebox_override("panel", WorkspaceTheme.flat_surface(WorkspaceTheme.BG))
	var shell := VBoxContainer.new()
	shell.name = "PropertyPanelShell"
	shell.add_theme_constant_override("separation", 0)
	shell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	shell.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(shell)

	var toolbar_strip := PanelContainer.new()
	_toolbar_strip = toolbar_strip
	toolbar_strip.name = "PropertyToolbarStrip"
	toolbar_strip.theme_type_variation = "ToolbarStrip"
	shell.add_child(toolbar_strip)

	var toolbar := HFlowContainer.new()
	toolbar.add_theme_constant_override("h_separation", 4)
	toolbar.add_theme_constant_override("v_separation", 4)
	toolbar_strip.add_child(toolbar)
	_back_button = _button(toolbar, "返回上级", "BackResource", _go_back, "ToolbarButton")
	_back_button.tooltip_text = "返回此前查看的资源配置。"
	_save_button = _button(toolbar, "保存", "SaveProperties", _save, "TimelinePrimaryButton")
	_save_button.tooltip_text = "保存所属文档（Ctrl+S）。"
	var sep := VSeparator.new()
	sep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sep.custom_minimum_size.y = 18
	toolbar.add_child(sep)
	_undo_button = _button(toolbar, "撤销", "UndoProperties", func() -> void: _undo(false), "ToolbarButton")
	_undo_button.tooltip_text = "撤销当前文档的编辑（Ctrl+Z）。"
	_redo_button = _button(toolbar, "重做", "RedoProperties", func() -> void: _undo(true), "ToolbarButton")
	_redo_button.tooltip_text = "重做当前文档的编辑（Ctrl+Y / Ctrl+Shift+Z）。"

	var margin := MarginContainer.new()
	_margin = margin
	margin.name = "PropertyPanelMargin"
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_theme_constant_override("margin_left", 12)
	margin.add_theme_constant_override("margin_right", 12)
	margin.add_theme_constant_override("margin_top", 10)
	margin.add_theme_constant_override("margin_bottom", 12)
	shell.add_child(margin)

	var content := VBoxContainer.new()
	_content_box = content
	content.add_theme_constant_override("separation", 8)
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(content)

	var header_card := PanelContainer.new()
	_header_card = header_card
	header_card.name = "PropertyHeaderCard"
	header_card.theme_type_variation = "SurfaceCard"
	content.add_child(header_card)
	var header_box := VBoxContainer.new()
	header_box.add_theme_constant_override("separation", 4)
	header_card.add_child(header_box)

	_heading = Label.new()
	_heading.name = "PropertyHeading"
	_heading.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_heading.theme_type_variation = "TimelineTitle"
	_heading.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_TITLE)
	_heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	header_box.add_child(_heading)
	_context_label = Label.new()
	_context_label.name = "PropertyContext"
	_context_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_context_label.theme_type_variation = "TimelineMutedLabel"
	_context_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	header_box.add_child(_context_label)

	search_field = LineEdit.new()
	search_field.name = "PropertySearch"
	search_field.placeholder_text = "搜索配置属性…"
	search_field.clear_button_enabled = true
	search_field.text_changed.connect(_on_search_text_changed)
	content.add_child(search_field)

	# This factory only configures a new inspector and its local search filter.
	# It does not hook resource navigation into Godot's main Inspector dock.
	if Engine.is_editor_hint():
		var inspector_frame := PanelContainer.new()
		_inspector_frame = inspector_frame
		inspector_frame.name = "PropertyInspectorFrame"
		inspector_frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
		inspector_frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		inspector_frame.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.BG_DEEP, WorkspaceTheme.BORDER_SUBTLE, WorkspaceTheme.RADIUS_MD, Vector2(6, 6)))
		content.add_child(inspector_frame)
		inspector = EditorInspector.create_default_inspector(search_field)
		inspector.name = "FsmPropertyInspector"
		inspector.size_flags_vertical = Control.SIZE_EXPAND_FILL
		inspector.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		inspector.follow_focus = false
		inspector.resource_selected.connect(_on_resource_selected)
		_connect_inspector_hooks(inspector)
		inspector_frame.add_child(inspector)
	_status = Label.new()
	_status.name = "PropertyStatus"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.visible = false
	content.add_child(_status)
	_apply_drawer_mode()
	_sync_header()


func set_drawer_mode(enabled: bool) -> void:
	_drawer_mode = enabled
	_apply_drawer_mode()


func _apply_drawer_mode() -> void:
	if not is_instance_valid(_heading):
		return
	if is_instance_valid(_header_card):
		_header_card.visible = not _drawer_mode
	if is_instance_valid(_toolbar_strip):
		_toolbar_strip.visible = not _drawer_mode
		if not _drawer_mode:
			_toolbar_strip.remove_theme_stylebox_override("panel")
	if is_instance_valid(_margin):
		var pad := 6 if _drawer_mode else 12
		var top_pad := 6 if _drawer_mode else 10
		_margin.add_theme_constant_override("margin_left", pad)
		_margin.add_theme_constant_override("margin_right", pad)
		_margin.add_theme_constant_override("margin_top", top_pad)
		_margin.add_theme_constant_override("margin_bottom", pad)
	if is_instance_valid(_content_box):
		_content_box.add_theme_constant_override("separation", 6 if _drawer_mode else 8)
	if is_instance_valid(_inspector_frame):
		if _drawer_mode:
			var empty_frame := StyleBoxEmpty.new()
			empty_frame.content_margin_left = 2
			empty_frame.content_margin_right = 2
			empty_frame.content_margin_top = 2
			empty_frame.content_margin_bottom = 2
			_inspector_frame.add_theme_stylebox_override("panel", empty_frame)
		else:
			_inspector_frame.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.BG_DEEP, WorkspaceTheme.BORDER_SUBTLE, WorkspaceTheme.RADIUS_MD, Vector2(6, 6)))
	add_theme_stylebox_override("panel", StyleBoxEmpty.new() if _drawer_mode else WorkspaceTheme.flat_surface(WorkspaceTheme.BG))


func _button(parent: Control, text: String, button_name: String, action: Callable, variation: String = "") -> Button:
	var button := Button.new()
	button.name = button_name
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	if not variation.is_empty():
		button.theme_type_variation = variation
	button.pressed.connect(action)
	parent.add_child(button)
	return button


func inspect_resource(owner: Control, resource: Resource, context: Resource = null, show_panel: bool = true) -> void:
	_ensure_ui()
	if not is_instance_valid(owner) or resource == null: return
	var changed_owner: bool = owner_editor != owner
	var changed_context: bool = changed_owner or inspection_context != context
	var changed_resource: bool = _resource != resource
	if changed_owner or changed_resource:
		commit_pending_edits()
	if changed_owner and is_instance_valid(owner_editor) and owner_editor.has_method("park_transition_viewer"):
		owner_editor.park_transition_viewer()
	if changed_owner:
		_history.clear()
		_history_index = -1
	owner_editor = owner
	inspection_context = context
	_resource = resource
	if changed_owner or changed_context or changed_resource:
		_owns_cache.clear()
	if not _history_navigation:
		if _history_index < 0 or _history[_history_index].resource != resource or _history[_history_index].context != context:
			_history.resize(_history_index + 1)
			_history.append({"resource": resource, "context": context})
			_history_index = _history.size() - 1
	if changed_owner or changed_resource:
		search_field.clear()
		set_status("")
	# Shared FSM resources can be identical while the prefab animation context
	# differs. Rebuild native controls on an owner/context switch in that case.
	if is_instance_valid(inspector) and (changed_context or inspector.get_edited_object() != resource):
		if is_instance_valid(owner_editor) and owner_editor.has_method("park_transition_viewer"):
			owner_editor.park_transition_viewer()
		is_building_inspector = true
		if changed_context: inspector.edit(null)
		inspector.edit(resource)
		is_building_inspector = false
		_sanitize_inspector_chrome()
		_queue_sanitize_inspector()
	_sync_header()
	inspection_changed.emit()
	if show_panel: reveal_requested.emit()


func get_edited_resource() -> Resource:
	return _resource


func invalidate_owns_cache() -> void:
	_owns_cache.clear()


func owns_inspection(object: Resource) -> bool:
	if object == null or not is_instance_valid(owner_editor) or _resource == null:
		return false
	if _resource == object:
		return true
	var id := object.get_instance_id()
	if _owns_cache.has(id):
		return _owns_cache[id]
	var owned := Copy._references(_resource, object, {})
	_owns_cache[id] = owned
	return owned


func refresh_view() -> void:
	if not _target_is_valid():
		_clear_target()
		return
	_sync_header()
	if is_instance_valid(inspector):
		inspector._edit_request_change(_resource, "")
		_sanitize_inspector_chrome()
		_queue_sanitize_inspector()


func set_status(message: String, is_error: bool = false) -> void:
	if not is_instance_valid(_status): return
	_status.text = message
	_status.visible = not message.is_empty()
	_status.add_theme_color_override("font_color", WorkspaceTheme.DANGER if is_error else WorkspaceTheme.MUTED)


func _on_resource_selected(resource: Resource, _path: String) -> void:
	if resource == null or not is_instance_valid(owner_editor): return
	inspection_requested.emit(owner_editor, resource, inspection_context)


func _go_back() -> void:
	if not is_instance_valid(owner_editor): return
	while _history_index > 0:
		_history_index -= 1
		var entry: Dictionary = _history[_history_index]
		if not _owned_resource(entry.resource): continue
		_history_navigation = true
		# The workspace still records the canonical context before editing.
		inspection_requested.emit(owner_editor, entry.resource, entry.context)
		_history_navigation = false
		break
	_sync_header()


func _save() -> void:
	commit_pending_edits()
	if is_instance_valid(owner_editor): save_requested.emit(owner_editor)


func _undo(redo: bool) -> void:
	if is_instance_valid(owner_editor): undo_requested.emit(owner_editor, redo)


func clear_owner(owner: Control) -> void:
	if owner_editor != owner: return
	owner_editor = null
	_clear_target()


func _clear_target() -> void:
	commit_pending_edits()
	if is_instance_valid(owner_editor) and owner_editor.has_method("park_transition_viewer"):
		owner_editor.park_transition_viewer()
	_resource = null
	inspection_context = null
	_owns_cache.clear()
	_history.clear()
	_history_index = -1
	_header_key.clear()
	if is_instance_valid(inspector): inspector.edit(null)
	_sync_header()
	inspection_changed.emit()


func _owned_resource(resource: Resource) -> bool:
	return resource != null and is_instance_valid(owner_editor) \
		and (not owner_editor.has_method("_owns_resource") or owner_editor._owns_resource(resource))


func _target_is_valid() -> bool:
	return _resource != null and _owned_resource(_resource)


func _process(delta: float) -> void:
	if not is_instance_valid(owner_editor):
		if _resource != null:
			_clear_target()
		return
	_header_timer += delta
	if _header_timer >= 0.2:
		_header_timer = 0.0
		# Workspace edits/close already validate synchronously. This fallback
		# catches external changes without walking the resource graph each frame.
		if _resource != null and not _target_is_valid():
			_clear_target()
			return
		_sync_header()


func _resource_caption() -> String:
	if _resource == null: return "选择内容以配置属性"
	var kind := "属性配置"
	if _resource is State:
		kind = ["State 配置", "状态别名配置", "导管配置", "2D 动画混合状态配置"][_resource.kind] if _resource.kind in [0, 1, 2, 3] else "State 配置"
	elif _resource is Action: kind = "动作配置"
	elif _resource is ActionTrack: kind = "轨道配置"
	elif _resource is ActionInterval: kind = "区间配置"
	elif _resource is FrameEvent: kind = "帧事件配置"
	elif _resource is BlueprintGraph: kind = "蓝图配置"
	elif _resource is Transition: return "转换配置"
	var display_name = _read(_resource, &"display_name")
	if _resource is State:
		var state_label: String = String(display_name) if display_name != null and not String(display_name).is_empty() else "未命名状态"
		return kind + " · " + state_label
	var identifier = _read(_resource, &"id")
	var label: String = String(display_name) if display_name != null and not String(display_name).is_empty() else String(identifier) if identifier != null else _resource.resource_name
	return kind + (" · " + label if not label.is_empty() else "")


func drawer_title() -> String:
	var dirty_val = _read(owner_editor, &"dirty") if is_instance_valid(owner_editor) else false
	var dirty: bool = dirty_val is bool and dirty_val
	return ("* " if dirty else "") + _resource_caption()


func drawer_subtitle() -> String:
	if not is_instance_valid(owner_editor):
		return ""
	var path: String = owner_editor.document_file() if owner_editor.has_method("document_file") else ""
	var profile: Resource = _read(owner_editor, &"entity_profile") as Resource
	var object_name: String = String(profile.display_name) if profile != null else ""
	var file_name := path.get_file() if not path.is_empty() else "未保存文档"
	if not object_name.is_empty():
		return "%s · %s" % [object_name, file_name]
	return file_name


func drawer_accent_color() -> Color:
	if _resource is State:
		var cat: String = ["state", "alias", "conduit", "blend"][_resource.kind] if _resource.kind in [0, 1, 2, 3] else "state"
		return WorkspaceTheme.fsm_color(cat)
	if _resource is Transition:
		return WorkspaceTheme.ACCENT
	if _resource is Action:
		return WorkspaceTheme.FSM_STATE
	if _resource is ActionTrack:
		match _resource.kind:
			ActionTrack.Kind.STATE: return WorkspaceTheme.TRACK_STATE
			ActionTrack.Kind.BLUEPRINT: return WorkspaceTheme.TRACK_BLUEPRINT
			ActionTrack.Kind.TAG: return WorkspaceTheme.TRACK_TAG
			_: return WorkspaceTheme.TRACK_BEHAVIOR
	if _resource is ActionInterval:
		if _resource.behavior is BlueprintBehavior: return WorkspaceTheme.TRACK_BLUEPRINT
		if _resource.behavior is SystemState: return WorkspaceTheme.TRACK_STATE
		if _resource.behavior is TagBehavior and _resource.behavior.is_managed(): return WorkspaceTheme.TRACK_TAG
		return WorkspaceTheme.TRACK_BEHAVIOR
	if _resource is FrameEvent:
		return WorkspaceTheme.TRACK_BEHAVIOR
	if _resource is BlueprintGraph:
		return WorkspaceTheme.BP_BUSINESS
	return WorkspaceTheme.ACCENT


func _sync_header() -> void:
	if not is_instance_valid(_heading): return
	var path: String = owner_editor.document_file() if is_instance_valid(owner_editor) and owner_editor.has_method("document_file") else ""
	var profile: Resource = _read(owner_editor, &"entity_profile") as Resource if is_instance_valid(owner_editor) else null
	var object_name: String = String(profile.display_name) if profile != null else ""
	var dirty_val = _read(owner_editor, &"dirty") if is_instance_valid(owner_editor) else false
	var dirty: bool = dirty_val is bool and dirty_val
	var caption := _resource_caption()
	var key: Array = [owner_editor, _resource, caption, path, object_name, dirty, _history_index]
	if key == _header_key: return
	_header_key = key
	_heading.text = ("* " if dirty else "") + caption
	_context_label.text = ("对象：" + object_name + "\n" if not object_name.is_empty() else "") \
		+ (path if not path.is_empty() else "未保存文档" if owner_editor != null else "")
	_context_label.tooltip_text = path
	_context_label.visible = not _context_label.text.is_empty()
	var no_owner: bool = not is_instance_valid(owner_editor)
	_save_button.disabled = no_owner
	_undo_button.disabled = no_owner
	_redo_button.disabled = no_owner
	_back_button.disabled = no_owner or _history_index <= 0
	search_field.visible = not _resource is Transition
	search_field.editable = _resource != null
	header_changed.emit(drawer_title(), drawer_subtitle(), drawer_accent_color())


func _read(object: Object, property_name: StringName) -> Variant:
	if object == null: return null
	for property in object.get_property_list():
		if property.name == property_name: return object.get(property_name)
	return null


func prepare_for_reparent() -> void:
	# Transient reparenting between DockHostWindows must preserve edited target,
	# history, owner binding, and embedded TransitionViewer state.
	_release_embedded_preview_controls(self)


func after_reparent() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	if is_inside_tree():
		_sync_after_tree_enter()


func _sync_after_tree_enter() -> void:
	if _resource != null:
		if not _target_is_valid():
			_clear_target()
			return
		if is_instance_valid(inspector) and inspector.get_edited_object() != _resource:
			is_building_inspector = true
			inspector.edit(_resource)
			is_building_inspector = false
	if is_instance_valid(inspector):
		_sanitize_inspector_chrome()
		_queue_sanitize_inspector()
	_header_key.clear()
	_sync_header()


func _connect_inspector_hooks(target: EditorInspector) -> void:
	if not is_instance_valid(target):
		return
	if target.has_signal("edited_object_changed") and not target.edited_object_changed.is_connected(_queue_sanitize_inspector):
		target.edited_object_changed.connect(_queue_sanitize_inspector)
	if target.has_signal("property_edited") and not target.property_edited.is_connected(_on_inspector_property_edited):
		target.property_edited.connect(_on_inspector_property_edited)
	if not target.child_entered_tree.is_connected(_on_inspector_tree_changed):
		target.child_entered_tree.connect(_on_inspector_tree_changed)
	var root_vbox := _inspector_root_vbox(target)
	if root_vbox != null:
		if not root_vbox.child_entered_tree.is_connected(_on_inspector_tree_changed):
			root_vbox.child_entered_tree.connect(_on_inspector_tree_changed)
		for child in root_vbox.get_children():
			if child is VBoxContainer:
				if not child.child_entered_tree.is_connected(_on_inspector_tree_changed):
					child.child_entered_tree.connect(_on_inspector_tree_changed)
				if not child.child_order_changed.is_connected(_queue_sanitize_inspector):
					child.child_order_changed.connect(_queue_sanitize_inspector)


func _on_inspector_property_edited(_property: String) -> void:
	_queue_sanitize_inspector()


func _on_search_text_changed(_new_text: String) -> void:
	_queue_sanitize_inspector()


func _on_inspector_tree_changed(_node: Node) -> void:
	_queue_sanitize_inspector()


func _queue_sanitize_inspector() -> void:
	if _disposed or _sanitize_pending or not is_instance_valid(inspector):
		return
	_sanitize_pending = true
	call_deferred("_run_queued_sanitize")


func _run_queued_sanitize() -> void:
	_sanitize_pending = false
	if _disposed or not is_instance_valid(inspector):
		return
	_sanitize_inspector_chrome()


func _sanitize_inspector_chrome() -> void:
	if not is_instance_valid(inspector):
		return
	_connect_inspector_hooks(inspector)
	sanitize_editor_inspector(inspector)
	_sanitize_nested_inspectors(inspector)


func _sanitize_nested_inspectors(node: Node) -> void:
	if not is_instance_valid(node):
		return
	for child in node.get_children():
		if child is EditorInspector:
			_connect_inspector_hooks(child)
			sanitize_editor_inspector(child)
		_sanitize_nested_inspectors(child)


static func sanitize_editor_inspector(target_inspector: EditorInspector) -> void:
	if not is_instance_valid(target_inspector):
		return
	var root_vbox := _inspector_root_vbox(target_inspector)
	if root_vbox == null:
		return
	var vbox_index := 0
	for child in root_vbox.get_children():
		if not (child is VBoxContainer):
			continue
		var bucket := child as VBoxContainer
		var current_index := vbox_index
		vbox_index += 1
		# Index 0 is Godot's begin_vbox (EditorInspectorPlugin._parse_begin custom controls).
		# Never treat it as a property list bucket so custom editors are always preserved.
		if current_index == 0:
			continue
		# Skip Godot's hidden pinned-properties container (never shown unless pinned).
		if not bucket.visible and not bucket.get_meta(_META_HIDDEN_EMPTY, false):
			continue
		_sanitize_property_list_bucket(bucket)


static func _inspector_root_vbox(target_inspector: EditorInspector) -> VBoxContainer:
	for child in target_inspector.get_children():
		if child is VBoxContainer:
			return child as VBoxContainer
	return null


static func _sanitize_property_list_bucket(bucket: VBoxContainer) -> void:
	var children := bucket.get_children()
	var handled: Dictionary = {}
	for i in range(children.size()):
		if handled.has(i):
			continue
		var node := children[i]
		var cls := node.get_class()
		if cls == "EditorInspectorActionButton":
			_mark_chrome_hidden(node)
			if i > 0 and children[i - 1].get_class() == "Control":
				_mark_chrome_hidden(children[i - 1])
			continue
		if cls == "EditorInspectorCategory":
			_mark_chrome_hidden(node)
			var category_class := _category_class_name(node)
			if i + 1 < children.size() and children[i + 1] is VBoxContainer:
				handled[i + 1] = true
				var section_box := children[i + 1] as VBoxContainer
				if _HIDDEN_BASE_CATEGORY_CLASSES.has(category_class):
					_mark_chrome_hidden(section_box)
				else:
					_sanitize_property_container(section_box)
			continue
		if node is EditorProperty:
			if _is_hidden_base_property(node as EditorProperty):
				_mark_chrome_hidden(node)
			continue
		if cls == "EditorInspectorSection":
			_sanitize_inspector_section(node as Control)
			continue
		if node is VBoxContainer:
			# Nested EditorInspector instances (e.g. EditorInspector.new() with
			# show_categories = false) place properties and sections directly inside
			# a VBoxContainer without a preceding EditorInspectorCategory bar.
			_sanitize_property_container(node as Control)
	var has_visible := false
	for node in children:
		if node is Control and (node as Control).visible and not node.get_meta(_META_HIDDEN_CHROME, false):
			has_visible = true
			break
	if not has_visible:
		bucket.visible = false
		bucket.set_meta(_META_HIDDEN_EMPTY, true)
	elif bucket.get_meta(_META_HIDDEN_EMPTY, false):
		bucket.visible = true
		bucket.remove_meta(_META_HIDDEN_EMPTY)


static func _sanitize_property_container(container: Control) -> bool:
	var has_visible := false
	for child in container.get_children():
		if child.get_meta(_META_HIDDEN_CHROME, false):
			if child is Control:
				(child as Control).visible = false
			continue
		if child is EditorProperty:
			var prop := child as EditorProperty
			if _is_hidden_base_property(prop):
				_mark_chrome_hidden(prop)
			elif prop.visible:
				has_visible = true
			continue
		if child.get_class() == "EditorInspectorSection":
			if _sanitize_inspector_section(child as Control):
				has_visible = true
			continue
		if child is VBoxContainer:
			if _sanitize_property_container(child as Control):
				has_visible = true
			continue
		if child is Control and not (child is Timer):
			if (child as Control).visible:
				has_visible = true
	if not has_visible:
		container.visible = false
		container.set_meta(_META_HIDDEN_EMPTY, true)
	elif container.get_meta(_META_HIDDEN_EMPTY, false):
		container.visible = true
		container.remove_meta(_META_HIDDEN_EMPTY)
	return has_visible


static func _sanitize_inspector_section(section: Control) -> bool:
	var tip := String(section.tooltip_text)
	if tip == "Resource" or tip == "资源":
		_mark_chrome_hidden(section)
		return false
	var has_visible := false
	for child in section.get_children():
		if child is Timer:
			continue
		if child is VBoxContainer:
			# A collapsed EditorInspectorSection sets its inner VBoxContainer.visible = false
			# while leaving its EditorProperty children with visible = true; inspect children
			# directly so valid collapsed sections are preserved while empty ones are hidden.
			for item in child.get_children():
				if item.get_meta(_META_HIDDEN_CHROME, false):
					if item is Control:
						(item as Control).visible = false
					continue
				if item is EditorProperty:
					var prop := item as EditorProperty
					if _is_hidden_base_property(prop):
						_mark_chrome_hidden(prop)
					elif prop.visible:
						has_visible = true
				elif item.get_class() == "EditorInspectorSection":
					if _sanitize_inspector_section(item as Control):
						has_visible = true
				elif item is VBoxContainer:
					if _sanitize_property_container(item as Control):
						has_visible = true
				elif item is Control and (item as Control).visible:
					has_visible = true
		elif child is EditorProperty:
			var prop := child as EditorProperty
			if _is_hidden_base_property(prop):
				_mark_chrome_hidden(prop)
			elif prop.visible:
				has_visible = true
	if not has_visible:
		section.visible = false
		section.set_meta(_META_HIDDEN_EMPTY, true)
	elif section.get_meta(_META_HIDDEN_EMPTY, false):
		section.visible = true
		section.remove_meta(_META_HIDDEN_EMPTY)
	return has_visible


static func _category_class_name(category: Node) -> String:
	if not (category is Control):
		return ""
	var tip := String((category as Control).tooltip_text)
	if tip.begins_with("class|"):
		var parts := tip.split("|")
		if parts.size() >= 2:
			return parts[1]
	return ""


static func _is_hidden_base_property(prop: EditorProperty) -> bool:
	var prop_name: StringName = prop.get_edited_property()
	if _HIDDEN_BASE_PROPERTIES.has(prop_name):
		return true
	var tip := String(prop.tooltip_text)
	return tip.begins_with("property|Resource|") or tip.begins_with("internal_property|RefCounted|")


static func _mark_chrome_hidden(node: Node) -> void:
	if node is Control:
		(node as Control).visible = false
	node.set_meta(_META_HIDDEN_CHROME, true)


func commit_pending_edits() -> void:
	var config := _find_transition_configuration(inspector)
	if is_instance_valid(config) and config.has_method("commit_pending_edits"):
		config.call("commit_pending_edits")


func refresh_tags() -> void:
	var config := _find_transition_configuration(inspector)
	if is_instance_valid(config) and config.has_method("refresh_tags"):
		config.call("refresh_tags")


func refresh_input_map() -> void:
	var config := _find_transition_configuration(inspector)
	if is_instance_valid(config) and config.has_method("refresh_input_map"):
		config.call("refresh_input_map")


func _find_transition_configuration(node: Node) -> Control:
	if not is_instance_valid(node):
		return null
	if node is Control and (node.name == "TransitionConfiguration" or (node.has_method("commit_pending_edits") and node.has_method("refresh_tags"))):
		return node as Control
	for child in node.get_children():
		var found := _find_transition_configuration(child)
		if is_instance_valid(found):
			return found
	return null


func _release_embedded_preview_controls(node: Node) -> void:
	if not is_instance_valid(node):
		return
	if node.has_method("release_camera"):
		node.call("release_camera")
	elif node.has_method("release_controls"):
		node.call("release_controls")
	for child in node.get_children():
		_release_embedded_preview_controls(child)


func dispose() -> void:
	if _disposed:
		return
	_disposed = true
	if is_instance_valid(owner_editor) and not owner_editor.is_queued_for_deletion() \
			and owner_editor.is_inside_tree() and owner_editor.has_method("park_transition_viewer"):
		owner_editor.park_transition_viewer()
	if is_instance_valid(inspector) and not inspector.is_queued_for_deletion():
		inspector.edit(null)
	_owns_cache.clear()
	_history.clear()
	_history_index = -1
	_header_key.clear()
	_resource = null
	inspection_context = null
	owner_editor = null


func _exit_tree() -> void:
	# Do NOT wipe inspector state on transient reparenting (EXIT_TREE -> ENTER_TREE).
	# Destructive cleanup only happens on explicit dispose(), queue_free(), or PREDELETE.
	if _disposed or is_queued_for_deletion():
		dispose()
