@tool
extends Control
## Selection is local; visual edits request undoable changes from the host.

signal scrubbed(frame: float)
signal item_selected(item: Resource)
signal track_selected(index: int)
signal empty_clicked
signal delete_requested
signal edit_requested(item: Resource, changes: Dictionary)
signal rename_requested(item: Resource, display_name: String)
signal blueprint_open_requested(item: Resource)
signal track_reorder_requested(from_row: int, to_row: int)
signal track_toggle_requested(row: int, enabled: bool)
signal copy_requested
signal paste_requested(row: int, frame: int)
signal interval_create_requested(row: int, frame: int)
signal track_create_requested(kind: int)
const BlueprintBehavior = preload("res://addons/projectx_blueprint/interval_behavior.gd")
const IntervalBehaviorEditor = preload("res://addons/projectx_fsm/editor/interval_behavior_editor.gd")
const Track = preload("res://addons/projectx_fsm/resources/action_track.gd")
const TagBridge = preload("res://addons/projectx_fsm/editor/tag_bridge.gd")
const SystemState = preload("res://addons/projectx_fsm/resources/behaviors/system_state.gd")
const Movement = preload("res://addons/projectx_fsm/resources/behaviors/movement_policy.gd")
const Palette = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")
const IconLibrary = preload("res://addons/projectx_fsm/editor/icon_library.gd")
const EDGE_HIT_MARGIN: float = 9.0
const TRACK_DRAG_THRESHOLD: float = 5.0
const HEADER_WIDTH: float = 188.0
const CONTENT_LEFT: float = HEADER_WIDTH + 8.0
const CONTENT_RIGHT: float = 20.0
const HOVER_HINT_OFFSET := Vector2(14.0, 18.0)
const HOVER_HINT_MAX_WIDTH: float = 340.0
const TEXT := Palette.TEXT
const MUTED := Palette.MUTED
const BLUE := Palette.ACCENT
const STATE_COLOR := Palette.TRACK_STATE
const BEHAVIOR_COLOR := Palette.TRACK_BEHAVIOR
const TAG_COLOR := Palette.TRACK_TAG
const BLUEPRINT_COLOR := Palette.TRACK_BLUEPRINT
const CONFLICT := Palette.CONFLICT
enum MenuAction { EDIT_EVENT, DELETE, CREATE_INTERVAL, CREATE_TRACK, TOGGLE_TRACK }
var clip: Resource
var playhead: float = 0.0
var selected_item: Resource
var selected_track: int = -1
var _hit_regions: Array[Dictionary] = []
var _drag_item: Resource
var _drag_kind: String
var _drag_origin: int
var _press_position: Vector2
var _drag_started: bool = false
var _drag_track: int = -1
var _drop_track: int = -1
var _hover_item: Resource
var _prev_hover_item: Resource
var _hover_fade: float = 0.0
var _hover_kind: String = ""
var _scrubbing: bool = false
var _ghost: Dictionary = {}
var _menu: PopupMenu
var _menu_actions: Array[Dictionary] = []
var _name_editor: LineEdit
var _rename_item: Resource
var _rename_initial_text: String = ""
var _rename_is_track: bool = false
var _hover_track: int = -1
var _hover_toggle_track: int = -1
var _styles: Dictionary = {}
var _hover_hint: PanelContainer
var _hover_hint_style: StyleBoxFlat
var _hover_title: Label
var _hover_description: Label
var _hover_meta: Label
var _hover_hint_key: String = ""


func _ready() -> void:
	ensure_interaction()


func ensure_interaction() -> void:
	focus_mode = Control.FOCUS_ALL
	tooltip_text = "双击名称重命名 · 拖动轨道标题排序 · 右键新建或删除 · Ctrl+C / Ctrl+V 复制粘贴"
	if not mouse_exited.is_connected(_on_mouse_exited): mouse_exited.connect(_on_mouse_exited)
	if not visibility_changed.is_connected(_on_visibility_changed): visibility_changed.connect(_on_visibility_changed)
	if _menu == null:
		_menu = PopupMenu.new()
		_menu.id_pressed.connect(_on_menu_action)
		add_child(_menu)
	if _name_editor == null:
		_name_editor = LineEdit.new()
		_name_editor.text_submitted.connect(_on_name_submitted)
		_name_editor.focus_exited.connect(_on_name_focus_exited)
		_name_editor.gui_input.connect(_on_name_gui_input)
		_name_editor.hide()
		add_child(_name_editor)
	_ensure_hover_hint()


func _ensure_hover_hint() -> void:
	if is_instance_valid(_hover_hint): return
	_hover_hint = PanelContainer.new()
	_hover_hint.name = "IntervalHoverHint"
	_hover_hint.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_hover_hint.top_level = true
	_hover_hint.z_as_relative = false
	_hover_hint.z_index = 100
	_hover_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hover_hint_style = Palette.elevated_popup_surface(Color(Palette.SURFACE_ELEVATED.r, Palette.SURFACE_ELEVATED.g, Palette.SURFACE_ELEVATED.b, 0.98), Palette.BORDER_STRONG, Palette.RADIUS_MD, Vector2(12, 10))
	_hover_hint.add_theme_stylebox_override("panel", _hover_hint_style)
	var content := VBoxContainer.new()
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_theme_constant_override("separation", 4)
	_hover_hint.add_child(content)
	_hover_title = Label.new()
	_hover_title.name = "HoverTitle"
	_hover_title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_hover_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hover_title.add_theme_font_size_override("font_size", Palette.FONT_HEADING)
	_hover_title.add_theme_color_override("font_color", TEXT)
	content.add_child(_hover_title)
	_hover_description = Label.new()
	_hover_description.name = "HoverDescription"
	_hover_description.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_hover_description.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hover_description.add_theme_font_size_override("font_size", 12)
	_hover_description.add_theme_color_override("font_color", Palette.TEXT_SECONDARY)
	content.add_child(_hover_description)
	_hover_meta = Label.new()
	_hover_meta.name = "HoverMeta"
	_hover_meta.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_hover_meta.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hover_meta.add_theme_font_size_override("font_size", 11)
	_hover_meta.add_theme_color_override("font_color", MUTED)
	content.add_child(_hover_meta)
	_hover_hint.hide()
	add_child(_hover_hint)


