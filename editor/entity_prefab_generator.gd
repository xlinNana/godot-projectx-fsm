@tool
extends RefCounted
## A prefab owns its blackboard and references standalone FSM/blueprint files.

const Prefab = preload("res://addons/projectx_fsm/runtime/entity_prefab.gd")
const Definition = preload("res://addons/projectx_fsm/resources/fsm_definition.gd")
const State = preload("res://addons/projectx_fsm/resources/state.gd")
const Graph = preload("res://addons/projectx_blueprint/graph_definition.gd")
const Schema = preload("res://addons/projectx_blueprint/blackboard_schema.gd")
const Clip = preload("res://addons/projectx_fsm/resources/action_clip.gd")
const Interval = preload("res://addons/projectx_fsm/resources/action_interval.gd")
const MovementPolicy = preload("res://addons/projectx_fsm/resources/behaviors/movement_policy.gd")
const Transition = preload("res://addons/projectx_fsm/resources/transition.gd")
const ValueCondition = preload("res://addons/projectx_fsm/resources/conditions/value_condition.gd")
const SOURCE_EXTENSIONS = ["glb", "gltf", "fbx", "tscn", "scn"]
const PREFAB_SCRIPT_PATH = "res://addons/projectx_fsm/runtime/entity_prefab.gd"
const DEFAULT_FSM_DIRECTORY = "res://Assets/FSM"
const DEFAULT_BLUEPRINT_DIRECTORY = "res://Assets/Blueprints"


static func is_supported_source(path: String) -> bool:
	return _project_path_error(path).is_empty() and path.get_extension().to_lower() in SOURCE_EXTENSIONS \
		and FileAccess.file_exists(path)


