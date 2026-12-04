@tool
extends Window
## Native editor window wrapper around the dockable AnimationBlendEditorPanel.
## Use AnimationBlendEditor.create_panel() for cross-window docking inside
## DocumentWorkspace; instantiating this Window directly works standalone too.

const Rule = preload("res://addons/projectx_fsm/resources/animation_blend_rule.gd")
const Config = preload("res://addons/projectx_fsm/resources/animation_blend_config.gd")
const Resolver = preload("res://addons/projectx_fsm/resources/animation_blend_resolver.gd")

signal config_saved(config_path: String, config: Config)
signal dirty_changed(dirty: bool)
const Clip = preload("res://addons/projectx_fsm/resources/action_clip.gd")
const Profile = preload("res://addons/projectx_fsm/resources/entity_profile.gd")
const VisualProfile = preload("res://addons/projectx_fsm/resources/visual_profile.gd")
const Definition = preload("res://addons/projectx_fsm/resources/fsm_definition.gd")
const BlendSpace = preload("res://addons/projectx_fsm/resources/blend_space_2d.gd")
const State = preload("res://addons/projectx_fsm/resources/state.gd")
const Catalog = preload("res://addons/projectx_fsm/editor/animation_catalog.gd")
const Preview = preload("res://addons/projectx_fsm/editor/animation_preview.gd")
const Canvas = preload("res://addons/projectx_fsm/editor/blend_space_canvas.gd")
const PrefabBinding = preload("res://addons/projectx_fsm/editor/prefab_binding.gd")
const WorkspaceTheme = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")

const VIEW_LIST := &"list"
const VIEW_MATRIX := &"matrix"

var panel: AnimationBlendEditorPanel


static func create_panel() -> AnimationBlendEditorPanel:
	return AnimationBlendEditorPanel.new()


class _CurvePreviewPad extends Control:
	## Compact read-only visual graph for custom Curve resources (0..1 -> 0..1).
	var curve: Curve:
		set(value):
			if curve == value:
				return
			if is_instance_valid(curve) and curve.changed.is_connected(queue_redraw):
				curve.changed.disconnect(queue_redraw)
			curve = value
			if is_instance_valid(curve) and not curve.changed.is_connected(queue_redraw):
				curve.changed.connect(queue_redraw)
			queue_redraw()

	func _init() -> void:
		custom_minimum_size = Vector2(96, 36)
		size_flags_vertical = Control.SIZE_SHRINK_CENTER

	func _exit_tree() -> void:
		if is_instance_valid(curve) and curve.changed.is_connected(queue_redraw):
			curve.changed.disconnect(queue_redraw)

	func _draw() -> void:
		var rect := Rect2(Vector2.ZERO, size)
		draw_rect(rect, WorkspaceTheme.INPUT_BG, true)
		draw_rect(rect, WorkspaceTheme.BORDER_SUBTLE, false, 1.0)
		var pad := 4.0
		var inner := rect.grow(-pad)
		if inner.size.x <= 2.0 or inner.size.y <= 2.0:
			return
		# Midline grid
		var mid_y := inner.position.y + inner.size.y * 0.5
		var mid_x := inner.position.x + inner.size.x * 0.5
		draw_line(Vector2(inner.position.x, mid_y), Vector2(inner.end.x, mid_y), WorkspaceTheme.GRID, 1.0)
		draw_line(Vector2(mid_x, inner.position.y), Vector2(mid_x, inner.end.y), WorkspaceTheme.GRID, 1.0)
		var pts := PackedVector2Array()
		var steps := 24
		for i in range(steps + 1):
			var t := float(i) / float(steps)
			var y_val := Rule.evaluate_curve(t, Rule.BlendCurve.CUSTOM, curve)
			var px := inner.position.x + t * inner.size.x
			var py := inner.end.y - clampf(y_val, 0.0, 1.0) * inner.size.y
			pts.append(Vector2(px, py))
		if pts.size() >= 2:
			draw_polyline(pts, WorkspaceTheme.ACCENT_GLOW, 2.0, true)


class _CustomCurveWidget extends HBoxContainer:
	## Reusable inline widget for viewing, presetting, and editing a Curve resource.
	signal curve_modified(curve: Curve)

	static func make_default_curve() -> Curve:
		var curve := Curve.new()
		curve.min_value = 0.0
		curve.max_value = 1.0
		curve.add_point(Vector2(0.0, 0.0), 0.0, 0.0)
		curve.add_point(Vector2(1.0, 1.0), 0.0, 0.0)
		curve.bake()
		return curve

	static func apply_preset(curve: Curve, preset: int) -> void:
		if curve == null:
			return
		curve.clear_points()
		curve.min_value = 0.0
		curve.max_value = 1.0
		match preset:
			0: # 线性
				curve.add_point(Vector2(0.0, 0.0), 0.0, 1.0)
				curve.add_point(Vector2(1.0, 1.0), 1.0, 0.0)
			1: # 平滑 S 型
				curve.add_point(Vector2(0.0, 0.0), 0.0, 0.0)
				curve.add_point(Vector2(1.0, 1.0), 0.0, 0.0)
			2: # 快速切入 (Fast Out)
				curve.add_point(Vector2(0.0, 0.0), 0.0, 2.8)
				curve.add_point(Vector2(0.35, 0.78))
				curve.add_point(Vector2(1.0, 1.0), 0.1, 0.0)
			3: # 延迟蓄力 (Slow In)
				curve.add_point(Vector2(0.0, 0.0), 0.0, 0.1)
				curve.add_point(Vector2(0.65, 0.22))
				curve.add_point(Vector2(1.0, 1.0), 2.8, 0.0)
			_:
				curve.add_point(Vector2(0.0, 0.0), 0.0, 0.0)
				curve.add_point(Vector2(1.0, 1.0), 0.0, 0.0)
		curve.bake()

	var _pad: _CurvePreviewPad
	var _preset: OptionButton
	var _edit_btn: Button
	var _curve: Curve
	var _editable: bool = true
	var _syncing: bool = false

	func _init() -> void:
		add_theme_constant_override("separation", 6)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL

		_pad = _CurvePreviewPad.new()
		add_child(_pad)

		_preset = OptionButton.new()
		_preset.name = "CurvePresetChoice"
		_preset.focus_mode = Control.FOCUS_NONE
		_preset.custom_minimum_size = Vector2(96, 26)
		_preset.add_item("预设: 线性", 0)
		_preset.add_item("预设: 平滑S", 1)
		_preset.add_item("预设: 快速切入", 2)
		_preset.add_item("预设: 延迟蓄力", 3)
		_preset.tooltip_text = "快速应用内置曲线形状到自定义 Curve"
		_preset.item_selected.connect(_on_preset_selected)
		add_child(_preset)

		_edit_btn = Button.new()
		_edit_btn.name = "EditCustomCurveButton"
		_edit_btn.text = "在检视器编辑"
		_edit_btn.focus_mode = Control.FOCUS_NONE
		_edit_btn.theme_type_variation = "ToolbarButton"
		_edit_btn.tooltip_text = "在 Godot 检视器中精细编辑自定义曲线控制点"
		_edit_btn.pressed.connect(_on_edit_pressed)
		add_child(_edit_btn)

	func _exit_tree() -> void:
		_disconnect_curve()

	func set_curve(value: Curve) -> void:
		if _curve == value:
			_pad.curve = value
			return
		_disconnect_curve()
		_curve = value
		if is_instance_valid(_curve) and not _curve.changed.is_connected(_on_curve_changed):
			_curve.changed.connect(_on_curve_changed)
		_pad.curve = _curve

	func set_editable(enabled: bool) -> void:
		_editable = enabled
		_preset.disabled = not enabled
		_edit_btn.disabled = not enabled

	func _disconnect_curve() -> void:
		if is_instance_valid(_curve) and _curve.changed.is_connected(_on_curve_changed):
			_curve.changed.disconnect(_on_curve_changed)

	func _on_preset_selected(index: int) -> void:
		if _syncing or not _editable:
			return
		if _curve == null:
			_curve = make_default_curve()
			if not _curve.changed.is_connected(_on_curve_changed):
				_curve.changed.connect(_on_curve_changed)
			_pad.curve = _curve
		var preset_id := _preset.get_item_id(index)
		apply_preset(_curve, preset_id)
		_pad.queue_redraw()
		curve_modified.emit(_curve)

	func _on_edit_pressed() -> void:
		if not _editable:
			return
		if _curve == null:
			_curve = make_default_curve()
			if not _curve.changed.is_connected(_on_curve_changed):
				_curve.changed.connect(_on_curve_changed)
			_pad.curve = _curve
			curve_modified.emit(_curve)
		if Engine.is_editor_hint() and Engine.has_singleton(&"EditorInterface"):
			var ei: Object = Engine.get_singleton(&"EditorInterface")
			if ei != null and ei.has_method(&"edit_resource"):
				ei.call(&"edit_resource", _curve)

	func _on_curve_changed() -> void:
		_pad.queue_redraw()
		if not _syncing:
			curve_modified.emit(_curve)


