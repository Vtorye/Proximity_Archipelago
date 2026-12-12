@tool
class_name ConstructionCard
extends Button
signal info_requested(option: BuildOption)

@onready var _image: TextureRect = %Image
@onready var _cost: RichTextLabel = %Cost
@onready var _info: Button = %Info
@onready var _margin: MarginContainer = %Margin
@onready var _authored_minimum: Vector2 = custom_minimum_size
var option: BuildOption

func _ready() -> void:
	draw.connect(_update_outline)
	_margin.minimum_size_changed.connect(_fit_content)
	_fit_content()
	if not Engine.is_editor_hint():
		_info.pressed.connect(func():
			if option != null:
				AppSettings.play_click()
				info_requested.emit(option))

func _update_outline() -> void:
	var strength := 0.0
	if not disabled and (is_hovered() or has_focus()):
		strength = 1.0
	elif button_pressed:
		strength = 0.65
	_image.set_instance_shader_parameter(&"outline_strength", strength)

func configure(option: BuildOption, art: ArtCatalog, icon_override: Texture2D = null) -> void:
	show_option(option, icon_override if icon_override != null else art.build_icon(option))
	set_price(option.costs)

func show_option(option: BuildOption, artwork: Texture2D) -> void:
	self.option = option
	_image.texture = artwork
	tooltip_text = option.get(&"display_name") if option != null else ""

func set_price(price: Array[ResourceAmount], empty_text := "") -> void:
	BuildCostText.show_price(_cost, price, "%s", empty_text)

func _fit_content() -> void:
	# The button does not include its child controls in its own minimum size.
	custom_minimum_size = _authored_minimum.max(_margin.get_combined_minimum_size())
