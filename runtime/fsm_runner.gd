class_name PXFsmRunner
extends Node
## Deterministic, one-transition-per-tick FSM. Definitions are copied at start.

const Definition = preload("res://addons/projectx_fsm/resources/fsm_definition.gd")
const State = preload("res://addons/projectx_fsm/resources/state.gd")
const Transition = preload("res://addons/projectx_fsm/resources/transition.gd")
const TransitionCondition = preload("res://addons/projectx_fsm/resources/conditions/transition_condition.gd")
const ValueCondition = preload("res://addons/projectx_fsm/resources/conditions/value_condition.gd")
const ConditionGroup = preload("res://addons/projectx_fsm/resources/conditions/condition_group.gd")
const SystemState = preload("res://addons/projectx_fsm/resources/behaviors/system_state.gd")
const TagCatalogAccess = preload("res://addons/projectx_fsm/resources/tag_catalog_access.gd")
const InputMapping = preload("res://addons/projectx_fsm/runtime/input_map.gd")
const Context = preload("res://addons/projectx_fsm/runtime/context.gd")
const ActionPlayer = preload("res://addons/projectx_fsm/runtime/action_player.gd")
const AnimationAdapter = preload("res://addons/projectx_fsm/runtime/skeleton_animation_adapter.gd")
const BlendRule = preload("res://addons/projectx_fsm/resources/animation_blend_rule.gd")
const BlendResolver = preload("res://addons/projectx_fsm/resources/animation_blend_resolver.gd")

signal state_entered(state_id: StringName)
signal state_exited(state_id: StringName, reason: StringName)
signal transitioned(record: Dictionary)
signal notification_emitted(kind: StringName, data: Dictionary)
signal execution_failed(message: String)
signal action_activated(action_id: StringName, graph_id: StringName, execution_id: int)
signal action_deactivated(action_id: StringName, execution_id: int, reason: StringName)
signal stopped(reason: StringName)

@export var automatic_physics: bool = true
@export var history_capacity: int = 256
@export var animation_adapter: AnimationAdapter
@export var playback_speed_scale: float = 1.0
var context: Context
var player: ActionPlayer
var current_state_id: StringName
var state_elapsed: float = 0.0
var tick_index: int = 0
var running: bool = false
var last_error: String = ""
var _definition: Definition
var _states: Dictionary = {}
var _transitions: Array[Transition] = []
var _history: Array[Dictionary] = []
var _busy: bool = false
var _advancing_action: bool = false
var _stop_reason: StringName
var _pending: Dictionary = {}
var _tick_events: Array[Dictionary] = []
var _elapsed: float = 0.0
var _is_initial_enter: bool = true
var _direct_completion_active: bool = false
var _action_history: Array[Dictionary] = []
var _current_action_entry: Dictionary = {}
var _last_transition_route: Array[StringName] = []
var _last_transition_msec: int = 0
var _pending_entry_transition: StringName = &""
var _pending_entry_info: Dictionary = {}
var _pending_exit_info: Dictionary = {}
var _tick_synced_exec: int = 0
var _tick_synced_frame: float = NAN
var _tick_synced_elapsed: float = NAN
var _initial_pose_synced: bool = false


func start(definition: Definition, entity_context: Context = null) -> bool:
	if _busy or running:
		return false
	last_error = ""
	if definition == null:
		last_error = "FSM definition is required"
		return false
	var errors := definition.validate()
	if animation_adapter != null:
		errors.append_array(animation_adapter.validate_definition(definition))
	if not errors.is_empty():
		last_error = "; ".join(errors)
		return false
	var next_context := entity_context if entity_context != null else Context.new()
	if not next_context.claim(self):
		last_error = "Context is already owned by another FSM"
		return false
	context = next_context
	context.reset_runtime()
	# Includes resources stored in typed arrays and external .tres files.
	_definition = definition.duplicate_deep(Resource.DEEP_DUPLICATE_ALL) as Definition
	_states.clear()
	for state in _definition.states:
		_states[state.id] = state
	_transitions.assign(_definition.transitions)
	_transitions.sort_custom(func(a: Transition, b: Transition) -> bool:
		return a.priority > b.priority if a.priority != b.priority else String(a.id) < String(b.id))
	_history.clear()
	_action_history.clear()
	_current_action_entry.clear()
	_last_transition_route.clear()
	_last_transition_msec = 0
	_pending_entry_transition = &""
	_pending_entry_info.clear()
	_pending_exit_info.clear()
	_elapsed = 0.0
	tick_index = 0
	_stop_reason = &""
	_is_initial_enter = true
	_direct_completion_active = false
	_tick_synced_exec = 0
	_tick_synced_frame = NAN
	_tick_synced_elapsed = NAN
	_initial_pose_synced = false
	if animation_adapter != null:
		animation_adapter.reset()
	running = true
	_busy = true
	_enter(_definition.resolve_state(_definition.initial_state))
	_finish_operation()
	return running


