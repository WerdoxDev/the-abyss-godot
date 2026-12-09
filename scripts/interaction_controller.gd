extends Node

const InteractionPrompt = preload("res://scripts/interaction_prompt.gd")
const InteractionTarget = preload("res://scripts/interaction_target.gd")
const Player = preload("res://scripts/player.gd")

var _sight_ray := PhysicsRayQueryParameters3D.new()
var _hold_target: InteractionTarget
var _hold_elapsed := 0.0
var _active_target: InteractionTarget

@onready var _player: Player = get_parent()
@onready var _prompt: InteractionPrompt = $InteractionHUD/Prompt

func _exit_tree() -> void:
	_end_interaction(true)
	_hold_target = null
	_hold_elapsed = 0.0

## Advance the active interaction or look for a new one. Return true when walking input is available.
func update(delta: float, can_start: bool) -> bool:
	if _active_target != null:
		if not _active_target.update_interaction(_player, delta):
			_end_interaction()
		return false

	if can_start:
		_update_targets(delta)
	return _active_target == null

func _update_targets(delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		_hold_target = null
		_hold_elapsed = 0.0
		_prompt.set_targets(null, {}, null)
		return

	var space_state := _player.get_world_3d().direct_space_state
	_sight_ray.from = camera.get_camera_transform().origin
	# Use player collision geometry, which excludes the ship's solid buoyancy hull.
	_sight_ray.collision_mask = _player.collision_mask
	_sight_ray.exclude = [_player.get_rid()]
	_sight_ray.hit_from_inside = true

	var marker_alphas: Dictionary[int, float] = {}
	var nearest: InteractionTarget
	var nearest_distance_squared := INF

	for target: InteractionTarget in get_tree().get_nodes_in_group(InteractionTarget.GROUP):
		var prompt_position := target.get_prompt_position(_player)
		if not camera.is_position_in_frustum(prompt_position):
			continue

		var distance_squared := target.get_distance_squared(_player)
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

	var hold_duration := nearest.get_hold_duration() if nearest != null else 0.0
	var pressed := Input.is_action_just_pressed(InteractionTarget.INTERACT_ACTION)
	var activated := pressed and hold_duration == 0.0
	if pressed:
		_hold_target = nearest if hold_duration > 0.0 else null
		_hold_elapsed = 0.0

	if hold_duration > 0.0 and nearest == _hold_target and Input.is_action_pressed(InteractionTarget.INTERACT_ACTION):
		_hold_elapsed += delta
		activated = _hold_elapsed >= hold_duration
	else:
		_hold_target = null
		_hold_elapsed = 0.0

	var hold_progress := _hold_elapsed / hold_duration if hold_duration > 0.0 and not activated else 0.0
	_prompt.set_targets(_player, marker_alphas, nearest, hold_progress)

	if nearest != null and activated:
		_hold_target = null
		_hold_elapsed = 0.0
		_begin_interaction(nearest)

func _begin_interaction(target: InteractionTarget) -> void:
	if target.begin_interaction(_player):
		_active_target = target
		target.tree_exiting.connect(_on_active_target_exiting)
		_prompt.show_controls(target)

func _on_active_target_exiting() -> void:
	_end_interaction(true)

func _end_interaction(cancelled := false) -> void:
	if _active_target == null:
		return

	var target := _active_target
	_active_target = null
	target.tree_exiting.disconnect(_on_active_target_exiting)
	target.end_interaction(_player, cancelled)

	if _prompt.is_inside_tree():
		_prompt.set_targets(null, {}, null)
