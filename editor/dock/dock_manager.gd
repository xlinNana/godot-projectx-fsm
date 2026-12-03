@tool
extends Node
## Central coordinator for ProjectX's Unreal Engine-style multi-window docking system.
## Manages DockHostWindows, DockTabs, cross-window dragging, active tab/document
## tracking, external plugin panels (e.g., projectx_tags), and JSON layout persistence.

const DockTree = preload("res://addons/projectx_fsm/editor/dock/dock_tree.gd")
const DockTab = preload("res://addons/projectx_fsm/editor/dock/dock_tab.gd")
const DockHostWindow = preload("res://addons/projectx_fsm/editor/dock/dock_host_window.gd")
const DockDragController = preload("res://addons/projectx_fsm/editor/dock/dock_drag_controller.gd")

const LAYOUT_SCHEMA_VERSION := 1
const LAYOUT_FILENAME := "projectx_dock_layout.json"
const MAIN_WINDOW_ID := "main"
const META_KEY := &"projectx_dock_manager"
const GROUP_NAME := &"projectx_dock_manager"
const UNSET_SCREEN_POS := Vector2i(-2147483648, -2147483648)

signal active_tab_changed(tab_id: String)
signal active_document_changed(tab_id: String)
signal tab_closed(tab_id: String)
signal layout_changed()
signal reset_layout_requested()
signal main_window_hidden()

var layout_file_path: String = ""
var host_parent: Node = null
var default_shortcut_handler: Callable = Callable()
var default_layout_callback: Callable = Callable()

var _windows: Dictionary = {}
var _mru_window_ids: Array[String] = []
var _main_window: DockHostWindow = null
var _tabs: Dictionary = {}
var _external_tab_ids: Dictionary = {}
var _active_tab_id: String = ""
var _active_document_tab_id: String = ""
var _saved_layout: Dictionary = {}
var _role_placements: Dictionary = {}
var _next_window_index: int = 1
var _drag_controller: DockDragController = null
var _save_timer: Timer = null
var _suppress_layout_save: bool = false
var _pending_window_close_id: String = ""


func _init() -> void:
	name = "ProjectXDockManager"


func _enter_tree() -> void:
	if not is_in_group(GROUP_NAME):
		add_to_group(GROUP_NAME)
	Engine.set_meta(META_KEY, self)
	_ensure_helpers()


func _exit_tree() -> void:
	_pending_window_close_id = ""
	if is_instance_valid(_drag_controller):
		_drag_controller.cancel_drag()
	if is_instance_valid(_save_timer) and not _save_timer.is_stopped():
		_save_timer.stop()
		save_layout()
	if Engine.has_meta(META_KEY) and Engine.get_meta(META_KEY) == self:
		Engine.remove_meta(META_KEY)

	# Detach all live tab contents safely without freeing caller/external controls.
	for win in _windows.values():
		if is_instance_valid(win):
			(win as DockHostWindow).detach_mounted_contents(false)
			win.queue_free()
	_windows.clear()
	_mru_window_ids.clear()
	_main_window = null
	_tabs.clear()
	_external_tab_ids.clear()


func _ensure_helpers() -> void:
	if not is_instance_valid(_drag_controller):
		_drag_controller = DockDragController.new()
		_drag_controller.configure(self)
		add_child(_drag_controller)
	if not is_instance_valid(_save_timer):
		_save_timer = Timer.new()
		_save_timer.name = "DockLayoutSaveTimer"
		_save_timer.one_shot = true
		_save_timer.wait_time = 0.35
		_save_timer.timeout.connect(save_layout)
		add_child(_save_timer)


func get_host_parent() -> Node:
	if is_instance_valid(host_parent):
		return host_parent
	if Engine.is_editor_hint() and Engine.has_singleton(&"EditorInterface"):
		var ei = Engine.get_singleton(&"EditorInterface")
		if ei != null and ei.has_method("get_base_control"):
			var base: Node = ei.get_base_control()
			if is_instance_valid(base):
				return base
	return self


func get_resolved_layout_file_path() -> String:
	if not layout_file_path.is_empty():
		return layout_file_path
	if Engine.is_editor_hint() and Engine.has_singleton(&"EditorInterface"):
		var ei = Engine.get_singleton(&"EditorInterface")
		if ei != null and ei.has_method("get_editor_paths"):
			var paths = ei.get_editor_paths()
			if paths != null and paths.has_method("get_project_settings_dir"):
				return String(paths.get_project_settings_dir()).path_join(LAYOUT_FILENAME)
	return ""


func create_main_window(window_title: String = "ProjectX", default_size: Vector2i = Vector2i(1400, 900), p_min_size: Vector2i = Vector2i(960, 560)) -> DockHostWindow:
	_ensure_helpers()
	if is_instance_valid(_main_window):
		_main_window.set_base_title(window_title)
		return _main_window
	if _saved_layout.is_empty():
		load_layout()

	var win := _create_host_window(MAIN_WINDOW_ID, true, window_title, default_size, p_min_size)
	win.close_hides_window = true
	win.configure_chrome("关闭窗口（保留标签页与未保存修改）", "让此编辑器保持在其他窗口上方。")
	_main_window = win
	apply_saved_window_layout(win)
	return win


func get_main_window() -> DockHostWindow:
	return _main_window if is_instance_valid(_main_window) else null


func get_windows() -> Array[DockHostWindow]:
	var result: Array[DockHostWindow] = []
	for wid in _windows.keys():
		var win = _windows[wid]
		if is_instance_valid(win):
			result.append(win as DockHostWindow)
	return result


