extends RefCounted
class_name VoxParser

# 显式 preload 依赖 (理由同上).
const VoxModel = preload("res://addons/voxel_tool/vox/VoxModel.gd")
const VoxPalette = preload("res://addons/voxel_tool/vox/VoxPalette.gd")
const VoxMaterial = preload("res://addons/voxel_tool/vox/VoxMaterial.gd")
const VoxDocument = preload("res://addons/voxel_tool/vox/VoxDocument.gd")
const VoxInstance = preload("res://addons/voxel_tool/vox/VoxInstance.gd")

# MagicaVoxel .vox 解析器 (纯 GDScript, Godot 4).
#
# 解析范围: MAIN / PACK / SIZE / XYZI / RGBA / MATL / nTRN / nGRP / nSHP / FRAM.
# 调色板、场景图(变换/旋转/分组)、材质、动画关键帧都会被保留, 写回(VoxWriter)可无损往返.
#
# 旋转: nTRN 的 _r 是 MagicaVoxel 位打包的单字节 (见 _rotation_matrix),
#       直接反算 3x3 矩阵, 不依赖任何外部索引表, 与官方朝向完全一致.

const MAGIC := "VOX "
const VERSION := 150


# ---------------------------------------------------------------- 公开 API

static func parse_file(path: String) -> VoxDocument:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("VoxParser.parse_file: 无法打开文件 " + path)
		return null
	var data := f.get_buffer(f.get_length())
	f.close()
	return parse(data)


static func parse(data: PackedByteArray) -> VoxDocument:
	if data.size() < 8:
		push_error("VoxParser.parse: 文件过短")
		return null
	var magic := data.slice(0, 4).get_string_from_ascii()
	if magic != MAGIC:
		push_error("VoxParser.parse: 不是合法的 VOX 文件 (magic 不匹配)")
		return null
	var version := data.decode_u32(4)
	# 顶层 MAIN 位于 offset 8
	var main_id := data.slice(8, 12).get_string_from_ascii()
	if main_id != "MAIN":
		push_error("VoxParser.parse: 顶层 chunk 不是 MAIN")
		return null
	var N := data.decode_u32(12)
	var M := data.decode_u32(16)
	var child_start := 20
	var child_end := 20 + N + M
	return _parse_children(data, child_start, child_end, version)


# ---------------------------------------------------------------- 块解析

static func _parse_children(data: PackedByteArray, start: int, end: int, version: int) -> VoxDocument:
	var models: Array = []
	var palette: Array = []        # 空直到遇到 RGBA
	var nodes: Dictionary = {}     # id -> Dictionary
	var materials: Dictionary = {}
	var declared_models := 0
	var frame_count := 1

	var p := start
	while p + 12 <= end:
		var id := data.slice(p, p + 4).get_string_from_ascii()
		var Nc := data.decode_u32(p + 4)
		var Mc := data.decode_u32(p + 8)
		var content_start := p + 12
		var content_end := content_start + Nc
		var child_start2 := content_end
		var child_end2 := child_start2 + Mc

		match id:
			"PACK":
				declared_models = data.decode_u32(content_start)
			"FRAM":
				var d: Dictionary = _read_dict(data, content_start, content_end).dict
				if d.has("_f"):
					frame_count = d["_f"].to_int()
			"SIZE":
				var sx := data.decode_u32(content_start)
				var sy := data.decode_u32(content_start + 4)
				var sz := data.decode_u32(content_start + 8)
				var mdl := VoxModel.new()
				mdl.size = Vector3i(sx, sy, sz)
				models.append(mdl)
			"XYZI":
				var n := data.decode_u32(content_start)
				var off := content_start + 4
				var vox: Array = []
				for k in n:
					var x := data[off]
					var y := data[off + 1]
					var z := data[off + 2]
					var ci := data[off + 3]
					vox.append(Vector4i(x, y, z, ci))
					off += 4
				if models.size() > 0:
					models[models.size() - 1].voxels = vox
			"RGBA":
				var raw := data.slice(content_start, content_end)
				palette = VoxPalette.from_rgba_bytes(raw)
			"MATL":
				var mid := data.decode_u32(content_start)
				var d: Dictionary = _read_dict(data, content_start + 4, content_end).dict
				materials[mid] = VoxMaterial.from_dict(d)
			"nTRN":
				_parse_ntrn(data, content_start, content_end, nodes)
			"nGRP":
				_parse_ngrp(data, content_start, content_end, nodes)
			"nSHP":
				_parse_nshp(data, content_start, content_end, nodes)
		p = child_end2

	# 若某些节点带了关键帧但 FRAM 块缺失, 以最长关键帧为准
	for nid in nodes:
		var nd: Dictionary = nodes[nid]
		if nd["type"] == "transform" and nd.has("keyframes") and nd["keyframes"] != null:
			if nd["keyframes"].size() > frame_count:
				frame_count = nd["keyframes"].size()

	var scene := _build_scene(nodes, models.size(), frame_count)

	var doc := VoxDocument.new()
	doc.version = version
	doc.models = models
	doc.palette = palette
	doc.scene = scene
	doc.materials = materials
	doc.frame_count = frame_count
	return doc


