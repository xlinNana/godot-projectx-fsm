@tool
class_name PXFsmDefinition
extends Resource

const State = preload("res://addons/projectx_fsm/resources/state.gd")
const Transition = preload("res://addons/projectx_fsm/resources/transition.gd")
const SystemState = preload("res://addons/projectx_fsm/resources/behaviors/system_state.gd")
const Group = preload("res://addons/projectx_fsm/resources/conditions/condition_group.gd")
@export var initial_state: StringName
@export var states: Array[State] = []
@export var transitions: Array[Transition] = []


func validate() -> PackedStringArray:
	var errors := PackedStringArray()
	var ids := {}
	for state in states:
		if state == null:
			errors.append("Null state")
			continue
		if state.id.is_empty() or ids.has(state.id):
			errors.append("Missing or duplicate state ID: %s" % state.id)
		ids[state.id] = true
		if state.kind not in [State.Kind.STATE, State.Kind.ALIAS, State.Kind.CONDUIT, State.Kind.BLEND_2D]:
			errors.append("Invalid node type: %s" % state.id)
		if not state.is_concrete() and state.action != null:
			errors.append("Virtual node %s cannot own an action" % state.id)
		if state.is_concrete() and state.action != null:
			errors.append_array(state.action.validate())
		if state.kind == State.Kind.BLEND_2D:
			if state.action == null:
				errors.append("Blend state %s requires an action clock" % state.id)
			elif not state.action.root_motion_track.is_empty():
				errors.append("Blend state %s requires in-place animation" % state.id)
			if state.blend_space == null:
				errors.append("Blend state %s requires a blend space" % state.id)
			else:
				errors.append_array(state.blend_space.validate())
		elif state.blend_space != null:
			errors.append("Only 2D blend states can own a blend space: %s" % state.id)
	for state in states:
		if state == null: continue
		if state.kind == State.Kind.ALIAS:
			if state.alias_mode not in [State.AliasMode.SINGLE, State.AliasMode.ANYSTATE, State.AliasMode.NORMAL]:
				errors.append("Invalid alias mode: %s" % state.id)
			if state.alias_mode == State.AliasMode.SINGLE and state.alias_states.size() != 1:
				errors.append("Single alias %s must select exactly one state" % state.id)
			if state.alias_mode == State.AliasMode.NORMAL and state.alias_states.is_empty():
				errors.append("Normal alias %s must select at least one state" % state.id)
			if state.alias_mode == State.AliasMode.ANYSTATE and not state.alias_states.is_empty():
				errors.append("AnyState alias %s cannot select states" % state.id)
			var members := {}
			for member in state.alias_states:
				var referenced := find_state(member)
				if members.has(member) or referenced == null or not referenced.is_concrete():
					errors.append("Alias %s has a duplicate or invalid concrete state: %s" % [state.id, member])
				members[member] = true
		elif state.kind == State.Kind.CONDUIT and state.conduit_condition != null:
			_validate_condition(state.conduit_condition, {}, errors)
	if initial_state.is_empty() or not ids.has(initial_state):
		errors.append("Initial state must reference an existing state")
	elif resolve_state(initial_state).is_empty():
		errors.append("Initial state must be a concrete state or a configured Single alias")
	var edge_ids := {}
	for edge in transitions:
		if edge == null:
			errors.append("Null transition")
			continue
		if edge.id.is_empty() or edge_ids.has(edge.id):
			errors.append("Missing or duplicate transition ID: %s" % edge.id)
		edge_ids[edge.id] = true
		if not edge.source.is_empty() and not ids.has(edge.source):
			errors.append("Transition %s has an unknown source" % edge.id)
		if not ids.has(edge.target):
			errors.append("Transition %s has an unknown target" % edge.id)
		elif not find_state(edge.target).accepts_incoming():
			errors.append("Transition %s cannot enter a Normal or AnyState alias" % edge.id)
		if not is_finite(edge.blend_seconds) or edge.blend_seconds < 0.0:
			errors.append("Transition %s has an invalid blend duration" % edge.id)
		if edge.rules == null:
			_validate_legacy_transition(edge, errors)
		else:
			_validate_transition_rules(edge, errors)
	var visited := {}
	for state in states:
		if state != null and state.kind == State.Kind.CONDUIT:
			_validate_conduit(state.id, {}, visited, errors)
	return errors


func _validate_legacy_transition(edge: Transition, errors: PackedStringArray) -> void:
	if edge.trigger == Transition.Trigger.EVENT and edge.event_name.is_empty():
		errors.append("Event transition %s needs an event name" % edge.id)
	if edge.interrupt == Transition.Interrupt.REQUIRE_TAG and edge.required_tag.is_empty():
		errors.append("Tag-gated transition %s needs a tag" % edge.id)
	if edge.interrupt == Transition.Interrupt.REQUIRE_STATE and not SystemState.is_valid(edge.required_state):
		errors.append("State-gated transition %s needs a valid system state" % edge.id)
	if edge.condition != null:
		_validate_condition(edge.condition, {}, errors)