func _hide_hover_hint() -> void:
	if is_instance_valid(_hover_hint):
		_hover_hint.hide()


func _on_visibility_changed() -> void:
	if not is_visible_in_tree():
		_hide_hover_hint()


func set_clip(value: Resource) -> void:
	if clip != value:
		_finish_rename(false)
		clip = value
		playhead = 0.0
		clear_selection()
	if _menu != null: _menu.hide()
	_menu_actions.clear()
	playhead = clampf(playhead, 0.0, clip.total_frames) if clip != null else 0.0
	_reset_drag()
	_hover_item = null
	_hover_kind = ""
	_hover_track = -1
	_hover_toggle_track = -1
	_hover_hint_key = ""
	_hide_hover_hint()
	mouse_default_cursor_shape = Control.CURSOR_ARROW
	_hit_regions.clear()
	if selected_item != null and not _contains_item(selected_item): clear_selection()
	if selected_track >= 0 and (clip == null or selected_track >= clip.track_count()): clear_selection()
	if _rename_item != null and not _rename_target_exists(): _finish_rename(false)
	custom_minimum_size = Vector2(650, 65 + (clip.track_count() if clip != null else 1) * 38)
	queue_redraw()


func _interval_name(item: Resource) -> String:
	if item.behavior is BlueprintBehavior:
		return item.behavior.graph.display_name if item.behavior.graph != null else "未绑定蓝图"
	if item.behavior is SystemState:
		var state_label := SystemState.state_name(item.behavior.state)
		return state_label if item.display_name.is_empty() else "%s · %s" % [item.display_name, state_label]
	if item.behavior is Movement:
		var mode_label := Movement.mode_name(item.behavior.mode)
		return mode_label if item.display_name.is_empty() else "%s · %s" % [item.display_name, mode_label]
	if _track_kind(item.track) == Track.Kind.TAG:
		var label := TagBridge.behavior_label(item.behavior)
		return label if item.display_name.is_empty() else "%s · %s" % [item.display_name, label]
	if not item.display_name.is_empty(): return item.display_name
	var behavior_name := IntervalBehaviorEditor.behavior_name(item.behavior)
	return String(item.id) if behavior_name.is_empty() else behavior_name


func _rename_target_exists() -> bool:
	if clip == null or _rename_item == null: return false
	return clip.tracks.has(_rename_item) if _rename_is_track else _contains_item(_rename_item)


func _try_rename_at(point: Vector2) -> bool:
	if point.x < HEADER_WIDTH:
		if _track_toggle_at(point) >= 0: return false
		var row := _track_at(point)
		if row < 0: return false
		select_track(row)
		if row >= clip.tracks.size() or clip.tracks[row] == null: return false
		_begin_rename(clip.tracks[row], true, Rect2(54, 40 + row * 38, HEADER_WIDTH - 62, 26))
		return true
	var hits := _hits_at(point)
	if not hits.is_empty() and hits[0].interval and hits[0].rect.has_point(point):
		select_item(hits[0].item)
		if hits[0].item.behavior is BlueprintBehavior:
			blueprint_open_requested.emit(hits[0].item)
			return true
		_begin_rename(hits[0].item, false, hits[0].rect)
		return true
	return false


func _begin_rename(item: Resource, is_track: bool, rect: Rect2) -> void:
	if _name_editor == null or item == null: return
	_finish_rename(true)
	_reset_drag()
	_hide_hover_hint()
	_rename_item = item
	_rename_is_track = is_track
	_rename_initial_text = _track_name(selected_track) if is_track else item.display_name if (_track_kind(item.track) in [Track.Kind.TAG, Track.Kind.STATE] or item.behavior is Movement) else _interval_name(item)
	_name_editor.text = _rename_initial_text
	var width := minf(maxf(rect.size.x, 160.0) if not is_track else rect.size.x, size.x - 12.0)
	_name_editor.position = Vector2(clampf(rect.position.x, 4.0, size.x - width - 4.0), rect.position.y)
	_name_editor.size = Vector2(width, 26)
	_name_editor.tooltip_text = "Enter 确认，Esc 取消；点击其他位置确认。"
	_name_editor.show()
	_name_editor.move_to_front()
	call_deferred("_focus_name_editor")
	queue_redraw()


func _focus_name_editor() -> void:
	if _rename_item == null or not _name_editor.is_visible_in_tree(): return
	_name_editor.grab_focus()
	_name_editor.select_all()


func _finish_rename(commit: bool) -> void:
	if _rename_item == null: return
	var item := _rename_item
	var value := _name_editor.text.strip_edges()
	var changed := commit and _rename_target_exists() and not value.is_empty() and value != _rename_initial_text
	_rename_item = null
	_name_editor.hide()
	if changed: rename_requested.emit(item, value)
	queue_redraw()


func _on_name_submitted(_value: String) -> void:
	_finish_rename(true)
	grab_focus()


func _on_name_focus_exited() -> void:
	_finish_rename(true)


func _on_name_gui_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		_finish_rename(false)
		_name_editor.accept_event()
		grab_focus()


func _contains_item(item: Resource) -> bool:
	if clip == null: return false
	for candidate in clip.events + clip.intervals:
		if candidate == item: return true
	return false


func clear_selection() -> void:
	selected_item = null
	selected_track = -1
	queue_redraw()


func select_item(item: Resource, notify: bool = true) -> void:
	if not _contains_item(item): return
	selected_item = item
	selected_track = -1
	queue_redraw()
	if notify: item_selected.emit(item)


func select_track(index: int, notify: bool = true) -> void:
	if clip == null or index < 0 or index >= clip.track_count(): return
	selected_item = null
	selected_track = index
	queue_redraw()
	if notify: track_selected.emit(index)


func active_track() -> int:
	return selected_item.track if selected_item != null else maxi(0, selected_track)


func _x(frame: float) -> float:
	return CONTENT_LEFT + (size.x - CONTENT_LEFT - CONTENT_RIGHT) * frame / maxf(1.0, clip.total_frames)


func _frame(position: float) -> int:
	return clampi(roundi((position - CONTENT_LEFT) / maxf(1.0, size.x - CONTENT_LEFT - CONTENT_RIGHT) * clip.total_frames), 0, clip.total_frames)


