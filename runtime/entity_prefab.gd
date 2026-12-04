@tool
class_name PXEntityPrefab
extends Node3D
## Scene-owned authoring data and per-instance runtime assembly.
## Only entity_profile is serialized; the Inspector fields below are proxies.

const Profile = preload("res://addons/projectx_fsm/resources/entity_profile.gd")
const VisualProfile = preload("res://addons/projectx_fsm/resources/visual_profile.gd")
const BlendConfig = preload("res://addons/projectx_fsm/resources/animation_blend_config.gd")
const Definition = preload("res://addons/projectx_fsm/resources/fsm_definition.gd")
const Graph = preload("res://addons/projectx_blueprint/graph_definition.gd")
const Schema = preload("res://addons/projectx_blueprint/blackboard_schema.gd")
const Controller = preload("res://addons/projectx_fsm/runtime/entity_controller.gd")
const Rig = preload("res://addons/projectx_fsm/animation/profile_character_rig.gd")
const Registry = preload("res://addons/projectx_blueprint/registry.gd")
const Types = preload("res://addons/projectx_blueprint/types.gd")
const AUTHORING_FIELDS: Array[StringName] = [&"display_name", &"model_scene", &"animation_libraries", &"animation_sources",
	&"animation_blend_config", &"visual_offset", &"visual_rotation_y", &"visual_scale", &"fsm_definition", &"object_blueprint", &"blackboard_schema"]

signal context_created(entity_context: RefCounted)
signal execution_failed(message: String)

@export_storage var entity_profile: Profile = _new_profile():
	set(value):
		entity_profile = value
		if not _runtime_initialized: _visual_built = false
		_watch_resources()
		_sync_blend_config()
		_queue_preview_refresh()

@export_group("对象")
@export var display_name: String:
	get: return entity_profile.display_name if entity_profile != null else "对象预制体"
	set(value):
		_ensure_profile().display_name = value
		_authoring_changed()

@export_group("模型与动画")
@export var model_scene: PackedScene:
	get: return entity_profile.visual_profile.visual_scene if _has_visual() else null
	set(value):
		_ensure_visual().visual_scene = value
		_authoring_changed()
@export var animation_libraries: Dictionary[StringName, AnimationLibrary]:
	get: return entity_profile.visual_profile.animation_libraries if _has_visual() else {}
	set(value):
		_ensure_visual().animation_libraries = value
		_authoring_changed()
@export var animation_sources: Array[PackedScene]:
	get: return entity_profile.visual_profile.animation_sources if _has_visual() else []
	set(value):
		_ensure_visual().animation_sources = value
		_authoring_changed()
@export var animation_blend_config: BlendConfig:
	get: return entity_profile.visual_profile.animation_blend_config if _has_visual() else null
	set(value):
		_ensure_visual().animation_blend_config = value
		_watch_resources()
		_sync_blend_config()
		_authoring_changed()
@export var visual_offset: Vector3:
	get: return entity_profile.visual_profile.visual_offset if _has_visual() else Vector3.ZERO
	set(value):
		_ensure_visual().visual_offset = value
		_authoring_changed()
@export var visual_rotation_y: float:
	get: return entity_profile.visual_profile.visual_rotation_y if _has_visual() else PI
	set(value):
		_ensure_visual().visual_rotation_y = value
		_authoring_changed()
@export var visual_scale: Vector3:
	get: return entity_profile.visual_profile.visual_scale if _has_visual() else Vector3.ONE
	set(value):
		_ensure_visual().visual_scale = value
		_authoring_changed()

@export_group("行为绑定")
@export var fsm_definition: Definition:
	get: return entity_profile.fsm if entity_profile != null else null
	set(value):
		_ensure_profile().fsm = value
		_authoring_changed()
@export var object_blueprint: Graph:
	get: return entity_profile.object_blueprint if entity_profile != null else null
	set(value):
		_ensure_profile().object_blueprint = value
		_authoring_changed()
@export var blackboard_schema: Schema:
	get: return entity_profile.blackboard_schema if entity_profile != null else null
	set(value):
		_ensure_profile().blackboard_schema = value
		_authoring_changed()

@export_group("能力与运行")
## Paths are relative to this prefab root, not the generated controller.
@export var capability_paths: Dictionary[StringName, NodePath] = {}
@export var autostart: bool = true
@export var automatic_physics: bool = true:
	set(value):
		automatic_physics = value
		if is_instance_valid(controller): controller.automatic_physics = value