func advance(delta: float) -> void:
	if _busy or not running:
		return
	_busy = true
	if not is_finite(delta) or delta < 0.0:
		context.fail("FSM delta must be finite and nonnegative")
	elif not is_finite(_elapsed + delta) or not is_finite(state_elapsed + delta):
		context.fail("FSM time overflow")
	else:
		tick_index += 1
		_elapsed += delta
		state_elapsed += delta
		_pending.clear()
		_tick_synced_exec = 0
		_tick_synced_frame = NAN
		_tick_synced_elapsed = NAN
		_initial_pose_synced = false
		context.begin_input_tick()
		_tick_events = _drain_events()
		var selected := _select_transition(_tick_events)
		if not selected.is_empty():
			_commit(selected)
		elif animation_adapter != null and animation_adapter.is_direct_playing() and _can_continue():
			var direct_completed := animation_adapter.step_direct(delta, playback_speed_scale)
			if not animation_adapter.last_error.is_empty():
				context.fail(animation_adapter.last_error)
			elif _can_continue():
				_tick_events.append_array(_drain_events())
				if direct_completed and animation_adapter.is_direct_holding():
					var prev_active_exec := context.active_execution_id
					var prev_completed_exec := context._completed_execution_id
					_direct_completion_active = true
					if context.active_execution_id == 0:
						context.active_execution_id = -1
					context._completed_execution_id = context.active_execution_id
					selected = _select_transition(_tick_events)
					if not selected.is_empty():
						_commit(selected)
					else:
						context.active_execution_id = prev_active_exec
						context._completed_execution_id = prev_completed_exec
						context.clear_buffered_input()
					_direct_completion_active = false
				else:
					selected = _select_transition(_tick_events)
					if not selected.is_empty():
						_commit(selected)
		elif player != null and _can_continue():
			_advancing_action = true
			player.advance(delta)
			_advancing_action = false
			if _can_continue():
				_tick_events.append_array(_drain_events())
				selected = _pending if not _pending.is_empty() else _select_transition(_tick_events)
				if not selected.is_empty():
					_commit(selected)
				elif player != null and player.finished:
					context.clear_buffered_input()
		_sync_animation()
		context.end_input_tick()
	_finish_operation()


func stop(reason: StringName = &"stopped") -> void:
	if not running:
		return
	_stop_reason = reason if not reason.is_empty() else &"stopped"
	context.cancel_requested = true
	if not _busy:
		_busy = true
		_finish_operation()


func send_event(name: StringName, payload: Dictionary = {}, execution_id: int = 0) -> bool:
	return running and context.send_event(name, payload, execution_id)


func press_input(action: StringName) -> bool:
	if not running or context == null or action.is_empty():
		return false
	context.press_input(action)
	return true


func set_playback_speed_scale(scale: float) -> bool:
	if not is_finite(scale) or scale < 0.0:
		last_error = "Playback speed scale must be finite and nonnegative"
		return false
	playback_speed_scale = scale
	return true


func get_playback_speed_scale() -> float:
	return playback_speed_scale


func set_action_playback_speed(speed: float) -> bool:
	if not is_finite(speed) or speed < 0.0:
		last_error = "Action playback speed must be finite and nonnegative"
		return false
	if player == null:
		return false
	player.playback_speed = speed
	return true


func effective_speed_scale() -> float:
	if not is_finite(playback_speed_scale) or playback_speed_scale < 0.0:
		return NAN
	var player_scale := animation_adapter.external_speed_scale() if animation_adapter != null and animation_adapter.has_method("external_speed_scale") else 1.0
	if not is_finite(player_scale) or player_scale < 0.0:
		return NAN
	var combined := playback_speed_scale * player_scale
	return combined if is_finite(combined) and combined >= 0.0 else NAN


func history() -> Array[Dictionary]:
	return _history.duplicate(true)


func recent_actions(limit: int = 8) -> Array[Dictionary]:
	var count := mini(maxi(limit, 0), _action_history.size())
	if count <= 0: return []
	var start := _action_history.size() - count
	var result: Array[Dictionary] = []
	for index in range(start, _action_history.size()):
		result.append(_action_history[index].duplicate(true))
	return result


