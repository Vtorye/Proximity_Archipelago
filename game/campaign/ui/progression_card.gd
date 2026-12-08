class_name ProgressionCard
extends VBoxContainer

signal buy_requested(unlock: ProgressionUnlock)

@export var purchase: Button
@export var requirement: Label
var _unlock: ProgressionUnlock

func configure(unlock: ProgressionUnlock) -> void:
	_unlock = unlock
	purchase.pressed.connect(AppSettings.play_click)
	purchase.pressed.connect(func(): buy_requested.emit(_unlock))

func refresh(progression: Progression) -> void:
	var price: Array[String] = []
	for cost in _unlock.cost:
		price.append("%s ×%d" % [tr(cost.type.display_name), cost.amount])
	var bought := progression.has_purchase(_unlock)
	var title := _unlock.option.display_name if _unlock.title.is_empty() else _unlock.title
	purchase.text = "%s · %s" % [tr(title), tr("ui.progression.purchased") if bought else ", ".join(price)]
	purchase.disabled = not progression.can_buy(_unlock)
	requirement.visible = _unlock.prerequisite != null
	if _unlock.prerequisite != null:
		requirement.text = tr("ui.progression.requires") % tr(_unlock.prerequisite.option.display_name)
