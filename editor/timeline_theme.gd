@tool
extends RefCounted
## A local workspace theme, usable both in the editor and standalone previews.

const PALETTE_REVISION := 2
const BG := Color("23272e")
const SURFACE := Color("2c3139")
const PREVIEW_BG := Color("24272d")
const LINE := Color("3b424c")
const TEXT := Color("e1e5eb")
const MUTED := Color("9aa5b3")
const ACCENT := Color("91b4ce")
const PURPLE := Color("b0a0ce")
const AMBER := Color("d8b77e")
const SAGE := Color("99b9a5")
const TAG := Color("eef0f3")
const ROW := Color("262b32")
const ROW_ALT := Color("292e36")
const ROW_ACTIVE := Color("34414d")
const HEADER := Color("2c3139")
const HEADER_ALT := Color("2f353e")
const HEADER_ACTIVE := Color("414f5d")
const HEADER_HOVER := Color("39424d")
const GRID := Color("3b424c")
const GRID_MINOR := Color("30363f")
const STATE_FILL := Color("405e50")
const BEHAVIOR_FILL := Color("c09a61")
const BLUEPRINT_FILL := Color("665b82")
const TAG_FILL := Color("dfe3e8")
const CONFLICT := Color("e69c99")
static var _shared: Theme


static func workspace() -> Theme:
	if _shared != null and _shared.get_meta(&"timeline_palette_revision", 0) == PALETTE_REVISION: return _shared
	# Reconfigure the same Theme after script reload so existing Controls update.
	var result := _shared if _shared != null else Theme.new()
	result.default_font_size = 14
	result.set_color("font_color", "Label", TEXT)
	result.set_color("font_color", "Button", TEXT)
	result.set_color("font_hover_color", "Button", Color("f6f7fa"))
	result.set_color("font_pressed_color", "Button", ACCENT.lightened(0.3))
	result.set_color("font_focus_color", "Button", TEXT)
	result.set_color("font_disabled_color", "Button", MUTED.darkened(0.2))
	result.set_constant("h_separation", "Button", 6)
	result.set_stylebox("normal", "Button", surface(Color("313740"), LINE, 6, Vector2(10, 6)))
	result.set_stylebox("hover", "Button", surface(Color("3c444f"), Color("5c6b7b"), 6, Vector2(10, 6)))
	result.set_stylebox("pressed", "Button", surface(Color("3c5262"), ACCENT.darkened(0.3), 6, Vector2(10, 6)))
	result.set_stylebox("disabled", "Button", surface(Color("292e36"), LINE.darkened(0.15), 6, Vector2(10, 6)))
	var focus := surface(Color(0, 0, 0, 0), ACCENT, 6, Vector2.ZERO)
	result.set_stylebox("focus", "Button", focus)
	_button_variant(result, "TimelinePrimaryButton", ACCENT, Color("344958"), Color("5c778a"))
	result.set_type_variation("TimelineQuietButton", "Button")
	result.set_color("font_color", "TimelineQuietButton", MUTED.lightened(0.15))
	result.set_stylebox("normal", "TimelineQuietButton", surface(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 6, Vector2(10, 6)))
	result.set_color("font_color", "PopupMenu", TEXT)
	result.set_color("font_hover_color", "PopupMenu", ACCENT.lightened(0.35))
	result.set_constant("v_separation", "PopupMenu", 8)
	result.set_stylebox("panel", "PopupMenu", surface(SURFACE, LINE, 8, Vector2(8, 6)))
	result.set_stylebox("hover", "PopupMenu", surface(Color("3c4652"), Color(0, 0, 0, 0), 5))
	result.set_type_variation("TimelineTitle", "Label")
	result.set_font_size("font_size", "TimelineTitle", 14)
	result.set_color("font_color", "TimelineTitle", TEXT)
	result.set_type_variation("TimelineMutedLabel", "Label")
	result.set_font_size("font_size", "TimelineMutedLabel", 13)
	result.set_color("font_color", "TimelineMutedLabel", MUTED)
	result.set_color("font_color", "LineEdit", TEXT)
	result.set_color("font_placeholder_color", "LineEdit", MUTED)
	result.set_color("caret_color", "LineEdit", ACCENT)
	result.set_color("selection_color", "LineEdit", Color("486178"))
	result.set_stylebox("normal", "LineEdit", surface(Color("262c34"), LINE, 6, Vector2(8, 6)))
	result.set_stylebox("focus", "LineEdit", surface(Color(0, 0, 0, 0), ACCENT.darkened(0.15), 6, Vector2.ZERO))
	result.set_stylebox("read_only", "LineEdit", surface(Color("292e36"), LINE, 6, Vector2(8, 6)))
	result.set_color("font_color", "OptionButton", TEXT)
	result.set_stylebox("panel", "ScrollContainer", surface(BG, LINE, 8, Vector2.ZERO))
	for type in ["HScrollBar", "VScrollBar"]:
		result.set_stylebox("scroll", type, surface(Color("20242b"), Color(0, 0, 0, 0), 5, Vector2(5, 5)))
		result.set_stylebox("scroll_focus", type, surface(Color("20242b"), Color(0, 0, 0, 0), 5, Vector2(5, 5)))
		result.set_stylebox("grabber", type, surface(Color("505b6a"), Color(0, 0, 0, 0), 5, Vector2(5, 5)))
		result.set_stylebox("grabber_highlight", type, surface(Color("68788c"), Color(0, 0, 0, 0), 5, Vector2(5, 5)))
		result.set_stylebox("grabber_pressed", type, surface(ACCENT.darkened(0.25), Color(0, 0, 0, 0), 5, Vector2(5, 5)))
	var separator := StyleBoxLine.new()
	separator.color = LINE.lightened(0.1)
	separator.thickness = 1
	separator.vertical = true
	result.set_stylebox("separator", "VSeparator", separator)
	result.set_constant("separation", "VSeparator", 8)
	result.set_icon("grabber", "VSplitContainer", _divider_icon())
	result.set_meta(&"timeline_palette_revision", PALETTE_REVISION)
	_shared = result
	return result


static func surface(background: Color, border: Color, radius: int = 8, padding: Vector2 = Vector2.ZERO) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = background
	style.border_color = border
	style.set_border_width_all(1 if border.a > 0.0 else 0)
	style.set_corner_radius_all(radius)
	style.content_margin_left = padding.x
	style.content_margin_right = padding.x
	style.content_margin_top = padding.y
	style.content_margin_bottom = padding.y
	return style


static func _button_variant(target: Theme, type: String, accent: Color, background: Color, border: Color) -> void:
	target.set_type_variation(type, "Button")
	target.set_color("font_color", type, accent.lightened(0.25))
	target.set_color("font_hover_color", type, accent.lightened(0.5))
	target.set_color("font_pressed_color", type, accent.lightened(0.5))
	target.set_stylebox("normal", type, surface(background, border, 6, Vector2(10, 6)))
	target.set_stylebox("hover", type, surface(background.lightened(0.1), accent.darkened(0.2), 6, Vector2(10, 6)))
	target.set_stylebox("pressed", type, surface(background.lightened(0.08), accent, 6, Vector2(10, 6)))


static func _divider_icon() -> Texture2D:
	var image := Image.create(40, 6, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	for x in range(9, 31):
		for y in range(2, 4): image.set_pixel(x, y, MUTED.darkened(0.15))
	return ImageTexture.create_from_image(image)
