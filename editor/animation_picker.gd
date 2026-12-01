@tool
extends HBoxContainer
## Catalog reads happen on configure, popup or explicit refresh, never per frame.

const Catalog = preload("res://addons/projectx_fsm/editor/animation_catalog.gd")
const State = preload("res://addons/projectx_fsm/resources/state.gd")
const ActionClip = preload("res://addons/projectx_fsm/resources/action_clip.gd")

signal selected(animation_name: StringName)

var profile_provider: Callable
## The configured State or ActionClip; kept under the existing public field name.
var clip: Resource
var _choices: OptionButton
## Choice indexes map to valid animation names. Missing/unbound placeholders
## are disabled rows outside this array and can never write an invalid value.
var _names: PackedStringArray = []
var _refresh_button: Button
var _profile: Resource
var _catalog_names: PackedStringArray = []
var _catalog_error: String = ""
var _key: Array = []


func _ready() -> void:
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var label := Label.new()
	label.text = "绑定动画"
	add_child(label)
	_choices = OptionButton.new()
	_choices.name = "AnimationChoices"
	_choices.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_choices.custom_minimum_size.x = 120
	_choices.fit_to_longest_item = false
	_choices.clip_text = true
	_choices.item_selected.connect(_on_item_selected)
	_choices.get_popup().about_to_popup.connect(refresh.bind(false, true))
	add_child(_choices)
	_refresh_button = Button.new()
	_refresh_button.name = "RefreshAnimations"
	_refresh_button.text = "刷新"
	_refresh_button.tooltip_text = "重新读取对象配置中的动画源场景和动画库，不修改绑定。"
	_refresh_button.pressed.connect(refresh.bind(true, true))
	add_child(_refresh_button)
	refresh()


func configure(profile: Resource, value: Resource) -> void:
	_profile = profile
	clip = value
	if _choices != null: refresh()


func refresh(force: bool = false, check_disk: bool = false) -> void:
	if profile_provider.is_valid(): _profile = profile_provider.call()
	var snapshot := Catalog.snapshot(_profile, force, check_disk)
	_catalog_names = snapshot.get("names", PackedStringArray()).duplicate()
	_catalog_error = snapshot.get("error", "")
	_refresh_selection()


func _process(_delta: float) -> void:
	# Undo/redo can replace State.action or its animation_name. This comparison
	# uses the cached catalog, so an open Inspector does no model loading.
	_refresh_selection()


func bound_animation_name() -> StringName:
	var action := _action()
	return action.animation_name if action != null else &""


func _action() -> ActionClip:
	if clip is State: return clip.action
	return clip as ActionClip


func can_select(animation_name: StringName) -> bool:
	var editable_target: bool = clip is ActionClip or (clip is State and clip.kind == State.Kind.STATE)
	return _profile != null and editable_target and not animation_name.is_empty() \
		and String(animation_name) in _catalog_names


func _refresh_selection() -> void:
	if _choices == null: return
	var current := bound_animation_name()
	var editable_target: bool = clip is ActionClip or (clip is State and clip.kind == State.Kind.STATE)
	var key: Array = [_profile, clip, _action(), current, _catalog_names, _catalog_error, editable_target]
	if key == _key: return
	_key = key
	_names = PackedStringArray()
	_choices.clear()
	_refresh_button.disabled = _profile == null and not profile_provider.is_valid()
	_choices.disabled = _profile == null or not editable_target or _catalog_names.is_empty()
	if _profile == null:
		_choices.add_item("请先选择对象上下文" + (" · 当前：" + String(current) if not current.is_empty() else ""))
		_choices.tooltip_text = "请从预制体或对象配置打开 FSM，以读取该对象挂载的动画。"
		return
	if _catalog_names.is_empty():
		_choices.add_item("失效动画：" + String(current) if not current.is_empty() else "对象未配置可用动画")
		_choices.tooltip_text = _catalog_error if not _catalog_error.is_empty() else "请在预制体根节点配置动画源场景或动画库，然后刷新。"
		return
	_names = _catalog_names.duplicate()
	for animation_name in _names: _choices.add_item(animation_name)
	var selected_index := _names.find(String(current))
	if selected_index < 0:
		selected_index = _choices.item_count
		_choices.add_item("未选择动画" if current.is_empty() else "失效动画：" + String(current))
		_choices.set_item_disabled(selected_index, true)
	_choices.select(selected_index)
	_choices.tooltip_text = "仅修改动画绑定，保留动作轨道、事件和时长。" \
		+ ("\n" + _catalog_error if not _catalog_error.is_empty() else "")


func _on_item_selected(index: int) -> void:
	if _choices.disabled or index < 0 or index >= _names.size(): return
	var value := StringName(_names[index])
	if not can_select(value) or value == bound_animation_name(): return
	selected.emit(value)
	_refresh_selection()
