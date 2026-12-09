class_name WaveWater
extends MeshInstance3D

const FFTWaveBand = preload("res://scripts/fft_wave_band.gd")
const WaterLodMesh = preload("res://scripts/water_lod_mesh.gd")
const MAX_WAVE_ZONES := 16 # Match the uniform arrays in water.gdshader.
# The ship's stepped walls are built on a quarter-meter grid.
const HOLD_MASK_TEXELS_PER_METER := 4.0

@export_range(0.0, 2.0, 0.01, "or_greater") var wave_height_scale := 1.0
## Mesh whose port and starboard walls define the gap in the rendered water.
@export var hold_walls: MeshInstance3D

@export_group("Ocean LOD", "lod_")
## Use a camera-following patch and rings. Swimming can extend beyond the rendered patch.
@export var lod_enabled := false
## Spacing of the finest grid, also used to sample buoyancy and swimming.
@export_range(0.1, 4.0, 0.05, "or_greater", "suffix:m") var lod_near_cell_size := 0.75
## Near patch width in cells. Rounded to a multiple of four so the edges can stitch.
@export_range(16, 256, 4) var lod_cells_per_side := 128
## Every ring doubles the total width and the cell size.
@export_range(1, 8, 1) var lod_ring_count := 6

var _elapsed := 0.0
var _surface_scale := 0.0
var _zone_shapes := PackedVector4Array()
var _zone_strengths := PackedFloat32Array()
var _previous_surface_scale := 0.0
var _previous_zone_shapes := PackedVector4Array()
var _previous_zone_strengths := PackedFloat32Array()
var _scale_change_inverse_delta := 0.0
var _warned_about_zone_limit := false

var _swell: FFTWaveBand
var _wind_waves: FFTWaveBand

var _mesh_corner := Vector2.ZERO
var _mesh_spacing := Vector2.ZERO
var _lod_mesh: MeshInstance3D
var _lod_snap_step := 0.0
var _hold_mask_active := false

@onready var _material := material_override as ShaderMaterial

func _ready() -> void:
	_swell = FFTWaveBand.new(32, 128.0, 0.22, false, 1031)
	_wind_waves = FFTWaveBand.new(32, 36.0, 0.045, true, 4079)

	if _material != null:
		_material.set_shader_parameter("swell_map", _swell.texture)
		_material.set_shader_parameter("swell_uv", _swell.uv_scale)
		_material.set_shader_parameter("wind_wave_map", _wind_waves.texture)
		_material.set_shader_parameter("wind_wave_uv", _wind_waves.uv_scale)

	if lod_enabled:
		_setup_lod_mesh()
	else:
		var plane := mesh as PlaneMesh
		if plane != null:
			var bounds := get_aabb()
			_mesh_corner = Vector2(bounds.position.x, bounds.position.z)
			_mesh_spacing = plane.size / Vector2(plane.subdivide_width + 1, plane.subdivide_depth + 1)

	_update_waves()

	if _material != null and is_instance_valid(hold_walls) and hold_walls.mesh != null:
		_bake_hold_mask()
	set_process(_lod_mesh != null or _hold_mask_active)

func _process(_delta: float) -> void:
	if _lod_mesh != null:
		_update_lod_center()

	if not _hold_mask_active:
		return
	if not is_instance_valid(hold_walls):
		_material.set_shader_parameter("hold_mask_enabled", false)
		_hold_mask_active = false
		set_process(_lod_mesh != null)
		return

	var world_to_hold := hold_walls.get_global_transform_interpolated().affine_inverse()
	_material.set_shader_parameter("world_to_hold", world_to_hold)

func _physics_process(delta: float) -> void:
	_elapsed += delta
	_update_waves(delta)

func covers_position(world_position: Vector3) -> bool:
	if _lod_mesh != null:
		return true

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
	if _swell == null:
		return surface
	if _mesh_spacing.x == 0.0 or _mesh_spacing.y == 0.0:
		return surface + _sample_scaled_bands(world_xz)

	# Sample three corners to match the rendered triangles on the finest grid.
	# In LOD mode the grid origin stays fixed when the render patch moves.
	var local := to_local(Vector3(world_xz.x, global_position.y, world_xz.y))
	var grid_position := (Vector2(local.x, local.z) - _mesh_corner) / _mesh_spacing
	var cell := grid_position.floor()
	var fraction := grid_position - cell
	var corner := _mesh_corner + cell * _mesh_spacing

	var sample_x := _sample_mesh_vertex(corner + Vector2(_mesh_spacing.x, 0.0))
	var sample_z := _sample_mesh_vertex(corner + Vector2(0.0, _mesh_spacing.y))
	if fraction.x + fraction.y <= 1.0:
		var first := _sample_mesh_vertex(corner)
		surface += first + (sample_x - first) * fraction.x + (sample_z - first) * fraction.y
	else:
		var last := _sample_mesh_vertex(corner + _mesh_spacing)
		surface += last + (sample_x - last) * (1.0 - fraction.y) + (sample_z - last) * (1.0 - fraction.x)

	return surface