static func generate(source_path: String, output_directory: String, entity_name: String, bindings: Dictionary = {}, output_directories: Dictionary = {}, character_options: Dictionary = {}) -> Dictionary:
	var character_error := _character_options_error(character_options)
	if not character_error.is_empty(): return _failure(character_error)
	var physical: bool = character_options.get("enabled", false)
	var directory_error := _project_path_error(output_directory)
	if not directory_error.is_empty(): return _failure("输出目录：" + directory_error)
	var name_error := _name_error(entity_name)
	if not name_error.is_empty(): return _failure(name_error)
	var directory := _directory_path(output_directory)
	var target := directory.path_join(entity_name + ".tscn")
	if _exists(target): return _failure("目标已存在，请更换名称或目录：" + target)
	if FileAccess.file_exists(directory): return _failure("输出目录指向了一个文件")
	for key in bindings:
		if key not in ["fsm_definition", "object_blueprint", "blackboard_schema"]:
			return _failure("未知的行为绑定：" + String(key))
	if bindings.get("fsm_definition") != null and not bindings.fsm_definition is Definition:
		return _failure("FSM 必须是 PXFsmDefinition 资源")
	if bindings.get("object_blueprint") != null and not bindings.object_blueprint is Graph:
		return _failure("对象蓝图必须是 PXBlueprintGraph 资源")
	if bindings.get("blackboard_schema") != null and not bindings.blackboard_schema is Schema:
		return _failure("共享黑板必须是 PXBlackboardSchema 资源")
	for key in output_directories:
		if key not in ["fsm_directory", "blueprint_directory"]:
			return _failure("未知的资源输出目录：" + String(key))
	var fsm_source: Definition = bindings.get("fsm_definition")
	var graph_source: Graph = bindings.get("object_blueprint")
	var new_fsm := not is_external_behavior(fsm_source)
	var new_graph := not is_external_behavior(graph_source)
	var fsm_path := fsm_source.resource_path if not new_fsm else ""
	var graph_path := graph_source.resource_path if not new_graph else ""
	if new_fsm:
		var fsm_directory = output_directories.get("fsm_directory", DEFAULT_FSM_DIRECTORY)
		if not fsm_directory is String: return _failure("FSM 目录必须是项目路径")
		var fsm_error := _project_path_error(fsm_directory)
		if not fsm_error.is_empty(): return _failure("FSM 目录：" + fsm_error)
		fsm_path = _directory_path(fsm_directory).path_join(entity_name + "_fsm.tres")
	if new_graph:
		var graph_directory = output_directories.get("blueprint_directory", DEFAULT_BLUEPRINT_DIRECTORY)
		if not graph_directory is String: return _failure("对象蓝图目录必须是项目路径")
		var graph_error := _project_path_error(graph_directory)
		if not graph_error.is_empty(): return _failure("对象蓝图目录：" + graph_error)
		graph_path = _directory_path(graph_directory).path_join(entity_name + "_blueprint.tres")
	var new_targets := PackedStringArray([target])
	if new_fsm: new_targets.append(fsm_path)
	if new_graph: new_targets.append(graph_path)
	for path in new_targets:
		if _exists(path): return _failure("目标已存在，请更换名称或目录：" + path)
		var parent := "res://"
		for part in path.get_base_dir().trim_prefix("res://").split("/", false):
			parent = parent.path_join(part)
			if FileAccess.file_exists(parent): return _failure("输出目录指向了一个文件：" + parent)
	var inspected := inspect_source(source_path)
	if not inspected.ok: return inspected
	var warnings: PackedStringArray = inspected.warnings.duplicate()
	var node := Prefab.new()
	node.name = entity_name.validate_node_name()
	node.display_name = entity_name
	node.model_scene = inspected.scene
	if inspected.has_animations:
		node.animation_sources = [inspected.scene]
	node.fsm_definition = fsm_source.duplicate(true) if new_fsm and fsm_source != null else fsm_source
	if node.fsm_definition == null:
		node.fsm_definition = _character_fsm(float(character_options.get("move_speed", 4.5))) if physical else _default_fsm()
	if new_fsm: node.fsm_definition.resource_local_to_scene = false
	# A supplied schema is a template. Each prefab owns a fresh embedded copy.
	var schema_source: Schema = bindings.get("blackboard_schema")
	node.blackboard_schema = schema_source.duplicate(true) if schema_source != null else null
	if node.blackboard_schema == null: node.blackboard_schema = _default_schema()
	node.blackboard_schema.resource_local_to_scene = true
	if physical:
		var schema_error := _add_character_feedback(node.blackboard_schema)
		if not schema_error.is_empty():
			node.free()
			return _failure(schema_error)
	node.object_blueprint = graph_source.duplicate(true) if new_graph and graph_source != null else graph_source
	if node.object_blueprint == null:
		var use_active := _has_active_field(node.blackboard_schema)
		node.object_blueprint = _default_graph(entity_name, use_active)
		if not use_active:
			warnings.append("所选黑板未声明可写的 bool active，默认蓝图只创建生命周期入口。")
	if new_graph: node.object_blueprint.resource_local_to_scene = false
	if bindings.get("fsm_definition") != null or bindings.get("object_blueprint") != null:
		warnings.append("已引用所选行为资源；其中使用的业务能力、事件和动画需要在预制体中配置。")
	if physical and fsm_source != null:
		warnings.append("已保留所选 FSM；需要移动的动作请配置移动策略区间。物理模板不会改写所选 FSM。")
	var errors: PackedStringArray = node.entity_profile.validate()
	if not errors.is_empty():
		node.free()
		return _failure("行为配置未通过校验：\n" + "\n".join(errors))
	# Validate the complete bundle before writing. Only new files belong to this
	# transaction; reused behavior resources are never saved or removed here.
	for path in new_targets:
		var made_dir := DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		if made_dir != OK:
			node.free()
			return _failure("无法创建输出目录 %s：%s" % [path.get_base_dir(), error_string(made_dir)])
	var created := PackedStringArray()
	var saved := OK
	var failed_path := ""
	if new_fsm:
		failed_path = fsm_path
		saved = _save_new_resource(node.fsm_definition, fsm_path, created)
	if saved == OK and new_graph:
		failed_path = graph_path
		saved = _save_new_resource(node.object_blueprint, graph_path, created)
	if saved == OK:
		var scene := PackedScene.new()
		failed_path = target
		var scene_root: Node = _character_root(node, character_options) if physical else node
		saved = scene.pack(scene_root)
		if saved == OK: saved = _save_new_resource(scene, target, created)
		scene_root.free()
	else:
		node.free()
	if saved != OK:
		_rollback(created)
		return _failure("生成失败 %s：%s；本次新建文件已撤回" % [failed_path, error_string(saved)])
	return {"ok": true, "error": "", "prefab_path": target, "fsm_path": fsm_path,
		"blueprint_path": graph_path, "entity_node_path": "Entity" if physical else ".", "warnings": warnings}


