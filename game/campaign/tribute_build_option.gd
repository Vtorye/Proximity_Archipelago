class_name TributeBuildOption
extends SceneBuildOption
## An authored royal vanity building. Its effects apply to commissioned copies.

@export_range(0.0, 1.0, 0.01) var countdown_pressure := 0.0
## Fractional reduction to the movement speed of the colony's ants.
@export_range(0.0, 0.99, 0.01) var ant_slowdown := 0.0
## Fractional reduction to satiety consumed per second while walking.
@export_range(0.0, 0.99, 0.01) var ant_walk_energy_saving := 0.0
@export_range(0.0, 300.0, 1.0, "or_greater", "suffix:s") var lost_time := 0.0
@export_range(0, 20, 1, "or_greater") var lost_crowns := 0