func _setup_lod_mesh() -> void:
	var cell_size := maxf(lod_near_cell_size, 0.1)
	var cells := clampi(roundi(lod_cells_per_side / 4.0) * 4, 16, 256)
	var ring_count := clampi(lod_ring_count, 1, 8)
	_mesh_spacing = Vector2.ONE * cell_size
	# Snapping to the first coarse grids keeps their vertex positions aligned in world space.
	_lod_snap_step = cell_size * (1 << mini(ring_count, 3))

	_lod_mesh = MeshInstance3D.new()
	_lod_mesh.name = "OceanLOD"
	_lod_mesh.mesh = WaterLodMesh.build(cell_size, cells, ring_count)
	_lod_mesh.material_override = material_override
	_lod_mesh.layers = layers
	_lod_mesh.extra_cull_margin = extra_cull_margin
	_lod_mesh.cast_shadow = cast_shadow
	# A camera-following mesh should receive indirect light without baking as static geometry.
	_lod_mesh.gi_mode = GeometryInstance3D.GI_MODE_DISABLED if gi_mode == GeometryInstance3D.GI_MODE_STATIC else gi_mode
	_lod_mesh.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(_lod_mesh, false, Node.INTERNAL_MODE_BACK)
	mesh = null

	var near_radius := cell_size * cells * 0.5
	var world_scale := maxf(global_basis.x.length(), global_basis.z.length())
	_lod_mesh.set_instance_shader_parameter("lod_near_radius", near_radius * world_scale)
	_update_lod_center()

func _update_lod_center() -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return

	var local := to_local(camera.get_camera_transform().origin)
	var center := Vector3(snappedf(local.x, _lod_snap_step), 0.0, snappedf(local.z, _lod_snap_step))
	if _lod_mesh.position != center:
		_lod_mesh.position = center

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
	_hold_mask_active = true

func _sample_mesh_vertex(local_xz: Vector2) -> Vector2:
	var world := to_global(Vector3(local_xz.x, 0.0, local_xz.y))
	return _sample_scaled_bands(Vector2(world.x, world.z))

func _sample_scaled_bands(world_xz: Vector2) -> Vector2:
	var waves := _swell.sample(world_xz) + _wind_waves.sample(world_xz)
	var scale := _wave_scale_at(world_xz, _surface_scale, _zone_shapes, _zone_strengths)
	var surface := waves * scale

	if _scale_change_inverse_delta > 0.0:
		# A change in scale also moves the surface vertically.
		var previous_scale := _wave_scale_at(world_xz, _previous_surface_scale,
			_previous_zone_shapes, _previous_zone_strengths)
		surface.y += waves.x * (scale - previous_scale) * _scale_change_inverse_delta
	return surface

func _wave_scale_at(world_xz: Vector2, base_scale: float, shapes: PackedVector4Array,
		strengths: PackedFloat32Array) -> float:
	var scale := base_scale
	for index in shapes.size():
		var shape := shapes[index]
		var center := Vector2(shape.x, shape.y)
		var distance_squared := world_xz.distance_squared_to(center)
		if distance_squared < shape.w * shape.w:
			var fade := smoothstep(shape.z, shape.w, sqrt(distance_squared))
			scale *= lerpf(strengths[index], 1.0, fade)
	return scale

func _update_waves(delta: float = 0.0) -> void:
	_update_wave_zones(delta)
	_swell.update(_elapsed)
	_wind_waves.update(_elapsed)

	if _material != null:
		_material.set_shader_parameter("wave_height_scale", _surface_scale)

func _update_wave_zones(delta: float) -> void:
	var shapes := PackedVector4Array()
	var strengths := PackedFloat32Array()
	var exceeds_limit := false
	for child in get_children():
		var zone := child as WaveZone
		if zone == null:
			continue

		zone.advance_strength(delta)
		if shapes.size() >= MAX_WAVE_ZONES:
			exceeds_limit = true
			continue

		var center := zone.global_position
		shapes.append(Vector4(center.x, center.z, zone.inner_radius, zone.get_outer_radius()))
		strengths.append(maxf(zone.strength, 0.0))

	if exceeds_limit and not _warned_about_zone_limit:
		push_warning("Water uses the first %d WaveZone children." % MAX_WAVE_ZONES)
	_warned_about_zone_limit = exceeds_limit

	var zones_changed := shapes != _zone_shapes or strengths != _zone_strengths
	_scale_change_inverse_delta = 0.0
	if delta > 0.0 and (zones_changed or wave_height_scale != _surface_scale):
		_previous_surface_scale = _surface_scale
		_previous_zone_shapes = _zone_shapes
		_previous_zone_strengths = _zone_strengths
		_scale_change_inverse_delta = 1.0 / delta

	_surface_scale = wave_height_scale
	if zones_changed:
		_zone_shapes = shapes
		_zone_strengths = strengths
		if _material != null:
			_material.set_shader_parameter("wave_zone_count", shapes.size())
			if not shapes.is_empty():
				_material.set_shader_parameter("wave_zone_shapes", shapes)
				_material.set_shader_parameter("wave_zone_strengths", strengths)
