@tool
extends EditorNode3DGizmoPlugin

enum Handle { INNER_RADIUS, BLEND_WIDTH }

const CIRCLE_SEGMENTS := 96
const SURFACE_OFFSET := 0.05

var _undo_redo: EditorUndoRedoManager

func _init(undo_redo: EditorUndoRedoManager) -> void:
	_undo_redo = undo_redo
	create_material("inner", Color(0.25, 0.88, 0.95), false, true)
	create_material("outer", Color(1.0, 0.72, 0.28), false, true)
	create_handle_material("handles")

func _get_gizmo_name() -> String:
	return "Wave Zone"

func _has_gizmo(node: Node3D) -> bool:
	return node is WaveZone

func _redraw(gizmo: EditorNode3DGizmo) -> void:
	gizmo.clear()
	var zone := gizmo.get_node_3d() as WaveZone
	var center := _surface_center(zone)
	# Runtime radii are world-space distances, even on rotated or scaled nodes.
	var world_to_zone := zone.global_transform.affine_inverse()
	var pick_segments := PackedVector3Array()
	if zone.inner_radius > 0.0:
		var inner := _ring(center, zone.inner_radius, world_to_zone, false)
		gizmo.add_lines(inner, get_material("inner", gizmo))
		pick_segments.append_array(inner)

	var outer := _ring(center, zone.get_outer_radius(), world_to_zone, true)
	gizmo.add_lines(outer, get_material("outer", gizmo))
	pick_segments.append_array(outer)
	gizmo.add_collision_segments(pick_segments)

	var handles := PackedVector3Array([
		world_to_zone * (center + Vector3.RIGHT * zone.inner_radius),
		world_to_zone * (center + Vector3.BACK * zone.get_outer_radius()),
	])
	var handle_ids := PackedInt32Array([Handle.INNER_RADIUS, Handle.BLEND_WIDTH])
	gizmo.add_handles(handles, get_material("handles"), handle_ids)

func _get_handle_name(_gizmo: EditorNode3DGizmo, handle_id: int, _secondary: bool) -> String:
	return "Inner Radius" if handle_id == Handle.INNER_RADIUS else "Blend Width"

func _get_handle_value(gizmo: EditorNode3DGizmo, handle_id: int, _secondary: bool) -> Variant:
	return gizmo.get_node_3d().get(_handle_property(handle_id))

func _set_handle(gizmo: EditorNode3DGizmo, handle_id: int, _secondary: bool, camera: Camera3D,
		screen_pos: Vector2) -> void:
	var zone := gizmo.get_node_3d() as WaveZone
	var center := _surface_center(zone)
	var axis := Vector3.RIGHT if handle_id == Handle.INNER_RADIUS else Vector3.BACK
	var ray_direction := camera.project_ray_normal(screen_pos)
	# Use a plane through the handle's axis so dragging also works from the side.
	var normal := ray_direction.slide(axis)
	if normal.is_zero_approx():
		return

	var hit: Variant = Plane(normal.normalized(), center).intersects_ray(
		camera.project_ray_origin(screen_pos), ray_direction)
	if hit == null:
		return

	var offset: Vector3 = hit - center
	var radius := offset.dot(axis)
	if handle_id == Handle.INNER_RADIUS:
		zone.inner_radius = snappedf(radius, 0.1)
	else:
		zone.blend_width = snappedf(radius - zone.inner_radius, 0.1)

func _commit_handle(gizmo: EditorNode3DGizmo, handle_id: int, secondary: bool, restore: Variant,
		cancel: bool) -> void:
	var zone := gizmo.get_node_3d()
	var property := _handle_property(handle_id)
	if cancel:
		zone.set(property, restore)
		return

	var value: float = zone.get(property)
	if is_equal_approx(value, restore):
		return

	_undo_redo.create_action("Change Wave Zone " + _get_handle_name(gizmo, handle_id, secondary))
	_undo_redo.add_do_property(zone, property, value)
	_undo_redo.add_undo_property(zone, property, restore)
	_undo_redo.commit_action(false)

func _handle_property(handle_id: int) -> StringName:
	return &"inner_radius" if handle_id == Handle.INNER_RADIUS else &"blend_width"

func _surface_center(zone: WaveZone) -> Vector3:
	var center := zone.global_position
	var water := zone.get_parent() as WaveWater
	if water != null:
		center.y = water.global_position.y
	return center + Vector3.UP * SURFACE_OFFSET

func _ring(center: Vector3, radius: float, world_to_zone: Transform3D, dashed: bool) -> PackedVector3Array:
	var lines := PackedVector3Array()
	var angle_step := TAU / CIRCLE_SEGMENTS
	for index in range(0, CIRCLE_SEGMENTS, 2 if dashed else 1):
		var start := index * angle_step
		var end := start + angle_step
		lines.append(world_to_zone * (center + Vector3(cos(start), 0.0, sin(start)) * radius))
		lines.append(world_to_zone * (center + Vector3(cos(end), 0.0, sin(end)) * radius))
	return lines