static func _character_options_error(options: Dictionary) -> String:
	for key in options:
		if key not in ["enabled", "radius", "height", "move_speed"]:
			return "未知的物理角色选项：" + String(key)
	if not options.get("enabled", false) is bool: return "物理角色 enabled 必须是 bool"
	for key in ["radius", "height", "move_speed"]:
		var value: Variant = options.get(key, {"radius": 0.35, "height": 1.7, "move_speed": 4.5}[key])
		if not (value is int or value is float) or not is_finite(float(value)) or float(value) < 0.0:
			return "物理角色 %s 必须是有限的非负数" % key
	if float(options.get("radius", 0.35)) <= 0.0 or float(options.get("height", 1.7)) <= 0.0:
		return "胶囊半径与高度必须大于零"
	if float(options.get("height", 1.7)) < 2.0 * float(options.get("radius", 0.35)):
		return "胶囊高度不能小于直径"
	return ""


static func _add_character_feedback(schema: Schema) -> String:
	for key in ["move_x", "move_y", "move_speed"]:
		if schema.fields.has(key):
			var field: Variant = schema.fields[key]
			if not field is Dictionary or field.get("type") != TYPE_FLOAT or field.get("writable", true) != false:
				return "物理角色反馈字段 %s 必须是只读 float；请修正所选黑板模板" % key
		else:
			schema.fields[key] = {"type": TYPE_FLOAT, "default": 0.0, "writable": false}
		if not schema.field_order.has(key): schema.field_order.append(key)
	return ""


static func _character_root(entity: Prefab, options: Dictionary) -> CharacterBody3D:
	var body: CharacterBody3D = load("res://addons/projectx_fsm/runtime/character_body.gd").new()
	body.name = entity.name
	body.collision_layer = 2
	body.floor_snap_length = 0.25
	var collision := CollisionShape3D.new()
	collision.name = "Collision"
	var shape := CapsuleShape3D.new()
	shape.radius = float(options.get("radius", 0.35))
	shape.height = float(options.get("height", 1.7))
	collision.shape = shape
	collision.position.y = shape.height / 2.0
	body.add_child(collision)
	collision.owner = body
	var motor: Node = load("res://addons/projectx_fsm/runtime/character_motor.gd").new()
	motor.name = "Locomotion"
	body.add_child(motor)
	motor.owner = body
	motor.set("body", body)
	entity.name = "Entity"
	entity.autostart = false
	entity.automatic_physics = false
	entity.capability_paths[&"motor"] = NodePath("../Locomotion")
	body.add_child(entity)
	entity.owner = body
	body.set("entity", entity)
	body.set("motor", motor)
	return body


static func _character_fsm(speed: float) -> Definition:
	var definition := _default_fsm()
	var moving := State.new()
	moving.id = &"move"
	moving.display_name = "移动"
	moving.editor_position = Vector2(320.0, 0.0)
	var clip := Clip.new()
	clip.id = &"move"
	clip.display_name = "移动"
	clip.frames_per_second = Clip.default_frames_per_second()
	clip.total_frames = maxi(1, roundi(clip.frames_per_second))
	clip.looping = true
	var interval := Interval.new()
	interval.id = &"movement"
	interval.display_name = "输入移动"
	interval.end_frame = clip.total_frames
	var policy := MovementPolicy.new()
	policy.speed = speed
	interval.behavior = policy
	clip.intervals = [interval]
	moving.action = clip
	definition.states.append(moving)
	for entering in [true, false]:
		var transition := Transition.new()
		transition.id = &"start_move" if entering else &"stop_move"
		transition.source = &"idle" if entering else &"move"
		transition.target = &"move" if entering else &"idle"
		var condition := ValueCondition.new()
		condition.key = &"move_speed"
		condition.value_type = ValueCondition.ValueType.FLOAT
		condition.operator = ValueCondition.Operator.GREATER if entering else ValueCondition.Operator.LESS_EQUAL
		transition.condition = condition
		definition.transitions.append(transition)
	return definition


