@tool
extends EditorImportPlugin

# MagicaVoxel .vox 导入插件: 把 .vox 作为 Mesh 导入 (默认烘焙全部可见实例为单个 greedy 网格).
# 多模型 / 变换 / 动画帧均被支持: 可通过 frame 选项选择动画某一帧的世界姿态.

const VoxParser = preload("res://addons/voxel_tool/vox/VoxParser.gd")
const VoxelMeshBuilder = preload("res://addons/voxel_tool/mesh/VoxelMeshBuilder.gd")


func _get_importer_name() -> String:
	return "voxel_tool.vox"


func _get_visible_name() -> String:
	return "MagicaVoxel VOX"


func _get_recognized_extensions() -> PackedStringArray:
	return PackedStringArray(["vox"])


func _get_save_extension() -> String:
	return "mesh"


func _get_resource_type() -> String:
	return "Mesh"


func _get_priority() -> float:
	return 1.0


func _get_import_order() -> int:
	return 0


func _get_import_options(path: String, preset_index: int) -> Array[Dictionary]:
	return [
		{
			"name": "frame",
			"default_value": 0,
			"property_hint": PROPERTY_HINT_RANGE,
			"hint_string": "0,1023,1",
			"usage": PROPERTY_USAGE_DEFAULT,
		},
	]


func _import(source_file: String, save_path: String, options: Dictionary, platform_variants: Array[String], gen_files: Array[String]) -> Error:
	var doc := VoxParser.parse_file(source_file)
	if doc == null:
		return ERR_PARSE_ERROR

	var frame: int = options.get("frame", 0)
	# 动画文件: 把 frame 夹到合法范围
	if frame >= doc.frame_count:
		frame = doc.frame_count - 1

	var mesh := VoxelMeshBuilder.build_document(doc, frame)
	var mat := StandardMaterial3D.new()
	mat.vertex_colors_enabled = true
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 1.0
	mat.metallic = 0.0
	mesh.surface_set_material(0, mat)

	var err := ResourceSaver.save(mesh, save_path + ".mesh")
	return err
