class_name DemolitionRules
extends Resource
## Shared editor configuration. Delivery and work progress belong to the demolition site.

## Zero uses immediate player demolition. Positive values require courier work.
@export_range(0.0, 120.0, 0.1, "or_greater", "suffix:s") var work_seconds := 0.0
## Materials delivered to the site before the courier starts dismantling.
@export var costs: Array[ResourceAmount] = []


## Called once after combat has removed a completed building from the map.
func on_enemy_destruction(_world: World, _building: Building) -> void:
	pass