static func is_external_behavior(resource: Resource) -> bool:
	if resource == null: return false
	var path := resource.resource_path
	return path.begins_with("res://") and not path.contains("::") \
		and path.get_extension().to_lower() in ["tres", "res"] and FileAccess.file_exists(path)


static func _directory_path(path: String) -> String:
	return path if path == "res://" else path.trim_suffix("/")


static func _save_new_resource(resource: Resource, target: String, created: PackedStringArray) -> Error:
	if _exists(target): return ERR_ALREADY_EXISTS
	var temporary := target.get_base_dir().path_join(".px_entity_" + Resource.generate_scene_unique_id() + "." + target.get_extension())
	if _exists(temporary): return ERR_ALREADY_EXISTS
	var saved := ResourceSaver.save(resource, temporary)
	if saved == OK and _exists(target): saved = ERR_ALREADY_EXISTS
	if saved == OK: saved = DirAccess.rename_absolute(temporary, target)
	if saved != OK:
		_remove_temporary(temporary)
		return saved
	created.append(target)
	# Only newly constructed resources are passed here. Establish the standalone
	# path before packing the scene, so its behavior fields become ExtResources.
	resource.take_over_path(target)
	return OK


static func _rollback(created: PackedStringArray) -> void:
	for index in range(created.size() - 1, -1, -1):
		DirAccess.remove_absolute(created[index])


static func inspect_source(path: String) -> Dictionary:
	if not is_supported_source(path):
		return _failure("请选择项目内已导入的 3D 模型或场景（GLB / glTF / FBX / TSCN / SCN）")
	var scene := ResourceLoader.load(path) as PackedScene
	if scene == null: return _failure("源文件无法加载为场景，请先完成模型导入")
	var state := scene.get_state()
	if state.get_node_count() == 0 or not _inherits(_root_type(state), &"Node3D"):
		return _failure("源模型的根节点必须是 Node3D")
	var information := {"has_skeleton": false, "has_animations": false, "contains_entity": false}
	_inspect_state(state, information, {})
	if information.contains_entity:
		return _failure("源场景已经包含对象预制体，请选择原始模型，避免重复封装")
	var warnings := PackedStringArray()
	if not information.has_skeleton:
		warnings.append("源模型没有 Skeleton3D，将生成可运行逻辑的静态对象预制体。")
	if not information.has_animations:
		warnings.append("源模型未包含动画；可稍后添加匹配骨架的动画。")
	return {"ok": true, "error": "", "scene": scene, "has_skeleton": information.has_skeleton,
		"has_animations": information.has_animations, "warnings": warnings}


static func _inspect_state(state: SceneState, information: Dictionary, visited: Dictionary) -> void:
	if state == null or visited.has(state.get_instance_id()): return
	visited[state.get_instance_id()] = true
	_inspect_state(state.get_base_scene_state(), information, visited)
	for index in state.get_node_count():
		if _inherits(state.get_node_type(index), &"Skeleton3D"): information.has_skeleton = true
		for property_index in state.get_node_property_count(index):
			var property_name := state.get_node_property_name(index, property_index)
			var value = state.get_node_property_value(index, property_index)
			if property_name == &"script" and value is Script and _is_prefab_script(value):
				information.contains_entity = true
			if String(property_name).begins_with("libraries/") and value is AnimationLibrary:
				if _library_has_animation(value): information.has_animations = true
			if property_name == &"libraries" and value is Dictionary:
				for library in value.values():
					if library is AnimationLibrary and _library_has_animation(library):
						information.has_animations = true
		var nested := state.get_node_instance(index)
		if nested != null: _inspect_state(nested.get_state(), information, visited)


