@tool
extends VBoxContainer
## Right-sidebar transition view focused on animation fusion preview,
## paired with a read-only condition summary and entry to the standalone
## Condition Configuration Window.

const Edge = preload("res://addons/projectx_fsm/resources/transition.gd")
const BlendPreview = preload("res://addons/projectx_fsm/editor/transition_preview.gd")
const CardFormatter = preload("res://addons/projectx_fsm/editor/transition_card_formatter.gd")
const WorkspaceTheme = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")

var edge: Edge
var definition: Resource
var entity_profile_provider: Callable
var viewer_provider: Callable
var apply_edit: Callable
var inspect_condition: Callable
var open_condition_window: Callable

var _source: Label
var _target: Label
var _open_button: Button
var _summary_panel: PanelContainer
var _summary_rows: VBoxContainer
var _preview: Control
var _summary_key: Array = []
var _connected_definition: Resource


func _enter_tree() -> void:
	_reconnect_definition()
	if is_instance_valid(_source):
		_refresh()


func _ready() -> void:
	name = "TransitionConfiguration"
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 6)
	var endpoints_card := PanelContainer.new()
	endpoints_card.name = "TransitionEndpointsBar"
	endpoints_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	endpoints_card.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.SURFACE, WorkspaceTheme.BORDER_SUBTLE, 5, Vector2(8, 4)))
	add_child(endpoints_card)
	var endpoints := HBoxContainer.new()
	endpoints.add_theme_constant_override("separation", 6)
	endpoints_card.add_child(endpoints)
	_source = _endpoint(endpoints, "TransitionSource", HORIZONTAL_ALIGNMENT_LEFT)
	var arrow := Label.new()
	arrow.text = "→"
	arrow.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	arrow.add_theme_font_size_override("font_size", 12)
	arrow.add_theme_color_override("font_color", WorkspaceTheme.ACCENT)
	endpoints.add_child(arrow)
	_target = _endpoint(endpoints, "TransitionTarget", HORIZONTAL_ALIGNMENT_RIGHT)
	_build_condition_summary()
	_preview = BlendPreview.new()
	_preview.edge = edge
	_preview.definition = definition
	_preview.entity_profile_provider = entity_profile_provider
	_preview.viewer_provider = viewer_provider
	_preview.apply_edit = apply_edit
	add_child(_preview)
	_reconnect_definition()
	_refresh()


func _exit_tree() -> void:
	_disconnect_definition()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_disconnect_definition()


func _reconnect_definition() -> void:
	if _connected_definition == definition and is_instance_valid(_connected_definition) \
			and _connected_definition.has_signal("changed") \
			and _connected_definition.changed.is_connected(_on_definition_changed):
		return
	_disconnect_definition()
	if definition != null and is_instance_valid(definition) and definition.has_signal("changed"):
		_connected_definition = definition
		if not definition.changed.is_connected(_on_definition_changed):
			definition.changed.connect(_on_definition_changed, CONNECT_DEFERRED)


func _disconnect_definition() -> void:
	if _connected_definition != null and is_instance_valid(_connected_definition):
		if _connected_definition.changed.is_connected(_on_definition_changed):
			_connected_definition.changed.disconnect(_on_definition_changed)
	_connected_definition = null


func _on_definition_changed() -> void:
	if not is_inside_tree() or is_queued_for_deletion():
		return
	_refresh()


func _endpoint(parent: Control, control_name: String, alignment: HorizontalAlignment) -> Label:
	var value := Label.new()
	value.name = control_name
	value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	value.horizontal_alignment = alignment
	value.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	value.add_theme_font_size_override("font_size", 12)
	value.add_theme_color_override("font_color", WorkspaceTheme.TEXT)
	parent.add_child(value)
	return value


