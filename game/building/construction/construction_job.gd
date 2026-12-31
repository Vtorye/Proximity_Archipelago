class_name ConstructionJob
extends RefCounted
## One ant's exclusive material batch or assembly slot. No stock is duplicated.
var site: ConstructionSite
var source: StockDepot
## Unload here for the next carrier. Null on the final leg.
var handoff: Port
var materials: Array[ResourceAmount] = []
var picked_up := false
var assembly := false

func delivery_entries() -> Array[Vector2i]:
	return handoff.entry_cells() if handoff != null else site.entry_cells()

func live() -> bool:
	return is_instance_valid(site) and site.active
