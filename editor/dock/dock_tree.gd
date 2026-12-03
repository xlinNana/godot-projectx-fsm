@tool
extends RefCounted
## Pure-data binary split and tab-group tree model for ProjectX multi-window docking.
## Designed to be 100% testable in --headless --script without UI nodes.

enum Axis {
	HORIZONTAL = 0,
	VERTICAL = 1,
}

enum Zone {
	NONE = 0,
	CENTER = 1,
	LEFT = 2,
	RIGHT = 3,
	TOP = 4,
	BOTTOM = 5,
	ROOT_LEFT = 6,
	ROOT_RIGHT = 7,
	ROOT_TOP = 8,
	ROOT_BOTTOM = 9,
	TAB_BAR = 10,
}

const MIN_SPLIT_RATIO := 0.08
const MAX_SPLIT_RATIO := 0.92


class DockNode extends RefCounted:
	var node_id: String = ""

	func is_split() -> bool:
		return false

	func is_group() -> bool:
		return false

	func serialize() -> Dictionary:
		return {}


class DockSplitNode extends DockNode:
	var axis: int = Axis.HORIZONTAL
	var ratio: float = 0.5
	var first: DockNode = null
	var second: DockNode = null

	func _init(p_id: String = "", p_axis: int = Axis.HORIZONTAL, p_ratio: float = 0.5, p_first: DockNode = null, p_second: DockNode = null) -> void:
		node_id = p_id
		axis = p_axis
		ratio = clampf(p_ratio, MIN_SPLIT_RATIO, MAX_SPLIT_RATIO)
		first = p_first
		second = p_second

	func is_split() -> bool:
		return true

	func serialize() -> Dictionary:
		return {
			"type": "split",
			"id": node_id,
			"axis": "vertical" if axis == Axis.VERTICAL else "horizontal",
			"ratio": clampf(ratio, MIN_SPLIT_RATIO, MAX_SPLIT_RATIO),
			"first": first.serialize() if first != null else {},
			"second": second.serialize() if second != null else {},
		}


class DockTabGroupNode extends DockNode:
	var tab_ids: Array[String] = []
	var active_tab_id: String = ""
	var roles: Array[String] = []

	func _init(p_id: String = "", p_tabs: Array[String] = [], p_active: String = "", p_roles: Array[String] = []) -> void:
		node_id = p_id
		for tid in p_tabs:
			if not tid.is_empty() and not tab_ids.has(tid):
				tab_ids.append(tid)
		if not p_active.is_empty() and tab_ids.has(p_active):
			active_tab_id = p_active
		elif not tab_ids.is_empty():
			active_tab_id = tab_ids[0]
		for role in p_roles:
			add_role(role)

	func is_group() -> bool:
		return true

	func add_role(role: String) -> void:
		if not role.is_empty() and not roles.has(role):
			roles.append(role)

	func has_role(role: String) -> bool:
		return not role.is_empty() and roles.has(role)

	func serialize() -> Dictionary:
		var tabs_out: Array = []
		for tid in tab_ids:
			tabs_out.append(tid)
		var roles_out: Array = []
		for role in roles:
			roles_out.append(role)
		return {
			"type": "group",
			"id": node_id,
			"tab_ids": tabs_out,
			"active_tab_id": active_tab_id,
			"roles": roles_out,
		}


var root: DockNode = null
var _next_id: int = 1


func _alloc_id(prefix: String) -> String:
	var id := "%s%d" % [prefix, _next_id]
	_next_id += 1
	return id


func _sync_next_id_from(node_id: String) -> void:
	if node_id.length() < 2:
		return
	var num_str := node_id.substr(1)
	if num_str.is_valid_int():
		_next_id = maxi(_next_id, num_str.to_int() + 1)


func create_group(tab_ids: Array[String] = [], active_tab_id: String = "", roles: Array[String] = [], explicit_id: String = "") -> DockTabGroupNode:
	var id := explicit_id if not explicit_id.is_empty() else _alloc_id("g")
	_sync_next_id_from(id)
	return DockTabGroupNode.new(id, tab_ids, active_tab_id, roles)


