extends RigidBody3D

const SailRigging = preload("res://scripts/ship_sail_rigging.gd")

const RUDDER_ANGLE := deg_to_rad(30.0)
## Follow the rake of the rudder stock at the stern.
const RUDDER_HINGE_TILT := deg_to_rad(26.0)
const RUDDER_HINGE_AXIS := Vector3(0.0, cos(RUDDER_HINGE_TILT), sin(RUDDER_HINGE_TILT))

const STEERING_SPEED := 0.5

const MAX_SAIL_ANGLE_DEGREES := 45.0
const MAX_SAIL_LENGTH_STEP := 4
const SAIL_SPEED_RESPONSE := 0.65
const ANCHOR_BRAKE := 4.0
const ANCHOR_YAW_BRAKE := deg_to_rad(35.0)

@export var water: WaveWater
## Depth of the float points below still water when supporting the ship's weight.
@export_range(0.1, 4.0, 0.01, "or_greater") var equilibrium_depth := 0.55
@export_range(0.0, 2.0, 0.01, "or_greater") var damping_ratio := 0.8

@export var turn_speed_degrees := 35.0

@export_range(0.0, 30.0, 0.1, "or_greater") var max_sail_speed := 8.0
## Ordered from furled to fully deployed in 25% steps.
@export var main_sail_meshes: Array[Mesh]
@export var fore_sail_meshes: Array[Mesh]

var steering_input := 0.0
var anchor_lowered := false
var steering_position: float:
	get:
		return _steering
var rudder_angle_degrees: float:
	get:
		return rad_to_deg(_steering * RUDDER_ANGLE)

var sail_angle_degrees := 0.0
var sail_length_percent: int:
	get:
		return _sail_length_step * 25

var _steering := 0.0
var _sail_length_step := 0

@onready var _rudder_pivot: Node3D = $RudderPivot
@onready var _main_yard: MeshInstance3D = $"Main Yard"
@onready var _fore_yard: MeshInstance3D = $"Fore Yard"
@onready var _main_sail: MeshInstance3D = $"Main Yard/Main Sail"
@onready var _fore_sail: MeshInstance3D = $"Fore Yard/Fore Sail"
@onready var _sail_rigging: SailRigging = $SailRigging

@onready var _float_points_root: Node3D = $FloatPoints
@onready var _float_points := _float_points_root.find_children("*", "Marker3D", false)

func adjust_sail_angle(angle_delta: float) -> void:
	var next_angle := clampf(
		sail_angle_degrees + angle_delta, -MAX_SAIL_ANGLE_DEGREES, MAX_SAIL_ANGLE_DEGREES
	)
	if next_angle == sail_angle_degrees:
		return

	sail_angle_degrees = next_angle
	_main_yard.rotation_degrees.y = sail_angle_degrees
	_fore_yard.rotation_degrees.y = sail_angle_degrees
	_sail_rigging.update_lines(_sail_length_step)

func step_sail_length(step_delta: int) -> void:
	var next_step := clampi(_sail_length_step + step_delta, 0, MAX_SAIL_LENGTH_STEP)
	if next_step == _sail_length_step:
		return

	_sail_length_step = next_step
	_main_sail.mesh = main_sail_meshes[_sail_length_step]
	_fore_sail.mesh = fore_sail_meshes[_sail_length_step]

	var ripple_exposure := float(_sail_length_step) / MAX_SAIL_LENGTH_STEP
	_main_sail.set_instance_shader_parameter(&"ripple_exposure", ripple_exposure)
	_fore_sail.set_instance_shader_parameter(&"ripple_exposure", ripple_exposure)
	_sail_rigging.update_lines(_sail_length_step)

func _physics_process(delta: float) -> void:
	_steering = clampf(_steering + steering_input * STEERING_SPEED * delta, -1.0, 1.0)
	_rudder_pivot.basis = Basis(RUDDER_HINGE_AXIS, _steering * RUDDER_ANGLE)

	if freeze:
		return

	var state := PhysicsServer3D.body_get_direct_state(get_rid())
	if anchor_lowered:
		_brake_at_anchor(state, delta)
	else:
		_apply_helm(state)
		_apply_sail_drive(state)

	if not is_instance_valid(water) or _float_points.is_empty():
		return

	# Water publishes its wave state first, using a lower physics process priority.
	var body_transform := state.transform
	var mass_per_point := mass / _float_points.size()
	var spring := mass_per_point * absf(state.total_gravity.y) / equilibrium_depth
	var damping := 2.0 * damping_ratio * sqrt(spring * mass_per_point)

	for point: Marker3D in _float_points:
		var offset := body_transform.basis * (_float_points_root.transform * point.position)
		var position_on_hull := body_transform.origin + offset
		var surface := water.sample_surface(Vector2(position_on_hull.x, position_on_hull.z))
		var depth := surface.x - position_on_hull.y
		if depth <= 0.0:
			continue

		var relative_speed := state.get_velocity_at_local_position(offset).y - surface.y
		var submersion := minf(depth / equilibrium_depth, 1.0)
		var lift := maxf(spring * depth - damping * relative_speed * submersion, 0.0)
		state.apply_force(Vector3.UP * lift, offset)

func _brake_at_anchor(state: PhysicsDirectBodyState3D, delta: float) -> void:
	var drift := state.linear_velocity.slide(Vector3.UP)
	state.linear_velocity = drift.move_toward(Vector3.ZERO, ANCHOR_BRAKE * delta) + Vector3.UP * state.linear_velocity.y

	var spin := state.angular_velocity
	spin.y = move_toward(spin.y, 0.0, ANCHOR_YAW_BRAKE * delta)
	state.angular_velocity = spin

func _apply_helm(state: PhysicsDirectBodyState3D) -> void:
	var yaw_inverse_inertia := Vector3.UP.dot(state.inverse_inertia_tensor * Vector3.UP)
	if yaw_inverse_inertia > 0.0:
		var yaw_error := -_steering * deg_to_rad(turn_speed_degrees) - state.angular_velocity.y
		state.apply_torque(Vector3.UP * (yaw_error * 2.5 / yaw_inverse_inertia))

func _apply_sail_drive(state: PhysicsDirectBodyState3D) -> void:
	if _sail_length_step == 0:
		return

	var forward := -state.transform.basis.z.slide(Vector3.UP).normalized()
	var forward_speed := state.linear_velocity.dot(forward)
	var target_speed := max_sail_speed * sail_length_percent / 100.0
	# Counter linear damping at cruising speed while allowing the hull to coast.
	var acceleration := (target_speed - forward_speed) * SAIL_SPEED_RESPONSE
	acceleration += target_speed * state.total_linear_damp
	state.apply_central_force(forward * (maxf(acceleration, 0.0) * mass))
