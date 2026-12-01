@tool
extends PanelContainer
## Embedded configuration tab over the workspace's existing resource drafts.
## The document window owns visibility, focus, shortcuts and panel placement.

const WorkspaceTheme = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")
const Copy = preload("res://addons/projectx_fsm/editor/document_copy.gd")
const State = preload("res://addons/projectx_fsm/resources/state.gd")
const Action = preload("res://addons/projectx_fsm/resources/action_clip.gd")
const Transition = preload("res://addons/projectx_fsm/resources/transition.gd")

signal save_requested(owner: Control)
signal undo_requested(owner: Control, redo: bool)
signal inspection_requested(owner: Control, resource: Resource, context: Resource)
signal inspection_changed
signal reveal_requested

var owner_editor: Control
var inspection_context: Resource
var inspector: EditorInspector
var is_building_inspector: bool = false
var search_field: LineEdit

var _resource: Resource
var _history: Array[Dictionary] = []
var _history_index: int = -1
var _history_navigation: bool = false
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


func _init() -> void:
	name = "FsmPropertyPanel"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL


func _ready() -> void:
	_ensure_ui()


func _ensure_ui() -> void:
	if is_instance_valid(inspector): return
	theme = WorkspaceTheme.workspace()
	add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.BG, Color.TRANSPARENT, 0))
	var margin := MarginContainer.new()
	margin.name = "PropertyPanelMargin"
	for side in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 12)
	add_child(margin)
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 10)
	margin.add_child(content)
	var toolbar := HFlowContainer.new()
	toolbar.add_theme_constant_override("h_separation", 6)
	content.add_child(toolbar)
	_back_button = _button(toolbar, "返回上级", "BackResource", _go_back)
	_back_button.tooltip_text = "返回此前查看的资源配置。"
	_save_button = _button(toolbar, "保存 FSM", "SaveProperties", _save)
	_save_button.theme_type_variation = "TimelinePrimaryButton"
	_save_button.tooltip_text = "保存所属文档（Ctrl+S）。"
	_undo_button = _button(toolbar, "撤销", "UndoProperties", func() -> void: _undo(false))
	_undo_button.tooltip_text = "撤销当前文档的编辑（Ctrl+Z）。"
	_redo_button = _button(toolbar, "重做", "RedoProperties", func() -> void: _undo(true))
	_redo_button.tooltip_text = "重做当前文档的编辑（Ctrl+Y / Ctrl+Shift+Z）。"
	_heading = Label.new()
	_heading.name = "PropertyHeading"
	_heading.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_heading.theme_type_variation = "TimelineTitle"
	_heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(_heading)
	_context_label = Label.new()
	_context_label.name = "PropertyContext"
	_context_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_context_label.theme_type_variation = "TimelineMutedLabel"
	_context_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(_context_label)
	search_field = LineEdit.new()
	search_field.name = "PropertySearch"
	search_field.placeholder_text = "搜索配置属性…"
	search_field.clear_button_enabled = true
	content.add_child(search_field)
	# This factory only configures a new inspector and its local search filter.
	# It does not hook resource navigation into Godot's main Inspector dock.
	inspector = EditorInspector.create_default_inspector(search_field)
	inspector.name = "FsmPropertyInspector"
	inspector.size_flags_vertical = Control.SIZE_EXPAND_FILL
	inspector.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inspector.follow_focus = false
	inspector.resource_selected.connect(_on_resource_selected)
	content.add_child(inspector)
	_status = Label.new()
	_status.name = "PropertyStatus"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.visible = false
	content.add_child(_status)
	_sync_header()


func _button(parent: Control, text: String, button_name: String, action: Callable) -> Button:
	var button := Button.new()
	button.name = button_name
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.pressed.connect(action)
	parent.add_child(button)
	return button


func inspect_resource(owner: Control, resource: Resource, context: Resource = null, show_panel: bool = true) -> void:
	_ensure_ui()
	if not is_instance_valid(owner) or resource == null: return
	var changed_owner: bool = owner_editor != owner
	var changed_context: bool = changed_owner or inspection_context != context
	var changed_resource: bool = _resource != resource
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
	if changed_context or inspector.get_edited_object() != resource:
		if is_instance_valid(owner_editor) and owner_editor.has_method("park_transition_viewer"):
			owner_editor.park_transition_viewer()
		is_building_inspector = true
		if changed_context: inspector.edit(null)
		inspector.edit(resource)
		is_building_inspector = false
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
	if is_instance_valid(inspector): inspector._edit_request_change(_resource, "")


func set_status(message: String, is_error: bool = false) -> void:
	if not is_instance_valid(_status): return
	_status.text = message
	_status.visible = not message.is_empty()
	_status.add_theme_color_override("font_color", WorkspaceTheme.CONFLICT if is_error else WorkspaceTheme.MUTED)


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
	if is_instance_valid(owner_editor): save_requested.emit(owner_editor)


func _undo(redo: bool) -> void:
	if is_instance_valid(owner_editor): undo_requested.emit(owner_editor, redo)


func clear_owner(owner: Control) -> void:
	if owner_editor != owner: return
	owner_editor = null
	_clear_target()


func _clear_target() -> void:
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
	if _resource == null: return "选择状态以配置属性"
	var kind := "属性配置"
	if _resource is State:
		kind = ["State 配置", "状态别名配置", "导管配置", "2D 动画混合状态配置"][_resource.kind] if _resource.kind in [0, 1, 2, 3] else "State 配置"
	elif _resource is Action: kind = "动作配置"
	elif _resource is Transition: return "转换配置"
	var display_name = _read(_resource, &"display_name")
	if _resource is State:
		var state_label: String = String(display_name) if display_name != null and not String(display_name).is_empty() else "未命名状态"
		return kind + " · " + state_label
	var identifier = _read(_resource, &"id")
	var label: String = String(display_name) if display_name != null and not String(display_name).is_empty() else String(identifier) if identifier != null else _resource.resource_name
	return kind + (" · " + label if not label.is_empty() else "")


func _sync_header() -> void:
	if not is_instance_valid(_heading): return
	var path: String = owner_editor.document_file() if is_instance_valid(owner_editor) and owner_editor.has_method("document_file") else ""
	var profile: Resource = _read(owner_editor, &"entity_profile") as Resource if is_instance_valid(owner_editor) else null
	var object_name: String = String(profile.display_name) if profile != null else ""
	var dirty: bool = bool(_read(owner_editor, &"dirty")) if is_instance_valid(owner_editor) else false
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


func _read(object: Object, property_name: StringName) -> Variant:
	if object == null: return null
	for property in object.get_property_list():
		if property.name == property_name: return object.get(property_name)
	return null


func _exit_tree() -> void:
	if is_instance_valid(owner_editor) and owner_editor.has_method("park_transition_viewer"):
		owner_editor.park_transition_viewer()
	if is_instance_valid(inspector): inspector.edit(null)
	_owns_cache.clear()
	_history.clear()
	_resource = null
	inspection_context = null
	owner_editor = null
