extends "res://scripts/interaction_target.gd"

const Ship = preload("res://scripts/ship_buoyancy.gd")
const ShipDeck = preload("res://scripts/ship_deck.gd")

const ANGLE_SPEED_DEGREES := 45.0

enum Adjustment { ANGLE, LENGTH }

@export var adjustment := Adjustment.ANGLE

@onready var ship: Ship = get_parent().get_parent()
@onready var deck: ShipDeck = ship.get_node("WalkableCollision")

func begin_interaction(player: Player) -> bool:
	return player.is_grounded_on(deck)

func update_interaction(player: Player, delta: float) -> bool:
	if (
		player.platform != deck
		or get_distance_squared(player) > interact_reach ** 2
		or Input.is_action_just_pressed(INTERACT_ACTION)
	):
		return false

	if adjustment == Adjustment.ANGLE:
		var trim := Input.get_axis("move_right", "move_left")
		ship.adjust_sail_angle(trim * ANGLE_SPEED_DEGREES * delta)
	else:
		var furl := int(Input.is_action_just_pressed("move_forward"))
		var deploy := int(Input.is_action_just_pressed("move_back"))
		ship.step_sail_length(deploy - furl)
	return true

func get_status_rows() -> Array[StatusRow]:
	if adjustment == Adjustment.ANGLE:
		var read_angle := func() -> String:
			return "%d°" % roundi(ship.sail_angle_degrees)
		return [StatusRow.new("Sail angle", read_angle)]

	var read_length := func() -> String:
		return "%d%%" % ship.sail_length_percent
	return [StatusRow.new("Sail length", read_length)]

func get_active_prompt_rows() -> Array[PromptRow]:
	var release := PromptRow.new("Release winch", [INTERACT_ACTION])
	if adjustment == Adjustment.ANGLE:
		return [PromptRow.new("Adjust sail angle", [&"move_left", &"move_right"]), release]

	return [PromptRow.new("Adjust sail length", [&"move_forward", &"move_back"]), release]