func get_mru_windows() -> Array[DockHostWindow]:
	var result: Array[DockHostWindow] = []
	for wid in _mru_window_ids:
		if _windows.has(wid) and is_instance_valid(_windows[wid]):
			result.append(_windows[wid] as DockHostWindow)
	for wid in _windows:
		if not _mru_window_ids.has(wid) and is_instance_valid(_windows[wid]):
			result.append(_windows[wid] as DockHostWindow)
	return result


func get_window_by_id(window_id: String) -> DockHostWindow:
	if _windows.has(window_id) and is_instance_valid(_windows[window_id]):
		return _windows[window_id] as DockHostWindow
	return null


func _create_host_window(explicit_id: String, p_is_main: bool, window_title: String, default_size: Vector2i, p_min_size: Vector2i) -> DockHostWindow:
	_ensure_helpers()
	var wid := explicit_id
	if wid.is_empty():
		wid = "win_%d" % _next_window_index
		_next_window_index += 1
	else:
		if wid.begins_with("win_"):
			var suffix := wid.substr(4)
			if suffix.is_valid_int():
				_next_window_index = maxi(_next_window_index, suffix.to_int() + 1)

	var win := DockHostWindow.new()
	win.window_id = wid
	win.is_main_window = p_is_main
	win.base_title = window_title
	win.size = default_size
	win.min_size = p_min_size
	win.shortcut_dispatcher = Callable(self, "_dispatch_window_shortcut")

	win.window_focused.connect(_on_window_focused)
	win.window_close_requested.connect(_on_window_close_requested)
	win.window_geometry_changed.connect(notify_window_geometry_changed)
	win.tab_selected.connect(_on_window_tab_selected)
	win.tab_close_requested.connect(func(tid: String) -> void: close_tab(tid, false))
	win.tab_drag_requested.connect(_on_window_tab_drag_requested)
	win.tab_tear_off_requested.connect(func(tid: String) -> void: undock_tab_to_window(tid))
	win.group_focused.connect(_on_window_group_focused)
	win.split_ratio_changed.connect(_on_window_split_ratio_changed)
	win.reset_layout_requested.connect(reset_layout)

	var parent := get_host_parent()
	if is_instance_valid(parent):
		parent.add_child(win)
	_windows[wid] = win
	_touch_mru(wid)
	return win


func _destroy_host_window(win: DockHostWindow) -> void:
	if not is_instance_valid(win) or win.is_main_window:
		return
	var wid := win.window_id
	if _pending_window_close_id == wid:
		_pending_window_close_id = ""
	_windows.erase(wid)
	_mru_window_ids.erase(wid)
	win.detach_mounted_contents(false)
	win.hide()
	win.queue_free()


func _touch_mru(window_id: String) -> void:
	if window_id.is_empty():
		return
	_mru_window_ids.erase(window_id)
	_mru_window_ids.push_front(window_id)


func register_or_open_tab(config: Dictionary) -> DockTab:
	_ensure_helpers()
	var tab_id := String(config.get("tab_id", ""))
	if tab_id.is_empty():
		push_warning("DockManager.register_or_open_tab: missing tab_id.")
		return null

	var should_activate := bool(config.get("activate", true))
	var should_show := bool(config.get("show_window", true))

	if has_tab(tab_id):
		var existing: DockTab = _tabs[tab_id]
		existing.apply_config(config)
		var existing_win := get_window_for_tab(tab_id)
		if is_instance_valid(existing_win):
			existing_win.refresh_tab_visual(existing)
			if should_show:
				existing_win.show_window(should_activate)
		if should_activate:
			focus_tab(tab_id, should_show)
		return existing

	var tab := DockTab.new(config)
	_tabs[tab_id] = tab

	var target_win := _place_new_tab(tab, config)
	if not is_instance_valid(target_win):
		_tabs.erase(tab_id)
		return null

	target_win.rebuild_layout(_tabs)
	if should_activate:
		var grp := target_win.dock_tree.find_tab_group(tab_id)
		if grp != null:
			target_win.activate_tab_visual(grp.node_id, tab_id)
	if should_show:
		target_win.show_window(should_activate)
	if should_activate:
		_set_active_tab(tab_id)
	_record_role_placement_for_tab(tab, target_win)
	layout_changed.emit()
	_schedule_layout_save()
	return tab


func open_tab_in_role_or_standalone(config: Dictionary) -> DockTab:
	var merged := config.duplicate()
	if not merged.has("prefer_standalone"):
		merged["prefer_standalone"] = true
	return register_or_open_tab(merged)


func open_external_panel(config: Dictionary) -> bool:
	var tab_id := String(config.get("tab_id", ""))
	var content = config.get("content", null)
	if tab_id.is_empty() or not (content is Control) or not is_instance_valid(content):
		push_warning("DockManager.open_external_panel: invalid tab_id or content.")
		return false
	_external_tab_ids[tab_id] = true
	var tab := open_tab_in_role_or_standalone(config)
	return tab != null


func unregister_external_panel(tab_id: String) -> void:
	if tab_id.is_empty():
		return
	_external_tab_ids.erase(tab_id)
	if has_tab(tab_id):
		remove_tab(tab_id, false)


