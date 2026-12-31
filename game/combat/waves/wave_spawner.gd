class_name WaveSpawner
extends RefCounted
## Shore spawns use painted terrain connectivity, so enclosing a colony cannot spawn enemies inside its walls.
signal wave_started

var director: CombatDirector
var number := 0
## Zero identifies timed campaign waves and legacy saves on their current map.
var next_wave_day := 0
var remaining := 0.0
## Current campaign interval, initialized from WaveRules and changed by voyage progression.
var interval_seconds: float

func uses_calendar() -> bool:
	return next_wave_day > 0

func on_night_started(day: int) -> void:
	if not uses_calendar() or day < next_wave_day or not director.automatic_waves or not director.running():
		return
	# An inaccessible coast or a full population skips this night without backlogging spiders.
	next_wave_day = day + director.rules.wave_interval_days
	_release_wave(spawn_cells())

func tick(delta: float) -> void:
	remaining -= delta
	if remaining > 0: return
	var cells: Array[Vector2i] = spawn_cells()
	if cells.is_empty():
		remaining = director.rules.spawn_retry_seconds
		return
	remaining = interval_seconds
	_release_wave(cells)

func _release_wave(cells: Array[Vector2i]) -> void:
	number += 1
	var count := mini(director.rules.maximum_spiders - director.spiders.size(),
		director.rules.initial_spiders + (number - 1) * director.rules.spiders_per_wave)
	if not cells.is_empty() and count > 0:
		for index in range(count):
			director.spawn_spider(cells.pick_random())
		wave_started.emit()
	elif not uses_calendar():
		# Scripted campaign objectives count even a wave at the population cap.
		wave_started.emit()
	director.changed.emit()

func spawn_cells() -> Array[Vector2i]:
	var map: TileMapLayer = director.world.map
	var terrain := TileGrid.new()
	terrain.setup(map, [])
	var bases: Array[Vector2i] = []
	for building in director.world.registry.all():
		if building is House: bases.append(building.cell)
	var approach: NavigationField = GridSearch.build(terrain, bases, true)
	var shore_fallback: Array[Vector2i] = []
	var shortest_shore := INF
	var candidates: Array[Vector2i] = []
	var fallback: Array[Vector2i] = []
	var farthest := -1.0
	for cell in terrain.walkable_cells():
		if not director.world.route_service.walkable(cell) or director.world.registry.at(cell) != null: continue
		var distance := INF
		for base in bases:
			if terrain.connected(cell, base): distance = minf(distance, Vector2(cell - base).length())
		if not is_finite(distance): continue
		if distance > farthest:
			farthest = distance
			fallback = [cell]
		elif is_equal_approx(distance, farthest): fallback.append(cell)
		if distance < director.rules.minimum_shore_distance_cells: continue
		for offset in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
			if not terrain.walkable(cell + offset):
				var seconds: float = approach.cost(cell) * director.world.route_service.cell_size() / director.rules.spider_speed
				if seconds < shortest_shore:
					shortest_shore = seconds
					shore_fallback = [cell]
				elif is_equal_approx(seconds, shortest_shore): shore_fallback.append(cell)
				if seconds <= director.rules.maximum_shore_approach_seconds: candidates.append(cell)
				break
	return candidates if not candidates.is_empty() else (shore_fallback if not shore_fallback.is_empty() else (fallback if farthest >= director.rules.minimum_fallback_distance_cells else []))
