@tool
extends RefCounted
## Descriptor for a single dockable tab (document or tool panel).

var tab_id: String = ""
var layout_role: String = ""
var title: String = ""
var tooltip: String = ""
var icon: Texture2D = null
var dirty: bool = false
var closable: bool = true
var content: Control = null
var default_size: Vector2i = Vector2i(960, 640)
var min_size: Vector2i = Vector2i(360, 240)
var is_document: bool = false
var apply_workspace_theme: bool = true

var on_close_requested: Callable = Callable()
var on_activated: Callable = Callable()
var on_deactivated: Callable = Callable()
var on_before_reparent: Callable = Callable()
var on_after_reparent: Callable = Callable()
var on_shortcut: Callable = Callable()
var on_closed: Callable = Callable()

var metadata: Dictionary = {}


func _init(config: Dictionary = {}) -> void:
	if not config.is_empty():
		apply_config(config)


func apply_config(config: Dictionary) -> void:
	if config.has("tab_id"):
		tab_id = String(config.get("tab_id", ""))
	if config.has("layout_role"):
		layout_role = String(config.get("layout_role", ""))
	if config.has("title"):
		title = String(config.get("title", ""))
	if config.has("tooltip"):
		tooltip = String(config.get("tooltip", ""))
	if config.has("icon"):
		var ic = config.get("icon", null)
		icon = ic as Texture2D if ic is Texture2D else null
	if config.has("dirty"):
		dirty = bool(config.get("dirty", false))
	if config.has("closable"):
		closable = bool(config.get("closable", true))
	if config.has("content"):
		var ctrl = config.get("content", null)
		if ctrl is Control and is_instance_valid(ctrl):
			content = ctrl
	if config.has("default_size"):
		var sz = config.get("default_size", default_size)
		if sz is Vector2i and sz.x > 0 and sz.y > 0:
			default_size = sz
		elif sz is Vector2 and sz.x > 0.0 and sz.y > 0.0:
			default_size = Vector2i(roundi(sz.x), roundi(sz.y))
	if config.has("min_size"):
		var msz = config.get("min_size", min_size)
		if msz is Vector2i and msz.x > 0 and msz.y > 0:
			min_size = msz
		elif msz is Vector2 and msz.x > 0.0 and msz.y > 0.0:
			min_size = Vector2i(roundi(msz.x), roundi(msz.y))
	if config.has("is_document"):
		is_document = bool(config.get("is_document", false))
	if config.has("apply_workspace_theme"):
		apply_workspace_theme = bool(config.get("apply_workspace_theme", true))
	if config.has("on_close_requested") and config.get("on_close_requested") is Callable:
		on_close_requested = config.get("on_close_requested")
	if config.has("on_activated") and config.get("on_activated") is Callable:
		on_activated = config.get("on_activated")
	if config.has("on_deactivated") and config.get("on_deactivated") is Callable:
		on_deactivated = config.get("on_deactivated")
	if config.has("on_before_reparent") and config.get("on_before_reparent") is Callable:
		on_before_reparent = config.get("on_before_reparent")
	if config.has("on_after_reparent") and config.get("on_after_reparent") is Callable:
		on_after_reparent = config.get("on_after_reparent")
	if config.has("on_shortcut") and config.get("on_shortcut") is Callable:
		on_shortcut = config.get("on_shortcut")
	if config.has("on_closed") and config.get("on_closed") is Callable:
		on_closed = config.get("on_closed")
	if config.has("metadata") and config.get("metadata") is Dictionary:
		metadata = (config.get("metadata") as Dictionary).duplicate(true)
	if title.is_empty() and not tab_id.is_empty():
		title = tab_id


func display_title() -> String:
	if dirty and not title.ends_with("*"):
		return title + " *"
	return title


func invoke_close_requested() -> Variant:
	return _invoke_optional_arg(on_close_requested, tab_id)


func invoke_activated() -> void:
	_invoke_optional_arg(on_activated, tab_id)


func invoke_deactivated() -> void:
	_invoke_optional_arg(on_deactivated, tab_id)


func invoke_before_reparent() -> void:
	_invoke_optional_arg(on_before_reparent, tab_id)


func invoke_after_reparent() -> void:
	_invoke_optional_arg(on_after_reparent, tab_id)


func invoke_closed() -> void:
	_invoke_optional_arg(on_closed, tab_id)


func invoke_shortcut(event: InputEventKey) -> bool:
	if not on_shortcut.is_valid():
		return false
	var result: Variant = on_shortcut.call(event)
	return result is bool and result


func _invoke_optional_arg(callback: Callable, arg: Variant) -> Variant:
	if not callback.is_valid():
		return null
	if callback.get_argument_count() == 0:
		return callback.call()
	return callback.call(arg)