func _place_new_tab(tab: DockTab, config: Dictionary) -> DockHostWindow:
	var ignore_saved := bool(config.get("ignore_saved_layout", false))
	if not ignore_saved and not tab.layout_role.is_empty():
		var restored_win := _try_place_from_saved_role(tab, config)
		if is_instance_valid(restored_win):
			return restored_win

	var prefer_standalone := bool(config.get("prefer_standalone", false))
	if prefer_standalone:
		var solo_win := _create_host_window("", false, tab.title, tab.default_size, tab.min_size)
		solo_win.dock_tree.add_tab("", tab.tab_id, -1, true, tab.layout_role)
		return solo_win

	var target_win_id := String(config.get("target_window_id", ""))
	var target_win: DockHostWindow = get_window_by_id(target_win_id) if not target_win_id.is_empty() else get_main_window()
	if not is_instance_valid(target_win):
		target_win = _create_host_window("", false, tab.title, tab.default_size, tab.min_size)
		target_win.dock_tree.add_tab("", tab.tab_id, -1, true, tab.layout_role)
		return target_win

	var activate := bool(config.get("activate", true))
	var target_group_id := String(config.get("target_group_id", ""))
	var target_role := String(config.get("target_role", ""))
	var split_zone := int(config.get("split_zone", DockTree.Zone.NONE))
	var split_ratio := float(config.get("split_ratio", 0.5))

	var group: DockTree.DockTabGroupNode = null
	if not target_group_id.is_empty():
		group = target_win.dock_tree.find_group_by_id(target_group_id)
	if group == null and not target_role.is_empty():
		group = target_win.dock_tree.find_group_by_role(target_role)
	if group == null and not tab.layout_role.is_empty():
		group = target_win.dock_tree.find_group_by_role(tab.layout_role)

	if split_zone != DockTree.Zone.NONE:
		if target_win.dock_tree.get_tab_count() == 0:
			target_win.dock_tree.add_tab("", tab.tab_id, -1, activate, tab.layout_role)
		elif split_zone in [DockTree.Zone.ROOT_LEFT, DockTree.Zone.ROOT_RIGHT, DockTree.Zone.ROOT_TOP, DockTree.Zone.ROOT_BOTTOM] or group == null:
			target_win.dock_tree.split_root(split_zone, tab.tab_id, split_ratio, tab.layout_role)
		else:
			target_win.dock_tree.split_group(group.node_id, split_zone, tab.tab_id, split_ratio, tab.layout_role)
	else:
		var gid := group.node_id if group != null else ""
		target_win.dock_tree.add_tab(gid, tab.tab_id, -1, activate, tab.layout_role)

	return target_win


func _try_place_from_saved_role(tab: DockTab, config: Dictionary) -> DockHostWindow:
	if not _role_placements.has(tab.layout_role):
		return null
	var placement: Dictionary = _role_placements[tab.layout_role]
	if placement.is_empty():
		return null

	var mode := String(placement.get("mode", ""))
	var activate := bool(config.get("activate", true))

	if mode == "standalone":
		var solo_win := _create_host_window("", false, tab.title, tab.default_size, tab.min_size)
		var geom = placement.get("geometry", {})
		if geom is Dictionary and not geom.is_empty():
			solo_win.apply_window_geometry(geom)
		solo_win.dock_tree.add_tab("", tab.tab_id, -1, true, tab.layout_role)
		return solo_win

	if mode != "docked":
		return null

	var target_win_id := String(placement.get("window_id", ""))
	var is_main := bool(placement.get("is_main_window", target_win_id == MAIN_WINDOW_ID))
	var target_win: DockHostWindow = get_window_by_id(target_win_id)
	if not is_instance_valid(target_win) and is_main:
		target_win = get_main_window()
	if not is_instance_valid(target_win) and not is_main and not target_win_id.is_empty():
		target_win = _create_host_window(target_win_id, false, tab.title, tab.default_size, tab.min_size)
		var wgeom = placement.get("window_geometry", {})
		if wgeom is Dictionary and not wgeom.is_empty():
			target_win.apply_window_geometry(wgeom)
	if not is_instance_valid(target_win):
		return null

	if target_win.dock_tree.get_tab_count() == 0:
		target_win.dock_tree.add_tab("", tab.tab_id, -1, activate, tab.layout_role)
		return target_win

	# If an open group in target_win already claims this role, join it directly.
	var same_role_group := target_win.dock_tree.find_group_by_role(tab.layout_role)
	if same_role_group != null:
		target_win.dock_tree.add_tab(same_role_group.node_id, tab.tab_id, -1, activate, tab.layout_role)
		return target_win

	var dock_kind := String(placement.get("dock_kind", "tab"))
	if dock_kind == "tab":
		var target_group := _resolve_anchor_group(target_win.dock_tree, String(placement.get("group_id", "")), placement.get("anchor_roles", []), tab.layout_role)
		if target_group != null:
			target_win.dock_tree.add_tab(target_group.node_id, tab.tab_id, -1, activate, tab.layout_role)
			return target_win
		var split_ctx = placement.get("split_context", {})
		if split_ctx is Dictionary and not split_ctx.is_empty():
			_apply_saved_split(target_win.dock_tree, tab, split_ctx)
			return target_win
		target_win.dock_tree.add_tab("", tab.tab_id, -1, activate, tab.layout_role)
		return target_win

	if dock_kind == "split":
		_apply_saved_split(target_win.dock_tree, tab, placement)
		return target_win

	return null


