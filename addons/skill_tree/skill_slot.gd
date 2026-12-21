@tool
class_name SkillSlot
extends Control

## The ID links this scene position and its button to the definition.
@export var skill_id: StringName
## An authored button can be presented by the game instead of using a SkillIcon.
@export var button: Button
