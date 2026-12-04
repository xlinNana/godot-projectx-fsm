@tool
extends VBoxContainer
## Compact read-only resolved animation blend summary for a selected FSM transition,
## with a jump button to edit the rule in the independent Animation Blend Editor window.

const Signature = preload("res://addons/projectx_fsm/editor/document_signature.gd")
const BlendRule = preload("res://addons/projectx_fsm/resources/animation_blend_rule.gd")
const BlendConfig = preload("res://addons/projectx_fsm/resources/animation_blend_config.gd")
const BlendResolver = preload("res://addons/projectx_fsm/resources/animation_blend_resolver.gd")
const VisualProfile = preload("res://addons/projectx_fsm/resources/visual_profile.gd")
const WorkspaceTheme = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")

var definition: Resource
var definition_provider: Callable
var entity_profile_provider: Callable
var edge: Resource
var source_clip: Resource
var target_clip: Resource
var _source_space: Resource
var _target_space: Resource
var _summary: Label
var _source_choice: OptionButton
var _resolved_card: PanelContainer
var _resolved_value_label: Label
var _resolved_source_label: Label
var _edit_blend_btn: Button
var _resolved_blend: Dictionary = {}
var _resolved_from_key: StringName = &""
var _resolved_to_key: StringName = &""
var _key: Array = []
var _sources: Array[Resource] = []
var _source_id: StringName
var _poll_timer: float = 0.0


func _ready() -> void:
	name = "TransitionBlendPreview"
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 4)
	_build_resolved_blend_card()
	refresh_configuration(true)


func _build_resolved_blend_card() -> void:
	_resolved_card = PanelContainer.new()
	_resolved_card.name = "TransitionResolvedBlendCard"
	_resolved_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_resolved_card.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.SURFACE, WorkspaceTheme.BORDER_SUBTLE, 5, Vector2(8, 6)))
	add_child(_resolved_card)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 4)
	_resolved_card.add_child(vbox)

	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 6)
	vbox.add_child(top_row)

	var title := Label.new()
	title.text = "动画融合（只读解析）"
	title.theme_type_variation = "TimelineTitle"
	title.add_theme_font_size_override("font_size", 12)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_row.add_child(title)

	_edit_blend_btn = Button.new()
	_edit_blend_btn.name = "EditAnimationBlendButton"
	_edit_blend_btn.text = "在动画融合窗口中编辑"
	_edit_blend_btn.focus_mode = Control.FOCUS_NONE
	_edit_blend_btn.theme_type_variation = "ToolbarButton"
	_edit_blend_btn.add_theme_font_size_override("font_size", 11)
	_edit_blend_btn.tooltip_text = "打开独立「动画融合配置」窗口并定位到当前角色与该动画对。"
	_edit_blend_btn.pressed.connect(_open_in_blend_editor)
	top_row.add_child(_edit_blend_btn)

	_source_choice = OptionButton.new()
	_source_choice.name = "TransitionSourceChoice"
	_source_choice.clip_text = true
	_source_choice.focus_mode = Control.FOCUS_NONE
	_source_choice.custom_minimum_size = Vector2(88, 22)
	_source_choice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_source_choice.add_theme_font_size_override("font_size", 11)
	_source_choice.tooltip_text = "选择来源状态以查看对应的动画融合解析结果。"
	_source_choice.visible = false
	_source_choice.item_selected.connect(func(index: int) -> void:
		if index >= 0 and index < _sources.size():
			_source_id = _sources[index].id
			refresh_configuration(true))
	vbox.add_child(_source_choice)

	_summary = Label.new()
	_summary.name = "TransitionBlendSummary"
	_summary.add_theme_font_size_override("font_size", 11)
	_summary.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vbox.add_child(_summary)

	_resolved_value_label = Label.new()
	_resolved_value_label.name = "TransitionResolvedBlendValue"
	_resolved_value_label.add_theme_font_size_override("font_size", 12)
	_resolved_value_label.add_theme_color_override("font_color", WorkspaceTheme.TEXT)
	_resolved_value_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_resolved_value_label.text = "融合：—"
	vbox.add_child(_resolved_value_label)

	_resolved_source_label = Label.new()
	_resolved_source_label.name = "TransitionResolvedBlendSource"
	_resolved_source_label.add_theme_font_size_override("font_size", 11)
	_resolved_source_label.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
	_resolved_source_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_resolved_source_label.text = "来源：—"
	vbox.add_child(_resolved_source_label)


