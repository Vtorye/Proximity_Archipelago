shader_type canvas_item;
render_mode unshaded, blend_disabled;

uniform sampler2D world_canvas : hint_screen_texture, repeat_disable, filter_nearest;
uniform sampler2D light_mask : repeat_disable, filter_nearest;
uniform vec4 building_color : source_color;
uniform vec4 tower_color : source_color;
uniform float object_strength;
/** How strongly the evening grade blends over the original world. */
uniform float strength : hint_range(0.0, 1.0, 0.01) = 0.9;
/** Relative brightness of the world at full night. */
uniform float night_brightness : hint_range(0.0, 1.0, 0.01) = 1.0;
/** Saturation of the evening tints. */
uniform float palette_saturation : hint_range(0.0, 1.0, 0.01) = 0.63;
/** Amount of the original map colors retained in the evening palette. */
uniform float color_retention : hint_range(0.0, 1.0, 0.01) = 0.4;
uniform vec4 shadow_tint : source_color = vec4(0.14, 0.32, 0.96, 1.0);
uniform vec4 highlight_tint : source_color = vec4(0.85, 0.43, 1.0, 1.0);
uniform float vignette : hint_range(0.0, 1.0, 0.01) = 0.16;

const vec3 LUMA_WEIGHTS = vec3(0.2126, 0.7152, 0.0722);

void fragment() {
	vec4 world = textureLod(world_canvas, SCREEN_UV, 0.0);
	float luma = dot(world.rgb, LUMA_WEIGHTS);
	vec3 tint = mix(shadow_tint.rgb, highlight_tint.rgb, smoothstep(0.25, 0.75, luma));
	tint = mix(vec3(dot(tint, LUMA_WEIGHTS)), tint, palette_saturation);
	// Lift the midtones with a quadratic curve that keeps black and white as endpoints.
	float brightness = luma * (2.0 - luma);
	vec3 evening = brightness * tint + (world.rgb - vec3(luma)) * color_retention;

	vec2 from_center = SCREEN_UV * 2.0 - 1.0;
	float radius_squared = dot(from_center, from_center);
	float corners = smoothstep(0.2, 1.6, radius_squared);
	evening *= night_brightness * (1.0 - vignette * corners);

	// Keep the sea vignette's near-white corner highlights neutral at dusk.
	float lowest_channel = min(world.r, min(world.g, world.b));
	float white_highlight = smoothstep(0.8, 1.0, lowest_channel);
	float white_corner = smoothstep(0.0, 1.0, radius_squared) * white_highlight;
	vec3 night = mix(world.rgb, evening, strength * COLOR.a * (1.0 - white_corner));
	vec4 light = texture(light_mask, SCREEN_UV);
	float building = light.a > 0.0 ? light.r / light.a : 0.0;
	vec3 light_color = mix(tower_color.rgb, building_color.rgb, building);
	// A multiplicative tint keeps dark ink dark, even at full strength.
	vec3 lit = world.rgb * sqrt(light_color);
	COLOR = vec4(mix(night, lit, light.a * object_strength * COLOR.a), world.a);
}
