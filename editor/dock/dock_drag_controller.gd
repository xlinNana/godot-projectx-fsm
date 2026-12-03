@tool
extends Node
## Pointer-tracking cross-window drag controller for ProjectX docking.
## Polls DisplayServer.mouse_get_position() and MOUSE_BUTTON_LEFT instead of
## using Window.start_drag() or Control._get_drag_data(), and keeps the source
## window alive until mouse release (Win32 mouse-capture rule).

const DockTree = preload("res://addons/projectx_fsm/editor/dock/dock_tree.gd")
const DockDropOverlay = preload("res://addons/projectx_fsm/editor/dock/dock_drop_overlay.gd")
const DockDragGhost = preload("res://addons/projectx_fsm/editor/dock/dock_drag_ghost.gd")
const DockHostWindow = preload("res://addons/projectx_fsm/editor/dock/dock_host_window.gd")
const DockTabGroup = preload("res://addons/projectx_fsm/editor/dock/dock_tab_group.gd")

const EDGE_BAND_RATIO := 0.22
const TAB_BAR_VERTICAL_TOLERANCE := 6.0

var _manager: Node = null
var _ghost: DockDragGhost = null
var _dragging: bool = false
var _source_window: DockHostWindow = null
var _source_group_id: String = ""
var _tab_id: String = ""
var _tab_title: String = ""
var _grab_offset := Vector2.ZERO
var _last_hovered_window: DockHostWindow = null
var _current_target: Dictionary = {}


func _init() -> void:
	name = "DockDragController"
	set_process(false)


func configure(manager: Node) -> void:
	_manager = manager


func _exit_tree() -> void:
	cancel_drag()
	if is_instance_valid(_ghost):
		_ghost.queue_free()
		_ghost = null


func is_dragging() -> bool:
	return _dragging


func begin_drag(source_window: DockHostWindow, source_group_id: String, tab_id: String, tab_title: String, screen_pos: Vector2i, grab_offset: Vector2, tab_icon: Texture2D = null) -> void:
	if _dragging:
		cancel_drag()
	if not is_instance_valid(source_window) or tab_id.is_empty():
		return
	_dragging = true
	_source_window = source_window
	_source_group_id = source_group_id
	_tab_id = tab_id
	_tab_title = tab_title
	_grab_offset = grab_offset
	_last_hovered_window = null
	_current_target = {}

	_ensure_ghost()
	if is_instance_valid(_ghost):
		_ghost.begin_drag(tab_title, screen_pos, tab_icon)
	set_process(true)
	_update_drag(screen_pos)


func cancel_drag() -> void:
	if not _dragging:
		return
	_dragging = false
	set_process(false)
	_clear_all_overlays()
	if is_instance_valid(_ghost):
		_ghost.end_drag()
	_source_window = null
	_source_group_id = ""
	_tab_id = ""
	_tab_title = ""
	_last_hovered_window = null
	_current_target = {}


func _ensure_ghost() -> void:
	if is_instance_valid(_ghost):
		return
	if _manager == null or not is_instance_valid(_manager):
		return
	_ghost = DockDragGhost.new()
	var host_parent: Node = _manager.get_host_parent() if _manager.has_method("get_host_parent") else _manager
	if is_instance_valid(host_parent):
		host_parent.add_child(_ghost)


func _process(_delta: float) -> void:
	if not _dragging:
		set_process(false)
		return
	if Input.is_key_pressed(KEY_ESCAPE):
		cancel_drag()
		return
	var screen_pos := DisplayServer.mouse_get_position()
	if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_finish_drag(screen_pos)
		return
	_update_drag(screen_pos)


