@tool
extends RefCounted
## Build one undoable edit without changing resources during inspection.

const Clip = preload("res://addons/projectx_fsm/resources/action_clip.gd")
const Interval = preload("res://addons/projectx_fsm/resources/action_interval.gd")


static func recommended_frames(animation_seconds: float, fps: float) -> int:
	if not is_finite(animation_seconds) or animation_seconds <= 0.0:
		return maxi(1, roundi(fps)) if is_finite(fps) and fps > 0.0 else 30
	if not is_finite(fps) or fps <= 0.0:
		return 30
	return maxi(1, roundi(animation_seconds * fps))


static func is_duration_mismatched(clip: Resource, animation_seconds: float) -> bool:
	if clip == null or not is_finite(animation_seconds) or animation_seconds <= 0.0:
		return false
	if clip.total_frames <= 0 or not is_finite(clip.frames_per_second) or clip.frames_per_second <= 0.0:
		return false
	var tolerance: float = 0.5 / float(clip.frames_per_second) + 0.0005
	return absf(float(clip.duration_seconds()) - animation_seconds) > tolerance


static func sync_edits(clip: Resource, animation_seconds: float, fps: float) -> Array:
	if clip == null or not is_finite(animation_seconds) or animation_seconds <= 0.0:
		return []
	if not is_finite(fps) or fps <= 0.0 or clip.total_frames <= 0:
		return []
	var frames := recommended_frames(animation_seconds, fps)
	return scale_total_frames_edits(clip, frames, {"frames_per_second": fps})


static func scale_total_frames_edits(clip: Resource, new_total_frames: int, extra_clip_changes: Dictionary = {}) -> Array:
	if clip == null or new_total_frames <= 0 or clip.total_frames <= 0:
		return []
	var clip_changes := extra_clip_changes.duplicate()
	clip_changes["total_frames"] = new_total_frames
	var scale: float = float(new_total_frames) / float(clip.total_frames)
	var edits: Array = [{"object": clip, "changes": clip_changes}]
	# Keep notifications attached to the same normalized animation poses.
	# Mutate existing items through the document's batch history so selection,
	# shared action references, and exact undo all retain their identities.
	for event in clip.events:
		if event != null:
			edits.append({"object": event, "changes": {"frame": clampi(roundi(event.frame * scale), 0, new_total_frames)}})
	for interval in clip.intervals:
		if interval == null: continue
		var start := clampi(roundi(interval.start_frame * scale), 0, new_total_frames - 1)
		var end := clampi(roundi(interval.end_frame * scale), start + 1, new_total_frames)
		edits.append({"object": interval, "changes": {"start_frame": start, "end_frame": end}})
	return edits


static func check_interval_overlaps(edits: Array) -> PackedStringArray:
	var proposed := Clip.new()
	for edit in edits:
		if not edit.object is Interval:
			continue
		var interval := edit.object.duplicate() as Interval
		interval.start_frame = int(edit.changes.get("start_frame", interval.start_frame))
		interval.end_frame = int(edit.changes.get("end_frame", interval.end_frame))
		proposed.intervals.append(interval)
	return proposed.validate_interval_overlaps()