func debug_snapshot() -> Dictionary:
	var state: State = _states.get(current_state_id) as State
	var state_name := _state_label(state, current_state_id)
	var action_info := {
		"has_action": false,
		"id": "",
		"name": "",
		"animation_name": "",
		"frame": 0.0,
		"total_frames": 0,
		"fps": 60.0,
		"progress": 0.0,
		"looping": false,
		"iteration": 0,
		"completed": false,
		"execution_id": 0,
		"playback_speed": 1.0,
		"base_playback_speed": 1.0,
		"playback_speed_scale": playback_speed_scale,
		"elapsed_seconds": 0.0,
		"real_elapsed_seconds": 0.0,
	}
	if player != null and player.clip != null:
		var clip := player.clip
		var total := maxi(1, clip.total_frames)
		var eff_speed := player.effective_playback_speed()
		action_info = {
			"has_action": true,
			"id": String(clip.id),
			"name": _action_label(clip, state_name),
			"animation_name": String(clip.animation_name),
			"frame": player.frame,
			"total_frames": clip.total_frames,
			"fps": clip.frames_per_second,
			"progress": clampf(player.frame / float(total), 0.0, 1.0),
			"looping": clip.looping,
			"iteration": player.iteration,
			"completed": player.finished,
			"execution_id": player.execution_id,
			"playback_speed": eff_speed if is_finite(eff_speed) else player.playback_speed,
			"base_playback_speed": player.playback_speed,
			"playback_speed_scale": playback_speed_scale,
			"elapsed_seconds": player.elapsed_seconds,
			"real_elapsed_seconds": player.real_elapsed_seconds,
		}
	var transitions_debug := _inspect_transitions()
	var route_strings: Array[String] = []
	for seg in _last_transition_route:
		route_strings.append(String(seg))
	var tag_items: Array[Dictionary] = []
	var system_state_items: Array[Dictionary] = []
	if context != null:
		var raw_tags: Dictionary = context.active_tags()
		for tag_key in raw_tags:
			var tag_id := StringName(tag_key)
			var managed_name := TagCatalogAccess.tag_name(tag_id)
			var managed := not managed_name.is_empty()
			tag_items.append({
				"id": String(tag_id),
				"name": String(managed_name) if managed else String(tag_id),
				"count": int(raw_tags[tag_key]),
				"managed": managed,
			})
		tag_items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return String(a.name) < String(b.name))
		var raw_states: Dictionary = context.active_system_states()
		for state_key in raw_states:
			var state_enum := int(state_key)
			system_state_items.append({
				"state": state_enum,
				"name": SystemState.state_name(state_enum),
				"count": int(raw_states[state_key]),
			})
		system_state_items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.state) < int(b.state))
	return {
		"running": running,
		"current_state": String(current_state_id),
		"current_state_name": state_name,
		"state_elapsed": state_elapsed,
		"tick": tick_index,
		"buffered_input": String(context.get_buffered_input()) if context != null else "",
		"on_ground": context.is_on_ground() if context != null else false,
		"error": last_error,
		"action": action_info,
		"available_transitions": transitions_debug.available,
		"outgoing_transitions": transitions_debug.outgoing,
		"last_transition_route": route_strings,
		"last_transition_msec": _last_transition_msec,
		"current_entry_from": str(_current_action_entry.get("entry_from_state", "")),
		"current_entry_condition": str(_current_action_entry.get("entry_condition", "")),
		"recent_actions": recent_actions(8),
		"tags": tag_items,
		"system_states": system_state_items,
		"blend_key": String(animation_adapter.current_blend_key) if animation_adapter != null else "",
		"direct_animation": String(animation_adapter.direct_animation_name()) if animation_adapter != null else "",
		"direct_holding": animation_adapter.is_direct_holding() if animation_adapter != null else false,
		"last_resolved_blend": _debug_blend_info(animation_adapter.last_resolved_blend) if animation_adapter != null else {},
	}


static func _debug_blend_info(resolved: Dictionary) -> Dictionary:
	if resolved.is_empty():
		return {}
	var curve_val := int(resolved.get("blend_curve", BlendRule.BlendCurve.SMOOTH))
	return {
		"blend_seconds": float(resolved.get("blend_seconds", 0.0)),
		"blend_curve": curve_val,
		"curve_name": BlendRule.curve_name(curve_val),
		"source": String(resolved.get("source", "")),
		"source_label": str(resolved.get("source_label", "")),
		"matched_from": String(resolved.get("matched_from", "")),
		"matched_to": String(resolved.get("matched_to", "")),
		"has_custom_curve": resolved.get("custom_curve", null) is Curve,
	}


func _state_label(state: State, fallback_id: StringName) -> String:
	if state != null and not state.display_name.strip_edges().is_empty():
		return state.display_name
	return String(fallback_id)


func _action_label(clip: Resource, fallback_name: String) -> String:
	if clip == null: return fallback_name
	if not clip.animation_name.is_empty(): return String(clip.animation_name)
	if not clip.display_name.strip_edges().is_empty(): return clip.display_name
	if not clip.id.is_empty(): return String(clip.id)
	return fallback_name


func _inspect_transitions() -> Dictionary:
	var available_set := {}
	var outgoing_set := {}
	if not running or _definition == null or context == null or current_state_id.is_empty():
		return {"available": [], "outgoing": []}
	for edge in _transitions:
		if edge == null or not _definition.source_matches(edge.source, current_state_id):
			continue
		if edge.rules != null and edge.rules.conditions.is_empty():
			continue
		outgoing_set[String(edge.id)] = true
		var open_routes := _collect_available_routes(edge, {}, [])
		for route in open_routes:
			for seg in route:
				available_set[String(seg.id)] = true
				outgoing_set[String(seg.id)] = true
	var available: Array[String] = []
	for key in available_set: available.append(String(key))
	var outgoing: Array[String] = []
	for key in outgoing_set: outgoing.append(String(key))
	return {"available": available, "outgoing": outgoing}


func _collect_available_routes(edge: Transition, visited: Dictionary, path: Array) -> Array:
	if edge == null: return []
	if edge.rules != null:
		if not _rules_available(edge.rules): return []
	else:
		if not _legacy_edge_available(edge): return []
	var route := path.duplicate()
	route.append(edge)
	var target: State = _states.get(edge.target) as State
	if target == null: return []
	if target.kind != State.Kind.CONDUIT:
		var resolved := _definition.resolve_state(target.id)
		if resolved.is_empty() or (resolved == current_state_id and not edge.allow_self):
			return []
		return [route]
	if visited.has(target.id): return []
	if target.conduit_condition != null and not _condition_available(target.conduit_condition):
		return []
	var ancestors := visited.duplicate()
	ancestors[target.id] = true
	var results: Array = []
	for outgoing in _transitions:
		if outgoing == null or outgoing.source != target.id: continue
		if outgoing.rules != null and outgoing.rules.conditions.is_empty(): continue
		results.append_array(_collect_available_routes(outgoing, ancestors, route))
	return results