func _update_drag(screen_pos: Vector2i) -> void:
	var target := evaluate_drop_at_screen_pos(screen_pos)
	_current_target = target
	var target_win: DockHostWindow = target.get("window", null)

	if is_instance_valid(_last_hovered_window) and _last_hovered_window != target_win:
		_last_hovered_window.get_drop_overlay().clear_drop_state()
	_last_hovered_window = target_win

	var is_sole_self := _is_sole_tab_self(target_win)
	var zone := int(target.get("zone", DockTree.Zone.NONE))
	if is_instance_valid(target_win) and not is_sole_self:
		target_win.get_drop_overlay().set_drop_state({
			"active": true,
			"zone": zone,
			"preview_rect": target.get("preview_rect", Rect2()),
			"pane_rect": target.get("pane_rect", Rect2()),
			"dock_area_rect": target.get("dock_area_rect", Rect2()),
			"tab_bar_rect": target.get("tab_bar_rect", Rect2()),
			"indicator_x": float(target.get("indicator_x", 0.0)),
			"show_compass": bool(target.get("show_compass", false)),
			"show_outer_edges": bool(target.get("show_outer_edges", false)),
			"allow_center": bool(target.get("allow_center", true)),
			"allow_pane_splits": bool(target.get("allow_pane_splits", true)),
		})
	elif is_instance_valid(target_win):
		target_win.get_drop_overlay().clear_drop_state()

	if is_instance_valid(_ghost):
		_ghost.update_drag(screen_pos, zone, _is_sole_tab_of_floating_source())


func _finish_drag(screen_pos: Vector2i) -> void:
	var target := evaluate_drop_at_screen_pos(screen_pos)
	var source_win := _source_window
	var source_group := _source_group_id
	var tab_id := _tab_id
	var grab_offset := _grab_offset
	var was_sole_floating := _is_sole_tab_of_floating_source()
	var was_sole_tab := _is_sole_tab_of_source()

	cancel_drag()

	if _manager == null or not is_instance_valid(_manager) or tab_id.is_empty():
		return

	var target_win: DockHostWindow = target.get("window", null)
	var zone := int(target.get("zone", DockTree.Zone.NONE))
	var target_group_id := String(target.get("group_id", ""))
	var insert_index := int(target.get("insert_index", -1))

	if is_instance_valid(target_win) and zone != DockTree.Zone.NONE:
		if zone == DockTree.Zone.TAB_BAR and target_win == source_win and target_group_id == source_group:
			_manager.reorder_tab(target_win.window_id, target_group_id, tab_id, insert_index)
		else:
			var ratio := _default_ratio_for_zone(zone)
			_manager.dock_tab(tab_id, target_win.window_id, target_group_id, zone, insert_index, ratio)
		return

	var scale := source_win.content_scale_factor if (is_instance_valid(source_win) and source_win.content_scale_factor > 0.0) else 1.0
	var offset_px := Vector2i(roundi(grab_offset.x * scale), roundi(grab_offset.y * scale))

	# Sole tab of a floating window dropped outside any other dock zone -> move window smoothly.
	if was_sole_floating and is_instance_valid(source_win):
		var new_pos := screen_pos - offset_px
		var clamped := DockHostWindow.clamp_rect_to_screens(Rect2i(new_pos, source_win.size))
		source_win.position = clamped.position
		if DisplayServer.get_name() != "headless":
			source_win.move_to_foreground()
			source_win.grab_focus()
		_manager.notify_window_geometry_changed(source_win.window_id)
		return

	# Sole tab of the main window dropped back inside the main window -> no-op.
	if was_sole_tab and is_instance_valid(source_win) and source_win.is_main_window and target_win == source_win:
		return

	var tear_pos := screen_pos - offset_px
	_manager.undock_tab_to_window(tab_id, tear_pos)


