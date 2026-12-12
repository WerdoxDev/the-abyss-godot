extends RefCounted
class_name VoxelMeshBuilder

# 显式 preload 依赖 (理由同上).
const VoxDocument = preload("res://addons/voxel_tool/vox/VoxDocument.gd")
const VoxModel = preload("res://addons/voxel_tool/vox/VoxModel.gd")
const VoxParser = preload("res://addons/voxel_tool/vox/VoxParser.gd")

# 体素网格构造 (Godot 4 ArrayMesh, 顶点色 + 法线 + 索引).
#
# 原理: 每个体素是真实立方体, 只生成暴露在空气里的面 (邻接检查), 顶点色承载全部颜色.
# Greedy meshing: 共面、同色、相邻的暴露面合并为最大矩形, 大幅降低三角形数量
# (外表面积是 O(表面积) 而非 O(体素数)). 与上游 viewer/mesh.js 等价.
#
# 几何处于 **voxel 本地空间 (z-up)**; 整体 z-up -> y-up 的旋转由 VoxelViewer 统一施加.

const AXIS_U := [1, 2, 0]
const AXIS_V := [2, 0, 1]

# 6 个面的法线 + 四角 (局部单位立方体半偏移). 用 const 字面量 (Vector3/字典字面量
# 均为合法常量表达式), 因为 GDScript 不允许 static var 用函数调用初始化.
const _faces: Array = [
	{"n": Vector3(1, 0, 0), "c": [Vector3(0.5, -0.5, -0.5), Vector3(0.5, 0.5, -0.5), Vector3(0.5, 0.5, 0.5), Vector3(0.5, -0.5, 0.5)]},
	{"n": Vector3(-1, 0, 0), "c": [Vector3(-0.5, -0.5, 0.5), Vector3(-0.5, 0.5, 0.5), Vector3(-0.5, 0.5, -0.5), Vector3(-0.5, -0.5, -0.5)]},
	{"n": Vector3(0, 1, 0), "c": [Vector3(-0.5, 0.5, 0.5), Vector3(0.5, 0.5, 0.5), Vector3(0.5, 0.5, -0.5), Vector3(-0.5, 0.5, -0.5)]},
	{"n": Vector3(0, -1, 0), "c": [Vector3(-0.5, -0.5, -0.5), Vector3(0.5, -0.5, -0.5), Vector3(0.5, -0.5, 0.5), Vector3(-0.5, -0.5, 0.5)]},
	{"n": Vector3(0, 0, 1), "c": [Vector3(-0.5, -0.5, 0.5), Vector3(0.5, -0.5, 0.5), Vector3(0.5, 0.5, 0.5), Vector3(-0.5, 0.5, 0.5)]},
	{"n": Vector3(0, 0, -1), "c": [Vector3(-0.5, -0.5, -0.5), Vector3(0.5, -0.5, -0.5), Vector3(0.5, 0.5, -0.5), Vector3(-0.5, 0.5, -0.5)]},
]


# 把体素列表 (Vector4i) 构造成一个合并的 ArrayMesh (greedy, 顶点色).
static func build_mesh(voxels: Array, palette: Array) -> ArrayMesh:
	var res := _emit_greedy_quads(voxels, palette)
	var quads: Array = res.quads
	var minv: Vector3i = res.min
	var positions := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	for q in quads:
		_append_greedy_quad(q, minv, palette, positions, normals, colors, indices)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = positions
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


# 把一个 VoxDocument 的所有可见实例在指定帧烘焙成单个合并 Mesh.
static func build_document(doc: VoxDocument, frame: int = 0) -> ArrayMesh:
	var palette: Array = doc.get_palette()
	var all: Array = []
	for inst in doc.scene:
		if inst.hidden:
			continue
		if inst.model_index < 0 or inst.model_index >= doc.models.size():
			continue
		var mdl: VoxModel = doc.models[inst.model_index]
		if mdl == null or mdl.voxels.is_empty():
			continue
		var tr: Vector3i = inst.translation
		var rot: int = inst.rotation_index
		if inst.frames.size() > frame:
			tr = inst.frames[frame]["translation"]
			rot = inst.frames[frame]["rotation"]
		var R: Array = VoxParser._rotation_matrix(rot)
		for v in mdl.voxels:
			var vv: Vector4i = v
			var wx: int = R[0] * vv.x + R[1] * vv.y + R[2] * vv.z + tr.x
			var wy: int = R[3] * vv.x + R[4] * vv.y + R[5] * vv.z + tr.y
			var wz: int = R[6] * vv.x + R[7] * vv.y + R[8] * vv.z + tr.z
			all.append(Vector4i(wx, wy, wz, vv.w))
	return build_mesh(all, palette)


# ---------------------------------------------------------------- Greedy 实现

