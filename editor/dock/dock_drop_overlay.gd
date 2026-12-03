@tool
extends Control
## Top-level non-interactive overlay inside a DockHostWindow rendering
## Obsidian Studio translucent drop preview rects, frosted 5-way dock compass,
## rounded outer-edge root-split pills, and luminous tab-bar insertion bar.

const WorkspaceTheme = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")
const DockTree = preload("res://addons/projectx_fsm/editor/dock/dock_tree.gd")

const COMPASS_TILE := 36.0
const COMPASS_GAP := 6.0
const OUTER_LONG := 46.0
const OUTER_SHORT := 28.0
const OUTER_INSET := 12.0
const OUTER_TOP_INSET := 44.0

var _active: bool = false
var _zone: int = DockTree.Zone.NONE
var _preview_rect: Rect2 = Rect2()
var _pane_rect: Rect2 = Rect2()
var _dock_area_rect: Rect2 = Rect2()
var _tab_bar_rect: Rect2 = Rect2()
var _indicator_x: float = 0.0
var _show_compass: bool = false
var _show_outer_edges: bool = false
var _allow_center: bool = true
var _allow_pane_splits: bool = true


func _init() -> void:
	name = "DockDropOverlay"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


func set_drop_state(state: Dictionary) -> void:
	_active = bool(state.get("active", false))
	_zone = int(state.get("zone", DockTree.Zone.NONE))
	_preview_rect = state.get("preview_rect", Rect2())
	_pane_rect = state.get("pane_rect", Rect2())
	_dock_area_rect = state.get("dock_area_rect", Rect2())
	_tab_bar_rect = state.get("tab_bar_rect", Rect2())
	_indicator_x = float(state.get("indicator_x", 0.0))
	_show_compass = bool(state.get("show_compass", false))
	_show_outer_edges = bool(state.get("show_outer_edges", false))
	_allow_center = bool(state.get("allow_center", true))
	_allow_pane_splits = bool(state.get("allow_pane_splits", true))
	visible = _active
	if _active:
		queue_redraw()


func clear_drop_state() -> void:
	if not _active and not visible:
		return
	_active = false
	_zone = DockTree.Zone.NONE
	_preview_rect = Rect2()
	_show_compass = false
	_show_outer_edges = false
	visible = false
	queue_redraw()


static func get_compass_rects(pane_rect: Rect2, allow_center: bool = true, allow_splits: bool = true) -> Dictionary:
	var result := {}
	if pane_rect.size.x <= 8.0 or pane_rect.size.y <= 8.0:
		return result
	var min_dim := minf(pane_rect.size.x, pane_rect.size.y)
	var scale := clampf(min_dim / 160.0, 0.65, 1.0)
	var tile := COMPASS_TILE * scale
	var gap := COMPASS_GAP * scale
	var step := tile + gap
	var half := tile * 0.5
	var c := pane_rect.get_center()
	if allow_center:
		result[DockTree.Zone.CENTER] = Rect2(c - Vector2(half, half), Vector2(tile, tile))
	if allow_splits:
		result[DockTree.Zone.LEFT] = Rect2(c + Vector2(-half - step, -half), Vector2(tile, tile))
		result[DockTree.Zone.RIGHT] = Rect2(c + Vector2(-half + step, -half), Vector2(tile, tile))
		result[DockTree.Zone.TOP] = Rect2(c + Vector2(-half, -half - step), Vector2(tile, tile))
		result[DockTree.Zone.BOTTOM] = Rect2(c + Vector2(-half, -half + step), Vector2(tile, tile))
	return result


static func get_outer_edge_rects(dock_area_rect: Rect2) -> Dictionary:
	var result := {}
	if dock_area_rect.size.x < 120.0 or dock_area_rect.size.y < 120.0:
		return result
	var c := dock_area_rect.get_center()
	result[DockTree.Zone.ROOT_LEFT] = Rect2(
		Vector2(dock_area_rect.position.x + OUTER_INSET, c.y - OUTER_LONG * 0.5),
		Vector2(OUTER_SHORT, OUTER_LONG)
	)
	result[DockTree.Zone.ROOT_RIGHT] = Rect2(
		Vector2(dock_area_rect.end.x - OUTER_INSET - OUTER_SHORT, c.y - OUTER_LONG * 0.5),
		Vector2(OUTER_SHORT, OUTER_LONG)
	)
	result[DockTree.Zone.ROOT_TOP] = Rect2(
		Vector2(c.x - OUTER_LONG * 0.5, dock_area_rect.position.y + OUTER_TOP_INSET),
		Vector2(OUTER_LONG, OUTER_SHORT)
	)
	result[DockTree.Zone.ROOT_BOTTOM] = Rect2(
		Vector2(c.x - OUTER_LONG * 0.5, dock_area_rect.end.y - OUTER_INSET - OUTER_SHORT),
		Vector2(OUTER_LONG, OUTER_SHORT)
	)
	return result


