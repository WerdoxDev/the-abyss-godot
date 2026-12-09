extends Node3D
## Add as a child of an interactable object and connect interacted to its action.

signal interacted(interactor: CharacterBody3D)

const PromptRow = preload("res://scripts/interaction_prompt_row.gd")

const GROUP := &"interaction_targets"
const INTERACT_ACTION := &"interact"

@export var action_text := "to interact"

@export_range(0.0, 20.0, 0.05, "or_greater") var interact_reach := 1.85
@export_range(0.0, 20.0, 0.05, "or_greater") var marker_reach := 4.25

func _ready() -> void:
	add_to_group(GROUP)

func get_prompt_position(_interactor: CharacterBody3D) -> Vector3:
	return global_position

## Provide rows to show while the player is operating this target.
func get_active_prompt_rows() -> Array[PromptRow]:
	return []

## Override for custom reach or clearance checks. Return INF for an unavailable target.
func get_distance_squared(interactor: CharacterBody3D) -> float:
	return interactor.global_position.distance_squared_to(global_position)
