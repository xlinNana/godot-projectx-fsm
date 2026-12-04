@tool
class_name PXActionClip
extends Resource

const FrameEvent = preload("res://addons/projectx_fsm/resources/frame_event.gd")
const Interval = preload("res://addons/projectx_fsm/resources/action_interval.gd")
const Track = preload("res://addons/projectx_fsm/resources/action_track.gd")
const BlueprintInterval = preload("res://addons/projectx_blueprint/interval_behavior.gd")
const TagBehavior = preload("res://addons/projectx_fsm/resources/behaviors/action_tag.gd")
const SystemState = preload("res://addons/projectx_fsm/resources/behaviors/system_state.gd")
const DEFAULT_FPS_SETTING := "projectx_fsm/timing/default_frames_per_second"
const FALLBACK_DEFAULT_FPS := 30.0
@export var id: StringName
@export var display_name: String
@export var frames_per_second: float = 30.0
@export var total_frames: int = 30
@export var speed: float = 1.0
@export var looping: bool = false
@export var animation_name: StringName
## Optional graph binding; no graph runtime is required for unbound actions.
@export var blueprint_id: StringName
## Bone track whose transform is extracted from the visual pose for locomotion.
@export_storage var root_motion_track: NodePath

## Editor-only proxy: track paths refer to a preview/runtime Skeleton, never
## the currently edited scene or Inspector Control. Keep legacy storage intact.
@export_custom(PROPERTY_HINT_NONE, "", PROPERTY_USAGE_EDITOR)
var root_motion_track_text: String:
	get:
		return String(root_motion_track)
	set(value):
		root_motion_track = NodePath(value.strip_edges())

@export_storage var tracks: Array[Track] = [Track.new()]
@export var events: Array[FrameEvent] = []
@export var intervals: Array[Interval] = []


## Includes legacy rows whose items predate explicit track metadata.
func track_count() -> int:
	var count := tracks.size()
	for item in events + intervals:
		if item != null: count = maxi(count, item.track + 1)
	return count


func materialized_tracks() -> Array[Track]:
	# Older clips infer rows from item.track; fill metadata on the editor copy.
	var result := tracks.duplicate()
	while result.size() < track_count(): result.append(Track.new())
	for index in range(result.size()):
		if result[index] == null: result[index] = Track.new()
	return result


static func default_frames_per_second() -> float:
	if ProjectSettings.has_setting(DEFAULT_FPS_SETTING):
		var configured := float(ProjectSettings.get_setting(DEFAULT_FPS_SETTING))
		if is_finite(configured) and configured > 0.0:
			return configured
	return FALLBACK_DEFAULT_FPS


func duration_seconds() -> float:
	return total_frames / frames_per_second


func is_track_enabled(row: int) -> bool:
	if row >= 0 and row < tracks.size() and tracks[row] != null:
		return tracks[row].enabled
	return true


func has_blueprint_intervals() -> bool:
	for item in intervals:
		if item != null and item.behavior is BlueprintInterval: return true
	return false


## Checks a proposed half-open interval against its track, excluding the item being edited.
func interval_conflict(track: int, start: int, end: int, ignored: Resource = null) -> Resource:
	if track < 0: return null
	for item in intervals:
		if item == null or item == ignored or item.track != track: continue
		if _ranges_overlap(start, end, item.start_frame, item.end_frame): return item
	return null


## Authoring validation is separate so existing runtime clips can still play.
func validate_interval_overlaps() -> PackedStringArray:
	var errors := PackedStringArray()
	for index in range(intervals.size()):
		var first := intervals[index]
		if first == null or first.track < 0: continue
		for other_index in range(index + 1, intervals.size()):
			var second := intervals[other_index]
			if second == null or second.track != first.track: continue
			if _ranges_overlap(first.start_frame, first.end_frame, second.start_frame, second.end_frame):
				errors.append("Action %s has overlapping intervals %s and %s on track %d" % [id, first.id, second.id, first.track])
	return errors


static func _ranges_overlap(start: int, end: int, other_start: int, other_end: int) -> bool:
	return maxi(start, other_start) < mini(end, other_end)


## Clock constraints shared by runtime execution and pose-only editor previews.
func validate_timing() -> PackedStringArray:
	var errors := PackedStringArray()
	if not is_finite(frames_per_second) or frames_per_second <= 0.0:
		errors.append("Action FPS must be finite and positive")
	if total_frames <= 0:
		errors.append("Action length must be positive")
	if not is_finite(speed) or speed < 0.0:
		errors.append("Action speed must be finite and nonnegative")
	return errors


func validate() -> PackedStringArray:
	var errors := PackedStringArray()
	if id.is_empty():
		errors.append("Action ID is required")
	errors.append_array(validate_timing())
	var ids := {}
	for row in tracks:
		if row == null or row.kind not in [Track.Kind.BEHAVIOR, Track.Kind.BLUEPRINT, Track.Kind.TAG, Track.Kind.STATE]: errors.append("Invalid action track")
	for item in events:
		if item == null:
			errors.append("Null frame event")
			continue
		_validate_item(item, ids, errors)
		if item.track < tracks.size() and item.track >= 0 and tracks[item.track] != null and tracks[item.track].kind != Track.Kind.BEHAVIOR:
			errors.append("Frame events can only be placed on behavior tracks")
		if item.behavior is SystemState:
			errors.append("System states require an interval on a state track")
		if item.frame < 0 or item.frame > total_frames:
			errors.append("Event %s is outside the action" % item.id)
	for item in intervals:
		if item == null:
			errors.append("Null interval")
			continue
		_validate_item(item, ids, errors)
		var blueprint := item.behavior is BlueprintInterval
		var blueprint_row := item.track >= 0 and item.track < tracks.size() and tracks[item.track] != null and tracks[item.track].kind == Track.Kind.BLUEPRINT
		if blueprint != blueprint_row: errors.append("Blueprint intervals must be placed on blueprint tracks")
		var managed_tag: bool = item.behavior is TagBehavior and item.behavior.is_managed()
		var tag_row := item.track >= 0 and item.track < tracks.size() and tracks[item.track] != null and tracks[item.track].kind == Track.Kind.TAG
		if managed_tag != tag_row: errors.append("Managed Tag intervals must be placed on Tag tracks")
		var system_state := item.behavior is SystemState
		var state_row := item.track >= 0 and item.track < tracks.size() and tracks[item.track] != null and tracks[item.track].kind == Track.Kind.STATE
		if system_state != state_row: errors.append("System state intervals must be placed on state tracks")
		if item.start_frame < 0 or item.end_frame > total_frames or item.start_frame >= item.end_frame:
			errors.append("Interval %s must satisfy 0 <= start < end <= length" % item.id)
	return errors


func _validate_item(item: Resource, ids: Dictionary, errors: PackedStringArray) -> void:
	if item.id.is_empty() or ids.has(item.id):
		errors.append("Missing or duplicate track item ID: %s" % item.id)
	ids[item.id] = true
	if item.track < 0:
		errors.append("Track index must be nonnegative: %s" % item.id)
	if item.behavior == null:
		errors.append("Missing behavior: %s" % item.id)
	else:
		errors.append_array(item.behavior.validate())