static func compute_preview_rect(zone: int, pane_rect: Rect2, dock_area_rect: Rect2) -> Rect2:
	match zone:
		DockTree.Zone.CENTER:
			return pane_rect
		DockTree.Zone.LEFT:
			return Rect2(pane_rect.position, Vector2(pane_rect.size.x * 0.5, pane_rect.size.y))
		DockTree.Zone.RIGHT:
			return Rect2(
				Vector2(pane_rect.position.x + pane_rect.size.x * 0.5, pane_rect.position.y),
				Vector2(pane_rect.size.x * 0.5, pane_rect.size.y)
			)
		DockTree.Zone.TOP:
			return Rect2(pane_rect.position, Vector2(pane_rect.size.x, pane_rect.size.y * 0.5))
		DockTree.Zone.BOTTOM:
			return Rect2(
				Vector2(pane_rect.position.x, pane_rect.position.y + pane_rect.size.y * 0.5),
				Vector2(pane_rect.size.x, pane_rect.size.y * 0.5)
			)
		DockTree.Zone.ROOT_LEFT:
			return Rect2(dock_area_rect.position, Vector2(dock_area_rect.size.x * 0.28, dock_area_rect.size.y))
		DockTree.Zone.ROOT_RIGHT:
			var w := dock_area_rect.size.x * 0.28
			return Rect2(Vector2(dock_area_rect.end.x - w, dock_area_rect.position.y), Vector2(w, dock_area_rect.size.y))
		DockTree.Zone.ROOT_TOP:
			return Rect2(dock_area_rect.position, Vector2(dock_area_rect.size.x, dock_area_rect.size.y * 0.28))
		DockTree.Zone.ROOT_BOTTOM:
			var h := dock_area_rect.size.y * 0.28
			return Rect2(Vector2(dock_area_rect.position.x, dock_area_rect.end.y - h), Vector2(dock_area_rect.size.x, h))
		_:
			return Rect2()


func _draw() -> void:
	if not _active:
		return
	var luminous := WorkspaceTheme.ACCENT_GLOW
	if _zone == DockTree.Zone.TAB_BAR and _tab_bar_rect.has_area():
		var bar_style := WorkspaceTheme.surface(
			Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.14),
			Color(luminous.r, luminous.g, luminous.b, 0.55),
			WorkspaceTheme.RADIUS_SM,
			Vector2.ZERO,
			1
		)
		draw_style_box(bar_style, _tab_bar_rect.grow(-1.0))
		var bar_top := _tab_bar_rect.position.y + 4.0
		var bar_bottom := _tab_bar_rect.end.y - 4.0
		var x := clampf(_indicator_x, _tab_bar_rect.position.x + 3.0, _tab_bar_rect.end.x - 3.0)
		draw_line(Vector2(x, bar_top), Vector2(x, bar_bottom), Color(luminous.r, luminous.g, luminous.b, 0.32), 6.5, true)
		draw_line(Vector2(x, bar_top), Vector2(x, bar_bottom), luminous, 2.5, true)
		draw_circle(Vector2(x, bar_top), 4.0, luminous)
		draw_circle(Vector2(x, bar_bottom), 4.0, luminous)
	elif _preview_rect.has_area():
		var inset_rect := _preview_rect.grow(-6.0)
		if inset_rect.has_area():
			var preview_style := WorkspaceTheme.surface(
				WorkspaceTheme.ACCENT_SOFT,
				Color(luminous.r, luminous.g, luminous.b, 0.92),
				WorkspaceTheme.RADIUS_MD,
				Vector2.ZERO,
				2
			)
			draw_style_box(preview_style, inset_rect)

	if _show_compass and _pane_rect.has_area():
		var compass := get_compass_rects(_pane_rect, _allow_center, _allow_pane_splits)
		if not compass.is_empty():
			_draw_compass_backing(compass)
			for z in compass:
				_draw_zone_tile(compass[z], int(z), int(z) == _zone, false)

	if _show_outer_edges and _dock_area_rect.has_area():
		var edges := get_outer_edge_rects(_dock_area_rect)
		for z in edges:
			_draw_zone_tile(edges[z], int(z), int(z) == _zone, true)


