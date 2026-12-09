extends Node3D
## A one-shot action can connect to interacted. Ongoing controls override the interaction lifecycle.

signal interacted(interactor: CharacterBody3D)

const PromptRow = preload("res://scripts/interaction_prompt_row.gd")
const StatusRow = preload("res://scripts/interaction_status_row.gd")
const Player = preload("res://scripts/player.gd")

const GROUP := &"interaction_targets"
const INTERACT_ACTION := &"interact"

@export var action_text := "to interact"

@export_range(0.0, 20.0, 0.05, "or_greater") var interact_reach := 3.0
@export_range(0.0, 20.0, 0.05, "or_greater") var marker_reach := 5.0

func _ready() -> void:
	add_to_group(GROUP)

## Perform a one-shot action or return true to open an ongoing interaction.
func begin_interaction(player: Player) -> bool:
	interacted.emit(player)
	return false

## Return true while the interaction should continue.
func update_interaction(_player: Player, _delta: float) -> bool:
	return false

## Called once for each ongoing interaction, including when either node leaves the tree.
func end_interaction(_player: Player, _cancelled: bool) -> void:
	pass

func get_prompt_position(_interactor: CharacterBody3D) -> Vector3:
	return global_position

## A duration of zero activates the target on press.
func get_hold_duration() -> float:
	return 0.0

## Provide read-only status for the selected or operated target.
func get_status_rows() -> Array[StatusRow]:
	return []

## Provide rows to show while the player is operating this target.
func get_active_prompt_rows() -> Array[PromptRow]:
	return []

## Override for custom reach or clearance checks. Return INF for an unavailable target.
func get_distance_squared(interactor: CharacterBody3D) -> float:
	return interactor.global_position.distance_squared_to(global_position)
