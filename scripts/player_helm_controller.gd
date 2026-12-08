extends Node

const ShipHelm = preload("res://scripts/ship_helm.gd")

var mount_target: ShipHelm
var mount_pitch_delta := 0.0

var _mount_start_pose: Transform3D
var _mount_start_eye_height: float
var _mount_start_pitch: float

var _mount_progress := 0.0
var _mount_ease := 0.0

func _exit_tree() -> void:
	end()

func begin(target: ShipHelm, player_pose: Transform3D, eye_height: float, pitch: float) -> void:
	mount_target = target
	_mount_start_pose = mount_target.get_mount_transform().affine_inverse() * player_pose
	_mount_start_eye_height = eye_height
	_mount_start_pitch = pitch

	_mount_progress = 0.0
	_mount_ease = 0.0

## Advance the mount and return the player's pose in helm space.
func advance(delta: float, mount_time: float) -> Transform3D:
	mount_pitch_delta = 0.0
	if _mount_progress == 1.0:
		return Transform3D.IDENTITY

	var previous_ease := _mount_ease
	_mount_progress = move_toward(_mount_progress, 1.0, delta / mount_time)
	_mount_ease = smoothstep(0.0, 1.0, _mount_progress)

	# Blend out the entry pitch while preserving mouse look during the mount.
	mount_pitch_delta = -_mount_start_pitch * (_mount_ease - previous_ease)
	return _mount_start_pose.interpolate_with(Transform3D.IDENTITY, _mount_ease)

func get_eye_height(standing_height: float) -> float:
	return lerpf(_mount_start_eye_height, standing_height, _mount_ease)

func update_steering() -> void:
	if _mount_progress == 1.0:
		mount_target.ship.steering_input = Input.get_axis("move_left", "move_right")

func end() -> void:
	if is_instance_valid(mount_target):
		mount_target.ship.steering_input = 0.0
	mount_target = null
