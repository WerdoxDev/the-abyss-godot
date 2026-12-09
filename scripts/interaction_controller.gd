extends Node

const InteractionTarget = preload("res://scripts/interaction_target.gd")
const InteractionPrompt = preload("res://scripts/interaction_prompt.gd")

const INTERACT_ACTION := &"interact"

## Lets the player handle the selected target before the target's own action.
signal target_interacted(target: InteractionTarget)

@onready var _prompt: InteractionPrompt = $InteractionHUD/Prompt

func clear_prompt() -> void:
	_prompt.set_target(null)

func update(interactor: CharacterBody3D) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		clear_prompt()
		return

	var nearest: InteractionTarget
	var nearest_distance_squared := INF
	var nearest_in_reach := false

	for target: InteractionTarget in get_tree().get_nodes_in_group(InteractionTarget.GROUP):
		if not camera.is_position_in_frustum(target.get_prompt_position(interactor)):
			continue

		var distance_squared := target.get_distance_squared(interactor)
		var marker_reach := maxf(target.marker_reach, target.interact_reach)
		if distance_squared > marker_reach * marker_reach:
			continue

		# Prefer targets that can be used now, then pick the closest within that range.
		var in_reach := distance_squared <= target.interact_reach * target.interact_reach
		if nearest_in_reach and not in_reach:
			continue
		if nearest_in_reach == in_reach and distance_squared > nearest_distance_squared:
			continue

		nearest = target
		nearest_distance_squared = distance_squared
		nearest_in_reach = in_reach

	_prompt.set_target(nearest, sqrt(nearest_distance_squared), interactor)

	if nearest_in_reach and Input.is_action_just_pressed(INTERACT_ACTION):
		target_interacted.emit(nearest)
		if is_instance_valid(nearest):
			nearest.interacted.emit(interactor)
		if not is_instance_valid(nearest):
			clear_prompt()
