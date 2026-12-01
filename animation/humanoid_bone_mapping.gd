@tool
extends RefCounted
## Original bone -> SkeletonProfileHumanoid name. Imports remain untouched.

static func mixamo() -> Dictionary:
	var map := {"Hips": "Hips", "Spine": "Spine", "Spine1": "Chest", "Spine2": "UpperChest", "Neck": "Neck", "Head": "Head"}
	for side in ["Left", "Right"]:
		for pair in [["Shoulder", "Shoulder"], ["Arm", "UpperArm"], ["ForeArm", "LowerArm"], ["Hand", "Hand"], ["UpLeg", "UpperLeg"], ["Leg", "LowerLeg"], ["Foot", "Foot"], ["ToeBase", "Toes"]]:
			map[side + pair[0]] = side + pair[1]
		for finger in ["Thumb", "Index", "Middle", "Ring", "Little"]:
			var segments: Array = ["Metacarpal", "Proximal", "Distal"] if finger == "Thumb" else ["Proximal", "Intermediate", "Distal"]
			for segment in range(3):
				map[side + "Hand" + ("Pinky" if finger == "Little" else finger) + str(segment + 1)] = side + finger + segments[segment]
	return map


static func find_type(node: Node, type: String) -> Node:
	if node.is_class(type): return node
	for child in node.get_children():
		var found := find_type(child, type)
		if found != null: return found
	return null
