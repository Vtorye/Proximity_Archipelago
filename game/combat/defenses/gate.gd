class_name Gate
extends DefenseBuilding

signal open_changed

var _open := false

func is_open() -> bool:
	return _open

func set_open(value: bool) -> void:
	if _open != value:
		_open = value
		open_changed.emit()

func blocks_movement() -> bool:
	return not _open and super.blocks_movement()
