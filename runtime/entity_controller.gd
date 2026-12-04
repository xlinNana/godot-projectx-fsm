class_name PXEntityController
extends Node
## Per-entity assembly and lifecycle. Physics bodies and business capabilities
## remain scene components; this node owns the FSM/blueprint clocks and data.

const Profile = preload("res://addons/projectx_fsm/resources/entity_profile.gd")
const Runner = preload("res://addons/projectx_fsm/runtime/fsm_runner.gd")
const Context = preload("res://addons/projectx_fsm/runtime/context.gd")
const Host = preload("res://addons/projectx_blueprint/host.gd")
const Registry = preload("res://addons/projectx_blueprint/registry.gd")
const Types = preload("res://addons/projectx_blueprint/types.gd")
const AnimationAdapter = preload("res://addons/projectx_fsm/runtime/skeleton_animation_adapter.gd")

signal context_created(entity_context: RefCounted)
signal execution_failed(message: String)

@export var entity_profile: Profile
@export var autostart: bool = true
@export var automatic_physics: bool = true
@export var automatic_frame: bool = true
@export var playback_speed_scale: float = 1.0:
	set(value):
		playback_speed_scale = value
		if is_instance_valid(fsm):
			fsm.playback_speed_scale = value
## Paths are relative to this controller and belong to the scene, not a template.
@export var capability_paths: Dictionary[StringName, NodePath] = {}

var fsm: Runner
var context: Context
var blueprint_host: RefCounted
var last_error: String = ""
var _registry := Registry.new()
var _capabilities: Dictionary = {}
var _feedback_types: Dictionary = {}
var _profile: Profile
var _initialized: bool = false
var _operation: StringName
var _inside_runner: bool = false
var _stop_requested: bool = false
var _requested_reason: StringName = &"stopped"
var _reporting_error: bool = false


func _ready() -> void:
	if autostart and (fsm == null or not fsm.running): start()
	elif fsm != null and fsm.running: preload("res://addons/projectx_blueprint/debug/runtime_monitor.gd").attach(self)


func register_action(id: StringName, inputs: Dictionary, handler: Callable, optional_defaults: Dictionary = {}) -> bool:
	if _initialized: return false
	return _registry.register_action(id, inputs, handler, optional_defaults) if not optional_defaults.is_empty() else _registry.register_action(id, inputs, handler)


func register_feedback(key: StringName, value_type: int) -> bool:
	if _initialized or key.is_empty() or value_type not in Types.SUPPORTED or _feedback_types.has(key): return false
	_feedback_types[key] = value_type
	return true


func bind_capability(key: StringName, capability: Object) -> bool:
	if _initialized or key.is_empty() or key == &"blueprints" or not is_instance_valid(capability) or _capabilities.has(key): return false
	_capabilities[key] = capability
	return true


func initialize(capabilities: Dictionary = {}, animation_adapter: Node = null) -> bool:
	if _initialized: return true
	last_error = ""
	if entity_profile == null: return _fail("Entity controller requires an entity profile")
	if animation_adapter != null and (not is_instance_valid(animation_adapter) or not animation_adapter is AnimationAdapter):
		return _fail("Unsupported entity animation adapter")
	var errors := entity_profile.validate()
	if not errors.is_empty(): return _fail("; ".join(errors))
	var feedback_error := validate_feedback()
	if not feedback_error.is_empty(): return _fail(feedback_error)
	var bound := _capabilities.duplicate()
	for key in capabilities:
		if not Types.identifier(key) or key == &"blueprints" or not capabilities[key] is Object or not is_instance_valid(capabilities[key]): return _fail("Invalid entity capability: " + str(key))
		if bound.has(key) and bound[key] != capabilities[key]: return _fail("Duplicate entity capability: " + String(key))
		bound[key] = capabilities[key]
	for key in capability_paths:
		if key.is_empty(): return _fail("Capability name is required")
		var node := get_node_or_null(capability_paths[key])
		if node == null or key == &"blueprints": return _fail("Missing capability node: " + String(key))
		if bound.has(key) and bound[key] != node: return _fail("Duplicate entity capability: " + String(key))
		bound[key] = node
	# Snapshot behavior only. Presentation contains shared meshes and animations
	# and is never copied or instantiated by the behavior controller.
	_profile = entity_profile.duplicate() as Profile
	_profile.fsm = entity_profile.fsm.duplicate_deep(Resource.DEEP_DUPLICATE_ALL)
	if entity_profile.object_blueprint != null: _profile.object_blueprint = entity_profile.object_blueprint.duplicate(true)
	if entity_profile.blackboard_schema != null: _profile.blackboard_schema = entity_profile.blackboard_schema.duplicate(true)
	_capabilities = bound
	if animation_adapter != null:
		var typed_adapter := animation_adapter as AnimationAdapter
		if typed_adapter.blend_config == null and entity_profile.visual_profile != null and entity_profile.visual_profile.animation_blend_config != null:
			typed_adapter.set_blend_config(entity_profile.visual_profile.animation_blend_config)
		_register_builtin_animation_actions(typed_adapter)
	fsm = Runner.new()
	fsm.name = "FSM"
	fsm.automatic_physics = false
	fsm.animation_adapter = animation_adapter
	fsm.playback_speed_scale = playback_speed_scale
	fsm.execution_failed.connect(_on_runner_failed)
	add_child(fsm)
	if _profile.blackboard_schema != null:
		var graphs := {}
		for graph in _profile.blueprint_graphs():
			graphs[graph.graph_id] = graph
		blueprint_host = Host.new()
		if not blueprint_host.configure(fsm, _profile.blackboard_schema, graphs, _registry):
			var message: String = blueprint_host.last_error
			blueprint_host = null
			remove_child(fsm)
			fsm.free()
			fsm = null
			return _fail(message)
	_initialized = true
	return true