@export var automatic_frame: bool = true:
	set(value):
		automatic_frame = value
		if is_instance_valid(controller): controller.automatic_frame = value
@export var playback_speed_scale: float = 1.0:
	set(value):
		playback_speed_scale = value
		if is_instance_valid(controller): controller.playback_speed_scale = value

var controller: Controller
var fsm: Node:
	get: return controller.fsm if is_instance_valid(controller) else null
var context: RefCounted:
	get: return controller.context if is_instance_valid(controller) else null
var blueprint_host: RefCounted:
	get: return controller.blueprint_host if is_instance_valid(controller) else null
var visual_instance: Node3D:
	get: return _rig.model if is_instance_valid(_rig) else null
var animation_player: AnimationPlayer:
	get: return _rig.player if is_instance_valid(_rig) else null
var animation_adapter: Node:
	get: return _rig.adapter if is_instance_valid(_rig) else null
var last_error: String = ""
var _rig: Node3D
var _visual_built: bool = false
var _preview_queued: bool = false
var _runtime_initialized: bool = false
var _initializing: bool = false
var _reporting_error: bool = false
var _watched_resources: Array[Resource] = []
var _action_validator := Registry.new()
var _actions: Dictionary = {}
var _feedback_types: Dictionary = {}
var _capabilities: Dictionary = {}
var _pending_feedback: Dictionary = {}


static func _new_profile() -> Profile:
	var profile := Profile.new()
	profile.resource_local_to_scene = true
	profile.display_name = "对象预制体"
	profile.blackboard_schema = Schema.new()
	profile.blackboard_schema.resource_local_to_scene = true
	profile.visual_profile = VisualProfile.new()
	profile.visual_profile.resource_local_to_scene = true
	return profile


func _validate_property(property: Dictionary) -> void:
	if StringName(property.name) in AUTHORING_FIELDS:
		property.usage &= ~PROPERTY_USAGE_STORAGE


func _ready() -> void:
	_ensure_profile()
	_watch_resources()
	if Engine.is_editor_hint():
		refresh_preview()
	elif autostart:
		start()


func get_entity_profile() -> Profile:
	return _ensure_profile()


func apply_entity_profile(profile: Resource) -> bool:
	if profile == null or not profile is Profile: return _fail("预制体需要 PXEntityProfile 配置")
	if _runtime_initialized: return _fail("运行实例的配置已初始化；请重新实例化以应用配置")
	entity_profile = profile
	notify_property_list_changed()
	if is_inside_tree() and Engine.is_editor_hint(): refresh_preview()
	return true


func _ensure_profile() -> Profile:
	if entity_profile == null: entity_profile = _new_profile()
	return entity_profile


func _has_visual() -> bool:
	return entity_profile != null and entity_profile.visual_profile != null


func _ensure_visual() -> VisualProfile:
	var profile := _ensure_profile()
	if profile.visual_profile == null:
		profile.visual_profile = VisualProfile.new()
		profile.visual_profile.resource_local_to_scene = true
	return profile.visual_profile


func _authoring_changed() -> void:
	if not _runtime_initialized: _visual_built = false
	if entity_profile != null: entity_profile.emit_changed()
	_queue_preview_refresh()
	if Engine.is_editor_hint() and is_inside_tree(): update_configuration_warnings()


func _watch_resources() -> void:
	for resource in _watched_resources:
		if is_instance_valid(resource) and resource.changed.is_connected(_on_authoring_resource_changed):
			resource.changed.disconnect(_on_authoring_resource_changed)
	_watched_resources.clear()
	if entity_profile == null: return
	_watch(entity_profile)
	if not _has_visual(): return
	_watch(entity_profile.visual_profile)
	_watch(entity_profile.visual_profile.animation_blend_config)
	for library in entity_profile.visual_profile.animation_libraries.values(): _watch(library)
	for source in entity_profile.visual_profile.animation_sources: _watch(source)


func _watch(resource: Resource) -> void:
	if resource == null or _watched_resources.has(resource): return
	_watched_resources.append(resource)
	resource.changed.connect(_on_authoring_resource_changed)


func _on_authoring_resource_changed() -> void:
	_watch_resources()
	_sync_blend_config()
	_queue_preview_refresh()


