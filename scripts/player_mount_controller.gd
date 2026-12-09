extends Node

var mount_pitch_delta := 0.0

var _mount_start_pose: Transform3D
var _mount_start_eye_height: float
var _mount_pitch_change: float

var _mount_progress := 0.0
var _mount_ease := 0.0

func begin(local_pose: Transform3D, eye_height: float, pitch_change: float) -> void:
	_mount_start_pose = local_pose
	_mount_start_eye_height = eye_height
	_mount_pitch_change = pitch_change

	_mount_progress = 0.0
	_mount_ease = 0.0

## Advance the mount and return the player's pose in the mount's frame.
func advance(delta: float, mount_time: float) -> Transform3D:
	mount_pitch_delta = 0.0
	if _mount_progress == 1.0:
		return Transform3D.IDENTITY

	var previous_ease := _mount_ease
	_mount_progress = move_toward(_mount_progress, 1.0, delta / mount_time)
	_mount_ease = smoothstep(0.0, 1.0, _mount_progress)

	# Apply the entry pitch adjustment without overwriting mouse look.
	mount_pitch_delta = _mount_pitch_change * (_mount_ease - previous_ease)
	return _mount_start_pose.interpolate_with(Transform3D.IDENTITY, _mount_ease)

func get_eye_height(standing_height: float) -> float:
	return lerpf(_mount_start_eye_height, standing_height, _mount_ease)

func is_mounted() -> bool:
	return _mount_progress == 1.0
