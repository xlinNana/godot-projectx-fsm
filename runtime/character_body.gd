class_name PXCharacterBody
extends CharacterBody3D
## A physical actor driven by scene-supplied intent. Input ownership is external.

const Motor = preload("res://addons/projectx_fsm/runtime/character_motor.gd")

@export var entity: PXEntityPrefab
@export var motor: Node
@export var autostart: bool = true
@export var automatic_physics: bool = true
@export var playback_speed_scale: float = 1.0:
	set(value):
		playback_speed_scale = value
		if is_instance_valid(entity): entity.playback_speed_scale = value

var last_error: String = ""
var _direction := Vector2.ZERO
var _heading := Basis.IDENTITY
var _pressed_actions: Array[StringName] = []
var _registered := false
var _initialized := false
var _running := false


func _enter_tree() -> void:
	# Parent enters first; disable child autostart before the child's _ready.
	_resolve_components()
	if is_instance_valid(entity):
		entity.autostart = false
		entity.automatic_physics = false
	set_physics_process(false)
	if is_node_ready() and autostart:
		call_deferred("_restart_after_enter")


func _ready() -> void:
	if autostart and not start():
		push_error("物理角色 %s 启动失败：%s" % [name, last_error])


func _restart_after_enter() -> void:
	if is_inside_tree() and autostart and not start():
		push_error("物理角色 %s 启动失败：%s" % [name, last_error])


func _resolve_components() -> void:
	# Existing authored wrappers used these names before exported references existed.
	if not is_instance_valid(entity): entity = get_node_or_null("Entity") as PXEntityPrefab
	if not is_instance_valid(motor): motor = get_node_or_null("Locomotion")


func initialize() -> bool:
	if _initialized: return true
	if not is_inside_tree(): return _fail("物理角色需要先加入场景树")
	_resolve_components()
	if not is_instance_valid(entity) or not is_ancestor_of(entity):
		return _fail("物理角色需要属于自身的 PXEntityPrefab 子节点")
	if not is_instance_valid(motor) or not motor is Motor or not is_ancestor_of(motor):
		return _fail("物理角色需要属于自身的 PXCharacterMotor 移动组件")
	entity.autostart = false
	entity.automatic_physics = false
	entity.playback_speed_scale = playback_speed_scale
	motor.body = self
	if not _registered:
		for key in [&"move_x", &"move_y", &"move_speed"]:
			if not entity.register_feedback(key, TYPE_FLOAT):
				return _fail("无法注册移动反馈 %s；Entity 应由物理角色统一初始化" % key)
		if not entity.bind_capability(&"motor", motor):
			return _fail("无法绑定物理角色的 motor 能力")
		entity.execution_failed.connect(_on_entity_failed)
		_registered = true
	if not entity.initialize(): return _fail(entity.last_error)
	_initialized = true
	last_error = ""
	return true


func start() -> bool:
	if not initialize(): return false
	if not entity.start(_feedback()): return _fail(entity.last_error)
	_running = true
	last_error = ""
	set_physics_process(true)
	return true


func stop(reason: StringName = &"stopped") -> void:
	_running = false
	clear_move_input()
	clear_action_inputs()
	velocity = Vector3.ZERO
	if is_instance_valid(motor) and motor.has_method("reset_ground_state"):
		motor.reset_ground_state()
	set_physics_process(false)
	if is_instance_valid(entity): entity.stop(reason)


func is_running() -> bool:
	return _running and is_instance_valid(entity) and is_instance_valid(entity.fsm) and entity.fsm.running


func is_on_ground() -> bool:
	if is_instance_valid(motor) and motor.has_method("is_on_ground"):
		return bool(motor.is_on_ground())
	return motion_mode == CharacterBody3D.MOTION_MODE_GROUNDED and is_on_floor()


func get_ground_distance(max_distance: float = 100.0) -> float:
	if is_instance_valid(motor) and motor.has_method("get_ground_distance"):
		return float(motor.get_ground_distance(max_distance))
	return 0.0 if is_on_ground() else INF


func set_move_input(direction: Vector2, heading: Basis = Basis.IDENTITY) -> void:
	if not direction.is_finite() or not heading.is_finite():
		clear_move_input()
		return
	_direction = direction.limit_length(1.0)
	# Intent is horizontal even when a scene supplies a pitched camera basis.
	var forward := -heading.z
	forward.y = 0.0
	_heading = Basis.IDENTITY if forward.is_zero_approx() else Basis.looking_at(forward.normalized())


func clear_move_input() -> void:
	_direction = Vector2.ZERO
	_heading = Basis.IDENTITY


func press_action(action: StringName) -> void:
	if action.is_empty():
		return
	var existing := _pressed_actions.find(action)
	if existing >= 0:
		_pressed_actions.remove_at(existing)
	_pressed_actions.append(action)


func clear_action_inputs() -> void:
	_pressed_actions.clear()


func set_playback_speed_scale(scale: float) -> bool:
	if not is_finite(scale) or scale < 0.0:
		last_error = "播放倍率必须为非负有限值"
		return false
	playback_speed_scale = scale
	return true


func get_playback_speed_scale() -> float:
	return entity.get_playback_speed_scale() if is_instance_valid(entity) else playback_speed_scale


func set_action_playback_speed(speed: float) -> bool:
	if not is_finite(speed) or speed < 0.0:
		last_error = "动作播放倍率必须为非负有限值"
		return false
	return is_instance_valid(entity) and entity.set_action_playback_speed(speed)


func _feedback() -> Dictionary:
	var strength := clampf(_direction.length(), 0.0, 1.0)
	if is_equal_approx(strength, 1.0): strength = 1.0
	return {&"move_x": _direction.x, &"move_y": _direction.y, &"move_speed": strength}


func step(delta: float) -> bool:
	if not is_running(): return false
	if not is_finite(delta) or delta < 0.0: return _fail("物理角色步长必须是非负有限值")
	motor.begin_step(_direction, _heading, entity.context)
	var actions := _pressed_actions.duplicate()
	_pressed_actions.clear()
	if not entity.step(delta, _feedback(), [], actions):
		var message := entity.last_error
		if message.is_empty() and is_instance_valid(entity.controller): message = entity.controller.last_error
		if message.is_empty():
			stop()
			return false
		return _fail(message)
	if delta > 0.0: motor.finish_step(delta)
	return true


func _physics_process(delta: float) -> void:
	if automatic_physics and not step(delta) and not last_error.is_empty():
		push_error("物理角色 %s 执行失败：%s" % [name, last_error])


func _on_entity_failed(message: String) -> void:
	_fail(message)


func _fail(message: String) -> bool:
	last_error = message
	stop(&"execution_error")
	return false


func _exit_tree() -> void:
	stop(&"character_released")