func _draw_compass_backing(compass: Dictionary) -> void:
	var bounds := Rect2()
	var first := true
	for rect in compass.values():
		if first:
			bounds = rect
			first = false
		else:
			bounds = bounds.merge(rect)
	var plate := bounds.grow(10.0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(WorkspaceTheme.BG_DEEP.r, WorkspaceTheme.BG_DEEP.g, WorkspaceTheme.BG_DEEP.b, 0.94)
	style.border_color = Color(WorkspaceTheme.BORDER_STRONG.r, WorkspaceTheme.BORDER_STRONG.g, WorkspaceTheme.BORDER_STRONG.b, 0.88)
	style.set_border_width_all(1)
	style.set_corner_radius_all(WorkspaceTheme.RADIUS_LG)
	style.shadow_size = 14
	style.shadow_color = Color(0.0, 0.0, 0.0, 0.48)
	style.shadow_offset = Vector2(0, 4)
	draw_style_box(style, plate)


func _draw_zone_tile(rect: Rect2, zone: int, hovered: bool, is_outer: bool) -> void:
	var style := StyleBoxFlat.new()
	if hovered:
		style.bg_color = WorkspaceTheme.ACCENT
		style.border_color = WorkspaceTheme.ACCENT_GLOW
	else:
		style.bg_color = Color(WorkspaceTheme.SURFACE.r, WorkspaceTheme.SURFACE.g, WorkspaceTheme.SURFACE.b, 0.95) if is_outer else Color(WorkspaceTheme.SURFACE_ELEVATED.r, WorkspaceTheme.SURFACE_ELEVATED.g, WorkspaceTheme.SURFACE_ELEVATED.b, 0.94)
		style.border_color = Color(WorkspaceTheme.BORDER_STRONG.r, WorkspaceTheme.BORDER_STRONG.g, WorkspaceTheme.BORDER_STRONG.b, 0.85) if is_outer else Color(WorkspaceTheme.LINE.r, WorkspaceTheme.LINE.g, WorkspaceTheme.LINE.b, 0.9)
	style.set_border_width_all(1)
	style.set_corner_radius_all(WorkspaceTheme.RADIUS_MD if is_outer else WorkspaceTheme.RADIUS_SM)
	if is_outer:
		style.shadow_size = 10
		style.shadow_color = Color(0.0, 0.0, 0.0, 0.42)
		style.shadow_offset = Vector2(0, 3)
	draw_style_box(style, rect)

	var pad := 7.0 if not is_outer else 6.0
	var inner := rect.grow(-pad)
	if not inner.has_area():
		return
	var frame_color := Color(1.0, 1.0, 1.0, 0.92) if hovered else WorkspaceTheme.TEXT_SECONDARY
	var fill_color := Color.WHITE if hovered else WorkspaceTheme.ACCENT
	var soft_fill := Color(1.0, 1.0, 1.0, 0.35) if hovered else Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.28)
	draw_rect(inner, frame_color, false, 1.3)

	match zone:
		DockTree.Zone.CENTER:
			# Tab-stack vector glyph: two mini tab pills + active pane fill
			var tab_h := maxf(4.5, inner.size.y * 0.28)
			var tab1 := Rect2(inner.position, Vector2(inner.size.x * 0.48, tab_h))
			var tab2 := Rect2(inner.position + Vector2(inner.size.x * 0.52, 1.0), Vector2(inner.size.x * 0.42, tab_h - 1.0))
			draw_rect(tab1, fill_color, true)
			draw_rect(tab2, soft_fill, true)
			var body := Rect2(inner.position + Vector2(1.5, tab_h + 1.0), Vector2(inner.size.x - 3.0, inner.size.y - tab_h - 2.5))
			if body.has_area():
				draw_rect(body, soft_fill, true)
		DockTree.Zone.LEFT, DockTree.Zone.ROOT_LEFT:
			var w := inner.size.x * 0.46
			draw_rect(Rect2(inner.position, Vector2(w, inner.size.y)), fill_color, true)
			draw_line(inner.position + Vector2(w, 0.0), inner.position + Vector2(w, inner.size.y), frame_color, 1.1, true)
		DockTree.Zone.RIGHT, DockTree.Zone.ROOT_RIGHT:
			var w := inner.size.x * 0.46
			draw_rect(Rect2(Vector2(inner.end.x - w, inner.position.y), Vector2(w, inner.size.y)), fill_color, true)
			draw_line(Vector2(inner.end.x - w, inner.position.y), Vector2(inner.end.x - w, inner.end.y), frame_color, 1.1, true)
		DockTree.Zone.TOP, DockTree.Zone.ROOT_TOP:
			var h := inner.size.y * 0.46
			draw_rect(Rect2(inner.position, Vector2(inner.size.x, h)), fill_color, true)
			draw_line(inner.position + Vector2(0.0, h), inner.position + Vector2(inner.size.x, h), frame_color, 1.1, true)
		DockTree.Zone.BOTTOM, DockTree.Zone.ROOT_BOTTOM:
			var h := inner.size.y * 0.46
			draw_rect(Rect2(Vector2(inner.position.x, inner.end.y - h), Vector2(inner.size.x, h)), fill_color, true)
			draw_line(Vector2(inner.position.x, inner.end.y - h), Vector2(inner.end.x, inner.end.y - h), frame_color, 1.1, true)