func _current_visual_profile() -> VisualProfile:
	if not entity_profile_provider.is_valid():
		return null
	var profile: Resource = entity_profile_provider.call()
	if profile == null:
		return null
	if profile is VisualProfile:
		return profile as VisualProfile
	var vp: Variant = profile.get("visual_profile")
	return vp as VisualProfile if vp is VisualProfile else null


func _open_in_blend_editor() -> void:
	if not Engine.has_meta(&"projectx_animation_blend_open_editor"):
		return
	var opener: Variant = Engine.get_meta(&"projectx_animation_blend_open_editor")
	if not (opener is Callable and (opener as Callable).is_valid()):
		return
	var vp := _current_visual_profile()
	var context := {
		"visual_profile": vp,
		"fsm": definition,
		"from_key": _resolved_from_key,
		"to_key": _resolved_to_key,
	}
	if vp != null and vp.animation_blend_config != null and not vp.animation_blend_config.resource_path.is_empty():
		context["config_path"] = vp.animation_blend_config.resource_path
	(opener as Callable).call(context)


func _configuration_key() -> Array:
	var vp := _current_visual_profile()
	var table: BlendConfig = vp.animation_blend_config if vp != null else null
	var global_tbl: BlendConfig = BlendResolver.global_config()
	var values: Array = [
		definition,
		edge,
		_source_id,
		Signature.signature(table) if table != null else "",
		Signature.signature(global_tbl) if global_tbl != null else "",
	]
	if edge != null: values.append_array([edge.source, edge.target])
	if definition != null:
		for state in definition.states:
			if state == null: continue
			values.append_array([state.id, state.display_name, state.action, state.kind, state.alias_mode, state.alias_states.duplicate(), Signature.signature(state.blend_space) if state.blend_space != null else ""])
			if state.action != null:
				var clip: Resource = state.action
				values.append_array([clip.animation_name, clip.frames_per_second, clip.total_frames, clip.speed, clip.looping])
		for transition in definition.transitions:
			if transition != null: values.append_array([transition.source, transition.target])
	return values


