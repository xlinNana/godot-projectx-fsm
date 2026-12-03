@tool
extends VBoxContainer

const Track = preload("res://addons/projectx_fsm/resources/action_track.gd")
const Tag = preload("res://addons/projectx_fsm/resources/behaviors/action_tag.gd")
const Movement = preload("res://addons/projectx_fsm/resources/behaviors/movement_policy.gd")
const Blueprint = preload("res://addons/projectx_blueprint/interval_behavior.gd")
const TagBridge = preload("res://addons/projectx_fsm/editor/tag_bridge.gd")
const SystemState = preload("res://addons/projectx_fsm/resources/behaviors/system_state.gd")
const WorkspaceTheme = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")

## Register new interval behavior types here. Their exported fields are edited below.
const TYPES_BY_TRACK = {
	Track.Kind.BEHAVIOR: [
		{"label": "角色运动策略", "script": Movement, "defaults": {},
			"description": "按帧区间覆盖角色运动方式（事件输入移动、停止、强制位移或自定义 Root Motion）。"},
	],
	Track.Kind.STATE: [
		{"label": "系统状态", "script": SystemState, "defaults": {},
			"description": "按帧区间启用既定系统状态；结束或打断时自动释放。"},
	],
	Track.Kind.BLUEPRINT: [
		{"label": "运行蓝图", "script": Blueprint, "defaults": {},
			"description": "区间开始时启动动作蓝图并持续运行，结束或打断时自动终止清理。"},
	],
	Track.Kind.TAG: [
		{"label": "Tag标签", "script": Tag, "defaults": {},
			"description": "区间内激活项目级托管 Tag，供 FSM 条件与能力组件查询；结束或打断时自动释放。"},
	],
}

signal behavior_selected(behavior: Resource)
## The owning workbench routes nested resources into its own property window.
var resource_inspection: Callable
var _kind: int = Track.Kind.BEHAVIOR
var _behavior: Resource
var _description_label: Label
var _watched_resource: Resource
var _parameters: EditorInspector
var _disposed: bool = false


func _enter_tree() -> void:
	if _disposed:
		return
	_attach_watch()
	_refresh_description()
	if is_instance_valid(_parameters) and _behavior != null and _parameters.get_edited_object() != _behavior:
		_parameters.edit(_behavior)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		dispose()


static func behavior_name(behavior: Resource) -> String:
	if behavior == null: return ""
	if behavior is SystemState: return SystemState.state_name(behavior.state)
	if behavior is Movement: return Movement.mode_name(behavior.mode)
	if behavior is Tag: return TagBridge.behavior_label(behavior)
	var script: Script = behavior.get_script()
	if script == null: return behavior.resource_name
	for kind in TYPES_BY_TRACK:
		for entry in TYPES_BY_TRACK[kind]:
			if entry.script == script: return entry.label
	var script_name := String(script.get_global_name())
	return script.resource_path.get_file().get_basename() if script_name.is_empty() else script_name


static func behavior_description(behavior: Resource, track_kind: int = -1) -> String:
	if behavior == null:
		match track_kind:
			Track.Kind.STATE: return "未绑定系统状态，请在配置页选择系统状态。"
			Track.Kind.BLUEPRINT: return "未绑定动作蓝图，请在配置页绑定蓝图资源。"
			Track.Kind.TAG: return "未绑定托管 Tag，请在配置页选择项目 Tag。"
		return "未绑定区间行为，请在配置页选择需要执行的行为。"
	if behavior.has_method("brief_description"):
		var text := String(behavior.brief_description()).strip_edges()
		if not text.is_empty(): return text
	var label := behavior_name(behavior)
	return "自定义区间行为「%s」，在区间起止帧内持续生效，结束或打断时自动清理。" % label if not label.is_empty() else "自定义区间行为，在区间起止帧内持续生效，结束或打断时自动清理。"