func _sync_blend_config() -> void:
	if is_instance_valid(animation_adapter) and animation_adapter.has_method("set_blend_config"):
		var config: BlendConfig = entity_profile.visual_profile.animation_blend_config if _has_visual() else null
		animation_adapter.set_blend_config(config)


func _queue_preview_refresh() -> void:
	if not Engine.is_editor_hint() or not is_inside_tree() or _preview_queued: return
	_preview_queued = true
	call_deferred("_refresh_queued_preview")


func _refresh_queued_preview() -> void:
	if not _preview_queued: return
	_preview_queued = false
	if is_inside_tree() and Engine.is_editor_hint(): refresh_preview()


## Editor preview never creates a controller or executes a graph/behavior.
func refresh_preview() -> bool:
	if not is_inside_tree(): return false
	if _runtime_initialized: return _fail("运行中的预制体不能重建预览")
	_preview_queued = false
	var built := _build_visual()
	if Engine.is_editor_hint(): update_configuration_warnings()
	return built


func _build_visual() -> bool:
	_clear_visual()
	last_error = ""
	if not _has_visual() or entity_profile.visual_profile.visual_scene == null:
		_visual_built = true
		return true
	var source: PackedScene = entity_profile.visual_profile.visual_scene
	if not scene_file_path.is_empty() and source.resource_path == scene_file_path:
		return _fail("模型场景不能引用预制体自身")
	_rig = Rig.new()
	_rig.name = "__PXVisual"
	_rig.allow_static_model = true
	_rig.profile = entity_profile.visual_profile
	_rig.rotation.y = entity_profile.visual_profile.visual_rotation_y
	add_child(_rig, false, Node.INTERNAL_MODE_BACK)
	if not _rig.build():
		var message: String = _rig.last_error
		_clear_visual()
		return _fail(message)
	_visual_built = true
	return true


func _clear_visual() -> void:
	_visual_built = false
	if is_instance_valid(_rig):
		remove_child(_rig)
		_rig.free()
	_rig = null


func register_action(id: StringName, inputs: Dictionary, handler: Callable, optional_defaults: Dictionary = {}) -> bool:
	if _runtime_initialized: return false
	var ok := _action_validator.register_action(id, inputs, handler, optional_defaults) if not optional_defaults.is_empty() else _action_validator.register_action(id, inputs, handler)
	if not ok: return false
	_actions[id] = {"inputs": inputs.duplicate(true), "handler": handler, "defaults": optional_defaults.duplicate(true)}
	return true


func register_feedback(key: StringName, value_type: int) -> bool:
	if _runtime_initialized or key.is_empty() or value_type not in Types.SUPPORTED or _feedback_types.has(key): return false
	_feedback_types[key] = value_type
	return true


func bind_capability(key: StringName, capability: Object) -> bool:
	if _runtime_initialized or key.is_empty() or key == &"blueprints" or not is_instance_valid(capability) or _capabilities.has(key): return false
	_capabilities[key] = capability
	return true


func initialize() -> bool:
	if Engine.is_editor_hint(): return _fail("编辑器预览不创建运行实例")
	if _runtime_initialized: return true
	if _initializing: return _fail("不能重入预制体装配")
	if not is_inside_tree(): return _fail("请先将预制体加入场景树")
	_initializing = true
	var initialized := _initialize_runtime()
	_initializing = false
	return initialized


func _initialize_runtime() -> bool:
	_ensure_profile()
	if not _visual_built and not _build_visual(): return false
	_sync_blend_config()
	if animation_adapter == null and _has_animation_bindings():
		return _fail("FSM 包含动画绑定，但预制体未提供骨架动画适配器")
	var capabilities := _capabilities.duplicate()
	for key in capability_paths:
		var node := get_node_or_null(capability_paths[key])
		if key.is_empty() or key == &"blueprints" or node == null: return _fail("预制体能力节点无效：" + String(key))
		if capabilities.has(key) and capabilities[key] != node: return _fail("重复的预制体能力：" + String(key))
		capabilities[key] = node
	if animation_adapter != null:
		if capabilities.has(&"animation") and capabilities[&"animation"] != animation_adapter:
			return _fail("预制体动画能力重复绑定")
		capabilities[&"animation"] = animation_adapter
	controller = Controller.new()
	controller.name = "__PXController"
	controller.entity_profile = entity_profile
	controller.autostart = false
	controller.automatic_physics = automatic_physics
	controller.automatic_frame = automatic_frame
	controller.playback_speed_scale = playback_speed_scale
	controller.execution_failed.connect(_on_execution_failed)
	controller.context_created.connect(func(created: RefCounted) -> void: context_created.emit(created))
	for id in _actions: controller.register_action(id, _actions[id].inputs, _actions[id].handler, _actions[id].get("defaults", {}))
	for key in _feedback_types: controller.register_feedback(key, _feedback_types[key])
	add_child(controller, false, Node.INTERNAL_MODE_BACK)
	if not controller.initialize(capabilities, animation_adapter):
		var message: String = controller.last_error
		remove_child(controller)
		controller.free()
		controller = null
		last_error = message
		return false
	_runtime_initialized = true
	last_error = ""
	return true