func _resolve_anchor_group(tree: DockTree, group_id: String, anchor_roles: Variant, expected_role: String = "") -> DockTree.DockTabGroupNode:
	var has_anchor_roles := anchor_roles is Array and not (anchor_roles as Array).is_empty()
	if not group_id.is_empty():
		var by_id := tree.find_group_by_id(group_id)
		if by_id != null:
			if not has_anchor_roles:
				if by_id.roles.is_empty() or (not expected_role.is_empty() and by_id.has_role(expected_role)):
					return by_id
			else:
				for raw_role in anchor_roles:
					if by_id.has_role(String(raw_role)):
						return by_id
	if has_anchor_roles:
		for raw_role in anchor_roles:
			var by_role := tree.find_group_by_role(String(raw_role))
			if by_role != null:
				return by_role
	return null


func _apply_saved_split(tree: DockTree, tab: DockTab, split_data: Dictionary) -> void:
	var zone := int(split_data.get("split_zone", DockTree.Zone.RIGHT))
	var ratio := float(split_data.get("split_ratio", 0.5))
	var is_root := bool(split_data.get("is_root_split", false))
	if is_root:
		tree.split_root(zone, tab.tab_id, ratio, tab.layout_role)
		return
	var anchor := _resolve_anchor_group(tree, String(split_data.get("anchor_group_id", "")), split_data.get("anchor_roles", []))
	if anchor != null:
		tree.split_group(anchor.node_id, zone, tab.tab_id, ratio, tab.layout_role)
	else:
		tree.split_root(zone, tab.tab_id, ratio, tab.layout_role)


func reorder_tab(window_id: String, group_id: String, tab_id: String, target_index: int) -> bool:
	var win := get_window_by_id(window_id)
	if not is_instance_valid(win):
		return false
	var detach_info := win.detach_mounted_contents(true)
	if not win.dock_tree.reorder_tab(group_id, tab_id, target_index):
		win.rebuild_layout(_tabs, detach_info["views"], false)
		_invoke_after_reparent_list(detach_info["tabs"])
		return false
	win.dock_tree.set_active_tab(group_id, tab_id)
	win.rebuild_layout(_tabs, detach_info["views"], false)
	_invoke_after_reparent_list(detach_info["tabs"])
	win.activate_tab_visual(group_id, tab_id)
	_set_active_tab(tab_id)
	layout_changed.emit()
	_schedule_layout_save()
	return true


func dock_tab(tab_id: String, target_window_id: String, target_group_id: String = "", zone: int = DockTree.Zone.CENTER, insert_index: int = -1, ratio: float = 0.5) -> bool:
	if not has_tab(tab_id):
		return false
	var target_win := get_window_by_id(target_window_id)
	if not is_instance_valid(target_win):
		return false
	var tab: DockTab = _tabs[tab_id]
	var source_win := get_window_for_tab(tab_id)

	# Guard no-op self-split when moving sole tab of a single-tab window onto itself.
	if source_win == target_win and source_win.dock_tree.get_tab_count() <= 1 and zone != DockTree.Zone.NONE:
		return false

	# Same-group tab-bar reorder fast path.
	if source_win == target_win and zone == DockTree.Zone.TAB_BAR:
		var src_group := source_win.dock_tree.find_tab_group(tab_id)
		if src_group != null and src_group.node_id == target_group_id:
			return reorder_tab(target_window_id, target_group_id, tab_id, insert_index)

	var source_detach := {"views": {}, "tabs": []}
	var target_detach := {"views": {}, "tabs": []}
	if is_instance_valid(source_win):
		source_detach = source_win.detach_mounted_contents(true)
	if target_win != source_win:
		target_detach = target_win.detach_mounted_contents(true)

	# Remove from source tree first if moving across windows.
	if is_instance_valid(source_win) and source_win != target_win:
		source_win.dock_tree.remove_tab(tab_id)

	var ok := false
	match zone:
		DockTree.Zone.CENTER, DockTree.Zone.TAB_BAR:
			ok = target_win.dock_tree.add_tab(target_group_id, tab_id, insert_index, true, tab.layout_role)
		DockTree.Zone.LEFT, DockTree.Zone.RIGHT, DockTree.Zone.TOP, DockTree.Zone.BOTTOM:
			if target_group_id.is_empty() or target_win.dock_tree.find_group_by_id(target_group_id) == null:
				ok = target_win.dock_tree.split_root(zone, tab_id, ratio, tab.layout_role) != null
			else:
				ok = target_win.dock_tree.split_group(target_group_id, zone, tab_id, ratio, tab.layout_role) != null
		DockTree.Zone.ROOT_LEFT, DockTree.Zone.ROOT_RIGHT, DockTree.Zone.ROOT_TOP, DockTree.Zone.ROOT_BOTTOM:
			ok = target_win.dock_tree.split_root(zone, tab_id, ratio, tab.layout_role) != null
		_:
			ok = target_win.dock_tree.add_tab(target_group_id, tab_id, insert_index, true, tab.layout_role)

	var combined_views: Dictionary = target_detach["views"].duplicate()
	for k in source_detach["views"]:
		combined_views[k] = source_detach["views"][k]

	target_win.rebuild_layout(_tabs, combined_views, false)

	if is_instance_valid(source_win) and source_win != target_win:
		if not source_win.is_main_window and source_win.dock_tree.get_tab_count() == 0:
			_destroy_host_window(source_win)
		else:
			source_win.rebuild_layout(_tabs, source_detach["views"], false)

	var reparented_tabs: Array = []
	for t in source_detach["tabs"]:
		if not reparented_tabs.has(t):
			reparented_tabs.append(t)
	for t in target_detach["tabs"]:
		if not reparented_tabs.has(t):
			reparented_tabs.append(t)
	_invoke_after_reparent_list(reparented_tabs)

	if ok:
		var new_group := target_win.dock_tree.find_tab_group(tab_id)
		if new_group != null:
			target_win.activate_tab_visual(new_group.node_id, tab_id)
		target_win.show_window(true)
		_set_active_tab(tab_id)
		_record_all_role_placements()
		layout_changed.emit()
		_schedule_layout_save()

	return ok


