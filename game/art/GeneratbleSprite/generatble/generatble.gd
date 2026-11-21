@abstract
class_name Generatble extends Resource

@export var pic_size : Vector2 = Vector2(128, 128)
@export var thing_to_draw_with : Texture2D
@export var how_many_to_draw : int = 33

@abstract func generate(drawble_texture : DrawableTexture2D) -> Texture2D
