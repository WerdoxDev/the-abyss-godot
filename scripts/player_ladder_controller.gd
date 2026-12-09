extends Node

const BoardingLadder = preload("res://scripts/boarding_ladder.gd")

const LADDER_CLIMB_SPEED := 3.0
const LADDER_CLIMB_ACCELERATION := 18.0

const LADDER_DECK_TRANSITION_TIME := 0.5

enum LadderPhase { MOUNTING, CLIMBING, BOARDING }

var mount_target: BoardingLadder
var local_pose := Transform3D.IDENTITY
var mount_waypoint: Vector3

var _phase := LadderPhase.MOUNTING
var _phase_progress := 0.0
var _mount_start_pose: Transform3D
var _mount_end_pose: Transform3D
var _mount_duration: float
var _waypoint_fraction := 0.0

var _height := 0.0
var _speed := 0.0

func begin(target: BoardingLadder, player: CharacterBody3D, mount_time: float) -> void:
	mount_target = target
	_phase = LadderPhase.MOUNTING
	_phase_progress = 0.0
	_speed = 0.0

	var mount_transform := mount_target.get_mount_transform()
	_mount_start_pose = mount_transform.affine_inverse() * player.global_transform
	local_pose = _mount_start_pose
	_mount_duration = mount_time
	_waypoint_fraction = 0.0

	var mount_point := mount_target.closest_climb_point(local_pose.origin)
	if mount_target.is_deck_side(local_pose.origin):
		mount_point = mount_target.top.position
		mount_waypoint = mount_target.landing.position
		var crossing_distance := mount_waypoint.distance_to(mount_point)
		var path_distance := local_pose.origin.distance_to(mount_point)
		if not mount_target.can_mount_directly_from_deck(player, mount_transform):
			var approach_distance := local_pose.origin.distance_to(mount_waypoint)
			path_distance = approach_distance + crossing_distance
			if path_distance > 0.0:
				_waypoint_fraction = approach_distance / path_distance

		var extra_distance := maxf(path_distance - crossing_distance, 0.0)
		_mount_duration = LADDER_DECK_TRANSITION_TIME + minf(mount_time, extra_distance / LADDER_CLIMB_SPEED)

	_height = mount_point.y
	_mount_end_pose = Transform3D(Basis.IDENTITY, mount_point)

## Advance the pose in ladder space. Return whether this step crosses the mount waypoint.
func advance(delta: float) -> bool:
	match _phase:
		LadderPhase.MOUNTING:
			var previous_ease := smoothstep(0.0, 1.0, _phase_progress)
			_phase_progress = move_toward(_phase_progress, 1.0, delta / _mount_duration)
			var mount_ease := smoothstep(0.0, 1.0, _phase_progress)
			local_pose = _mount_start_pose.interpolate_with(_mount_end_pose, mount_ease)

			# Ease once over the full route so movement and turning continue through the waypoint.
			if _waypoint_fraction > 0.0:
				if mount_ease <= _waypoint_fraction:
					local_pose.origin = _mount_start_pose.origin.lerp(mount_waypoint, mount_ease / _waypoint_fraction)
				else:
					var crossing_progress := inverse_lerp(_waypoint_fraction, 1.0, mount_ease)
					local_pose.origin = mount_waypoint.lerp(_mount_end_pose.origin, crossing_progress)

			if _phase_progress == 1.0:
				_phase = LadderPhase.CLIMBING

			return previous_ease < _waypoint_fraction and mount_ease > _waypoint_fraction

		LadderPhase.CLIMBING:
			var input := Input.get_axis("move_back", "move_forward")
			if _height == 0.0:
				input = maxf(input, 0.0)
			_speed = move_toward(_speed, input * LADDER_CLIMB_SPEED, LADDER_CLIMB_ACCELERATION * delta)

			var top_height := mount_target.top.position.y
			_height = clampf(_height + _speed * delta, 0.0, top_height)
			if _height == top_height and _speed > 0.0:
				_phase = LadderPhase.BOARDING
				_phase_progress = 0.0
			elif _height == 0.0 and _speed < 0.0:
				_speed = 0.0

			local_pose.origin = Vector3.UP * _height

		LadderPhase.BOARDING:
			_phase_progress = move_toward(_phase_progress, 1.0, delta / LADDER_DECK_TRANSITION_TIME)
			var boarding_ease := smoothstep(0.0, 1.0, _phase_progress)
			local_pose.origin = mount_target.top.position.lerp(mount_target.landing.position, boarding_ease)

	return false

func has_boarded() -> bool:
	return _phase == LadderPhase.BOARDING and _phase_progress == 1.0

func end() -> void:
	mount_target = null
