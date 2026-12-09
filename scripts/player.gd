extends CharacterBody3D

const PlayerMountController = preload("res://scripts/player_mount_controller.gd")
const ShipDeck = preload("res://scripts/ship_deck.gd")

const MAX_LOOK_ANGLE := deg_to_rad(89.0)
const CROUCH_TRANSITION_TIME := 0.1

const MOUNT_TIME := 0.3

const STEP_PROBE_INSET := 0.02
const RISER_NORMAL_TOLERANCE := 0.001

const FLOAT_EYE_CLEARANCE := 0.4
const FLOAT_RESPONSE := 6.0
const SWIM_ACCELERATION := 8.0

@export var water: WaveWater

@export var move_speed := 5.0
@export var swim_speed := 3.0
@export var sprint_speed_multiplier := 1.5
@export var crouch_speed_multiplier := 0.45
@export var crouch_height := 1.25

@export var jump_speed := 5.0
@export var air_acceleration := 6.0
## Horizontal damping rate while airborne, in inverse seconds.
@export var air_drag := 1.2

@export var mouse_sensitivity := 0.0025

## Maximum stair rise or drop in meters. Only grounded players can step down.
@export_range(0.0, 1.0, 0.01, "or_greater") var max_step_height := 0.5
## Higher values make the camera settle more quickly after a stair step.
@export_range(1.0, 40.0, 0.5, "or_greater") var stair_camera_response := 16.0

## Static and animatable bodies on these layers carry the player by their full transform.
@export_flags_3d_physics var transform_platform_layers := 0

var crouch_drop: float
var crouch_progress := 0.0
var crouch_amount := 0.0

var stair_camera_offset := 0.0
var supported_by_step := false
var step_collision := KinematicCollision3D.new()
var step_probe := PhysicsRayQueryParameters3D.new()

var platform: StaticBody3D
var platform_transform: Transform3D
var motion_test := PhysicsTestMotionParameters3D.new()
var motion_result := PhysicsTestMotionResult3D.new()

var _attached := false
var _movement_recovery_remaining := 0.0
var _dismount_start_roll := 0.0
var _dismount_progress := 1.0

@onready var camera: Camera3D = $Camera3D
@onready var collider: CollisionShape3D = $CollisionShape3D

@onready var _interaction_controller: Node = $InteractionController
@onready var _mount_controller: PlayerMountController = $MountController

@onready var capsule := collider.shape.duplicate() as CapsuleShape3D
@onready var standing_height := capsule.height
@onready var standing_collider_position := collider.position
@onready var feet_offset_y := standing_collider_position.y - standing_height * 0.5

@onready var standing_camera_y := camera.position.y

