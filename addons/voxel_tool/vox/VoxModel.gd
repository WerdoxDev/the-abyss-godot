extends RefCounted
class_name VoxModel

# 单个体素模型: 尺寸 + 体素列表.
# voxels 中每个元素为 Vector4i(x, y, z, color_index).

var size := Vector3i.ZERO
var voxels: Array = []  # Array of Vector4i


func add_voxel(x: int, y: int, z: int, color_index: int) -> void:
	voxels.append(Vector4i(x, y, z, color_index))


# 计算模型包围盒: {min: Vector3i, dims: Vector3i, count: int}
func bounds() -> Dictionary:
	if voxels.is_empty():
		return {"min": Vector3i.ZERO, "dims": Vector3i.ZERO, "count": 0}
	var x_min: int = 1000000
	var y_min: int = 1000000
	var z_min: int = 1000000
	var x_max: int = -1000000
	var y_max: int = -1000000
	var z_max: int = -1000000
	for v in voxels:
		if v.x < x_min:
			x_min = v.x
		if v.y < y_min:
			y_min = v.y
		if v.z < z_min:
			z_min = v.z
		if v.x > x_max:
			x_max = v.x
		if v.y > y_max:
			y_max = v.y
		if v.z > z_max:
			z_max = v.z
	return {
		"min": Vector3i(x_min, y_min, z_min),
		"dims": Vector3i(x_max - x_min + 1, y_max - y_min + 1, z_max - z_min + 1),
		"count": voxels.size(),
	}
