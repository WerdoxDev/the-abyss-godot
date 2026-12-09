class_name WaveWater
extends MeshInstance3D

const FFTWaveBand = preload("res://scripts/fft_wave_band.gd")
const WaterLodMesh = preload("res://scripts/water_lod_mesh.gd")
const WaterMeshProfile = preload("res://scripts/water_mesh_profile.gd")
const WaterWake = preload("res://scripts/water_wake.gd")
const MAX_WAVE_ZONES := 16 # Match the uniform arrays in water.gdshader.
const MAX_FOAM_SOURCES := 16 # Match the uniform arrays in water.gdshader.
const MAX_WAKE_SEGMENTS := 64 # Match the uniform arrays in water.gdshader.
const WAKE_SAMPLE_INTERVAL := 0.18
const CHOP_LENGTHS := Vector2(4.0, 1.4)
const FOAM_FADE_DISTANCE := 120.0
const FOAM_CULL_DISTANCE := 160.0
# The ship's stepped walls are built on a quarter-meter grid.
const HOLD_MASK_TEXELS_PER_METER := 4.0

@export_range(0.0, 2.0, 0.01, "or_greater") var wave_height_scale := 1.0
## Pulls the surface horizontally toward wave crests. Zero disables horizontal displacement.
@export_range(0.0, 2.0, 0.05) var choppiness := 1.25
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
var _wave_step := 0.0
var _wave_texture_index := 0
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
var _foam_profiles: Array[Image] = []
var _warned_about_foam_limit := false

var _last_wake_sample := -WAKE_SAMPLE_INTERVAL
var _wake_positions: Dictionary[int, Vector2] = {}
var _wake_paths := PackedVector4Array()
var _wake_styles := PackedVector4Array()

@onready var _material := material_override as ShaderMaterial

func _ready() -> void:
	_swell = FFTWaveBand.new(32, 128.0, 0.22, false, 1031)
	_wind_waves = FFTWaveBand.new(32, 36.0, 0.045, true, 4079)

	if _material != null:
		_material.set_shader_parameter("swell_map", _swell.textures[0])
		_material.set_shader_parameter("swell_alt_map", _swell.textures[1])
		_material.set_shader_parameter("swell_uv", _swell.uv_scale)
		_material.set_shader_parameter("wind_wave_map", _wind_waves.textures[0])
		_material.set_shader_parameter("wind_wave_alt_map", _wind_waves.textures[1])
		_material.set_shader_parameter("wind_wave_uv", _wind_waves.uv_scale)
		_material.set_shader_parameter("wave_slope_variances", Vector2(_swell.slope_variance, _wind_waves.slope_variance))
		_material.set_shader_parameter("wave_chop_lengths", CHOP_LENGTHS)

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
	set_process(_lod_mesh != null or _material != null)

func _process(_delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if _lod_mesh != null:
		_update_lod_center(camera)

	if _material == null:
		return

	# Blend the two latest physics samples. Each tick overwrites the older texture.
	var fraction := clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0) if _wave_step > 0.0 else 1.0
	var blend := fraction if _wave_texture_index == 1 else 1.0 - fraction
	_material.set_shader_parameter("wave_blend", blend)
	_material.set_shader_parameter("water_time", _elapsed - (1.0 - fraction) * _wave_step)
	_update_foam_sources(camera)

	if _hold_mask_active:
		if is_instance_valid(hold_walls):
			var world_to_hold := hold_walls.get_global_transform_interpolated().affine_inverse()
			_material.set_shader_parameter("world_to_hold", world_to_hold)
		else:
			_material.set_shader_parameter("hold_mask_enabled", false)
			_hold_mask_active = false

func _physics_process(delta: float) -> void:
	_elapsed += delta
	_wave_step = delta
	_wave_texture_index = 1 - _wave_texture_index
	_update_waves(delta)
	if _material != null and _elapsed - _last_wake_sample >= WAKE_SAMPLE_INTERVAL:
		_update_wakes()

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

	# Solve for the mesh coordinates that move to the requested point in world space.
	var base_xz := world_xz
	var sample := _sample_mesh(base_xz)
	for iteration in 3:
		var next_xz := world_xz - Vector2(sample.z, sample.w)
		if next_xz.distance_squared_to(base_xz) < 0.000001:
			break
		base_xz = next_xz
		sample = _sample_mesh(base_xz)
	return surface + Vector2(sample.x, sample.y)