func undock_tab_to_window(tab_id: String, screen_pos: Vector2i = UNSET_SCREEN_POS, window_size: Vector2i = Vector2i.ZERO) -> DockHostWindow:
	if not has_tab(tab_id):
		return null
	var tab: DockTab = _tabs[tab_id]
	var source_win := get_window_for_tab(tab_id)

	# Already sole tab in a standalone floating window -> just reposition/focus it.
	if is_instance_valid(source_win) and not source_win.is_main_window and source_win.dock_tree.get_tab_count() <= 1:
		if screen_pos != UNSET_SCREEN_POS:
			var clamped := DockHostWindow.clamp_rect_to_screens(Rect2i(screen_pos, source_win.size))
			source_win.position = clamped.position
		source_win.show_window(true)
		_record_role_placement_for_tab(tab, source_win)
		_schedule_layout_save()
		return source_win

	var source_detach := {"views": {}, "tabs": []}
	if is_instance_valid(source_win):
		source_detach = source_win.detach_mounted_contents(true)
		source_win.dock_tree.remove_tab(tab_id)

	var desired_size := window_size if (window_size.x > 0 and window_size.y > 0) else tab.default_size
	var new_win := _create_host_window("", false, tab.title, desired_size, tab.min_size)
	if screen_pos != UNSET_SCREEN_POS:
		var clamped := DockHostWindow.clamp_rect_to_screens(Rect2i(screen_pos, desired_size))
		new_win.initial_position = Window.WINDOW_INITIAL_POSITION_ABSOLUTE
		new_win.position = clamped.position
		new_win.size = clamped.size
	elif _role_placements.has(tab.layout_role):
		var prev: Dictionary = _role_placements[tab.layout_role]
		if String(prev.get("mode", "")) == "standalone":
			var geom = prev.get("geometry", {})
			if geom is Dictionary and not geom.is_empty():
				new_win.apply_window_geometry(geom)

	new_win.dock_tree.add_tab("", tab_id, -1, true, tab.layout_role)
	new_win.rebuild_layout(_tabs, source_detach["views"], false)

	if is_instance_valid(source_win):
		if not source_win.is_main_window and source_win.dock_tree.get_tab_count() == 0:
			_destroy_host_window(source_win)
		else:
			source_win.rebuild_layout(_tabs, source_detach["views"], false)

	_invoke_after_reparent_list(source_detach["tabs"])

	var grp := new_win.dock_tree.find_tab_group(tab_id)
	if grp != null:
		new_win.activate_tab_visual(grp.node_id, tab_id)
	new_win.show_window(true)
	_set_active_tab(tab_id)
	_record_all_role_placements()
	layout_changed.emit()
	_schedule_layout_save()
	return new_win


func focus_tab(tab_id: String, bring_to_front: bool = true) -> bool:
	if not has_tab(tab_id):
		return false
	var win := get_window_for_tab(tab_id)
	if not is_instance_valid(win):
		return false
	var group := win.dock_tree.find_tab_group(tab_id)
	if group == null:
		return false
	win.activate_tab_visual(group.node_id, tab_id)
	if bring_to_front:
		win.show_window(true)
	_touch_mru(win.window_id)
	_set_active_tab(tab_id)
	return true


func close_tab(tab_id: String, force: bool = false) -> bool:
	if not has_tab(tab_id):
		return false
	var tab: DockTab = _tabs[tab_id]
	if not force:
		if not tab.closable:
			return false
		if tab.on_close_requested.is_valid():
			var decision: Variant = tab.invoke_close_requested()
			if not (decision is bool and decision):
				return false

	remove_tab(tab_id, false)
	tab.invoke_closed()
	tab_closed.emit(tab_id)
	return true


func remove_tab(tab_id: String, free_content: bool = false) -> Control:
	if not has_tab(tab_id):
		return null
	var tab: DockTab = _tabs[tab_id]
	var win := get_window_for_tab(tab_id)
	var content := tab.content

	if is_instance_valid(win):
		_record_role_placement_for_tab(tab, win)

	var was_active := (_active_tab_id == tab_id)
	var was_active_doc := (_active_document_tab_id == tab_id)
	if was_active:
		tab.invoke_deactivated()

	_tabs.erase(tab_id)
	var is_external := _external_tab_ids.has(tab_id)
	_external_tab_ids.erase(tab_id)

	if is_instance_valid(win):
		var detach_info := win.detach_mounted_contents(true)
		win.dock_tree.remove_tab(tab_id)
		if not win.is_main_window and win.dock_tree.get_tab_count() == 0:
			_destroy_host_window(win)
		else:
			win.rebuild_layout(_tabs, detach_info["views"], false)
			var remaining_tabs: Array = []
			for t in detach_info["tabs"]:
				if t != tab:
					remaining_tabs.append(t)
			_invoke_after_reparent_list(remaining_tabs)

	if is_instance_valid(content):
		if content.get_parent() != null:
			content.get_parent().remove_child(content)
		if free_content and not is_external:
			content.queue_free()
			content = null

	if was_active:
		_select_fallback_active_tab(win if is_instance_valid(win) else null)
	if was_active_doc:
		_select_fallback_active_document(win if is_instance_valid(win) else null)

	layout_changed.emit()
	_schedule_layout_save()

	if is_instance_valid(win) and win.window_id == _pending_window_close_id and win.dock_tree.get_tab_count() > 0:
		call_deferred("_continue_pending_window_close", win.window_id)

	return content


