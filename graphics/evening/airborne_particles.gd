extends Node2D
## Places the authored firefly emitter in the same canvas as the map.

## Number of fireflies per million square world pixels.
@export_range(0.0, 200.0, 1.0) var fireflies_per_megapixel := 110.0
## CPU particle budget, including on maps with large gaps between islands.
@export_range(1, 2048) var max_particles_per_emitter := 512

@onready var _fireflies: CPUParticles2D = $Fireflies

func set_night_amount(amount: float) -> void:
	_fireflies.self_modulate.a = amount

func configure(map_bounds: Rect2) -> void:
	position = map_bounds.get_center()
	var area_megapixels := map_bounds.get_area() / 1_000_000.0
	var particle_count := area_megapixels * fireflies_per_megapixel
	_fireflies.emission_rect_extents = map_bounds.size * 0.5
	_fireflies.amount = maxi(1, roundi(minf(particle_count, max_particles_per_emitter)))
	_fireflies.emitting = particle_count > 0.0
