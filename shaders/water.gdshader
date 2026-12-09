shader_type spatial;
render_mode world_vertex_coords, specular_schlick_ggx;

// Each map stores height and the XZ height gradient from this physics tick.
uniform sampler2D swell_map : hint_default_black, filter_linear, repeat_enable;
uniform sampler2D wind_wave_map : hint_default_black, filter_linear, repeat_enable;
uniform vec2 swell_uv;
uniform vec2 wind_wave_uv;
uniform float wave_height_scale;
uniform int wave_zone_count = 0;
// Zone shape stores center XZ, inner radius and outer radius.
uniform vec4 wave_zone_shapes[16];
uniform float wave_zone_strengths[16];

uniform bool hold_mask_enabled = false;
uniform sampler2D hold_mask : filter_nearest, repeat_disable;
uniform vec4 hold_mask_bounds;
uniform mat4 world_to_hold;

uniform sampler2DArray foam_profiles : filter_nearest, repeat_disable;
uniform int foam_source_count = 0;
uniform mat4 world_to_foam[16];
uniform vec4 foam_profile_bounds[16];
uniform vec4 foam_spans[16];
uniform vec2 foam_styles[16];
uniform vec3 foam_color : source_color = vec3(0.76, 0.89, 0.86);

uniform vec3 deep_color : source_color = vec3(0.025, 0.19, 0.26);
uniform vec3 crest_color : source_color = vec3(0.11, 0.48, 0.50);
uniform vec3 grazing_color : source_color = vec3(0.48, 0.66, 0.72);
uniform float surface_roughness : hint_range(0.1, 0.45, 0.01) = 0.20;

instance uniform float lod_near_radius = 0.0;

varying vec2 world_xz;
varying float wave_height;
varying float surface_world_y;
varying vec3 wave_scale;
varying vec3 hold_position;
varying flat vec2 lod_camera_xz;

// Return the scale and its gradient in world XZ.
vec3 wave_scale_at(vec2 position) {
	vec3 scale = vec3(wave_height_scale, 0.0, 0.0);
	for (int index = 0; index < wave_zone_count; index++) {
		vec4 shape = wave_zone_shapes[index];
		vec2 offset = position - shape.xy;
		float distance_squared = dot(offset, offset);
		if (distance_squared >= shape.w * shape.w) {
			continue;
		}
		float strength = wave_zone_strengths[index];
		if (distance_squared <= shape.z * shape.z) {
			scale *= strength;
			continue;
		}

		float distance_to_center = sqrt(distance_squared);
		float blend_width = shape.w - shape.z;
		float t = (distance_to_center - shape.z) / blend_width;
		float factor = mix(strength, 1.0, t * t * (3.0 - 2.0 * t));
		vec2 gradient = (1.0 - strength) * (6.0 * t * (1.0 - t) / blend_width) * (offset / distance_to_center);
		scale.yz = scale.yz * factor + scale.x * gradient;
		scale.x *= factor;
	}
	return scale;
}

// The three weights fade swell, wind waves and ripples as the grid gets coarser.
vec3 wave_detail_at(vec2 position, vec2 camera_xz) {
	if (lod_near_radius <= 0.0) {
		return vec3(1.0);
	}
	vec2 offset = abs(position - camera_xz);
	float distance_in_patches = max(offset.x, offset.y) / lod_near_radius;
	return 1.0 - smoothstep(vec3(2.0, 1.5, 1.0), vec3(6.0, 3.0, 2.0), vec3(distance_in_patches));
}

void vertex() {
	world_xz = VERTEX.xz;
	lod_camera_xz = MAIN_CAM_INV_VIEW_MATRIX[3].xz;
	vec3 detail = wave_detail_at(world_xz, lod_camera_xz);
	float height = 0.0;
	wave_scale = vec3(0.0);
	if (detail.x > 0.0) {
		height += detail.x * textureLod(swell_map, world_xz * swell_uv.x + swell_uv.y, 0.0).r;
		wave_scale = wave_scale_at(world_xz);
	}
	if (detail.y > 0.0) {
		height += detail.y * textureLod(wind_wave_map, world_xz * wind_wave_uv.x + wind_wave_uv.y, 0.0).r;
	}

	wave_height = height * wave_scale.x;
	VERTEX.y += wave_height;
	surface_world_y = VERTEX.y;
	hold_position = (world_to_hold * vec4(VERTEX, 1.0)).xyz;
}

