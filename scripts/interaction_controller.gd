extends Node

const InteractionTarget = preload("res://scripts/interaction_target.gd")
const InteractionPrompt = preload("res://scripts/interaction_prompt.gd")

## Lets the player handle the selected target before the target's own action.
signal target_interacted(target: InteractionTarget)

var _sight_ray := PhysicsRayQueryParameters3D.new()

@onready var _prompt: InteractionPrompt = $InteractionHUD/Prompt

func clear_prompt() -> void:
	_prompt.set_targets(null, {}, null)

func show_controls(target: InteractionTarget) -> void:
	_prompt.show_controls(target)

func update(interactor: CharacterBody3D) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		clear_prompt()
		return

	var space_state := interactor.get_world_3d().direct_space_state
	_sight_ray.from = camera.get_camera_transform().origin
	# Use player collision geometry, which excludes the ship's solid buoyancy hull.
	_sight_ray.collision_mask = interactor.collision_mask
	_sight_ray.exclude = [interactor.get_rid()]
	_sight_ray.hit_from_inside = true

	var marker_alphas: Dictionary[int, float] = {}
	var nearest: InteractionTarget
	var nearest_distance_squared := INF

	for target: InteractionTarget in get_tree().get_nodes_in_group(InteractionTarget.GROUP):
		var prompt_position := target.get_prompt_position(interactor)
		if not camera.is_position_in_frustum(prompt_position):
			continue

		var distance_squared := target.get_distance_squared(interactor)
		var marker_reach := maxf(target.marker_reach, target.interact_reach)
		if distance_squared > marker_reach * marker_reach:
			continue

		_sight_ray.to = prompt_position
		if not space_state.intersect_ray(_sight_ray).is_empty():
			continue

		var in_reach := distance_squared <= target.interact_reach * target.interact_reach
		if in_reach:
			marker_alphas[target.get_instance_id()] = 1.0
			if distance_squared <= nearest_distance_squared:
				nearest = target
				nearest_distance_squared = distance_squared
		else:
			var distance := sqrt(distance_squared)
			marker_alphas[target.get_instance_id()] = clampf(
				inverse_lerp(marker_reach, target.interact_reach, distance), 0.0, 1.0
			)

	_prompt.set_targets(interactor, marker_alphas, nearest)

	if nearest != null and Input.is_action_just_pressed(InteractionTarget.INTERACT_ACTION):
		target_interacted.emit(nearest)
		if is_instance_valid(nearest):
			nearest.interacted.emit(interactor)