func _sample_mesh(world_xz: Vector2) -> Vector4:
	if _mesh_spacing.x == 0.0 or _mesh_spacing.y == 0.0:
		return _sample_scaled_bands(world_xz)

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
		return first + (sample_x - first) * fraction.x + (sample_z - first) * fraction.y

	var last := _sample_mesh_vertex(corner + _mesh_spacing)
	return last + (sample_x - last) * (1.0 - fraction.y) + (sample_z - last) * (1.0 - fraction.x)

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
	_update_lod_center(get_viewport().get_camera_3d())

func _update_lod_center(camera: Camera3D) -> void:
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

	var profile := WaterMeshProfile.bake(hold_walls.mesh, size)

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

func _update_foam_sources(camera: Camera3D) -> void:
	var camera_position := camera.get_camera_transform().origin if camera != null else Vector3.ZERO
	var profiles: Array[Image] = []
	var transforms: Array[Projection] = []
	var profile_bounds := PackedVector4Array()
	var spans := PackedVector4Array()
	var styles := PackedVector2Array()
	var exceeds_limit := false
	for node in get_tree().get_nodes_in_group(WaterFoam.GROUP):
		var source := node as WaterFoam
		if source == null or not source.enabled or source.width <= 0.0 or source.strength <= 0.0:
			continue

		var instance := source.get_parent() as MeshInstance3D
		if instance == null or instance.mesh == null or not instance.is_visible_in_tree():
			continue
		if instance.get_world_3d() != get_world_3d():
			continue

		var bounds := instance.mesh.get_aabb()
		var world_transform := instance.get_global_transform_interpolated()
		if bounds.size.y <= 0.0 or bounds.size.z <= 0.0 or is_zero_approx(world_transform.basis.determinant()):
			continue

		var visibility := 1.0
		if camera != null:
			var world_bounds := world_transform * bounds
			var closest_point := camera_position.clamp(world_bounds.position, world_bounds.end)
			var distance := camera_position.distance_to(closest_point) - source.width
			visibility = 1.0 - smoothstep(FOAM_FADE_DISTANCE, FOAM_CULL_DISTANCE, distance)
			if visibility <= 0.0:
				continue

		if profiles.size() == MAX_FOAM_SOURCES:
			exceeds_limit = true
			break

		profiles.append(source.get_profile(instance.mesh))
		transforms.append(Projection(world_transform.affine_inverse()))
		profile_bounds.append(Vector4(bounds.position.y, bounds.position.z, bounds.size.y, bounds.size.z))
		spans.append(Vector4(bounds.position.x, bounds.end.x,
			world_transform.basis.x.length(), world_transform.basis.z.length()))
		styles.append(Vector2(source.width, source.strength * visibility))

	if exceeds_limit and not _warned_about_foam_limit:
		push_warning("Water uses at most %d WaterFoam nodes within range." % MAX_FOAM_SOURCES)
	_warned_about_foam_limit = exceeds_limit

	if profiles != _foam_profiles:
		if profiles.is_empty():
			_material.set_shader_parameter("foam_profiles", null)
		else:
			var texture := Texture2DArray.new()
			texture.create_from_images(profiles)
			_material.set_shader_parameter("foam_profiles", texture)
		_material.set_shader_parameter("foam_source_count", profiles.size())
		_foam_profiles = profiles

	if not profiles.is_empty():
		_material.set_shader_parameter("world_to_foam", transforms)
		_material.set_shader_parameter("foam_profile_bounds", profile_bounds)
		_material.set_shader_parameter("foam_spans", spans)
		_material.set_shader_parameter("foam_styles", styles)

