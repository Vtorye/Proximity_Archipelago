extends Generatble
class_name AntHillGen

func generate(drawble_texture : DrawableTexture2D) -> Texture2D:
	
	#if not drawble_texture:
	drawble_texture = DrawableTexture2D.new()
	drawble_texture.setup(pic_size.x, pic_size.y, DrawableTexture2D.DRAWABLE_FORMAT_RGBA8, Color(0,0,0,0), false)
	
	var draw_thing_size := thing_to_draw_with.get_size()
	
	var drawble_texture_min_size : int = min(pic_size.x, pic_size.y)
	
	for i in range(how_many_to_draw):
		var rand_x = randf_range(draw_thing_size.x, drawble_texture_min_size - draw_thing_size.x)
		var rand_y = randf_range(draw_thing_size.y, drawble_texture_min_size - draw_thing_size.y)
		
		drawble_texture.blit_rect(
			Rect2(rand_x, rand_y, draw_thing_size.x, draw_thing_size.y),
			thing_to_draw_with,
			Color(randf(), randf(), randf())
			)
	
	return drawble_texture
