@tool
extends Node3D

const SIDES := 6
const SEGMENTS := 10
const ANGLE_ROPE_COLOR := Color(0.47, 0.31, 0.18)
const LENGTH_ROPE_COLOR := Color(0.67, 0.50, 0.32)
const ANGLE_ROPE_RADIUS := 0.05
const LENGTH_ROPE_RADIUS := 0.055

class RopeMesh:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()

	func build() -> ArrayMesh:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_INDEX] = indices

		var result := ArrayMesh.new()
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		return result

@export var angle_control: Node3D
@export var length_control: Node3D
@export var main_yardarm: Marker3D
@export var fore_yardarm: Marker3D
@export var main_length_guide: Node3D
@export var fore_length_guide: Node3D

## Height and depth of the sail hem under each guide, ordered from furled to fully deployed.
@export var main_hem_positions: PackedVector2Array
@export var fore_hem_positions: PackedVector2Array
@export var rope_material: Material

var _lines: MeshInstance3D

func _ready() -> void:
	_lines = MeshInstance3D.new()
	_lines.material_override = rope_material
	add_child(_lines, false, Node.INTERNAL_MODE_BACK)
	update_lines(0)

func update_lines(length_step: int) -> void:
	if [angle_control, length_control, main_yardarm, fore_yardarm, main_length_guide, fore_length_guide].has(null):
		return
	if length_step >= mini(main_hem_positions.size(), fore_hem_positions.size()):
		return

	var ropes := RopeMesh.new()

	var angle_start := to_local(angle_control.global_position)
	var main_brace := to_local(main_yardarm.global_position)
	var fore_brace := to_local(fore_yardarm.global_position)
	_add_rope(ropes, angle_start, main_brace, Vector3.DOWN * 0.24, ANGLE_ROPE_RADIUS, ANGLE_ROPE_COLOR)
	_add_rope(ropes, main_brace, fore_brace, Vector3.DOWN * 0.32, ANGLE_ROPE_RADIUS, ANGLE_ROPE_COLOR)

	var length_start := to_local(length_control.global_position)
	var main_guide := to_local(main_length_guide.global_position)
	var fore_guide := to_local(fore_length_guide.global_position)
	_add_rope(ropes, length_start, main_guide, Vector3.DOWN * 0.32, LENGTH_ROPE_RADIUS, LENGTH_ROPE_COLOR)
	_add_rope(ropes, main_guide, fore_guide, Vector3.DOWN * 0.2, LENGTH_ROPE_RADIUS, LENGTH_ROPE_COLOR)
	_add_sail_drop(ropes, main_length_guide, main_hem_positions[length_step])
	_add_sail_drop(ropes, fore_length_guide, fore_hem_positions[length_step])
	_lines.mesh = ropes.build()

func _add_sail_drop(ropes: RopeMesh, guide: Node3D, hem: Vector2) -> void:
	var sail := guide.get_parent_node_3d() as MeshInstance3D
	var start := to_local(guide.global_position)
	var end := to_local(sail.to_global(Vector3(guide.position.x, hem.x, hem.y)))
	var aft := to_local(sail.to_global(guide.position + Vector3.BACK)) - start

	sail.set_instance_shader_parameter(&"rope_anchor", Vector2(guide.position.x, hem.x))
	_add_rope(ropes, start, end, aft * 0.8, LENGTH_ROPE_RADIUS, LENGTH_ROPE_COLOR)

func _add_rope(ropes: RopeMesh, start: Vector3, end: Vector3, sag: Vector3, radius: float, color: Color) -> void:
	var span := end - start
	var reference := Vector3.RIGHT if absf(span.normalized().dot(Vector3.UP)) > 0.9 else Vector3.UP
	var offset := ropes.vertices.size()

	for ring in range(SEGMENTS + 1):
		var t := float(ring) / SEGMENTS
		var center := start + span * t + sag * (4.0 * t * (1.0 - t))
		var tangent := span + sag * (4.0 * (1.0 - 2.0 * t))
		var right := tangent.cross(reference).normalized()
		var up := tangent.normalized().cross(right)
		for side in range(SIDES):
			var radial := Vector2.from_angle(TAU * side / SIDES)
			var normal := right * radial.x + up * radial.y
			ropes.vertices.append(center + normal * radius)
			ropes.normals.append(normal)
			ropes.colors.append(color)

	for ring in range(SEGMENTS):
		var first := offset + ring * SIDES
		for side in range(SIDES):
			var current := first + side
			var next := first + (side + 1) % SIDES
			ropes.indices.append(current)
			ropes.indices.append(current + SIDES)
			ropes.indices.append(next)
			ropes.indices.append(next)
			ropes.indices.append(current + SIDES)
			ropes.indices.append(next + SIDES)