static func _emit_greedy_quads(voxels: Array, palette: Array) -> Dictionary:
	if voxels.is_empty():
		return {"quads": [], "min": Vector3i.ZERO}

	var x_min := 1000000
	var y_min := 1000000
	var z_min := 1000000
	var x_max := -1000000
	var y_max := -1000000
	var z_max := -1000000
	for v in voxels:
		var vv: Vector4i = v
		if vv.x < x_min:
			x_min = vv.x
		if vv.y < y_min:
			y_min = vv.y
		if vv.z < z_min:
			z_min = vv.z
		if vv.x > x_max:
			x_max = vv.x
		if vv.y > y_max:
			y_max = vv.y
		if vv.z > z_max:
			z_max = vv.z
	var dims := Vector3i(x_max - x_min + 1, y_max - y_min + 1, z_max - z_min + 1)

	var present: Dictionary = {}
	var color_of: Dictionary = {}
	for v in voxels:
		var vv: Vector4i = v
		var gx := vv.x - x_min
		var gy := vv.y - y_min
		var gz := vv.z - z_min
		var k := gx + gy * dims.x + gz * dims.x * dims.y
		present[k] = true
		var col := Color(0, 0, 0, 0)  # alpha 0 哨兵 (GDScript 值类型不可赋 null)
		if vv.w >= 0 and vv.w < palette.size():
			col = palette[vv.w]
		if col.a > 0.0:
			color_of[k] = vv.w

	var quads: Array = []
	for dim in 3:
		var u: int = AXIS_U[dim]
		var v_axis: int = AXIS_V[dim]
		var sizeU: int = dims[u]
		var sizeV: int = dims[v_axis]
		var sizeW: int = dims[dim]
		for sign in [1, -1]:
			var f := dim * 2 + (0 if sign > 0 else 1)
			for w in sizeW:
				var mask: Array = []
				for gi in sizeU * sizeV:
					mask.append(-1)
				for gu in sizeU:
					for gv in sizeV:
						var cx: Array[int] = [0, 0, 0]
						cx[dim] = w
						cx[u] = gu
						cx[v_axis] = gv
						var k := cx[0] + cx[1] * dims.x + cx[2] * dims.x * dims.y
						if not color_of.has(k):
							continue
						var i: int = color_of[k]
						var nx: Array[int] = [cx[0], cx[1], cx[2]]
						nx[dim] = w + sign
						var nk := nx[0] + nx[1] * dims.x + nx[2] * dims.x * dims.y
						if present.has(nk):
							continue
						mask[gu * sizeV + gv] = i
				var used: Array = []
				for gi in sizeU * sizeV:
					used.append(false)
				for gv in sizeV:
					for gu in sizeU:
						var idx := gu * sizeV + gv
						if mask[idx] < 0 or used[idx]:
							continue
						var color: int = mask[idx]
						var du := 1
						while gu + du < sizeU and mask[(gu + du) * sizeV + gv] == color and not used[(gu + du) * sizeV + gv]:
							du += 1
						var dv := 1
						while gv + dv < sizeV:
							var ok := true
							for ii in du:
								var ci := (gu + ii) * sizeV + (gv + dv)
								if mask[ci] != color or used[ci]:
									ok = false
									break
							if not ok:
								break
							dv += 1
						for j in dv:
							for ii in du:
								used[(gu + ii) * sizeV + (gv + j)] = true
						quads.append({"f": f, "w": w, "u": gu, "v": gv, "du": du, "dv": dv, "i": color})

	return {"quads": quads, "min": Vector3i(x_min, y_min, z_min)}


static func _append_greedy_quad(q: Dictionary, minv: Vector3i, palette: Array, positions: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, indices: PackedInt32Array) -> void:
	var f: int = q.f
	var dim: int = f / 2
	var u: int = AXIS_U[dim]
	var v_axis: int = AXIS_V[dim]
	var face: Dictionary = _faces[f]
	var n: Vector3 = face.n
	var col := Color(0, 0, 0, 0)  # alpha 0 哨兵 (GDScript 值类型不可赋 null)
	if q.i >= 0 and q.i < palette.size():
		col = palette[q.i]
	var ccol := Color(0.5, 0.5, 0.5, 1.0)
	if col.a > 0.0:
		ccol = col.srgb_to_linear()  # 把 sRGB 调色板转线性, 供顶点色正确显示

	for corner in face.c:
		var c: Vector3 = corner
		var gd := float(q.w + _axis(c, dim))
		var gu := float(q.u + (q.du if _axis(c, u) > 0.0 else 0) - 0.5)
		var gv := float(q.v + (q.dv if _axis(c, v_axis) > 0.0 else 0) - 0.5)
		var coords := Vector3(0, 0, 0)
		coords = _set_axis(coords, dim, gd)
		coords = _set_axis(coords, u, gu)
		coords = _set_axis(coords, v_axis, gv)
		positions.append(coords + Vector3(minv.x, minv.y, minv.z))
		normals.append(n)
		colors.append(ccol)

	var base := positions.size() / 3 - 4
	indices.append_array(PackedInt32Array([base, base + 1, base + 2, base, base + 2, base + 3]))


static func _axis(v: Vector3, a: int) -> float:
	if a == 0:
		return v.x
	elif a == 1:
		return v.y
	else:
		return v.z


static func _set_axis(v: Vector3, a: int, val: float) -> Vector3:
	if a == 0:
		v.x = val
	elif a == 1:
		v.y = val
	else:
		v.z = val
	return v
