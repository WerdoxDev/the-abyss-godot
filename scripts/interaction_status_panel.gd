extends PanelContainer

const InteractionTarget = preload("res://scripts/interaction_target.gd")

var _target_id := 0
var _value_readers: Dictionary[Label, Callable] = {}

@onready var _rows: GridContainer = $Rows

func set_target(target: InteractionTarget) -> void:
	var target_id := target.get_instance_id() if is_instance_valid(target) else 0
	if _target_id == target_id:
		return

	_target_id = target_id
	_value_readers.clear()
	for child in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()

	if _target_id != 0:
		for row in target.get_status_rows():
			var label := Label.new()
			label.text = row.label
			_rows.add_child(label)

			var value := Label.new()
			value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			value.custom_minimum_size.x = 48.0
			value.add_theme_color_override("font_color", Color(0.76, 0.88, 0.86))
			value.text = row.read_value.call()
			_rows.add_child(value)
			_value_readers[value] = row.read_value

	visible = not _value_readers.is_empty()

func _process(_delta: float) -> void:
	if not is_visible_in_tree():
		return

	if not is_instance_id_valid(_target_id):
		set_target(null)
		return

	for label in _value_readers:
		label.text = _value_readers[label].call()
