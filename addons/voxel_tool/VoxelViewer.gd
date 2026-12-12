@tool
class_name VoxelViewer
extends Node3D

# 显式 preload 依赖 (理由同上).
const VoxDocument = preload("res://addons/voxel_tool/vox/VoxDocument.gd")
const VoxInstance = preload("res://addons/voxel_tool/vox/VoxInstance.gd")
const VoxModel = preload("res://addons/voxel_tool/vox/VoxModel.gd")
const VoxParser = preload("res://addons/voxel_tool/vox/VoxParser.gd")
const VoxelMeshBuilder = preload("res://addons/voxel_tool/mesh/VoxelMeshBuilder.gd")

# 运行时体素查看器: 给定一个 VoxDocument, 为每个可见实例创建 MeshInstance3D,
# 并支持播放 .vox 动画 (nTRN 关键帧). 几何处于 VOX 本地空间 (z-up),
# 本节点统一施加 -90°X 旋转把 z-up 转换为 Godot 的 y-up.

var _doc: VoxDocument = null
var _entries: Array = []   # [{mi: MeshInstance3D, inst: VoxInstance}]
var _frame := 0
var _playing := false
var _frame_rate := 12.0
var _time := 0.0


func set_document(doc: VoxDocument) -> void:
	_free_children()
	_doc = doc
	_rebuild()


func _free_children() -> void:
	for c in get_children():
		c.queue_free()
	_entries.clear()


func _rebuild() -> void:
	_free_children()
	# z-up -> y-up
	self.transform = Transform3D(Basis.from_euler(Vector3(-PI / 2, 0, 0)), Vector3.ZERO)
	if _doc == null:
		return
	var palette: Array = _doc.get_palette()
	for inst in _doc.scene:
		if inst.hidden:
			continue
		if inst.model_index < 0 or inst.model_index >= _doc.models.size():
			continue
		var mdl: VoxModel = _doc.models[inst.model_index]
		if mdl == null or mdl.voxels.is_empty():
			continue
		var mi := MeshInstance3D.new()
		mi.name = "Instance_%d" % inst.model_index
		var mat := StandardMaterial3D.new()
		mat.vertex_colors_enabled = true
		mat.vertex_color_use_as_albedo = true
		mat.roughness = 1.0
		mat.metallic = 0.0
		mi.mesh = VoxelMeshBuilder.build_mesh(mdl.voxels, palette)
		mi.material_override = mat
		add_child(mi)
		_apply_instance_transform(mi, inst, 0)
		_entries.append({"mi": mi, "inst": inst})
	_frame = 0
	_playing = false


func _apply_instance_transform(mi: MeshInstance3D, inst: VoxInstance, frame: int) -> void:
	var tr: Vector3i = inst.translation
	var rot: int = inst.rotation_index
	if inst.frames.size() > frame:
		tr = inst.frames[frame]["translation"]
		rot = inst.frames[frame]["rotation"]
	var basis := _basis_from_rotation(rot)
	mi.transform = Transform3D(basis, Vector3(tr.x, tr.y, tr.z))


static func _basis_from_rotation(rot: int) -> Basis:
	var m: Array = VoxParser._rotation_matrix(rot)
	# 行主序矩阵 M[row][col] -> Godot Basis (按列向量存储)
	var b := Basis()
	b.x = Vector3(m[0], m[3], m[6])
	b.y = Vector3(m[1], m[4], m[7])
	b.z = Vector3(m[2], m[5], m[8])
	return b


func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		return
	if not _playing or _doc == null:
		return
	if _doc.frame_count <= 1:
		return
	_time += delta
	var fd := 1.0 / _frame_rate
	while _time >= fd:
		_time -= fd
		_frame = (_frame + 1) % _doc.frame_count
	_apply_frame(_frame)


func _apply_frame(frame: int) -> void:
	for e in _entries:
		_apply_instance_transform(e.mi, e.inst, frame)


func play() -> void:
	if _doc == null or _doc.frame_count <= 1:
		return
	_playing = true
	_time = 0.0


func pause() -> void:
	_playing = false


func stop() -> void:
	_playing = false
	_frame = 0
	_apply_frame(0)


func set_frame(frame: int) -> void:
	if _doc == null:
		return
	_frame = clampi(frame, 0, _doc.frame_count - 1)
	_apply_frame(_frame)


func is_playing() -> bool:
	return _playing


func get_frame_count() -> int:
	return _doc.frame_count if _doc else 0


func set_frame_rate(fps: float) -> void:
	_frame_rate = max(0.0001, fps)
