class_name TaskRequest
extends PanelContainer

const PRESENTATION: UiPresentation = preload("res://game/ui/ui_presentation.tres")
## A task's authored variants are separate cards, sharing one placement status.

signal order_requested(task_id: StringName, variant_id: StringName)
signal info_requested(option: BuildOption)

const OFFER: PackedScene = preload("res://game/tasks/ui/task_offer.tscn")
var task: TaskSpec
var _controller: BuildController
var _director: TaskDirector
var _offers: Array[TaskOffer] = []
var _placed: TaskBuildOrder

func configure(director: TaskDirector, definition: TaskSpec, number: int) -> void:
	task = definition
	_director = director
	_controller = director.world.build_controller
	%Title.text = tr(task.title) if director.world.campaign_island != null or task.build_count > 1 else tr("ui.task.numbered_title") % [director.level, number]
	%Refusal.visible = task.refusal != null
	if %Refusal.visible:
		%Refusal.pressed.connect(func():
			AppSettings.play_click()
			order_requested.emit(task.id, task.refusal.id))
		_refresh_refusal()
	_placed = director.placed_order(task)
	for variant in task.variants:
		if variant == null or variant.building == null:
			continue
		var offer: TaskOffer = OFFER.instantiate()
		%Offers.add_child(offer)
		offer.configure(TaskBuildOrder.new(task, variant), director.world.art)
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
	_refresh_refusal()

func refresh_availability(director: TaskDirector) -> void:
	for offer in _offers:
		offer.set_available(director.can_place(offer.order))
	_refresh_refusal()

func _refresh_refusal() -> void:
	if task.refusal == null:
		return
	var costs := _controller.price(task.refusal.building)
	var label := PackedStringArray()
	for cost in costs:
		label.append("%d %s" % [cost.amount, tr(cost.type.display_name)])
	%Refusal.text = tr("ui.campaign.refusal_price") % " + ".join(label)
	%Refusal.tooltip_text = "ui.campaign.refusal_detail"
	%Refusal.disabled = not _director.can_place(TaskBuildOrder.new(task, task.refusal)) or not _director.world.inventory.can_afford_all(costs)
