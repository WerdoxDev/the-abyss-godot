extends RefCounted
## An action or adjustment displayed with its input bindings.

var label: String
var actions: Array[StringName]

func _init(row_label: String, row_actions: Array[StringName]) -> void:
	label = row_label
	actions = row_actions
