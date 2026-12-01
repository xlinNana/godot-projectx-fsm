@tool
class_name PXActionTag
extends "res://addons/projectx_fsm/resources/action_behavior.gd"

const Catalog = preload("res://addons/projectx_fsm/resources/tag_catalog_access.gd")
## Keep unbound managed intervals distinct from legacy free-form behaviors.
@export_storage var managed: bool = false
@export var tag_id: StringName:
	set(value):
		tag_id = value
		# Retain the track type when reverting a binding on an older resource.
		if not value.is_empty(): managed = true
@export var tag: StringName


func is_managed() -> bool:
	# Existing managed resources predate the explicit unbound marker.
	return managed or not tag_id.is_empty()


func begin(context: RefCounted, _info: Dictionary) -> Variant:
	if is_managed():
		if tag_id.is_empty():
			context.fail("Tag is required")
			return []
		var name := Catalog.tag_name(tag_id)
		if name.is_empty():
			context.fail("Missing managed Tag: %s" % tag_id)
			return []
		var keys: Array[StringName] = [tag_id]
		if name != tag_id: keys.append(name)
		for key in keys: context.acquire_tag(key)
		return keys
	context.acquire_tag(tag)
	return tag


func end(context: RefCounted, token: Variant, _info: Dictionary) -> void:
	if token is Array:
		for key in token: context.release_tag(key)
	else:
		context.release_tag(token)


func validate() -> PackedStringArray:
	if is_managed():
		if tag_id.is_empty(): return PackedStringArray(["Tag is required"])
		if Catalog.catalog() == null: return PackedStringArray(["Managed Tag requires the ProjectX Tags addon"])
		return PackedStringArray() if Catalog.has_tag(tag_id) else PackedStringArray(["Missing managed Tag: %s" % tag_id])
	return PackedStringArray(["Tag is required"]) if tag.is_empty() else PackedStringArray()


func brief_description() -> String:
	if is_managed():
		if tag_id.is_empty():
			return "未绑定托管 Tag；区间内激活所选项目 Tag 供 FSM 条件与能力组件查询，请在配置页选择 Tag。"
		var label := Catalog.tag_name(tag_id)
		if label.is_empty():
			return "引用的托管 Tag（%s）已删除或 Tag 插件未启用，请在配置页重新选择或删除此区间。" % tag_id
		return "区间内激活托管 Tag「%s」，可用于 FSM 跳转条件或能力组件查询；结束或打断时自动释放。" % label
	if tag.is_empty():
		return "未填写动作标签；区间内激活自由文本动作标签供 FSM 条件与能力组件查询，请在配置页填写。"
	return "区间内激活自由文本动作标签「%s」，可用于 FSM 跳转条件或能力组件查询；结束或打断时按引用计数释放。" % tag
