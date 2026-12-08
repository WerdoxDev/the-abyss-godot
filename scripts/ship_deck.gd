extends StaticBody3D

var _footprints: Array[PackedVector2Array] = []
var _hull_bottom := INF

func _ready() -> void:
	# Keep separate outlines so narrow projections such as the bowsprit do not widen the bow.
	for child in get_children():
		var collider := child as CollisionShape3D
		if collider == null or collider.disabled or not collider.shape is ConcavePolygonShape3D:
			continue

		var mesh := collider.shape as ConcavePolygonShape3D	
		var points := PackedVector2Array()
		for vertex in mesh.get_faces():
			var point := collider.transform * vertex
			points.append(Vector2(point.x, point.z))
			_hull_bottom = minf(_hull_bottom, point.y)

		var footprint := Geometry2D.convex_hull(points)
		if footprint.size() >= 4:
			footprint.resize(footprint.size() - 1)
			_footprints.append(footprint)

## Use the collision body's pose for platform movement and interaction targets.
func get_physics_pose() -> Transform3D:
	return PhysicsServer3D.body_get_state(get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM)

## Keep the deck footprint valid above the hull so it also covers players mid-jump.
func contains_world_position(world_position: Vector3) -> bool:
	var local_position := get_physics_pose().affine_inverse() * world_position
	if local_position.y < _hull_bottom:
		return false

	var projected := Vector2(local_position.x, local_position.z)
	for footprint in _footprints:
		if Geometry2D.is_point_in_polygon(projected, footprint):
			return true

	return false