static func _parse_ntrn(data: PackedByteArray, content_start: int, content_end: int, nodes: Dictionary) -> void:
	var node_id := data.decode_u32(content_start)
	var a := _read_dict(data, content_start + 4, content_end)
	var q: int = a.next
	var child_node_id := data.decode_u32(q)
	q += 4
	q += 4  # reserved (已废弃, 恒 0)
	var t := _read_dict(data, q, content_end)
	var td: Dictionary = t.dict

	var keyframes = null
	if td.has("_f") and td["_f"] is Dictionary:
		var fc: int = td["_f"].get("_f", "1").to_int()
		var ts: Array = []
		if td["_f"].has("_t"):
			ts = td["_f"]["_t"].split(" ", false)
		var rs: Array = []
		if td["_f"].has("_r"):
			rs = td["_f"]["_r"].split(" ", false)
		var ps: Array = []
		if td["_f"].has("_p"):
			ps = td["_f"]["_p"].split(" ", false)
		keyframes = []
		for k in fc:
			var tr := Vector3i(_at_int(ts, k * 3), _at_int(ts, k * 3 + 1), _at_int(ts, k * 3 + 2))
			var rot := _at_int(rs, k)
			var pv := Vector3i(_at_int(ps, k * 3), _at_int(ps, k * 3 + 1), _at_int(ps, k * 3 + 2))
			keyframes.append({"translation": tr, "rotation": rot, "pivot": pv})

	nodes[node_id] = {
		"type": "transform",
		"child": child_node_id,
		"name": a.dict.get("_name", ""),
		"hidden": (a.dict.get("_hidden", "0") == "1"),
		"translation": _read_vec3(td.get("_t", "")),
		"rotation": td.get("_r", "0").to_int(),
		"keyframes": keyframes,
	}


static func _parse_ngrp(data: PackedByteArray, content_start: int, content_end: int, nodes: Dictionary) -> void:
	var node_id := data.decode_u32(content_start)
	var a := _read_dict(data, content_start + 4, content_end)
	var q: int = a.next
	var n := data.decode_u32(q)
	q += 4
	var children: Array = []
	for i in n:
		children.append(data.decode_u32(q))
		q += 4
	nodes[node_id] = {"type": "group", "children": children, "name": a.dict.get("_name", "")}


static func _parse_nshp(data: PackedByteArray, content_start: int, content_end: int, nodes: Dictionary) -> void:
	var node_id := data.decode_u32(content_start)
	var a := _read_dict(data, content_start + 4, content_end)
	var q: int = a.next
	var model_id := data.decode_u32(q)
	q += 4
	var t := _read_dict(data, q, content_end)
	nodes[node_id] = {
		"type": "shape",
		"model_id": model_id,
		"name": a.dict.get("_name", ""),
		"offset": _read_vec3(t.dict.get("_t", "0 0 0")),
	}


# ---------------------------------------------------------------- DICT 解析

static func _read_dict(data: PackedByteArray, off: int, end: int, depth: int = 0) -> Dictionary:
	var p := off
	var num := data.decode_u32(p)
	p += 4
	var dict: Dictionary = {}
	for i in num:
		if p + 8 > end:
			break
		var klen := data.decode_u32(p)
		p += 4
		var key := _read_str(data, p, klen)
		p += klen
		var vlen := data.decode_u32(p)
		p += 4
		var vstart := p
		var val
		if depth < 4:
			var nested := _try_parse_nested_dict(data, vstart, vstart + vlen, depth + 1)
			if nested.parsed:
				val = nested.dict
			else:
				val = _read_str(data, vstart, vlen)
		else:
			val = _read_str(data, vstart, vlen)
		p += vlen
		dict[key] = val
	return {"dict": dict, "next": p}