func _validate_transition_rules(edge: Transition, errors: PackedStringArray) -> void:
	if edge.rules.mode not in [Transition.Rules.Mode.ALL, Transition.Rules.Mode.ANY]:
		errors.append("Transition %s has an invalid condition combination mode" % edge.id)
	for condition in edge.rules.conditions:
		if condition == null:
			errors.append("Transition %s has a null condition" % edge.id)
			continue
		var condition_errors := PackedStringArray()
		_validate_condition(condition, {}, condition_errors)
		for error in condition_errors:
			errors.append("Transition %s: %s" % [edge.id, error])


func find_state(id: StringName) -> State:
	for state in states:
		if state != null and state.id == id: return state
	return null


## Virtual nodes never become the active state. Single aliases resolve directly.
func resolve_state(id: StringName) -> StringName:
	var state := find_state(id)
	if state == null: return &""
	if state.is_concrete(): return id
	if state.kind == State.Kind.ALIAS and state.alias_mode == State.AliasMode.SINGLE and state.alias_states.size() == 1:
		var selected := find_state(state.alias_states[0])
		if selected != null and selected.is_concrete(): return selected.id
	return &""


func source_matches(source: StringName, active: StringName) -> bool:
	if source.is_empty(): return true # Legacy AnyState transitions remain valid.
	var state := find_state(source)
	if state == null: return false
	if state.is_concrete(): return source == active
	return state.kind == State.Kind.ALIAS and (state.alias_mode == State.AliasMode.ANYSTATE or active in state.alias_states)


## Structural sources for pose-only previews, without evaluating game conditions.
func preview_sources(source: StringName, visited: Dictionary = {}) -> Array[State]:
	var result: Array[State] = []
	if visited.has(source): return result
	var path := visited.duplicate()
	path[source] = true
	var node := find_state(source)
	if node != null and node.kind == State.Kind.CONDUIT:
		for edge in transitions:
			if edge == null or edge.target != source: continue
			for state in preview_sources(edge.source, path):
				if not result.has(state): result.append(state)
	else:
		for state in states:
			if state != null and state.is_concrete() and source_matches(source, state.id): result.append(state)
	return result


func _validate_conduit(id: StringName, ancestors: Dictionary, visited: Dictionary, errors: PackedStringArray) -> void:
	if ancestors.has(id):
		errors.append("Cyclic conduit route: %s" % id)
		return
	if visited.has(id): return
	var path := ancestors.duplicate()
	path[id] = true
	var outgoing := false
	for edge in transitions:
		if edge == null or edge.source != id: continue
		outgoing = true
		var target := find_state(edge.target)
		if target != null and target.kind == State.Kind.CONDUIT:
			_validate_conduit(target.id, path, visited, errors)
	if not outgoing: errors.append("Conduit %s needs an outgoing transition" % id)
	visited[id] = true


func _validate_condition(condition: Resource, ancestors: Dictionary, errors: PackedStringArray) -> void:
	if ancestors.has(condition.get_instance_id()):
		errors.append("Cyclic condition group")
		return
	var path := ancestors.duplicate()
	path[condition.get_instance_id()] = true
	errors.append_array(condition.validate())
	if condition is Group:
		for child in condition.children:
			if child == null:
				errors.append("Null child condition")
			else:
				_validate_condition(child, path, errors)


func validate_against_schema(fields: Dictionary) -> PackedStringArray:
	var errors := PackedStringArray()
	if fields.is_empty():
		return errors
	for state in states:
		if state != null and state.kind == State.Kind.CONDUIT and state.conduit_condition != null:
			_validate_condition_schema(state.conduit_condition, fields, {}, errors)
	for edge in transitions:
		if edge == null:
			continue
		var edge_errors := PackedStringArray()
		if edge.rules != null:
			for condition in edge.rules.conditions:
				if condition != null:
					_validate_condition_schema(condition, fields, {}, edge_errors)
		elif edge.condition != null:
			_validate_condition_schema(edge.condition, fields, {}, edge_errors)
		for err in edge_errors:
			errors.append("Transition %s: %s" % [edge.id, err])
	return errors


func _validate_condition_schema(condition: Resource, fields: Dictionary, ancestors: Dictionary, errors: PackedStringArray) -> void:
	if ancestors.has(condition.get_instance_id()):
		return
	var path := ancestors.duplicate()
	path[condition.get_instance_id()] = true
	if condition.has_method("validate_against_schema"):
		errors.append_array(condition.validate_against_schema(fields))
	if condition is Group:
		for child in condition.children:
			if child != null:
				_validate_condition_schema(child, fields, path, errors)
