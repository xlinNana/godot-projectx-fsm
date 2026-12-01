@tool
extends SubViewportContainer
## Camera input is scoped to this viewport; all keys/pointer capture are
## released on hide, focus loss and deletion, including Inspector rebuilds.

signal focus_requested(reset_direction: bool)
enum Drag { NONE, ORBIT, PAN, FLY }
var camera: Camera3D
var pivot := Vector3.ZERO
var radius: float = 1.0
var fly_speed: float = 2.0
var user_adjusted: bool = false
var capture_pointer: bool = true
var _drag: Drag = Drag.NONE
var _keys: Dictionary = {}
var _previous_mouse_mode: int = Input.MOUSE_MODE_VISIBLE
var _mouse_origin := Vector2.ZERO
var _owns_capture: bool = false
var _bounds := AABB()
var _has_bounds: bool = false


func _init() -> void:
	stretch = true
	focus_mode = Control.FOCUS_ALL
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_exited.connect(release_controls)
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree(): release_controls())


func frame_bounds(bounds: AABB, reset_direction: bool = true) -> void:
	if not is_instance_valid(camera): return
	_bounds = bounds
	_has_bounds = true
	pivot = bounds.get_center()
	radius = maxf(bounds.size.length() * 0.5, 0.05)
	fly_speed = maxf(radius * 2.0, 0.1)
	var direction := Vector3(1.0, 0.4, 1.4).normalized()
	if not reset_direction and camera.global_position.distance_to(pivot) > 0.001:
		direction = (camera.global_position - pivot).normalized()
	var view_size := camera.get_viewport().get_visible_rect().size
	var aspect := maxf(view_size.x / maxf(view_size.y, 1.0), 0.01)
	var half_fov := deg_to_rad(camera.fov * 0.5)
	if aspect < 1.0: half_fov = atan(tan(half_fov) * aspect)
	var distance := radius * 1.15 / sin(half_fov)
	camera.global_position = pivot + direction * distance
	camera.look_at(pivot, Vector3.UP)
	camera.near = maxf(radius * 0.0005, 0.001)
	camera.far = maxf(distance + radius * 8.0, 100.0)
	user_adjusted = false


func viewport_resized() -> void:
	if _has_bounds and not user_adjusted: frame_bounds(_bounds, false)


func release_controls() -> void:
	_drag = Drag.NONE
	_keys.clear()
	if _owns_capture:
		Input.mouse_mode = _previous_mouse_mode
		_owns_capture = false


func _begin_drag(mode: Drag) -> void:
	release_controls()
	grab_focus()
	_drag = mode
	user_adjusted = true
	if mode == Drag.FLY and capture_pointer and DisplayServer.get_name() != "headless":
		_previous_mouse_mode = Input.mouse_mode
		_mouse_origin = get_viewport().get_mouse_position()
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		_owns_capture = true


