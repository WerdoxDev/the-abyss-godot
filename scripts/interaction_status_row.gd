extends RefCounted
## A read-only label and live value for an interaction target.

var label: String
var read_value: Callable

func _init(row_label: String, value_reader: Callable) -> void:
	label = row_label
	read_value = value_reader