func ensure_root_group(roles: Array[String] = []) -> DockTabGroupNode:
	var empty_tabs: Array[String] = []
	if root == null:
		root = create_group(empty_tabs, "", roles)
		return root as DockTabGroupNode
	if root.is_group():
		var group := root as DockTabGroupNode
		for role in roles:
			group.add_role(role)
		return group
	var groups := get_all_groups()
	if not groups.is_empty():
		return groups[0]
	root = create_group(empty_tabs, "", roles)
	return root as DockTabGroupNode


func is_empty() -> bool:
	return get_tab_count() == 0


func get_tab_count() -> int:
	return get_all_tab_ids().size()


func get_group_count() -> int:
	return get_all_groups().size()


func get_all_tab_ids() -> Array[String]:
	var result: Array[String] = []
	_collect_tabs(root, result)
	return result


func _collect_tabs(node: DockNode, out: Array[String]) -> void:
	if node == null:
		return
	if node.is_group():
		for tid in (node as DockTabGroupNode).tab_ids:
			out.append(tid)
	elif node.is_split():
		var split := node as DockSplitNode
		_collect_tabs(split.first, out)
		_collect_tabs(split.second, out)


func get_all_groups() -> Array[DockTabGroupNode]:
	var result: Array[DockTabGroupNode] = []
	_collect_groups(root, result)
	return result


func get_top_edge_group_ids() -> Array[String]:
	var result: Array[String] = []
	_collect_top_edge_groups(root, result)
	return result


func _collect_top_edge_groups(node: DockNode, out: Array[String]) -> void:
	if node == null:
		return
	if node.is_group():
		out.append(node.node_id)
	elif node.is_split():
		var split := node as DockSplitNode
		_collect_top_edge_groups(split.first, out)
		if split.axis == Axis.HORIZONTAL:
			_collect_top_edge_groups(split.second, out)


func get_top_left_group_id() -> String:
	var node := root
	while node != null and node.is_split():
		node = (node as DockSplitNode).first
	return node.node_id if node != null and node.is_group() else ""


func get_top_right_group_id() -> String:
	var node := root
	while node != null and node.is_split():
		var split := node as DockSplitNode
		node = split.second if split.axis == Axis.HORIZONTAL else split.first
	return node.node_id if node != null and node.is_group() else ""


func _collect_groups(node: DockNode, out: Array[DockTabGroupNode]) -> void:
	if node == null:
		return
	if node.is_group():
		out.append(node as DockTabGroupNode)
	elif node.is_split():
		var split := node as DockSplitNode
		_collect_groups(split.first, out)
		_collect_groups(split.second, out)


func collect_roles_in_subtree(node: DockNode) -> Array[String]:
	var result: Array[String] = []
	if node == null:
		return result
	if node.is_group():
		for role in (node as DockTabGroupNode).roles:
			if not result.has(role):
				result.append(role)
	elif node.is_split():
		var split := node as DockSplitNode
		for role in collect_roles_in_subtree(split.first):
			if not result.has(role):
				result.append(role)
		for role in collect_roles_in_subtree(split.second):
			if not result.has(role):
				result.append(role)
	return result


func find_tab_group(tab_id: String) -> DockTabGroupNode:
	if tab_id.is_empty():
		return null
	return _find_tab_group_recursive(root, tab_id)


func _find_tab_group_recursive(node: DockNode, tab_id: String) -> DockTabGroupNode:
	if node == null:
		return null
	if node.is_group():
		var group := node as DockTabGroupNode
		return group if group.tab_ids.has(tab_id) else null
	if node.is_split():
		var split := node as DockSplitNode
		var left := _find_tab_group_recursive(split.first, tab_id)
		if left != null:
			return left
		return _find_tab_group_recursive(split.second, tab_id)
	return null


func find_group_by_id(group_id: String) -> DockTabGroupNode:
	var node := find_node_by_id(group_id)
	return node as DockTabGroupNode if node != null and node.is_group() else null


func find_node_by_id(node_id: String) -> DockNode:
	if node_id.is_empty():
		return null
	return _find_node_recursive(root, node_id)


