class_name TaskStage
extends Resource
@export var tasks: Array[TaskSpec] = []
## Zero uses the deck defaults and requires every request.
@export_range(0, 24) var visible_orders := 0
@export_range(0, 100) var completed_to_advance := 0
## Production options granted on entering this tier in endless mode.
@export var endless_blueprints: Array[BuildOption] = []
@export_enum("Road", "Discount", "Speed") var upgrade := 0
@export var upgrade_factor := 0.9
