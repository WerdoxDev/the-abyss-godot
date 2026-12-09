@tool
class_name WaveZone
extends Node3D
## A circular wave-height multiplier. Add it as a direct child of WaveWater.

const MIN_BLEND_WIDTH := 0.1

## The radius at which wave strength starts blending back to the surrounding water.
@export_range(0.0, 200.0, 0.1, "or_greater", "suffix:m") var inner_radius := 20.0:
	set(value):
		inner_radius = maxf(value, 0.0)
		if Engine.is_editor_hint() and is_inside_tree():
			update_gizmos()
## The distance over which the zone fades out beyond the inner radius.
@export_range(MIN_BLEND_WIDTH, 200.0, 0.1, "or_greater", "suffix:m") var blend_width := 30.0:
	set(value):
		blend_width = maxf(value, MIN_BLEND_WIDTH)
		if Engine.is_editor_hint() and is_inside_tree():
			update_gizmos()
## Multiplier on wave height. A value of 1 has no effect.
@export_range(0.0, 3.0, 0.01, "or_greater") var strength := 1.0

var _start_strength := 1.0
var _target_strength := 1.0
var _transition_duration := 0.0
var _transition_elapsed := 0.0

func _enter_tree() -> void:
	if Engine.is_editor_hint():
		set_notify_transform(true)

func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSFORM_CHANGED and Engine.is_editor_hint():
		update_gizmos()

func get_outer_radius() -> float:
	return inner_radius + blend_width

## Ease to a new strength over the given number of seconds. Zero applies it immediately.
func set_strength(target: float, duration: float = 2.0) -> void:
	_start_strength = strength
	_target_strength = maxf(target, 0.0)
	_transition_duration = maxf(duration, 0.0)
	_transition_elapsed = 0.0
	if _transition_duration == 0.0:
		strength = _target_strength

func advance_strength(delta: float) -> void:
	if _transition_elapsed >= _transition_duration:
		return

	_transition_elapsed = minf(_transition_elapsed + delta, _transition_duration)
	var weight := smoothstep(0.0, 1.0, _transition_elapsed / _transition_duration)
	strength = lerpf(_start_strength, _target_strength, weight)
