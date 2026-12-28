shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Ultra-rare Backrooms Level 0 "Flickering Wall" anomaly (Exit to Level 1 visual cue).
// Restrained photographic surface-instability: intermittent subtle micro-phase shudder,
// faint desaturated luminance dip, and uncanny specular/albedo shimmer—zero neon glitch art.

group_uniforms pbr_maps;
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D roughness_tex : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ao_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;

group_uniforms surface_tuning;
uniform vec3 albedo_tint : source_color = vec3(0.95, 0.94, 0.89);
uniform float normal_strength : hint_range(0.0, 2.5) = 1.08;
uniform float ao_strength : hint_range(0.0, 1.0) = 0.78;
uniform float ceiling_height : hint_range(2.0, 4.5) = 2.80;
uniform float story_height : hint_range(2.5, 6.0) = 3.60;

varying vec3 v_world_pos;

float hash11(float p) {
	p = fract(p * 0.1031);
	p *= p + 33.33;
	p *= p + p;
	return fract(p);
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float local_y = mod(v_world_pos.y, story_height);

	// Intermittent eerie flicker envelope: calm most moments, with irregular 0.15-0.45s shudder bursts
	float slow_phase = sin(TIME * 0.73) * 0.5 + 0.5;
	float burst_gate = smoothstep(0.68, 0.92, slow_phase);
	float step_t = floor(TIME * 22.0);
	float micro_jitter = hash11(step_t + floor(local_y * 14.0) * 0.17);
	float flicker_pulse = burst_gate * smoothstep(0.42, 0.95, micro_jitter);

	// Subtle uncanny horizontal micro-displacement along wall plane (at most ~3-6mm)
	float band = sin(local_y * 28.0 + TIME * 19.0) * sin(local_y * 7.5 - TIME * 5.2);
	vec2 uv_shifted = UV + vec2(band * 0.0045 * flicker_pulse, 0.0);

	vec3 base_albedo = texture(albedo_tex, uv_shifted).rgb * albedo_tint;
	float base_rough = texture(roughness_tex, uv_shifted).r;
	float base_ao = mix(1.0, texture(ao_tex, uv_shifted).r, ao_strength);

	// Faint concrete-grey Level 1 bleed-through & dimming during shimmer pulses
	float luma = dot(base_albedo, vec3(0.299, 0.587, 0.114));
	vec3 concrete_bleed = vec3(luma * 0.62, luma * 0.64, luma * 0.66);
	base_albedo = mix(base_albedo, concrete_bleed, flicker_pulse * 0.48);

	// Carpet-contact damp darkening at wall base
	float floor_damp = 1.0 - smoothstep(0.01, 0.44, local_y);
	base_albedo *= mix(vec3(1.0), vec3(0.72, 0.69, 0.58), floor_damp * 0.25);

	// Subtle cool-pale ghost rim during peak pulse (barely above ambient—never glowing neon)
	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float edge_shimmer = pow(max(1.0 - ndv, 0.0001), 2.2) * flicker_pulse * 0.12;

	ALBEDO = clamp(base_albedo, vec3(0.03), vec3(0.95));
	NORMAL_MAP = texture(normal_tex, uv_shifted).rgb;
	NORMAL_MAP_DEPTH = normal_strength;
	ROUGHNESS = clamp(base_rough - flicker_pulse * 0.16, 0.40, 0.97);
	SPECULAR = mix(0.32, 0.52, flicker_pulse);
	AO = base_ao;
	AO_LIGHT_AFFECT = 0.22;
	EMISSION = vec3(0.42, 0.44, 0.40) * (edge_shimmer + flicker_pulse * 0.035);
}