func _ready() -> void:
	collider.shape = capsule
	crouch_drop = standing_height - clampf(crouch_height, capsule.radius * 2.0, standing_height)

	platform_floor_layers &= ~transform_platform_layers
	platform_wall_layers &= ~transform_platform_layers

	motion_test.margin = safe_margin
	step_probe.exclude = [get_rid()]
	step_probe.hit_back_faces = false

	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _unhandled_input(event: InputEvent) -> void:
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		return

	if event.is_action_pressed("ui_cancel"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseMotion:
		var yaw: float = -event.screen_relative.x * mouse_sensitivity
		if not _attached:
			rotate_y(yaw)
		else:
			camera.rotation.y += yaw

		camera.rotation.x = clampf(
			camera.rotation.x - event.screen_relative.y * mouse_sensitivity,
			-MAX_LOOK_ANGLE,
			MAX_LOOK_ANGLE
		)

func _physics_process(delta: float) -> void:
	if _dismount_progress < 1.0:
		_dismount_progress = move_toward(_dismount_progress, 1.0, delta / MOUNT_TIME)
		var dismount_ease := smoothstep(0.0, 1.0, _dismount_progress)
		camera.rotation.z = lerpf(_dismount_start_roll, 0.0, dismount_ease)

	var was_attached := _attached
	var platform_velocity := Vector3.ZERO
	if not was_attached:
		platform_velocity = _follow_platform(delta)
		_movement_recovery_remaining = maxf(_movement_recovery_remaining - delta, 0.0)

	var allow_movement_input: bool = _interaction_controller.update(
		delta, _movement_recovery_remaining == 0.0
	)
	if not was_attached and not _attached:
		_move(delta, platform_velocity, allow_movement_input)

func _move(delta: float, platform_velocity: Vector3, allow_movement_input: bool) -> void:
	var was_grounded := is_on_floor() or supported_by_step
	var water_surface := _water_surface()
	var float_height := water_surface.x + FLOAT_EYE_CLEARANCE - standing_camera_y
	var swim_entry_height := float_height if was_grounded else water_surface.x - feet_offset_y
	var swimming := global_position.y < swim_entry_height
	_update_crouch(delta, swimming)

	var move_input := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	if not allow_movement_input or _movement_recovery_remaining > 0.0:
		move_input = Vector2.ZERO
	var direction := global_basis * Vector3(move_input.x, 0.0, move_input.y)
	if is_instance_valid(platform):
		var platform_basis := platform_transform.basis
		direction = platform_basis * direction.rotated(Vector3.UP, -platform_basis.get_euler().y)

	var jumping := allow_movement_input and was_grounded and not swimming and Input.is_action_just_pressed("jump")
	var start_position := global_position

	if swimming:
		_swim(direction, float_height, water_surface.y, delta)
	elif was_grounded:
		var standing_speed_multiplier := sprint_speed_multiplier if Input.is_action_pressed("sprint") else 1.0
		var speed_multiplier := lerpf(standing_speed_multiplier, crouch_speed_multiplier, crouch_amount)
		velocity = direction * move_speed * speed_multiplier

		if jumping:
			velocity += up_direction * jump_speed
	else:
		var horizontal_velocity := velocity.slide(up_direction)
		var vertical_speed := velocity.dot(up_direction) + get_gravity().y * delta

		if not direction.is_zero_approx():
			var steering_speed := maxf(move_speed, horizontal_velocity.length())
			horizontal_velocity = horizontal_velocity.move_toward(
				direction * steering_speed, air_acceleration * delta
			)

		velocity = horizontal_velocity * exp(-air_drag * delta) + up_direction * vertical_speed

	var can_step_up := not jumping and not swimming
	supported_by_step = can_step_up and _try_step_up(velocity.slide(up_direction) * delta)
	if supported_by_step:
		velocity = (global_position - start_position).slide(up_direction) / delta
	else:
		move_and_slide()
		if was_grounded and can_step_up and not is_on_floor():
			apply_floor_snap()
			supported_by_step = not is_on_floor() and _try_step_down()

	var grounded := is_on_floor() or supported_by_step
	var deck := platform as ShipDeck if is_instance_valid(platform) else null
	# Keep the ship's movement frame through jumps and gaps within its outline.
	if deck == null or not deck.contains_world_position(global_position):
		if supported_by_step:
			_set_platform(step_collision.get_collider())
		elif grounded:
			_set_platform(_get_floor_collider())
		else:
			platform = null
			match platform_on_leave:
				PLATFORM_ON_LEAVE_ADD_VELOCITY:
					velocity += platform_velocity
				PLATFORM_ON_LEAVE_ADD_UPWARD_VELOCITY:
					var downward_speed := minf(platform_velocity.y, 0.0)
					velocity += platform_velocity - Vector3.UP * downward_speed

	var step_height := 0.0
	if supported_by_step or (was_grounded and can_step_up and grounded):
		step_height = (start_position - global_position).dot(up_direction) * up_direction.y
	update_stair_camera(delta, step_height)

func is_grounded_on(body: StaticBody3D) -> bool:
	return platform == body and (is_on_floor() or supported_by_step)

func begin_attachment() -> void:
	_attached = true
	_set_platform(null)
	velocity = Vector3.ZERO
	supported_by_step = false

func start_mount(mount_transform: Transform3D, pitch: float) -> void:
	var local_pose := mount_transform.affine_inverse() * global_transform
	_mount_controller.begin(local_pose, camera.position.y, pitch - camera.rotation.x)

	begin_attachment()
	_set_crouch_progress(0.0)
	stair_camera_offset = 0.0

func advance_mount(delta: float, mount_transform: Transform3D) -> void:
	var pose := mount_transform * _mount_controller.advance(delta, MOUNT_TIME)
	apply_attachment_pose(pose, mount_transform.basis.y)

	camera.position.y = _mount_controller.get_eye_height(standing_camera_y)
	camera.rotation.x = clampf(
		camera.rotation.x + _mount_controller.mount_pitch_delta, -MAX_LOOK_ANGLE, MAX_LOOK_ANGLE
	)

func is_mount_ready() -> bool:
	return _mount_controller.is_mounted()

func apply_attachment_pose(pose: Transform3D, up: Vector3) -> void:
	global_transform = pose
	up_direction = up
	_align_collider()

func push_off_attachment(push_velocity: Vector3, recovery_time: float) -> void:
	end_attachment()
	_movement_recovery_remaining = recovery_time

	velocity = push_velocity
	move_and_slide()

func end_attachment(deck: ShipDeck = null) -> void:
	_attached = false

	# Preserve the view as the body straightens, then ease out the camera's roll.
	var view_basis := camera.global_basis
	var view_back := view_basis.z
	global_rotation = Vector3(0.0, atan2(view_back.x, view_back.z), 0.0)
	var pitch := atan2(-view_back.y, Vector2(view_back.x, view_back.z).length())
	_dismount_start_roll = global_basis.x.signed_angle_to(view_basis.x, view_back)
	_dismount_progress = 0.0
	camera.rotation = Vector3(pitch, 0.0, _dismount_start_roll)
	stair_camera_offset = camera.position.y - (standing_camera_y - crouch_drop * crouch_amount)

	_set_platform(deck)
	up_direction = platform_transform.basis.y.normalized() if platform != null else Vector3.UP
	_align_collider()
	if platform != null:
		_refresh_floor_contact()

func _refresh_floor_contact() -> void:
	velocity = -up_direction
	move_and_slide()
	apply_floor_snap()
	velocity = Vector3.ZERO

func _water_surface() -> Vector2:
	# Waves can overlap the hull, so a player aboard keeps using the ship's movement frame.
	if is_instance_valid(platform) or not is_instance_valid(water) or not water.covers_position(global_position):
		return Vector2(-INF, 0.0)

	return water.sample_surface(Vector2(global_position.x, global_position.z))

func _swim(direction: Vector3, float_height: float, wave_speed: float, delta: float) -> void:
	var horizontal_velocity := velocity.slide(Vector3.UP).move_toward(
		direction * swim_speed, SWIM_ACCELERATION * delta
	)

	var height_error := float_height - global_position.y
	var speed_error := wave_speed - velocity.y
	var acceleration := FLOAT_RESPONSE * (FLOAT_RESPONSE * height_error + 2.0 * speed_error)
	# Buoyancy can slow a fall or lift the player. Gravity limits downward acceleration.
	var vertical_speed := velocity.y + maxf(get_gravity().y, acceleration) * delta

	velocity = horizontal_velocity + Vector3.UP * vertical_speed

func _follow_platform(delta: float) -> Vector3:
	up_direction = Vector3.UP
	if not is_instance_valid(platform):
		_align_collider()
		return Vector3.ZERO

	# The ship's static deck collider updates with the hull, so carry and movement share its pose.
	var current_transform := _get_platform_pose(platform)
	var platform_motion := current_transform * platform_transform.affine_inverse()
	velocity = platform_motion.basis * velocity

	var previous_yaw := platform_transform.basis.get_euler().y
	var current_yaw := current_transform.basis.get_euler().y
	platform_transform = current_transform
	up_direction = current_transform.basis.y.normalized()

	# Carry the heading around with the ship while keeping the camera upright.
	rotate_y(angle_difference(previous_yaw, current_yaw))
	_align_collider()

	var displacement := platform_motion * global_position - global_position
	if not displacement.is_zero_approx():
		motion_test.from = global_transform
		motion_test.motion = displacement
		motion_test.exclude_bodies = [platform.get_rid()]
		motion_test.max_collisions = 1

		if PhysicsServer3D.body_test_motion(get_rid(), motion_test, motion_result):
			global_position += motion_result.get_travel()
		else:
			global_position += displacement

	return displacement / delta

func _set_platform(body: Object) -> void:
	if body == platform:
		return

	platform = body as StaticBody3D
	if platform == null or (platform.collision_layer & transform_platform_layers) == 0:
		platform = null
		return

	platform_transform = _get_platform_pose(platform)

func _get_platform_pose(body: StaticBody3D) -> Transform3D:
	var deck := body as ShipDeck
	if deck != null:
		return deck.get_physics_pose()

	return PhysicsServer3D.body_get_state(body.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM)

func _get_floor_collider() -> Object:
	if transform_platform_layers == 0:
		return null

	# Floor snaps do not expose their collider through the slide collisions.
	var floor_dot := cos(floor_max_angle)
	motion_test.from = global_transform
	motion_test.motion = -up_direction * (floor_snap_length + safe_margin)
	motion_test.exclude_bodies = []
	motion_test.max_collisions = 6

	if PhysicsServer3D.body_test_motion(get_rid(), motion_test, motion_result):
		for i in motion_result.get_collision_count():
			if motion_result.get_collision_normal(i).dot(up_direction) >= floor_dot:
				return motion_result.get_collider(i)

	for i in get_slide_collision_count():
		var collision := get_slide_collision(i)
		for j in collision.get_collision_count():
			if collision.get_normal(j).dot(up_direction) >= floor_dot:
				return collision.get_collider(j)

	return null

func _try_step_up(motion: Vector3) -> bool:
	if max_step_height <= 0.0 or motion.is_zero_approx():
		return false

	var start := global_transform
	if not test_move(start, motion, step_collision, safe_margin):
		return false

	var wall_normal := step_collision.get_normal().slide(up_direction).normalized()
	if _step_over_riser(start, motion):
		return true

	# Preserve the usual slide along a side wall when it meets the stairs.
	var along_wall := motion.slide(wall_normal)
	if along_wall.is_zero_approx() or along_wall.is_equal_approx(motion):
		return false
	return test_move(start, along_wall, step_collision, safe_margin) and _step_over_riser(start, along_wall)

func _step_over_riser(start: Transform3D, motion: Vector3) -> bool:
	var normal := step_collision.get_normal()
	var up_dot := normal.dot(up_direction)
	if up_dot >= cos(floor_max_angle) or up_dot < -RISER_NORMAL_TOLERANCE:
		return false

	# Look just inside the riser to measure the tread itself, rather than the rounded capsule's contact height.
	var wall_normal := normal.slide(up_direction).normalized()
	var probe_point := step_collision.get_position() - wall_normal * STEP_PROBE_INSET
	probe_point += up_direction * ((start.origin - probe_point).dot(up_direction) + feet_offset_y)
	var lift := up_direction * (max_step_height + safe_margin * 2.0)
	var tread := _find_tread(probe_point + lift, probe_point + up_direction * safe_margin)
	if tread.is_empty():
		return false

	if test_move(start, lift, step_collision, safe_margin):
		lift = step_collision.get_travel().project(up_direction)
		if lift.dot(up_direction) <= (tread.position - probe_point).dot(up_direction):
			return false

	var raised := start.translated(lift)
	if test_move(raised, motion, step_collision, safe_margin):
		var side_normal := step_collision.get_normal().slide(up_direction).normalized()
		motion = motion.slide(side_normal)
		if motion.is_zero_approx() or test_move(raised, motion, null, safe_margin):
			return false

	var above_tread := raised.translated(motion)
	if not test_move(above_tread, -lift, step_collision, safe_margin):
		return false
	var landing := above_tread.origin + step_collision.get_travel()
	if (landing - start.origin).dot(up_direction) <= safe_margin:
		return false

	if step_collision.get_normal().dot(up_direction) <= 0.0:
		return false

	# Only take the step after all three capsule sweeps have cleared the route.
	global_position = landing
	return true

func _try_step_down() -> bool:
	if max_step_height <= 0.0:
		return false

	var motion := -up_direction * (max_step_height + safe_margin)
	if not test_move(global_transform, motion, step_collision, safe_margin):
		return false

	var up_dot := step_collision.get_normal().dot(up_direction)
	if up_dot <= 0.0:
		return false
	if up_dot < cos(floor_max_angle):
		# The capsule can catch the lip while a lower tread is already under its center.
		var feet := global_position + up_direction * feet_offset_y
		if _find_tread(feet + up_direction * safe_margin, feet + motion).is_empty():
			return false

	global_position += step_collision.get_travel()
	velocity = velocity.slide(up_direction)
	apply_floor_snap()
	return true

func _find_tread(from: Vector3, to: Vector3) -> Dictionary:
	var hit := _cast_ray(from, to)
	if not hit.is_empty() and hit.normal.dot(up_direction) >= cos(floor_max_angle):
		return hit
	return {}

func _cast_ray(from: Vector3, to: Vector3) -> Dictionary:
	step_probe.from = from
	step_probe.to = to
	step_probe.collision_mask = collision_mask
	return get_world_3d().direct_space_state.intersect_ray(step_probe)

func update_stair_camera(delta: float, step_height := 0.0) -> void:
	stair_camera_offset = stair_camera_offset * exp(-stair_camera_response * delta) + step_height

	var eye_y := standing_camera_y - crouch_drop * crouch_amount
	var room_below := clampf(eye_y - feet_offset_y - camera.near, 0.0, max_step_height)
	var room_above := max_step_height

	if stair_camera_offset > 0.0:
		# Check actual headroom so the camera can ease down across consecutive steps.
		var eye := global_position + Vector3.UP * eye_y
		var rise := minf(room_above, stair_camera_offset)
		var ceiling := _cast_ray(eye, eye + Vector3.UP * (rise + camera.near))
		if not ceiling.is_empty():
			room_above = maxf(ceiling.position.y - eye.y - camera.near, 0.0)

	stair_camera_offset = clampf(stair_camera_offset, -room_below, room_above)
	camera.position.y = eye_y + stair_camera_offset

func _align_collider() -> void:
	var local_up := global_basis.inverse() * up_direction
	if not local_up.is_equal_approx(collider.basis.y):
		collider.basis = Basis(Quaternion(Vector3.UP, local_up))
		_position_collider()

func _position_collider() -> void:
	var center_drop := (standing_height - capsule.height) * 0.5
	collider.position = collider.basis * (standing_collider_position - Vector3.UP * center_drop)

func _update_crouch(delta: float, swimming: bool) -> void:
	var target := 1.0 if not swimming and Input.is_action_pressed("crouch") else 0.0
	if crouch_progress == target:
		return

	# Sweep the current capsule through the space it would occupy at standing height.
	var remaining_rise := standing_height - capsule.height
	if target == 0.0 and remaining_rise > 0.0 and test_move(global_transform, up_direction * remaining_rise):
		return

	_set_crouch_progress(move_toward(crouch_progress, target, delta / CROUCH_TRANSITION_TIME))

func _set_crouch_progress(progress: float) -> void:
	crouch_progress = progress
	crouch_amount = smoothstep(0.0, 1.0, progress)
	capsule.height = standing_height - crouch_drop * crouch_amount
	_position_collider()
