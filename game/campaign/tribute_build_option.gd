class_name TributeBuildOption
extends SceneBuildOption
## An authored royal vanity building. Its penalties apply to commissioned copies.

@export_range(0.0, 1.0, 0.01) var countdown_pressure := 0.0
@export_range(0, 100, 1, "or_greater") var upkeep_food := 0
@export_range(0.0, 300.0, 1.0, "or_greater", "suffix:s") var lost_time := 0.0
@export_range(0, 20, 1, "or_greater") var lost_crowns := 0