func has_tab(tab_id: String) -> bool:
	return _tabs.has(tab_id)


func get_tab(tab_id: String) -> DockTab:
	return _tabs.get(tab_id, null)


func get_all_tab_ids() -> Array[String]:
	var ids: Array[String] = []
	for tid in _tabs.keys():
		ids.append(String(tid))
	return ids


func get_window_for_tab(tab_id: String) -> DockHostWindow:
	for wid in _windows:
		var win = _windows[wid]
		if is_instance_valid(win) and (win as DockHostWindow).dock_tree.find_tab_group(tab_id) != null:
			return win as DockHostWindow
	return null


func get_active_tab_id() -> String:
	return _active_tab_id


func get_active_document_tab_id() -> String:
	return _active_document_tab_id


func set_tab_title(tab_id: String, p_title: String) -> void:
	if not has_tab(tab_id):
		return
	var tab: DockTab = _tabs[tab_id]
	tab.title = p_title
	var win := get_window_for_tab(tab_id)
	if is_instance_valid(win):
		win.refresh_tab_visual(tab)


func set_tab_dirty(tab_id: String, p_dirty: bool) -> void:
	if not has_tab(tab_id):
		return
	var tab: DockTab = _tabs[tab_id]
	if tab.dirty == p_dirty:
		return
	tab.dirty = p_dirty
	var win := get_window_for_tab(tab_id)
	if is_instance_valid(win):
		win.refresh_tab_visual(tab)


func set_tab_tooltip(tab_id: String, p_tooltip: String) -> void:
	if not has_tab(tab_id):
		return
	var tab: DockTab = _tabs[tab_id]
	tab.tooltip = p_tooltip
	var win := get_window_for_tab(tab_id)
	if is_instance_valid(win):
		win.refresh_tab_visual(tab)


func set_tab_icon(tab_id: String, p_icon: Texture2D) -> void:
	if not has_tab(tab_id):
		return
	var tab: DockTab = _tabs[tab_id]
	tab.icon = p_icon
	var win := get_window_for_tab(tab_id)
	if is_instance_valid(win):
		win.refresh_tab_visual(tab)


func get_role_placement(layout_role: String) -> Dictionary:
	return (_role_placements.get(layout_role, {}) as Dictionary).duplicate(true)


func set_role_placement(layout_role: String, placement: Dictionary) -> void:
	if layout_role.is_empty():
		return
	_role_placements[layout_role] = placement.duplicate(true)
	_schedule_layout_save()


func has_saved_docked_placement(layout_role: String) -> bool:
	if not _role_placements.has(layout_role):
		return false
	return String((_role_placements[layout_role] as Dictionary).get("mode", "")) == "docked"


func apply_saved_window_layout(win: DockHostWindow) -> void:
	if not is_instance_valid(win):
		return
	var windows_data = _saved_layout.get("windows", {})
	if not (windows_data is Dictionary) or not windows_data.has(win.window_id):
		return
	var wdata: Dictionary = windows_data[win.window_id]
	win.apply_window_geometry(wdata)


func notify_window_geometry_changed(window_id: String) -> void:
	var win := get_window_by_id(window_id)
	if not is_instance_valid(win):
		return
	_record_role_placements_for_window(win)
	_schedule_layout_save()


func save_layout() -> bool:
	if _suppress_layout_save:
		return false
	_record_all_role_placements()
	var windows_out := {}
	for wid in _windows:
		var win = _windows[wid]
		if not is_instance_valid(win):
			continue
		var host := win as DockHostWindow
		var geom := host.get_window_geometry()
		windows_out[wid] = {
			"window_id": wid,
			"is_main": host.is_main_window,
			"rect": geom["rect"],
			"maximized": geom["maximized"],
			"pinned": geom["pinned"],
			"tree": host.dock_tree.serialize(),
		}
	var payload := {
		"version": LAYOUT_SCHEMA_VERSION,
		"windows": windows_out,
		"role_placements": _role_placements.duplicate(true),
	}
	_saved_layout = payload

	var path := get_resolved_layout_file_path()
	if path.is_empty():
		return false
	var dir_path := path.get_base_dir()
	if not dir_path.is_empty():
		DirAccess.make_dir_recursive_absolute(dir_path)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(payload, "\t"))
	file.close()
	return true


func load_layout() -> Dictionary:
	var path := get_resolved_layout_file_path()
	if path.is_empty() or not FileAccess.file_exists(path):
		return {}
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		return {}
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return {}
	_saved_layout = parsed
	var raw_roles = parsed.get("role_placements", {})
	if raw_roles is Dictionary:
		_role_placements = raw_roles.duplicate(true)
	else:
		_role_placements = {}
	return _saved_layout


func reset_layout() -> void:
	_pending_window_close_id = ""
	if is_instance_valid(_drag_controller):
		_drag_controller.cancel_drag()
	if is_instance_valid(_save_timer):
		_save_timer.stop()

	_saved_layout.clear()
	_role_placements.clear()

	var path := get_resolved_layout_file_path()
	if not path.is_empty() and FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)

	reset_layout_requested.emit()

	if default_layout_callback.is_valid():
		_suppress_layout_save = true
		default_layout_callback.call()
		_suppress_layout_save = false
	elif is_instance_valid(_main_window):
		_apply_builtin_reset_to_main()

	layout_changed.emit()
	save_layout()