func _update_wakes() -> void:
	var delta := _elapsed - _last_wake_sample
	_last_wake_sample = _elapsed
	var paths := PackedVector4Array()
	var styles := PackedVector4Array()
	for index in _wake_paths.size():
		var style := _wake_styles[index]
		if _elapsed - style.x < style.w:
			paths.append(_wake_paths[index])
			styles.append(style)

	var positions: Dictionary[int, Vector2] = {}
	for node in get_tree().get_nodes_in_group(WaterWake.GROUP):
		var source := node as WaterWake
		if source == null or not source.enabled or source.strength <= 0.0 or not source.is_visible_in_tree():
			continue
		if source.get_world_3d() != get_world_3d() or not covers_position(source.global_position):
			continue

		var world_position := source.global_position
		var position := Vector2(world_position.x, world_position.z)
		if absf(world_position.y - sample_surface(position).x) > source.contact_depth:
			continue

		var id := source.get_instance_id()
		positions[id] = position
		if not _wake_positions.has(id):
			continue

		var previous := _wake_positions[id]
		var distance := previous.distance_to(position)
		var strength := source.strength * smoothstep(0.25, 2.5, distance / delta)
		# Skip teleports so they don't leave a line across the water.
		if strength > 0.0 and distance < maxf(4.0, source.width * 3.0):
			paths.append(Vector4(previous.x, previous.y, position.x, position.y))
			styles.append(Vector4(_elapsed, source.width, strength, source.lifetime))

	_wake_positions = positions
	if paths.size() > MAX_WAKE_SEGMENTS:
		paths = paths.slice(-MAX_WAKE_SEGMENTS)
		styles = styles.slice(-MAX_WAKE_SEGMENTS)
	if paths != _wake_paths or styles != _wake_styles:
		_wake_paths = paths
		_wake_styles = styles
		_upload_wakes()

func _upload_wakes() -> void:
	_material.set_shader_parameter("wake_segment_count", _wake_paths.size())
	if _wake_paths.is_empty():
		return

	var min_corner := Vector2(INF, INF)
	var max_corner := Vector2(-INF, -INF)
	for index in _wake_paths.size():
		var path := _wake_paths[index]
		var start := Vector2(path.x, path.y)
		var end := Vector2(path.z, path.w)
		var padding := Vector2.ONE * (_wake_styles[index].y * 1.75)
		min_corner = min_corner.min(start.min(end) - padding)
		max_corner = max_corner.max(start.max(end) + padding)
	_material.set_shader_parameter("wake_bounds", Vector4(min_corner.x, min_corner.y, max_corner.x, max_corner.y))
	_material.set_shader_parameter("wake_paths", _wake_paths)
	_material.set_shader_parameter("wake_styles", _wake_styles)

func _sample_mesh_vertex(local_xz: Vector2) -> Vector4:
	var world := to_global(Vector3(local_xz.x, 0.0, local_xz.y))
	return _sample_scaled_bands(Vector2(world.x, world.z))

func _sample_scaled_bands(world_xz: Vector2) -> Vector4:
	var swell := _swell.sample(world_xz)
	var wind_waves := _wind_waves.sample(world_xz)
	var waves := swell + wind_waves
	var scale := _wave_scale_at(world_xz, _surface_scale, _zone_shapes, _zone_strengths)
	var surface := waves * scale

	if _scale_change_inverse_delta > 0.0:
		# A change in scale also moves the surface vertically.
		var previous_scale := _wave_scale_at(world_xz, _previous_surface_scale,
			_previous_zone_shapes, _previous_zone_strengths)
		surface.y += waves.x * (scale - previous_scale) * _scale_change_inverse_delta

	var offset := (Vector2(swell.z, swell.w) * CHOP_LENGTHS.x + Vector2(wind_waves.z, wind_waves.w) * CHOP_LENGTHS.y)
	offset *= choppiness * scale
	offset /= 1.0 + offset.length()
	return Vector4(surface.x, surface.y, offset.x, offset.y)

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
	_swell.update(_elapsed, _wave_texture_index)
	_wind_waves.update(_elapsed, _wave_texture_index)

	if _material != null:
		_material.set_shader_parameter("wave_height_scale", _surface_scale)
		_material.set_shader_parameter("wave_choppiness", choppiness)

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
