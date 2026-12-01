@tool
extends RefCounted
const COLORS = {"blend": Color("55c6cc"), "state": Color("60a5fa"), "alias": Color("b89af2"), "conduit": Color("4fd1a1"),
	"event": Color("4dd6c6"), "control": Color("f5bb68"), "business": Color("bd9afa"), "data": Color("69b9eb")}

static func apply(node: GraphNode, category: String) -> void:
	var accent: Color = COLORS.get(category, COLORS.data)
	for selected in [false, true]:
		var panel := StyleBoxFlat.new()
		panel.bg_color = Color("202936") if not selected else Color("2a3749")
		panel.border_color = accent if selected else accent.darkened(0.55)
		panel.set_border_width_all(2 if selected else 1)
		panel.corner_radius_bottom_left = 12
		panel.corner_radius_bottom_right = 12
		panel.content_margin_left = 14
		panel.content_margin_right = 14
		panel.content_margin_bottom = 10
		panel.content_margin_top = 5
		node.add_theme_stylebox_override("panel_selected" if selected else "panel", panel)
		var header := StyleBoxFlat.new()
		header.bg_color = accent.darkened(0.63 if not selected else 0.45)
		header.corner_radius_top_left = 12
		header.corner_radius_top_right = 12
		header.content_margin_left = 14
		header.content_margin_right = 14
		header.content_margin_top = 9
		header.content_margin_bottom = 9
		node.add_theme_stylebox_override("titlebar_selected" if selected else "titlebar", header)
