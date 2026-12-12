extends RefCounted
class_name VoxInstance

# 场景图中的一个实例 (nSHP 经 nTRN 变换后摆到世界坐标).
# frames 为逐帧世界变换 [{translation: Vector3i, rotation: int}]; 静态文件为空.

var model_index := 0
var translation := Vector3i.ZERO
var rotation_index := 0
var hidden := false
var name := ""
var frames: Array = []  # Array of Dictionary; 仅当路径上有关键帧节点时非空


func has_animation() -> bool:
	return frames.size() > 1
