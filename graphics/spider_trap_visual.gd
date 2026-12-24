extends Sprite2D

@export var trap: SpiderTrap

func _ready() -> void:
	if trap.director != null and texture != null:
		var size := Vector2.ONE * trap.director.world.route_service.cell_size()
		scale *= size / texture.get_size()
