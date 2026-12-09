extends "res://scripts/interaction_target.gd"

const Ship = preload("res://scripts/ship_buoyancy.gd")
const ShipDeck = preload("res://scripts/ship_deck.gd")

@onready var deck: ShipDeck = get_parent()
@onready var ship: Ship = deck.get_parent()
@onready var _interaction_point: Marker3D = $InteractionPoint

func get_active_prompt_rows() -> Array[PromptRow]:
	var read_rudder_angle := func() -> String:
		return "%d°" % roundi(ship.rudder_angle_degrees)
	return [
		PromptRow.new("Rudder angle", [&"move_left", &"move_right"], read_rudder_angle),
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
	return deck.get_physics_pose() * transform