func _legacy_edge_available(edge: Transition) -> bool:
	if not edge.force_interrupt:
		if edge.interrupt == Transition.Interrupt.AFTER_COMPLETION and not _action_completed(): return false
		if edge.interrupt == Transition.Interrupt.REQUIRE_TAG and not context.has_tag(edge.required_tag): return false
		if edge.interrupt == Transition.Interrupt.REQUIRE_STATE and not context.has_state(edge.required_state): return false
	if edge.trigger == Transition.Trigger.ACTION_COMPLETED and not _action_completed():
		return false
	if edge.condition != null and not _condition_available(edge.condition):
		return false
	return true


func _rules_available(rules: Resource) -> bool:
	if rules == null or rules.conditions.is_empty():
		return false
	for condition in rules.conditions:
		var ok := _condition_available(condition)
		if rules.mode == Transition.Rules.Mode.ALL and not ok:
			return false
		if rules.mode == Transition.Rules.Mode.ANY and ok:
			return true
	return rules.mode == Transition.Rules.Mode.ALL


func _condition_available(condition: Resource) -> bool:
	if condition == null: return false
	if condition is TransitionCondition:
		var tc := condition as TransitionCondition
		match tc.kind:
			TransitionCondition.Kind.EVENT, TransitionCondition.Kind.INPUT_PRESSED:
				# Instantaneous triggers can fire at any time unless explicitly negated.
				return true if not tc.negated else tc.evaluate_effective(context, {})
			TransitionCondition.Kind.CONTINUOUS:
				return not tc.negated
			_:
				return tc.evaluate_effective(context, {})
	if condition is ValueCondition:
		var vc := condition as ValueCondition
		if vc.source == ValueCondition.Source.EVENT_PAYLOAD:
			return true
		if vc.source == ValueCondition.Source.PARAMETER and vc.key in Context.MOVEMENT_INPUT_PARAMS:
			return true
		return vc.evaluate_effective(context, {})
	if condition is ConditionGroup:
		var grp := condition as ConditionGroup
		var raw := false
		if grp.mode == ConditionGroup.Mode.NOT:
			if grp.children.size() != 1: return false
			if _is_instant_trigger(grp.children[0]):
				raw = true
			else:
				raw = not _condition_available(grp.children[0])
		else:
			raw = grp.mode == ConditionGroup.Mode.ALL
			for child in grp.children:
				var ok := _condition_available(child)
				if grp.mode == ConditionGroup.Mode.ALL and not ok:
					raw = false
					break
				if grp.mode == ConditionGroup.Mode.ANY and ok:
					raw = true
					break
		return not raw if grp.negated else raw
	return condition.evaluate_effective(context, {})


func _is_instant_trigger(condition: Resource) -> bool:
	if condition is TransitionCondition:
		var tc := condition as TransitionCondition
		return tc.kind in [TransitionCondition.Kind.EVENT, TransitionCondition.Kind.INPUT_PRESSED]
	if condition is ValueCondition:
		var vc := condition as ValueCondition
		return vc.source == ValueCondition.Source.EVENT_PAYLOAD or (vc.source == ValueCondition.Source.PARAMETER and vc.key in Context.MOVEMENT_INPUT_PARAMS)
	return false


func is_executing() -> bool:
	return _busy


func snapshot() -> Dictionary:
	return {"running": running, "state": current_state_id, "state_elapsed": state_elapsed,
		"tick": tick_index, "action": player.snapshot() if player != null else {},
		"buffered_input": context.get_buffered_input() if context != null else &"", "error": last_error}


func _physics_process(delta: float) -> void:
	if automatic_physics:
		advance(delta)


func _exit_tree() -> void:
	stop(&"host_released")


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		stop(&"host_released")


func _enter(state_id: StringName) -> void:
	current_state_id = state_id
	state_elapsed = 0.0
	context.cancel_requested = false
	var entered_state: State = _states.get(state_id) as State
	var entered_name := _state_label(entered_state, state_id)
	var entered_action := _action_label(entered_state.action, entered_name) if entered_state != null and entered_state.action != null else ""
	var entry_from := str(_pending_entry_info.get("from_state_name", ""))
	var entry_cond := str(_pending_entry_info.get("condition", "初始状态")) if not _pending_entry_info.is_empty() else "初始状态"
	_current_action_entry = {
		"state_id": String(state_id),
		"state_name": entered_name,
		"action_id": String(entered_state.action.id) if entered_state != null and entered_state.action != null else "",
		"action_name": entered_action,
		"entered_time": _elapsed,
		"duration": 0.0,
		"exit_reason": "",
		"transition_id": String(_pending_entry_transition),
		"entry_from_state": entry_from,
		"entry_condition": entry_cond,
		"exit_to_state": "",
		"exit_transition_id": "",
		"exit_condition": "",
	}
	_pending_entry_transition = &""
	_pending_entry_info.clear()
	state_entered.emit(state_id)
	notification_emitted.emit(&"state_entered", {"state": state_id})
	if not _can_continue():
		return
	var state: State = _states[state_id]
	var use_blend := not _is_initial_enter
	_is_initial_enter = false
	if state.action != null:
		if animation_adapter != null and not animation_adapter.begin_action(state.action, state.blend_space, context.parameters, {}, use_blend):
			context.fail(animation_adapter.last_error)
			return
		_initial_pose_synced = animation_adapter != null
		player = ActionPlayer.new()
		player.speed_scale_provider = effective_speed_scale
		player.before_boundary = _on_before_boundary
		player.activated.connect(_on_action_activated.bind(state.action))
		player.deactivated.connect(_on_action_deactivated.bind(state.action))
		player.boundary_processed.connect(_on_boundary)
		player.looped.connect(_on_loop)
		player.completed.connect(_on_completed)
		var started := player.play(state.action, context)
		_initial_pose_synced = false
		if not started:
			context.fail("Could not start action %s" % state.action.id)
	elif animation_adapter != null:
		_initial_pose_synced = false
		animation_adapter.hold()