func _apply_builtin_reset_to_main() -> void:
	_suppress_layout_save = true
	var main := _main_window
	var all_views := {}
	var all_detached_tabs: Array = []

	for win in get_windows():
		var info := win.detach_mounted_contents(true)
		for k in info["views"]:
			all_views[k] = info["views"][k]
		for t in info["tabs"]:
			if not all_detached_tabs.has(t):
				all_detached_tabs.append(t)

	for win in get_windows():
		if not win.is_main_window:
			_destroy_host_window(win)

	main.dock_tree = DockTree.new()
	var group := main.dock_tree.ensure_root_group()
	for tid in _tabs:
		var tab: DockTab = _tabs[tid]
		main.dock_tree.add_tab(group.node_id, tab.tab_id, -1, false, tab.layout_role)
	if not _active_tab_id.is_empty() and group.tab_ids.has(_active_tab_id):
		group.active_tab_id = _active_tab_id
	elif not group.tab_ids.is_empty():
		group.active_tab_id = group.tab_ids[0]

	main.rebuild_layout(_tabs, all_views, false)
	_invoke_after_reparent_list(all_detached_tabs)
	main.show_window(true)
	_suppress_layout_save = false


func _schedule_layout_save() -> void:
	if _suppress_layout_save:
		return
	if is_instance_valid(_save_timer) and _save_timer.is_inside_tree():
		_save_timer.start()


func _record_all_role_placements() -> void:
	for win in get_windows():
		_record_role_placements_for_window(win)


func _record_role_placements_for_window(win: DockHostWindow) -> void:
	if not is_instance_valid(win):
		return
	for tid in win.dock_tree.get_all_tab_ids():
		if _tabs.has(tid):
			_record_role_placement_for_tab(_tabs[tid], win)


func _record_role_placement_for_tab(tab: DockTab, win: DockHostWindow) -> void:
	if tab == null or tab.layout_role.is_empty() or not is_instance_valid(win):
		return
	if not win.is_main_window and win.dock_tree.get_tab_count() <= 1:
		_role_placements[tab.layout_role] = {
			"mode": "standalone",
			"window_id": win.window_id,
			"geometry": win.get_window_geometry(),
		}
		return

	var group := win.dock_tree.find_tab_group(tab.tab_id)
	if group == null:
		return
	var split_ctx := win.dock_tree.get_split_context_for_group(group.node_id)
	if group.tab_ids.size() > 1:
		var other_roles: Array[String] = []
		for role in group.roles:
			if role != tab.layout_role and not other_roles.has(role):
				other_roles.append(role)
		for other_tid in group.tab_ids:
			if other_tid == tab.tab_id or not _tabs.has(other_tid):
				continue
			var other_role: String = (_tabs[other_tid] as DockTab).layout_role
			if not other_role.is_empty() and other_role != tab.layout_role and not other_roles.has(other_role):
				other_roles.append(other_role)
		_role_placements[tab.layout_role] = {
			"mode": "docked",
			"dock_kind": "tab",
			"window_id": win.window_id,
			"is_main_window": win.is_main_window,
			"group_id": group.node_id,
			"anchor_roles": other_roles,
			"split_context": split_ctx,
			"window_geometry": win.get_window_geometry(),
		}
	else:
		_role_placements[tab.layout_role] = {
			"mode": "docked",
			"dock_kind": "split",
			"window_id": win.window_id,
			"is_main_window": win.is_main_window,
			"group_id": group.node_id,
			"split_zone": int(split_ctx.get("split_zone", DockTree.Zone.RIGHT)),
			"split_ratio": float(split_ctx.get("split_ratio", 0.5)),
			"anchor_group_id": String(split_ctx.get("anchor_group_id", "")),
			"anchor_roles": split_ctx.get("anchor_roles", []),
			"is_root_split": bool(split_ctx.get("is_root_split", false)),
			"window_geometry": win.get_window_geometry(),
		}


func _set_active_tab(tab_id: String) -> void:
	if tab_id == _active_tab_id:
		if not tab_id.is_empty() and _tabs.has(tab_id):
			var cur: DockTab = _tabs[tab_id]
			if cur.is_document and _active_document_tab_id != tab_id:
				_active_document_tab_id = tab_id
				active_document_changed.emit(tab_id)
		return

	if not _active_tab_id.is_empty() and _tabs.has(_active_tab_id):
		(_tabs[_active_tab_id] as DockTab).invoke_deactivated()

	_active_tab_id = tab_id
	if not _active_tab_id.is_empty() and _tabs.has(_active_tab_id):
		var next_tab: DockTab = _tabs[_active_tab_id]
		next_tab.invoke_activated()
		active_tab_changed.emit(_active_tab_id)
		if next_tab.is_document and _active_document_tab_id != _active_tab_id:
			_active_document_tab_id = _active_tab_id
			active_document_changed.emit(_active_document_tab_id)
	else:
		active_tab_changed.emit("")


func _select_fallback_active_tab(preferred_win: DockHostWindow) -> void:
	if is_instance_valid(preferred_win):
		var candidate := preferred_win.get_focused_tab_id()
		if not candidate.is_empty() and _tabs.has(candidate):
			_set_active_tab(candidate)
			return
	for win in get_mru_windows():
		var candidate := win.get_focused_tab_id()
		if not candidate.is_empty() and _tabs.has(candidate):
			_set_active_tab(candidate)
			return
	_set_active_tab("")