func _find_node_recursive(node: DockNode, node_id: String) -> DockNode:
	if node == null:
		return null
	if node.node_id == node_id:
		return node
	if node.is_split():
		var split := node as DockSplitNode
		var left := _find_node_recursive(split.first, node_id)
		if left != null:
			return left
		return _find_node_recursive(split.second, node_id)
	return null


func find_parent_split(node_id: String) -> DockSplitNode:
	if node_id.is_empty() or root == null or root.node_id == node_id:
		return null
	return _find_parent_split_recursive(root, node_id)


func _find_parent_split_recursive(node: DockNode, child_id: String) -> DockSplitNode:
	if node == null or not node.is_split():
		return null
	var split := node as DockSplitNode
	if (split.first != null and split.first.node_id == child_id) or (split.second != null and split.second.node_id == child_id):
		return split
	var left := _find_parent_split_recursive(split.first, child_id)
	if left != null:
		return left
	return _find_parent_split_recursive(split.second, child_id)


func find_group_by_role(role: String) -> DockTabGroupNode:
	if role.is_empty():
		return null
	for group in get_all_groups():
		if group.has_role(role):
			return group
	return null


func add_tab(group_id: String, tab_id: String, index: int = -1, activate: bool = true, role: String = "") -> bool:
	if tab_id.is_empty():
		return false
	var target: DockTabGroupNode = null
	if group_id.is_empty():
		var init_roles: Array[String] = []
		if not role.is_empty():
			init_roles.append(role)
		target = ensure_root_group(init_roles)
	else:
		target = find_group_by_id(group_id)
		if target == null:
			return false
	var existing := find_tab_group(tab_id)
	if existing == target:
		if not role.is_empty():
			target.add_role(role)
		if index >= 0:
			reorder_tab(target.node_id, tab_id, index)
		if activate:
			target.active_tab_id = tab_id
		return true
	if existing != null:
		remove_tab(tab_id)
		target = find_group_by_id(target.node_id)
		if target == null:
			return false
	if index < 0 or index >= target.tab_ids.size():
		target.tab_ids.append(tab_id)
	else:
		target.tab_ids.insert(index, tab_id)
	if not role.is_empty():
		target.add_role(role)
	if activate or target.active_tab_id.is_empty():
		target.active_tab_id = tab_id
	return true


func remove_tab(tab_id: String, keep_empty_root: bool = false) -> bool:
	var group := find_tab_group(tab_id)
	if group == null:
		return false
	var idx := group.tab_ids.find(tab_id)
	if idx < 0:
		return false
	group.tab_ids.remove_at(idx)
	if group.tab_ids.is_empty():
		group.active_tab_id = ""
		_collapse_empty_group(group, keep_empty_root)
	elif group.active_tab_id == tab_id:
		var next_idx := mini(idx, group.tab_ids.size() - 1)
		group.active_tab_id = group.tab_ids[next_idx]
	return true


func _collapse_empty_group(group: DockTabGroupNode, keep_empty_root: bool) -> void:
	if root == group:
		if not keep_empty_root:
			root = null
		return
	var parent := find_parent_split(group.node_id)
	if parent == null:
		return
	var sibling: DockNode = parent.second if parent.first == group else parent.first
	_replace_node(parent, sibling)
	_prune_degenerate_splits()


func _replace_node(target: DockNode, replacement: DockNode) -> void:
	if root == target:
		root = replacement
		return
	var parent := find_parent_split(target.node_id)
	if parent == null:
		return
	if parent.first == target:
		parent.first = replacement
	elif parent.second == target:
		parent.second = replacement


func _prune_degenerate_splits() -> void:
	root = _prune_node(root)


func _prune_node(node: DockNode) -> DockNode:
	if node == null or node.is_group():
		return node
	var split := node as DockSplitNode
	split.first = _prune_node(split.first)
	split.second = _prune_node(split.second)
	if split.first == null and split.second == null:
		return null
	if split.first == null:
		return split.second
	if split.second == null:
		return split.first
	return split


