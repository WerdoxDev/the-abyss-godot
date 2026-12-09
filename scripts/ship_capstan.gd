extends "res://scripts/interaction_target.gd"

const Ship = preload("res://scripts/ship_buoyancy.gd")
const ShipDeck = preload("res://scripts/ship_deck.gd")

const LOWER_HOLD_TIME := 0.8
const DROP_TIME := 0.6
const RAISE_SPEED := deg_to_rad(90.0)
const HANDLE_COUNT := 4
const LOOK_PITCH := deg_to_rad(-30.0)

var _raise_angle := 0.0
var _drop_animation: Tween
var _mount_handle := -1

@onready var ship: Ship = get_parent()
@onready var deck: ShipDeck = ship.get_node("WalkableCollision")
@onready var _drum: MeshInstance3D = $Drum
@onready var _handle_mount: Marker3D = $Drum/HandleMount
@onready var _interaction_point: Marker3D = $InteractionPoint

func _ready() -> void:
	super()
	action_text = "to lower anchor"

func begin_interaction(player: Player) -> bool:
	if not ship.anchor_lowered:
		_drop_anchor(TAU)
		return false

	if _mount_handle >= 0 or not player.is_grounded_on(deck):
		return false

	_mount_handle = _find_mount_handle(player)
	if _mount_handle < 0:
		return false

	player.start_mount(get_mount_transform(_mount_handle), LOOK_PITCH)
	return true

func update_interaction(player: Player, delta: float) -> bool:
	var releasing := Input.is_action_just_pressed(INTERACT_ACTION)
	var raised := false
	if not releasing and player.is_mount_ready():
		raised = _wind(delta * Input.get_axis("move_back", "move_forward"))

	player.advance_mount(delta, get_mount_transform(_mount_handle))
	return not releasing and not raised

func end_interaction(player: Player, cancelled: bool) -> void:
	_mount_handle = -1
	if is_instance_valid(ship) and ship.anchor_lowered and _raise_angle > 0.0:
		_drop_anchor(_raise_angle)

	player.end_attachment(null if cancelled else deck)

func get_prompt_position(_interactor: CharacterBody3D) -> Vector3:
	return _interaction_point.global_position

func get_hold_duration() -> float:
	return 0.0 if ship.anchor_lowered else LOWER_HOLD_TIME

func get_distance_squared(interactor: CharacterBody3D) -> float:
	if _drop_animation != null and _drop_animation.is_running():
		return INF

	var mount_frame := deck.get_physics_pose() * transform
	var local_player := mount_frame.affine_inverse() * interactor.global_position
	var offset := local_player - Vector3.UP * (_drum.position.y + _handle_mount.position.y)
	if absf(offset.y) > 1.25:
		return INF

	return offset.length_squared()

func get_status_rows() -> Array[StatusRow]:
	return [StatusRow.new("Anchor", _read_anchor_status)]

func get_active_prompt_rows() -> Array[PromptRow]:
	return [
		PromptRow.new("Push capstan", [&"move_forward"]),
		PromptRow.new("Pull capstan", [&"move_back"]),
		PromptRow.new("Release capstan", [INTERACT_ACTION]),
	]

func _find_mount_handle(interactor: CharacterBody3D) -> int:
	var nearest := -1
	var nearest_distance := INF
	for handle in range(HANDLE_COUNT):
		var offset := get_mount_transform(handle).origin - interactor.global_position
		var distance := offset.length_squared()
		if distance < nearest_distance and not interactor.test_move(
			interactor.global_transform, offset, null, interactor.safe_margin
		):
			nearest = handle
			nearest_distance = distance

	return nearest

func get_mount_transform(handle: int) -> Transform3D:
	var handle_rotation := Transform3D(Basis(Vector3.UP, handle * TAU / HANDLE_COUNT), Vector3.ZERO)
	return deck.get_physics_pose() * transform * _drum.transform * handle_rotation * _handle_mount.transform

## Return true when the anchor clears the water.
func _wind(delta: float) -> bool:
	_raise_angle = clamp(move_toward(_raise_angle, TAU, RAISE_SPEED * delta), 0, TAU)
	_drum.rotation.y = _raise_angle
	if _raise_angle < TAU:
		return false

	ship.anchor_lowered = false
	action_text = "to lower anchor"
	return true

func _drop_anchor(from_angle: float) -> void:
	_raise_angle = 0.0
	ship.anchor_lowered = true
	action_text = "to raise anchor"

	_drum.rotation.y = from_angle
	var duration := DROP_TIME * from_angle / TAU
	_drop_animation = create_tween().set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	_drop_animation.tween_property(_drum, "rotation:y", 0.0, duration).set_trans(Tween.TRANS_QUAD)

func _read_anchor_status() -> String:
	if not ship.anchor_lowered:
		return "Raised"
	if _raise_angle == 0.0:
		return "Lowered"

	return "%d%% raised" % floori(_raise_angle / TAU * 100.0)