func _track_at(point: Vector2) -> int:
	var row := floori((point.y - 35.0) / 38.0)
	return row if point.y >= 35 and row >= 0 and row < clip.track_count() else -1


func _drop_track_at(y: float) -> int:
	return clampi(floori((y - 35.0) / 38.0), 0, clip.track_count() - 1)


func _reset_drag() -> void:
	_drag_item = null
	_drag_track = -1
	_drop_track = -1
	_drag_started = false
	_scrubbing = false
	_ghost.clear()


func _drag_blocked() -> bool:
	if _drag_item == null or _drag_kind == "frame" or _ghost.is_empty(): return false
	var row: int = _ghost.get("track", _drag_item.track)
	if row < 0 or _track_kind(row) != TagBridge.behavior_kind(_drag_item.behavior): return true
	var start: int = _ghost.get("start_frame", _drag_item.start_frame)
	var end: int = _ghost.get("end_frame", _drag_item.end_frame)
	return clip.interval_conflict(row, start, end, _drag_item) != null


func _update_drag_preview(point: Vector2) -> void:
	var delta := _frame(point.x) - _drag_origin
	match _drag_kind:
		"frame": _ghost = {"frame": clampi(_drag_item.frame + delta, 0, clip.total_frames)}
		"start_frame": _ghost = {"start_frame": clampi(_drag_item.start_frame + delta, 0, _drag_item.end_frame - 1)}
		"end_frame": _ghost = {"end_frame": clampi(_drag_item.end_frame + delta, _drag_item.start_frame + 1, clip.total_frames)}
		"move":
			var length: int = _drag_item.end_frame - _drag_item.start_frame
			var start := clampi(_drag_item.start_frame + delta, 0, maxi(0, clip.total_frames - length))
			_ghost = {"start_frame": start, "end_frame": start + length, "track": _track_at(point)}
			mouse_default_cursor_shape = Control.CURSOR_FORBIDDEN if _drag_blocked() else Control.CURSOR_MOVE


func _hits_at(point: Vector2) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if point.x < HEADER_WIDTH: return result
	_rebuild_hit_regions()
	# Match paint order: diamonds take precedence over intervals underneath.
	for index in range(_hit_regions.size() - 1, -1, -1):
		var hit := _hit_regions[index]
		if hit.interval:
			var rect: Rect2 = hit.rect
			if not rect.grow_individual(EDGE_HIT_MARGIN, 4, EDGE_HIT_MARGIN, 4).has_point(point): continue
			var kind := _interval_drag_kind(rect, point)
			if kind == "move" and not rect.has_point(point): continue
			var picked := hit.duplicate()
			picked["kind"] = kind
			# Selected handles are painted above diamonds, and remain reachable
			# even when an event lies exactly on an interval boundary.
			if hit.item == selected_item and kind != "move": result.push_front(picked)
			else: result.append(picked)
		elif hit.rect.has_point(point): result.append(hit)
	return result


func _interval_rect(item: Resource) -> Rect2:
	var preview := _ghost if item == _drag_item else {}
	var start: int = preview.get("start_frame", item.start_frame)
	var end: int = preview.get("end_frame", item.end_frame)
	var row: int = preview.get("track", item.track)
	if row < 0: row = item.track
	return Rect2(_x(start), 41 + row * 38, maxf(4.0, _x(end) - _x(start)), 26)


func _event_point(item: Resource) -> Vector2:
	var frame: int = _ghost.get("frame", item.frame) if item == _drag_item else item.frame
	return Vector2(_x(frame), 54 + item.track * 38)


func _rebuild_hit_regions() -> void:
	# Input may follow a data/layout refresh before the next paint.
	_hit_regions.clear()
	if clip == null: return
	for item in clip.intervals:
		if item != null: _hit_regions.append({"rect": _interval_rect(item), "item": item, "interval": true})
	for item in clip.events:
		if item != null:
			_hit_regions.append({"rect": Rect2(_event_point(item) - Vector2(9, 12), Vector2(18, 24)), "item": item, "interval": false})


func _interval_drag_kind(rect: Rect2, point: Vector2) -> String:
	var left := absf(point.x - rect.position.x)
	var right := absf(point.x - rect.end.x)
	# Keep a small middle grip for moving even a one-frame interval.
	if rect.has_point(point) and absf(point.x - rect.get_center().x) < minf(3.0, rect.size.x * 0.2): return "move"
	if minf(left, right) <= EDGE_HIT_MARGIN:
		return "start_frame" if left <= right else "end_frame"
	return "move"


func _process(delta: float) -> void:
	if _hover_item == null:
		set_process(false)
		return
	_hover_fade = minf(1.0, _hover_fade + delta / 0.12)
	queue_redraw()
	if _hover_fade >= 1.0:
		set_process(false)


func _update_hover(point: Vector2) -> void:
	_hover_toggle_track = _track_toggle_at(point)
	_hover_track = _track_at(point) if clip != null and point.x < HEADER_WIDTH and _hover_toggle_track < 0 else -1
	var hits := _hits_at(point) if clip != null else []
	_hover_item = hits[0].item if not hits.is_empty() else null
	_hover_kind = hits[0].get("kind", "frame") if not hits.is_empty() else ""
	if _hover_item != _prev_hover_item:
		_prev_hover_item = _hover_item
		_hover_fade = 0.0
		set_process(_hover_item != null)
	var kind := _drag_kind if _drag_item != null else _hover_kind
	if _hover_toggle_track >= 0 and _drag_track < 0 and _drag_item == null:
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	elif _drag_track >= 0 or _hover_track >= 0:
		mouse_default_cursor_shape = Control.CURSOR_MOVE
	else:
		mouse_default_cursor_shape = Control.CURSOR_HSIZE if kind in ["start_frame", "end_frame"] else (
			Control.CURSOR_MOVE if kind == "move" else Control.CURSOR_POINTING_HAND if kind == "frame" else Control.CURSOR_ARROW)
	_update_hover_hint(point)
	queue_redraw()


