extends RefCounted

const Player = preload("res://scripts/player.gd")
const ShipDeck = preload("res://scripts/ship_deck.gd")

const LADDER_CLIMB_SPEED := 3.0
const LADDER_CLIMB_ACCELERATION := 18.0

const LADDER_MOUNT_TIME := 0.3
const LADDER_DECK_TRANSITION_TIME := 0.5
const LADDER_PUSH_SPEED := 3.2
const LADDER_PUSH_UP_SPEED := 1.8
const LADDER_RELEASE_TIME := 0.22

enum LadderPhase { MOUNTING, CLIMBING, BOARDING }

var _top: Marker3D
var _landing: Marker3D
var _local_pose := Transform3D.IDENTITY
var _mount_waypoint: Vector3

var _phase := LadderPhase.MOUNTING
var _phase_progress := 0.0
var _mount_start_pose: Transform3D
var _mount_end_pose: Transform3D
var _mount_duration: float
var _waypoint_fraction := 0.0

var _height := 0.0
var _speed := 0.0

var _pushing_off := false
var _push_velocity: Vector3
var _boarding_delta := 0.0

func begin(
	local_pose: Transform3D, top: Marker3D, landing: Marker3D,
	mount_point: Vector3, from_deck: bool, needs_waypoint: bool
) -> void:
	_top = top
	_landing = landing
	_mount_start_pose = local_pose
	_local_pose = local_pose
	_mount_duration = LADDER_MOUNT_TIME

	if from_deck:
		_mount_waypoint = _landing.position
		var crossing_distance := _mount_waypoint.distance_to(mount_point)
		var path_distance := _local_pose.origin.distance_to(mount_point)
		if needs_waypoint:
			var approach_distance := _local_pose.origin.distance_to(_mount_waypoint)
			path_distance = approach_distance + crossing_distance
			if path_distance > 0.0:
				_waypoint_fraction = approach_distance / path_distance

		var extra_distance := maxf(path_distance - crossing_distance, 0.0)
		_mount_duration = LADDER_DECK_TRANSITION_TIME + minf(
			LADDER_MOUNT_TIME, extra_distance / LADDER_CLIMB_SPEED
		)

	_height = mount_point.y
	_mount_end_pose = Transform3D(Basis.IDENTITY, mount_point)

func update(player: Player, delta: float, mount_transform: Transform3D) -> bool:
	var carried_position := mount_transform * _local_pose.origin
	var ladder_velocity := (carried_position - player.global_position) / delta
	var jumping := Input.is_action_just_pressed("jump")
	var crossed_waypoint := not jumping and _advance(delta)

	# Follow the ladder pose directly and sweep only movement relative to it.
	var target := mount_transform * _local_pose
	player.apply_attachment_pose(
		Transform3D(target.basis, carried_position), mount_transform.basis.y.normalized()
	)

	# Sweep both legs when an update crosses the waypoint, keeping the route clear of the hull.
	var blocked := false
	if crossed_waypoint:
		var waypoint_motion := mount_transform * _mount_waypoint - carried_position
		blocked = not waypoint_motion.is_zero_approx() and player.move_and_collide(waypoint_motion) != null

	var motion := target.origin - player.global_position
	if jumping or blocked or (not motion.is_zero_approx() and player.move_and_collide(motion)):
		_pushing_off = true
		_push_velocity = mount_transform.basis.z.slide(Vector3.UP).normalized() * LADDER_PUSH_SPEED
		_push_velocity += Vector3.UP * LADDER_PUSH_UP_SPEED + ladder_velocity
		return false

	if _phase == LadderPhase.BOARDING and _phase_progress == 1.0:
		_boarding_delta = delta
		return false

	player.update_stair_camera(delta)
	return true

func end(player: Player, deck: ShipDeck, cancelled: bool) -> void:
	if cancelled:
		player.end_attachment()
	elif _pushing_off:
		player.push_off_attachment(_push_velocity, LADDER_RELEASE_TIME)
	else:
		player.end_attachment(deck)
		player.update_stair_camera(_boarding_delta)

## Advance the pose in ladder space. Return whether this step crosses the mount waypoint.
func _advance(delta: float) -> bool:
	match _phase:
		LadderPhase.MOUNTING:
			var previous_ease := smoothstep(0.0, 1.0, _phase_progress)
			_phase_progress = move_toward(_phase_progress, 1.0, delta / _mount_duration)
			var mount_ease := smoothstep(0.0, 1.0, _phase_progress)
			_local_pose = _mount_start_pose.interpolate_with(_mount_end_pose, mount_ease)

			# Ease once over the full route so movement and turning continue through the waypoint.
			if _waypoint_fraction > 0.0:
				if mount_ease <= _waypoint_fraction:
					_local_pose.origin = _mount_start_pose.origin.lerp(_mount_waypoint, mount_ease / _waypoint_fraction)
				else:
					var crossing_progress := inverse_lerp(_waypoint_fraction, 1.0, mount_ease)
					_local_pose.origin = _mount_waypoint.lerp(_mount_end_pose.origin, crossing_progress)

			if _phase_progress == 1.0:
				_phase = LadderPhase.CLIMBING

			return previous_ease < _waypoint_fraction and mount_ease > _waypoint_fraction

		LadderPhase.CLIMBING:
			var input := Input.get_axis("move_back", "move_forward")
			if _height == 0.0:
				input = maxf(input, 0.0)
			_speed = move_toward(_speed, input * LADDER_CLIMB_SPEED, LADDER_CLIMB_ACCELERATION * delta)

			var top_height := _top.position.y
			_height = clampf(_height + _speed * delta, 0.0, top_height)
			if _height == top_height and _speed > 0.0:
				_phase = LadderPhase.BOARDING
				_phase_progress = 0.0
			elif _height == 0.0 and _speed < 0.0:
				_speed = 0.0

			_local_pose.origin = Vector3.UP * _height

		LadderPhase.BOARDING:
			_phase_progress = move_toward(_phase_progress, 1.0, delta / LADDER_DECK_TRANSITION_TIME)
			var boarding_ease := smoothstep(0.0, 1.0, _phase_progress)
			_local_pose.origin = _top.position.lerp(_landing.position, boarding_ease)

	return false