func _select_fallback_active_document(preferred_win: DockHostWindow) -> void:
	var search_order: Array[DockHostWindow] = []
	if is_instance_valid(preferred_win):
		search_order.append(preferred_win)
	for win in get_mru_windows():
		if not search_order.has(win):
			search_order.append(win)

	for win in search_order:
		for group in win.dock_tree.get_all_groups():
			if not group.active_tab_id.is_empty() and _tabs.has(group.active_tab_id):
				var active_tab: DockTab = _tabs[group.active_tab_id]
				if active_tab.is_document:
					_active_document_tab_id = active_tab.tab_id
					active_document_changed.emit(_active_document_tab_id)
					return
		for tid in win.dock_tree.get_all_tab_ids():
			if _tabs.has(tid) and (_tabs[tid] as DockTab).is_document:
				_active_document_tab_id = tid
				active_document_changed.emit(_active_document_tab_id)
				return

	_active_document_tab_id = ""
	active_document_changed.emit("")


func _invoke_after_reparent_list(tabs: Array) -> void:
	for tab in tabs:
		if tab != null and _tabs.has(tab.tab_id):
			tab.invoke_after_reparent()


func _on_window_focused(window_id: String) -> void:
	_touch_mru(window_id)
	var win := get_window_by_id(window_id)
	if is_instance_valid(win):
		var focused_tid := win.get_focused_tab_id()
		if not focused_tid.is_empty():
			_set_active_tab(focused_tid)


func _on_window_group_focused(window_id: String, group_id: String) -> void:
	_touch_mru(window_id)
	var win := get_window_by_id(window_id)
	if not is_instance_valid(win):
		return
	var group := win.dock_tree.find_group_by_id(group_id)
	if group != null and not group.active_tab_id.is_empty():
		_set_active_tab(group.active_tab_id)


func _on_window_tab_selected(window_id: String, _group_id: String, tab_id: String) -> void:
	_touch_mru(window_id)
	_set_active_tab(tab_id)
	_schedule_layout_save()


func _on_window_tab_drag_requested(window_id: String, group_id: String, tab_id: String, screen_pos: Vector2i, grab_offset: Vector2) -> void:
	var win := get_window_by_id(window_id)
	if not is_instance_valid(win) or not _tabs.has(tab_id):
		return
	var tab: DockTab = _tabs[tab_id]
	_ensure_helpers()
	_drag_controller.begin_drag(win, group_id, tab_id, tab.display_title(), screen_pos, grab_offset, tab.icon)


func _on_window_split_ratio_changed(window_id: String) -> void:
	var win := get_window_by_id(window_id)
	if is_instance_valid(win):
		_record_role_placements_for_window(win)
	layout_changed.emit()
	_schedule_layout_save()


func cancel_pending_window_close(window_id: String = "") -> void:
	if window_id.is_empty() or _pending_window_close_id == window_id:
		_pending_window_close_id = ""


func _continue_pending_window_close(window_id: String) -> void:
	if _pending_window_close_id != window_id:
		return
	var win := get_window_by_id(window_id)
	if not is_instance_valid(win):
		_pending_window_close_id = ""
		return
	_on_window_close_requested(window_id)


func _on_window_close_requested(window_id: String) -> void:
	var win := get_window_by_id(window_id)
	if not is_instance_valid(win):
		return
	if win.close_hides_window:
		win.hide()
		if win.is_main_window:
			main_window_hidden.emit()
		return

	var tab_ids := win.dock_tree.get_all_tab_ids().duplicate()
	var dirty_closable: Array[String] = []
	var vetoable_closable: Array[String] = []
	var clean_closable: Array[String] = []
	var non_closable: Array[String] = []
	for tid in tab_ids:
		if not _tabs.has(tid):
			continue
		var tab: DockTab = _tabs[tid]
		if not tab.closable:
			non_closable.append(tid)
		elif tab.dirty:
			dirty_closable.append(tid)
		elif tab.on_close_requested.is_valid():
			vetoable_closable.append(tid)
		else:
			clean_closable.append(tid)

	var close_queue: Array[String] = []
	close_queue.append_array(dirty_closable)
	close_queue.append_array(vetoable_closable)
	close_queue.append_array(clean_closable)

	for tid in close_queue:
		if not has_tab(tid):
			continue
		if not close_tab(tid, false):
			_pending_window_close_id = window_id
			return

	if _pending_window_close_id == window_id:
		_pending_window_close_id = ""

	# If only non-closable tabs remain in a floating window (e.g., torn-off Properties),
	# dock them back into the main window so the floating window can close cleanly.
	if is_instance_valid(win) and is_instance_valid(_main_window) and not non_closable.is_empty():
		var remaining := win.dock_tree.get_all_tab_ids()
		var all_non_closable := not remaining.is_empty()
		for tid in remaining:
			if _tabs.has(tid) and (_tabs[tid] as DockTab).closable:
				all_non_closable = false
				break
		if all_non_closable:
			for tid in remaining.duplicate():
				dock_tab(tid, _main_window.window_id, "", DockTree.Zone.RIGHT, -1, 0.72)


func _dispatch_window_shortcut(_window_id: String, active_tab_id: String, event: InputEventKey) -> bool:
	if not active_tab_id.is_empty() and _tabs.has(active_tab_id):
		var tab: DockTab = _tabs[active_tab_id]
		if tab.invoke_shortcut(event):
			return true
	if default_shortcut_handler.is_valid():
		var result: Variant = null
		if default_shortcut_handler.get_argument_count() <= 1:
			result = default_shortcut_handler.call(event)
		else:
			result = default_shortcut_handler.call(event, active_tab_id)
		if result is bool and result:
			return true
	return false