func _on_mouse_exited() -> void:
	_hover_track = -1
	_hover_toggle_track = -1
	_hover_item = null
	_prev_hover_item = null
	_hover_fade = 0.0
	_hover_kind = ""
	set_process(false)
	_hide_hover_hint()
	if _drag_item == null and _drag_track < 0: mouse_default_cursor_shape = Control.CURSOR_ARROW
	queue_redraw()


func interval_title(item: Resource) -> String:
	if item == null: return ""
	if item.behavior is BlueprintBehavior:
		return "蓝图 · %s" % _interval_name(item)
	if item.behavior is SystemState:
		return "系统状态 · %s" % _interval_name(item)
	if _track_kind(item.track) == Track.Kind.TAG:
		return "Tag · %s" % _interval_name(item)
	if item.behavior is Movement:
		return "角色运动策略 · %s" % _interval_name(item)
	return "%s [%s]" % [_interval_name(item), item.id]


func interval_description(item: Resource) -> String:
	if item == null: return ""
	return IntervalBehaviorEditor.behavior_description(item.behavior, _track_kind(item.track))


func hover_info_at(at_position: Vector2) -> Dictionary:
	if clip == null: return {}
	var hits := _hits_at(at_position)
	if hits.is_empty(): return {}
	var hit: Dictionary = hits[0]
	var track_disabled := not _track_enabled(hit.item.track)
	var disabled_suffix := "（轨道已禁用）" if track_disabled else ""
	if not hit.interval:
		var event_title := "帧事件 · %s（第 %s 帧）%s" % [hit.item.id, hit.item.frame, disabled_suffix]
		var event_desc := IntervalBehaviorEditor.behavior_description(hit.item.behavior, Track.Kind.BEHAVIOR) if hit.item.behavior != null else "未绑定帧事件行为，请在配置页选择。"
		var event_meta := "拖动调整触发帧 · 右键编辑或删除"
		return {
			"title": event_title,
			"description": event_desc,
			"meta": event_meta,
			"accent": MUTED if track_disabled else BEHAVIOR_COLOR,
			"text": "%s\n%s\n%s" % [event_title, event_desc, event_meta],
		}
	var gesture := "拖动中部移动区间，可移到同类型轨道"
	if hit.kind == "start_frame": gesture = "拖动左手柄调整起始帧"
	elif hit.kind == "end_frame": gesture = "拖动右手柄调整结束帧"
	var length: int = hit.item.end_frame - hit.item.start_frame
	var action_hint := "在配置页选择区间行为；双击可设置区间名称"
	var accent := BEHAVIOR_COLOR
	if hit.item.behavior is BlueprintBehavior:
		action_hint = "双击进入蓝图编辑"
		accent = BLUEPRINT_COLOR
	elif hit.item.behavior is SystemState:
		action_hint = "在配置页选择系统状态；双击可设置区间名称"
		accent = STATE_COLOR
	elif _track_kind(hit.item.track) == Track.Kind.TAG:
		action_hint = "在配置页选择 Tag；双击可设置区间名称"
		accent = TAG_COLOR
	elif hit.item.behavior is Movement:
		action_hint = "在配置页选择运动方式与参数；双击可设置区间名称"
	var title := interval_title(hit.item) + disabled_suffix
	var description := interval_description(hit.item)
	var meta := "%s — %s 帧（共 %s 帧，结束帧不含）· %s\n%s" % [hit.item.start_frame, hit.item.end_frame, length, gesture, action_hint]
	return {
		"title": title,
		"description": description,
		"meta": meta,
		"accent": MUTED if track_disabled else accent,
		"text": "%s\n%s\n%s" % [title, description, meta],
	}


