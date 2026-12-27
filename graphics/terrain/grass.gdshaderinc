// All distances except screen-space fades are measured in map cells.
uniform sampler2D grass_mask : filter_nearest, repeat_disable;

group_uniforms Grass.Edge;
/** Wavelength and amplitude of the rounded outline, in map cells. */
uniform float edge_wave_step : hint_range(0.25, 1.0, 0.01) = 0.44;
uniform float edge_wave_height : hint_range(0.0, 0.075, 0.005) = 0.04;
/** Full line width measured perpendicular to the contour, in map cells. */
uniform float outline_width : hint_range(0.0, 0.12, 0.005) = 0.06;
uniform vec3 outline_color : source_color = vec3(0.4, 0.415, 0.15);
uniform float inner_outline_strength : hint_range(0.0, 1.0) = 0.55;
/** Soil and rock share the same wave and width as turf. */
uniform vec3 soil_outline_color : source_color = vec3(0.54, 0.407, 0.32);
uniform vec3 rock_outline_color : source_color = vec3(0.36, 0.35, 0.49);
group_uniforms Grass.Cover;
uniform bool draw_grass_blades = false;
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
/** Inset outline in map cells. Its color follows the grass beneath each blade. */
uniform float blade_outline_width : hint_range(0.0, 0.05, 0.001) = 0.026;
uniform float blade_outline_darkening : hint_range(0.0, 1.0) = 0.43;
group_uniforms Grass.Wind;
/** Direction of wave travel, clockwise degrees from the positive map X axis. */
uniform float wind_angle : hint_range(-180.0, 180.0, 1.0) = 15.0;
/** Wavelength in cells, speed in cells/s and maximum tip travel in cells. */
uniform float wind_wavelength : hint_range(1.0, 40.0, 0.1) = 12.0;
uniform float wind_speed : hint_range(0.0, 15.0, 0.1) = 3.0;
uniform float wind_amplitude : hint_range(0.0, 0.2, 0.005) = 0.105;
group_uniforms Grass.Distance;
/** Waves and blades shrink below the upper threshold and disappear at the lower one (pixels). */
uniform float wave_fade_start : hint_range(3.0, 8.0, 0.1) = 4.5;
uniform float wave_fade_end : hint_range(0.5, 2.9, 0.1) = 2.0;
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

// Warp the terrain interpolation. The same sine profile follows horizontal
// and vertical edges. A cubic ramp brings displacement and slope to zero
// at sample centers, so adjacent cells agree on both position and normal.
vec2 outline_coords(vec2 f, vec2 p, float pixel, out mat2 jacobian) {
	float frequency = TAU / edge_wave_step;
	float amplitude = edge_wave_height * smoothstep(wave_fade_end, wave_fade_start, edge_wave_step / pixel);
	vec2 phase = p.yx * frequency;
	vec2 wave = amplitude * sin(phase);
	// Leave the middle half of each cell linear to preserve the terrain cutoff.
	const float ramp = 0.25;
	vec2 edge = min(f, 1.0 - f);
	vec2 t = min(edge / ramp, vec2(1.0));
	vec2 envelope = t * t * (3.0 - 2.0 * t);
	vec2 side = sign(0.5 - f);
	vec2 slope = t * (4.0 - 3.0 * t) + wave * side * 6.0 * t * (1.0 - t) / ramp;
	vec2 cross_slope = envelope * amplitude * frequency * cos(phase);
	jacobian = mat2(vec2(slope.x, cross_slope.y), vec2(cross_slope.x, slope.y));
	return f - side * edge * (1.0 - t) * (1.0 - t) + envelope * wave;
}

// Convert a field value to map distance along the warped contour normal.
float outline_distance(float value, vec2 gradient, mat2 jacobian) {
	return value / max(length(gradient * jacobian), 0.00001);
}

// Difference of the two antialiased edges preserves subpixel widths.
float outline_coverage(float d, float aa) {
	float half_width = 0.5 * outline_width;
	return smoothstep(-aa, aa, d + half_width) - smoothstep(-aa, aa, d - half_width);
}