func _exit(reason: StringName) -> void:
	var previous := current_state_id
	current_state_id = &""
	var previous_player := player
	player = null
	if previous_player != null:
		previous_player.cancel(reason)
	if not previous.is_empty() and not _current_action_entry.is_empty():
		var finished_entry := _current_action_entry.duplicate(true)
		finished_entry["duration"] = state_elapsed
		finished_entry["exit_reason"] = String(reason)
		if not _pending_exit_info.is_empty():
			finished_entry["exit_to_state"] = str(_pending_exit_info.get("to_state_name", ""))
			finished_entry["exit_transition_id"] = str(_pending_exit_info.get("transition_id", ""))
			finished_entry["exit_condition"] = str(_pending_exit_info.get("condition", ""))
		_pending_exit_info.clear()
		while _action_history.size() >= maxi(8, history_capacity):
			_action_history.pop_front()
		_action_history.append(finished_entry)
		_current_action_entry.clear()
	context.clear_buffered_input()
	context.clear_action_playback()
	context.active_execution_id = 0
	if not previous.is_empty():
		state_exited.emit(previous, reason)
		notification_emitted.emit(&"state_exited", {"state": previous, "reason": reason})


func _select_transition(events: Array[Dictionary]) -> Dictionary:
	if not _can_continue():
		return {}
	for edge in _transitions:
		if not _definition.source_matches(edge.source, current_state_id):
			continue
		if edge.rules != null:
			var route := _select_rules_transition(edge, events)
			if not route.is_empty(): return route
			continue
		if not _legacy_edge_ready(edge):
			continue
		if edge.trigger == Transition.Trigger.EVENT:
			for event in events:
				if event.execution_id != 0 and event.execution_id != context.active_execution_id:
					continue
				if event.name == edge.event_name:
					var route := _resolve_route(edge, event, {}, [])
					if not route.is_empty(): return route
		elif edge.condition == null or edge.condition.evaluate_effective(context):
			var route := _resolve_route(edge, {}, {}, [], false)
			if not route.is_empty(): return route
	return {}


func _select_rules_transition(edge: Transition, events: Array[Dictionary]) -> Dictionary:
	# Prefer a complete route without an event. A fallback event must make
	# a difference somewhere along the same route, including conduit exits.
	var route := _resolve_route(edge, {}, {}, [])
	if not route.is_empty(): return route
	for event in events:
		if event.execution_id != 0 and event.execution_id != context.active_execution_id:
			continue
		route = _resolve_route(edge, event, {}, [])
		if not route.is_empty(): return route
	return {}


func _legacy_edge_ready(edge: Transition) -> bool:
	if not edge.force_interrupt:
		if edge.interrupt == Transition.Interrupt.AFTER_COMPLETION and not _action_completed(): return false
		if edge.interrupt == Transition.Interrupt.REQUIRE_TAG and not context.has_tag(edge.required_tag): return false
		if edge.interrupt == Transition.Interrupt.REQUIRE_STATE and not context.has_state(edge.required_state): return false
	return edge.trigger != Transition.Trigger.ACTION_COMPLETED or _action_completed()


## Resolve the entire instantaneous route before exiting the current action.
## Every condition sees the original action/tags and the same triggering event.
func _resolve_route(edge: Transition, event: Dictionary, visited: Dictionary, path: Array,
		check_condition: bool = true) -> Dictionary:
	if not _can_continue(): return {}
	if check_condition:
		if edge.rules != null:
			if not edge.rules.evaluate(context, event): return {}
		elif edge.condition != null and not edge.condition.evaluate_effective(context, event):
			return {}
	var route := path.duplicate()
	route.append(edge)
	var target: State = _states[edge.target]
	if target.kind != State.Kind.CONDUIT:
		var resolved := _definition.resolve_state(target.id)
		if resolved.is_empty() or (resolved == current_state_id and not edge.allow_self): return {}
		return {"edge": route[0], "event": event, "target": resolved, "route": route}
	if visited.has(target.id): return {}
	if target.conduit_condition != null and not target.conduit_condition.evaluate_effective(context, event): return {}
	var ancestors := visited.duplicate()
	ancestors[target.id] = true
	for outgoing in _transitions:
		if outgoing.source != target.id: continue
		if outgoing.rules == null:
			if not _legacy_edge_ready(outgoing): continue
			if outgoing.trigger == Transition.Trigger.EVENT and event.get("name", &"") != outgoing.event_name: continue
		var result := _resolve_route(outgoing, event, ancestors, route)
		if not result.is_empty(): return result
	return {}


