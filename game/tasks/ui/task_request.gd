class_name TaskRequest
extends PanelContainer

const PRESENTATION: UiPresentation = preload("res://game/ui/ui_presentation.tres")
## A task's authored variants are separate cards, sharing one placement status.

signal order_requested(task_id: StringName, variant_id: StringName)
signal info_requested(option: BuildOption)

const OFFER: PackedScene = preload("res://game/tasks/ui/task_offer.tscn")
var task: TaskSpec
var _controller: BuildController
var _offers: Array[TaskOffer] = []
var _placed: TaskBuildOrder

func configure(director: TaskDirector, definition: TaskSpec, number: int, order_filter := Callable()) -> void:
	task = definition
	_controller = director.world.build_controller
	var guided := director.world.chapter_rules is ZeroChapterRules
	%Title.text = tr(task.title) if guided or director.world.uses_tribute_ladder() or task.build_count > 1 else tr("ui.task.numbered_title") % [director.level, number]
	_placed = director.placed_order(task)
	for variant in task.request_variants():
		if variant.building == null or (order_filter.is_valid() and not order_filter.call(task.id, variant.id)):
			continue
		var offer: TaskOffer = OFFER.instantiate()
		%Offers.add_child(offer)
		var order := TaskBuildOrder.new(task, variant)
		offer.configure(order, director.world.art, director.time_reward(order), guided and task.variants.size() > 1)
		offer.refresh_price(_controller)
		offer.set_available(director.can_place(offer.order))
		if _placed != null:
			if _placed.variant == variant:
				offer.placement.tooltip_text = tr("ui.task.building_variant") % tr(offer.placement.tooltip_text)
			else:
				offer.modulate.a = PRESENTATION.inactive_offer_opacity
		offer.order_requested.connect(order_requested.emit)
		offer.info_requested.connect(info_requested.emit)
		_offers.append(offer)

func set_selection(selection: TaskBuildOrder) -> void:
	var selected := _placed if _placed != null else selection
	for offer in _offers:
		offer.set_selected(selected != null and selected.task == task and selected.variant == offer.order.variant)

func refresh_prices(pending: Dictionary[String, int] = {}) -> void:
	for offer in _offers:
		offer.refresh_price(_controller, pending)

func refresh_availability(director: TaskDirector) -> void:
	for offer in _offers:
		offer.set_available(director.can_place(offer.order))
