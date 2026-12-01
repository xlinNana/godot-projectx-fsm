@tool
extends Button
## Small, font-independent controls for the borderless document title bar.

var glyph: String


func _draw() -> void:
	var ink := get_theme_color("font_hover_color" if is_hovered() else "font_color")
	var center := (size * 0.5).floor()
	match glyph:
		"minimize": draw_line(center + Vector2(-5, 4), center + Vector2(5, 4), ink, 1.4, true)
		"maximize": draw_rect(Rect2(center - Vector2(5, 5), Vector2(10, 10)), ink, false, 1.4)
		"restore":
			draw_polyline(PackedVector2Array([center + Vector2(-2, -5), center + Vector2(5, -5), center + Vector2(5, 2)]), ink, 1.4, true)
			draw_rect(Rect2(center + Vector2(-5, -2), Vector2(7, 7)), ink, false, 1.4)
		"close":
			draw_line(center + Vector2(-4, -4), center + Vector2(4, 4), ink, 1.4, true)
			draw_line(center + Vector2(-4, 4), center + Vector2(4, -4), ink, 1.4, true)