func _register_builtin_animation_actions(adapter: AnimationAdapter) -> void:
	if adapter == null or _registry.has_action(&"play_animation"):
		return
	var inputs: Dictionary = Registry.play_animation_input_schema()
	var optional_defaults: Dictionary = Registry.play_animation_default_inputs()
	var handler := func(args: Dictionary, _identity: Dictionary) -> bool:
		if not is_instance_valid(adapter):
			return false
		var anim_name := StringName(str(args.get("animation_name", "")))
		var looping := bool(args.get("looping", false))
		var speed := float(args.get("speed", 1.0))
		var blend_override := {}
		var blend_seconds := float(args.get("blend_seconds", -1.0))
		if is_finite(blend_seconds) and blend_seconds >= 0.0:
			blend_override["blend_seconds"] = blend_seconds
		var blend_curve := int(args.get("blend_curve", -1))
		if blend_curve >= 0:
			blend_override["blend_curve"] = blend_curve
		return adapter.play_animation(anim_name, looping, speed, blend_override)
	_registry.register_action(&"play_animation", inputs, handler, optional_defaults)


func validate_feedback() -> String:
	if entity_profile == null or entity_profile.blackboard_schema == null: return ""
	for key in _feedback_types:
		if not entity_profile.blackboard_schema.fields.has(key): continue
		var field: Variant = entity_profile.blackboard_schema.fields[key]
		if not field is Dictionary or field.get("type") != _feedback_types[key] or field.get("writable", true) != false:
			return "Entity feedback field must preserve its type and be read-only: " + String(key)
	return ""


func start(feedback: Dictionary = {}) -> bool:
	if not _begin_operation(&"start"): return false
	var started := _start_session(feedback)
	var completed := _end_operation()
	return started and completed


func _start_session(feedback: Dictionary) -> bool:
	if not _initialized and not initialize(): return false
	_stop_now(&"restarted")
	if _stop_requested: return false
	if fsm.running: return _fail("Cannot restart an entity during FSM execution")
	last_error = ""
	context = Context.new()
	context.capabilities = _capabilities.duplicate()
	if not set_feedback(feedback): return false
	context_created.emit(context)
	if _stop_requested: return false
	var object_id: StringName = _profile.object_blueprint.graph_id if _profile.object_blueprint != null else &""
	if blueprint_host != null and not blueprint_host.start(object_id, context):
		var message: String = blueprint_host.last_error
		blueprint_host.stop("execution_error")
		return _fail(message)
	if _stop_requested: return false
	_inside_runner = true
	var started := fsm.start(_profile.fsm, context)
	_inside_runner = false
	if not started:
		if _stop_requested: return false
		if blueprint_host != null: blueprint_host.stop("execution_error")
		return _fail(fsm.last_error)
	if _stop_requested: return false
	if not _flush(): return false
	if is_inside_tree(): preload("res://addons/projectx_blueprint/debug/runtime_monitor.gd").attach(self)
	return true


func stop(reason: StringName = &"stopped") -> void:
	if not _operation.is_empty():
		_stop_requested = true
		_requested_reason = reason
		if context != null: context.cancel_requested = true
		# Runner.stop only requests cancellation while its own operation is busy.
		# Host exits run after the active blueprint entry has returned.
		if _inside_runner and fsm != null: fsm.stop(reason)
		return
	_operation = &"stop"
	_stop_now(reason)
	_operation = &""
	_stop_requested = false


func _stop_now(reason: StringName) -> void:
	if fsm != null: fsm.stop(reason)
	if blueprint_host != null and (fsm == null or not fsm.running): blueprint_host.stop(String(reason))


