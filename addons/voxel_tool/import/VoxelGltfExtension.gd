@tool
extends GLTFDocumentExtension

const QUANTIZATION := "KHR_mesh_quantization"


func _import_preflight(state: GLTFState, extensions: PackedStringArray) -> Error:
	if QUANTIZATION in extensions and state.json.get("asset", {}).get("generator") == "export_vox.py":
		return OK
	return ERR_SKIP


func _get_supported_extensions() -> PackedStringArray:
	return [QUANTIZATION]


func _import_post_parse(state: GLTFState) -> Error:
	var mesh_definitions: Array = state.json["meshes"]
	var meshes := state.get_meshes()
	var baked_meshes: Dictionary[int, bool] = {}
	for index in meshes.size():
		var position_scale: float = mesh_definitions[index].get("extras", {}).get("voxel_position_scale", 0.0)
		if position_scale <= 0.0:
			continue

		# Save to File exports the mesh without its node transform. Bake the
		# glTF position scale into the import data before Godot saves it.
		var source := meshes[index].mesh
		var baked := ImporterMesh.new()
		baked.resource_name = source.resource_name
		for surface in source.get_surface_count():
			var arrays := source.get_surface_arrays(surface)
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			for vertex in vertices.size():
				vertices[vertex] *= position_scale
			arrays[Mesh.ARRAY_VERTEX] = vertices
			baked.add_surface(source.get_surface_primitive_type(surface), arrays, [], {},
					source.get_surface_material(surface), source.get_surface_name(surface),
					source.get_surface_format(surface))
		meshes[index].mesh = baked
		baked_meshes[index] = true

	for node in state.get_nodes():
		if baked_meshes.has(node.mesh):
			var xform := node.xform
			xform.basis = xform.basis.orthonormalized()
			node.xform = xform
	return OK
