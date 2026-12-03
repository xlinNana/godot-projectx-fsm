@tool
extends RefCounted
## Compact inline SVG icon library for ProjectX FSM, Blueprint, and Timeline editors.
## All icons are authored in white (#ffffff) so callers can tint them via modulate/draw color.

const _SVGS := {
	&"state": '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><rect x="2.5" y="2.5" width="11" height="11" rx="2.5" fill="none" stroke="#ffffff" stroke-width="1.8"/><circle cx="8" cy="8" r="2" fill="#ffffff"/></svg>',
	&"blend": '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><rect x="2" y="2" width="12" height="12" rx="2" fill="none" stroke="#ffffff" stroke-width="1.8"/><path d="M2 8h12M8 2v12" fill="none" stroke="#ffffff" stroke-width="1.8"/><circle cx="10.5" cy="5.5" r="1.4" fill="#ffffff"/></svg>',
	&"alias": '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><path d="M6.5 9.5 9.5 6.5M5 7 3.2 8.8a2.3 2.3 0 0 0 3.3 3.3L8.3 10.3M11 9l1.8-1.8a2.3 2.3 0 0 0-3.3-3.3L7.7 5.7" fill="none" stroke="#ffffff" stroke-width="1.8" stroke-linecap="round"/></svg>',
	&"conduit": '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><path d="M8 2 14 8 8 14 2 8z" fill="none" stroke="#ffffff" stroke-width="1.8" stroke-linejoin="round"/></svg>',
	&"entry_flag": '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><path d="M4 14.5V2" fill="none" stroke="#ffffff" stroke-width="1.8" stroke-linecap="round"/><path d="M4 2.5h8l-2 3 2 3H4" fill="#ffffff" fill-opacity="0.35" stroke="#ffffff" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/></svg>',
	&"bp_event": '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><path d="M9 1 3 9h4l-1 6 6-8H8z" fill="#ffffff"/></svg>',
	&"bp_control": '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><path d="M4 2v5c0 2 2 3 4 3h4M4 7v7M10 7l2 3-2 3" fill="none" stroke="#ffffff" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/></svg>',
	&"bp_data": '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><ellipse cx="8" cy="4" rx="5" ry="2" fill="none" stroke="#ffffff" stroke-width="1.8"/><path d="M3 4v8c0 1.1 2.2 2 5 2s5-.9 5-2V4" fill="none" stroke="#ffffff" stroke-width="1.8"/></svg>',
	&"bp_business": '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><path d="M8 1.5v3M8 11.5v3M1.5 8h3M11.5 8h3" fill="none" stroke="#ffffff" stroke-width="1.8" stroke-linecap="round"/><circle cx="8" cy="8" r="2.5" fill="none" stroke="#ffffff" stroke-width="1.8"/></svg>',
	&"track_state": '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><path d="M8 1.5 2.5 4v4c0 3.8 2.5 5.8 5.5 6.8 3-1 5.5-3 5.5-6.8V4z" fill="none" stroke="#ffffff" stroke-width="1.8" stroke-linejoin="round"/></svg>',
	&"track_behavior": '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><path d="M2 8h10M9 4l4 4-4 4" fill="none" stroke="#ffffff" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/></svg>',
	&"track_tag": '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><path d="M2 2.5h5.8l5.7 5.7-5.8 5.8-5.7-5.7z" fill="none" stroke="#ffffff" stroke-width="1.8" stroke-linejoin="round"/><circle cx="5.5" cy="5.5" r="1" fill="#ffffff"/></svg>',
	&"track_blueprint": '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><rect x="1.5" y="2" width="5" height="4" rx="1" fill="none" stroke="#ffffff" stroke-width="1.8"/><rect x="9.5" y="10" width="5" height="4" rx="1" fill="none" stroke="#ffffff" stroke-width="1.8"/><path d="M6.5 4H9a2 2 0 0 1 2 2v4" fill="none" stroke="#ffffff" stroke-width="1.8" stroke-linecap="round"/></svg>',
	&"pin_exec": '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 12 12"><polygon points="1,1 7,1 11,6 7,11 1,11" fill="#ffffff" stroke="#141414" stroke-width="1.2" stroke-linejoin="round"/></svg>',
	&"pin_exec_hollow": '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 12 12"><polygon points="1.5,1.5 6.8,1.5 10.5,6 6.8,10.5 1.5,10.5" fill="none" stroke="#ffffff" stroke-width="1.6" stroke-linejoin="round"/></svg>',
	&"pin_data": '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 12 12"><circle cx="6" cy="6" r="4" fill="#ffffff" stroke="#141414" stroke-width="1.3"/></svg>',
	&"pin_data_hollow": '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 12 12"><circle cx="6" cy="6" r="3.8" fill="none" stroke="#ffffff" stroke-width="2.0"/></svg>',
}

static var _cache: Dictionary = {}


static func texture(name: StringName, size_px: int = 14) -> Texture2D:
	var key := "%s:%d" % [String(name), size_px]
	if _cache.has(key):
		return _cache[key]
	var svg: String = _SVGS.get(name, "")
	if svg.is_empty():
		return null
	var vb := 12.0 if String(name).begins_with("pin_") else 16.0
	var img := Image.new()
	var err := img.load_svg_from_string(svg, float(size_px) * 2.0 / vb)
	if err != OK:
		return null
	var tex := ImageTexture.create_from_image(img)
	tex.set_size_override(Vector2i(size_px, size_px))
	_cache[key] = tex
	return tex


static func icon_name_for_category(category: String) -> StringName:
	match category:
		"state": return &"state"
		"blend": return &"blend"
		"alias": return &"alias"
		"conduit": return &"conduit"
		"event": return &"bp_event"
		"control": return &"bp_control"
		"data": return &"bp_data"
		"business": return &"bp_business"
	return &"bp_data"
