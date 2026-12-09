extends "res://scripts/interaction_target.gd"

const Ship = preload("res://scripts/ship_buoyancy.gd")
const ShipDeck = preload("res://scripts/ship_deck.gd")

const WHEEL_ANGLE := deg_to_rad(180.0)

@onready var ship: Ship = get_parent()
@onready var deck: ShipDeck = ship.get_node("WalkableCollision")
@onready var _wheel: MeshInstance3D = $Wheel
@onready var _interaction_point: Marker3D = $InteractionPoint
@onready var _mount: Marker3D = $Mount

func _physics_process(_delta: float) -> void:
	_wheel.rotation.z = -ship.steering_position * WHEEL_ANGLE

func begin_interaction(player: Player) -> bool:
	player.start_mount(get_mount_transform(), 0.0)
	return true

func update_interaction(player: Player, delta: float) -> bool:
	player.advance_mount(delta, get_mount_transform())
	if Input.is_action_just_pressed(INTERACT_ACTION):
		return false

	if player.is_mount_ready():
		ship.steering_input = Input.get_axis("move_left", "move_right")
	return true

func end_interaction(player: Player, cancelled: bool) -> void:
	if is_instance_valid(ship):
		ship.steering_input = 0.0

	player.end_attachment(null if cancelled else deck)

func get_status_rows() -> Array[StatusRow]:
	var read_rudder_angle := func() -> String:
		return "%d°" % roundi(ship.rudder_angle_degrees)
	return [StatusRow.new("Rudder angle", read_rudder_angle)]

func get_active_prompt_rows() -> Array[PromptRow]:
	return [
		PromptRow.new("Adjust rudder angle", [&"move_left", &"move_right"]),
		PromptRow.new("Leave helm", [INTERACT_ACTION]),
	]

func get_prompt_position(_interactor: CharacterBody3D) -> Vector3:
	return _interaction_point.global_position

func get_distance_squared(interactor: CharacterBody3D) -> float:
	var offset := get_mount_transform().origin - interactor.global_position
	var distance_squared := offset.length_squared()
	if distance_squared > maxf(marker_reach, interact_reach) ** 2:
		return INF

	if interactor.test_move(interactor.global_transform, offset, null, interactor.safe_margin):
		return INF

	return distance_squared

func get_mount_transform() -> Transform3D:
	return deck.get_physics_pose() * transform * _mount.transform
