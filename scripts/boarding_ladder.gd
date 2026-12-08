extends "res://scripts/interaction_target.gd"
## The origin is the lowest player position. Local +Y points up the ladder and +Z points away from the hull.

const ShipDeck = preload("res://scripts/ship_deck.gd")

@onready var deck: ShipDeck = get_parent()
@onready var top: Marker3D = $Top
@onready var landing: Marker3D = $DeckLanding
@onready var interaction_point: Marker3D = $InteractionPoint

func get_prompt_position() -> Vector3:
	return interaction_point.global_position

func get_distance_squared(interactor: CharacterBody3D) -> float:
	var mount_transform := get_mount_transform()
	var local_position := mount_transform.affine_inverse() * interactor.global_position
	if local_position.z < -0.05:
		return INF

	var offset := closest_climb_point(local_position) - local_position
	var distance_squared := offset.length_squared()
	if distance_squared > maxf(marker_reach, interact_reach) ** 2:
		return INF

	# Check the path with the capsule aligned to the ship as it will be on the ladder.
	var mount_pose := interactor.global_transform
	var align_to_ladder := Quaternion(interactor.up_direction, mount_transform.basis.y.normalized())
	mount_pose.basis = Basis(align_to_ladder) * mount_pose.basis
	if interactor.test_move(mount_pose, mount_transform.basis * offset, null, interactor.safe_margin):
		return INF

	return distance_squared

func get_mount_transform() -> Transform3D:
	return deck.get_physics_pose() * transform

func closest_climb_point(local_position: Vector3) -> Vector3:
	return Vector3.UP * clampf(local_position.y, 0.0, top.position.y)