func _build_condition_summary() -> void:
	var section := VBoxContainer.new()
	section.name = "TransitionConditionOverview"
	section.add_theme_constant_override("separation", 4)
	add_child(section)
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 6)
	section.add_child(header)
	var title := Label.new()
	title.text = "跳转条件"
	title.theme_type_variation = "TimelineTitle"
	title.add_theme_font_size_override("font_size", 12)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	_open_button = Button.new()
	_open_button.name = "OpenConditionWindow"
	_open_button.text = "配置跳转条件"
	_open_button.focus_mode = Control.FOCUS_NONE
	_open_button.theme_type_variation = "TimelinePrimaryButton"
	_open_button.add_theme_font_size_override("font_size", 12)
	_open_button.custom_minimum_size.y = 24
	_open_button.tooltip_text = "打开独立条件配置窗口，与动画融合预览分开编辑。"
	_open_button.pressed.connect(_on_open_condition_window)
	header.add_child(_open_button)
	_summary_panel = PanelContainer.new()
	_summary_panel.name = "TransitionConditionSummary"
	_summary_panel.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.SURFACE, WorkspaceTheme.LINE, 5, Vector2(8, 5)))
	_summary_panel.tooltip_text = "点击上方「配置跳转条件」或双击此处在独立窗口中编辑条件。"
	_summary_panel.gui_input.connect(_on_summary_input)
	section.add_child(_summary_panel)
	_summary_rows = VBoxContainer.new()
	_summary_rows.add_theme_constant_override("separation", 2)
	_summary_panel.add_child(_summary_rows)


func _on_open_condition_window() -> void:
	if edge != null and open_condition_window.is_valid():
		open_condition_window.call(edge)


func _on_summary_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed and event.double_click:
		_on_open_condition_window()
		_summary_panel.accept_event()


func _refresh() -> void:
	if edge == null or not is_instance_valid(_source):
		return
	var source_name := _state_name(edge.source)
	var target_name := _state_name(edge.target)
	_source.text = source_name
	_target.text = target_name
	_source.tooltip_text = "来源：" + source_name
	_target.tooltip_text = "目标：" + target_name
	_open_button.disabled = not open_condition_window.is_valid()
	# CardFormatter.format_transition uses edge.editable_rules() without mutating legacy edge.rules.
	var card := CardFormatter.format_transition(edge)
	var key: Array = [source_name, target_name, edge.priority, edge.allow_self, var_to_str(card)]
	if key == _summary_key:
		return
	_summary_key = key
	for child in _summary_rows.get_children():
		_summary_rows.remove_child(child)
		child.queue_free()
	var meta_parts := PackedStringArray()
	if edge.priority != 0:
		meta_parts.append("优先级 %d" % edge.priority)
	if edge.allow_self:
		meta_parts.append("允许重入自身")
	var has_header: bool = bool(card.get("has_header", false))
	if has_header or not meta_parts.is_empty():
		var header_row := HBoxContainer.new()
		header_row.add_theme_constant_override("separation", 6)
		_summary_rows.add_child(header_row)
		var mode_label := Label.new()
		mode_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mode_label.text = String(card.get("header_left", "")) if has_header else "条件概览"
		mode_label.add_theme_font_size_override("font_size", 11)
		if has_header and mode_label.text.begins_with("任一"):
			mode_label.add_theme_color_override("font_color", WorkspaceTheme.AMBER)
		elif has_header and (mode_label.text.begins_with("非") or mode_label.text.begins_with("!")):
			mode_label.add_theme_color_override("font_color", WorkspaceTheme.CONFLICT)
		else:
			mode_label.add_theme_color_override("font_color", WorkspaceTheme.ACCENT if has_header else WorkspaceTheme.MUTED)
		header_row.add_child(mode_label)
		if not meta_parts.is_empty():
			var meta_label := Label.new()
			meta_label.text = " · ".join(meta_parts)
			meta_label.add_theme_font_size_override("font_size", 11)
			meta_label.add_theme_color_override("font_color", WorkspaceTheme.AMBER if edge.priority != 0 else WorkspaceTheme.MUTED)
			header_row.add_child(meta_label)
	var paused: bool = bool(card.get("paused", false))
	var rows: Array = card.get("rows", [])
	for row in rows:
		var line := Label.new()
		var indent_count := int(row.get("indent", 0))
		var indent_prefix := "  ".repeat(maxi(0, indent_count))
		var bullet := "· " if bool(row.get("bullet", false)) else ""
		line.text = indent_prefix + bullet + String(row.get("text", ""))
		line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		line.add_theme_font_size_override("font_size", 12)
		if paused:
			line.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
		elif bool(row.get("is_group", false)):
			line.add_theme_color_override("font_color", WorkspaceTheme.ACCENT)
		else:
			line.add_theme_color_override("font_color", WorkspaceTheme.TEXT)
		_summary_rows.add_child(line)


func _state_name(id: StringName) -> String:
	if id.is_empty(): return "AnyState"
	var state: Resource = definition.find_state(id) if definition != null else null
	if state == null: return "已失效状态"
	return state.display_name if not state.display_name.is_empty() else "未命名状态"
