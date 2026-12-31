class_name NestStockLabel
extends RichTextLabel
## A resource label owns its icon/text formatting; callers supply display quantities.
var _resource_type: ResourceType

func configure(type: ResourceType) -> void:
	_resource_type = type
	tooltip_text = type.display_name

func set_amount(display_amount: String, shortage := 0) -> void:
	clear()
	BuildCostText.append_resource(self, _resource_type, display_amount, shortage)
