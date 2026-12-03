@tool
extends Button
## Modern antialiased vector controls for borderless window titlebars
## (Windows 11 / UE5 / Linear aesthetic). Preserves legacy `glyph` string API
## alongside typed `Action` enum and `set_maximized(bool)`.

const WorkspaceTheme = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")

enum Action {
	MINIMIZE,
	MAXIMIZE,
	CLOSE,
	PIN,
	RESET_LAYOUT,
}

var glyph: String = ""
var accent_active: bool = false


func _init() -> void:
	focus_mode = Control.FOCUS_NONE
	mouse_default_cursor_shape = Control.CURSOR_ARROW


func set_action(action: int) -> void:
	match action:
		Action.MINIMIZE:
			glyph = "minimize"
		Action.MAXIMIZE:
			glyph = "maximize"
		Action.CLOSE:
			glyph = "close"
		Action.PIN:
			glyph = "pin"
		Action.RESET_LAYOUT:
			glyph = "reset_layout"
	apply_default_chrome_style()
	queue_redraw()


func set_maximized(maximized: bool) -> void:
	glyph = "restore" if maximized else "maximize"
	queue_redraw()


func set_accent_active(enabled: bool) -> void:
	if accent_active == enabled:
		return
	accent_active = enabled
	queue_redraw()


func apply_default_chrome_style() -> void:
	var is_close := (glyph == "close")
	var hover_bg := WorkspaceTheme.CLOSE_HOVER if is_close else Color(1.0, 1.0, 1.0, 0.08)
	var pressed_bg := WorkspaceTheme.CLOSE_HOVER.darkened(0.18) if is_close else Color(1.0, 1.0, 1.0, 0.14)
	add_theme_stylebox_override("normal", WorkspaceTheme.surface(Color.TRANSPARENT, Color.TRANSPARENT, 0, Vector2.ZERO))
	add_theme_stylebox_override("hover", WorkspaceTheme.surface(hover_bg, Color.TRANSPARENT, 0, Vector2.ZERO))
	add_theme_stylebox_override("pressed", WorkspaceTheme.surface(pressed_bg, Color.TRANSPARENT, 0, Vector2.ZERO))
	add_theme_stylebox_override("hover_pressed", WorkspaceTheme.surface(hover_bg, Color.TRANSPARENT, 0, Vector2.ZERO))
	add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
	add_theme_color_override("font_hover_color", Color.WHITE if is_close else WorkspaceTheme.TEXT)
	add_theme_color_override("font_pressed_color", Color.WHITE)


func _draw() -> void:
	var hovered := is_hovered()
	var is_pinned := (glyph == "pin") and (button_pressed or accent_active)
	var ink := WorkspaceTheme.TEXT_SECONDARY
	if glyph == "close" and (hovered or button_pressed):
		ink = Color.WHITE
	elif is_pinned:
		ink = WorkspaceTheme.ACCENT_GLOW
	elif hovered:
		ink = WorkspaceTheme.TEXT
	else:
		ink = get_theme_color("font_color")

	var center := (size * 0.5).floor() + Vector2(0.5, 0.5)

	match glyph:
		"minimize":
			draw_line(center + Vector2(-5.5, 0.5), center + Vector2(5.5, 0.5), ink, 1.35, true)
		"maximize":
			var r := Rect2(center - Vector2(5.0, 5.0), Vector2(10.0, 10.0))
			draw_rect(r, ink, false, 1.35)
		"restore":
			# Windows-11 style double-square restore glyph
			var front := Rect2(center + Vector2(-5.0, -2.5), Vector2(7.5, 7.5))
			draw_rect(front, ink, false, 1.3)
			var back_pts := PackedVector2Array([
				center + Vector2(-2.5, -2.5),
				center + Vector2(-2.5, -5.0),
				center + Vector2(5.0, -5.0),
				center + Vector2(5.0, 2.5),
				center + Vector2(2.5, 2.5),
			])
			draw_polyline(back_pts, ink, 1.3, true)
		"close":
			draw_line(center + Vector2(-4.5, -4.5), center + Vector2(4.5, 4.5), ink, 1.45, true)
			draw_line(center + Vector2(-4.5, 4.5), center + Vector2(4.5, -4.5), ink, 1.45, true)
		"pin":
			if is_pinned:
				var pill := Rect2(center - Vector2(11.0, 11.0), Vector2(22.0, 22.0))
				var pill_style := WorkspaceTheme.surface(WorkspaceTheme.ACCENT_SOFT, Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.45), 6, Vector2.ZERO)
				draw_style_box(pill_style, pill)
				# Upright pinned pushpin
				draw_line(center + Vector2(-3.5, -5.0), center + Vector2(3.5, -5.0), ink, 1.5, true)
				draw_line(center + Vector2(-2.5, -5.0), center + Vector2(-2.5, -0.5), ink, 1.3, true)
				draw_line(center + Vector2(2.5, -5.0), center + Vector2(2.5, -0.5), ink, 1.3, true)
				draw_line(center + Vector2(-4.5, 0.5), center + Vector2(4.5, 0.5), ink, 1.5, true)
				draw_line(center + Vector2(0.0, 0.5), center + Vector2(0.0, 6.0), ink, 1.5, true)
			else:
				# Tilted unpinned pushpin
				draw_line(center + Vector2(0.5, -5.5), center + Vector2(5.5, -0.5), ink, 1.4, true)
				draw_line(center + Vector2(1.5, -4.5), center + Vector2(-1.5, -1.5), ink, 1.25, true)
				draw_line(center + Vector2(4.5, -1.5), center + Vector2(1.5, 1.5), ink, 1.25, true)
				draw_line(center + Vector2(-3.0, -2.5), center + Vector2(2.5, 3.0), ink, 1.4, true)
				draw_line(center + Vector2(-0.5, 0.5), center + Vector2(-5.0, 5.0), ink, 1.4, true)
		"reset_layout":
			# Clean 2-column / 3-pane layout grid icon
			var frame := Rect2(center - Vector2(6.0, 5.5), Vector2(12.0, 11.0))
			draw_rect(frame, ink, false, 1.25)
			draw_line(center + Vector2(0.5, -5.5), center + Vector2(0.5, 5.5), ink, 1.2, true)
			draw_line(center + Vector2(0.5, 0.0), center + Vector2(6.0, 0.0), ink, 1.2, true)
			# Small accent corner highlight in left main pane
			var inner_dot := Rect2(center + Vector2(-4.0, -3.5), Vector2(2.5, 7.0))
			draw_rect(inner_dot, Color(ink.r, ink.g, ink.b, 0.35), true)