func evaluate_drop_at_screen_pos(screen_pos: Vector2i) -> Dictionary:
	var target_win := _find_window_at_screen_pos(screen_pos)
	if not is_instance_valid(target_win):
		return {"window": null, "zone": DockTree.Zone.NONE}

	if _is_sole_tab_self(target_win):
		return {"window": target_win, "zone": DockTree.Zone.NONE}

	var local_pos := target_win.screen_to_local(screen_pos)
	var dock_rect := target_win.get_dock_area_rect()
	if not dock_rect.has_area() or not dock_rect.has_point(local_pos):
		return {"window": target_win, "zone": DockTree.Zone.NONE}

	# Empty host window (e.g., main window with 0 tabs): dock into center.
	if target_win.dock_tree.get_tab_count() == 0:
		return {
			"window": target_win,
			"group_id": "",
			"zone": DockTree.Zone.CENTER,
			"insert_index": 0,
			"preview_rect": dock_rect,
			"pane_rect": dock_rect,
			"dock_area_rect": dock_rect,
			"show_compass": true,
			"show_outer_edges": false,
			"allow_center": true,
			"allow_pane_splits": false,
		}

	var show_outer := target_win.dock_tree.get_group_count() > 1
	if show_outer:
		var outer_rects := DockDropOverlay.get_outer_edge_rects(dock_rect)
		for z in outer_rects:
			if (outer_rects[z] as Rect2).has_point(local_pos):
				var zone_val := int(z)
				return {
					"window": target_win,
					"group_id": "",
					"zone": zone_val,
					"insert_index": -1,
					"preview_rect": DockDropOverlay.compute_preview_rect(zone_val, dock_rect, dock_rect),
					"pane_rect": Rect2(),
					"dock_area_rect": dock_rect,
					"show_compass": false,
					"show_outer_edges": true,
				}

	var hovered_group: DockTabGroup = null
	for view in target_win.get_all_tab_group_views().values():
		if is_instance_valid(view) and (view as DockTabGroup).get_pane_rect_in_window().has_point(local_pos):
			hovered_group = view as DockTabGroup
			break

	if hovered_group == null:
		return {"window": target_win, "zone": DockTree.Zone.NONE}

	var gid := hovered_group.group_id
	var pane_rect := hovered_group.get_pane_rect_in_window()
	var tab_bar_rect := hovered_group.get_tab_bar_rect_in_window()
	var expanded_bar := tab_bar_rect.grow_individual(0.0, 2.0, 0.0, TAB_BAR_VERTICAL_TOLERANCE)

	if expanded_bar.has_point(local_pos) and not target_win.is_point_in_chrome(local_pos):
		var insert_info := hovered_group.compute_tab_insert_index(local_pos)
		return {
			"window": target_win,
			"group_id": gid,
			"zone": DockTree.Zone.TAB_BAR,
			"insert_index": int(insert_info.get("index", 0)),
			"indicator_x": float(insert_info.get("indicator_x", tab_bar_rect.position.x)),
			"tab_bar_rect": tab_bar_rect,
			"pane_rect": pane_rect,
			"dock_area_rect": dock_rect,
			"preview_rect": Rect2(),
			"show_compass": false,
			"show_outer_edges": show_outer,
		}

	var group_node := target_win.dock_tree.find_group_by_id(gid)
	var is_same_single_tab_group := (
		target_win == _source_window
		and gid == _source_group_id
		and group_node != null
		and group_node.tab_ids.size() <= 1
	)
	if is_same_single_tab_group:
		return {
			"window": target_win,
			"group_id": gid,
			"zone": DockTree.Zone.NONE,
			"pane_rect": pane_rect,
			"dock_area_rect": dock_rect,
			"show_compass": false,
			"show_outer_edges": show_outer,
		}

	var allow_center := not (target_win == _source_window and gid == _source_group_id)
	var compass := DockDropOverlay.get_compass_rects(pane_rect, allow_center, true)
	var chosen_zone := DockTree.Zone.NONE
	for z in compass:
		if (compass[z] as Rect2).has_point(local_pos):
			chosen_zone = int(z)
			break

	if chosen_zone == DockTree.Zone.NONE:
		var content_rect := hovered_group.get_content_rect_in_window()
		if content_rect.has_area() and content_rect.has_point(local_pos):
			var rel_x := (local_pos.x - content_rect.position.x) / maxf(content_rect.size.x, 1.0)
			var rel_y := (local_pos.y - content_rect.position.y) / maxf(content_rect.size.y, 1.0)
			var dist_left := rel_x
			var dist_right := 1.0 - rel_x
			var dist_top := rel_y
			var dist_bottom := 1.0 - rel_y
			var min_edge := minf(minf(dist_left, dist_right), minf(dist_top, dist_bottom))
			if min_edge <= EDGE_BAND_RATIO:
				if is_equal_approx(min_edge, dist_left):
					chosen_zone = DockTree.Zone.LEFT
				elif is_equal_approx(min_edge, dist_right):
					chosen_zone = DockTree.Zone.RIGHT
				elif is_equal_approx(min_edge, dist_top):
					chosen_zone = DockTree.Zone.TOP
				else:
					chosen_zone = DockTree.Zone.BOTTOM
			elif allow_center:
				chosen_zone = DockTree.Zone.CENTER

	var preview := DockDropOverlay.compute_preview_rect(chosen_zone, pane_rect, dock_rect)
	return {
		"window": target_win,
		"group_id": gid,
		"zone": chosen_zone,
		"insert_index": -1,
		"preview_rect": preview,
		"pane_rect": pane_rect,
		"dock_area_rect": dock_rect,
		"show_compass": true,
		"show_outer_edges": show_outer,
		"allow_center": allow_center,
		"allow_pane_splits": true,
	}


