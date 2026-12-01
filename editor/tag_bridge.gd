@tool
extends RefCounted
## Editor availability is independent of runtime catalog resolution.

const Access = preload("res://addons/projectx_fsm/resources/tag_catalog_access.gd")
const Tag = preload("res://addons/projectx_fsm/resources/behaviors/action_tag.gd")
const Blueprint = preload("res://addons/projectx_blueprint/interval_behavior.gd")
const Track = preload("res://addons/projectx_fsm/resources/action_track.gd")
const SystemState = preload("res://addons/projectx_fsm/resources/behaviors/system_state.gd")


static func is_available() -> bool:
	return bool(Engine.get_meta(&"projectx_tags_enabled", false)) and Access.catalog() != null


static func tags() -> Array[Dictionary]:
	var source := Access.catalog()
	return source.get_tags() if source != null else []


static func tag_name(id: StringName) -> String:
	return String(Access.tag_name(id))


static func behavior_is_tag(behavior: Resource) -> bool:
	return behavior is Tag and behavior.is_managed()


static func behavior_kind(behavior: Resource) -> int:
	if behavior is SystemState: return Track.Kind.STATE
	if behavior is Blueprint: return Track.Kind.BLUEPRINT
	return Track.Kind.TAG if behavior_is_tag(behavior) else Track.Kind.BEHAVIOR


static func behavior_label(behavior: Resource) -> String:
	if not behavior_is_tag(behavior): return "动作标签"
	if behavior.tag_id.is_empty(): return "未绑定 Tag"
	var label := tag_name(behavior.tag_id)
	return "失效 Tag · %s" % behavior.tag_id if label.is_empty() else label


static func open_manager() -> void:
	var callback: Callable = Engine.get_meta(&"projectx_tags_open_manager", Callable())
	if callback.is_valid(): callback.call()