func reorder_tab(group_id: String, tab_id: String, target_index: int) -> bool:
	var group := find_group_by_id(group_id)
	if group == null:
		return false
	var current_idx := group.tab_ids.find(tab_id)
	if current_idx < 0:
		return false
	var clamped := clampi(target_index, 0, group.tab_ids.size())
	if clamped == current_idx or clamped == current_idx + 1:
		return true
	group.tab_ids.remove_at(current_idx)
	var insert_at := clamped - 1 if clamped > current_idx else clamped
	insert_at = clampi(insert_at, 0, group.tab_ids.size())
	group.tab_ids.insert(insert_at, tab_id)
	return true


func set_active_tab(group_id: String, tab_id: String) -> bool:
	var group := find_group_by_id(group_id)
	if group == null or not group.tab_ids.has(tab_id):
		return false
	group.active_tab_id = tab_id
	return true


## Splits `target_group_id` along `direction` (LEFT/RIGHT/TOP/BOTTOM) creating a new tab group
## containing `tab_id`. `ratio` is the fraction allocated to the `first` child of the new split.
func split_group(target_group_id: String, direction: int, tab_id: String, ratio: float = 0.5, role: String = "") -> DockTabGroupNode:
	if tab_id.is_empty():
		return null
	var normalized_dir := _normalize_split_direction(direction)
	if normalized_dir == Zone.NONE:
		return null
	var target := find_group_by_id(target_group_id)
	if target == null:
		return null
	var existing := find_tab_group(tab_id)
	if existing == target and target.tab_ids.size() <= 1:
		return null
	if existing != null:
		remove_tab(tab_id)
		target = find_group_by_id(target_group_id)
		if target == null:
			return null
	var new_roles: Array[String] = []
	if not role.is_empty():
		new_roles.append(role)
	var new_tabs: Array[String] = [tab_id]
	var new_group := create_group(new_tabs, tab_id, new_roles)
	var split := _make_split_for_direction(normalized_dir, target, new_group, ratio)
	_replace_node(target, split)
	return new_group


## Splits the root node along `direction` (LEFT/RIGHT/TOP/BOTTOM or ROOT_*).
## `ratio` is the fraction allocated to the `first` child of the new split.
func split_root(direction: int, tab_id: String, ratio: float = 0.5, role: String = "") -> DockTabGroupNode:
	if tab_id.is_empty():
		return null
	var normalized_dir := _normalize_split_direction(direction)
	if normalized_dir == Zone.NONE:
		return null
	var new_roles: Array[String] = []
	if not role.is_empty():
		new_roles.append(role)
	var new_tabs: Array[String] = [tab_id]
	if root == null:
		var first_group := create_group(new_tabs, tab_id, new_roles)
		root = first_group
		return first_group
	var existing := find_tab_group(tab_id)
	if existing != null:
		if get_tab_count() <= 1:
			return null
		remove_tab(tab_id)
		if root == null:
			var sole_group := create_group(new_tabs, tab_id, new_roles)
			root = sole_group
			return sole_group
	var new_group := create_group(new_tabs, tab_id, new_roles)
	root = _make_split_for_direction(normalized_dir, root, new_group, ratio)
	return new_group


func _normalize_split_direction(direction: int) -> int:
	match direction:
		Zone.LEFT, Zone.ROOT_LEFT:
			return Zone.LEFT
		Zone.RIGHT, Zone.ROOT_RIGHT:
			return Zone.RIGHT
		Zone.TOP, Zone.ROOT_TOP:
			return Zone.TOP
		Zone.BOTTOM, Zone.ROOT_BOTTOM:
			return Zone.BOTTOM
		_:
			return Zone.NONE


func _make_split_for_direction(direction: int, existing_node: DockNode, new_group: DockTabGroupNode, ratio: float) -> DockSplitNode:
	var split_id := _alloc_id("s")
	var clamped_ratio := clampf(ratio, MIN_SPLIT_RATIO, MAX_SPLIT_RATIO)
	match direction:
		Zone.LEFT:
			return DockSplitNode.new(split_id, Axis.HORIZONTAL, clamped_ratio, new_group, existing_node)
		Zone.RIGHT:
			return DockSplitNode.new(split_id, Axis.HORIZONTAL, clamped_ratio, existing_node, new_group)
		Zone.TOP:
			return DockSplitNode.new(split_id, Axis.VERTICAL, clamped_ratio, new_group, existing_node)
		Zone.BOTTOM:
			return DockSplitNode.new(split_id, Axis.VERTICAL, clamped_ratio, existing_node, new_group)
		_:
			return DockSplitNode.new(split_id, Axis.HORIZONTAL, clamped_ratio, existing_node, new_group)


