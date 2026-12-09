extends MeshInstance3D

const InteractionTarget = preload("res://scripts/interaction_target.gd")

var _flicker_time := 0.0

@onready var _light: OmniLight3D = $FlameLight
@onready var _base_energy := _light.light_energy
@onready var _interaction_target: InteractionTarget = $InteractionTarget

func _ready() -> void:
	_flicker_time = randf_range(0.0, TAU)

func _process(delta: float) -> void:
	_flicker_time += delta
	var intensity := 1.0 + 0.065 * sin(_flicker_time * 7.3) + 0.035 * sin(_flicker_time * 13.7)

	_light.light_energy = _base_energy * intensity
	set_instance_shader_parameter(&"flame_intensity", intensity)

func _on_interacted(_interactor: CharacterBody3D) -> void:
	_light.visible = not _light.visible
	set_process(_light.visible)
	set_instance_shader_parameter(&"flame_intensity", 1.0 if _light.visible else 0.0)

	_interaction_target.action_text = "to extinguish" if _light.visible else "to light"