vec4 cover_at(ivec2 cell) {
	return vec4(texelFetch(grass_mask, cell, 0).r,
			texelFetch(grass_mask, cell + ivec2(1, 0), 0).r,
			texelFetch(grass_mask, cell + ivec2(0, 1), 0).r,
			texelFetch(grass_mask, cell + ivec2(1, 1), 0).r);
}

// Signed field and its gradient in the interpolation coordinates.
vec3 turf_field(vec4 cover, vec4 valid, vec2 f, vec4 weights) {
	float total = max(dot(weights, valid), 0.00001);
	vec4 bare = valid - cover;
	float u = dot(weights, bare) / total;
	vec2 grad = (weight_gradient(bare, f) - u * weight_gradient(valid, f)) / total;
	if (land_types_cutoff >= 0.5 && cover.x == cover.w && cover.y == cover.z &&
			cover.x != cover.y && all(equal(valid, vec4(1.0)))) {
		// Interpolate over triangles sharing the open diagonal at high cutoffs.
		vec2 axis = cover.x > 0.0 ? vec2(1.0) : vec2(1.0, -1.0);
		float diagonal = dot(f - 0.5, axis);
		u = 1.0 - abs(diagonal);
		grad = -sign(diagonal) * axis;
	}
	return vec3(land_types_cutoff - u, -grad);
}

vec2 direction_degrees(float angle) {
	return vec2(cos(radians(angle)), sin(radians(angle)));
}

bool before_rgb(vec3 a, vec3 b) {
	if (a.r != b.r) return a.r < b.r;
	if (a.g != b.g) return a.g < b.g;
	return a.b < b.b;
}

