extends RefCounted
class_name VoxWriter

# 显式 preload 依赖 (理由同上).
const VoxDocument = preload("res://addons/voxel_tool/vox/VoxDocument.gd")
const VoxInstance = preload("res://addons/voxel_tool/vox/VoxInstance.gd")
const VoxMaterial = preload("res://addons/voxel_tool/vox/VoxMaterial.gd")

# MagicaVoxel .vox 写入器 (纯 GDScript, Godot 4).
#
# - write(doc):             VoxDocument -> .vox 二进制 (支持场景图/材质/动画无损往返)
# - write_file(path, doc):  直接写文件
#
# 块顺序: SIZE/XYZI (每个模型) -> RGBA -> MATL -> nGRP/nTRN/nSHP.

const MAGIC := "VOX "
const VERSION := 150


static func write_file(path: String, doc: VoxDocument) -> bool:
	var bytes := write(doc)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_error("VoxWriter.write_file: 无法写入 " + path)
		return false
	f.store_buffer(bytes)
	f.close()
	return true


static func write(doc: VoxDocument) -> PackedByteArray:
	var models: Array = doc.models
	var scene: Array = doc.scene
	if scene.is_empty():
		scene = []
		for i in models.size():
			var inst := VoxInstance.new()
			inst.model_index = i
			scene.append(inst)
	var materials: Dictionary = doc.materials
	var palette: Array = doc.get_palette()

	var frame_count := doc.frame_count
	if frame_count < 2:
		var fc := 1
		for inst in scene:
			if inst.frames.size() > fc:
				fc = inst.frames.size()
		frame_count = fc

	var children := PackedByteArray()
	for mdl in models:
		children += _size_chunk(mdl.size.x, mdl.size.y, mdl.size.z)
		children += _xyzi_chunk(mdl.voxels)
	children += _rgba_chunk(palette)
	for mid in materials.keys():
		children += _matl_chunk(int(mid), materials[mid])

	if frame_count > 1:
		children += _chunk("FRAM", _dict_to_bytes({"_f": str(frame_count)}))

	# 场景图: 根 nGRP(0) -> 每个实例一个 nTRN -> nSHP
	var N := scene.size()
	var trn_ids: Array = []
	var shp_ids: Array = []
	for j in N:
		trn_ids.append(1 + j)
		shp_ids.append(1 + N + j)
	children += _ngrp_chunk(0, trn_ids)
	for j in N:
		var inst: VoxInstance = scene[j]
		children += _ntrn_chunk(trn_ids[j], shp_ids[j], inst)
		children += _nshp_chunk(shp_ids[j], inst.model_index)

	var main := _chunk("MAIN", PackedByteArray(), children.size())
	var header := PackedByteArray()
	header.append_array(MAGIC.to_ascii_buffer())
	header.append_array(_u32(VERSION))
	return header + main + children


# ---------------------------------------------------------------- 块构造

