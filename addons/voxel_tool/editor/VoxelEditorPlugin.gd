@tool
extends EditorPlugin

# Voxel Tool 插件入口: 注册 .vox 导入插件, 并自动添加运行时单例 VoxelTool.

var _import_plugin
var _gltf_extension := preload("res://addons/voxel_tool/import/VoxelGltfExtension.gd").new()


func _enter_tree() -> void:
	_import_plugin = preload("res://addons/voxel_tool/import/VoxImportPlugin.gd").new()
	add_import_plugin(_import_plugin)
	GLTFDocument.register_gltf_document_extension(_gltf_extension)
	add_autoload_singleton("VoxelTool", "res://addons/voxel_tool/VoxelTool.gd")


func _exit_tree() -> void:
	GLTFDocument.unregister_gltf_document_extension(_gltf_extension)
	if _import_plugin != null:
		remove_import_plugin(_import_plugin)
		_import_plugin = null
	remove_autoload_singleton("VoxelTool")