func refresh_configuration(force: bool = false) -> void:
	if definition_provider.is_valid(): definition = definition_provider.call()
	var current := _configuration_key()
	if not force and current == _key: return
	_key = current
	_source_choice.hide()
	_resolved_from_key = &""
	_resolved_to_key = &""
	_resolved_blend = {}
	source_clip = null
	target_clip = null
	_source_space = null
	_target_space = null
	if definition == null or edge == null or not definition.transitions.has(edge):
		_update_resolved_card(false)
		_set_summary_note("请先在 FSM 中打开此转换所属的配置。")
		return
	_sources.clear()
	_source_choice.clear()
	var source_state: Resource
	var target_state: Resource = definition.find_state(definition.resolve_state(edge.target))
	for state in definition.preview_sources(edge.source):
		if state.action != null:
			var label_text: String = state.display_name if not state.display_name.is_empty() else "未命名状态"
			_source_choice.add_item("来源: " + label_text)
			_source_choice.set_item_tooltip(_source_choice.item_count - 1, "查看来源状态「%s」的融合解析" % label_text)
			_sources.append(state)
	var show_source_choice: bool = _sources.size() > 1
	_source_choice.visible = show_source_choice
	if show_source_choice:
		for state in _sources:
			if state.id == _source_id: source_state = state
		if source_state == null and not _sources.is_empty(): source_state = _sources[0]
		if source_state != null:
			_source_id = source_state.id
			_source_choice.select(_sources.find(source_state))
	elif _sources.size() == 1:
		source_state = _sources[0]
	source_clip = source_state.action if source_state != null else null
	target_clip = target_state.action if target_state != null else null
	_source_space = source_state.blend_space if source_state != null and source_state.kind == 3 else null
	_target_space = target_state.blend_space if target_state != null and target_state.kind == 3 else null
	_resolved_from_key = BlendResolver.key_for_action(source_clip, _source_space)
	_resolved_to_key = BlendResolver.key_for_action(target_clip, _target_space)
	var vp := _current_visual_profile()
	var table: BlendConfig = vp.animation_blend_config if vp != null else null
	_resolved_blend = BlendResolver.resolve(_resolved_from_key, _resolved_to_key, table)
	_update_resolved_card(true)

	var target_node: Resource = definition.find_state(edge.target)
	if target_node != null and target_node.kind == 2:
		_set_summary_note("导管不持有动画；请选择通往真实状态的导管出口连线查看融合。")
		return

	var source_anim: String = String(_resolved_from_key) if not _resolved_from_key.is_empty() else ("2D 混合" if _source_space != null else (String(source_clip.animation_name) if source_clip != null and not source_clip.animation_name.is_empty() else "* (任意)"))
	var target_anim: String = String(_resolved_to_key) if not _resolved_to_key.is_empty() else ("2D 混合" if _target_space != null else (String(target_clip.animation_name) if target_clip != null and not target_clip.animation_name.is_empty() else "(未绑定动作)"))
	var blend_seconds := float(_resolved_blend.get("blend_seconds", BlendResolver.FALLBACK_SECONDS))
	var blend_curve := int(_resolved_blend.get("blend_curve", BlendResolver.FALLBACK_CURVE))
	var curve_text := BlendRule.curve_name(blend_curve)
	var source_label := String(_resolved_blend.get("source_label", ""))
	var target_duration: float = 0.0
	if target_clip != null and target_clip.total_frames > 0 and is_finite(target_clip.frames_per_second) and target_clip.frames_per_second > 0.0:
		target_duration = target_clip.duration_seconds()
	var clamped: bool = target_duration > 0.0 and blend_seconds > target_duration
	_summary.autowrap_mode = TextServer.AUTOWRAP_OFF
	_summary.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	if clamped:
		_summary.text = "%s → %s · 限 %.2fs" % [source_anim, target_anim, target_duration]
		_summary.add_theme_color_override("font_color", WorkspaceTheme.AMBER)
		_summary.tooltip_text = "%s → %s\n融合 %.3f 秒（按目标动作长度限制为 %.3f 秒） · %s\n来源：%s" % [
			source_anim, target_anim, blend_seconds, target_duration, curve_text, source_label]
	else:
		_summary.text = "%s → %s" % [source_anim, target_anim]
		_summary.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
		_summary.tooltip_text = "%s → %s\n融合 %.3f 秒 · %s\n来源：%s" % [
			source_anim, target_anim, blend_seconds, curve_text, source_label]


func _update_resolved_card(valid: bool) -> void:
	if not is_instance_valid(_resolved_value_label):
		return
	if not valid or _resolved_blend.is_empty():
		_resolved_value_label.text = "融合：—"
		_resolved_source_label.text = "来源：—"
		return
	var sec := float(_resolved_blend.get("blend_seconds", BlendResolver.FALLBACK_SECONDS))
	var curve_text := BlendRule.curve_name(int(_resolved_blend.get("blend_curve", BlendResolver.FALLBACK_CURVE)))
	var src_label := String(_resolved_blend.get("source_label", ""))
	_resolved_value_label.text = "融合：%.2fs · %s" % [sec, curve_text]
	_resolved_source_label.text = "来源：%s" % src_label


func _set_summary_note(message: String) -> void:
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	_summary.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
	_summary.text = message
	_summary.tooltip_text = message


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_poll_timer += delta
	if _poll_timer >= 0.25:
		_poll_timer = 0.0
		refresh_configuration()
