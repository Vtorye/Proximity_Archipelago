// All distances except screen-space fades are measured in map cells.
uniform sampler2D grass_mask : filter_nearest, repeat_disable;

group_uniforms Grass.Edge;
/** Mean spacing and height of rounded teeth, in cells. */
uniform float tooth_step : hint_range(0.08, 0.6, 0.01) = 0.29;
uniform float tooth_height : hint_range(0.0, 0.15, 0.005) = 0.09;
uniform float tooth_height_variation : hint_range(0.0, 1.0) = 0.58;
uniform float tooth_width_variation : hint_range(0.0, 1.0) = 0.32;
uniform float tooth_jitter : hint_range(0.0, 1.0) = 0.62;
uniform float tooth_asymmetry : hint_range(0.0, 1.0) = 0.55;
uniform float tooth_skip : hint_range(0.0, 1.0) = 0.08;
uniform float inner_roughness : hint_range(0.0, 1.0) = 0.8;
group_uniforms Grass.Shadow;
uniform vec3 turf_side_color : source_color = vec3(0.32, 0.32, 0.12);
/** Thickness of the exposed side in cells. */
uniform float turf_side_width : hint_range(0.0, 0.15, 0.005) = 0.095;
/** Clockwise degrees from the positive map X axis. */
uniform float turf_shadow_angle : hint_range(-180.0, 180.0, 1.0) = 90.0;
uniform float turf_shadow_width : hint_range(0.0, 0.15, 0.005) = 0.045;
uniform float turf_shadow : hint_range(0.0, 1.0) = 0.38;
uniform float inner_shadow : hint_range(0.0, 1.0) = 0.21;
group_uniforms Grass.Cover;
uniform bool draw_grass_blades = true;
/** Spacing of tuft centers in cells. */
uniform float tuft_step : hint_range(0.75, 3.0, 0.05) = 1.35;
uniform float tuft_density : hint_range(0.0, 1.0) = 0.73;
uniform float tuft_jitter : hint_range(0.0, 1.0) = 0.83;
uniform float third_blade : hint_range(0.0, 1.0) = 0.68;
uniform float root_spacing : hint_range(0.0, 0.08, 0.005) = 0.05;
uniform float blade_length : hint_range(0.08, 0.55, 0.01) = 0.36;
uniform float blade_variation : hint_range(0.0, 0.8) = 0.44;
uniform float blade_width : hint_range(0.01, 0.12, 0.005) = 0.077;
/** Horizontal spread of the tips relative to blade length. */
uniform float blade_lean : hint_range(0.0, 0.7) = 0.52;
uniform float blade_contrast : hint_range(0.0, 1.0) = 0.29;
group_uniforms Grass.Wind;
/** Direction of wave travel, clockwise degrees from the positive map X axis. */
uniform float wind_angle : hint_range(-180.0, 180.0, 1.0) = 15.0;
/** Wavelength in cells, speed in cells/s and maximum tip travel in cells. */
uniform float wind_wavelength : hint_range(1.0, 40.0, 0.1) = 12.0;
uniform float wind_speed : hint_range(0.0, 15.0, 0.1) = 3.0;
uniform float wind_amplitude : hint_range(0.0, 0.2, 0.005) = 0.105;
group_uniforms Grass.Distance;
/** Detail fades out below the upper threshold and disappears at the lower one (pixels). */
uniform float tooth_fade_start : hint_range(3.0, 8.0, 0.1) = 4.5;
uniform float tooth_fade_end : hint_range(0.5, 2.9, 0.1) = 2.0;
uniform float blade_fade_start : hint_range(4.0, 12.0, 0.1) = 7.0;
uniform float blade_fade_end : hint_range(0.5, 3.9, 0.1) = 2.8;
group_uniforms;

// Bilinear order: top left, top right, bottom left, bottom right.
vec4 weights_at(vec2 f) {
	return vec4(1.0 - f.x, f.x, 1.0 - f.x, f.x) * vec4(1.0 - f.y, 1.0 - f.y, f.y, f.y);
}

vec2 weight_gradient(vec4 values, vec2 f) {
	return vec2(mix(values.y - values.x, values.w - values.z, f.y),
			mix(values.z - values.x, values.w - values.y, f.x));
}

vec4 cover_at(ivec2 cell) {
	return vec4(texelFetch(grass_mask, cell, 0).r,
			texelFetch(grass_mask, cell + ivec2(1, 0), 0).r,
			texelFetch(grass_mask, cell + ivec2(0, 1), 0).r,
			texelFetch(grass_mask, cell + ivec2(1, 1), 0).r);
}

