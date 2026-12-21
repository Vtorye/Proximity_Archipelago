@tool
class_name ConstructionRequirement
extends Resource
## Counts completed construction across the listed equivalent options.

@export var options: Array[BuildOption] = []
@export_range(1, 100, 1, "or_greater") var count := 1

func is_met(prices: PriceService) -> bool:
	if prices == null:
		return false
	var completed := 0
	for option in options:
		if option == null:
			continue
		var event := GameEvents.Kind.TERRAIN_CHANGED if option is TileBuildOption else GameEvents.Kind.BUILDING_BUILT
		completed += prices.event_count(event, option.id)
	return completed >= count

func label(translate: Callable) -> String:
	var names := PackedStringArray()
	for option in options:
		if option != null:
			names.append(translate.call(option.get(&"display_name")))
	return String(translate.call("ui.campaign.unlock_build")) % [count, " / ".join(names)]
