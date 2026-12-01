class_name ProgressionUnlock
extends Resource

@export var id: StringName
## Optional translation key. Defaults to the construction option's name.
@export var title: String
@export var option: BuildOption
@export var cost: Array[ResourceAmount] = []
@export var prerequisite: ProgressionUnlock
@export var carries_to_next_island := true
## Hide and block this purchase in games without an island departure.
@export var requires_voyage := false
