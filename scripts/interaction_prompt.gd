extends Control

const InteractionTarget = preload("res://scripts/interaction_target.gd")
const PromptRow = preload("res://scripts/interaction_prompt_row.gd")

const KEYBOARD_ASSETS := "res://assets/ui/kenney_input-prompts_1.5/Keyboard & Mouse/Double/"
const KEY_TEXTURES := {
	KEY_A: preload(KEYBOARD_ASSETS + "keyboard_a.png"),
	KEY_D: preload(KEYBOARD_ASSETS + "keyboard_d.png"),
	KEY_E: preload(KEYBOARD_ASSETS + "keyboard_e.png"),
	KEY_S: preload(KEYBOARD_ASSETS + "keyboard_s.png"),
	KEY_W: preload(KEYBOARD_ASSETS + "keyboard_w.png"),
	KEY_SPACE: preload(KEYBOARD_ASSETS + "keyboard_space.png"),
}

const MARKER_RADIUS := 3.5
const MARKER_COLOR := Color(0.96, 0.95, 0.92)
const LINE_COLOR := Color(0.96, 0.95, 0.92, 0.8)

var _target: InteractionTarget
var _interactor: CharacterBody3D
var _marker_alphas: Dictionary[int, float] = {}
var _marker_position := Vector2.ZERO

var _active_target: InteractionTarget
var _nearby_label: Label
var _value_readers: Dictionary[Label, Callable] = {}

@onready var _panel: PanelContainer = $LabelAnchor/Panel
@onready var _rows: GridContainer = $LabelAnchor/Panel/Rows

func _ready() -> void:
	# Draw the endpoint over the panel background so the full circle stays visible.
	_panel.draw.connect(_draw_panel_endpoint)

func set_targets(
	interactor: CharacterBody3D, marker_alphas: Dictionary[int, float], target: InteractionTarget
) -> void:
	if _active_target != null:
		_clear_rows()

	_target = target
	_interactor = interactor
	_marker_alphas = marker_alphas
	_active_target = null
	if _marker_alphas.is_empty():
		hide()

func show_controls(target: InteractionTarget) -> void:
	_target = null
	_interactor = null
	_marker_alphas.clear()
	_active_target = target
	_nearby_label = null
	_clear_rows()

	var rows := target.get_active_prompt_rows()
	if rows.is_empty():
		hide()
		return

	var has_values := rows.any(func(row: PromptRow) -> bool: return row.read_value.is_valid())
	_rows.columns = 3 if has_values else 2
	for row in rows:
		_add_row(row)

	_update_values()
	_panel.show()
	show()
	queue_redraw()
	_panel.queue_redraw()

func _clear_rows() -> void:
	_value_readers.clear()
	for child in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()

func _add_row(row: PromptRow) -> Label:
	var keys := HBoxContainer.new()
	keys.add_theme_constant_override("separation", 0)
	keys.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rows.add_child(keys)
	for action in row.actions:
		var key := _make_key_hint(action)
		if key != null:
			keys.add_child(key)

	var label := Label.new()
	label.text = row.label
	_rows.add_child(label)

	if _rows.columns == 3:
		var value := Label.new()
		value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		value.custom_minimum_size.x = 48.0
		value.add_theme_color_override("font_color", Color(0.76, 0.88, 0.86))
		_rows.add_child(value)
		if row.read_value.is_valid():
			_value_readers[value] = row.read_value

	return label

func _make_key_hint(action: StringName) -> Control:
	for event in InputMap.action_get_events(action):
		var key := event as InputEventKey
		if key == null:
			continue

		var keycode := key.keycode if key.keycode != KEY_NONE else key.key_label
		if key.physical_keycode != KEY_NONE:
			keycode = key.physical_keycode
			if DisplayServer.get_name() != "headless":
				var mapped_keycode := DisplayServer.keyboard_get_keycode_from_physical(keycode)
				if mapped_keycode != KEY_NONE:
					keycode = mapped_keycode

		var key_name := OS.get_keycode_string(keycode)
		var texture := KEY_TEXTURES.get(keycode) as Texture2D
		if texture == null:
			var path := KEYBOARD_ASSETS + "keyboard_%s.png" % key_name.to_snake_case()
			if ResourceLoader.exists(path, "Texture2D"):
				texture = load(path) as Texture2D

		if texture == null:
			var fallback := Label.new()
			fallback.text = key_name
			return fallback

		var icon := TextureRect.new()
		icon.texture = texture
		icon.custom_minimum_size = Vector2(28.0, 28.0)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		return icon

	return null

func _update_values() -> void:
	for label in _value_readers:
		label.text = _value_readers[label].call()

func _process(_delta: float) -> void:
	if is_instance_valid(_active_target):
		_update_values()
		return

	var camera := get_viewport().get_camera_3d()
	if camera == null or not is_instance_valid(_interactor) or _marker_alphas.is_empty():
		hide()
		return

	var show_panel := false
	if is_instance_valid(_target):
		var marker_world_position := _target.get_prompt_position(_interactor)
		show_panel = camera.is_position_in_frustum(marker_world_position)
		if show_panel:
			_marker_position = camera.unproject_position(marker_world_position)
			if _nearby_label == null:
				_clear_rows()
				_rows.columns = 2
				_nearby_label = _add_row(PromptRow.new(_target.action_text, [InteractionTarget.INTERACT_ACTION]))

			_nearby_label.text = _target.action_text
			_panel.queue_redraw()

	_panel.visible = show_panel
	show()
	queue_redraw()

func _draw() -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null or not is_instance_valid(_interactor):
		return

	for target_id in _marker_alphas:
		var target := instance_from_id(target_id) as InteractionTarget
		if target == null or target == _target:
			continue

		var marker_world_position := target.get_prompt_position(_interactor)
		if camera.is_position_in_frustum(marker_world_position):
			_draw_marker(self, camera.unproject_position(marker_world_position), _marker_alphas[target_id])

	if _panel.visible:
		draw_line(_marker_position, _get_connector_end(), LINE_COLOR, 1.0, true)
		_draw_marker(self, _marker_position, 1.0)

func _draw_panel_endpoint() -> void:
	if is_instance_valid(_active_target):
		return

	var connector_end := _get_connector_end()
	if not connector_end.is_equal_approx(_marker_position):
		_draw_marker(_panel, connector_end - _panel.global_position, 1.0)

func _get_connector_end() -> Vector2:
	var panel_rect := _panel.get_global_rect()
	var center := panel_rect.get_center()
	var position_y := panel_rect.position.y if _marker_position.y < center.y else panel_rect.end.y
	return Vector2(center.x, position_y)

func _draw_marker(canvas: CanvasItem, center: Vector2, alpha: float) -> void:
	canvas.draw_circle(center, MARKER_RADIUS, Color(MARKER_COLOR, alpha), true, -1.0, true)