func set_feedback(values: Dictionary) -> bool:
	if context == null: return _fail("Entity context has not started")
	for key in values:
		if not Types.identifier(key): return _fail("Invalid feedback field name: " + str(key))
		if _feedback_types.has(StringName(key)) and not Types.matches(values[key], _feedback_types[StringName(key)]):
			return _fail("Entity feedback type mismatch: " + String(key))
	for key in values: context.set_parameter(StringName(key), values[key])
	# A business callback may report feedback during a blueprint entry. Update
	# the board immediately so Host's value projection cannot overwrite it.
	if blueprint_host != null and not blueprint_host.blackboard.import_feedback(context.parameters):
		return _fail(blueprint_host.blackboard.last_error)
	return true


func step(delta: float, feedback: Dictionary = {}, events: Array[StringName] = [], pressed_inputs: Array[StringName] = []) -> bool:
	if fsm == null or not fsm.running: return false
	if not _begin_operation(&"step"): return false
	var advanced := _step_session(delta, feedback, events, pressed_inputs)
	var completed := _end_operation()
	return advanced and completed


func _step_session(delta: float, feedback: Dictionary, events: Array[StringName], pressed_inputs: Array[StringName]) -> bool:
	if not is_finite(delta) or delta < 0.0: return _fail_running("Invalid entity physics delta")
	if not set_feedback(feedback):
		stop(&"execution_error")
		return false
	if blueprint_host != null and not blueprint_host.update(delta): return _fail_running(blueprint_host.last_error)
	if _stop_requested: return false
	for event in events:
		if not fsm.send_event(event): return _fail_running(context.error_message)
	for action in pressed_inputs:
		fsm.press_input(action)
	_inside_runner = true
	fsm.advance(delta)
	_inside_runner = false
	if _stop_requested: return false
	if not _flush(): return false
	return fsm.running


func frame(delta: float) -> bool:
	if fsm == null or not fsm.running: return false
	if not _begin_operation(&"frame"): return false
	var advanced := _frame_session(delta)
	var completed := _end_operation()
	return advanced and completed


func _frame_session(delta: float) -> bool:
	if not is_finite(delta) or delta < 0.0: return _fail_running("Invalid entity frame delta")
	if blueprint_host != null and not blueprint_host.update(delta, false): return _fail_running(blueprint_host.last_error)
	return not _stop_requested


func _begin_operation(operation: StringName) -> bool:
	if not _operation.is_empty() or (fsm != null and fsm.is_executing()):
		var message := "Recursive entity lifecycle operation: " + String(operation)
		if context != null: context.fail(message)
		stop(&"execution_error")
		return _fail(message)
	_operation = operation
	_stop_requested = false
	return true


func _end_operation() -> bool:
	var cancelled := _stop_requested
	if cancelled:
		_operation = &"stop"
		_stop_now(_requested_reason)
	_operation = &""
	_inside_runner = false
	_stop_requested = false
	return not cancelled


func send_event(name: StringName, payload: Dictionary = {}, execution_id: int = 0) -> bool:
	return fsm != null and fsm.send_event(name, payload, execution_id)


func press_input(action: StringName) -> bool:
	return fsm != null and fsm.press_input(action)


func set_playback_speed_scale(scale: float) -> bool:
	if not is_finite(scale) or scale < 0.0:
		return _fail("Playback speed scale must be finite and nonnegative")
	playback_speed_scale = scale
	return true


func get_playback_speed_scale() -> float:
	return fsm.get_playback_speed_scale() if is_instance_valid(fsm) else playback_speed_scale


func set_action_playback_speed(speed: float) -> bool:
	if not is_finite(speed) or speed < 0.0:
		return _fail("Action playback speed must be finite and nonnegative")
	return fsm != null and fsm.set_action_playback_speed(speed)


func send_blueprint_event(name: StringName, payload: Dictionary = {}, target_execution: int = 0, expected_session: int = -1, target_activation: int = 0) -> bool:
	return blueprint_host != null and blueprint_host.send_event(name, payload, target_execution, expected_session, target_activation)


func _flush() -> bool:
	if blueprint_host == null: return true
	if not blueprint_host.blackboard.import_feedback(context.parameters): return _fail_running(blueprint_host.blackboard.last_error)
	blueprint_host.flush()
	if not blueprint_host.last_error.is_empty(): return _fail_running(blueprint_host.last_error)
	return true


func _fail_running(message: String) -> bool:
	if context != null: context.fail(message)
	stop(&"execution_error")
	return _fail(message)


func _fail(message: String) -> bool:
	if last_error != message:
		last_error = message
		if not _reporting_error:
			_reporting_error = true
			execution_failed.emit(message)
			_reporting_error = false
	return false


func _on_runner_failed(message: String) -> void:
	_fail(message)


func _physics_process(delta: float) -> void:
	if automatic_physics: step(delta)


func _process(delta: float) -> void:
	if automatic_frame: frame(delta)


func _exit_tree() -> void:
	stop(&"host_released")


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE: stop(&"host_released")