func _commit(selection: Dictionary) -> void:
	var edge: Transition = selection.edge
	_sync_animation()
	var route_ids: Array[StringName] = []
	for segment in selection.route: route_ids.append(segment.id)
	var condition_summary := _describe_satisfied_route(selection.route, selection.event)
	var source_label := _state_label(_states.get(current_state_id) as State, current_state_id)
	var target_label := _state_label(_states.get(selection.target) as State, selection.target)
	var target_state: State = _states.get(selection.target) as State
	var resolved_blend := {}
	if target_state != null and target_state.action != null:
		var to_key := BlendResolver.key_for_action(target_state.action, target_state.blend_space)
		if animation_adapter != null:
			resolved_blend = animation_adapter.resolve_blend(to_key, {}, true)
		else:
			var source_state: State = _states.get(current_state_id) as State
			var from_key := BlendResolver.key_for_action(source_state.action, source_state.blend_space) if source_state != null and source_state.action != null else &""
			resolved_blend = BlendResolver.resolve(from_key, to_key)
	_pending_exit_info = {
		"to_state_id": String(selection.target),
		"to_state_name": target_label,
		"transition_id": String(edge.id),
		"condition": condition_summary,
	}
	_pending_entry_info = {
		"from_state_id": String(current_state_id),
		"from_state_name": source_label,
		"transition_id": String(edge.id),
		"condition": condition_summary,
	}
	var record := {"source": current_state_id, "target": selection.target, "transition": edge.id,
		"tick": tick_index, "time": _elapsed, "action_frame": player.frame if player != null else 0.0,
		"event": selection.event.duplicate(true), "reason": &"transition" if player == null or _action_completed() else &"interrupted",
		"blend_seconds": float(resolved_blend.get("blend_seconds", 0.0)),
		"blend_curve": int(resolved_blend.get("blend_curve", BlendRule.BlendCurve.SMOOTH)),
		"blend_source": String(resolved_blend.get("source", &"none")),
		"route": route_ids,
		"condition": condition_summary}
	_exit(record.reason)
	if not _can_continue():
		_pending_entry_info.clear()
		_pending_exit_info.clear()
		return
	context.consume_inputs()
	context.cancel_requested = false
	while _history.size() >= maxi(1, history_capacity):
		_history.pop_front()
	_history.append(record.duplicate(true))
	_last_transition_route = route_ids.duplicate()
	_last_transition_msec = Time.get_ticks_msec()
	_pending_entry_transition = edge.id
	transitioned.emit(record.duplicate(true))
	if _can_continue():
		_enter(selection.target)


func _describe_satisfied_route(route: Array, event: Dictionary) -> String:
	var segments := PackedStringArray()
	for segment in route:
		var edge := segment as Transition
		if edge == null: continue
		var part := _describe_satisfied_edge(edge, event)
		if not part.is_empty():
			segments.append(part)
		var target_state := _states.get(edge.target) as State
		if target_state != null and target_state.kind == State.Kind.CONDUIT and target_state.conduit_condition != null:
			var conduit_desc := _describe_satisfied_condition(target_state.conduit_condition, event)
			if not conduit_desc.is_empty():
				segments.append("[导管 %s] %s" % [_state_label(target_state, target_state.id), conduit_desc])
	if segments.is_empty():
		return "无附加条件"
	return " → ".join(segments)


func _describe_satisfied_edge(edge: Transition, event: Dictionary) -> String:
	if edge.rules != null:
		var rules := edge.rules
		var matched_parts := PackedStringArray()
		for cond in rules.conditions:
			if cond == null: continue
			if rules.mode == Transition.Rules.Mode.ANY:
				if cond.evaluate_effective(context, event):
					matched_parts.append(_describe_satisfied_condition(cond, event))
			else:
				matched_parts.append(_describe_satisfied_condition(cond, event))
		if matched_parts.is_empty():
			return "满足跳转规则"
		var joiner := " 且 " if rules.mode == Transition.Rules.Mode.ALL else " 或 "
		return joiner.join(matched_parts)
	var parts := PackedStringArray()
	match edge.trigger:
		Transition.Trigger.ACTION_COMPLETED:
			parts.append("动作完成时")
		Transition.Trigger.EVENT:
			parts.append("收到事件 · %s" % String(edge.event_name))
		Transition.Trigger.CONTINUOUS:
			parts.append("持续检查")
	if not edge.force_interrupt:
		if edge.interrupt == Transition.Interrupt.AFTER_COMPLETION and edge.trigger != Transition.Trigger.ACTION_COMPLETED:
			parts.append("动作完成")
		elif edge.interrupt == Transition.Interrupt.REQUIRE_TAG:
			parts.append("存在TAG · %s" % _resolve_tag_caption(edge.required_tag))
		elif edge.interrupt == Transition.Interrupt.REQUIRE_STATE:
			parts.append("系统状态 · %s" % SystemState.state_name(int(edge.required_state)))
	if edge.condition != null:
		parts.append(_describe_satisfied_condition(edge.condition, event))
	return " 且 ".join(parts) if not parts.is_empty() else "无附加条件"