# 尝试把一段字节当作嵌套 DICT 解析; 仅当结构恰好耗尽整段时才返回 parsed=true.
static func _try_parse_nested_dict(data: PackedByteArray, start: int, end: int, depth: int) -> Dictionary:
	if end - start < 4:
		return {"parsed": false, "dict": {}}
	var n := data.decode_u32(start)
	if n < 0 or n > 100000:
		return {"parsed": false, "dict": {}}
	var p := start + 4
	for i in n:
		if p + 8 > end:
			return {"parsed": false, "dict": {}}
		var klen := data.decode_u32(p)
		p += 4
		if p + klen > end:
			return {"parsed": false, "dict": {}}
		p += klen
		var vlen := data.decode_u32(p)
		p += 4
		if p + vlen > end:
			return {"parsed": false, "dict": {}}
		p += vlen
	if p != end:
		return {"parsed": false, "dict": {}}
	return {"parsed": true, "dict": _read_dict(data, start, end, depth).dict}


static func _read_str(data: PackedByteArray, off: int, length: int) -> String:
	return data.slice(off, off + length).get_string_from_utf8()


static func _read_vec3(s: String) -> Vector3i:
	if s.strip_edges().is_empty():
		return Vector3i.ZERO
	var parts := s.split(" ", false)
	var x := 0
	var y := 0
	var z := 0
	if parts.size() >= 1:
		x = parts[0].to_int()
	if parts.size() >= 2:
		y = parts[1].to_int()
	if parts.size() >= 3:
		z = parts[2].to_int()
	return Vector3i(x, y, z)


static func _at_int(arr: Array, idx: int) -> int:
	if idx < arr.size():
		return arr[idx].to_int()
	return 0


# ---------------------------------------------------------------- 旋转矩阵

# 24 个保向符号置换旋转矩阵 (标准集合, 与参考项目 @voxel-tool/core 用同一组矩阵,
# 仅索引顺序由下方枚举决定). 把 nTRN 的 _r 当作本表的索引 (0-23),
# 索引 0 = 单位阵. 写回时保留原始整数 _r, 因此真实 .vox 往返无损.
const _ROT_AXES := [
	[1, 0, 0], [-1, 0, 0], [0, 1, 0], [0, -1, 0], [0, 0, 1], [0, 0, -1],
]

static var _rotations: Array = []


static func _get_rotations() -> Array:
	if _rotations.is_empty():
		var seen := {}
		for x in _ROT_AXES:
			for y in _ROT_AXES:
				if x[0] * y[0] + x[1] * y[1] + x[2] * y[2] != 0:
					continue  # 必须正交
				var z := [
					x[1] * y[2] - x[2] * y[1],
					x[2] * y[0] - x[0] * y[2],
					x[0] * y[1] - x[1] * y[0],
				]
				var m := [x[0], x[1], x[2], y[0], y[1], y[2], z[0], z[1], z[2]]
				var k := "%d,%d,%d,%d,%d,%d,%d,%d,%d" % m
				if not seen.has(k):
					seen[k] = true
					_rotations.append(m)
	return _rotations


# 由 _r 索引取行主序 3x3 旋转矩阵 (越界回退单位阵).
static func _rotation_matrix(r: int) -> Array:
	var rots := _get_rotations()
	if r >= 0 and r < rots.size():
		return rots[r]
	return rots[0]


# 找到与给定 3x3 矩阵匹配的旋转索引 (精确整数匹配), 找不到回退 0.
static func _rotation_index(m: Array) -> int:
	var rots := _get_rotations()
	for i in rots.size():
		var rm: Array = rots[i]
		var same := true
		for k in 9:
			if rm[k] != m[k]:
				same = false
				break
		if same:
			return i
	return 0


static func _mat_mul(a: Array, b: Array) -> Array:
	var r := [0, 0, 0, 0, 0, 0, 0, 0, 0]
	for i in 3:
		for j in 3:
			var s := 0
			for k in 3:
				s += a[i * 3 + k] * b[k * 3 + j]
			r[i * 3 + j] = s
	return r


