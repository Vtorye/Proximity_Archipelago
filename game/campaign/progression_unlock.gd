@tool
class_name ProgressionUnlock
extends Resource

@export var id: StringName
## Optional translation key. Defaults to the construction option's name.
@export var title: String
@export var option: BuildOption
@export var icon: Texture2D
## Optional construction option whose slot this upgrade takes.
@export var replaces: BuildOption
@export var cost: Array[ResourceAmount] = []
## Every listed upgrade must have been purchased first. Filter to this resource
## type in the Inspector without a self-typed export retaining its script.
@export_custom(PROPERTY_HINT_TYPE_STRING, "%d/%d:ProgressionUnlock" % [TYPE_OBJECT, PROPERTY_HINT_RESOURCE_TYPE])
var prerequisites: Array[Resource] = []
@export var carries_to_next_island := true
## Opens repeatable construction directly, with the option's current construction price.
@export var purchase_construction := false
## Hide and block this purchase in games without an island departure.
@export var requires_voyage := false
@export_group("Campaign Conditions")
@export_range(0, 3) var minimum_island := 0
@export var mystery := false
@export var required_construction: BuildOption
@export_range(1, 100, 1, "or_greater") var required_construction_count := 1
## All groups must be satisfied. Options within a group contribute to the same count.
@export var construction_requirements: Array[ConstructionRequirement] = []

## Reads upgrade resources authored before prerequisites became a list.
@export_storage var prerequisite: ProgressionUnlock

func display_title() -> String:
	if not title.is_empty():
		return title
	var option_title: String = option.get(&"display_name") if option != null else ""
	return str(id) if option_title.is_empty() else option_title

func required_upgrades() -> Array[ProgressionUnlock]:
	var required: Array[ProgressionUnlock] = []
	for resource in prerequisites:
		required.append(resource as ProgressionUnlock)
	if prerequisite != null and not prerequisites.has(prerequisite):
		required.append(prerequisite)
	return required

func requirement_labels(translate: Callable = Callable()) -> PackedStringArray:
	if not translate.is_valid():
		translate = tr
	var labels := PackedStringArray()
	for required in required_upgrades():
		if required != null:
			labels.append(translate.call(required.display_title()))
	if minimum_island > 0 and not mystery:
		labels.append(String(translate.call("ui.campaign.unlock_island")) % minimum_island)
	if required_construction != null:
		var title_text: String = translate.call(required_construction.get(&"display_name"))
		labels.append(String(translate.call("ui.campaign.unlock_build")) % [required_construction_count, title_text])
	for requirement in construction_requirements:
		if requirement != null:
			labels.append(requirement.label(translate))
	return labels