static func _u32(v: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.append(v & 0xff)
	b.append((v >> 8) & 0xff)
	b.append((v >> 16) & 0xff)
	b.append((v >> 24) & 0xff)
	return b


static func _chunk(id: String, content: PackedByteArray, M: int = 0) -> PackedByteArray:
	var head := PackedByteArray()
	head.append_array(id.to_ascii_buffer())
	head.append_array(_u32(content.size()))
	head.append_array(_u32(M))
	return head + content


static func _size_chunk(sx: int, sy: int, sz: int) -> PackedByteArray:
	var c := PackedByteArray()
	c.append_array(_u32(sx))
	c.append_array(_u32(sy))
	c.append_array(_u32(sz))
	return _chunk("SIZE", c)


static func _xyzi_chunk(voxels: Array) -> PackedByteArray:
	var c := PackedByteArray()
	c.append_array(_u32(voxels.size()))
	for v in voxels:
		var vv: Vector4i = v
		c.append(vv.x)
		c.append(vv.y)
		c.append(vv.z)
		c.append(vv.w)
	return _chunk("XYZI", c)


static func _rgba_chunk(palette: Array) -> PackedByteArray:
	var c := PackedByteArray()
	c.resize(256 * 4)
	for i in 255:
		var col: Color = palette[i + 1]
		var o: int = i * 4
		c[o] = int(round(col.r * 255.0))
		c[o + 1] = int(round(col.g * 255.0))
		c[o + 2] = int(round(col.b * 255.0))
		c[o + 3] = int(round(col.a * 255.0))
	var col0: Color = palette[0]
	var o: int = 255 * 4
	c[o] = int(round(col0.r * 255.0))
	c[o + 1] = int(round(col0.g * 255.0))
	c[o + 2] = int(round(col0.b * 255.0))
	c[o + 3] = int(round(col0.a * 255.0))
	return _chunk("RGBA", c)


# DICT: int32 numItems; 每项 int32 keyLen + key(str) + int32 valLen + val.
# val 既可以是字符串, 也可以是嵌套 DICT (动画 _f 关键帧块).
static func _dict_to_bytes(dict: Dictionary) -> PackedByteArray:
	var parts := PackedByteArray()
	parts.append_array(_u32(dict.size()))
	for key in dict.keys():
		var val = dict[key]
		var kb: PackedByteArray = key.to_utf8_buffer()
		var vb: PackedByteArray
		if val is Dictionary:
			vb = _dict_to_bytes(val)
		else:
			vb = String(val).to_utf8_buffer()
		var kh := _u32(kb.size())
		var vh := _u32(vb.size())
		parts.append_array(kh)
		parts.append_array(kb)
		parts.append_array(vh)
		parts.append_array(vb)
	return parts


# 与 parse_material 对称: 只回写非默认字段, 保证往返无损.
static func _matl_chunk(id: int, mat: VoxMaterial) -> PackedByteArray:
	var dict: Dictionary = {}
	dict["_type"] = mat.type
	if mat.metalness != 0.0:
		dict["_metal"] = str(mat.metalness)
	if mat.roughness != 1.0:
		dict["_rough"] = str(mat.roughness)
	if mat.alpha != 1.0:
		dict["_alpha"] = str(mat.alpha)
	if mat.emissive != 0.0:
		dict["_emit"] = str(mat.emissive)
	if mat.ior != 0.0:
		dict["_ior"] = str(mat.ior)
	if mat.flux != 0.0:
		dict["_flux"] = str(mat.flux)
	if mat.density != 0.0:
		dict["_d"] = str(mat.density)
	if mat.specular != 0.0:
		dict["_sp"] = str(mat.specular)
	if mat.glow != 0.0:
		dict["_g"] = str(mat.glow)
	var c := PackedByteArray()
	c.append_array(_u32(id))
	return _chunk("MATL", c + _dict_to_bytes(dict))


static func _ntrn_chunk(node_id: int, child_id: int, inst: VoxInstance) -> PackedByteArray:
	var node_dict: Dictionary = {}
	if inst.name != "":
		node_dict["_name"] = inst.name
	if inst.hidden:
		node_dict["_hidden"] = "1"

	var trn_dict: Dictionary = {}
	trn_dict["_t"] = "%d %d %d" % [inst.translation.x, inst.translation.y, inst.translation.z]
	trn_dict["_r"] = str(inst.rotation_index)

	# 动画: frames 为逐帧世界变换; 用嵌套 _f 块写出 (枢轴全 0, 无损往返).
	if inst.frames.size() > 1:
		var fc := inst.frames.size()
		var ts := ""
		var rs := ""
		var ps := ""
		for k in fc:
			var fr: Dictionary = inst.frames[k]
			ts += "%d %d %d " % [fr["translation"].x, fr["translation"].y, fr["translation"].z]
			rs += str(fr["rotation"]) + " "
			ps += "0 0 0 "
		trn_dict["_f"] = {
			"_f": str(fc),
			"_t": ts.strip_edges(),
			"_r": rs.strip_edges(),
			"_p": ps.strip_edges(),
		}

	var c_id := _u32(node_id)
	var c_child := _u32(child_id)
	var reserved := _u32(0)
	return _chunk("nTRN", c_id + _dict_to_bytes(node_dict) + c_child + reserved + _dict_to_bytes(trn_dict))


static func _ngrp_chunk(node_id: int, children: Array) -> PackedByteArray:
	var c_id := _u32(node_id)
	var c_num := _u32(children.size())
	var c_children := PackedByteArray()
	for c in children:
		c_children.append_array(_u32(c))
	return _chunk("nGRP", c_id + _dict_to_bytes({}) + c_num + c_children)


static func _nshp_chunk(node_id: int, model_id: int) -> PackedByteArray:
	var c_id := _u32(node_id)
	var c_model := _u32(model_id)
	return _chunk("nSHP", c_id + _dict_to_bytes({}) + c_model + _dict_to_bytes({"_t": "0 0 0"}))
