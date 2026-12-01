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
	self.option = option
	_image.texture = icon_override if icon_override != null else art.build_icon(option)
	tooltip_text = option.display_name
	set_price(option.costs)

func set_price(price: Array[ResourceAmount]) -> void:
	BuildCostText.show_price(_cost, price)

func _fit_content() -> void:
	# The button does not include its child controls in its own minimum size.
	custom_minimum_size = _authored_minimum.max(_margin.get_combined_minimum_size())