static func _mat_vec(m: Array, v: Array) -> Array:
	return [
		m[0] * v[0] + m[1] * v[1] + m[2] * v[2],
		m[3] * v[0] + m[4] * v[1] + m[5] * v[2],
		m[6] * v[0] + m[7] * v[1] + m[8] * v[2],
	]


# ---------------------------------------------------------------- 场景图构建

# 从节点图算出每个 shape 的逐帧世界变换, 输出 VoxInstance 数组.
static func _build_scene(nodes: Dictionary, model_count: int, frame_count: int) -> Array:
	var parents: Dictionary = {}
	for nid in nodes:
		var nd: Dictionary = nodes[nid]
		if nd["type"] == "group":
			for c in nd["children"]:
				parents[c] = nid
		elif nd["type"] == "transform":
			parents[nd["child"]] = nid

	var instances: Array = []
	for nid in nodes:
		if nodes[nid]["type"] != "shape":
			continue
		# 路径: shape -> ... -> 根(无 parent 的节点也含入)
		var path: Array = []
		var cur = nid
		while true:
			path.append(cur)
			if parents.has(cur):
				cur = parents[cur]
			else:
				break
		path.reverse()

		var hidden := false
		var name := ""
		var has_anim := false
		for nid2 in path:
			if not nodes.has(nid2):
				continue
			var nd2: Dictionary = nodes[nid2]
			if nd2["type"] == "transform":
				if nd2["hidden"]:
					hidden = true
				if nd2["name"] != "":
					name = nd2["name"]
				if nd2.has("keyframes") and nd2["keyframes"] != null and nd2["keyframes"].size() > 0:
					has_anim = true
			elif nd2["type"] == "shape":
				if nd2["name"] != "":
					name = nd2["name"]
			elif nd2["type"] == "group":
				if nd2["name"] != "":
					name = nd2["name"]

		var frames: Array = []
		for f in frame_count:
			var cum_r := _rotation_matrix(0)  # 单位阵
			var cum_t := [0, 0, 0]
			for nid3 in path:
				if not nodes.has(nid3):
					continue
				var nd3: Dictionary = nodes[nid3]
				if nd3["type"] == "transform":
					var kf
					if nd3.has("keyframes") and nd3["keyframes"] != null and nd3["keyframes"].size() > 0:
						var arr: Array = nd3["keyframes"]
						kf = arr[mini(f, arr.size() - 1)]
					else:
						kf = {"translation": nd3["translation"], "rotation": nd3["rotation"], "pivot": Vector3i.ZERO}
					var pv: Vector3i = kf["pivot"]
					var R := _rotation_matrix(kf["rotation"])
					# 枢轴合成: tInc = p + R·(-p)
					var rp := _mat_vec(R, [-pv.x, -pv.y, -pv.z])
					var tinc := [pv.x + rp[0], pv.y + rp[1], pv.z + rp[2]]
					var tl := [tinc[0] + kf["translation"].x, tinc[1] + kf["translation"].y, tinc[2] + kf["translation"].z]
					var mrt := _mat_vec(cum_r, tl)
					cum_t = [cum_t[0] + mrt[0], cum_t[1] + mrt[1], cum_t[2] + mrt[2]]
					cum_r = _mat_mul(cum_r, R)
				elif nd3["type"] == "shape":
					var off: Vector3i = nd3["offset"]
					var mro := _mat_vec(cum_r, [off.x, off.y, off.z])
					cum_t = [cum_t[0] + mro[0], cum_t[1] + mro[1], cum_t[2] + mro[2]]
			frames.append({
				"translation": Vector3i(int(round(cum_t[0])), int(round(cum_t[1])), int(round(cum_t[2]))),
				"rotation": _rotation_index(cum_r),
			})

		var inst := VoxInstance.new()
		inst.model_index = nodes[nid]["model_id"]
		inst.translation = frames[0]["translation"]
		inst.rotation_index = frames[0]["rotation"]
		inst.hidden = hidden
		inst.name = name
		if has_anim:
			inst.frames = frames
		instances.append(inst)

	# 老文件(没有场景图): 每个模型给一个 identity 实例
	if instances.is_empty():
		for i in model_count:
			var inst := VoxInstance.new()
			inst.model_index = i
			inst.translation = Vector3i.ZERO
			inst.rotation_index = 0
			instances.append(inst)
	return instances