func configure(kind: int, behavior: Resource, watch_resource: Resource = null) -> void:
	_clear_watch()
	_disposed = false
	_kind = kind
	_behavior = behavior
	var types: Array = TYPES_BY_TRACK.get(kind, [])
	var script: Script = behavior.get_script() if behavior != null else null
	var selected := -1
	for index in range(types.size()):
		if types[index].script == script:
			selected = index
			break
	var single_bound_type: bool = types.size() == 1 and selected == 0

	var heading := Label.new()
	heading.text = types[0].label if single_bound_type else ("系统状态" if kind == Track.Kind.STATE else "区间行为")
	heading.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_TITLE)
	add_child(heading)
	_description_label = Label.new()
	_description_label.name = "IntervalBehaviorDescription"
	_description_label.theme_type_variation = "TimelineMutedLabel"
	_description_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_description_label)
	_refresh_description()

	var type_row := HBoxContainer.new()
	type_row.name = "IntervalBehaviorTypeRow"
	type_row.add_theme_constant_override("separation", 8)
	var type_label := Label.new()
	type_label.text = "系统状态" if kind == Track.Kind.STATE else "行为类型"
	type_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	type_row.add_child(type_label)
	var options := OptionButton.new()
	options.name = "IntervalBehaviorType"
	options.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	options.clip_text = true
	options.tooltip_text = "状态轨道只标记既定系统状态。" if kind == Track.Kind.STATE else "选择需要配置参数的逻辑行为。"
	type_row.add_child(options)
	add_child(type_row)
	for index in range(types.size()):
		options.add_item(types[index].label)
		options.set_item_tooltip(index, types[index].get("description", ""))
	if selected < 0:
		selected = options.item_count
		var current := "请选择行为"
		var current_name := behavior_name(behavior)
		if not current_name.is_empty(): current = "已绑定 · %s" % current_name
		options.add_item(current)
		options.set_item_disabled(selected, true)
	options.select(selected)
	# Fixed single-type tracks select their concrete function directly in the
	# parameter editor below (matching State tracks). Keep the type selector
	# available for missing/legacy bindings or tracks with multiple types.
	type_row.visible = not single_bound_type
	options.visible = not single_bound_type
	options.disabled = types.is_empty() or single_bound_type or (kind == Track.Kind.TAG and not TagBridge.is_available())
	options.item_selected.connect(func(index: int) -> void:
		if index == selected or index >= types.size(): return
		if kind == Track.Kind.TAG and not TagBridge.is_available(): return
		var entry: Dictionary = types[index]
		var replacement: Resource = entry.script.new()
		for field in entry.defaults:
			replacement.set(field, entry.defaults[field])
		if kind == Track.Kind.TAG:
			replacement.managed = true
		behavior_selected.emit(replacement))

	_watched_resource = watch_resource
	_attach_watch()
	if behavior != null and Engine.is_editor_hint():
		_parameters = EditorInspector.new()
		_parameters.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		_parameters.follow_focus = false
		_parameters.focus_mode = Control.FOCUS_NONE
		_parameters.property_edited.connect(func(_property: String) -> void: _refresh_description())
		_parameters.resource_selected.connect(func(resource: Resource, _path: String) -> void:
			if resource_inspection.is_valid(): resource_inspection.call(resource)
			else: EditorInterface.edit_resource(resource))
		add_child(_parameters)
		_parameters.edit.call_deferred(behavior)
	add_child(HSeparator.new())


func _refresh_description() -> void:
	if is_queued_for_deletion():
		return
	if is_instance_valid(_description_label):
		_description_label.text = behavior_description(_behavior, _kind)


func _attach_watch() -> void:
	if _watched_resource != null and is_instance_valid(_watched_resource) \
			and _watched_resource.has_signal("changed") \
			and not _watched_resource.changed.is_connected(_refresh_description):
		_watched_resource.changed.connect(_refresh_description)


func _detach_watch() -> void:
	if _watched_resource != null and is_instance_valid(_watched_resource) \
			and _watched_resource.changed.is_connected(_refresh_description):
		_watched_resource.changed.disconnect(_refresh_description)


func _clear_watch() -> void:
	_detach_watch()
	_watched_resource = null


func dispose() -> void:
	if _disposed:
		return
	_disposed = true
	_clear_watch()
	if is_instance_valid(_parameters) and not _parameters.is_queued_for_deletion():
		_parameters.edit(null)


func _exit_tree() -> void:
	# Preserve _watched_resource across transient reparenting so _enter_tree()
	# reconnects it cleanly; only clear on dispose() / deletion.
	if _disposed or is_queued_for_deletion():
		dispose()
	else:
		_detach_watch()