class AnimationBlendEditorPanel extends VBoxContainer:
	## Independent dockable/standalone panel for editing centralized animation
	## blend tables (global default + per-character PXAnimationBlendConfig).

	signal config_saved(config_path: String, config: Config)
	signal dirty_changed(dirty: bool)

	var external_shortcut_routing: bool = false

	# Discovered / selectable target entries.
	# Each entry: {
	#   "kind": &"global" | &"prefab" | &"file",
	#   "label": String,
	#   "scene_path": String,
	#   "node_path": NodePath,
	#   "config_path": String,
	#   "visual_profile": PXVisualProfile,
	#   "fsm": PXFsmDefinition,
	#   "display_name": String,
	# }
	var _targets: Array[Dictionary] = []
	var _selected_target_index: int = 0
	var _current_target: Dictionary = {}
	var _config: Config = null
	var _config_path: String = ""
	var _is_global_mode: bool = true
	var _dirty: bool = false
	var _view_mode: StringName = VIEW_LIST
	var _search_text: String = ""

	# Active character & animation key catalog
	var _character_animations: PackedStringArray = PackedStringArray()
	var _blend_spaces_by_key: Dictionary = {} # StringName -> { "blend_space": PXBlendSpace2D, "clip": PXActionClip }
	var _all_keys: PackedStringArray = PackedStringArray() # excludes "" wildcard

	# Rule list & Matrix selection
	var _selected_rule_index: int = -1
	var _selected_pair_from: StringName = &""
	var _selected_pair_to: StringName = &""
	var _matrix_cells: Dictionary = {} # "from||to" -> Button

	# Preview state
	var _preview_targets: Array[Dictionary] = []
	var _preview_visual: VisualProfile = null
	var _preview_fsm: Definition = null
	var _preview_profile_wrapper: Profile = null
	var _preview_viewer: Control = null
	var _preview_available: bool = false
	var _preview_playing: bool = false
	var _preview_loop: bool = true
	var _preview_elapsed: float = 0.0
	var _preview_duration: float = 0.0
	var _preview_source_frame: float = 0.0
	var _preview_source_clip: Clip = null
	var _preview_target_clip: Clip = null
	var _preview_source_space: BlendSpace = null
	var _preview_target_space: BlendSpace = null
	var _preview_source_pos: Vector2 = Vector2.ZERO
	var _preview_target_pos: Vector2 = Vector2.ZERO
	var _preview_sample_from: StringName = &""
	var _preview_sample_to: StringName = &""
	var _preview_resolved: Dictionary = {}
	var _was_playing_before_suspend: bool = false

	# UI references
	var _ui_built: bool = false
	var _disposed: bool = false
	var _syncing_ui: bool = false
	var _last_handled_event_id: int = 0

	var _target_option: OptionButton
	var _open_file_btn: Button
	var _list_mode_btn: Button
	var _matrix_mode_btn: Button
	var _search_edit: LineEdit
	var _save_btn: Button
	var _refresh_anim_btn: Button
	var _reload_btn: Button

	var _unbound_banner: PanelContainer
	var _unbound_label: Label
	var _create_bind_btn: Button
	var _bind_existing_btn: Button

	var _default_bar: PanelContainer
	var _default_override_check: CheckBox
	var _default_seconds_spin: SpinBox
	var _default_curve_option: OptionButton
	var _default_custom_curve: _CustomCurveWidget
	var _default_hint_label: Label

	var _main_split: HSplitContainer
	var _list_view_root: VBoxContainer
	var _matrix_view_root: VBoxContainer

	# List view controls
	var _add_exact_btn: Button
	var _add_any_to_btn: Button
	var _add_from_any_btn: Button
	var _delete_rule_btn: Button
	var _rule_tree: Tree
	var _rule_editor_card: PanelContainer
	var _rule_duplicate_panel: PanelContainer
	var _rule_duplicate_label: Label
	var _rule_from_option: OptionButton
	var _rule_from_edit: LineEdit
	var _rule_to_option: OptionButton
	var _rule_to_edit: LineEdit
	var _rule_seconds_spin: SpinBox
	var _rule_curve_option: OptionButton
	var _rule_custom_curve: _CustomCurveWidget
	var _rule_editor_keys: Array[StringName] = []

	# Matrix view controls
	var _matrix_scroll: ScrollContainer
	var _matrix_grid: GridContainer
	var _matrix_empty_label: Label
	var _cell_bar: PanelContainer
	var _cell_title_label: Label
	var _cell_source_label: Label
	var _cell_seconds_spin: SpinBox
	var _cell_curve_option: OptionButton
	var _cell_custom_curve: _CustomCurveWidget
	var _cell_create_btn: Button
	var _cell_delete_btn: Button

	# Preview pane controls
	var _preview_char_row: HBoxContainer
	var _preview_char_option: OptionButton
	var _preview_sample_row: HBoxContainer
	var _preview_sample_from_option: OptionButton
	var _preview_sample_to_option: OptionButton
	var _preview_sample_keys: Array[StringName] = []
	var _preview_resolved_label: Label
	var _preview_viewport_host: PanelContainer
	var _preview_unavailable_label: Label
	var _preview_play_btn: Button
	var _preview_loop_check: CheckBox
	var _preview_scrubber: HSlider
	var _preview_progress_bar: ProgressBar
	var _preview_progress_label: Label
	var _preview_source_frame_slider: HSlider
	var _preview_source_frame_value: Label
	var _preview_coord_row: HBoxContainer
	var _preview_source_canvas: Control
	var _preview_target_canvas: Control

	var _status_label: Label

	# File dialogs (created lazily in Editor mode)
	var _open_config_dialog: FileDialog
	var _create_config_dialog: FileDialog
	var _bind_config_dialog: FileDialog

	var _saved_split_offset: int = 0
	var _has_reparent_state: bool = false

	func _init() -> void:
		name = "AnimationBlendEditorPanel"
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		size_flags_vertical = Control.SIZE_EXPAND_FILL

	func _ready() -> void:
		_ensure_ui()
		refresh_targets(true)

	func _notification(what: int) -> void:
		if what == NOTIFICATION_PREDELETE:
			dispose()

	func _exit_tree() -> void:
		if _disposed or is_queued_for_deletion():
			dispose()

	func _ensure_ui() -> void:
		if _ui_built and is_instance_valid(_rule_tree):
			return
		_ui_built = true
		theme = WorkspaceTheme.workspace()
		add_theme_constant_override("separation", 0)

		var bg := PanelContainer.new()
		bg.name = "BlendEditorBackground"
		bg.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bg.size_flags_vertical = Control.SIZE_EXPAND_FILL
		bg.add_theme_stylebox_override("panel", WorkspaceTheme.flat_surface(WorkspaceTheme.BG))
		add_child(bg)

		var shell := VBoxContainer.new()
		shell.add_theme_constant_override("separation", 0)
		shell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		shell.size_flags_vertical = Control.SIZE_EXPAND_FILL
		bg.add_child(shell)

		_build_toolbar(shell)
		_build_unbound_banner(shell)
		_build_default_bar(shell)

		var body_margin := MarginContainer.new()
		body_margin.name = "BlendEditorBodyMargin"
		body_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		body_margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
		for side in ["left", "top", "right", "bottom"]:
			body_margin.add_theme_constant_override("margin_" + side, 8)
		shell.add_child(body_margin)

		var body_vbox := VBoxContainer.new()
		body_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		body_vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
		body_vbox.add_theme_constant_override("separation", 6)
		body_margin.add_child(body_vbox)

		_main_split = HSplitContainer.new()
		_main_split.name = "BlendEditorMainSplit"
		_main_split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_main_split.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_main_split.add_theme_constant_override("separation", 6)
		body_vbox.add_child(_main_split)

		var left_stack := VBoxContainer.new()
		left_stack.name = "BlendEditorLeftPane"
		left_stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		left_stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
		left_stack.size_flags_stretch_ratio = 1.65
		left_stack.custom_minimum_size = Vector2(440, 260)
		left_stack.add_theme_constant_override("separation", 6)
		_main_split.add_child(left_stack)

		_build_list_view(left_stack)
		_build_matrix_view(left_stack)
		_build_preview_pane(_main_split)

		var status_strip := PanelContainer.new()
		status_strip.name = "BlendEditorStatusStrip"
		var status_style := WorkspaceTheme.toolbar_strip_surface(WorkspaceTheme.SURFACE, WorkspaceTheme.BORDER_SUBTLE, Vector2(10, 4))
		status_style.border_width_top = 1
		status_style.border_width_bottom = 0
		status_strip.add_theme_stylebox_override("panel", status_style)
		shell.add_child(status_strip)

		_status_label = Label.new()
		_status_label.name = "BlendEditorStatus"
		_status_label.theme_type_variation = "TimelineMutedLabel"
		_status_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_status_label.text = "就绪"
		status_strip.add_child(_status_label)

		_sync_view_mode_ui()

	func _build_toolbar(parent: Node) -> void:
		var strip := PanelContainer.new()
		strip.name = "BlendEditorToolbarStrip"
		strip.theme_type_variation = "ToolbarStrip"
		parent.add_child(strip)

		var bar := HFlowContainer.new()
		bar.name = "BlendEditorToolbar"
		bar.add_theme_constant_override("h_separation", 6)
		bar.add_theme_constant_override("v_separation", 4)
		strip.add_child(bar)

		var target_lbl := Label.new()
		target_lbl.text = "编辑对象"
		target_lbl.theme_type_variation = "TimelineMutedLabel"
		target_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		bar.add_child(target_lbl)

		_target_option = OptionButton.new()
		_target_option.name = "TargetSelector"
		_target_option.focus_mode = Control.FOCUS_NONE
		_target_option.clip_text = true
		_target_option.custom_minimum_size = Vector2(240, 26)
		_target_option.tooltip_text = "切换项目全局默认融合表、角色预制体融合表或独立 .tres 文件"
		_target_option.item_selected.connect(_on_target_selected)
		bar.add_child(_target_option)

		_open_file_btn = Button.new()
		_open_file_btn.name = "OpenBlendConfigFileButton"
		_open_file_btn.text = "打开 .tres..."
		_open_file_btn.focus_mode = Control.FOCUS_NONE
		_open_file_btn.theme_type_variation = "ToolbarButton"
		_open_file_btn.pressed.connect(_prompt_open_config_file)
		bar.add_child(_open_file_btn)

		bar.add_child(_make_vsep())

		var seg_panel := PanelContainer.new()
		seg_panel.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.BG_DEEP, WorkspaceTheme.BORDER_SUBTLE, WorkspaceTheme.RADIUS_SM, Vector2(2, 2)))
		bar.add_child(seg_panel)
		var seg_row := HBoxContainer.new()
		seg_row.add_theme_constant_override("separation", 2)
		seg_panel.add_child(seg_row)

		_list_mode_btn = Button.new()
		_list_mode_btn.name = "ViewModeListButton"
		_list_mode_btn.text = "规则列表"
		_list_mode_btn.toggle_mode = true
		_list_mode_btn.focus_mode = Control.FOCUS_NONE
		_list_mode_btn.pressed.connect(func() -> void: set_view_mode(VIEW_LIST))
		seg_row.add_child(_list_mode_btn)

		_matrix_mode_btn = Button.new()
		_matrix_mode_btn.name = "ViewModeMatrixButton"
		_matrix_mode_btn.text = "N×N 矩阵"
		_matrix_mode_btn.toggle_mode = true
		_matrix_mode_btn.focus_mode = Control.FOCUS_NONE
		_matrix_mode_btn.pressed.connect(func() -> void: set_view_mode(VIEW_MATRIX))
		seg_row.add_child(_matrix_mode_btn)

		bar.add_child(_make_vsep())

		_search_edit = LineEdit.new()
		_search_edit.name = "BlendSearchEdit"
		_search_edit.placeholder_text = "过滤动画名 / 规则..."
		_search_edit.clear_button_enabled = true
		_search_edit.custom_minimum_size = Vector2(160, 26)
		_search_edit.text_changed.connect(_on_search_changed)
		bar.add_child(_search_edit)

		bar.add_child(_make_vsep())

		_save_btn = Button.new()
		_save_btn.name = "SaveBlendConfigButton"
		_save_btn.text = "保存"
		_save_btn.focus_mode = Control.FOCUS_NONE
		_save_btn.theme_type_variation = "TimelinePrimaryButton"
		_save_btn.tooltip_text = "保存当前动画融合配置表 (Ctrl+S)"
		_save_btn.pressed.connect(save_current)
		bar.add_child(_save_btn)

		_refresh_anim_btn = Button.new()
		_refresh_anim_btn.name = "RefreshAnimationsButton"
		_refresh_anim_btn.text = "刷新动画列表"
		_refresh_anim_btn.focus_mode = Control.FOCUS_NONE
		_refresh_anim_btn.theme_type_variation = "ToolbarButton"
		_refresh_anim_btn.pressed.connect(_on_refresh_animations_pressed)
		bar.add_child(_refresh_anim_btn)

		_reload_btn = Button.new()
		_reload_btn.name = "ReloadBlendConfigButton"
		_reload_btn.text = "重新加载"
		_reload_btn.focus_mode = Control.FOCUS_NONE
		_reload_btn.theme_type_variation = "ToolbarButton"
		_reload_btn.pressed.connect(reload_current)
		bar.add_child(_reload_btn)

	func _build_unbound_banner(parent: Node) -> void:
		_unbound_banner = PanelContainer.new()
		_unbound_banner.name = "UnboundBlendConfigBanner"
		_unbound_banner.visible = false
		_unbound_banner.add_theme_stylebox_override("panel", WorkspaceTheme.toolbar_strip_surface(
			Color(WorkspaceTheme.WARNING.r, WorkspaceTheme.WARNING.g, WorkspaceTheme.WARNING.b, 0.14),
			Color(WorkspaceTheme.WARNING.r, WorkspaceTheme.WARNING.g, WorkspaceTheme.WARNING.b, 0.45),
			Vector2(12, 8)
		))
		parent.add_child(_unbound_banner)

		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		_unbound_banner.add_child(row)

		_unbound_label = Label.new()
		_unbound_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_unbound_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_unbound_label.add_theme_color_override("font_color", WorkspaceTheme.WARNING)
		_unbound_label.text = "当前角色尚未绑定专属动画融合表（运行时自动使用项目全局默认）。"
		row.add_child(_unbound_label)

		_create_bind_btn = Button.new()
		_create_bind_btn.name = "CreateAndBindBlendConfigButton"
		_create_bind_btn.text = "新建并绑定融合表"
		_create_bind_btn.focus_mode = Control.FOCUS_NONE
		_create_bind_btn.theme_type_variation = "TimelinePrimaryButton"
		_create_bind_btn.pressed.connect(_prompt_create_and_bind_config)
		row.add_child(_create_bind_btn)

		_bind_existing_btn = Button.new()
		_bind_existing_btn.name = "BindExistingBlendConfigButton"
		_bind_existing_btn.text = "绑定已有 .tres"
		_bind_existing_btn.focus_mode = Control.FOCUS_NONE
		_bind_existing_btn.theme_type_variation = "ToolbarButton"
		_bind_existing_btn.pressed.connect(_prompt_bind_existing_config)
		row.add_child(_bind_existing_btn)

	func _build_default_bar(parent: Node) -> void:
		_default_bar = PanelContainer.new()
		_default_bar.name = "BlendTableDefaultBar"
		_default_bar.add_theme_stylebox_override("panel", WorkspaceTheme.toolbar_strip_surface(WorkspaceTheme.SURFACE_ELEVATED, WorkspaceTheme.BORDER_SUBTLE, Vector2(10, 6)))
		parent.add_child(_default_bar)

		var row := HFlowContainer.new()
		row.add_theme_constant_override("h_separation", 10)
		row.add_theme_constant_override("v_separation", 4)
		_default_bar.add_child(row)

		var caption := Label.new()
		caption.text = "表默认融合"
		caption.theme_type_variation = "SectionTitle"
		caption.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(caption)

		_default_override_check = CheckBox.new()
		_default_override_check.name = "DefaultOverrideCheck"
		_default_override_check.text = "覆写全局默认"
		_default_override_check.focus_mode = Control.FOCUS_NONE
		_default_override_check.tooltip_text = "勾选后，角色表未命中的动画对将使用此表默认值；未勾选则穿透至项目全局默认表。"
		_default_override_check.toggled.connect(_on_default_override_toggled)
		row.add_child(_default_override_check)

		var sec_box := HBoxContainer.new()
		sec_box.add_theme_constant_override("separation", 4)
		row.add_child(sec_box)
		var sec_lbl := Label.new()
		sec_lbl.text = "默认时长"
		sec_lbl.theme_type_variation = "TimelineMutedLabel"
		sec_box.add_child(sec_lbl)
		_default_seconds_spin = _make_seconds_spin("DefaultBlendSecondsSpin")
		_default_seconds_spin.value_changed.connect(_on_default_seconds_changed)
		sec_box.add_child(_default_seconds_spin)

		var curve_box := HBoxContainer.new()
		curve_box.add_theme_constant_override("separation", 4)
		row.add_child(curve_box)
		var curve_lbl := Label.new()
		curve_lbl.text = "默认曲线"
		curve_lbl.theme_type_variation = "TimelineMutedLabel"
		curve_box.add_child(curve_lbl)
		_default_curve_option = _make_curve_option("DefaultBlendCurveOption")
		_default_curve_option.item_selected.connect(_on_default_curve_selected)
		curve_box.add_child(_default_curve_option)

		_default_custom_curve = _CustomCurveWidget.new()
		_default_custom_curve.name = "DefaultCustomCurveWidget"
		_default_custom_curve.visible = false
		_default_custom_curve.curve_modified.connect(_on_default_custom_curve_modified)
		row.add_child(_default_custom_curve)

		_default_hint_label = Label.new()
		_default_hint_label.theme_type_variation = "TimelineMutedLabel"
		_default_hint_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(_default_hint_label)

	func _build_list_view(parent: Node) -> void:
		_list_view_root = VBoxContainer.new()
		_list_view_root.name = "BlendRuleListView"
		_list_view_root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_list_view_root.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_list_view_root.add_theme_constant_override("separation", 6)
		parent.add_child(_list_view_root)

		var action_row := HFlowContainer.new()
		action_row.add_theme_constant_override("h_separation", 6)
		action_row.add_theme_constant_override("v_separation", 4)
		_list_view_root.add_child(action_row)

		_add_exact_btn = Button.new()
		_add_exact_btn.name = "AddExactRuleButton"
		_add_exact_btn.text = "+ 精确规则 (A→B)"
		_add_exact_btn.focus_mode = Control.FOCUS_NONE
		_add_exact_btn.theme_type_variation = "TimelinePrimaryButton"
		_add_exact_btn.pressed.connect(func() -> void: _add_new_rule(&"exact"))
		action_row.add_child(_add_exact_btn)

		_add_any_to_btn = Button.new()
		_add_any_to_btn.name = "AddAnyToRuleButton"
		_add_any_to_btn.text = "+ 任意进入 (*→B)"
		_add_any_to_btn.focus_mode = Control.FOCUS_NONE
		_add_any_to_btn.theme_type_variation = "ToolbarButton"
		_add_any_to_btn.pressed.connect(func() -> void: _add_new_rule(&"any_to"))
		action_row.add_child(_add_any_to_btn)

		_add_from_any_btn = Button.new()
		_add_from_any_btn.name = "AddFromAnyRuleButton"
		_add_from_any_btn.text = "+ 任意离开 (A→*)"
		_add_from_any_btn.focus_mode = Control.FOCUS_NONE
		_add_from_any_btn.theme_type_variation = "ToolbarButton"
		_add_from_any_btn.pressed.connect(func() -> void: _add_new_rule(&"from_any"))
		action_row.add_child(_add_from_any_btn)

		_delete_rule_btn = Button.new()
		_delete_rule_btn.name = "DeleteRuleButton"
		_delete_rule_btn.text = "删除规则"
		_delete_rule_btn.tooltip_text = "删除选中规则 (Delete)"
		_delete_rule_btn.focus_mode = Control.FOCUS_NONE
		_delete_rule_btn.theme_type_variation = "DangerButton"
		_delete_rule_btn.pressed.connect(_delete_selected_rule)
		action_row.add_child(_delete_rule_btn)

		_rule_tree = Tree.new()
		_rule_tree.name = "BlendRuleTree"
		_rule_tree.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_rule_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_rule_tree.hide_root = true
		_rule_tree.select_mode = Tree.SELECT_ROW
		_rule_tree.columns = 5
		_rule_tree.column_titles_visible = true
		_rule_tree.set_column_title(0, "源动画 (From)")
		_rule_tree.set_column_title(1, "目标动画 (To)")
		_rule_tree.set_column_title(2, "类型")
		_rule_tree.set_column_title(3, "融合时长 (s)")
		_rule_tree.set_column_title(4, "融合曲线")
		_rule_tree.set_column_expand(0, true)
		_rule_tree.set_column_expand(1, true)
		_rule_tree.set_column_expand(2, false)
		_rule_tree.set_column_expand(3, false)
		_rule_tree.set_column_expand(4, false)
		_rule_tree.set_column_custom_minimum_width(2, 76)
		_rule_tree.set_column_custom_minimum_width(3, 88)
		_rule_tree.set_column_custom_minimum_width(4, 72)
		_rule_tree.item_selected.connect(_on_rule_tree_selected)
		_rule_tree.gui_input.connect(_on_rule_tree_gui_input)
		_list_view_root.add_child(_rule_tree)

		_rule_editor_card = PanelContainer.new()
		_rule_editor_card.name = "SelectedRuleEditorCard"
		_rule_editor_card.theme_type_variation = "SurfaceCard"
		_list_view_root.add_child(_rule_editor_card)

		var editor_box := VBoxContainer.new()
		editor_box.add_theme_constant_override("separation", 8)
		_rule_editor_card.add_child(editor_box)

		var editor_title := Label.new()
		editor_title.text = "选中规则详情"
		editor_title.theme_type_variation = "SectionTitle"
		editor_box.add_child(editor_title)

		_rule_duplicate_panel = PanelContainer.new()
		_rule_duplicate_panel.visible = false
		_rule_duplicate_panel.add_theme_stylebox_override("panel", WorkspaceTheme.surface(
			WorkspaceTheme.DANGER_SOFT,
			Color(WorkspaceTheme.DANGER.r, WorkspaceTheme.DANGER.g, WorkspaceTheme.DANGER.b, 0.55),
			WorkspaceTheme.RADIUS_SM,
			Vector2(8, 5)
		))
		editor_box.add_child(_rule_duplicate_panel)
		_rule_duplicate_label = Label.new()
		_rule_duplicate_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_rule_duplicate_label.add_theme_color_override("font_color", WorkspaceTheme.DANGER)
		_rule_duplicate_panel.add_child(_rule_duplicate_label)

		var keys_grid := GridContainer.new()
		keys_grid.columns = 3
		keys_grid.add_theme_constant_override("h_separation", 8)
		keys_grid.add_theme_constant_override("v_separation", 6)
		editor_box.add_child(keys_grid)

		var from_lbl := Label.new()
		from_lbl.text = "源动画 (From)"
		from_lbl.theme_type_variation = "TimelineMutedLabel"
		keys_grid.add_child(from_lbl)

		_rule_from_option = OptionButton.new()
		_rule_from_option.name = "RuleFromKeyOption"
		_rule_from_option.clip_text = true
		_rule_from_option.focus_mode = Control.FOCUS_NONE
		_rule_from_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_rule_from_option.item_selected.connect(func(idx: int) -> void: _on_rule_key_option_selected(true, idx))
		keys_grid.add_child(_rule_from_option)

		_rule_from_edit = LineEdit.new()
		_rule_from_edit.name = "RuleFromKeyEdit"
		_rule_from_edit.placeholder_text = "* (任意) 或手动输入动画键"
		_rule_from_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_rule_from_edit.text_submitted.connect(func(text: String) -> void: _on_rule_key_text_committed(true, text))
		_rule_from_edit.focus_exited.connect(func() -> void: _on_rule_key_text_committed(true, _rule_from_edit.text))
		keys_grid.add_child(_rule_from_edit)

		var to_lbl := Label.new()
		to_lbl.text = "目标动画 (To)"
		to_lbl.theme_type_variation = "TimelineMutedLabel"
		keys_grid.add_child(to_lbl)

		_rule_to_option = OptionButton.new()
		_rule_to_option.name = "RuleToKeyOption"
		_rule_to_option.clip_text = true
		_rule_to_option.focus_mode = Control.FOCUS_NONE
		_rule_to_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_rule_to_option.item_selected.connect(func(idx: int) -> void: _on_rule_key_option_selected(false, idx))
		keys_grid.add_child(_rule_to_option)

		_rule_to_edit = LineEdit.new()
		_rule_to_edit.name = "RuleToKeyEdit"
		_rule_to_edit.placeholder_text = "* (任意) 或手动输入动画键"
		_rule_to_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_rule_to_edit.text_submitted.connect(func(text: String) -> void: _on_rule_key_text_committed(false, text))
		_rule_to_edit.focus_exited.connect(func() -> void: _on_rule_key_text_committed(false, _rule_to_edit.text))
		keys_grid.add_child(_rule_to_edit)

		var params_row := HFlowContainer.new()
		params_row.add_theme_constant_override("h_separation", 10)
		params_row.add_theme_constant_override("v_separation", 6)
		editor_box.add_child(params_row)

		var rsec_box := HBoxContainer.new()
		rsec_box.add_theme_constant_override("separation", 6)
		params_row.add_child(rsec_box)
		var rsec_lbl := Label.new()
		rsec_lbl.text = "融合时长"
		rsec_lbl.theme_type_variation = "TimelineMutedLabel"
		rsec_box.add_child(rsec_lbl)
		_rule_seconds_spin = _make_seconds_spin("RuleBlendSecondsSpin")
		_rule_seconds_spin.value_changed.connect(_on_rule_seconds_changed)
		rsec_box.add_child(_rule_seconds_spin)

		var rcurve_box := HBoxContainer.new()
		rcurve_box.add_theme_constant_override("separation", 6)
		params_row.add_child(rcurve_box)
		var rcurve_lbl := Label.new()
		rcurve_lbl.text = "融合曲线"
		rcurve_lbl.theme_type_variation = "TimelineMutedLabel"
		rcurve_box.add_child(rcurve_lbl)
		_rule_curve_option = _make_curve_option("RuleBlendCurveOption")
		_rule_curve_option.item_selected.connect(_on_rule_curve_selected)
		rcurve_box.add_child(_rule_curve_option)

		_rule_custom_curve = _CustomCurveWidget.new()
		_rule_custom_curve.name = "RuleCustomCurveWidget"
		_rule_custom_curve.visible = false
		_rule_custom_curve.curve_modified.connect(_on_rule_custom_curve_modified)
		editor_box.add_child(_rule_custom_curve)

	func _build_matrix_view(parent: Node) -> void:
		_matrix_view_root = VBoxContainer.new()
		_matrix_view_root.name = "BlendMatrixView"
		_matrix_view_root.visible = false
		_matrix_view_root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_matrix_view_root.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_matrix_view_root.add_theme_constant_override("separation", 6)
		parent.add_child(_matrix_view_root)

		var legend := HBoxContainer.new()
		legend.add_theme_constant_override("separation", 12)
		_matrix_view_root.add_child(legend)
		var legend_lbl := Label.new()
		legend_lbl.text = "行 = 源动画 (From) · 列 = 目标动画 (To) · 高亮格 = 显式规则 · 淡色格 = 继承/兜底值"
		legend_lbl.theme_type_variation = "TimelineMutedLabel"
		legend_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		legend_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		legend.add_child(legend_lbl)

		_matrix_scroll = ScrollContainer.new()
		_matrix_scroll.name = "BlendMatrixScroll"
		_matrix_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_matrix_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_matrix_view_root.add_child(_matrix_scroll)

		var grid_margin := MarginContainer.new()
		for side in ["left", "top", "right", "bottom"]:
			grid_margin.add_theme_constant_override("margin_" + side, 4)
		_matrix_scroll.add_child(grid_margin)

		_matrix_grid = GridContainer.new()
		_matrix_grid.name = "BlendMatrixGrid"
		_matrix_grid.add_theme_constant_override("h_separation", 4)
		_matrix_grid.add_theme_constant_override("v_separation", 4)
		grid_margin.add_child(_matrix_grid)

		_matrix_empty_label = Label.new()
		_matrix_empty_label.visible = false
		_matrix_empty_label.theme_type_variation = "TimelineMutedLabel"
		_matrix_empty_label.text = "当前没有可显示的动画键。请切换到角色预制体，或先在规则列表中添加规则。"
		_matrix_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_matrix_view_root.add_child(_matrix_empty_label)

		_cell_bar = PanelContainer.new()
		_cell_bar.name = "MatrixCellInspectorBar"
		_cell_bar.theme_type_variation = "SurfaceCard"
		_matrix_view_root.add_child(_cell_bar)

		var cell_vbox := VBoxContainer.new()
		cell_vbox.add_theme_constant_override("separation", 6)
		_cell_bar.add_child(cell_vbox)

		var cell_top := HBoxContainer.new()
		cell_top.add_theme_constant_override("separation", 8)
		cell_vbox.add_child(cell_top)

		_cell_title_label = Label.new()
		_cell_title_label.theme_type_variation = "SectionTitle"
		_cell_title_label.text = "点击矩阵单元格以查看或编辑"
		_cell_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_cell_title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		cell_top.add_child(_cell_title_label)

		_cell_source_label = Label.new()
		_cell_source_label.theme_type_variation = "TimelineMutedLabel"
		cell_top.add_child(_cell_source_label)

		var cell_controls := HFlowContainer.new()
		cell_controls.add_theme_constant_override("h_separation", 8)
		cell_controls.add_theme_constant_override("v_separation", 4)
		cell_vbox.add_child(cell_controls)

		var csec_lbl := Label.new()
		csec_lbl.text = "时长"
		csec_lbl.theme_type_variation = "TimelineMutedLabel"
		cell_controls.add_child(csec_lbl)
		_cell_seconds_spin = _make_seconds_spin("MatrixCellSecondsSpin")
		_cell_seconds_spin.value_changed.connect(_on_cell_seconds_changed)
		cell_controls.add_child(_cell_seconds_spin)

		var ccurve_lbl := Label.new()
		ccurve_lbl.text = "曲线"
		ccurve_lbl.theme_type_variation = "TimelineMutedLabel"
		cell_controls.add_child(ccurve_lbl)
		_cell_curve_option = _make_curve_option("MatrixCellCurveOption")
		_cell_curve_option.item_selected.connect(_on_cell_curve_selected)
		cell_controls.add_child(_cell_curve_option)

		_cell_create_btn = Button.new()
		_cell_create_btn.name = "CreateCellRuleButton"
		_cell_create_btn.text = "创建专属规则"
		_cell_create_btn.focus_mode = Control.FOCUS_NONE
		_cell_create_btn.theme_type_variation = "TimelinePrimaryButton"
		_cell_create_btn.pressed.connect(_on_cell_create_rule_pressed)
		cell_controls.add_child(_cell_create_btn)

		_cell_delete_btn = Button.new()
		_cell_delete_btn.name = "DeleteCellRuleButton"
		_cell_delete_btn.text = "移除专属规则"
		_cell_delete_btn.focus_mode = Control.FOCUS_NONE
		_cell_delete_btn.theme_type_variation = "DangerButton"
		_cell_delete_btn.pressed.connect(_on_cell_delete_rule_pressed)
		cell_controls.add_child(_cell_delete_btn)

		_cell_custom_curve = _CustomCurveWidget.new()
		_cell_custom_curve.name = "MatrixCellCustomCurveWidget"
		_cell_custom_curve.visible = false
		_cell_custom_curve.curve_modified.connect(_on_cell_custom_curve_modified)
		cell_vbox.add_child(_cell_custom_curve)

	func _build_preview_pane(parent: Node) -> void:
		var preview_card := PanelContainer.new()
		preview_card.name = "BlendLivePreviewPane"
		preview_card.theme_type_variation = "SurfaceCard"
		preview_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		preview_card.size_flags_vertical = Control.SIZE_EXPAND_FILL
		preview_card.size_flags_stretch_ratio = 1.0
		preview_card.custom_minimum_size = Vector2(310, 260)
		parent.add_child(preview_card)

		var vbox := VBoxContainer.new()
		vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
		vbox.add_theme_constant_override("separation", 6)
		preview_card.add_child(vbox)

		var heading := Label.new()
		heading.text = "3D 实时融合预览"
		heading.theme_type_variation = "SectionTitle"
		vbox.add_child(heading)

		_preview_char_row = HBoxContainer.new()
		_preview_char_row.name = "PreviewCharacterRow"
		_preview_char_row.add_theme_constant_override("separation", 6)
		_preview_char_row.visible = false
		vbox.add_child(_preview_char_row)
		var pchar_lbl := Label.new()
		pchar_lbl.text = "预览角色"
		pchar_lbl.theme_type_variation = "TimelineMutedLabel"
		_preview_char_row.add_child(pchar_lbl)
		_preview_char_option = OptionButton.new()
		_preview_char_option.name = "PreviewCharacterSelector"
		_preview_char_option.clip_text = true
		_preview_char_option.focus_mode = Control.FOCUS_NONE
		_preview_char_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_preview_char_option.item_selected.connect(_on_preview_character_selected)
		_preview_char_row.add_child(_preview_char_option)

		_preview_sample_row = HBoxContainer.new()
		_preview_sample_row.name = "PreviewWildcardSampleRow"
		_preview_sample_row.add_theme_constant_override("separation", 4)
		_preview_sample_row.visible = false
		vbox.add_child(_preview_sample_row)
		var sf_lbl := Label.new()
		sf_lbl.text = "示例源"
		sf_lbl.theme_type_variation = "TimelineMutedLabel"
		_preview_sample_row.add_child(sf_lbl)
		_preview_sample_from_option = OptionButton.new()
		_preview_sample_from_option.name = "PreviewSampleFromOption"
		_preview_sample_from_option.clip_text = true
		_preview_sample_from_option.focus_mode = Control.FOCUS_NONE
		_preview_sample_from_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_preview_sample_from_option.item_selected.connect(_on_preview_sample_changed)
		_preview_sample_row.add_child(_preview_sample_from_option)
		var st_lbl := Label.new()
		st_lbl.text = "→ 目标"
		st_lbl.theme_type_variation = "TimelineMutedLabel"
		_preview_sample_row.add_child(st_lbl)
		_preview_sample_to_option = OptionButton.new()
		_preview_sample_to_option.name = "PreviewSampleToOption"
		_preview_sample_to_option.clip_text = true
		_preview_sample_to_option.focus_mode = Control.FOCUS_NONE
		_preview_sample_to_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_preview_sample_to_option.item_selected.connect(_on_preview_sample_changed)
		_preview_sample_row.add_child(_preview_sample_to_option)

		var resolved_panel := PanelContainer.new()
		resolved_panel.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.BG_DEEP, WorkspaceTheme.BORDER_SUBTLE, WorkspaceTheme.RADIUS_SM, Vector2(8, 5)))
		vbox.add_child(resolved_panel)
		_preview_resolved_label = Label.new()
		_preview_resolved_label.name = "PreviewResolvedSummary"
		_preview_resolved_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_preview_resolved_label.add_theme_font_size_override("font_size", 11)
		_preview_resolved_label.text = "选择规则或矩阵单元格以预览融合效果"
		resolved_panel.add_child(_preview_resolved_label)

		_preview_viewport_host = PanelContainer.new()
		_preview_viewport_host.name = "PreviewViewportHost"
		_preview_viewport_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_preview_viewport_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_preview_viewport_host.custom_minimum_size = Vector2(240, 200)
		_preview_viewport_host.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.PREVIEW_BG, WorkspaceTheme.BORDER_SUBTLE, WorkspaceTheme.RADIUS_SM))
		vbox.add_child(_preview_viewport_host)

		_preview_unavailable_label = Label.new()
		_preview_unavailable_label.name = "PreviewUnavailableLabel"
		_preview_unavailable_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_preview_unavailable_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_preview_unavailable_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_preview_unavailable_label.theme_type_variation = "TimelineMutedLabel"
		_preview_unavailable_label.text = "请选择具体角色及源/目标动画以查看 3D 实时融合预览。"
		_preview_viewport_host.add_child(_preview_unavailable_label)

		_preview_coord_row = HBoxContainer.new()
		_preview_coord_row.name = "PreviewBlendSpaceCoords"
		_preview_coord_row.visible = false
		_preview_coord_row.add_theme_constant_override("separation", 6)
		vbox.add_child(_preview_coord_row)
		_preview_source_canvas = _make_coord_pad(_preview_coord_row, "源 2D 混合坐标", true)
		_preview_target_canvas = _make_coord_pad(_preview_coord_row, "目标 2D 混合坐标", false)

		var play_row := HBoxContainer.new()
		play_row.add_theme_constant_override("separation", 6)
		vbox.add_child(play_row)

		_preview_play_btn = Button.new()
		_preview_play_btn.name = "BlendPreviewPlayButton"
		_preview_play_btn.text = "播放"
		_preview_play_btn.focus_mode = Control.FOCUS_NONE
		_preview_play_btn.theme_type_variation = "TimelinePrimaryButton"
		_preview_play_btn.custom_minimum_size = Vector2(56, 26)
		_preview_play_btn.pressed.connect(_toggle_preview_play)
		play_row.add_child(_preview_play_btn)

		_preview_loop_check = CheckBox.new()
		_preview_loop_check.name = "BlendPreviewLoopCheck"
		_preview_loop_check.text = "循环"
		_preview_loop_check.button_pressed = true
		_preview_loop_check.focus_mode = Control.FOCUS_NONE
		_preview_loop_check.toggled.connect(func(v: bool) -> void: _preview_loop = v)
		play_row.add_child(_preview_loop_check)

		_preview_scrubber = HSlider.new()
		_preview_scrubber.name = "BlendPreviewScrubber"
		_preview_scrubber.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_preview_scrubber.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_preview_scrubber.step = 0.001
		_preview_scrubber.value_changed.connect(func(val: float) -> void:
			_preview_playing = false
			_sync_preview_play_button()
			_seek_preview(val))
		play_row.add_child(_preview_scrubber)

		var prog_row := HBoxContainer.new()
		prog_row.add_theme_constant_override("separation", 6)
		vbox.add_child(prog_row)
		var prog_lbl := Label.new()
		prog_lbl.text = "融合进度"
		prog_lbl.theme_type_variation = "TimelineMutedLabel"
		prog_row.add_child(prog_lbl)
		_preview_progress_bar = ProgressBar.new()
		_preview_progress_bar.name = "BlendWeightProgressBar"
		_preview_progress_bar.min_value = 0.0
		_preview_progress_bar.max_value = 100.0
		_preview_progress_bar.value = 0.0
		_preview_progress_bar.show_percentage = false
		_preview_progress_bar.custom_minimum_size = Vector2(80, 14)
		_preview_progress_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_preview_progress_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		prog_row.add_child(_preview_progress_bar)
		_preview_progress_label = Label.new()
		_preview_progress_label.theme_type_variation = "TimelineMutedLabel"
		_preview_progress_label.text = "0%"
		prog_row.add_child(_preview_progress_label)

		var sf_row := HBoxContainer.new()
		sf_row.add_theme_constant_override("separation", 6)
		vbox.add_child(sf_row)
		var sframe_lbl := Label.new()
		sframe_lbl.text = "源动画切入帧"
		sframe_lbl.theme_type_variation = "TimelineMutedLabel"
		sf_row.add_child(sframe_lbl)
		_preview_source_frame_slider = HSlider.new()
		_preview_source_frame_slider.name = "SourceEntryFrameSlider"
		_preview_source_frame_slider.min_value = 0.0
		_preview_source_frame_slider.max_value = 30.0
		_preview_source_frame_slider.step = 1.0
		_preview_source_frame_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_preview_source_frame_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_preview_source_frame_slider.value_changed.connect(func(v: float) -> void:
			_preview_source_frame = v
			_preview_source_frame_value.text = "%d 帧" % roundi(v)
			_preview_playing = false
			_sync_preview_play_button()
			_seed_preview_pose()
			_seek_preview(_preview_elapsed))
		sf_row.add_child(_preview_source_frame_slider)
		_preview_source_frame_value = Label.new()
		_preview_source_frame_value.theme_type_variation = "TimelineMutedLabel"
		_preview_source_frame_value.custom_minimum_size = Vector2(44, 0)
		_preview_source_frame_value.text = "0 帧"
		sf_row.add_child(_preview_source_frame_value)

	func _make_coord_pad(parent: Control, caption: String, is_source: bool) -> Control:
		var col := VBoxContainer.new()
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col.add_theme_constant_override("separation", 2)
		parent.add_child(col)
		var lbl := Label.new()
		lbl.text = caption
		lbl.theme_type_variation = "TimelineMutedLabel"
		lbl.add_theme_font_size_override("font_size", 11)
		col.add_child(lbl)
		var canvas := Canvas.new()
		canvas.custom_minimum_size = Vector2(110, 110)
		col.add_child(canvas)
		canvas.preview_changed.connect(func(pos: Vector2) -> void:
			if is_source:
				_preview_source_pos = _clamp_space_pos(_preview_source_space, pos)
			else:
				_preview_target_pos = _clamp_space_pos(_preview_target_space, pos)
			_sync_preview_coords()
			_preview_playing = false
			_sync_preview_play_button()
			_seed_preview_pose()
			_seek_preview(_preview_elapsed))
		return canvas

	func _make_vsep() -> VSeparator:
		var sep := VSeparator.new()
		sep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		sep.custom_minimum_size.y = 18
		return sep

	func _make_seconds_spin(control_name: String) -> SpinBox:
		var spin := SpinBox.new()
		spin.name = control_name
		spin.min_value = 0.0
		spin.max_value = 10.0
		spin.step = 0.01
		spin.allow_greater = true
		spin.suffix = "s"
		spin.custom_minimum_size = Vector2(82, 26)
		return spin

	func _make_curve_option(control_name: String) -> OptionButton:
		var opt := OptionButton.new()
		opt.name = control_name
		opt.focus_mode = Control.FOCUS_NONE
		opt.custom_minimum_size = Vector2(88, 26)
		opt.add_item("线性", Rule.BlendCurve.LINEAR)
		opt.add_item("平滑", Rule.BlendCurve.SMOOTH)
		opt.add_item("缓入", Rule.BlendCurve.EASE_IN)
		opt.add_item("缓出", Rule.BlendCurve.EASE_OUT)
		opt.add_item("自定义", Rule.BlendCurve.CUSTOM)
		return opt

	# -------------------------------------------------------------------------
	# Public API
	# -------------------------------------------------------------------------

	func current_config() -> Config:
		return _config

	func is_dirty() -> bool:
		return _dirty

	func set_view_mode(mode: StringName) -> void:
		_ensure_ui()
		var target_mode := VIEW_MATRIX if mode == VIEW_MATRIX else VIEW_LIST
		_view_mode = target_mode
		_sync_view_mode_ui()
		if _view_mode == VIEW_MATRIX:
			_rebuild_matrix()
			_sync_cell_inspector()
		else:
			_rebuild_rule_tree()
			_sync_rule_editor()

	func focus_context(
		visual_profile: VisualProfile = null,
		fsm: Definition = null,
		from_key: StringName = &"",
		to_key: StringName = &"",
		config_path: String = ""
	) -> void:
		_ensure_ui()
		refresh_targets(false)
		var target_idx := -1
		if not config_path.is_empty():
			var norm_path := config_path.strip_edges()
			if norm_path == Resolver.GLOBAL_CONFIG_PATH:
				target_idx = 0
			else:
				for i in range(_targets.size()):
					if String(_targets[i].get("config_path", "")) == norm_path:
						target_idx = i
						break
				if target_idx < 0 and ResourceLoader.exists(norm_path):
					_add_custom_file_target(norm_path, visual_profile, fsm)
					target_idx = _targets.size() - 1
		if target_idx < 0 and visual_profile != null:
			var vp_cfg_path := ""
			if visual_profile.animation_blend_config != null:
				vp_cfg_path = visual_profile.animation_blend_config.resource_path
			for i in range(_targets.size()):
				var entry := _targets[i]
				if entry.get("visual_profile") == visual_profile:
					target_idx = i
					break
				if not vp_cfg_path.is_empty() and String(entry.get("config_path", "")) == vp_cfg_path:
					target_idx = i
					break
				if visual_profile.visual_scene != null and entry.get("visual_profile") is VisualProfile \
						and (entry.get("visual_profile") as VisualProfile).visual_scene == visual_profile.visual_scene:
					target_idx = i
					break
			if target_idx < 0:
				var custom_entry := {
					"kind": &"prefab" if not vp_cfg_path.is_empty() else &"file",
					"label": "当前角色 (%s)" % (vp_cfg_path.get_file() if not vp_cfg_path.is_empty() else "未绑定融合表"),
					"scene_path": "",
					"node_path": NodePath("."),
					"config_path": vp_cfg_path,
					"visual_profile": visual_profile,
					"fsm": fsm,
					"display_name": "当前角色",
				}
				_targets.append(custom_entry)
				_rebuild_target_option()
				target_idx = _targets.size() - 1
		if target_idx < 0:
			target_idx = 0
		_select_target(target_idx)
		# Attach fsm if caller supplied a fresher draft
		if fsm != null and _current_target.get("fsm") == null:
			_current_target["fsm"] = fsm
			_rebuild_animation_catalog()
			_rebuild_current_view()
		# Focus requested (from_key -> to_key) pair
		var norm_from := Rule.normalize_key(from_key)
		var norm_to := Rule.normalize_key(to_key)
		if not norm_from.is_empty() or not norm_to.is_empty():
			_selected_pair_from = norm_from
			_selected_pair_to = norm_to
			_selected_rule_index = _find_rule_index(norm_from, norm_to)
			if _selected_rule_index < 0 and _view_mode == VIEW_LIST:
				# Check if any wildcard rule matches, otherwise keep selection on pair for matrix/preview
				var resolved := _resolve_for_current(norm_from, norm_to)
				var mf := StringName(resolved.get("matched_from", &""))
				var mt := StringName(resolved.get("matched_to", &""))
				var src := StringName(resolved.get("source", &""))
				if src in [&"table_exact", &"table_any_to", &"table_from_any", &"table_any_any"] \
						or (_is_global_mode and src in [&"global_exact", &"global_any_to", &"global_from_any", &"global_any_any"]):
					_selected_rule_index = _find_rule_index(mf, mt)
			_rebuild_current_view()
			_refresh_preview(true)

	func save_current() -> bool:
		if _config == null:
			_set_status("当前角色尚未绑定融合表，请先点击「新建并绑定融合表」。", true)
			return false
		var errors := _config.validate()
		if not errors.is_empty():
			_set_status("校验失败，未保存：" + "; ".join(errors), true)
			return false
		var save_path := _config_path
		if _is_global_mode:
			save_path = Resolver.GLOBAL_CONFIG_PATH
		if save_path.is_empty() or (not save_path.begins_with("res://") and not save_path.begins_with("user://")) or save_path.contains("::"):
			_set_status("缺少有效的保存路径（.tres）。", true)
			return false
		var dir_path := save_path.get_base_dir()
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir_path))
		var err := ResourceSaver.save(_config, save_path)
		if err != OK:
			_set_status("保存失败：" + error_string(err), true)
			return false
		_config.take_over_path(save_path)
		_config_path = save_path
		if _is_global_mode:
			Resolver.reload_global_config()
		else:
			# Refresh cached resource in ResourceLoader & update bound visual_profile
			var vp: VisualProfile = _current_target.get("visual_profile") as VisualProfile
			if vp != null and vp.animation_blend_config != null and vp.animation_blend_config != _config:
				_copy_config_into(_config, vp.animation_blend_config)
			if save_path.begins_with("res://") and Engine.is_editor_hint() and Engine.has_singleton(&"EditorInterface"):
				var ei: Object = Engine.get_singleton(&"EditorInterface")
				if ei != null and ei.has_method(&"get_resource_filesystem"):
					var rfs: Object = ei.call(&"get_resource_filesystem")
					if rfs != null and rfs.has_method(&"update_file"):
						rfs.call(&"update_file", save_path)
		_set_dirty(false)
		_set_status("已保存：%s" % save_path)
		config_saved.emit(save_path, _config)
		return true

	func reload_current() -> void:
		if _selected_target_index >= 0 and _selected_target_index < _targets.size():
			_select_target(_selected_target_index, true)
			_set_status("已重新加载：%s" % (_config_path if not _config_path.is_empty() else "全局默认"))

	func refresh_targets(select_default: bool = false) -> void:
		_ensure_ui()
		var prev_scene := String(_current_target.get("scene_path", ""))
		var prev_config := _config_path
		var prev_kind := StringName(_current_target.get("kind", &"global"))

		_targets.clear()
		_preview_targets.clear()

		# Entry 0: Global default table
		_targets.append({
			"kind": &"global",
			"label": "项目全局默认 (%s)" % Resolver.GLOBAL_CONFIG_PATH,
			"scene_path": "",
			"node_path": NodePath("."),
			"config_path": Resolver.GLOBAL_CONFIG_PATH,
			"visual_profile": null,
			"fsm": null,
			"display_name": "项目全局默认",
		})

		# Auto-discover PXEntityPrefab scenes
		var prefab_entries := _discover_prefab_targets()
		for entry in prefab_entries:
			_targets.append(entry)
			if entry.get("visual_profile") is VisualProfile and (entry.get("visual_profile") as VisualProfile).visual_scene != null:
				_preview_targets.append(entry)

		# Keep custom standalone file entry if previously selected
		if prev_kind == &"file" and not prev_config.is_empty() and ResourceLoader.exists(prev_config):
			var already_present := false
			for e in _targets:
				if String(e.get("config_path", "")) == prev_config:
					already_present = true
					break
			if not already_present:
				_targets.append({
					"kind": &"file",
					"label": "自定义融合表 (%s)" % prev_config.get_file(),
					"scene_path": "",
					"node_path": NodePath("."),
					"config_path": prev_config,
					"visual_profile": null,
					"fsm": null,
					"display_name": prev_config.get_file(),
				})

		_rebuild_target_option()
		_rebuild_preview_char_option()

		if select_default:
			_select_target(0)
		else:
			var restored := 0
			for i in range(_targets.size()):
				var e := _targets[i]
				if not prev_scene.is_empty() and String(e.get("scene_path", "")) == prev_scene:
					restored = i
					break
				if not prev_config.is_empty() and String(e.get("config_path", "")) == prev_config:
					restored = i
					break
			_selected_target_index = clampi(restored, 0, _targets.size() - 1)
			_target_option.select(_selected_target_index)

	func create_and_bind_config(path: String) -> bool:
		if path.is_empty() or not path.begins_with("res://") or path.contains("::"):
			_set_status("请选择项目内的 .tres 文件路径。", true)
			return false
		if path.get_extension().to_lower() != "tres":
			path += ".tres"
		var new_cfg := Config.new()
		new_cfg.use_default_override = false
		new_cfg.default_blend_seconds = Resolver.FALLBACK_SECONDS
		new_cfg.default_blend_curve = Resolver.FALLBACK_CURVE
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
		var err := ResourceSaver.save(new_cfg, path)
		if err != OK:
			_set_status("创建融合表失败：" + error_string(err), true)
			return false
		new_cfg.take_over_path(path)
		return bind_existing_config(path)

	func bind_existing_config(path: String) -> bool:
		if path.is_empty() or not ResourceLoader.exists(path):
			_set_status("融合表文件不存在：" + path, true)
			return false
		var loaded := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)
		if not loaded is Config:
			_set_status("所选文件不是有效的 PXAnimationBlendConfig 资源：" + path, true)
			return false
		var cfg := loaded as Config
		var scene_path := String(_current_target.get("scene_path", ""))
		var node_path: NodePath = _current_target.get("node_path", NodePath("."))
		if not scene_path.is_empty():
			var bind_err := _bind_config_to_prefab_scene(scene_path, node_path, cfg)
			if not bind_err.is_empty():
				_set_status(bind_err, true)
				return false
		else:
			var vp: VisualProfile = _current_target.get("visual_profile") as VisualProfile
			if vp != null:
				vp.animation_blend_config = cfg
		_current_target["config_path"] = path
		_current_target["label"] = "%s (%s)" % [String(_current_target.get("display_name", "角色")), path.get_file()]
		if _selected_target_index >= 0 and _selected_target_index < _targets.size():
			_targets[_selected_target_index] = _current_target
		_rebuild_target_option()
		_select_target(_selected_target_index, true)
		_set_status("已绑定融合表并保存预制体：%s" % path)
		return true

	func _is_text_input_focused() -> bool:
		var vp := get_viewport()
		if vp == null:
			return false
		var focus := vp.gui_get_focus_owner()
		if not is_instance_valid(focus):
			return false
		if focus is LineEdit or focus is TextEdit or focus is CodeEdit or focus is SpinBox:
			return true
		var parent := focus.get_parent()
		while parent != null:
			if parent is SpinBox or parent is LineEdit or parent is TextEdit or parent is CodeEdit:
				return true
			parent = parent.get_parent()
		return false

	func _is_delete_rule_key_event(event: InputEventKey) -> bool:
		if event == null or not event.pressed or event.echo:
			return false
		if event.ctrl_pressed or event.alt_pressed or event.meta_pressed or event.is_command_or_control_pressed():
			return false
		return event.keycode == KEY_DELETE or (event.keycode == KEY_NONE and event.physical_keycode == KEY_DELETE)

	func _try_delete_selected_rule_from_key(event: InputEventKey) -> bool:
		if not _is_delete_rule_key_event(event):
			return false
		if _view_mode != VIEW_LIST or _config == null:
			return false
		if _selected_rule_index < 0 or _selected_rule_index >= _config.rules.size():
			return false
		if _is_text_input_focused():
			return false
		_delete_selected_rule()
		return true

	func _on_rule_tree_gui_input(event: InputEvent) -> void:
		if not (event is InputEventKey):
			return
		var key_event := event as InputEventKey
		if _try_delete_selected_rule_from_key(key_event):
			_last_handled_event_id = key_event.get_instance_id()
			_rule_tree.accept_event()

	func handle_shortcut(event: InputEventKey) -> bool:
		if event == null or not event.pressed or event.echo:
			return false
		if event.is_command_or_control_pressed():
			if event.keycode == KEY_S:
				_last_handled_event_id = event.get_instance_id()
				save_current()
				return true
			return false
		if _try_delete_selected_rule_from_key(event):
			_last_handled_event_id = event.get_instance_id()
			return true
		return false

	func _shortcut_input(event: InputEvent) -> void:
		if external_shortcut_routing or not is_visible_in_tree():
			return
		if not event is InputEventKey:
			return
		if event.get_instance_id() == _last_handled_event_id:
			return
		if handle_shortcut(event as InputEventKey):
			get_viewport().set_input_as_handled()

	func _unhandled_key_input(event: InputEvent) -> void:
		if external_shortcut_routing or not is_visible_in_tree():
			return
		if not event is InputEventKey:
			return
		if event.get_instance_id() == _last_handled_event_id:
			return
		if handle_shortcut(event as InputEventKey):
			get_viewport().set_input_as_handled()

	func suspend_preview(remember_playback: bool = true) -> void:
		_was_playing_before_suspend = _preview_playing if remember_playback else false
		_preview_playing = false
		_sync_preview_play_button()
		if is_instance_valid(_preview_viewer) and _preview_viewer.has_method("release_camera"):
			_preview_viewer.release_camera()

	func resume_preview() -> void:
		if _was_playing_before_suspend and _preview_available and is_visible_in_tree():
			_preview_playing = true
			_sync_preview_play_button()
		_was_playing_before_suspend = false

	func prepare_for_reparent() -> void:
		for opt in [_target_option, _default_curve_option, _rule_from_option, _rule_to_option,
				_rule_curve_option, _cell_curve_option, _preview_char_option,
				_preview_sample_from_option, _preview_sample_to_option]:
			if is_instance_valid(opt):
				opt.get_popup().hide()
		_reclaim_dialogs()
		if is_instance_valid(_main_split):
			_saved_split_offset = _main_split.split_offset
			_has_reparent_state = true
		suspend_preview(true)

	func after_reparent() -> void:
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		size_flags_vertical = Control.SIZE_EXPAND_FILL
		if _has_reparent_state:
			_has_reparent_state = false
			if is_instance_valid(_main_split):
				_main_split.split_offset = _saved_split_offset
		resume_preview()

	func dispose() -> void:
		if _disposed:
			return
		_disposed = true
		suspend_preview(false)
		for dlg in [_open_config_dialog, _create_config_dialog, _bind_config_dialog]:
			if is_instance_valid(dlg):
				dlg.hide()
				if dlg.get_parent() != self:
					dlg.queue_free()

	# -------------------------------------------------------------------------
	# Target Discovery & Loading
	# -------------------------------------------------------------------------

	func _discover_prefab_targets() -> Array[Dictionary]:
		var results: Array[Dictionary] = []
		var paths := PackedStringArray()
		var scan_root := "res://Assets" if DirAccess.dir_exists_absolute(ProjectSettings.globalize_path("res://Assets")) else "res://"
		_scan_tscn_paths(scan_root, paths)
		paths.sort()
		var edited_root: Node = null
		if Engine.is_editor_hint() and Engine.has_singleton(&"EditorInterface"):
			var ei: Object = Engine.get_singleton(&"EditorInterface")
			if ei != null and ei.has_method(&"get_edited_scene_root"):
				edited_root = ei.call(&"get_edited_scene_root") as Node
		for scene_path in paths:
			var text := FileAccess.get_file_as_string(scene_path)
			if not text.contains("entity_prefab.gd"):
				continue
			var profile: Profile = null
			var node_path := NodePath(".")
			if is_instance_valid(edited_root) and edited_root.scene_file_path == scene_path:
				var found := _find_live_prefab_node(edited_root)
				if found != null:
					node_path = edited_root.get_path_to(found)
					profile = found.get_entity_profile() as Profile
			if profile == null:
				var scene := ResourceLoader.load(scene_path, "PackedScene") as PackedScene
				if scene == null:
					continue
				var packed_info := _extract_packed_prefab_profile(scene)
				if packed_info.is_empty():
					continue
				profile = packed_info.get("profile") as Profile
				node_path = packed_info.get("node_path", NodePath("."))
			if profile == null:
				continue
			var char_name := profile.display_name if not profile.display_name.is_empty() else scene_path.get_file().get_basename()
			var vp: VisualProfile = profile.visual_profile
			var cfg_path := ""
			if vp != null and vp.animation_blend_config != null:
				cfg_path = vp.animation_blend_config.resource_path
			var suffix := cfg_path.get_file() if not cfg_path.is_empty() else "未绑定融合表"
			results.append({
				"kind": &"prefab",
				"label": "%s (%s)" % [char_name, suffix],
				"scene_path": scene_path,
				"node_path": node_path,
				"config_path": cfg_path,
				"visual_profile": vp,
				"fsm": profile.fsm,
				"display_name": char_name,
			})
		return results

	static func _scan_tscn_paths(dir_path: String, out: PackedStringArray) -> void:
		var dir := DirAccess.open(dir_path)
		if dir == null:
			return
		dir.list_dir_begin()
		var item := dir.get_next()
		while not item.is_empty():
			if item.begins_with("."):
				item = dir.get_next()
				continue
			var full := dir_path.path_join(item)
			if dir.current_is_dir():
				if item not in ["addons", ".godot", "tests", ".git"]:
					_scan_tscn_paths(full, out)
			elif item.get_extension().to_lower() == "tscn":
				out.append(full)
			item = dir.get_next()
		dir.list_dir_end()

	static func _find_live_prefab_node(node: Node) -> Node:
		if node == null:
			return null
		if node.has_method("get_entity_profile") and node.has_method("apply_entity_profile"):
			return node
		for child in node.get_children():
			var found := _find_live_prefab_node(child)
			if found != null:
				return found
		return null

	static func _extract_packed_prefab_profile(scene: PackedScene) -> Dictionary:
		var state := scene.get_state()
		if state == null:
			return {}
		for i in range(state.get_node_count()):
			for p in range(state.get_node_property_count(i)):
				if state.get_node_property_name(i, p) == &"entity_profile":
					var val: Variant = state.get_node_property_value(i, p)
					if val is Profile:
						return {"profile": val, "node_path": state.get_node_path(i)}
		return {}

	func _add_custom_file_target(path: String, visual_profile: VisualProfile = null, fsm: Definition = null) -> void:
		_targets.append({
			"kind": &"file",
			"label": "自定义融合表 (%s)" % path.get_file(),
			"scene_path": "",
			"node_path": NodePath("."),
			"config_path": path,
			"visual_profile": visual_profile,
			"fsm": fsm,
			"display_name": path.get_file(),
		})
		_rebuild_target_option()

	func _rebuild_target_option() -> void:
		if not is_instance_valid(_target_option):
			return
		_syncing_ui = true
		_target_option.clear()
		for i in range(_targets.size()):
			_target_option.add_item(String(_targets[i].get("label", "未命名")), i)
			var cfg_path := String(_targets[i].get("config_path", ""))
			var scene_path := String(_targets[i].get("scene_path", ""))
			var tip := cfg_path if not cfg_path.is_empty() else "未绑定融合表"
			if not scene_path.is_empty():
				tip = "场景：%s\n融合表：%s" % [scene_path, tip]
			_target_option.set_item_tooltip(i, tip)
		if _selected_target_index >= 0 and _selected_target_index < _targets.size():
			_target_option.select(_selected_target_index)
		_syncing_ui = false

	func _rebuild_preview_char_option() -> void:
		if not is_instance_valid(_preview_char_option):
			return
		_syncing_ui = true
		var prev_scene := ""
		if _preview_char_option.selected >= 0 and _preview_char_option.selected < _preview_targets.size():
			prev_scene = String(_preview_targets[_preview_char_option.selected].get("scene_path", ""))
		_preview_char_option.clear()
		var restore_idx := 0
		for i in range(_preview_targets.size()):
			var entry := _preview_targets[i]
			_preview_char_option.add_item(String(entry.get("display_name", "角色")), i)
			if not prev_scene.is_empty() and String(entry.get("scene_path", "")) == prev_scene:
				restore_idx = i
		if not _preview_targets.is_empty():
			_preview_char_option.select(restore_idx)
		_syncing_ui = false

	func _on_target_selected(index: int) -> void:
		if _syncing_ui:
			return
		_select_target(index)

	func _select_target(index: int, force_disk_reload: bool = false) -> void:
		if index < 0 or index >= _targets.size():
			return
		_selected_target_index = index
		_current_target = _targets[index]
		_syncing_ui = true
		_target_option.select(index)
		_syncing_ui = false

		var kind := StringName(_current_target.get("kind", &"global"))
		_is_global_mode = (kind == &"global")
		_config_path = String(_current_target.get("config_path", ""))
		_config = null
		_selected_rule_index = -1
		_selected_pair_from = &""
		_selected_pair_to = &""

		if _is_global_mode:
			_config_path = Resolver.GLOBAL_CONFIG_PATH
			var loaded := Resolver.global_config(force_disk_reload)
			if loaded != null:
				_config = loaded
			else:
				_config = Config.new()
				_config.use_default_override = true
				_config.default_blend_seconds = Resolver.FALLBACK_SECONDS
				_config.default_blend_curve = Resolver.FALLBACK_CURVE
		elif not _config_path.is_empty() and ResourceLoader.exists(_config_path):
			var mode := ResourceLoader.CACHE_MODE_REPLACE if force_disk_reload else ResourceLoader.CACHE_MODE_REUSE
			var loaded := ResourceLoader.load(_config_path, "", mode)
			if loaded is Config:
				_config = loaded as Config
		else:
			var vp: VisualProfile = _current_target.get("visual_profile") as VisualProfile
			if vp != null and vp.animation_blend_config != null:
				_config = vp.animation_blend_config
				_config_path = _config.resource_path

		_set_dirty(false)
		_sync_unbound_banner()
		_rebuild_animation_catalog()
		_sync_default_bar()
		_rebuild_current_view()
		_sync_preview_context()
		_refresh_preview(true)

		if _config == null:
			_set_status("当前角色「%s」尚未绑定融合表，运行时将使用项目全局默认。" % String(_current_target.get("display_name", "")))
		else:
			_set_status("正在编辑：%s" % (_config_path if not _config_path.is_empty() else "项目全局默认"))

	func _sync_unbound_banner() -> void:
		var is_unbound := (not _is_global_mode) and (_config == null)
		_unbound_banner.visible = is_unbound
		if is_unbound:
			_unbound_label.text = "角色「%s」尚未绑定专属动画融合表（当前使用全局默认）。可新建并绑定 .tres 或绑定已有配置。" % String(_current_target.get("display_name", ""))
		_save_btn.disabled = (_config == null)
		_add_exact_btn.disabled = (_config == null)
		_add_any_to_btn.disabled = (_config == null)
		_add_from_any_btn.disabled = (_config == null)

	# -------------------------------------------------------------------------
	# Animation Catalog & FSM BlendSpace Key Collection
	# -------------------------------------------------------------------------

	func _rebuild_animation_catalog(force_catalog: bool = false) -> void:
		_character_animations = PackedStringArray()
		_blend_spaces_by_key.clear()
		var unique_keys := {}

		var vp: VisualProfile = _current_target.get("visual_profile") as VisualProfile
		var fsm: Definition = _current_target.get("fsm") as Definition
		if vp != null:
			var wrapper := Profile.new()
			wrapper.visual_profile = vp
			var snap := Catalog.snapshot(wrapper, force_catalog, force_catalog)
			_character_animations = PackedStringArray(snap.get("names", []))
			for anim_name in _character_animations:
				unique_keys[String(anim_name)] = true

		if fsm != null:
			for st in fsm.states:
				if st == null:
					continue
				if st.kind == State.Kind.BLEND_2D and st.blend_space != null:
					var bkey := Rule.normalize_key(st.blend_space.blend_key)
					if not bkey.is_empty():
						unique_keys[String(bkey)] = true
						_blend_spaces_by_key[bkey] = {"blend_space": st.blend_space, "clip": st.action}

		if _config != null:
			for k in _config.collect_keys():
				if not k.is_empty():
					unique_keys[k] = true

		_all_keys = PackedStringArray()
		for k in unique_keys:
			_all_keys.append(String(k))
		_all_keys.sort()

	func _on_refresh_animations_pressed() -> void:
		_rebuild_animation_catalog(true)
		_rebuild_current_view()
		_sync_preview_context()
		_refresh_preview(true)
		_set_status("已刷新动画列表（共 %d 项）。" % _all_keys.size())

	# -------------------------------------------------------------------------
	# Table Default Bar
	# -------------------------------------------------------------------------

	func _sync_default_bar() -> void:
		_syncing_ui = true
		var has_cfg := _config != null
		_default_override_check.visible = not _is_global_mode
		_default_override_check.disabled = not has_cfg
		var edit_defaults := has_cfg and (_is_global_mode or _config.use_default_override)
		if has_cfg:
			_default_override_check.set_pressed_no_signal(_config.use_default_override)
			_default_seconds_spin.set_value_no_signal(_config.default_blend_seconds)
			var cidx := _default_curve_option.get_item_index(int(_config.default_blend_curve))
			_default_curve_option.select(cidx if cidx >= 0 else 1)
			_default_custom_curve.set_curve(_config.default_custom_curve)
			_default_custom_curve.visible = (int(_config.default_blend_curve) == Rule.BlendCurve.CUSTOM)
		else:
			var g := Resolver.global_config()
			_default_override_check.set_pressed_no_signal(false)
			_default_seconds_spin.set_value_no_signal(g.default_blend_seconds if g != null else Resolver.FALLBACK_SECONDS)
			var gc := int(g.default_blend_curve) if g != null else int(Resolver.FALLBACK_CURVE)
			var gcidx := _default_curve_option.get_item_index(gc)
			_default_curve_option.select(gcidx if gcidx >= 0 else 1)
			_default_custom_curve.visible = false
		_default_seconds_spin.editable = edit_defaults
		_default_curve_option.disabled = not edit_defaults
		_default_custom_curve.set_editable(edit_defaults)
		if not has_cfg:
			_default_hint_label.text = "（未绑定角色表：穿透全局默认）"
		elif _is_global_mode:
			_default_hint_label.text = "（全局兜底默认值，始终生效）"
		elif _config.use_default_override:
			_default_hint_label.text = "（已覆写：未命中规则时使用此默认，不再穿透全局）"
		else:
			var g := Resolver.global_config()
			var gsec := g.default_blend_seconds if g != null else Resolver.FALLBACK_SECONDS
			var gcurve := Rule.curve_name(int(g.default_blend_curve)) if g != null else Rule.curve_name(int(Resolver.FALLBACK_CURVE))
			_default_hint_label.text = "（未覆写：未命中时穿透全局 %.2fs · %s）" % [gsec, gcurve]
		_syncing_ui = false

	func _on_default_override_toggled(pressed: bool) -> void:
		if _syncing_ui or _config == null or _is_global_mode:
			return
		_config.use_default_override = pressed
		_mark_config_modified()
		_sync_default_bar()
		if _view_mode == VIEW_MATRIX:
			_rebuild_matrix()
			_sync_cell_inspector()
		_refresh_preview(false)

	func _on_default_seconds_changed(value: float) -> void:
		if _syncing_ui or _config == null:
			return
		_config.default_blend_seconds = maxf(0.0, value)
		_mark_config_modified()
		if _view_mode == VIEW_MATRIX:
			_rebuild_matrix()
			_sync_cell_inspector()
		_refresh_preview(false)

	func _on_default_curve_selected(index: int) -> void:
		if _syncing_ui or _config == null:
			return
		var curve_id := _default_curve_option.get_item_id(index)
		_config.default_blend_curve = curve_id as Rule.BlendCurve
		if curve_id == Rule.BlendCurve.CUSTOM and _config.default_custom_curve == null:
			_config.default_custom_curve = _CustomCurveWidget.make_default_curve()
		_mark_config_modified()
		_sync_default_bar()
		if _view_mode == VIEW_MATRIX:
			_rebuild_matrix()
			_sync_cell_inspector()
		_refresh_preview(false)

	func _on_default_custom_curve_modified(curve: Curve) -> void:
		if _syncing_ui or _config == null:
			return
		_config.default_custom_curve = curve
		_mark_config_modified()
		_refresh_preview(false)

	# -------------------------------------------------------------------------
	# View Mode & Search
	# -------------------------------------------------------------------------

	func _sync_view_mode_ui() -> void:
		var is_list := (_view_mode == VIEW_LIST)
		_list_mode_btn.set_pressed_no_signal(is_list)
		_matrix_mode_btn.set_pressed_no_signal(not is_list)
		_list_mode_btn.theme_type_variation = "TimelinePrimaryButton" if is_list else "ToolbarButton"
		_matrix_mode_btn.theme_type_variation = "TimelinePrimaryButton" if not is_list else "ToolbarButton"
		_list_view_root.visible = is_list
		_matrix_view_root.visible = not is_list

	func _on_search_changed(text: String) -> void:
		_search_text = text.strip_edges().to_lower()
		_rebuild_current_view()

	func _rebuild_current_view() -> void:
		if _view_mode == VIEW_MATRIX:
			_rebuild_matrix()
			_sync_cell_inspector()
		else:
			_rebuild_rule_tree()
			_sync_rule_editor()

	# -------------------------------------------------------------------------
	# View 1: Rule List
	# -------------------------------------------------------------------------

	func _rule_type_label(rule: Rule) -> String:
		var wf := rule.is_wildcard_from()
		var wt := rule.is_wildcard_to()
		if not wf and not wt:
			return "精确"
		if wf and not wt:
			return "任意进入"
		if not wf and wt:
			return "任意离开"
		return "全局通配"

	func _key_display(key: StringName) -> String:
		var n := Rule.normalize_key(key)
		return "* (任意)" if n.is_empty() else String(n)

	func _rebuild_rule_tree(fallback_visible_row: int = -1) -> void:
		_rule_tree.clear()
		var root := _rule_tree.create_item()
		if _config == null:
			_delete_rule_btn.disabled = true
			return
		var visible_items: Array[TreeItem] = []
		var selected_item: TreeItem = null
		for i in range(_config.rules.size()):
			var rule := _config.rules[i]
			if rule == null:
				continue
			var from_disp := _key_display(rule.from_key)
			var to_disp := _key_display(rule.to_key)
			var type_lbl := _rule_type_label(rule)
			if not _search_text.is_empty():
				var hay := ("%s %s %s" % [from_disp, to_disp, type_lbl]).to_lower()
				if not hay.contains(_search_text):
					continue
			var item := _rule_tree.create_item(root)
			item.set_text(0, from_disp)
			item.set_text(1, to_disp)
			item.set_text(2, type_lbl)
			item.set_text(3, "%.2fs" % rule.blend_seconds)
			item.set_text(4, Rule.curve_name(int(rule.blend_curve)))
			item.set_metadata(0, i)
			if rule.is_wildcard_from() or rule.is_wildcard_to():
				item.set_custom_color(2, WorkspaceTheme.AMBER)
			else:
				item.set_custom_color(2, WorkspaceTheme.ACCENT_GLOW)
			visible_items.append(item)
			if i == _selected_rule_index:
				selected_item = item
		if selected_item == null and fallback_visible_row >= 0:
			if not visible_items.is_empty():
				var row_idx := clampi(fallback_visible_row, 0, visible_items.size() - 1)
				selected_item = visible_items[row_idx]
				_selected_rule_index = int(selected_item.get_metadata(0))
			else:
				_selected_rule_index = -1
		if selected_item != null:
			_syncing_ui = true
			selected_item.select(0)
			_rule_tree.ensure_cursor_is_visible()
			_syncing_ui = false
		_delete_rule_btn.disabled = (_selected_rule_index < 0 or _selected_rule_index >= _config.rules.size())

	func _on_rule_tree_selected() -> void:
		if _syncing_ui or _config == null:
			return
		var item := _rule_tree.get_selected()
		if item == null:
			_selected_rule_index = -1
		else:
			_selected_rule_index = int(item.get_metadata(0))
			if _selected_rule_index >= 0 and _selected_rule_index < _config.rules.size():
				var rule := _config.rules[_selected_rule_index]
				if rule != null:
					_selected_pair_from = rule.normalized_from_key()
					_selected_pair_to = rule.normalized_to_key()
		_delete_rule_btn.disabled = (_selected_rule_index < 0 or _selected_rule_index >= _config.rules.size())
		_sync_rule_editor()
		_refresh_preview(true)

	func _sync_rule_editor() -> void:
		_syncing_ui = true
		var has_rule := (_config != null and _selected_rule_index >= 0 and _selected_rule_index < _config.rules.size() and _config.rules[_selected_rule_index] != null)
		_rule_editor_card.visible = (_config != null)
		_rule_from_option.disabled = not has_rule
		_rule_from_edit.editable = has_rule
		_rule_to_option.disabled = not has_rule
		_rule_to_edit.editable = has_rule
		_rule_seconds_spin.editable = has_rule
		_rule_curve_option.disabled = not has_rule
		_rule_custom_curve.set_editable(has_rule)
		_rule_duplicate_panel.visible = false

		_populate_rule_key_options()

		if not has_rule:
			_rule_from_edit.text = ""
			_rule_to_edit.text = ""
			_rule_seconds_spin.set_value_no_signal(0.1)
			_rule_curve_option.select(1)
			_rule_custom_curve.visible = false
			_syncing_ui = false
			return

		var rule := _config.rules[_selected_rule_index]
		var fn := rule.normalized_from_key()
		var tn := rule.normalized_to_key()
		_select_key_in_option(_rule_from_option, fn)
		_select_key_in_option(_rule_to_option, tn)
		_rule_from_edit.text = "*" if fn.is_empty() else String(fn)
		_rule_to_edit.text = "*" if tn.is_empty() else String(tn)
		_rule_seconds_spin.set_value_no_signal(rule.blend_seconds)
		var cidx := _rule_curve_option.get_item_index(int(rule.blend_curve))
		_rule_curve_option.select(cidx if cidx >= 0 else 1)
		_rule_custom_curve.set_curve(rule.custom_curve)
		_rule_custom_curve.visible = (int(rule.blend_curve) == Rule.BlendCurve.CUSTOM)

		_sync_duplicate_warning()
		_syncing_ui = false

	func _populate_rule_key_options() -> void:
		_rule_editor_keys.clear()
		_rule_editor_keys.append(&"")
		for k in _all_keys:
			_rule_editor_keys.append(StringName(k))
		for opt in [_rule_from_option, _rule_to_option]:
			opt.clear()
			opt.add_item("* (任意)", 0)
			for i in range(1, _rule_editor_keys.size()):
				var key := _rule_editor_keys[i]
				var suffix := " [2D混合]" if _blend_spaces_by_key.has(key) else ""
				opt.add_item(String(key) + suffix, i)

	func _select_key_in_option(opt: OptionButton, key: StringName) -> void:
		var idx := _rule_editor_keys.find(key)
		if idx >= 0:
			opt.select(idx)
		else:
			opt.add_item(String(key) + " (自定义)", opt.item_count)
			opt.select(opt.item_count - 1)

	func _sync_duplicate_warning() -> void:
		if _config == null or _selected_rule_index < 0 or _selected_rule_index >= _config.rules.size():
			_rule_duplicate_panel.visible = false
			return
		var current := _config.rules[_selected_rule_index]
		if current == null:
			_rule_duplicate_panel.visible = false
			return
		var fn := current.normalized_from_key()
		var tn := current.normalized_to_key()
		var count := 0
		for r in _config.rules:
			if r != null and r.normalized_from_key() == fn and r.normalized_to_key() == tn:
				count += 1
		if count > 1:
			_rule_duplicate_label.text = "警告：存在 %d 条重复的规则「%s → %s」，保存前请删除或修改重复项。" % [count, _key_display(fn), _key_display(tn)]
			_rule_duplicate_panel.visible = true
		else:
			_rule_duplicate_panel.visible = false

	func _add_new_rule(mode: StringName) -> void:
		if _config == null:
			return
		var rule := Rule.new()
		var first_key := StringName(_all_keys[0]) if not _all_keys.is_empty() else &""
		var second_key := StringName(_all_keys[1]) if _all_keys.size() > 1 else first_key
		match mode:
			&"exact":
				rule.from_key = first_key
				rule.to_key = second_key
			&"any_to":
				rule.from_key = &""
				rule.to_key = first_key
			&"from_any":
				rule.from_key = first_key
				rule.to_key = &""
		rule.blend_seconds = 0.2
		rule.blend_curve = Rule.BlendCurve.SMOOTH
		_config.rules.append(rule)
		_selected_rule_index = _config.rules.size() - 1
		_selected_pair_from = rule.normalized_from_key()
		_selected_pair_to = rule.normalized_to_key()
		_mark_config_modified()
		_rebuild_animation_catalog()
		_rebuild_rule_tree()
		_sync_rule_editor()
		_refresh_preview(true)

	func _visible_row_index_for_rule(rule_index: int) -> int:
		var root := _rule_tree.get_root()
		if root == null:
			return -1
		var row := 0
		var child := root.get_first_child()
		while child != null:
			if int(child.get_metadata(0)) == rule_index:
				return row
			row += 1
			child = child.get_next()
		return -1

	func _delete_selected_rule() -> void:
		if _config == null or _selected_rule_index < 0 or _selected_rule_index >= _config.rules.size():
			return
		var prev_visible_row := _visible_row_index_for_rule(_selected_rule_index)
		_config.rules.remove_at(_selected_rule_index)
		_selected_rule_index = mini(_selected_rule_index, _config.rules.size() - 1)
		_mark_config_modified()
		_rebuild_rule_tree(prev_visible_row if prev_visible_row >= 0 else _selected_rule_index)
		if _selected_rule_index >= 0 and _selected_rule_index < _config.rules.size() and _config.rules[_selected_rule_index] != null:
			_selected_pair_from = _config.rules[_selected_rule_index].normalized_from_key()
			_selected_pair_to = _config.rules[_selected_rule_index].normalized_to_key()
		else:
			_selected_pair_from = &""
			_selected_pair_to = &""
		_sync_rule_editor()
		_refresh_preview(true)

	func _on_rule_key_option_selected(is_from: bool, index: int) -> void:
		if _syncing_ui or _config == null or _selected_rule_index < 0 or _selected_rule_index >= _config.rules.size():
			return
		if index < 0 or index >= _rule_editor_keys.size():
			return
		var key := _rule_editor_keys[index]
		_apply_rule_key(is_from, key)

	func _on_rule_key_text_committed(is_from: bool, text: String) -> void:
		if _syncing_ui or _config == null or _selected_rule_index < 0 or _selected_rule_index >= _config.rules.size():
			return
		var key := Rule.normalize_key(StringName(text))
		_apply_rule_key(is_from, key)

	func _apply_rule_key(is_from: bool, key: StringName) -> void:
		var rule := _config.rules[_selected_rule_index]
		if rule == null:
			return
		if is_from:
			if rule.normalized_from_key() == key:
				return
			rule.from_key = key
			_selected_pair_from = key
		else:
			if rule.normalized_to_key() == key:
				return
			rule.to_key = key
			_selected_pair_to = key
		_mark_config_modified()
		_rebuild_animation_catalog()
		_rebuild_rule_tree()
		_sync_rule_editor()
		_refresh_preview(true)

	func _on_rule_seconds_changed(value: float) -> void:
		if _syncing_ui or _config == null or _selected_rule_index < 0 or _selected_rule_index >= _config.rules.size():
			return
		var rule := _config.rules[_selected_rule_index]
		if rule == null:
			return
		rule.blend_seconds = maxf(0.0, value)
		_mark_config_modified()
		_rebuild_rule_tree()
		_refresh_preview(false)

	func _on_rule_curve_selected(index: int) -> void:
		if _syncing_ui or _config == null or _selected_rule_index < 0 or _selected_rule_index >= _config.rules.size():
			return
		var rule := _config.rules[_selected_rule_index]
		if rule == null:
			return
		var curve_id := _rule_curve_option.get_item_id(index)
		rule.blend_curve = curve_id as Rule.BlendCurve
		if curve_id == Rule.BlendCurve.CUSTOM and rule.custom_curve == null:
			rule.custom_curve = _CustomCurveWidget.make_default_curve()
		_mark_config_modified()
		_rebuild_rule_tree()
		_sync_rule_editor()
		_refresh_preview(false)

	func _on_rule_custom_curve_modified(curve: Curve) -> void:
		if _syncing_ui or _config == null or _selected_rule_index < 0 or _selected_rule_index >= _config.rules.size():
			return
		var rule := _config.rules[_selected_rule_index]
		if rule == null:
			return
		rule.custom_curve = curve
		_mark_config_modified()
		_refresh_preview(false)

	# -------------------------------------------------------------------------
	# View 2: N×N Matrix
	# -------------------------------------------------------------------------

	func _short_source_tag(source: StringName) -> String:
		match source:
			&"table_exact": return "精确"
			&"table_any_to": return "*→B"
			&"table_from_any": return "A→*"
			&"table_any_any": return "*→*"
			&"table_default": return "表默认"
			&"global_exact": return "全局精确"
			&"global_any_to": return "全局*→B"
			&"global_from_any": return "全局A→*"
			&"global_any_any": return "全局*→*"
			&"global_default": return "全局"
			&"builtin_default": return "内置"
		return ""

	func _short_key_name(key: StringName) -> String:
		if key.is_empty():
			return "* (任意)"
		var s := String(key)
		var slash := s.rfind("/")
		if slash >= 0 and slash < s.length() - 1:
			var left := s.left(slash)
			var right := s.substr(slash + 1)
			if left == right:
				return right
		return s

	func _matrix_keys() -> Array[StringName]:
		var keys: Array[StringName] = [&""]
		for k in _all_keys:
			if _search_text.is_empty() or k.to_lower().contains(_search_text):
				keys.append(StringName(k))
		return keys

	func _rebuild_matrix() -> void:
		for child in _matrix_grid.get_children():
			_matrix_grid.remove_child(child)
			child.queue_free()
		_matrix_cells.clear()

		var keys := _matrix_keys()
		var has_keys := keys.size() > 1 or (_config != null and not _config.rules.is_empty())
		_matrix_scroll.visible = has_keys
		_matrix_empty_label.visible = not has_keys
		if not has_keys:
			return

		_matrix_grid.columns = keys.size() + 1

		# Corner header
		var corner := Label.new()
		corner.text = "From ↓ \\ To →"
		corner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		corner.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		corner.theme_type_variation = "TimelineMutedLabel"
		corner.custom_minimum_size = Vector2(118, 34)
		_matrix_grid.add_child(corner)

		# Column headers (To)
		for to_key in keys:
			var col_hdr := PanelContainer.new()
			col_hdr.custom_minimum_size = Vector2(88, 34)
			col_hdr.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.HEADER, WorkspaceTheme.BORDER_SUBTLE, 3, Vector2(4, 3)))
			var lbl := Label.new()
			lbl.text = _short_key_name(to_key)
			lbl.tooltip_text = "目标 (To): %s" % _key_display(to_key)
			lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			lbl.add_theme_font_size_override("font_size", 11)
			col_hdr.add_child(lbl)
			_matrix_grid.add_child(col_hdr)

		# Rows (From)
		for from_key in keys:
			var row_hdr := PanelContainer.new()
			row_hdr.custom_minimum_size = Vector2(118, 42)
			row_hdr.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.HEADER, WorkspaceTheme.BORDER_SUBTLE, 3, Vector2(6, 3)))
			var rlbl := Label.new()
			rlbl.text = _short_key_name(from_key)
			rlbl.tooltip_text = "源 (From): %s" % _key_display(from_key)
			rlbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			rlbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			rlbl.add_theme_font_size_override("font_size", 11)
			row_hdr.add_child(rlbl)
			_matrix_grid.add_child(row_hdr)

			for to_key in keys:
				var cell_btn := Button.new()
				cell_btn.custom_minimum_size = Vector2(88, 42)
				cell_btn.focus_mode = Control.FOCUS_NONE
				cell_btn.add_theme_font_size_override("font_size", 11)
				_style_matrix_cell(cell_btn, from_key, to_key)
				cell_btn.pressed.connect(_on_matrix_cell_clicked.bind(from_key, to_key))
				_matrix_grid.add_child(cell_btn)
				_matrix_cells[_pair_key(from_key, to_key)] = cell_btn

	func _style_matrix_cell(btn: Button, from_key: StringName, to_key: StringName) -> void:
		var explicit: Rule = _config.find_rule(from_key, to_key) if _config != null else null
		var resolved := _resolve_for_current(from_key, to_key)
		var is_selected := (from_key == _selected_pair_from and to_key == _selected_pair_to)
		var sec := float(resolved.get("blend_seconds", Resolver.FALLBACK_SECONDS))
		var curve_mode := int(resolved.get("blend_curve", Resolver.FALLBACK_CURVE))
		var curve_lbl := Rule.curve_name(curve_mode)
		var src_label := String(resolved.get("source_label", ""))
		var src_tag := _short_source_tag(StringName(resolved.get("source", &"")))

		if explicit != null:
			btn.text = "%.2fs\n%s" % [explicit.blend_seconds, Rule.curve_name(int(explicit.blend_curve))]
			var bg := Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.34 if is_selected else 0.22)
			var border := WorkspaceTheme.ACCENT_GLOW if is_selected else Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.65)
			btn.add_theme_stylebox_override("normal", WorkspaceTheme.surface(bg, border, 4, Vector2(4, 2), 2 if is_selected else 1))
			btn.add_theme_stylebox_override("hover", WorkspaceTheme.surface(Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.38), WorkspaceTheme.ACCENT_GLOW, 4, Vector2(4, 2)))
			btn.add_theme_color_override("font_color", Color("ffffff"))
		else:
			btn.text = "%.2fs\n%s" % [sec, src_tag]
			var bg := WorkspaceTheme.SURFACE_ELEVATED if is_selected else WorkspaceTheme.BG_DEEP
			var border := WorkspaceTheme.ACCENT if is_selected else WorkspaceTheme.BORDER_SUBTLE
			btn.add_theme_stylebox_override("normal", WorkspaceTheme.surface(bg, border, 4, Vector2(4, 2), 2 if is_selected else 1))
			btn.add_theme_stylebox_override("hover", WorkspaceTheme.surface(WorkspaceTheme.SURFACE, WorkspaceTheme.BORDER_STRONG, 4, Vector2(4, 2)))
			btn.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY if is_selected else WorkspaceTheme.MUTED)

		btn.tooltip_text = "%s → %s\n生效：%.3fs · %s\n来源：%s%s" % [
			_key_display(from_key),
			_key_display(to_key),
			sec,
			curve_lbl,
			src_label,
			"\n（已配置专属显式规则）" if explicit != null else "\n（继承值；点击可创建专属规则）",
		]

	func _on_matrix_cell_clicked(from_key: StringName, to_key: StringName) -> void:
		var prev_pair := _pair_key(_selected_pair_from, _selected_pair_to)
		_selected_pair_from = from_key
		_selected_pair_to = to_key
		_selected_rule_index = _find_rule_index(from_key, to_key)
		if _matrix_cells.has(prev_pair) and is_instance_valid(_matrix_cells[prev_pair]):
			var parts := prev_pair.split("||")
			if parts.size() == 2:
				_style_matrix_cell(_matrix_cells[prev_pair], StringName(parts[0]), StringName(parts[1]))
		var next_pair := _pair_key(from_key, to_key)
		if _matrix_cells.has(next_pair) and is_instance_valid(_matrix_cells[next_pair]):
			_style_matrix_cell(_matrix_cells[next_pair], from_key, to_key)
		_sync_cell_inspector()
		_refresh_preview(true)

	func _sync_cell_inspector() -> void:
		_syncing_ui = true
		var has_cfg := (_config != null)
		var explicit: Rule = _config.find_rule(_selected_pair_from, _selected_pair_to) if has_cfg else null
		var resolved := _resolve_for_current(_selected_pair_from, _selected_pair_to)
		var sec := float(resolved.get("blend_seconds", Resolver.FALLBACK_SECONDS))
		var curve_mode := int(resolved.get("blend_curve", Resolver.FALLBACK_CURVE))
		var custom_c: Curve = resolved.get("custom_curve", null) as Curve

		_cell_title_label.text = "%s  →  %s" % [_key_display(_selected_pair_from), _key_display(_selected_pair_to)]
		_cell_source_label.text = "来源：%s" % String(resolved.get("source_label", ""))
		_cell_seconds_spin.editable = has_cfg
		_cell_curve_option.disabled = not has_cfg
		_cell_seconds_spin.set_value_no_signal(explicit.blend_seconds if explicit != null else sec)
		var display_curve := int(explicit.blend_curve) if explicit != null else curve_mode
		var cidx := _cell_curve_option.get_item_index(display_curve)
		_cell_curve_option.select(cidx if cidx >= 0 else 1)
		_cell_custom_curve.set_curve(explicit.custom_curve if explicit != null else custom_c)
		_cell_custom_curve.visible = (display_curve == Rule.BlendCurve.CUSTOM)
		_cell_custom_curve.set_editable(has_cfg)
		_cell_create_btn.visible = has_cfg and (explicit == null)
		_cell_delete_btn.visible = has_cfg and (explicit != null)
		_syncing_ui = false

	func _ensure_cell_explicit_rule() -> Rule:
		if _config == null:
			return null
		var existing := _config.find_rule(_selected_pair_from, _selected_pair_to)
		if existing != null:
			return existing
		var resolved := _resolve_for_current(_selected_pair_from, _selected_pair_to)
		var created := _config.set_rule(
			_selected_pair_from,
			_selected_pair_to,
			float(resolved.get("blend_seconds", Resolver.FALLBACK_SECONDS)),
			int(resolved.get("blend_curve", Resolver.FALLBACK_CURVE)),
			resolved.get("custom_curve", null) as Curve
		)
		_selected_rule_index = _find_rule_index(_selected_pair_from, _selected_pair_to)
		return created

	func _on_cell_create_rule_pressed() -> void:
		if _config == null:
			return
		_ensure_cell_explicit_rule()
		_mark_config_modified()
		_refresh_matrix_styles()
		_sync_cell_inspector()
		_refresh_preview(false)

	func _on_cell_delete_rule_pressed() -> void:
		if _config == null:
			return
		if _config.remove_rule(_selected_pair_from, _selected_pair_to):
			_selected_rule_index = -1
			_mark_config_modified()
			_refresh_matrix_styles()
			_sync_cell_inspector()
			_refresh_preview(false)

	func _on_cell_seconds_changed(value: float) -> void:
		if _syncing_ui or _config == null:
			return
		var rule := _ensure_cell_explicit_rule()
		if rule == null:
			return
		rule.blend_seconds = maxf(0.0, value)
		_mark_config_modified()
		_refresh_matrix_styles()
		_sync_cell_inspector()
		_refresh_preview(false)

	func _on_cell_curve_selected(index: int) -> void:
		if _syncing_ui or _config == null:
			return
		var rule := _ensure_cell_explicit_rule()
		if rule == null:
			return
		var curve_id := _cell_curve_option.get_item_id(index)
		rule.blend_curve = curve_id as Rule.BlendCurve
		if curve_id == Rule.BlendCurve.CUSTOM and rule.custom_curve == null:
			rule.custom_curve = _CustomCurveWidget.make_default_curve()
		_mark_config_modified()
		_refresh_matrix_styles()
		_sync_cell_inspector()
		_refresh_preview(false)

	func _on_cell_custom_curve_modified(curve: Curve) -> void:
		if _syncing_ui or _config == null:
			return
		var rule := _ensure_cell_explicit_rule()
		if rule == null:
			return
		rule.custom_curve = curve
		_mark_config_modified()
		_refresh_preview(false)

	func _refresh_matrix_styles() -> void:
		for pkey in _matrix_cells:
			var btn: Button = _matrix_cells[pkey]
			if not is_instance_valid(btn):
				continue
			var parts := String(pkey).split("||")
			if parts.size() == 2:
				_style_matrix_cell(btn, StringName(parts[0]), StringName(parts[1]))

	# -------------------------------------------------------------------------
	# Right Pane: 3D Live Blend Preview
	# -------------------------------------------------------------------------

	func _sync_preview_context() -> void:
		var target_vp: VisualProfile = _current_target.get("visual_profile") as VisualProfile
		var target_fsm: Definition = _current_target.get("fsm") as Definition
		if target_vp != null and target_vp.visual_scene != null:
			_preview_char_row.visible = false
			_preview_visual = target_vp
			_preview_fsm = target_fsm
		else:
			_preview_char_row.visible = not _preview_targets.is_empty()
			if not _preview_targets.is_empty():
				var idx := clampi(_preview_char_option.selected, 0, _preview_targets.size() - 1)
				_preview_visual = _preview_targets[idx].get("visual_profile") as VisualProfile
				_preview_fsm = _preview_targets[idx].get("fsm") as Definition
			else:
				_preview_visual = null
				_preview_fsm = null
		_rebuild_preview_sample_options()

	func _on_preview_character_selected(index: int) -> void:
		if _syncing_ui or index < 0 or index >= _preview_targets.size():
			return
		_preview_visual = _preview_targets[index].get("visual_profile") as VisualProfile
		_preview_fsm = _preview_targets[index].get("fsm") as Definition
		_rebuild_preview_sample_options()
		_refresh_preview(true)

	func _rebuild_preview_sample_options() -> void:
		_preview_sample_keys.clear()
		var unique := {}
		if _preview_visual != null:
			var wrapper := Profile.new()
			wrapper.visual_profile = _preview_visual
			var snap := Catalog.snapshot(wrapper)
			for n in snap.get("names", []):
				unique[String(n)] = true
		if _preview_fsm != null:
			for st in _preview_fsm.states:
				if st != null and st.kind == State.Kind.BLEND_2D and st.blend_space != null:
					var bk := Rule.normalize_key(st.blend_space.blend_key)
					if not bk.is_empty():
						unique[String(bk)] = true
		var sorted := PackedStringArray()
		for k in unique:
			sorted.append(String(k))
		sorted.sort()
		for k in sorted:
			_preview_sample_keys.append(StringName(k))

		_syncing_ui = true
		_preview_sample_from_option.clear()
		_preview_sample_to_option.clear()
		for i in range(_preview_sample_keys.size()):
			var k := _preview_sample_keys[i]
			_preview_sample_from_option.add_item(_short_key_name(k), i)
			_preview_sample_to_option.add_item(_short_key_name(k), i)
		if not _preview_sample_keys.is_empty():
			if _preview_sample_from.is_empty() or not _preview_sample_keys.has(_preview_sample_from):
				_preview_sample_from = _preview_sample_keys[0]
			if _preview_sample_to.is_empty() or not _preview_sample_keys.has(_preview_sample_to):
				_preview_sample_to = _preview_sample_keys[mini(1, _preview_sample_keys.size() - 1)]
			_preview_sample_from_option.select(_preview_sample_keys.find(_preview_sample_from))
			_preview_sample_to_option.select(_preview_sample_keys.find(_preview_sample_to))
		_syncing_ui = false

	func _on_preview_sample_changed(_index: int) -> void:
		if _syncing_ui:
			return
		var fi := _preview_sample_from_option.selected
		var ti := _preview_sample_to_option.selected
		if fi >= 0 and fi < _preview_sample_keys.size():
			_preview_sample_from = _preview_sample_keys[fi]
		if ti >= 0 and ti < _preview_sample_keys.size():
			_preview_sample_to = _preview_sample_keys[ti]
		_refresh_preview(true)

	func _ensure_preview_viewer() -> void:
		if is_instance_valid(_preview_viewer):
			return
		_preview_viewer = Preview.new()
		_preview_viewer.minimum_view_size = Vector2(220, 190)
		_preview_viewer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_preview_viewer.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_preview_viewport_host.add_child(_preview_viewer)
		if _preview_viewer.has_method("set_compact_mode"):
			_preview_viewer.set_compact_mode(true)
		if is_instance_valid(_preview_viewer._label):
			_preview_viewer._label.hide()
		if is_instance_valid(_preview_viewer._play_button):
			_preview_viewer._play_button.hide()

	func _find_preview_blend_space(key: StringName) -> Dictionary:
		if _preview_fsm == null or key.is_empty():
			return {}
		for st in _preview_fsm.states:
			if st != null and st.kind == State.Kind.BLEND_2D and st.blend_space != null:
				if Rule.normalize_key(st.blend_space.blend_key) == key:
					return {"blend_space": st.blend_space, "clip": st.action}
		return {}

	func _make_preview_clip(key: StringName, player: AnimationPlayer) -> Dictionary:
		var bs_info := _find_preview_blend_space(key)
		if not bs_info.is_empty():
			var bs: BlendSpace = bs_info.get("blend_space") as BlendSpace
			var existing_clip: Clip = bs_info.get("clip") as Clip
			if existing_clip != null and existing_clip.total_frames > 0 and existing_clip.frames_per_second > 0.0:
				return {"clip": existing_clip, "blend_space": bs}
			var synth := Clip.new()
			synth.id = StringName("_preview_bs_" + String(key))
			var synth_fps := Clip.default_frames_per_second()
			synth.frames_per_second = synth_fps
			var anim_len := 1.0
			if bs != null and not bs.points.is_empty() and bs.points[0] != null and player.has_animation(bs.points[0].animation_name):
				anim_len = maxf(player.get_animation(bs.points[0].animation_name).length, 0.25)
			synth.total_frames = maxi(1, roundi(anim_len * synth_fps))
			synth.looping = true
			return {"clip": synth, "blend_space": bs}
		if key.is_empty() or player == null or not player.has_animation(key):
			return {}
		var anim := player.get_animation(key)
		var clip_fps := Clip.default_frames_per_second()
		var clip := Clip.new()
		clip.id = StringName("_preview_" + String(key))
		clip.animation_name = key
		clip.frames_per_second = clip_fps
		clip.total_frames = maxi(1, roundi(maxf(anim.length, 0.1) * clip_fps))
		clip.looping = true
		clip.speed = 1.0
		return {"clip": clip, "blend_space": null}

	func _refresh_preview(reset_playhead: bool = false) -> void:
		var effective_from := _selected_pair_from
		var effective_to := _selected_pair_to
		var needs_sample := effective_from.is_empty() or effective_to.is_empty()
		_preview_sample_row.visible = needs_sample and not _preview_sample_keys.is_empty()
		if effective_from.is_empty():
			effective_from = _preview_sample_from
		if effective_to.is_empty():
			effective_to = _preview_sample_to

		_preview_resolved = _resolve_for_current(effective_from, effective_to)
		var sec := float(_preview_resolved.get("blend_seconds", Resolver.FALLBACK_SECONDS))
		var curve_mode := int(_preview_resolved.get("blend_curve", Resolver.FALLBACK_CURVE))
		var src_label := String(_preview_resolved.get("source_label", ""))
		_preview_resolved_label.text = "%s → %s\n融合：%.2fs · %s  |  来源：%s" % [
			_key_display(effective_from),
			_key_display(effective_to),
			sec,
			Rule.curve_name(curve_mode),
			src_label,
		]

		if _preview_visual == null or _preview_visual.visual_scene == null:
			_set_preview_unavailable("未找到带 3D 模型的预览角色。")
			return
		if effective_from.is_empty() or effective_to.is_empty():
			_set_preview_unavailable("请选择具体的源动画与目标动画以预览融合。")
			return

		_ensure_preview_viewer()
		if _preview_profile_wrapper == null or _preview_profile_wrapper.visual_profile != _preview_visual:
			_preview_profile_wrapper = Profile.new()
			_preview_profile_wrapper.visual_profile = _preview_visual
			_preview_viewer.set_entity_profile(_preview_profile_wrapper)
		if not _preview_viewer.ensure_rig_for_clip(null):
			_set_preview_unavailable("预览骨架初始化失败，请检查角色模型与动画源。")
			return
		var rig: Node3D = _preview_viewer.rig
		if not is_instance_valid(rig) or not is_instance_valid(rig.adapter) or not is_instance_valid(rig.player):
			_set_preview_unavailable("当前角色缺少 Skeleton3D 或 AnimationPlayer。")
			return

		var src_pack := _make_preview_clip(effective_from, rig.player)
		var dst_pack := _make_preview_clip(effective_to, rig.player)
		if src_pack.is_empty() or dst_pack.is_empty():
			_set_preview_unavailable("预览角色中未找到动画「%s」或「%s」。" % [String(effective_from), String(effective_to)])
			return

		_preview_source_clip = src_pack.get("clip") as Clip
		_preview_source_space = src_pack.get("blend_space") as BlendSpace
		_preview_target_clip = dst_pack.get("clip") as Clip
		_preview_target_space = dst_pack.get("blend_space") as BlendSpace

		var val_errs: PackedStringArray = rig.adapter.validate_clip(_preview_source_clip, _preview_source_space)
		val_errs.append_array(rig.adapter.validate_clip(_preview_target_clip, _preview_target_space))
		if not val_errs.is_empty():
			_set_preview_unavailable("预览动画校验失败：\n" + "\n".join(val_errs))
			return

		_preview_available = true
		_preview_unavailable_label.visible = false
		_preview_viewer.visible = true
		_preview_play_btn.disabled = false
		_preview_scrubber.editable = true
		_preview_source_frame_slider.editable = true
		_preview_source_frame_slider.max_value = float(maxi(1, _preview_source_clip.total_frames))
		_preview_source_frame = clampf(_preview_source_frame, 0.0, float(_preview_source_clip.total_frames))
		_preview_source_frame_slider.set_value_no_signal(_preview_source_frame)
		_preview_source_frame_value.text = "%d 帧" % roundi(_preview_source_frame)

		_preview_duration = maxf(_preview_target_clip.duration_seconds(), maxf(sec, 0.1))
		_preview_scrubber.max_value = _preview_duration
		_sync_preview_coords()
		_seed_preview_pose()
		if reset_playhead:
			_preview_elapsed = 0.0
		_seek_preview(_preview_elapsed)

	func _set_preview_unavailable(message: String) -> void:
		_preview_available = false
		_preview_playing = false
		_sync_preview_play_button()
		_preview_unavailable_label.text = message
		_preview_unavailable_label.visible = true
		if is_instance_valid(_preview_viewer):
			_preview_viewer.visible = false
		_preview_coord_row.visible = false
		_preview_play_btn.disabled = true
		_preview_scrubber.editable = false
		_preview_source_frame_slider.editable = false
		_preview_progress_bar.value = 0.0
		_preview_progress_label.text = "—"

	func _sync_preview_coords() -> void:
		_preview_source_pos = _clamp_space_pos(_preview_source_space, _preview_source_pos)
		_preview_target_pos = _clamp_space_pos(_preview_target_space, _preview_target_pos)
		_preview_coord_row.visible = (_preview_source_space != null or _preview_target_space != null)
		for pair in [
			[_preview_source_canvas, _preview_source_space, _preview_source_pos],
			[_preview_target_canvas, _preview_target_space, _preview_target_pos],
		]:
			var pad: Control = pair[0]
			var sp: BlendSpace = pair[1]
			pad.get_parent().visible = (sp != null)
			pad.blend_space = sp
			pad.preview_position = pair[2]
			pad.queue_redraw()

	func _clamp_space_pos(space: BlendSpace, pos: Vector2) -> Vector2:
		if space == null:
			return pos
		var actual: Variant = space.read_position({space.x_parameter: pos.x, space.y_parameter: pos.y})
		return actual if actual is Vector2 else Vector2.ZERO

	func _space_params(space: BlendSpace, pos: Vector2) -> Dictionary:
		return {space.x_parameter: pos.x, space.y_parameter: pos.y} if space != null else {}

	func _seed_preview_pose() -> void:
		if not _preview_available or not is_instance_valid(_preview_viewer) or not is_instance_valid(_preview_viewer.rig):
			return
		var adapter: Node = _preview_viewer.rig.adapter
		if not is_instance_valid(adapter):
			return
		var src_params := _space_params(_preview_source_space, _preview_source_pos)
		var dst_params := _space_params(_preview_target_space, _preview_target_pos)
		adapter.begin_action(_preview_source_clip, _preview_source_space, src_params, {}, false)
		adapter.sample(_preview_source_frame, _preview_source_frame / _preview_source_clip.frames_per_second, src_params)
		var override := {
			"blend_seconds": float(_preview_resolved.get("blend_seconds", Resolver.FALLBACK_SECONDS)),
			"blend_curve": int(_preview_resolved.get("blend_curve", Resolver.FALLBACK_CURVE)),
			"custom_curve": _preview_resolved.get("custom_curve", null),
		}
		adapter.begin_action(_preview_target_clip, _preview_target_space, dst_params, override, true)

	func _seek_preview(seconds: float) -> void:
		if not _preview_available or not is_instance_valid(_preview_viewer) or not is_instance_valid(_preview_viewer.rig):
			return
		_preview_elapsed = clampf(seconds, 0.0, _preview_duration)
		var dst_params := _space_params(_preview_target_space, _preview_target_pos)
		var target_dur := maxf(_preview_target_clip.duration_seconds(), 0.001)
		var sample_time := fposmod(_preview_elapsed, target_dur) if _preview_target_clip.looping else minf(_preview_elapsed, target_dur)
		_preview_viewer.rig.adapter.sample(sample_time * _preview_target_clip.frames_per_second, _preview_elapsed, dst_params)
		_preview_viewer.rig.update_visuals()
		_preview_scrubber.set_value_no_signal(_preview_elapsed)
		var w := clampf(float(_preview_viewer.rig.adapter.blend_weight), 0.0, 1.0)
		_preview_progress_bar.value = w * 100.0
		_preview_progress_label.text = "%.0f%% (%.2fs)" % [w * 100.0, _preview_elapsed]

	func _toggle_preview_play() -> void:
		if not _preview_available:
			return
		if _preview_elapsed >= _preview_duration:
			_seed_preview_pose()
			_seek_preview(0.0)
		_preview_playing = not _preview_playing
		_sync_preview_play_button()

	func _sync_preview_play_button() -> void:
		if is_instance_valid(_preview_play_btn):
			_preview_play_btn.text = "暂停" if _preview_playing else "播放"

	func _process(delta: float) -> void:
		if not is_visible_in_tree():
			if _preview_playing:
				_preview_playing = false
				_sync_preview_play_button()
			return
		if not _preview_available or not _preview_playing:
			return
		var next_t := _preview_elapsed + delta
		if next_t >= _preview_duration:
			if _preview_loop:
				_seed_preview_pose()
				_seek_preview(0.0)
			else:
				_seek_preview(_preview_duration)
				_preview_playing = false
				_sync_preview_play_button()
		else:
			_seek_preview(next_t)

	# -------------------------------------------------------------------------
	# File Dialogs & Prefab Scene Binding
	# -------------------------------------------------------------------------

	func _ensure_file_dialog(existing: FileDialog, mode: FileDialog.FileMode, dlg_title: String, callback: Callable) -> FileDialog:
		if is_instance_valid(existing):
			return existing
		var dlg: FileDialog
		if Engine.is_editor_hint() and Engine.has_singleton(&"EditorInterface"):
			dlg = EditorFileDialog.new()
			dlg.access = EditorFileDialog.ACCESS_RESOURCES
		else:
			dlg = FileDialog.new()
			dlg.access = FileDialog.ACCESS_RESOURCES
		dlg.file_mode = mode
		dlg.title = dlg_title
		dlg.filters = PackedStringArray(["*.tres ; 动画融合配置表"])
		dlg.file_selected.connect(func(path: String) -> void:
			_reclaim_dialog(dlg)
			callback.call(path))
		dlg.canceled.connect(func() -> void: _reclaim_dialog(dlg))
		add_child(dlg)
		return dlg

	func _popup_dialog(dlg: FileDialog, default_path: String = "") -> void:
		if not is_instance_valid(dlg):
			return
		var host := get_window()
		if is_instance_valid(host) and dlg.get_parent() != host:
			if dlg.get_parent() != null:
				dlg.reparent(host, false)
			else:
				host.add_child(dlg)
		if not default_path.is_empty():
			dlg.current_dir = default_path.get_base_dir()
			dlg.current_file = default_path.get_file()
		dlg.popup_centered_ratio(0.55)

	func _reclaim_dialog(dlg: FileDialog) -> void:
		if not is_instance_valid(dlg) or dlg.is_queued_for_deletion():
			return
		dlg.hide()
		if _disposed or is_queued_for_deletion():
			return
		if dlg.get_parent() != self:
			if dlg.get_parent() != null:
				dlg.reparent(self, false)
			else:
				add_child(dlg)

	func _reclaim_dialogs() -> void:
		for dlg in [_open_config_dialog, _create_config_dialog, _bind_config_dialog]:
			_reclaim_dialog(dlg)

	func _prompt_open_config_file() -> void:
		_open_config_dialog = _ensure_file_dialog(_open_config_dialog, FileDialog.FILE_MODE_OPEN_FILE, "打开动画融合配置 (.tres)", func(path: String) -> void:
			focus_context(null, null, &"", &"", path))
		_popup_dialog(_open_config_dialog, _config_path if not _config_path.is_empty() else "res://data/")

	func _suggested_new_config_path() -> String:
		var char_name := String(_current_target.get("display_name", "Character")).strip_edges()
		if char_name.is_empty():
			char_name = "Character"
		var fsm: Definition = _current_target.get("fsm") as Definition
		if fsm != null and not fsm.resource_path.is_empty() and not fsm.resource_path.contains("::"):
			return fsm.resource_path.get_base_dir().path_join("%s_blend_config.tres" % char_name)
		var scene_path := String(_current_target.get("scene_path", ""))
		if not scene_path.is_empty():
			return scene_path.get_base_dir().path_join("%s_blend_config.tres" % char_name)
		return "res://data/%s_blend_config.tres" % char_name

	func _prompt_create_and_bind_config() -> void:
		_create_config_dialog = _ensure_file_dialog(_create_config_dialog, FileDialog.FILE_MODE_SAVE_FILE, "新建并绑定动画融合表 (.tres)", create_and_bind_config)
		_popup_dialog(_create_config_dialog, _suggested_new_config_path())

	func _prompt_bind_existing_config() -> void:
		_bind_config_dialog = _ensure_file_dialog(_bind_config_dialog, FileDialog.FILE_MODE_OPEN_FILE, "选择已有动画融合表 (.tres)", bind_existing_config)
		_popup_dialog(_bind_config_dialog, _suggested_new_config_path().get_base_dir().path_join(""))

	func _bind_config_to_prefab_scene(scene_path: String, node_path: NodePath, cfg: Config) -> String:
		var edited_root: Node = null
		var open_scenes := PackedStringArray()
		var ei: Object = null
		if Engine.is_editor_hint() and Engine.has_singleton(&"EditorInterface"):
			ei = Engine.get_singleton(&"EditorInterface")
			if ei != null:
				if ei.has_method(&"get_edited_scene_root"):
					edited_root = ei.call(&"get_edited_scene_root") as Node
				if ei.has_method(&"get_open_scenes"):
					open_scenes = ei.call(&"get_open_scenes")
		if is_instance_valid(edited_root) and edited_root.scene_file_path == scene_path:
			var target_node := edited_root.get_node_or_null(node_path)
			if target_node == null:
				target_node = _find_live_prefab_node(edited_root)
			if target_node == null or not target_node.has_method("get_entity_profile"):
				return "当前场景中未找到对象预制体节点。"
			var live_profile: Profile = target_node.get_entity_profile() as Profile
			if live_profile == null:
				return "对象预制体缺少 EntityProfile。"
			if live_profile.visual_profile == null:
				live_profile.visual_profile = VisualProfile.new()
				live_profile.visual_profile.resource_local_to_scene = true
			live_profile.visual_profile.animation_blend_config = cfg
			if "animation_blend_config" in target_node:
				target_node.set("animation_blend_config", cfg)
			if ei != null and ei.has_method(&"save_scene"):
				var err: int = ei.call(&"save_scene")
				if err != OK:
					return "保存预制体场景失败：" + error_string(err)
			return ""
		if scene_path in open_scenes:
			return "预制体场景「%s」正在后台标签页打开，请先切换并保存该场景后再绑定。" % scene_path.get_file()
		var scene := ResourceLoader.load(scene_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE_DEEP) as PackedScene
		if scene == null:
			return "无法加载预制体场景：" + scene_path
		var packed_profile := PrefabBinding.packed_profile(scene, node_path) as Profile
		if packed_profile == null:
			var extracted := _extract_packed_prefab_profile(scene)
			packed_profile = extracted.get("profile") as Profile
		if packed_profile == null:
			return "预制体场景中未找到 entity_profile。"
		if packed_profile.visual_profile == null:
			packed_profile.visual_profile = VisualProfile.new()
			packed_profile.visual_profile.resource_local_to_scene = true
		packed_profile.visual_profile.animation_blend_config = cfg
		var save_err := ResourceSaver.save(scene, scene_path)
		if save_err != OK:
			return "写回预制体场景失败：" + error_string(save_err)
		if ei != null and ei.has_method(&"get_resource_filesystem"):
			var rfs: Object = ei.call(&"get_resource_filesystem")
			if rfs != null and rfs.has_method(&"update_file"):
				rfs.call(&"update_file", scene_path)
		return ""

	# -------------------------------------------------------------------------
	# Helpers
	# -------------------------------------------------------------------------

	func _resolve_for_current(from_key: StringName, to_key: StringName) -> Dictionary:
		if _is_global_mode:
			return Resolver.resolve(from_key, to_key, null, {}, _config)
		return Resolver.resolve(from_key, to_key, _config)

	func _find_rule_index(from_key: StringName, to_key: StringName) -> int:
		if _config == null:
			return -1
		var fn := Rule.normalize_key(from_key)
		var tn := Rule.normalize_key(to_key)
		for i in range(_config.rules.size()):
			var r := _config.rules[i]
			if r != null and r.normalized_from_key() == fn and r.normalized_to_key() == tn:
				return i
		return -1

	static func _pair_key(from_key: StringName, to_key: StringName) -> String:
		return "%s||%s" % [String(Rule.normalize_key(from_key)), String(Rule.normalize_key(to_key))]

	static func _copy_config_into(src: Config, dst: Config) -> void:
		dst.use_default_override = src.use_default_override
		dst.default_blend_seconds = src.default_blend_seconds
		dst.default_blend_curve = src.default_blend_curve
		dst.default_custom_curve = src.default_custom_curve
		dst.rules = src.rules.duplicate()
		dst.emit_changed()

	func _mark_config_modified() -> void:
		if _config != null:
			_config.emit_changed()
		_set_dirty(true)

	func _set_dirty(value: bool) -> void:
		_dirty = value
		if is_instance_valid(_save_btn):
			_save_btn.text = "保存 *" if _dirty else "保存"
		dirty_changed.emit(_dirty)

	func _set_status(message: String, is_error: bool = false) -> void:
		if not is_instance_valid(_status_label):
			return
		_status_label.text = message
		_status_label.add_theme_color_override("font_color", WorkspaceTheme.DANGER if is_error else WorkspaceTheme.MUTED)


