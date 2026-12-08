class_name WaveWater
extends MeshInstance3D

const FFTWaveBand = preload("res://scripts/fft_wave_band.gd")

@export_range(0.0, 2.0, 0.01, "or_greater") var wave_height_scale := 1.0

var _elapsed := 0.0
var _surface_scale := 0.0
var _swell: FFTWaveBand
var _wind_waves: FFTWaveBand

var _mesh_corner := Vector2.ZERO
var _mesh_spacing := Vector2.ZERO

@onready var _material := material_override as ShaderMaterial

func _ready() -> void:
	_swell = FFTWaveBand.new(32, 128.0, 0.22, false, 1031)
	_wind_waves = FFTWaveBand.new(32, 36.0, 0.045, true, 4079)

	if _material != null:
		_material.set_shader_parameter("swell_map", _swell.texture)
		_material.set_shader_parameter("swell_uv", _swell.uv_scale)
		_material.set_shader_parameter("wind_wave_map", _wind_waves.texture)
		_material.set_shader_parameter("wind_wave_uv", _wind_waves.uv_scale)

	var plane := mesh as PlaneMesh
	if plane != null:
		var bounds := get_aabb()
		_mesh_corner = Vector2(bounds.position.x, bounds.position.z)
		_mesh_spacing = plane.size / Vector2(plane.subdivide_width + 1, plane.subdivide_depth + 1)

	_update_waves()

func _physics_process(delta: float) -> void:
	_elapsed += delta
	_update_waves()

func covers_position(world_position: Vector3) -> bool:
	var local_position := to_local(world_position)
	var bounds := get_aabb()
	var surface_bounds := Rect2(
		Vector2(bounds.position.x, bounds.position.z),
		Vector2(bounds.size.x, bounds.size.z)
	)
	return surface_bounds.has_point(Vector2(local_position.x, local_position.z))

## Returns world-space surface height and vertical water speed at a fixed XZ.
func sample_surface(world_xz: Vector2) -> Vector2:
	var surface := Vector2(global_position.y, 0.0)
	if _swell == null or _surface_scale == 0.0:
		return surface
	if _mesh_spacing.x == 0.0 or _mesh_spacing.y == 0.0:
		return surface + _sample_bands(world_xz) * _surface_scale

	# The GPU displaces the mesh vertices and interpolates over each triangle.
	# Sample its three corners so buoyancy and swimming see that same surface.
	var local := to_local(Vector3(world_xz.x, global_position.y, world_xz.y))
	var grid_position := (Vector2(local.x, local.z) - _mesh_corner) / _mesh_spacing
	var cell := grid_position.floor()
	var fraction := grid_position - cell
	var corner := _mesh_corner + cell * _mesh_spacing

	var sample_x := _sample_mesh_vertex(corner + Vector2(_mesh_spacing.x, 0.0))
	var sample_z := _sample_mesh_vertex(corner + Vector2(0.0, _mesh_spacing.y))
	if fraction.x + fraction.y <= 1.0:
		var first := _sample_mesh_vertex(corner)
		surface += (first + (sample_x - first) * fraction.x + (sample_z - first) * fraction.y) * _surface_scale
	else:
		var last := _sample_mesh_vertex(corner + _mesh_spacing)
		surface += (last + (sample_x - last) * (1.0 - fraction.y)
			+ (sample_z - last) * (1.0 - fraction.x)) * _surface_scale

	return surface

func _sample_mesh_vertex(local_xz: Vector2) -> Vector2:
	var world := to_global(Vector3(local_xz.x, 0.0, local_xz.y))
	return _sample_bands(Vector2(world.x, world.z))

func _sample_bands(world_xz: Vector2) -> Vector2:
	return _swell.sample(world_xz) + _wind_waves.sample(world_xz)

func _update_waves() -> void:
	_swell.update(_elapsed)
	_wind_waves.update(_elapsed)

	_surface_scale = wave_height_scale
	if _material != null:
		_material.set_shader_parameter("wave_height_scale", _surface_scale)
