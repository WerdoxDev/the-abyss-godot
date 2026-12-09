extends RefCounted
## An action or adjustment displayed with its input bindings and an optional live value.

var label: String
var actions: Array[StringName]
var read_value: Callable

func _init(row_label: String, row_actions: Array[StringName], value_reader := Callable()) -> void:
	label = row_label
	actions = row_actions
	read_value = value_reader