func _find_window_at_screen_pos(screen_pos: Vector2i) -> DockHostWindow:
	if _manager == null or not is_instance_valid(_manager):
		return null
	var mru_windows: Array = _manager.get_mru_windows()
	var ghost_win_id := _ghost.get_window_id() if is_instance_valid(_ghost) else DisplayServer.INVALID_WINDOW_ID

	if DisplayServer.get_name() != "headless":
		var ds_win_id := DisplayServer.get_window_at_screen_position(screen_pos)
		if ds_win_id != DisplayServer.INVALID_WINDOW_ID and ds_win_id != ghost_win_id:
			var inst_id := DisplayServer.window_get_attached_instance_id(ds_win_id)
			if inst_id != 0:
				var obj := instance_from_id(inst_id)
				if obj is DockHostWindow and mru_windows.has(obj):
					var host := obj as DockHostWindow
					if host.visible and host.mode != Window.MODE_MINIMIZED:
						return host
			# Another non-dock Godot window (e.g., main editor) is covering this point.
			return null
		if ds_win_id == DisplayServer.INVALID_WINDOW_ID:
			return null

	# Fallback (ghost hit or headless mode): check MRU order.
	for win in mru_windows:
		if not is_instance_valid(win):
			continue
		var host := win as DockHostWindow
		if not host.visible or host.mode == Window.MODE_MINIMIZED:
			continue
		if Rect2i(host.position, host.size).has_point(screen_pos):
			return host
	return null


func _is_sole_tab_of_source() -> bool:
	return is_instance_valid(_source_window) and _source_window.dock_tree.get_tab_count() <= 1


func _is_sole_tab_of_floating_source() -> bool:
	return is_instance_valid(_source_window) and not _source_window.is_main_window and _source_window.dock_tree.get_tab_count() <= 1


func _is_sole_tab_self(target_win: DockHostWindow) -> bool:
	return is_instance_valid(target_win) and target_win == _source_window and _is_sole_tab_of_source()


func _clear_all_overlays() -> void:
	if _manager == null or not is_instance_valid(_manager):
		return
	for win in _manager.get_windows():
		if is_instance_valid(win):
			(win as DockHostWindow).get_drop_overlay().clear_drop_state()


static func _default_ratio_for_zone(zone: int) -> float:
	match zone:
		DockTree.Zone.ROOT_LEFT, DockTree.Zone.ROOT_TOP:
			return 0.28
		DockTree.Zone.ROOT_RIGHT, DockTree.Zone.ROOT_BOTTOM:
			return 0.72
		_:
			return 0.5
