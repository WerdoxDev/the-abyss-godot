extends RigidBody3D

const WHEEL_ANGLE := deg_to_rad(75.0)
const RUDDER_ANGLE := deg_to_rad(30.0)
## Follow the rake of the rudder stock at the stern.
const RUDDER_HINGE_TILT := deg_to_rad(26.0)
const RUDDER_HINGE_AXIS := Vector3(0.0, cos(RUDDER_HINGE_TILT), sin(RUDDER_HINGE_TILT))

const STEERING_RESPONSE := 3.5

@export var water: WaveWater
## Depth of the float points below still water when supporting the ship's weight.
@export_range(0.1, 4.0, 0.01, "or_greater") var equilibrium_depth := 0.55
@export_range(0.0, 2.0, 0.01, "or_greater") var damping_ratio := 0.8

@export var turn_speed_degrees := 35.0

var steering_input := 0.0

var _steering := 0.0

@onready var _wheel: MeshInstance3D = $Wheel
@onready var _rudder_pivot: Node3D = $RudderPivot

@onready var _float_points_root: Node3D = $FloatPoints
@onready var _float_points := _float_points_root.find_children("*", "Marker3D", false)

func _physics_process(delta: float) -> void:
	_steering = move_toward(_steering, steering_input, STEERING_RESPONSE * delta)
	_wheel.rotation.z = -_steering * WHEEL_ANGLE
	_rudder_pivot.basis = Basis(RUDDER_HINGE_AXIS, _steering * RUDDER_ANGLE)

	if freeze:
		return

	var state := PhysicsServer3D.body_get_direct_state(get_rid())
	_apply_helm(state)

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

func _apply_helm(state: PhysicsDirectBodyState3D) -> void:
	var yaw_inverse_inertia := Vector3.UP.dot(state.inverse_inertia_tensor * Vector3.UP)
	if yaw_inverse_inertia > 0.0:
		var yaw_error := -_steering * deg_to_rad(turn_speed_degrees) - state.angular_velocity.y
		state.apply_torque(Vector3.UP * (yaw_error * 2.5 / yaw_inverse_inertia))
