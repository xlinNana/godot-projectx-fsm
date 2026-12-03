@tool
extends Window
## Native translucent preview overlay displayed when dragging an editor
## window's title bar against the top edge of a monitor.

const WorkspaceTheme = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")

const TOP_SNAP_MARGIN := 6.0
const PREVIEW_INSET := 8

var _margin: MarginContainer
var _panel: PanelContainer
var _target_rect := Rect2i()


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
	initial_position = Window.WINDOW_INITIAL_POSITION_ABSOLUTE


func _ready() -> void:
	_ensure_ui()


func _ensure_ui() -> void:
	if is_instance_valid(_panel):
		return
	theme = WorkspaceTheme.workspace()

	_margin = MarginContainer.new()
	_margin.name = "SnapPreviewMargin"
	_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_margin.add_theme_constant_override("margin_left", PREVIEW_INSET)
	_margin.add_theme_constant_override("margin_top", PREVIEW_INSET)
	_margin.add_theme_constant_override("margin_right", PREVIEW_INSET)
	_margin.add_theme_constant_override("margin_bottom", PREVIEW_INSET)
	add_child(_margin)
	_margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_panel = PanelContainer.new()
	_panel.name = "SnapPreviewPanel"
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var fill := Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.14)
	var border := Color(WorkspaceTheme.ACCENT_GLOW.r, WorkspaceTheme.ACCENT_GLOW.g, WorkspaceTheme.ACCENT_GLOW.b, 0.78)
	_panel.add_theme_stylebox_override("panel", WorkspaceTheme.surface(fill, border, WorkspaceTheme.RADIUS_LG, Vector2.ZERO, 2))
	_margin.add_child(_panel)


func show_for_rect(target_rect: Rect2i) -> void:
	_ensure_ui()
	if DisplayServer.get_name() == "headless" or not target_rect.has_area():
		return
	if _target_rect != target_rect:
		_target_rect = target_rect
		if position != target_rect.position:
			position = target_rect.position
		if size != target_rect.size:
			size = target_rect.size
	if not visible:
		show()


func hide_preview() -> void:
	_target_rect = Rect2i()
	if visible:
		hide()


static func collect_screens() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if DisplayServer.get_name() == "headless":
		return result
	var count := DisplayServer.get_screen_count()
	for i in range(count):
		result.append({
			"index": i,
			"bounds": Rect2i(DisplayServer.screen_get_position(i), DisplayServer.screen_get_size(i)),
			"usable": DisplayServer.screen_get_usable_rect(i),
			"scale": DisplayServer.screen_get_scale(i),
		})
	return result


static func detect_top_snap_in_screens(cursor: Vector2i, screens: Array[Dictionary]) -> int:
	var matched: Dictionary = {}
	for screen in screens:
		var b: Rect2i = screen["bounds"]
		if b.has_point(cursor):
			matched = screen
			break
	if matched.is_empty():
		for screen in screens:
			var b: Rect2i = screen["bounds"]
			if cursor.x >= b.position.x and cursor.x < b.end.x and cursor.y >= b.position.y - 4 and cursor.y < b.end.y:
				matched = screen
				break
	if matched.is_empty():
		return -1

	var margin := maxi(6, roundi(TOP_SNAP_MARGIN * maxf(float(matched.get("scale", 1.0)), 1.0)))
	var usable: Rect2i = matched["usable"]
	var bounds: Rect2i = matched["bounds"]
	if not (cursor.y <= usable.position.y + margin and cursor.y >= bounds.position.y - 4):
		return -1

	var matched_idx := int(matched["index"])
	for other in screens:
		if int(other["index"]) == matched_idx:
			continue
		var other_bounds: Rect2i = other["bounds"]
		if cursor.x >= other_bounds.position.x and cursor.x < other_bounds.end.x and absi(other_bounds.end.y - bounds.position.y) <= 4:
			return -1

	return matched_idx


static func detect_top_snap_screen(cursor: Vector2i) -> int:
	if DisplayServer.get_name() == "headless":
		return -1
	return detect_top_snap_in_screens(cursor, collect_screens())


static func screen_usable_rect(screen_idx: int) -> Rect2i:
	if DisplayServer.get_name() == "headless" or screen_idx < 0 or screen_idx >= DisplayServer.get_screen_count():
		return Rect2i()
	return DisplayServer.screen_get_usable_rect(screen_idx)


static func compute_restore_rect(start_rect: Rect2i, current_rect: Rect2i, target_usable: Rect2i) -> Rect2i:
	var rect := start_rect if start_rect.has_area() else current_rect
	if not rect.has_area():
		return rect
	if target_usable.has_area():
		rect.size = Vector2i(mini(rect.size.x, target_usable.size.x), mini(rect.size.y, target_usable.size.y))
		if not target_usable.has_point(rect.get_center()):
			rect.position = target_usable.position + (target_usable.size - rect.size) / 2
	return rect
