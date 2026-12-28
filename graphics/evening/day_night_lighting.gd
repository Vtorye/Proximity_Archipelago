extends Node2D
## Applies a world's day cycle to its map, particles, and entity lights.

const AirborneParticles := preload("res://graphics/evening/airborne_particles.gd")
const NightLanterns := preload("res://graphics/evening/night_lanterns.gd")
const EveningGrade := preload("res://graphics/evening/evening_grade.gd")

@onready var _atmosphere: AirborneParticles = $EveningAtmosphere
@onready var _lanterns: NightLanterns = $NightLanterns
@onready var _grade: EveningGrade = $GradeLayer/ColorGrade
@onready var _building_artwork: Node2D = $GradeLayer/BuildingArtwork

func configure(world: World) -> void:
	_atmosphere.configure(world.map_bounds())
	_lanterns.configure(world.population, world.registry, _building_artwork)
	world.day_night_cycle.night_amount_changed.connect(_set_night_amount)
	_set_night_amount(world.day_night_cycle.night_amount)

func _set_night_amount(amount: float) -> void:
	_atmosphere.set_night_amount(amount)
	_lanterns.set_night_amount(amount)
	_grade.set_night_amount(amount)
