extends RefCounted
class_name VoxMaterial

# 注意: headless 下全局 class_name 未注册, 故 from_dict() 用运行时 load() 构造自身,
# 返回类型用 RefCounted, 避免依赖未注册的 class_name (编辑器里 class_name 正常可用).

# MATL 块解析出的材质属性.

var type := "_diffuse"
var metalness := 0.0
var roughness := 1.0
var alpha := 1.0
var emissive := 0.0
var ior := 1.0
var flux := 0.0
var density := 0.0
var specular := 0.0
var glow := 0.0


# 从 MATL 的 DICT 字符串值构造. 仅当字段出现时才覆盖默认.
static func from_dict(dict: Dictionary) -> RefCounted:
	var script: Script = load("res://addons/voxel_tool/vox/VoxMaterial.gd")
	var m: RefCounted = script.new()
	m.type = dict.get("_type", "_diffuse")
	if dict.has("_metal"):
		m.metalness = dict["_metal"].to_float()
	if dict.has("_rough"):
		m.roughness = dict["_rough"].to_float()
	if dict.has("_alpha"):
		m.alpha = dict["_alpha"].to_float()
	if dict.has("_emit"):
		m.emissive = dict["_emit"].to_float()
	if dict.has("_ior"):
		m.ior = dict["_ior"].to_float()
	if dict.has("_flux"):
		m.flux = dict["_flux"].to_float()
	if dict.has("_d"):
		m.density = dict["_d"].to_float()
	if dict.has("_sp"):
		m.specular = dict["_sp"].to_float()
	if dict.has("_g"):
		m.glow = dict["_g"].to_float()
	return m
