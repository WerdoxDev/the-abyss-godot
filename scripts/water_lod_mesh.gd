extends RefCounted

static func build(cell_size: float, cells: int, ring_count: int) -> ArrayMesh:
	var vertices := PackedVector3Array()
	var indices := PackedInt32Array()
	var inner_edge: Dictionary[Vector2i, int] = {}
	var half := cells >> 1
	var hole_begin := cells >> 2
	var hole_end := cells - hole_begin
	var stride := cells + 1

	for level in range(ring_count + 1):
		var step := 1 << level
		var stitch := level < ring_count
		var outer_edge: Dictionary[Vector2i, int] = {}
		var grid := PackedInt32Array()
		grid.resize(stride * stride)

		for z in stride:
			for x in stride:
				var slot := z * stride + x
				var point := Vector2i(x - half, z - half) * step
				if level > 0 and x >= hole_begin and x <= hole_end and z >= hole_begin and z <= hole_end:
					if x == hole_begin or x == hole_end or z == hole_begin or z == hole_end:
						grid[slot] = inner_edge[point]
					continue

				# Every other fine edge vertex collapses into its neighbor. The coarse
				# ring reuses the surviving indices, so displacement cannot open a seam.
				var on_x_edge := z == 0 or z == cells
				var on_z_edge := x == 0 or x == cells
				if stitch and on_x_edge and x % 2 == 1:
					grid[slot] = grid[slot - 1]
					continue
				if stitch and on_z_edge and z % 2 == 1:
					grid[slot] = grid[slot - stride]
					continue

				grid[slot] = vertices.size()
				if stitch and (on_x_edge or on_z_edge):
					outer_edge[point] = vertices.size()
				vertices.append(Vector3(point.x * cell_size, 0.0, point.y * cell_size))

		for z in cells:
			for x in cells:
				if level > 0 and x >= hole_begin and x < hole_end and z >= hole_begin and z < hole_end:
					continue

				var slot := z * stride + x
				var top_left := grid[slot]
				var top_right := grid[slot + 1]
				var bottom_left := grid[slot + stride]
				var bottom_right := grid[slot + stride + 1]
				if stitch and x == cells - 1 and z == cells - 1:
					# Both edges collapse away from this corner. Flip its diagonal
					# so each triangle keeps a nonzero area.
					indices.append(top_left)
					indices.append(top_right)
					indices.append(bottom_right)
					indices.append(top_left)
					indices.append(bottom_right)
					indices.append(bottom_left)
					continue

				if top_left != top_right and top_left != bottom_left and top_right != bottom_left:
					indices.append(top_left)
					indices.append(top_right)
					indices.append(bottom_left)
				if top_right != bottom_right and top_right != bottom_left and bottom_right != bottom_left:
					indices.append(top_right)
					indices.append(bottom_right)
					indices.append(bottom_left)
		inner_edge = outer_edge

	var normals := PackedVector3Array()
	normals.resize(vertices.size())
	normals.fill(Vector3.UP)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices

	var result := ArrayMesh.new()
	result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return result