func _gui_input(event: InputEvent) -> void:
	if not is_instance_valid(camera): return
	if event is InputEventMouseButton and event.pressed:
		match event.button_index:
			MOUSE_BUTTON_LEFT: _begin_drag(Drag.ORBIT)
			MOUSE_BUTTON_MIDDLE: _begin_drag(Drag.PAN)
			MOUSE_BUTTON_RIGHT: _begin_drag(Drag.FLY)
			MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
				var amount := -1.0 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0
				if _drag == Drag.FLY: fly_speed = clampf(fly_speed * exp(-amount * 0.18), 0.01, 100000.0)
				else: dolly(amount)
			_: return
		accept_event()


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or not is_instance_valid(camera):
		if _drag != Drag.NONE: release_controls()
		return
	if event is InputEventMouseButton and event.pressed and _drag == Drag.FLY and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		var amount := 1.0 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1.0
		fly_speed = clampf(fly_speed * exp(amount * 0.18), 0.01, 100000.0)
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton and not event.pressed:
		var ended: bool = (_drag == Drag.FLY and event.button_index == MOUSE_BUTTON_RIGHT) or (_drag == Drag.PAN and event.button_index == MOUSE_BUTTON_MIDDLE) or (_drag == Drag.ORBIT and event.button_index == MOUSE_BUTTON_LEFT)
		if ended:
			var restore_pointer := _owns_capture
			release_controls()
			if restore_pointer: get_viewport().warp_mouse(_mouse_origin)
			get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseMotion and _drag != Drag.NONE:
		if _drag == Drag.PAN: pan(event.relative)
		elif _drag == Drag.ORBIT: orbit(event.relative)
		else: look(event.relative)
		get_viewport().set_input_as_handled()
	elif event is InputEventKey and has_focus():
		var code: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
		if code == KEY_ESCAPE and event.pressed and _drag != Drag.NONE:
			release_controls()
			get_viewport().set_input_as_handled()
		elif code == KEY_F and event.pressed and not event.echo and _drag == Drag.NONE:
			focus_requested.emit(false)
			get_viewport().set_input_as_handled()
		elif _drag == Drag.FLY and code in [KEY_W, KEY_A, KEY_S, KEY_D, KEY_Q, KEY_E, KEY_SHIFT, KEY_CTRL]:
			if event.pressed: _keys[code] = true
			else: _keys.erase(code)
			get_viewport().set_input_as_handled()
		elif _drag != Drag.NONE:
			# A camera gesture owns keyboard input; editor shortcuts must not
			# edit or delete nodes in the underlying game scene while flying.
			get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	if _drag != Drag.FLY or not is_visible_in_tree() or not has_focus(): return
	var direction := Vector3(float(_keys.has(KEY_D)) - float(_keys.has(KEY_A)), float(_keys.has(KEY_E)) - float(_keys.has(KEY_Q)), float(_keys.has(KEY_S)) - float(_keys.has(KEY_W)))
	var speed := fly_speed * (4.0 if _keys.has(KEY_SHIFT) else 1.0) * (0.25 if _keys.has(KEY_CTRL) else 1.0)
	var motion := camera.global_basis * direction.limit_length(1.0) * speed * minf(delta, 0.1)
	camera.global_position += motion
	pivot += motion


func orbit(relative: Vector2) -> void:
	var offset := camera.global_position - pivot
	var distance := maxf(offset.length(), radius * 0.01)
	var yaw := atan2(offset.x, offset.z) - relative.x * 0.006
	var pitch := clampf(asin(clampf(offset.y / distance, -1, 1)) + relative.y * 0.006, -1.5, 1.5)
	camera.global_position = pivot + Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * distance
	camera.look_at(pivot, Vector3.UP)
	user_adjusted = true


func pan(relative: Vector2) -> void:
	var distance := maxf(camera.global_position.distance_to(pivot), radius * 0.01)
	var factor := 2.0 * distance * tan(deg_to_rad(camera.fov * 0.5)) / maxf(size.y, 1)
	var motion := (-camera.global_basis.x * relative.x + camera.global_basis.y * relative.y) * factor
	camera.global_position += motion
	pivot += motion
	user_adjusted = true


func look(relative: Vector2) -> void:
	var rotation := camera.global_rotation
	rotation.y -= relative.x * 0.004
	rotation.x = clampf(rotation.x - relative.y * 0.004, -1.5, 1.5)
	rotation.z = 0
	var distance := maxf(camera.global_position.distance_to(pivot), radius * 0.01)
	camera.global_rotation = rotation
	pivot = camera.global_position - camera.global_basis.z * distance
	user_adjusted = true


func dolly(amount: float) -> void:
	var offset := camera.global_position - pivot
	var distance := clampf(offset.length() * exp(amount * 0.18), maxf(radius * 0.005, 0.001), maxf(radius * 1000.0, 1000.0))
	camera.global_position = pivot + offset.normalized() * distance
	user_adjusted = true


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT or what == NOTIFICATION_PREDELETE:
		release_controls()


func _exit_tree() -> void:
	release_controls()
