class_name ResourceType
extends Resource
## Shared definition only. Quantities belong to WorldInventory.

@export var id: StringName
@export var display_name: String
## Icon for stock, prices, and other interface readouts. World art belongs to the scene.
@export var icon: Texture2D
## Whether to include the resource in the colony-wide HUD summary.
@export var show_in_colony_summary := true
