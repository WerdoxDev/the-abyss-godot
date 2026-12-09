@tool
class_name WaterFoam
extends Node
## Add as a child of a MeshInstance3D to create foam at its waterline.
## Use the mesh that meets the water, with local X running across its width.

const GROUP := &"water_foam"
const PROFILE_SIZE := Vector2i(64, 128)
const WaterMeshProfile = preload("res://scripts/water_mesh_profile.gd")

@export var enabled := true
## How far the foam spreads from the mesh across the water.
@export_range(0.05, 4.0, 0.05, "suffix:m") var width := 0.85
@export_range(0.0, 1.0, 0.01) var strength := 0.9

var _mesh: Mesh
var _profile: Image

func _enter_tree() -> void:
	if not Engine.is_editor_hint():
		add_to_group(GROUP)

func _get_configuration_warnings() -> PackedStringArray:
	if get_parent() is not MeshInstance3D:
		return PackedStringArray(["WaterFoam needs a MeshInstance3D parent."])
	return PackedStringArray()

func get_profile(mesh: Mesh) -> Image:
	if mesh != _mesh:
		_mesh = mesh
		_profile = WaterMeshProfile.bake(mesh, PROFILE_SIZE)
	return _profile
