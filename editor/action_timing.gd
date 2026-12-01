@tool
extends RefCounted
## Build one undoable edit without changing resources during inspection.


static func sync_edits(clip: Resource, animation_seconds: float, fps: float) -> Array:
	if clip == null or not is_finite(animation_seconds) or animation_seconds <= 0.0:
		return []
	if not is_finite(fps) or fps <= 0.0 or clip.total_frames <= 0:
		return []
	var frames := maxi(1, roundi(animation_seconds * fps))
	var scale: float = float(frames) / clip.total_frames
	var edits: Array = [{"object": clip, "changes": {"frames_per_second": fps, "total_frames": frames}}]
	# Keep notifications attached to the same normalized animation poses.
	# Mutate existing items through the document's batch history so selection,
	# shared action references, and exact undo all retain their identities.
	for event in clip.events:
		if event != null:
			edits.append({"object": event, "changes": {"frame": clampi(roundi(event.frame * scale), 0, frames)}})
	for interval in clip.intervals:
		if interval == null: continue
		var start := clampi(roundi(interval.start_frame * scale), 0, frames - 1)
		var end := clampi(roundi(interval.end_frame * scale), start + 1, frames)
		edits.append({"object": interval, "changes": {"start_frame": start, "end_frame": end}})
	return edits