func _describe_satisfied_condition(condition: Resource, event: Dictionary) -> String:
	if condition == null: return ""
	if condition is ConditionGroup:
		var grp := condition as ConditionGroup
		if grp.mode == ConditionGroup.Mode.NOT and grp.children.size() == 1:
			var inner := _describe_satisfied_condition(grp.children[0], event)
			return "!(%s)" % inner if not grp.negated else inner
		var parts := PackedStringArray()
		for child in grp.children:
			if child == null: continue
			if grp.mode == ConditionGroup.Mode.ANY and not grp.negated:
				if child.evaluate_effective(context, event):
					parts.append(_describe_satisfied_condition(child, event))
			else:
				parts.append(_describe_satisfied_condition(child, event))
		var joiner := " 且 " if grp.mode == ConditionGroup.Mode.ALL else " 或 "
		var joined := joiner.join(parts)
		if grp.negated:
			return "!(%s)" % joined
		return "(%s)" % joined if parts.size() > 1 else joined
	return _describe_condition_leaf(condition, event)


func _describe_condition_leaf(condition: Resource, event: Dictionary) -> String:
	if condition == null: return ""
	var neg := "!" if bool(condition.get("negated")) else ""
	if condition is TransitionCondition:
		var tc := condition as TransitionCondition
		match tc.kind:
			TransitionCondition.Kind.ACTION_COMPLETED:
				return neg + "动作完成时"
			TransitionCondition.Kind.EVENT:
				return neg + "收到事件 · %s" % String(tc.event_name)
			TransitionCondition.Kind.CONTINUOUS:
				return neg + "持续检查"
			TransitionCondition.Kind.SYSTEM_STATE:
				return neg + "系统状态 · %s" % SystemState.state_name(int(tc.required_state))
			TransitionCondition.Kind.ACTION_PHASE:
				var active_phases := PackedStringArray()
				for phase in tc.required_phases:
					if context != null and context.has_state(int(phase)):
						active_phases.append(SystemState.state_name(int(phase)))
				var phase_text := " / ".join(active_phases) if not active_phases.is_empty() else " / ".join(tc.selected_phase_names())
				return neg + "动作阶段 · %s" % phase_text
			TransitionCondition.Kind.ACTION_TAG:
				return neg + "存在TAG · %s" % _resolve_tag_caption(tc.required_tag)
			TransitionCondition.Kind.INPUT_PRESSED:
				var action_label := InputMapping.get_action_display_name(tc.input_action) if InputMapping.has_action(tc.input_action) else String(tc.input_action)
				var via_buffer := "（预输入）" if context != null and context.get_buffered_input() == tc.input_action else ""
				return neg + "按键按下 · %s%s" % [action_label, via_buffer]
			TransitionCondition.Kind.ON_GROUND:
				return neg + "当前处于地面"
			TransitionCondition.Kind.GROUND_DISTANCE:
				var ops := ["==", "!=", "<", "<=", ">", ">="]
				var op_idx := int(tc.ground_distance_operator)
				var op_str: String = ops[op_idx] if op_idx >= 0 and op_idx < ops.size() else ">="
				var actual: float = float(context.call("get_ground_distance", maxf(100.0, tc.ground_distance + 1.0))) if context != null and context.has_method("get_ground_distance") else NAN
				var actual_str := (" (实际 %.2fm)" % actual) if is_finite(actual) else (" (无限远)" if is_inf(actual) else "")
				return "%s距离地面 %s %s 米%s" % [neg, op_str, str(snappedf(tc.ground_distance, 0.01)), actual_str]
			TransitionCondition.Kind.PLAYBACK_DURATION:
				var ops := ["==", "!=", "<", "<=", ">", ">="]
				var op_idx := int(tc.playback_duration_operator)
				var op_str: String = ops[op_idx] if op_idx >= 0 and op_idx < ops.size() else ">"
				if tc.playback_duration_mode == TransitionCondition.PlaybackDurationMode.PERCENTAGE:
					var actual_pct: float = context.get_action_playback_progress() if context != null and context.has_method("get_action_playback_progress") else NAN
					var pct_int := roundi(tc.playback_duration * 100.0)
					var actual_str := (" (当前 %.0f%%)" % (actual_pct * 100.0)) if is_finite(actual_pct) else ""
					return "%s动画播放时长 %s %s (%d%%)%s" % [neg, op_str, str(snappedf(tc.playback_duration, 0.001)), pct_int, actual_str]
				var actual_sec: float = context.get_action_playback_seconds() if context != null and context.has_method("get_action_playback_seconds") else NAN
				var actual_str := (" (当前 %.2fs)" % actual_sec) if is_finite(actual_sec) else ""
				return "%s动画播放时长 %s %s 秒%s" % [neg, op_str, str(snappedf(tc.playback_duration, 0.01)), actual_str]
	if condition is ValueCondition:
		var vc := condition as ValueCondition
		var key_str := String(vc.key)
		if vc.operator == ValueCondition.Operator.EXISTS:
			if vc.source == ValueCondition.Source.ACTION_TAG:
				return neg + "动作标签 · %s" % _resolve_tag_caption(vc.key)
			var prefix := "事件." if vc.source == ValueCondition.Source.EVENT_PAYLOAD else ""
			return "%s%s%s 已存在" % [neg, prefix, key_str]
		var ops := ["==", "!=", "<", "<=", ">", ">="]
		var op_idx := int(vc.operator)
		var op_str: String = ops[op_idx] if op_idx >= 0 and op_idx < ops.size() else "=="
		var expected_str := ""
		match vc.value_type:
			ValueCondition.ValueType.BOOL: expected_str = "true" if vc.bool_value else "false"
			ValueCondition.ValueType.INT: expected_str = str(vc.int_value)
			ValueCondition.ValueType.FLOAT: expected_str = str(snappedf(vc.float_value, 0.001))
			ValueCondition.ValueType.STRING: expected_str = "\"%s\"" % vc.string_value
		var actual_suffix := ""
		if context != null:
			if vc.source == ValueCondition.Source.PARAMETER and context.parameters.has(vc.key):
				var cur: Variant = context.get_effective_parameter(vc.key) if context.has_method("get_effective_parameter") else context.parameters[vc.key]
				actual_suffix = " (当前 %s)" % _format_cond_val(cur)
			elif vc.source == ValueCondition.Source.EVENT_PAYLOAD:
				var payload: Dictionary = event.get("payload", {})
				if payload.has(vc.key):
					actual_suffix = " (当前 %s)" % _format_cond_val(payload[vc.key])
		var lhs := key_str
		if vc.source == ValueCondition.Source.EVENT_PAYLOAD: lhs = "事件." + key_str
		elif vc.source == ValueCondition.Source.ACTION_TAG: lhs = "标签." + _resolve_tag_caption(vc.key)
		return "%s%s %s %s%s" % [neg, lhs, op_str, expected_str, actual_suffix]
	return neg + "自定义条件"


