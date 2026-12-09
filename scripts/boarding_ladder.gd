extends "res://scripts/interaction_target.gd"
## The origin is the lowest player position. Local +Y points up the ladder and +Z points away from the hull.

const ShipDeck = preload("res://scripts/ship_deck.gd")

const DECK_ENTRY_HEIGHT_TOLERANCE := 0.25

@onready var deck: ShipDeck = get_parent()
@onready var top: Marker3D = $Top
@onready var landing: Marker3D = $DeckLanding
@onready var interaction_point: Marker3D = $InteractionPoint

func get_active_prompt_rows() -> Array[PromptRow]:
	return [
		PromptRow.new("Climb / descend", [&"move_forward", &"move_back"]),
		PromptRow.new("Jump off", [&"jump"]),
	]

func get_prompt_position(interactor: CharacterBody3D) -> Vector3:
	var local_position := get_mount_transform().affine_inverse() * interactor.global_position
	if is_deck_side(local_position):
		return top.global_position
	return interaction_point.global_position

func get_distance_squared(interactor: CharacterBody3D) -> float:
	var mount_transform := get_mount_transform()
	var local_position := mount_transform.affine_inverse() * interactor.global_position
	var from_deck := is_deck_side(local_position)
	# The deck collision is one-sided, so a sweep alone can allow entry from below it.
	if from_deck and local_position.y < landing.position.y - DECK_ENTRY_HEIGHT_TOLERANCE:
		return INF

	var mount_point := landing.position if from_deck else closest_climb_point(local_position)
	var offset := mount_point - local_position
	var distance_squared := offset.length_squared()
	if distance_squared > maxf(marker_reach, interact_reach) ** 2:
		return INF

	var mount_pose := _get_aligned_mount_pose(interactor, mount_transform)
	if interactor.test_move(mount_pose, mount_transform.basis * offset, null, interactor.safe_margin):
		return INF

	if from_deck:
		mount_pose.origin = mount_transform * mount_point
		var to_top := mount_transform.basis * (top.position - mount_point)
		if interactor.test_move(mount_pose, to_top, null, interactor.safe_margin):
			return INF

	return distance_squared

func can_mount_directly_from_deck(interactor: CharacterBody3D, mount_transform: Transform3D) -> bool:
	var mount_pose := _get_aligned_mount_pose(interactor, mount_transform)
	var motion := mount_transform * top.position - mount_pose.origin
	return not interactor.test_move(mount_pose, motion, null, interactor.safe_margin)

func _get_aligned_mount_pose(interactor: CharacterBody3D, mount_transform: Transform3D) -> Transform3D:
	# Check paths with the capsule aligned to the ship as it will be on the ladder.
	var mount_pose := interactor.global_transform
	var align_to_ladder := Quaternion(interactor.up_direction, mount_transform.basis.y.normalized())
	mount_pose.basis = Basis(align_to_ladder) * mount_pose.basis
	return mount_pose

func get_mount_transform() -> Transform3D:
	return deck.get_physics_pose() * transform

func is_deck_side(local_position: Vector3) -> bool:
	return local_position.z < -0.05

func closest_climb_point(local_position: Vector3) -> Vector3:
	return Vector3.UP * clampf(local_position.y, 0.0, top.position.y)
