class_name WaterWake
extends Marker3D
## Place this marker at a moving object's waterline, near the stern for a boat.

const GROUP := &"water_wake"

@export var enabled := true
## Half-width in meters when the trail first forms.
@export_range(0.1, 8.0, 0.05, "suffix:m") var width := 0.65
@export_range(0.0, 1.0, 0.05) var strength := 0.75
@export_range(0.5, 10.0, 0.25, "suffix:s") var lifetime := 3.0
## How far above or below the waves this marker may emit foam.
@export_range(0.1, 4.0, 0.05, "suffix:m") var contact_depth := 0.55

func _enter_tree() -> void:
	add_to_group(GROUP)