func _has_animation_bindings() -> bool:
	if entity_profile == null or entity_profile.fsm == null: return false
	for state in entity_profile.fsm.states:
		if state != null and (state.blend_space != null or (state.action != null and not state.action.animation_name.is_empty())): return true
	return false


func start(feedback: Dictionary = {}) -> bool:
	if not initialize(): return false
	var values := _pending_feedback.duplicate(true)
	values.merge(feedback, true)
	var started := controller.start(values)
	if not started: last_error = controller.last_error
	else: last_error = ""
	return started


func stop(reason: StringName = &"stopped") -> void:
	if is_instance_valid(controller): controller.stop(reason)


func step(delta: float, feedback: Dictionary = {}, events: Array[StringName] = [], pressed_inputs: Array[StringName] = []) -> bool:
	return is_instance_valid(controller) and controller.step(delta, feedback, events, pressed_inputs)


func frame(delta: float) -> bool:
	return is_instance_valid(controller) and controller.frame(delta)


func set_feedback(values: Dictionary) -> bool:
	if is_instance_valid(controller) and controller.context != null: return controller.set_feedback(values)
	for key in values:
		if not Types.identifier(key): return _fail("无效的预制体反馈名称：" + str(key))
		if _feedback_types.has(StringName(key)) and not Types.matches(values[key], _feedback_types[StringName(key)]):
			return _fail("预制体反馈类型不匹配：" + String(key))
	_pending_feedback.merge(values.duplicate(true), true)
	return true


func send_event(event: StringName, payload: Dictionary = {}, execution_id: int = 0) -> bool:
	return is_instance_valid(controller) and controller.send_event(event, payload, execution_id)


func press_input(action: StringName) -> bool:
	return is_instance_valid(controller) and controller.press_input(action)


func set_playback_speed_scale(scale: float) -> bool:
	if not is_finite(scale) or scale < 0.0:
		return _fail("播放倍率必须为非负有限值")
	playback_speed_scale = scale
	return true


func get_playback_speed_scale() -> float:
	return controller.get_playback_speed_scale() if is_instance_valid(controller) else playback_speed_scale


func set_action_playback_speed(speed: float) -> bool:
	if not is_finite(speed) or speed < 0.0:
		return _fail("动作播放倍率必须为非负有限值")
	return is_instance_valid(controller) and controller.set_action_playback_speed(speed)


func send_blueprint_event(event: StringName, payload: Dictionary = {}, target_execution: int = 0, expected_session: int = -1, target_activation: int = 0) -> bool:
	return is_instance_valid(controller) and controller.send_blueprint_event(event, payload, target_execution, expected_session, target_activation)


func _process(_delta: float) -> void:
	if is_instance_valid(_rig): _rig.update_visuals()


func _exit_tree() -> void:
	stop(&"prefab_released")
	for resource in _watched_resources:
		if is_instance_valid(resource) and resource.changed.is_connected(_on_authoring_resource_changed):
			resource.changed.disconnect(_on_authoring_resource_changed)
	_watched_resources.clear()


func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	if entity_profile == null:
		warnings.append("对象预制体缺少配置")
	else:
		warnings.append_array(entity_profile.validate())
	if not last_error.is_empty(): warnings.append(last_error)
	return warnings


func _on_execution_failed(message: String) -> void:
	_fail(message)


func _fail(message: String) -> bool:
	if last_error == message: return false
	last_error = message
	if not Engine.is_editor_hint() and not _reporting_error:
		_reporting_error = true
		execution_failed.emit(message)
		_reporting_error = false
	return false
