@tool
class_name PXEntityProfile
extends Resource
## The single assembly root for entity behavior and optional presentation.
## Entity scenes reference profiles; the reverse scene link is only a hint.

const Definition = preload("res://addons/projectx_fsm/resources/fsm_definition.gd")
const Graph = preload("res://addons/projectx_blueprint/graph_definition.gd")
const Schema = preload("res://addons/projectx_blueprint/blackboard_schema.gd")
const VisualProfile = preload("res://addons/projectx_fsm/resources/visual_profile.gd")
const BlueprintInterval = preload("res://addons/projectx_blueprint/interval_behavior.gd")

@export var display_name: String = "对象配置"
@export_file("*.tscn", "*.scn") var entity_scene_path: String
@export var fsm: Definition
@export var object_blueprint: Graph
@export var blackboard_schema: Schema
@export var visual_profile: VisualProfile


func blueprint_graphs() -> Array[Resource]:
	var graphs: Array[Resource] = []
	if object_blueprint != null: graphs.append(object_blueprint)
	if fsm == null: return graphs
	for state in fsm.states:
		if state == null or state.action == null: continue
		for interval in state.action.intervals:
			if interval != null and interval.behavior is BlueprintInterval:
				graphs.append(interval.behavior.graph)
	return graphs


func validate() -> PackedStringArray:
	var errors := PackedStringArray()
	if fsm == null:
		errors.append("Entity profile requires an FSM")
	else:
		errors.append_array(fsm.validate())
	if blackboard_schema != null: errors.append_array(blackboard_schema.validate())
	if fsm != null:
		var fields: Dictionary = blackboard_schema.fields if blackboard_schema != null else {}
		for state in fsm.states:
			if state != null and state.blend_space != null:
				errors.append_array(state.blend_space.validate_parameters(fields))
		if not fields.is_empty():
			errors.append_array(fsm.validate_against_schema(fields))
	var graphs := blueprint_graphs()
	if not graphs.is_empty() and blackboard_schema == null:
		errors.append("Blueprint bindings require the entity's shared blackboard schema")
	var ids := {}
	for graph in graphs:
		if graph == null:
			errors.append("Missing blueprint graph")
			continue
		if graph.graph_id.is_empty(): errors.append("Blueprint graph ID is required")
		if ids.has(graph.graph_id) and not _same_graph(ids[graph.graph_id], graph):
			errors.append("Duplicate blueprint graph ID: " + String(graph.graph_id))
		ids[graph.graph_id] = graph
	return errors


static func _same_graph(first: Resource, second: Resource) -> bool:
	return first == second or (first.format_version == second.format_version and first.nodes == second.nodes \
		and first.events == second.events and first.variables == second.variables)