## Captures how `group_id` is currently positioned relative to its parent split so
## DockManager can restore the split if the sole tab in this group is closed and reopened.
func get_split_context_for_group(group_id: String) -> Dictionary:
	var group := find_group_by_id(group_id)
	if group == null:
		return {}
	var parent := find_parent_split(group_id)
	if parent == null:
		return {}
	var is_first := parent.first == group
	var sibling: DockNode = parent.second if is_first else parent.first
	var is_root_split := parent == root
	var zone := Zone.NONE
	if parent.axis == Axis.HORIZONTAL:
		if is_root_split:
			zone = Zone.ROOT_LEFT if is_first else Zone.ROOT_RIGHT
		else:
			zone = Zone.LEFT if is_first else Zone.RIGHT
	else:
		if is_root_split:
			zone = Zone.ROOT_TOP if is_first else Zone.ROOT_BOTTOM
		else:
			zone = Zone.TOP if is_first else Zone.BOTTOM
	var anchor_roles := collect_roles_in_subtree(sibling)
	var anchor_group_id := sibling.node_id if sibling != null and sibling.is_group() else ""
	return {
		"split_zone": zone,
		"split_ratio": parent.ratio,
		"anchor_group_id": anchor_group_id,
		"anchor_roles": anchor_roles,
		"is_root_split": is_root_split,
	}


func serialize() -> Dictionary:
	return {
		"next_id": _next_id,
		"root": root.serialize() if root != null else {},
	}


func deserialize(data: Dictionary) -> void:
	root = null
	_next_id = maxi(1, int(data.get("next_id", 1)))
	var root_data = data.get("root", {})
	if root_data is Dictionary and not root_data.is_empty():
		root = _deserialize_node(root_data)
		_prune_degenerate_splits()


func _deserialize_node(data: Dictionary) -> DockNode:
	var node_type := String(data.get("type", ""))
	var id := String(data.get("id", ""))
	if node_type == "split":
		if id.is_empty():
			id = _alloc_id("s")
		else:
			_sync_next_id_from(id)
		var axis_str := String(data.get("axis", "horizontal"))
		var axis := Axis.VERTICAL if axis_str == "vertical" else Axis.HORIZONTAL
		var ratio := clampf(float(data.get("ratio", 0.5)), MIN_SPLIT_RATIO, MAX_SPLIT_RATIO)
		var first_data = data.get("first", {})
		var second_data = data.get("second", {})
		var first_node: DockNode = _deserialize_node(first_data) if first_data is Dictionary and not first_data.is_empty() else null
		var second_node: DockNode = _deserialize_node(second_data) if second_data is Dictionary and not second_data.is_empty() else null
		return DockSplitNode.new(id, axis, ratio, first_node, second_node)
	if node_type == "group":
		var tabs_typed: Array[String] = []
		var raw_tabs = data.get("tab_ids", [])
		if raw_tabs is Array:
			for item in raw_tabs:
				var tid := String(item)
				if not tid.is_empty() and not tabs_typed.has(tid):
					tabs_typed.append(tid)
		var roles_typed: Array[String] = []
		var raw_roles = data.get("roles", [])
		if raw_roles is Array:
			for item in raw_roles:
				var role := String(item)
				if not role.is_empty() and not roles_typed.has(role):
					roles_typed.append(role)
		var active := String(data.get("active_tab_id", ""))
		return create_group(tabs_typed, active, roles_typed, id)
	return null


static func from_dict(data: Dictionary) -> RefCounted:
	var script: GDScript = load("res://addons/projectx_fsm/editor/dock/dock_tree.gd")
	var tree: RefCounted = script.new()
	tree.call("deserialize", data)
	return tree
