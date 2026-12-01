class_name ProgressionPanel
extends PanelContainer

const CARD := preload("res://game/campaign/ui/progression_card.tscn")

signal buy_requested(unlock: ProgressionUnlock)

@export var cards: VBoxContainer

func configure(progression: Progression) -> void:
	for unlock in progression.available_upgrades():
		var card := CARD.instantiate() as ProgressionCard
		cards.add_child(card)
		card.configure(unlock)
		card.buy_requested.connect(buy_requested.emit)

func refresh(progression: Progression) -> void:
	for card: ProgressionCard in cards.get_children():
		card.refresh(progression)
