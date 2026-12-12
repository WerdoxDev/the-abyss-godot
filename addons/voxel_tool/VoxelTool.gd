@tool
extends Node
class_name VoxelToolAPI

# 显式 preload 依赖 (理由同上). 注意: 本脚本作为自动加载单例 "VoxelTool" 注册,
# 但内部仍用 preload 引用兄弟类, 不依赖全局 class_name 注册.
const VoxDocument = preload("res://addons/voxel_tool/vox/VoxDocument.gd")
const VoxParser = preload("res://addons/voxel_tool/vox/VoxParser.gd")
const VoxWriter = preload("res://addons/voxel_tool/vox/VoxWriter.gd")
const VoxelMeshBuilder = preload("res://addons/voxel_tool/mesh/VoxelMeshBuilder.gd")
const VoxelViewer = preload("res://addons/voxel_tool/VoxelViewer.gd")
const VoxPalette = preload("res://addons/voxel_tool/vox/VoxPalette.gd")

# 便捷运行时 API (自动注册为全局单例 VoxelTool).
# 也可直接调用底层类: VoxParser / VoxWriter / VoxelMeshBuilder / VoxPalette.


static func parse_file(path: String) -> VoxDocument:
	return VoxParser.parse_file(path)


static func parse(data: PackedByteArray) -> VoxDocument:
	return VoxParser.parse(data)


static func write_file(path: String, doc: VoxDocument) -> bool:
	return VoxWriter.write_file(path, doc)


static func write(doc: VoxDocument) -> PackedByteArray:
	return VoxWriter.write(doc)


static func build_mesh(voxels: Array, palette: Array) -> ArrayMesh:
	return VoxelMeshBuilder.build_mesh(voxels, palette)


static func build_document_mesh(doc: VoxDocument, frame: int = 0) -> ArrayMesh:
	return VoxelMeshBuilder.build_document(doc, frame)


# 创建一个可显示的 VoxelViewer 节点 (支持动画播放).
static func create_viewer(doc: VoxDocument) -> Node:
	var viewer := VoxelViewer.new()
	viewer.set_document(doc)
	return viewer


static func default_palette() -> Array:
	return VoxPalette.default_palette()