static func _library_has_animation(library: AnimationLibrary) -> bool:
	for animation in library.get_animation_list():
		if animation != &"RESET": return true
	return false


static func _root_type(state: SceneState) -> StringName:
	if state == null or state.get_node_count() == 0: return &""
	var type := state.get_node_type(0)
	if not type.is_empty(): return type
	var instance := state.get_node_instance(0)
	if instance != null: return _root_type(instance.get_state())
	return _root_type(state.get_base_scene_state())


static func _inherits(type: StringName, base: StringName) -> bool:
	return type == base or (not type.is_empty() and ClassDB.class_exists(type) and ClassDB.is_parent_class(type, base))


static func _is_prefab_script(script: Script) -> bool:
	while script != null:
		if script.resource_path == PREFAB_SCRIPT_PATH: return true
		script = script.get_base_script()
	return false


static func _default_fsm() -> Definition:
	var definition := Definition.new()
	var idle := State.new()
	idle.id = &"idle"
	idle.display_name = "待机"
	definition.initial_state = idle.id
	definition.states = [idle]
	return definition


static func _default_schema() -> Schema:
	var schema := Schema.new()
	schema.fields = {"active": {"type": TYPE_BOOL, "default": false, "writable": true}}
	return schema


static func _has_active_field(schema: Schema) -> bool:
	var field = schema.fields.get("active")
	return field is Dictionary and field.get("type") == TYPE_BOOL and field.get("writable", true) == true


static func _default_graph(entity_name: String, use_active: bool) -> Graph:
	var graph := Graph.new()
	graph.display_name = entity_name + " 对象逻辑"
	graph.nodes = [
		{"id": "enter", "type": "entry", "config": {"event": "enter"}, "next": {"out": "activate"} if use_active else {}},
		{"id": "exit", "type": "entry", "config": {"event": "exit"}, "next": {"out": "deactivate"} if use_active else {}},
	]
	if use_active:
		graph.nodes.append_array([
			{"id": "yes", "type": "constant", "config": {"value": true}},
			{"id": "no", "type": "constant", "config": {"value": false}},
			{"id": "activate", "type": "write", "config": {"key": "active"}, "inputs": {"value": "yes"}},
			{"id": "deactivate", "type": "write", "config": {"key": "active"}, "inputs": {"value": "no"}},
		])
	return graph


static func _project_path_error(path: String) -> String:
	if not path.begins_with("res://"): return "路径必须位于项目 res:// 内"
	if path.contains("\\") or path.trim_prefix("res://").contains("//"): return "请使用规范的 res:// 路径"
	for part in path.trim_prefix("res://").split("/", false):
		if part in [".", ".."]: return "路径不能包含 . 或 .."
		if part in [".godot", ".git", ".agents", ".codex"]: return "不能写入项目缓存或管理目录"
		if not part.is_valid_filename() or part.ends_with(".") or part.ends_with(" "):
			return "路径包含无效目录名"
	return ""


static func _name_error(entity_name: String) -> String:
	for character in entity_name:
		if character.unicode_at(0) < 32 or character.unicode_at(0) == 127:
			return "预制体名称不能包含控制字符"
	if entity_name.is_empty() or not entity_name.is_valid_filename() or entity_name in [".", ".."]:
		return "预制体名称必须是有效文件名，不能包含路径分隔符"
	if entity_name != entity_name.strip_edges() or entity_name.ends_with("."):
		return "预制体名称不能以空格或句点结尾"
	var base := entity_name.get_slice(".", 0).to_upper()
	if base in ["CON", "PRN", "AUX", "NUL"] or (base.length() == 4 and base.left(3) in ["COM", "LPT"] and base.right(1) in ["1", "2", "3", "4", "5", "6", "7", "8", "9"]):
		return "预制体名称是系统保留文件名"
	return ""


static func _exists(path: String) -> bool:
	return FileAccess.file_exists(path) or DirAccess.dir_exists_absolute(path)


static func _remove_temporary(path: String) -> void:
	if FileAccess.file_exists(path): DirAccess.remove_absolute(path)


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message, "prefab_path": "", "warnings": PackedStringArray()}