func _resolve_tag_caption(tag_id: StringName) -> String:
	var managed := TagCatalogAccess.tag_name(tag_id)
	return String(managed) if not managed.is_empty() else String(tag_id)


static func _format_cond_val(val: Variant) -> String:
	if val is float: return str(snappedf(val, 0.01))
	if val is bool: return "true" if val else "false"
	return str(val).substr(0, 32)


func _on_boundary(_frame: int) -> void:
	if not _advancing_action or not _can_continue():
		return
	_tick_events.append_array(_drain_events())
	_pending = _select_transition(_tick_events)
	if not _pending.is_empty():
		# Halt old action work now, commit only after its advance() has unwound.
		context.cancel_requested = true


func _on_loop(iteration: int) -> void:
	notification_emitted.emit(&"action_looped", {"iteration": iteration})


func _drain_events() -> Array[Dictionary]:
	var events := context.take_events()
	for event in events:
		notification_emitted.emit(&"event_received", event.duplicate(true))
	return events


func _on_completed() -> void:
	notification_emitted.emit(&"action_completed", {"state": current_state_id,
		"execution_id": context.active_execution_id})


func _action_completed() -> bool:
	return _direct_completion_active or (player != null and player.finished)


func _on_before_boundary(boundary_frame: float, action_elapsed: float) -> void:
	if not running or player == null or animation_adapter == null or animation_adapter.is_direct_playing():
		return
	if _initial_pose_synced and is_equal_approx(boundary_frame, 0.0) and is_equal_approx(action_elapsed, 0.0):
		_initial_pose_synced = false
		_tick_synced_exec = player.execution_id
		_tick_synced_frame = boundary_frame
		_tick_synced_elapsed = action_elapsed
		return
	_initial_pose_synced = false
	_sample_animation_at(boundary_frame, action_elapsed)


func _sync_animation() -> void:
	if animation_adapter != null and animation_adapter.is_direct_playing():
		return
	if animation_adapter != null and player != null and running:
		var state := _states.get(current_state_id) as State
		var force := state != null and state.blend_space != null
		_sample_animation_at(player.frame, player.elapsed_seconds, force)


func _sample_animation_at(sample_frame: float, sample_elapsed: float, force: bool = false) -> void:
	if animation_adapter == null or player == null or not running:
		return
	if not force and _tick_synced_exec == player.execution_id and is_equal_approx(_tick_synced_frame, sample_frame) and is_equal_approx(_tick_synced_elapsed, sample_elapsed):
		return
	if not animation_adapter.sample(sample_frame, sample_elapsed, context.parameters):
		context.fail(animation_adapter.last_error)
		return
	_tick_synced_exec = player.execution_id
	_tick_synced_frame = sample_frame
	_tick_synced_elapsed = sample_elapsed


func _can_continue() -> bool:
	return running and _stop_reason.is_empty() and context.error_message.is_empty()


func _finish_operation() -> void:
	if context != null and not context.error_message.is_empty():
		last_error = context.error_message
		_stop_reason = &"execution_error"
	if not _stop_reason.is_empty():
		var reason := _stop_reason
		running = false
		if animation_adapter != null:
			animation_adapter.hold()
		_exit(reason)
		stopped.emit(reason)
		if not context.error_message.is_empty():
			last_error = context.error_message
			reason = &"execution_error"
		context.reset_runtime()
		context.release(self)
		_stop_reason = &""
		if reason == &"execution_error":
			execution_failed.emit(last_error)
	_busy = false


func _on_action_activated(execution: int, action: Resource) -> void:
	# Interval graphs own their lifetimes. Never also start the legacy whole-action graph.
	action_activated.emit(action.id, &"" if action.has_blueprint_intervals() else action.blueprint_id, execution)


func _on_action_deactivated(execution: int, reason: StringName, action: Resource) -> void:
	action_deactivated.emit(action.id, execution, reason)