// Signed value, gradient and maximum safe overhang on a diagonal saddle.
vec4 turf_field(vec4 cover, vec4 valid, vec2 f, vec4 weights) {
	float total = max(dot(weights, valid), 0.00001);
	vec4 bare = valid - cover;
	float u = dot(weights, bare) / total;
	vec2 grad = (weight_gradient(bare, f) - u * weight_gradient(valid, f)) / total;
	float limit = tooth_height;
	if (cover.x == cover.w && cover.y == cover.z && cover.x != cover.y && all(equal(valid, vec4(1.0)))) {
		// Interpolate over triangles sharing the open diagonal at high cutoffs.
		vec2 axis = cover.x > 0.0 ? vec2(1.0) : vec2(1.0, -1.0);
		float diagonal = dot(f - 0.5, axis);
		if (land_types_cutoff >= 0.5) {
			u = 1.0 - abs(diagonal);
			grad = -sign(diagonal) * axis;
		}
		limit = min(limit, abs(diagonal) / length(axis) * (1.0 - land_types_cutoff));
	}
	return vec4(land_types_cutoff - u, -grad, limit);
}

vec2 direction_degrees(float angle) {
	return vec2(cos(radians(angle)), sin(radians(angle)));
}

// A jittered boundary is shared by the two neighboring lobes. This keeps
// widths irregular without leaving gaps or introducing patch-local phase.
float tooth_1d(float t) {
	float index = floor(t);
	float local = fract(t);
	float middle = 0.5 + (hash12(vec2(index, 1.0)) - 0.5) * tooth_jitter * 0.8;
	index += step(middle, local);
	float left = index - 0.5 + (hash12(vec2(index - 1.0, 1.0)) - 0.5) * tooth_jitter * 0.8;
	float right = index + 0.5 + (hash12(vec2(index, 1.0)) - 0.5) * tooth_jitter * 0.8;
	float x = (t - left) / (right - left);
	float peak = 0.5 + (hash12(vec2(index, 2.0)) - 0.5) * tooth_asymmetry * 0.8;
	float side = x < peak ? x / peak : (1.0 - x) / (1.0 - peak);
	float shape = smoothstep(tooth_width_variation * hash12(vec2(index, 3.0)), 1.0, side);
	return shape * (1.0 - tooth_height_variation * hash12(vec2(index, 4.0))) *
			step(tooth_skip, hash12(vec2(index, 5.0)));
}

float teeth(vec2 p, vec2 normal, float pixel) {
	float fade = smoothstep(tooth_fade_end, tooth_fade_start, tooth_step / pixel);
	if (fade == 0.0 || tooth_height == 0.0) return 0.0;
	// Shear the two profiles so parallel borders don't repeat the same teeth.
	vec2 phase = (p + p.yx * vec2(0.23, -0.23)) / tooth_step;
	return mix(tooth_1d(phase.x), tooth_1d(phase.y), normal.x * normal.x) * fade;
}

bool before_rgb(vec3 a, vec3 b) {
	if (a.r != b.r) return a.r < b.r;
	if (a.g != b.g) return a.g < b.g;
	return a.b < b.b;
}

vec3 turf_color(vec4 tints[4], vec4 cover, vec4 weights, vec2 f, vec2 p, float pixel, float inner) {
	vec3 colors[4];
	for (int i = 0; i < 4; i++) {
		colors[i] = mix(grass_color, tints[i].rgb, tints[i].a);
	}
	if (all(equal(colors[0], colors[1])) && all(equal(colors[0], colors[2])) &&
			all(equal(colors[0], colors[3]))) return colors[0];
	// Sum equal colors before ranking. Membership vectors also give the
	// gradient of the difference without another texture lookup.
	vec4 first = vec4(0.0), second = vec4(0.0);
	vec3 a = vec3(0.0), b = vec3(0.0);
	float top = 0.0, next_weight = 0.0, third = 0.0;
	vec4 remaining = cover;
	for (int i = 0; i < 4; i++) {
		if (remaining[i] == 0.0) continue;
		vec4 members = vec4(0.0);
		for (int j = 0; j < 4; j++) {
			if (all(equal(colors[i], colors[j]))) members[j] = cover[j];
		}
		remaining -= members;
		float w = dot(members, weights);
		if (w > top || (w == top && before_rgb(colors[i], a))) {
			third = next_weight;
			next_weight = top; second = first; b = a;
			top = w; first = members; a = colors[i];
		} else if (w > next_weight || (w == next_weight && before_rgb(colors[i], b))) {
			third = next_weight;
			next_weight = w; second = members; b = colors[i];
		} else {
			third = max(third, w);
		}
	}
	if (next_weight == 0.0) return a;
	vec2 grad = weight_gradient(first - second, f);
	float slope = length(grad);
	if (slope < 0.00001) return top == next_weight ? mix(a, b, 0.5) : a;
	float d = (top - next_weight) / slope;
	float softness = smoothstep(0.0, next_weight, next_weight - third);
	float offset = teeth(p, grad / slope, pixel) * tooth_height * inner_roughness * softness;
	d += before_rgb(a, b) ? offset : -offset;
	float shade = 1.0 - smoothstep(0.0, turf_shadow_width + pixel, abs(d));
	shade *= smoothstep(0.0, max(inner_shadow, 0.00001), length(a - b));
	shade *= min(1.0, turf_shadow_width / pixel) * inner_shadow * softness * inner;
	return mix(b, a, smoothstep(-pixel, pixel, d)) * (1.0 - shade);
}

