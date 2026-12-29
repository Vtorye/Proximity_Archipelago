class_name AntConstruction
extends RefCounted
## Construction execution is separate from production, hunger, and warehouse transfers.
var ant: AntAgent
var service: ConstructionService
var job: ConstructionJob

func decide() -> bool:
	if job != null:
		if resume(): return true
		release()
	job = service.claim(ant)
	if job == null: return false
	ant.work.release()
	ant.work.waiting_for_work = false
	ant._set_waiting_reason(WorkPlan.WaitReason.NONE)
	if resume():
		return true
	release()
	return false

func has_cargo() -> bool:
	return job != null and job.picked_up and not job.materials.is_empty()

func resume() -> bool:
	if job == null: return false
	var cell: Vector2i = ant.route_service.world_to_cell(ant.global_position)
	if not job.live():
		if has_cargo():
			# Cancelled orders send carried materials back through normal physical delivery.
			_return_cargo()
			return true
		return false
	if ant.role == AntAgent.Role.SHIP:
		var pickup := not job.assembly and not job.picked_up
		if pickup and (not is_instance_valid(job.source) or not ant.logistics.owns(job.source)): return false
		var target := job.source.cell if pickup else job.site.cell
		var water := ant.route_service.request_route(cell, target)
		if not water.is_valid(): return false
		ant.transport.carrying = has_cargo()
		var action := &"site_assembly" if job.assembly else (&"site_pickup" if pickup else &"site_delivery")
		ant._walk(water, action)
		return true
	var origin: Vector2i = ant.assignment_origin()
	var radius: int = ant.definition.assignment_radius
	if AntProfile.assignment_entries(job.site.entry_cells(), origin, radius).is_empty():
		if has_cargo():
			_return_cargo()
			return true
		return false
	var route: Route
	var destination: StringName
	if job.assembly:
		route = job.site.route(cell, origin, radius)
		destination = &"site_assembly"
	elif job.picked_up:
		route = job.site.route(cell, origin, radius)
		destination = &"site_delivery"
	else:
		if not is_instance_valid(job.source) or not service.controller.logistics.owns(job.source): return false
		route = service.controller.logistics.route_to(job.source, cell, origin, radius)
		destination = &"site_pickup"
	if not route.is_valid(): return false
	var energy: float = ant.planner.travel_energy(route.cost, ant.unloaded_speed * (ant.planner.carry_speed_ratio if has_cargo() else 1.0))
	if not ant._is_foodless(): energy += ant.planner.escape_energy(route.cells.back(), ant.unloaded_speed)
	if not ant.needs.can_afford(energy):
		if has_cargo():
			ant._seek_food()
			return true
		return false
	ant.transport.carrying = has_cargo()
	ant._walk(route, destination)
	return true

func arrive(destination: StringName) -> void:
	if job == null or not job.live():
		ant._decide()
		return
	var cell: Vector2i = ant.route_service.world_to_cell(ant.global_position)
	var origin: Vector2i = ant.assignment_origin()
	var radius: int = ant.definition.assignment_radius
	if not AntProfile.in_assignment_radius(origin, cell, radius):
		if not resume():
			if not has_cargo(): release()
			ant._set_status(AntAgent.Status.WAITING_FOR_FOOD)
			ant._timer = ant.definition.retry_seconds
		return
	match destination:
		&"site_pickup":
			if not is_instance_valid(job.source) or not service.controller.logistics.owns(job.source):
				release()
				ant._decide()
				return
			if AntProfile.assignment_entries(job.site.entry_cells(), origin, radius).is_empty():
				release()
				ant._set_status(AntAgent.Status.WAITING_FOR_FOOD)
				ant._timer = ant.definition.retry_seconds
				return
			job.picked_up = true
			job.source.show_stock_transfer(job.materials, false)
			if not resume():
				ant._set_status(AntAgent.Status.WAITING_FOR_FOOD)
				ant._timer = ant.definition.retry_seconds
		&"site_delivery":
			service.deliver(job)
			job = null
			ant.transport.carrying = false
			# Status is still WALKING here, so decide() must be called explicitly to chain the next haul.
			if decide(): return
			ant._decide()
		&"site_assembly":
			ant._set_status(AntAgent.Status.CONSTRUCTING)

func tick(delta: float) -> void:
	if job == null or not job.live():
		release()
		ant._decide()
		return
	var cell: Vector2i = ant.route_service.world_to_cell(ant.global_position)
	if not AntProfile.in_assignment_radius(ant.assignment_origin(), cell, ant.definition.assignment_radius):
		release()
		ant._go_home()
		return
	if ant.role != AntAgent.Role.SHIP and not ant._is_foodless() and not ant.needs.can_afford(ant.planner.escape_energy(cell, ant.unloaded_speed) + ant.needs.rules.construction_reserve):
		release()
		ant._seek_food()
		return
	if service.assemble(job, delta):
		job = null
		ant._decide()

func release() -> void:
	if job != null and is_instance_valid(service): service.release(job)
	job = null

func _return_cargo() -> void:
	ant.transport.cargo.assign(job.materials)
	if job.live():
		release()
	else:
		job.materials.clear()
		job = null
	ant.resume_delivery()
