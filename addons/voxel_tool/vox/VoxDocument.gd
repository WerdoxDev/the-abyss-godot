extends RefCounted
class_name VoxDocument

# 显式 preload 依赖: 避免 headless / 干净签出下依赖全局 class_name 注册
# (Godot 4.3 仅在编辑器扫描后才注册 class_name 全局, 无头运行不可见).
const VoxPalette = preload("res://addons/voxel_tool/vox/VoxPalette.gd")

# 解析后的完整 .vox 文档.

var version := 150
var models: Array = []      # Array of VoxModel
var palette: Array = []     # Array of Color (256); 空 -> 使用默认调色板
var scene: Array = []       # Array of VoxInstance
var materials: Dictionary = {}  # int -> VoxMaterial
var frame_count := 1


# 返回有效调色板 (无 RGBA 块时回退到 MagicaVoxel 默认调色板).
func get_palette() -> Array:
	if palette.is_empty():
		return VoxPalette.default_palette()
	return palette


func model_count() -> int:
	return models.size()
