class_name WaveWater
extends MeshInstance3D

const FFTWaveBand = preload("res://scripts/fft_wave_band.gd")
# The ship's stepped walls are built on a quarter-meter grid.
const HOLD_MASK_TEXELS_PER_METER := 4.0

@export_range(0.0, 2.0, 0.01, "or_greater") var wave_height_scale := 1.0
## Mesh whose port and starboard walls define the gap in the rendered water.
@export var hold_walls: MeshInstance3D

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

	set_process(false)
	if _material != null and is_instance_valid(hold_walls) and hold_walls.mesh != null:
		_bake_hold_mask()

func _process(_delta: float) -> void:
	if not is_instance_valid(hold_walls):
		_material.set_shader_parameter("hold_mask_enabled", false)
		set_process(false)
		return

	var world_to_hold := hold_walls.get_global_transform_interpolated().affine_inverse()
	_material.set_shader_parameter("world_to_hold", world_to_hold)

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

func _bake_hold_mask() -> void:
	var bounds := hold_walls.mesh.get_aabb()
	var corner := Vector2(bounds.position.y, bounds.position.z)
	var extent := Vector2(bounds.size.y, bounds.size.z)
	var size := Vector2i((extent * HOLD_MASK_TEXELS_PER_METER).ceil())
	if size.x == 0 or size.y == 0:
		return

	# Each YZ texel stores the port and starboard limits of the hold at that height and length.
	var profile := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGF)
	profile.fill(Color(bounds.end.x, bounds.position.x, 0.0))
	var scale := Vector2(size) / extent
	var faces := hold_walls.mesh.get_faces()
	for index in range(0, faces.size(), 3):
		var first := faces[index]
		var second := faces[index + 1]
		var third := faces[index + 2]
		var a := (Vector2(first.y, first.z) - corner) * scale
		var b := (Vector2(second.y, second.z) - corner) * scale
		var c := (Vector2(third.y, third.z) - corner) * scale
		var ab := b - a
		var ac := c - a
		var area := ab.cross(ac)
		if is_zero_approx(area):
			continue

		var begin := Vector2i(a.min(b).min(c).floor()).max(Vector2i.ZERO)
		var end := Vector2i(a.max(b).max(c).ceil()).min(size)
		for row in range(begin.y, end.y):
			for column in range(begin.x, end.x):
				var offset := Vector2(column + 0.5, row + 0.5) - a
				var u := offset.cross(ac) / area
				var v := ab.cross(offset) / area
				if u < -0.00001 or v < -0.00001 or u + v > 1.00001:
					continue

				var x := first.x + u * (second.x - first.x) + v * (third.x - first.x)
				var limits := profile.get_pixel(column, row)
				profile.set_pixel(column, row, Color(minf(limits.r, x), maxf(limits.g, x), 0.0))

	# Bridge openings such as portholes between wall samples at the same height.
	for column in size.x:
		var previous_row := -1
		for row in size.y:
			var limits := profile.get_pixel(column, row)
			if limits.r >= limits.g:
				continue

			if previous_row >= 0 and row > previous_row + 1:
				var previous_limits := profile.get_pixel(column, previous_row)
				for gap_row in range(previous_row + 1, row):
					var weight := float(gap_row - previous_row) / float(row - previous_row)
					profile.set_pixel(column, gap_row, previous_limits.lerp(limits, weight))
			previous_row = row

	_material.set_shader_parameter("hold_mask", ImageTexture.create_from_image(profile))
	_material.set_shader_parameter("hold_mask_bounds", Vector4(corner.x, corner.y, extent.x, extent.y))
	_material.set_shader_parameter("hold_mask_enabled", true)
	set_process(true)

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