vec2 ripple_offset_at_corner(vec2 corner) {
	vec3 hash = fract(vec3(corner.xyx) * vec3(0.1031, 0.1030, 0.0973));
	hash += dot(hash, hash.yzx + 33.33);
	return fract((hash.xx + hash.yz) * hash.zy) * 2.0 - 1.0;
}

vec2 ripple_offset(vec2 position) {
	vec2 corner = floor(position);
	vec2 fraction = fract(position);
	vec2 weight = fraction * fraction * (3.0 - 2.0 * fraction);

	vec2 bottom = mix(ripple_offset_at_corner(corner),
		ripple_offset_at_corner(corner + vec2(1.0, 0.0)), weight.x);
	vec2 top = mix(ripple_offset_at_corner(corner + vec2(0.0, 1.0)),
		ripple_offset_at_corner(corner + vec2(1.0, 1.0)), weight.x);
	return mix(bottom, top, weight.y);
}

vec2 ripple_slope(vec2 position, vec2 wave_vector, float steepness, inout float slope_variance) {
	float wave_number = length(wave_vector);
	float phase = dot(position, wave_vector) - sqrt(9.81 * wave_number) * TIME;
	// Keep the fine ripples shallow even on tall swells.
	float amplitude = steepness * min(wave_scale.x, 1.5);

	// Widen the specular lobe as a pixel becomes too large to resolve the ripple.
	float resolved = 1.0 - smoothstep(0.5, PI, fwidth(phase));
	slope_variance += 0.5 * amplitude * amplitude * (1.0 - resolved * resolved);
	return (wave_vector / wave_number) * (amplitude * resolved * cos(phase));
}

float foam_at_source(vec3 world_position, int index) {
	vec3 local = (world_to_foam[index] * vec4(world_position, 1.0)).xyz;
	vec4 bounds = foam_profile_bounds[index];
	vec4 span = foam_spans[index];
	vec2 style = foam_styles[index];
	float width = style.x;
	float x_gap = max(span.x - local.x, local.x - span.y) * span.z;
	float z_gap = max(bounds.y - local.z, local.z - (bounds.y + bounds.w)) * span.w;
	vec2 uv = (local.yz - bounds.xy) / bounds.zw;
	if (uv.x <= 0.0 || uv.x >= 1.0 || x_gap >= width || z_gap >= width) {
		return 0.0;
	}

	// Each row represents a strip at the current height. Include neighboring strips
	// so foam follows the ends of the mesh and wraps around corners.
	ivec2 size = textureSize(foam_profiles, 0).xy;
	int column = int(uv.x * float(size.x));
	float row_position = uv.y * float(size.y);
	float row_width = bounds.w * span.w / float(size.y);
	int center_row = clamp(int(floor(row_position)), 0, size.y - 1);
	int first_row = max(0, int(floor(row_position - width / row_width)));
	int last_row = min(size.y - 1, int(floor(row_position + width / row_width)));
	vec2 limits = texelFetch(foam_profiles, ivec3(column, center_row, index), 0).rg;
	if (uv.y >= 0.0 && uv.y <= 1.0 && local.x > limits.x && local.x < limits.y) {
		return 0.0;
	}

	float nearest = width;
	int samples = min(9, last_row - first_row + 1);
	for (int sample_index = 0; sample_index < samples; sample_index++) {
		float fraction = float(sample_index) / float(max(1, samples - 1));
		int row = int(round(mix(float(first_row), float(last_row), fraction)));
		limits = texelFetch(foam_profiles, ivec3(column, row, index), 0).rg;
		if (limits.x >= limits.y) {
			continue;
		}

		vec2 gap = vec2(max(limits.x - local.x, local.x - limits.y) * span.z,
			(abs(float(row) + 0.5 - row_position) - 0.5) * row_width);
		nearest = min(nearest, length(max(gap, vec2(0.0))));
	}
	float vertical_fade = smoothstep(0.0, 0.025, min(uv.x, 1.0 - uv.x));
	return (1.0 - smoothstep(width * 0.12, width, nearest)) * style.y * vertical_fade;
}

