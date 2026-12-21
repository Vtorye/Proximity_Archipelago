class_name CountdownDemolitionRules
extends DemolitionRules

## Time deducted from the active queen countdown when enemies destroy the building.
@export_range(0.0, 3600.0, 1.0, "or_greater", "suffix:s") var time_penalty := 0.0


func on_enemy_destruction(world: World, _building: Building) -> void:
	world.match_controller.reduce_time(time_penalty)
