extends Control

const InteractionTarget = preload("res://scripts/interaction_target.gd")

const MARKER_RADIUS := 3.5
const MARKER_COLOR := Color(0.96, 0.95, 0.92)
const MARKER_OUTLINE_COLOR := Color(0.10, 0.11, 0.11, 0.9)
const LINE_COLOR := Color(0.96, 0.95, 0.92, 0.8)

var _target: InteractionTarget
var _interactor: CharacterBody3D
var _marker_position := Vector2.ZERO
var _marker_alpha := 0.0

@onready var _panel: PanelContainer = $LabelAnchor/Panel
@onready var _action_label: Label = $LabelAnchor/Panel/ActionPrompt/ActionLabel

func _ready() -> void:
	# Draw the endpoint over the panel background so the full circle stays visible.
	_panel.draw.connect(_draw_panel_endpoint)

func set_target(target: InteractionTarget, distance: float = INF, interactor: CharacterBody3D = null) -> void:
	_target = target
	_interactor = interactor
	if target == null:
		hide()
		return

	_panel.visible = distance <= target.interact_reach
	if _panel.visible:
		_action_label.text = target.action_text
		_marker_alpha = 1.0
	else:
		_marker_alpha = clampf(inverse_lerp(target.marker_reach, target.interact_reach, distance), 0.0, 1.0)

func _process(_delta: float) -> void:
	if not is_instance_valid(_target) or not is_instance_valid(_interactor):
		hide()
		return

	var camera := get_viewport().get_camera_3d()
	var marker_world_position := _target.get_prompt_position(_interactor)
	if camera == null or not camera.is_position_in_frustum(marker_world_position):
		hide()
		return

	_marker_position = camera.unproject_position(marker_world_position)
	show()

	queue_redraw()
	if _panel.visible:
		_panel.queue_redraw()

func _draw() -> void:
	if _panel.visible:
		draw_line(_marker_position, _get_connector_end(), LINE_COLOR, 1.0, true)
	_draw_marker(self, _marker_position, _marker_alpha)

func _draw_panel_endpoint() -> void:
	var connector_end := _get_connector_end()
	if not connector_end.is_equal_approx(_marker_position):
		_draw_marker(_panel, connector_end - _panel.global_position, 1.0)

func _get_connector_end() -> Vector2:
	var panel_rect := _panel.get_global_rect()
	var position_y = panel_rect.position.y if _marker_position.y < panel_rect.position.y + (panel_rect.size.y/2) else panel_rect.position.y + panel_rect.size.y
	return Vector2(panel_rect.position.x + (panel_rect.size.x/2), position_y);
	#return _marker_position.clamp(panel_rect.position, panel_rect.end)

func _draw_marker(canvas: CanvasItem, center: Vector2, alpha: float) -> void:
	var outline := Color(MARKER_OUTLINE_COLOR, MARKER_OUTLINE_COLOR.a * alpha)
	#canvas.draw_circle(center, MARKER_RADIUS + 1.0, outline, true, -1.0, true)
	canvas.draw_circle(center, MARKER_RADIUS, Color(MARKER_COLOR, alpha), true, -1.0, true)