// Classify distinct painted colors within one surface (including untinted soil).
vec3 region_color(vec3 colors[4], vec4 members_mask, vec4 weights, vec2 f, mat2 jacobian,
		float aa, vec3 ink, float strength) {
	if (all(equal(colors[0], colors[1])) && all(equal(colors[0], colors[2])) &&
			all(equal(colors[0], colors[3]))) return colors[0];
	// Sum equal colors before ranking. Membership vectors also give the
	// gradient of the difference without another texture lookup.
	vec4 first = vec4(0.0), second = vec4(0.0);
	vec3 a = vec3(0.0), b = vec3(0.0);
	float top = 0.0, next_weight = 0.0, third = 0.0;
	vec4 remaining = members_mask;
	for (int i = 0; i < 4; i++) {
		if (remaining[i] == 0.0) continue;
		vec4 members = vec4(0.0);
		for (int j = 0; j < 4; j++) {
			if (all(equal(colors[i], colors[j]))) members[j] = members_mask[j];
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
	float d = outline_distance(top - next_weight, weight_gradient(first - second, f), jacobian);
	if (d >= 0.5 * outline_width + aa) return a;
	float junction = smoothstep(0.0, next_weight, next_weight - third);
	vec3 color = mix(b, a, smoothstep(-aa, aa, d));
	return mix(color, ink, outline_coverage(d, aa) * strength * junction);
}

vec3 turf_color(vec4 tints[4], vec4 cover, vec4 weights, vec2 f, mat2 jacobian, float aa, float inner) {
	vec3 colors[4];
	for (int i = 0; i < 4; i++) {
		colors[i] = mix(grass_color, tints[i].rgb, tints[i].a);
	}
	return region_color(colors, cover, weights, f, jacobian, aa, outline_color, inner_outline_strength * inner);
}

// A blade keeps one flat color sampled at its fixed root, even when its
// tip crosses another blade or a transition between two turf colors.
bool blade_ground(vec2 root, float reach, float pixel, out vec3 fill) {
	vec2 texel = root - patch_origin - 0.5;
	ivec2 cell = ivec2(floor(texel));
	vec4 cover = cover_at(cell);
	if (all(equal(cover, vec4(0.0)))) return false;
	mat2 jacobian;
	vec2 f = outline_coords(fract(texel), root, pixel, jacobian);
	vec4 weights = weights_at(f);
	if (!all(equal(cover, vec4(1.0)))) {
		vec4 valid;
		for (int i = 0; i < 4; i++) {
			vec3 blend = texelFetch(world_curr_col, cell + ivec2(i % 2, i / 2), 0).rgb;
			valid[i] = any(greaterThan(blend, vec3(0.0))) ? 1.0 : 0.0;
		}
		vec3 field = turf_field(cover, valid, f, weights);
		if (outline_distance(field.x, field.yz, jacobian) < reach + 0.5 * outline_width) return false;
	}
	vec4 tints[4];
	for (int i = 0; i < 4; i++) {
		tints[i] = texelFetch(terrain_tint, cell + ivec2(i % 2, i / 2), 0);
	}
	fill = turf_color(tints, cover, weights, f, jacobian, pixel, 0.0);
	return true;
}

// Only the upper half of the bent oval contributes to the outline.
// The open ends meet the ground at h = 0 without a stroke across the root.
float blade_distance(float x, float h, float len, float radius, float tilt, float bend) {
	float curve = tilt * len * h * (0.65 + 0.35 * h) + bend * h * h;
	float slope = tilt * (0.65 + 0.7 * h) + 2.0 * bend * h / len;
	float r = radius * (1.0 - 0.25 * h);
	vec2 q = vec2((x - curve) / r, h);
	float dx = q.x / r;
	float dy = q.y / len - dx * (slope - 0.25 * radius * q.x / len);
	float radial = length(q);
	return (radial - 1.0) * max(radial, 0.00001) / max(length(vec2(dx, dy)), 0.00001);
}

vec3 blades(vec3 color, vec2 p, float pixel) {
	// Shrink distant geometry instead of fading the paint to transparency.
	float size = smoothstep(blade_fade_end, blade_fade_start, blade_length / pixel);
	if (!draw_grass_blades || size == 0.0) return color;
	float height = blade_length * size;
	float radius = 0.5 * blade_width * size;
	float aa = 0.55 * pixel;
	float reach = height * blade_lean + wind_amplitude * size + radius;
	// Four surrounding centers cover all possible bends and root offsets.
	float pitch = max(tuft_step, max(reach + root_spacing, height));
	vec2 jitter = min(vec2(pitch * 0.5 * tuft_jitter), pitch - vec2(reach + root_spacing, height * 0.5));
	vec2 grid = floor((p + vec2(0.0, height * 0.5)) / pitch);
	vec2 wave = direction_degrees(wind_angle);
	for (int i = 0; i < 4; i++) {
		vec2 id = grid + vec2(float(i % 2), float(i / 2));
		if (hash12(id + vec2(9.1, 2.5)) >= tuft_density) continue;
		vec2 anchor = id * pitch + jitter * (2.0 * vec2(hash12(id + 7.3), hash12(id + 5.2)) - 1.0);
		float y = anchor.y - p.y;
		if (y < 0.0 || y > height || abs(p.x - anchor.x) > reach + root_spacing) continue;
		float spacing = root_spacing * size * mix(0.6, 1.0, hash12(id + 1.7));
		for (int j = 0; j < 3; j++) {
			if (j == 2 && hash12(id + 2.3) >= third_blade) break;
			float side = j == 0 ? -1.0 : (j == 1 ? 1.0 : 0.0);
			float lift = min(radius, height * 0.5) * hash12(id + side + 0.4);
			vec2 root = anchor + vec2(side * spacing, -lift);
			float len = (height - lift) * (1.0 - blade_variation * hash12(id + side * 4.7));
			float h = (y - lift) / len;
			if (h <= 0.0 || h >= 1.0) continue;
			float tilt = blade_lean * mix(side, hash12(id + side + 3.8) * 2.0 - 1.0, 0.32);
			float phase = TAU * (dot(root, wave) - wind_speed * TIME) / wind_wavelength;
			float d = blade_distance(p.x - root.x, h, len, radius, tilt, size * wind_amplitude * sin(phase));
			if (d >= aa) continue;
			vec3 fill;
			if (!blade_ground(root, length(vec2(len, reach)), pixel, fill)) continue;
			// Only the two rasterized edges need partial pixel coverage.
			float base = smoothstep(0.0, pixel, y - lift);
			float outer = base * (1.0 - smoothstep(-aa, aa, d));
			float inside = base * (1.0 - smoothstep(-aa, aa, d + blade_outline_width * size));
			vec3 rim = fill * (1.0 - blade_outline_darkening);
			color = color * (1.0 - outer) + rim * (outer - inside) + fill * inside;
		}
	}
	return color;
}