void fragment() {
	vec3 detail = wave_detail_at(world_xz, lod_camera_xz);
	vec3 waves = vec3(0.0);
	if (detail.x > 0.0) {
		waves += detail.x * textureLod(swell_map, world_xz * swell_uv.x + swell_uv.y, 0.0).rgb;
	}
	if (detail.y > 0.0) {
		waves += detail.y * textureLod(wind_wave_map, world_xz * wind_wave_uv.x + wind_wave_uv.y, 0.0).rgb;
	}
	vec2 slope = wave_scale.x * waves.gb + waves.r * wave_scale.yz;

	vec3 wave_normal = normalize(mat3(VIEW_MATRIX) * vec3(-slope.x, 1.0, -slope.y));
	float crest = smoothstep(-0.06, 0.28, wave_height / max(wave_scale.x, 1.0));
	float fresnel = pow(1.0 - clamp(dot(wave_normal, VIEW), 0.0, 1.0), 5.0);
	ALBEDO = mix(mix(deep_color, crest_color, crest), grazing_color, fresnel * 0.65);

	// Give the water some ambient sky fill even in scenes without a sky.
	IRRADIANCE = vec4(vec3(0.40), 0.40);

	vec2 slope_dx = dFdx(slope);
	vec2 slope_dy = dFdy(slope);
	float slope_variance = (dot(slope_dx, slope_dx) + dot(slope_dy, slope_dy)) / 12.0;

	NORMAL = wave_normal;
	if (detail.z > 0.0) {
		// Vary the spacing of crossing ripples so their peaks don't form a grid.
		vec2 ripple_position = world_xz + vec2(-slope.y, slope.x) * 2.0;
		ripple_position += 0.32 * ripple_offset(world_xz * 1.8 - vec2(0.33, 0.16) * TIME);
		slope += ripple_slope(ripple_position, vec2(13.0, 4.0), 0.017 * detail.z, slope_variance);
		slope += ripple_slope(ripple_position, vec2(18.0, -16.0), 0.015 * detail.z, slope_variance);
		slope += ripple_slope(ripple_position, vec2(25.0, 17.0), 0.011 * detail.z, slope_variance);
		slope += ripple_slope(ripple_position, vec2(3.0, -21.0), 0.012 * detail.z, slope_variance);
		NORMAL = normalize(mat3(VIEW_MATRIX) * vec3(-slope.x, 1.0, -slope.y));
	}

	float roughness_squared = surface_roughness * surface_roughness;
	ROUGHNESS = min(pow(roughness_squared * roughness_squared + slope_variance, 0.25), 0.55);
	// Water reflects about two percent at normal incidence.
	SPECULAR = mix(0.08, 0.36, detail.x);

	if (hold_mask_enabled) {
		vec2 hold_uv = (hold_position.yz - hold_mask_bounds.xy) / hold_mask_bounds.zw;
		if (all(greaterThanEqual(hold_uv, vec2(0.0))) && all(lessThan(hold_uv, vec2(1.0)))) {
			vec2 limits = textureLod(hold_mask, hold_uv, 0.0).rg;
			if (hold_position.x > limits.x && hold_position.x < limits.y) {
				discard;
			}
		}
	}

	float foam = 0.0;
	vec3 surface_position = vec3(world_xz.x, surface_world_y, world_xz.y);
	for (int index = 0; index < foam_source_count; index++) {
		foam = max(foam, foam_at_source(surface_position, index));
	}
	if (foam > 0.0) {
		float flow = ripple_offset(world_xz * 2.7 + vec2(0.28, -0.19) * TIME).x;
		float bubbles = ripple_offset(world_xz * 9.0 - vec2(0.43, 0.31) * TIME).y;
		float coverage = smoothstep(-0.25, 0.45, flow + 0.45 * bubbles);
		foam *= mix(0.22, 1.0, coverage);
		ALBEDO = mix(ALBEDO, foam_color, foam);
		ROUGHNESS = mix(ROUGHNESS, 0.78, foam);
		SPECULAR = mix(SPECULAR, 0.18, foam);
	}
}