func _wrap_text(font: Font, value: String, max_width: float, font_size: int) -> String:
	if font == null or max_width <= 0.0 or value.is_empty(): return value
	var paragraphs := value.split("\n")
	var output: PackedStringArray = []
	for paragraph in paragraphs:
		if font.get_string_size(paragraph, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x <= max_width:
			output.append(paragraph)
			continue
		var tokens := PackedStringArray()
		var index := 0
		var length := paragraph.length()
		while index < length:
			var ch := paragraph[index]
			if _is_ascii_word_char(ch):
				var end := index + 1
				while end < length and _is_ascii_word_char(paragraph[end]):
					end += 1
				tokens.append(paragraph.substr(index, end - index))
				index = end
			else:
				tokens.append(ch)
				index += 1
		var current := ""
		for token in tokens:
			if current.is_empty():
				current = token.lstrip(" ")
				continue
			var candidate := current + token
			if font.get_string_size(candidate, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x <= max_width:
				current = candidate
			else:
				output.append(current.strip_edges(false, true))
				current = token.lstrip(" ")
		if not current.is_empty():
			output.append(current.strip_edges(false, true))
	return "\n".join(output)


static func _is_ascii_word_char(ch: String) -> bool:
	var code := ch.unicode_at(0)
	return (code >= 48 and code <= 57) or (code >= 65 and code <= 90) or (code >= 97 and code <= 122) or ch in ["_", "-", "."]


func _update_hover_hint(point: Vector2) -> void:
	_ensure_hover_hint()
	if clip == null or _drag_item != null or _drag_track >= 0 or _scrubbing or _rename_item != null:
		_hide_hover_hint()
		return
	if _menu != null and _menu.visible:
		_hide_hover_hint()
		return
	if not Rect2(Vector2.ZERO, size).has_point(point):
		_hide_hover_hint()
		return
	var info := hover_info_at(point)
	if info.is_empty():
		_hide_hover_hint()
		return
	if _hover_hint_key != info.text:
		var accent: Color = info.accent
		_hover_title.text = info.title
		_hover_title.add_theme_color_override("font_color", accent.lightened(0.22))
		_hover_hint_style.border_color = accent.darkened(0.15)
		var font := _hover_description.get_theme_font("font", "Label")
		_hover_description.autowrap_mode = TextServer.AUTOWRAP_OFF
		_hover_description.custom_minimum_size = Vector2.ZERO
		_hover_description.text = _wrap_text(font, info.description, HOVER_HINT_MAX_WIDTH, 12)
		_hover_meta.text = info.meta
		_hover_hint_key = info.text
		_hover_hint.reset_size()
	var hint_size := _hover_hint.get_combined_minimum_size()
	_hover_hint.size = hint_size
	var viewport_size := get_viewport_rect().size
	var cursor := get_global_transform_with_canvas() * point
	var x := cursor.x + HOVER_HINT_OFFSET.x
	var y := cursor.y + HOVER_HINT_OFFSET.y
	if x + hint_size.x > viewport_size.x - 8.0:
		x = cursor.x - HOVER_HINT_OFFSET.x - hint_size.x
	if y + hint_size.y > viewport_size.y - 8.0:
		y = cursor.y - HOVER_HINT_OFFSET.y - hint_size.y
	var max_pos := (viewport_size - hint_size - Vector2(8.0, 8.0)).max(Vector2(8.0, 8.0))
	_hover_hint.position = Vector2(clampf(x, 8.0, max_pos.x), clampf(y, 8.0, max_pos.y))
	_hover_hint.show()


func _get_tooltip(at_position: Vector2) -> String:
	if is_instance_valid(_hover_hint) and _hover_hint.visible:
		return ""
	if clip != null and at_position.x < HEADER_WIDTH:
		var toggle_row := _track_toggle_at(at_position)
		if toggle_row >= 0:
			if _track_enabled(toggle_row):
				return "已启用：%s\n点击禁用此轨道（运行时跳过该轨道的全部区间与帧事件）。" % _track_name(toggle_row)
			return "已禁用：%s\n点击重新启用此轨道。" % _track_name(toggle_row)
		var row := _track_at(at_position)
		if row >= 0:
			var desc := Track.kind_description(_track_kind(row))
			var state_text := "" if _track_enabled(row) else "（已禁用）"
			return "%s · %s%s\n%s\n拖动排序；双击名称重命名" % [_track_name(row), _track_type_name(row), state_text, desc] if not desc.is_empty() else "%s · %s%s\n拖动排序；双击名称重命名" % [_track_name(row), _track_type_name(row), state_text]
	var info := hover_info_at(at_position)
	if not info.is_empty(): return info.text
	return tooltip_text


func _track_enabled(row: int) -> bool:
	return clip.is_track_enabled(row) if clip != null else true


func _track_toggle_rect(row: int) -> Rect2:
	return Rect2(10.0, 35.0 + row * 38.0 + 12.0, 24.0, 14.0)


func _track_toggle_hit_rect(row: int) -> Rect2:
	return Rect2(6.0, 35.0 + row * 38.0 + 6.0, 32.0, 26.0)


func _track_toggle_at(point: Vector2) -> int:
	if clip == null or point.x < 0.0 or point.x >= 38.0: return -1
	var row := _track_at(point)
	if row < 0: return -1
	return row if _track_toggle_hit_rect(row).has_point(point) else -1


func _track_name(row: int) -> String:
	if row < clip.tracks.size() and clip.tracks[row] != null and not clip.tracks[row].display_name.is_empty(): return clip.tracks[row].display_name
	if _track_kind(row) == Track.Kind.TAG: return "Tag轨道 %s" % row
	if _track_kind(row) == Track.Kind.STATE: return "状态轨道 %s" % row
	return "轨道 %s" % row


func _track_type_name(row: int) -> String:
	match _track_kind(row):
		Track.Kind.STATE: return "状态轨道"
		Track.Kind.BLUEPRINT: return "蓝图轨道"
		Track.Kind.TAG: return "Tag轨道" if TagBridge.is_available() else "Tag轨道（Tag插件未启用）"
	return "行为轨道"


func _is_blueprint_track(row: int) -> bool:
	return _track_kind(row) == Track.Kind.BLUEPRINT


func _track_kind(row: int) -> int:
	if row >= 0 and row < clip.tracks.size() and clip.tracks[row] != null: return clip.tracks[row].kind
	return Track.Kind.BEHAVIOR


func _box(key: String, fill: Color, border: Color, radius: int = 5, width: int = 1) -> StyleBoxFlat:
	if not _styles.has(key):
		_styles[key] = StyleBoxFlat.new()
	var style: StyleBoxFlat = _styles[key]
	# Keep cached resources while allowing an open timeline to adopt a reloaded
	# palette. Avoid change notifications during draws when nothing changed.
	if style.bg_color != fill: style.bg_color = fill
	if style.border_color != border: style.border_color = border
	if style.border_width_left != width or style.border_width_top != width or style.border_width_right != width or style.border_width_bottom != width:
		style.set_border_width_all(width)
	if style.corner_radius_top_left != radius or style.corner_radius_top_right != radius or style.corner_radius_bottom_left != radius or style.corner_radius_bottom_right != radius:
		style.set_corner_radius_all(radius)
	return style


func _fit_text(font: Font, value: String, width: float, font_size: int) -> String:
	if width <= 0: return ""
	if font.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x <= width: return value
	var suffix := "…"
	var available := width - font.get_string_size(suffix, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	if available < 0: return ""
	var low := 0
	var high := value.length()
	while low < high:
		var middle := (low + high + 1) / 2
		if font.get_string_size(value.left(middle), HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x <= available: low = middle
		else: high = middle - 1
	return value.left(low) + suffix


func _tick_step() -> int:
	var target := maxf(1.0, float(clip.total_frames) * 72.0 / maxf(1.0, size.x - CONTENT_LEFT - CONTENT_RIGHT))
	var magnitude := pow(10.0, floor(log(target) / log(10.0)))
	for multiplier in [1, 2, 5, 10]:
		if multiplier * magnitude >= target: return maxi(1, roundi(multiplier * magnitude))
	return 1


func _draw() -> void:
	_rebuild_hit_regions()
	draw_rect(Rect2(Vector2.ZERO, size), Palette.BG_DEEP)
	var font := get_theme_font("font", "Label")
	var mono := Palette.mono_font()
	if clip == null:
		draw_string(font, Vector2(20, 32), "选择一个关联动作的状态", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, MUTED)
		return
	var rows_end: float = 35.0 + clip.track_count() * 38.0
	var active_row: int = selected_item.track if selected_item != null else selected_track
	# Quiet alternating lanes and a distinct header column separate names from time.
	for row in range(clip.track_count()):
		var y := 35.0 + row * 38.0
		var active: bool = row == active_row
		var enabled := _track_enabled(row)
		var disabled_lane := Palette.BG_DEEP.lightened(0.03) if row % 2 else Palette.BG_DEEP
		var disabled_header := Palette.BG.lightened(0.02)
		var lane_bg := Palette.ROW_ACTIVE if active else (Palette.ROW_ALT if row % 2 else Palette.ROW) if enabled else disabled_lane
		var header_bg := Palette.HEADER_ACTIVE if active else Palette.HEADER_HOVER if row == _hover_track else (Palette.HEADER_ALT if row % 2 else Palette.HEADER) if enabled else disabled_header
		draw_rect(Rect2(0, y, size.x, 38), lane_bg)
		draw_rect(Rect2(0, y, HEADER_WIDTH, 38), header_bg)
		draw_line(Vector2(0, y + 38), Vector2(size.x, y + 38), Palette.BORDER_SUBTLE)
		var accent := BLUEPRINT_COLOR if _is_blueprint_track(row) else TAG_COLOR if _track_kind(row) == Track.Kind.TAG else STATE_COLOR if _track_kind(row) == Track.Kind.STATE else BEHAVIOR_COLOR
		draw_rect(Rect2(0, y + 2, 3, 34), accent if enabled else Palette.MUTED)
		var toggle_rect := _track_toggle_rect(row)
		var toggle_hovered := row == _hover_toggle_track
		var on_fill := accent.darkened(0.32)
		var pill_fill := (on_fill.lightened(0.12) if toggle_hovered else on_fill) if enabled else (Palette.SURFACE_HOVER if toggle_hovered else Palette.INPUT_BG)
		var pill_border := (accent.lightened(0.18) if toggle_hovered else Palette.NODE_EDGE) if enabled else (Palette.BORDER_STRONG if toggle_hovered else Palette.NODE_EDGE)
		var toggle_key := "toggle_%d_%s_%s" % [_track_kind(row), "on" if enabled else "off", "hover" if toggle_hovered else "idle"]
		draw_style_box(_box(toggle_key, pill_fill, pill_border, 7, 1), toggle_rect)
		var thumb_x := toggle_rect.end.x - 7.0 if enabled else toggle_rect.position.x + 7.0
		draw_circle(Vector2(thumb_x, toggle_rect.get_center().y), 4.5, Palette.TEXT if enabled else Palette.DISABLED)
		var icon_color := accent if enabled else Color(accent.r, accent.g, accent.b, 0.32)
		var track_icon_name := &"track_blueprint" if _is_blueprint_track(row) else (&"track_tag" if _track_kind(row) == Track.Kind.TAG else (&"track_state" if _track_kind(row) == Track.Kind.STATE else &"track_behavior"))
		var track_icon := IconLibrary.texture(track_icon_name, 13)
		if track_icon != null:
			draw_texture(track_icon, Vector2(39, y + 12.5), icon_color)
		var name_color := (TEXT if active else Palette.TEXT_SECONDARY) if enabled else Palette.DISABLED
		draw_string(font, Vector2(58, y + 23), _fit_text(font, _track_name(row), HEADER_WIDTH - 68, 12), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, name_color)
	draw_line(Vector2(HEADER_WIDTH, 0), Vector2(HEADER_WIDTH, rows_end), Palette.BORDER_SUBTLE)
	draw_rect(Rect2(0, 0, size.x, 34), Palette.SURFACE)
	draw_line(Vector2(0, 34), Vector2(size.x, 34), Palette.BORDER_SUBTLE)
	draw_string(font, Vector2(14, 21), "轨道", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Palette.TEXT_SECONDARY)
	draw_string(mono, Vector2(HEADER_WIDTH - 34, 21), str(clip.track_count()), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, MUTED)
	var tick := _tick_step()
	var minor := maxi(1, tick / 5)
	if _x(minor) - _x(0) < 12: minor = tick
	for tick_frame in range(0, clip.total_frames + 1, minor):
		var x := _x(tick_frame)
		var major := tick_frame % tick == 0
		draw_line(Vector2(x, 34), Vector2(x, rows_end), Palette.GRID if major else Palette.GRID_MINOR)
		draw_line(Vector2(x, 24 if major else 29), Vector2(x, 34), Palette.BORDER_STRONG if major else Palette.LINE)
		if major: draw_string(mono, Vector2(x - 4, 20), str(tick_frame), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, MUTED)
	if clip.total_frames % tick != 0:
		var end_x := _x(clip.total_frames)
		draw_line(Vector2(end_x, 24), Vector2(end_x, rows_end), Palette.BORDER_STRONG)
		if end_x - _x((clip.total_frames / tick) * tick) >= 32: draw_string(mono, Vector2(end_x - 12, 20), str(clip.total_frames), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, MUTED)
	var blocked := _drag_blocked()
	for item in clip.intervals:
		if item == null: continue
		var rect := _interval_rect(item)
		var preview_row: int = _ghost.get("track", item.track) if item == _drag_item else item.track
		var track_enabled := _track_enabled(preview_row if preview_row >= 0 else item.track)
		var blueprint: bool = item.behavior is BlueprintBehavior
		var tag_interval := _track_kind(item.track) == Track.Kind.TAG
		var state_interval := _track_kind(item.track) == Track.Kind.STATE
		var invalid: bool = blocked and item == _drag_item
		var accent := CONFLICT if invalid else BLUEPRINT_COLOR if blueprint else TAG_COLOR if tag_interval else STATE_COLOR if state_interval else BEHAVIOR_COLOR
		var selected: bool = item == selected_item
		var hovered: bool = item == _hover_item or item == _drag_item
		var key := ("blueprint" if blueprint else "tag" if tag_interval else "state" if state_interval else "behavior") + ("_selected" if selected else "_hover" if hovered else "") + ("" if track_enabled else "_disabled")
		var fill := Palette.BLUEPRINT_FILL if blueprint else Palette.TAG_FILL if tag_interval else Palette.STATE_FILL if state_interval else Palette.BEHAVIOR_FILL
		if selected:
			fill = fill.lightened(0.08)
		elif hovered:
			var amt := 0.08 if item == _drag_item else 0.08 * _hover_fade
			fill = fill.lightened(amt)
		if invalid:
			key = "interval_conflict"
			fill = Palette.DANGER.darkened(0.45)
		elif not track_enabled:
			fill = Color(fill.r, fill.g, fill.b, 0.30)
		draw_style_box(_box("shadow", Color(0, 0, 0, 0.5), Color.TRANSPARENT, Palette.RADIUS_SM, 0), Rect2(rect.position + Vector2(0, 1), rect.size))
		var border := Palette.DANGER if invalid else (Palette.ACCENT if selected else (Palette.BORDER_STRONG if hovered else Palette.CASING))
		if not track_enabled and not invalid and not selected:
			border = Color(border.r, border.g, border.b, 0.45)
		var clip_style := _box(key, fill, border, Palette.RADIUS_SM, 2 if selected else 1)
		if hovered and not selected and not invalid:
			clip_style.bg_color = fill
		draw_style_box(clip_style, rect)
		if rect.size.x > 8.0:
			draw_line(rect.position + Vector2(3, 1.5), Vector2(rect.end.x - 3, rect.position.y + 1.5), Palette.INNER_HIGHLIGHT, 1.0)
		var text_width := maxf(0, rect.size.x - 20)
		var label_color := Palette.TEXT if (track_enabled or invalid) else Palette.DISABLED
		draw_string(font, rect.position + Vector2(9, 18), _fit_text(font, _interval_name(item), text_width, 12), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, label_color)
		if selected or hovered:
			for side in ["start_frame", "end_frame"]:
				var handle_x := (rect.position.x + 3.0) if side == "start_frame" else (rect.end.x - 3.0)
				var dragging: bool = (item == _drag_item and _drag_kind == side) or (item == _hover_item and _hover_kind == side)
				var handle_color := Color.WHITE if dragging else (Palette.ACCENT if selected else Palette.WIRE_HOVER)
				draw_line(Vector2(handle_x, rect.position.y + 5), Vector2(handle_x, rect.end.y - 5), handle_color, 3.0, true)
	for item in clip.events:
		if item == null: continue
		var point := _event_point(item)
		var event_enabled := _track_enabled(item.track)
		var diamond := PackedVector2Array([point + Vector2(0, -6.5), point + Vector2(6, 0), point + Vector2(0, 6.5), point + Vector2(-6, 0)])
		var stem_color := Palette.LINE if event_enabled else Color(Palette.LINE.r, Palette.LINE.g, Palette.LINE.b, 0.35)
		var fill_color := (BEHAVIOR_COLOR.lightened(0.15) if item == selected_item else BEHAVIOR_COLOR) if event_enabled else Color(BEHAVIOR_COLOR.r, BEHAVIOR_COLOR.g, BEHAVIOR_COLOR.b, 0.35)
		draw_line(point + Vector2(0, -12), point + Vector2(0, 12), stem_color, 1.0)
		draw_colored_polygon(diamond, fill_color)
		var outline := diamond.duplicate()
		outline.append(diamond[0])
		if item == selected_item:
			draw_polyline(outline, Palette.ACCENT if event_enabled else Color(Palette.MUTED.r, Palette.MUTED.g, Palette.MUTED.b, 0.65), 2.0, true)
		else:
			draw_polyline(outline, Palette.CASING, 1.0, true)
	# Crisp Accent playhead line + top frame-number pill.
	var cursor_x := _x(playhead)
	draw_line(Vector2(cursor_x, 28), Vector2(cursor_x, rows_end), Palette.ACCENT, 2.0, true)
	var frame_text := ("%.1f" % playhead).trim_suffix(".0")
	var tag_width := mono.get_string_size(frame_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x + 14
	var tag := Rect2(clampf(cursor_x - tag_width * 0.5, CONTENT_LEFT - 2, size.x - tag_width - 3), 3, tag_width, 21)
	draw_style_box(_box("playhead", Palette.ACCENT, Color.TRANSPARENT, Palette.RADIUS_SM, 0), tag)
	draw_string(mono, tag.position + Vector2(7, 15), frame_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color.WHITE)
	draw_rect(Rect2(0, rows_end + 1, size.x, maxf(0, size.y - rows_end - 1)), Palette.BG_DEEP)
	if clip.track_count() == 0:
		draw_string(font, Vector2(CONTENT_LEFT + 12, 57), "暂无轨道。使用“新增”菜单或右键轨道标题区开始配置。", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, MUTED)
	elif selected_item != null and selected_item.get("start_frame") != null:
		var start: int = _ghost.get("start_frame", selected_item.start_frame) if selected_item == _drag_item else selected_item.start_frame
		var end: int = _ghost.get("end_frame", selected_item.end_frame) if selected_item == _drag_item else selected_item.end_frame
		draw_string(mono, Vector2(14, size.y - 9), "%s  —  %s 帧    ·    %s 帧" % [start, end, end - start], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, MUTED)
	if _drop_track >= 0 and _drop_track != _drag_track:
		var boundary := _drop_track + (1 if _drop_track > _drag_track else 0)
		var y := 35.0 + boundary * 38.0
		draw_line(Vector2(4, y), Vector2(size.x - 4, y), Palette.ACCENT_GLOW, 2.0)
		draw_colored_polygon(PackedVector2Array([Vector2(4, y - 4), Vector2(10, y), Vector2(4, y + 4)]), Palette.ACCENT_GLOW)


func _gui_input(event: InputEvent) -> void:
	if clip == null: return
	if _rename_item != null: return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_DELETE and (selected_item != null or selected_track >= 0):
			delete_requested.emit()
			accept_event()
		elif event.keycode == KEY_ESCAPE:
			var was_dragging := _drag_item != null or _drag_track >= 0 or _scrubbing
			_reset_drag()
			_update_hover(get_local_mouse_position())
			if was_dragging:
				accept_event()
		elif event.ctrl_pressed and event.keycode == KEY_C:
			copy_requested.emit()
			accept_event()
		elif event.ctrl_pressed and event.keycode == KEY_V:
			paste_requested.emit(active_track(), roundi(playhead))
			accept_event()
		return
	if event is InputEventMouseButton and event.pressed:
		_hide_hover_hint()
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var toggle_row := _track_toggle_at(event.position)
		if toggle_row >= 0:
			grab_focus()
			_reset_drag()
			track_toggle_requested.emit(toggle_row, not _track_enabled(toggle_row))
			accept_event()
			queue_redraw()
			return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and event.double_click:
		if _try_rename_at(event.position):
			accept_event()
			return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
		grab_focus()
		_reset_drag()
		_show_menu(event.position)
		queue_redraw()
		accept_event()
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			grab_focus()
			_reset_drag()
			_drag_origin = _frame(event.position.x)
			_press_position = event.position
			var hits := _hits_at(event.position)
			if not hits.is_empty():
				var hit := hits[0]
				_drag_item = hit.item
				_drag_kind = hit.get("kind", "frame")
				select_item(hit.item)
				_update_hover(event.position)
			else:
				var row := _track_at(event.position)
				if row >= 0 and event.position.x < HEADER_WIDTH:
					select_track(row)
					_drag_track = row
				else:
					clear_selection()
					empty_clicked.emit()
				_scrubbing = event.position.x >= HEADER_WIDTH
				if _scrubbing:
					playhead = _drag_origin
					scrubbed.emit(playhead)
			accept_event()
			queue_redraw()
		else:
			var item := _drag_item
			var changes := {}
			if item != null and _drag_started and not _drag_blocked():
				for key in _ghost:
					if _ghost[key] != item.get(key): changes[key] = _ghost[key]
			var from_row := _drag_track
			var to_row := _drop_track_at(event.position.y) if _drop_track >= 0 else from_row
			_reset_drag()
			if from_row >= 0 and from_row != to_row: track_reorder_requested.emit(from_row, to_row)
			if not changes.is_empty(): edit_requested.emit(item, changes)
			_update_hover(event.position)
	elif event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
		_hide_hover_hint()
		if _drag_track >= 0:
			if _drop_track >= 0 or event.position.distance_to(_press_position) >= TRACK_DRAG_THRESHOLD:
				_drop_track = _drop_track_at(event.position.y)
		elif _scrubbing:
			playhead = _frame(event.position.x)
			scrubbed.emit(playhead)
		elif _drag_item != null and (_drag_started or event.position.distance_to(_press_position) >= 3.0):
			_drag_started = true
			_update_drag_preview(event.position)
		queue_redraw()
	elif event is InputEventMouseMotion:
		if _drag_item != null or _drag_track >= 0 or _scrubbing:
			_reset_drag()
		_update_hover(event.position)


func _show_menu(point: Vector2) -> void:
	if _menu == null: return
	_hide_hover_hint()
	_menu.clear()
	_menu_actions.clear()
	var hits := _hits_at(point)
	var row := _track_at(point)
	if row >= 0 and point.x >= HEADER_WIDTH:
		var tag_row := _track_kind(row) == Track.Kind.TAG
		var label := "新建蓝图区间" if _is_blueprint_track(row) else "新建Tag区间" if tag_row else "新建状态区间" if _track_kind(row) == Track.Kind.STATE else "新建行为区间"
		if not tag_row or TagBridge.is_available():
			_add_menu_action(label, {"kind": MenuAction.CREATE_INTERVAL, "row": row, "frame": _frame(point.x)}, Track.kind_description(_track_kind(row)))
	elif row < 0 and point.x < HEADER_WIDTH:
		_add_menu_action("新建状态轨道", {"kind": MenuAction.CREATE_TRACK, "track_kind": Track.Kind.STATE}, Track.kind_description(Track.Kind.STATE))
		_add_menu_action("新建行为轨道", {"kind": MenuAction.CREATE_TRACK, "track_kind": Track.Kind.BEHAVIOR}, Track.kind_description(Track.Kind.BEHAVIOR))
		_add_menu_action("新建蓝图轨道", {"kind": MenuAction.CREATE_TRACK, "track_kind": Track.Kind.BLUEPRINT}, Track.kind_description(Track.Kind.BLUEPRINT))
		if TagBridge.is_available():
			_add_menu_action("新建Tag轨道", {"kind": MenuAction.CREATE_TRACK, "track_kind": Track.Kind.TAG}, Track.kind_description(Track.Kind.TAG))
	if not hits.is_empty():
		select_item(hits[0].item)
		for hit in hits:
			var label := "区间：%s [%s]" % [_interval_name(hit.item), hit.item.id] if hit.interval else "帧事件：" + String(hit.item.id)
			if not hit.interval: _add_menu_action("编辑" + label, {"kind": MenuAction.EDIT_EVENT, "item": hit.item})
			_add_menu_action("删除" + label, {"kind": MenuAction.DELETE, "item": hit.item})
	elif row >= 0:
		select_track(row)
		var toggle_label := "禁用轨道 %s" % row if _track_enabled(row) else "启用轨道 %s" % row
		_add_menu_action(toggle_label, {"kind": MenuAction.TOGGLE_TRACK, "row": row})
		_add_menu_action("删除轨道 %s（含全部内容）" % row, {"kind": MenuAction.DELETE, "row": row})
	if _menu_actions.is_empty(): return
	_menu.position = Vector2i(get_screen_transform() * point)
	_menu.popup()


func _add_menu_action(label: String, action: Dictionary, tip: String = "") -> void:
	var idx := _menu.item_count
	_menu.add_item(label, _menu_actions.size())
	if not tip.is_empty():
		_menu.set_item_tooltip(idx, tip)
	_menu_actions.append(action)


func _on_menu_action(index: int) -> void:
	if clip == null or index < 0 or index >= _menu_actions.size(): return
	var action := _menu_actions[index]
	var row: int = action.get("row", -1)
	if action.has("row") and (row < 0 or row >= clip.track_count()): return
	match action.kind:
		MenuAction.CREATE_INTERVAL:
			if _track_kind(row) == Track.Kind.TAG and not TagBridge.is_available(): return
			interval_create_requested.emit(row, action.frame)
			return
		MenuAction.CREATE_TRACK:
			if action.track_kind == Track.Kind.TAG and not TagBridge.is_available(): return
			track_create_requested.emit(action.track_kind)
			return
		MenuAction.TOGGLE_TRACK:
			track_toggle_requested.emit(row, not _track_enabled(row))
			return
	if action.has("item"):
		if not _contains_item(action.item): return
		select_item(action.item)
	else:
		select_track(row)
	if action.kind == MenuAction.DELETE: delete_requested.emit()
