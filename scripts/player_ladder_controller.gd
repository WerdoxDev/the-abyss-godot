extends Node

const BoardingLadder = preload("res://scripts/boarding_ladder.gd")

const LADDER_CLIMB_SPEED := 3.0
const LADDER_CLIMB_ACCELERATION := 18.0

const LADDER_BOARDING_TIME := 0.75

enum LadderPhase { MOUNTING, CLIMBING, BOARDING }

var mount_target: BoardingLadder
var local_pose := Transform3D.IDENTITY

var _phase := LadderPhase.MOUNTING
var _phase_progress := 0.0
var _mount_start_pose: Transform3D

var _height := 0.0
var _speed := 0.0

func begin(target: BoardingLadder, player_pose: Transform3D) -> void:
	mount_target = target
	_phase = LadderPhase.MOUNTING
	_phase_progress = 0.0
	_speed = 0.0

	_mount_start_pose = mount_target.get_mount_transform().affine_inverse() * player_pose
	local_pose = _mount_start_pose
	_height = mount_target.closest_climb_point(local_pose.origin).y

## Advance the mount or climb and update the player's pose in ladder space.
func advance(delta: float, mount_time: float) -> void:
	match _phase:
		LadderPhase.MOUNTING:
			_phase_progress = move_toward(_phase_progress, 1.0, delta / mount_time)
			var mount_ease := smoothstep(0.0, 1.0, _phase_progress)
			var mount_pose := Transform3D(Basis.IDENTITY, Vector3.UP * _height)
			local_pose = _mount_start_pose.interpolate_with(mount_pose, mount_ease)

			if _phase_progress == 1.0:
				_phase = LadderPhase.CLIMBING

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

		_:
			_phase_progress = move_toward(_phase_progress, 1.0, delta / LADDER_BOARDING_TIME)
			var boarding_ease := smoothstep(0.0, 1.0, _phase_progress)
			local_pose.origin = mount_target.top.position.lerp(mount_target.landing.position, boarding_ease)

func has_boarded() -> bool:
	return _phase == LadderPhase.BOARDING and _phase_progress == 1.0

func end() -> void:
	mount_target = null
