@tool
extends Window
## Sleek Obsidian Studio floating drag preview card shown while dragging a dock
## tab across native windows or onto the desktop.

const WorkspaceTheme = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")
const DockTree = preload("res://addons/projectx_fsm/editor/dock/dock_tree.gd")

const CURSOR_OFFSET := Vector2i(18, 20)

const COLOR_MERGE := WorkspaceTheme.ACCENT_GLOW
const COLOR_SPLIT := WorkspaceTheme.FSM_BLEND
const COLOR_TEAR_OFF := WorkspaceTheme.BP_BUSINESS
const COLOR_MOVE := WorkspaceTheme.SUCCESS

var _panel: PanelContainer
var _icon_rect: TextureRect
var _title_label: Label
var _badge_panel: PanelContainer
var _hint_label: Label


func _init() -> void:
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	visible = false
	force_native = true
	borderless = true
	transient = false
	exclusive = false
	unfocusable = true
	always_on_top = true
	mouse_passthrough = true
	transparent = true
	transparent_bg = true
	size = Vector2i(248, 68)
	min_size = Vector2i(176, 56)
	initial_position = Window.WINDOW_INITIAL_POSITION_ABSOLUTE


func _ready() -> void:
	_ensure_ui()


func _ensure_ui() -> void:
	if is_instance_valid(_panel):
		return
	theme = WorkspaceTheme.workspace()
	_panel = PanelContainer.new()
	_panel.name = "GhostCard"
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bg := Color(WorkspaceTheme.SURFACE_ELEVATED.r, WorkspaceTheme.SURFACE_ELEVATED.g, WorkspaceTheme.SURFACE_ELEVATED.b, 0.95)
	var rim := Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.55)
	_panel.add_theme_stylebox_override("panel", WorkspaceTheme.surface(bg, rim, WorkspaceTheme.RADIUS_LG, Vector2(12, 9), 1))
	add_child(_panel)
	_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var vbox := VBoxContainer.new()
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_theme_constant_override("separation", 6)
	_panel.add_child(vbox)

	var title_row := HBoxContainer.new()
	title_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_row.add_theme_constant_override("separation", 7)
	vbox.add_child(title_row)

	_icon_rect = TextureRect.new()
	_icon_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_icon_rect.custom_minimum_size = Vector2(16, 16)
	_icon_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_icon_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_icon_rect.visible = false
	title_row.add_child(_icon_rect)

	_title_label = Label.new()
	_title_label.theme_type_variation = "TimelineTitle"
	_title_label.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_HEADING)
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_label.clip_text = true
	_title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_row.add_child(_title_label)

	var badge_row := HBoxContainer.new()
	badge_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(badge_row)

	_badge_panel = PanelContainer.new()
	_badge_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_badge_panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	badge_row.add_child(_badge_panel)

	_hint_label = Label.new()
	_hint_label.add_theme_font_size_override("font_size", 11)
	_hint_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_badge_panel.add_child(_hint_label)


func begin_drag(tab_title: String, screen_pos: Vector2i, tab_icon: Texture2D = null) -> void:
	_ensure_ui()
	_title_label.text = tab_title
	_icon_rect.texture = tab_icon
	_icon_rect.visible = tab_icon != null
	_apply_badge(DockTree.Zone.NONE, false)
	if DisplayServer.get_name() == "headless":
		return
	var icon_extra := 24 if tab_icon != null else 0
	var desired_w := clampi(tab_title.length() * 11 + 96 + icon_extra, 200, 340)
	size = Vector2i(desired_w, 68)
	position = screen_pos + CURSOR_OFFSET
	if not visible:
		show()


func update_drag(screen_pos: Vector2i, zone: int, moving_sole_window: bool = false) -> void:
	_ensure_ui()
	_apply_badge(zone, moving_sole_window)
	if DisplayServer.get_name() == "headless":
		return
	position = screen_pos + CURSOR_OFFSET
	if not visible:
		show()


func end_drag() -> void:
	if visible:
		hide()


func _apply_badge(zone: int, moving_sole_window: bool) -> void:
	var info := _badge_for_zone(zone, moving_sole_window)
	var badge_color: Color = info["color"]
	_hint_label.text = String(info["text"])
	_hint_label.add_theme_color_override("font_color", badge_color.lightened(0.32))
	var pill_bg := Color(badge_color.r, badge_color.g, badge_color.b, 0.16)
	var pill_border := Color(badge_color.r, badge_color.g, badge_color.b, 0.45)
	_badge_panel.add_theme_stylebox_override("panel", WorkspaceTheme.pill_surface(pill_bg, pill_border, Vector2(8, 2)))


static func _badge_for_zone(zone: int, moving_sole_window: bool) -> Dictionary:
	if moving_sole_window and zone == DockTree.Zone.NONE:
		return {"text": "移动窗口", "color": COLOR_MOVE}
	match zone:
		DockTree.Zone.TAB_BAR:
			return {"text": "合并标签 · 插入标签栏", "color": COLOR_MERGE}
		DockTree.Zone.CENTER:
			return {"text": "合并标签", "color": COLOR_MERGE}
		DockTree.Zone.LEFT:
			return {"text": "分屏停靠 · 左侧", "color": COLOR_SPLIT}
		DockTree.Zone.RIGHT:
			return {"text": "分屏停靠 · 右侧", "color": COLOR_SPLIT}
		DockTree.Zone.TOP:
			return {"text": "分屏停靠 · 上方", "color": COLOR_SPLIT}
		DockTree.Zone.BOTTOM:
			return {"text": "分屏停靠 · 下方", "color": COLOR_SPLIT}
		DockTree.Zone.ROOT_LEFT:
			return {"text": "分屏停靠 · 窗口最左", "color": COLOR_SPLIT}
		DockTree.Zone.ROOT_RIGHT:
			return {"text": "分屏停靠 · 窗口最右", "color": COLOR_SPLIT}
		DockTree.Zone.ROOT_TOP:
			return {"text": "分屏停靠 · 窗口顶部", "color": COLOR_SPLIT}
		DockTree.Zone.ROOT_BOTTOM:
			return {"text": "分屏停靠 · 窗口底部", "color": COLOR_SPLIT}
		_:
			return {"text": "独立窗口", "color": COLOR_TEAR_OFF}