// The root sample is independent of the current pixel and of wind phase.
float root_strength(vec2 root, float reach) {
	vec2 texel = root - patch_origin - 0.5;
	ivec2 cell = ivec2(floor(texel));
	vec4 cover = cover_at(cell);
	if (all(equal(cover, vec4(1.0)))) return 1.0;
	if (all(equal(cover, vec4(0.0)))) return 0.0;
	vec4 valid;
	for (int i = 0; i < 4; i++) {
		vec3 blend = texelFetch(world_curr_col, cell + ivec2(i % 2, i / 2), 0).rgb;
		valid[i] = any(greaterThan(blend, vec3(0.0))) ? 1.0 : 0.0;
	}
	vec2 f = fract(texel);
	vec4 field = turf_field(cover, valid, f, weights_at(f));
	return smoothstep(0.0, reach, field.x / max(length(field.yz), 0.00001));
}

vec3 blades(vec3 color, vec2 p, float pixel) {
	float fade = smoothstep(blade_fade_end, blade_fade_start, blade_length / pixel);
	if (!draw_grass_blades || fade == 0.0 || blade_contrast == 0.0) return color;
	float reach = blade_length * blade_lean + wind_amplitude + blade_width;
	// Keep every tuft within one pitch of its nominal center so only the
	// four surrounding centers can contribute, even at maximum bend.
	float pitch = max(tuft_step, max(reach + root_spacing, blade_length));
	vec2 jitter = min(vec2(pitch * 0.5 * tuft_jitter), pitch - vec2(reach + root_spacing, blade_length * 0.5));
	vec2 grid = floor((p + vec2(0.0, blade_length * 0.5)) / pitch);
	vec2 wave = direction_degrees(wind_angle);
	float ink = 0.0;
	for (int i = 0; i < 4; i++) {
		vec2 id = grid + vec2(float(i % 2), float(i / 2));
		if (hash12(id + vec2(9.1, 2.5)) >= tuft_density) continue;
		vec2 anchor = id * pitch + jitter * (2.0 * vec2(hash12(id + 7.3), hash12(id + 5.2)) - 1.0);
		float y = anchor.y - p.y;
		if (y < 0.0 || y > blade_length || abs(p.x - anchor.x) > reach + root_spacing) continue;
		float spacing = root_spacing * mix(0.6, 1.0, hash12(id + 1.7));
		for (int j = 0; j < 3; j++) {
			if (j == 2 && hash12(id + 2.3) >= third_blade) break;
			float side = j == 0 ? -1.0 : (j == 1 ? 1.0 : 0.0);
			float lift = min(blade_width, blade_length * 0.5) * hash12(id + side + 0.4);
			vec2 root = anchor + vec2(side * spacing, -lift);
			float len = (blade_length - lift) * (1.0 - blade_variation * hash12(id + side * 4.7));
			float h = (y - lift) / len;
			if (h <= 0.0 || h >= 1.0) continue;
			float tilt = blade_lean * mix(side, hash12(id + side + 3.8) * 2.0 - 1.0, 0.32);
			float phase = TAU * (dot(root, wave) - wind_speed * TIME) / wind_wavelength;
			float x = p.x - root.x - tilt * len * h * (0.65 + 0.35 * h) - wind_amplitude * sin(phase) * h * h;
			float width = blade_width * sqrt(h * (1.0 - h)) * (1.25 - 0.65 * h);
			if (abs(x) > width + pixel) continue;
			float stroke = (1.0 - smoothstep(width - pixel, width + pixel, abs(x))) * min(1.0, width * 2.0 / pixel);
			stroke *= root_strength(root, length(vec2(len, reach)));
			ink = max(ink, stroke * (1.0 - 0.53 * h));
		}
	}
	return color * (1.0 - ink * vec3(1.0, 0.72, 0.94) * blade_contrast * fade);
}
