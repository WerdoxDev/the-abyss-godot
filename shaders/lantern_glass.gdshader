shader_type spatial;

uniform sampler2D palette : source_color, filter_nearest, repeat_disable;
instance uniform float flame_intensity = 1.0;

varying vec3 local_position;

void vertex() {
	local_position = VERTEX;
}

void fragment() {
	vec3 palette_color = texture(palette, UV).rgb;
	ALBEDO = palette_color;
	ROUGHNESS = 0.86;

	// The glass and brass cap share the palette's gold region. Only the panes sit below the cap.
	float glass = step(0.9, UV.x) * (1.0 - step(1.125, local_position.y));
	float flame_distance = distance(local_position, vec3(0.125, 0.625, -0.125));
	float glow = 1.0 - smoothstep(0.25, 0.6, flame_distance);
	vec3 glass_emission = palette_color * glass * mix(0.65, 1.65, glow);

	float frame_fill = (1.0 - glass) * (1.0 - smoothstep(0.35, 0.8, flame_distance));
	vec3 frame_emission = palette_color * vec3(1.0, 0.7, 0.45) * frame_fill * 0.3;
	EMISSION = (glass_emission + frame_emission) * flame_intensity;
}
