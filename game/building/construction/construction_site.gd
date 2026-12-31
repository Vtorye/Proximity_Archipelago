class_name ConstructionSite
extends Building
## A non-operational reservation. Materials and assembly progress belong to this site.
signal progress_changed

var service: ConstructionService
var order: TaskBuildOrder
var candidate: Building
var demolition_target: Building
var demolition_duration := 0.0
var crates: Dictionary = {}
var delivered: Dictionary[StringName, int] = {}
var transit: Dictionary[StringName, int] = {}
var required: Array[ResourceAmount] = []
var progress := 0.0
var builder: AntAgent
var active := true
var _field: NavigationField

func validate_lifetime(_build_option: BuildOption = null) -> Array[String]:
	# Reservations never own expiry. The candidate validates its authored Timer;
	# construction starts that Timer only when the completed entity is commissioned.
	return []

func material_count() -> int:
	var count := 0
	for amount: int in delivered.values(): count += amount
	return count

func reserved_amount(id: StringName) -> int:
	var amount: int = transit.get(id, 0)
	for crate: Array in crates.values():
		for item: ResourceAmount in crate:
			if item.type.id == id: amount += item.amount
	return amount

func store_crate(source: StockDepot, items: Array[ResourceAmount]) -> void:
	if not crates.has(source):
		var crate: Array[ResourceAmount] = []
		crates[source] = crate
	crates[source].append_array(items)

func supplied() -> bool:
	for item in required:
		if delivered.get(item.type.id, 0) < item.amount: return false
	return true

func entry_cells() -> Array[Vector2i]:
	if is_instance_valid(demolition_target):
		return demolition_target.entry_cells()
	return service.controller.construction_entries(option, cell) if service != null else super.entry_cells()

func route(from_cell: Vector2i, origin := TileGrid.NO_CELL, radius := 0) -> Route:
	var navigation := service.controller.route_service
	var allowed := AntProfile.assignment_entries(entry_cells(), origin, radius)
	if allowed.is_empty(): return Route.invalid()
	if option is TileBuildOption and _field == null:
		# A tile has one entrance. Reuse a source field when available, with native A* as fallback.
		return navigation.request_route(from_cell, cell)
	return navigation.make_route(flow_field(allowed).path(from_cell))

## Admissible cost estimate used before allocating a complete site field.
func route_lower_bound(grid: TileGrid, from_cell: Vector2i, entries: Array[Vector2i]) -> float:
	var lowest := INF
	for entry in entries: lowest = minf(lowest, grid.path_lower_bound(from_cell, entry))
	return lowest

func flow_field(allowed: Array[Vector2i] = []) -> NavigationField:
	var navigation: RouteService = service.controller.route_service
	var entries := entry_cells()
	if not allowed.is_empty() and allowed != entries:
		return navigation.reverse_field(allowed)
	if _field == null or _field.revision != navigation.revision:
		_field = navigation.reverse_field(entries, _field)
	return _field

func display_title() -> String:
	var label := "ui.site.demolition_title" if demolition_target != null else "ui.site.title"
	return TranslationServer.translate(label) % TranslationServer.translate(option.display_name)

func work_seconds() -> float:
	return demolition_duration if demolition_target != null else option.construction_seconds

func assembly_status() -> String:
	if supplied():
		var label := "ui.site.demolition_progress" if demolition_target != null else "ui.site.assembly"
		return TranslationServer.translate(label) % roundi(progress / work_seconds() * 100)
	if not candidate is Port:
		for source: StockDepot in crates:
			if source is Port and not crates[source].is_empty() and source.residents.is_empty() and service.serving_homes(entry_cells()).is_empty():
				if source.pending_hires.has(AntAgent.Role.CARRIER):
					return TranslationServer.translate("ui.site.await_carrier")
				return TranslationServer.translate("ui.site.hire_carrier")
	return TranslationServer.translate("ui.site.delivery")

func _on_demolish() -> void:
	if active: service.cancel(self)

func _exit_tree() -> void:
	if is_instance_valid(candidate): candidate.free()
