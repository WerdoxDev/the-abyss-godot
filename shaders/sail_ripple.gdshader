shader_type spatial;

uniform sampler2D palette : source_color, filter_nearest, repeat_disable;
uniform float ripple_strength : hint_range(0.0, 1.0, 0.01) = 0.35;

instance uniform float ripple_exposure = 0.0;
instance uniform float ripple_phase = 0.0;
instance uniform vec2 rope_anchor = vec2(0.0);

float ripple_depth(vec2 point) {
	// The yard holds the top edge, and the length rope holds one point on the hem.
	float below_yard = smoothstep(0.0, 0.85, -point.y);
	float away_from_rope = smoothstep(0.2, 1.05, distance(point, rope_anchor));

	float time = TIME + ripple_phase;
	float billow = sin(dot(point, vec2(0.95, 1.15)) + time * 2.0);
	float flutter = sin(dot(point, vec2(1.7, 2.1)) + time * 3.3);
	float gust = 0.78 + 0.22 * sin(time * 0.85);

	return ripple_strength * ripple_exposure * below_yard * away_from_rope * gust
		* (0.72 * billow + 0.28 * flutter);
}

void vertex() {
	if (ripple_exposure > 0.0 && ripple_strength > 0.0) {
		vec2 point = VERTEX.xy;
		float depth = ripple_depth(point);
		VERTEX.z += depth;

		// Tilt the existing face normals to follow the displaced surface.
		const float sample_distance = 0.025;
		vec2 slope = (vec2(
			ripple_depth(point + vec2(sample_distance, 0.0)),
			ripple_depth(point + vec2(0.0, sample_distance))
		) - depth) / sample_distance;
		NORMAL = normalize(vec3(NORMAL.xy - NORMAL.z * slope, NORMAL.z));
	}
}

void fragment() {
	ALBEDO = texture(palette, UV).rgb;
	ROUGHNESS = 0.86;
}