# =============================================================================
# Outer Window Wrapper API
# =============================================================================

func _ready() -> void:
	title = "动画融合配置"
	min_size = Vector2i(820, 520)
	if size.x < 820 or size.y < 520:
		size = Vector2i(1120, 680)
	if not close_requested.is_connected(hide):
		close_requested.connect(hide)
	if not window_input.is_connected(_on_window_input):
		window_input.connect(_on_window_input)
	_ensure_panel()


func _ensure_panel() -> void:
	if is_instance_valid(panel):
		return
	panel = AnimationBlendEditorPanel.new()
	panel.external_shortcut_routing = true
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.config_saved.connect(func(p: String, c: Config) -> void: config_saved.emit(p, c))
	panel.dirty_changed.connect(func(d: bool) -> void:
		title = "动画融合配置 *" if d else "动画融合配置"
		dirty_changed.emit(d))
	add_child(panel)


func focus_context(
	visual_profile: VisualProfile = null,
	fsm: Definition = null,
	from_key: StringName = &"",
	to_key: StringName = &"",
	config_path: String = ""
) -> void:
	_ensure_panel()
	panel.focus_context(visual_profile, fsm, from_key, to_key, config_path)


func save_current() -> bool:
	_ensure_panel()
	return panel.save_current()


func is_dirty() -> bool:
	_ensure_panel()
	return panel.is_dirty()


func set_view_mode(mode: StringName) -> void:
	_ensure_panel()
	panel.set_view_mode(mode)


func current_config() -> Config:
	_ensure_panel()
	return panel.current_config()


func handle_shortcut(event: InputEventKey) -> bool:
	_ensure_panel()
	return panel.handle_shortcut(event)


func _on_window_input(event: InputEvent) -> void:
	if event is InputEventKey and is_instance_valid(panel) and panel.handle_shortcut(event as InputEventKey):
		set_input_as_handled()
