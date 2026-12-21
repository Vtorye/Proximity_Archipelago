class_name TributeBuildOption
extends SceneBuildOption
## An authored royal vanity building. Its effects apply to commissioned copies.

@export_range(0.0, 1.0, 0.01) var countdown_pressure := 0.0
## Fractional reduction to the movement speed of the colony's ants.
@export_range(0.0, 0.99, 0.01) var ant_slowdown := 0.0
## Fractional reduction to satiety consumed per second while walking.
@export_range(0.0, 0.99, 0.01) var ant_walk_energy_saving := 0.0
@export_range(0.0, 300.0, 1.0, "or_greater", "suffix:s") var lost_time := 0.0
## Full treasury penalty on destruction. Missing any part of it ends the match.
@export_range(0, 20, 1, "or_greater") var lost_crowns := 0

func effect_labels(include_countdown := true) -> PackedStringArray:
	var labels := PackedStringArray()
	if include_countdown and countdown_pressure > 0.0:
		labels.append(tr("ui.campaign.detail.pressure") % String.num(countdown_pressure * 100.0, 1))
	if ant_slowdown > 0.0:
		labels.append(tr("ui.campaign.detail.ant_slowdown") % String.num(ant_slowdown * 100.0, 1))
	if ant_walk_energy_saving > 0.0:
		labels.append(tr("ui.campaign.detail.ant_walk_energy_saving") % String.num(ant_walk_energy_saving * 100.0, 1))
	return labels

func destruction_labels(include_countdown := true) -> PackedStringArray:
	var labels := PackedStringArray()
	if include_countdown and lost_time > 0.0:
		labels.append(tr("ui.building.destruction_time") % String.num(lost_time, 2))
	if lost_crowns > 0:
		labels.append(tr("ui.campaign.detail.lost_crowns") % lost_crowns)
	return labels
