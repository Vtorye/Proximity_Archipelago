extends Node2D
## Places the authored ambient emitters in the same canvas as the map.

## Number of fireflies per million square world pixels.
@export_range(0.0, 200.0, 1.0) var fireflies_per_megapixel := 110.0
## Number of drifting leaves per million square world pixels.
@export_range(0.0, 50.0, 1.0) var leaves_per_megapixel := 22.0
## CPU particle budget per emitter, including on maps with large gaps between islands.
@export_range(1, 2048) var max_particles_per_emitter := 512

@onready var _fireflies: CPUParticles2D = $Fireflies
@onready var _leaves: CPUParticles2D = $Leaves

func set_night_amount(amount: float) -> void:
	_fireflies.self_modulate.a = amount

func configure(map_bounds: Rect2) -> void:
	position = map_bounds.get_center()
	var half_size := map_bounds.size * 0.5
	var area_megapixels := map_bounds.get_area() / 1_000_000.0
	_configure_emitter(_fireflies, half_size, area_megapixels * fireflies_per_megapixel)
	_configure_emitter(_leaves, half_size, area_megapixels * leaves_per_megapixel)

func _configure_emitter(emitter: CPUParticles2D, half_size: Vector2, particle_count: float) -> void:
	emitter.emission_rect_extents = half_size
	emitter.amount = maxi(1, roundi(minf(particle_count, max_particles_per_emitter)))
	emitter.emitting = particle_count > 0.0
