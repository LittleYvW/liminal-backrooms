shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

group_uniforms diffuser_maps;
uniform sampler2D area_lum_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D prism_normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D prism_rough_tex : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;

group_uniforms fluorescent_state;
uniform bool is_lit = true;
uniform vec3 lit_tint : source_color = vec3(1.0, 0.985, 0.885);
uniform float emission_strength : hint_range(0.0, 16.0) = 5.4;
uniform vec2 prism_tiling = vec2(3.0, 6.0);

// Per-instance ballast flicker & subtle aging color drift (zero extra material instances!)
instance uniform float inst_flicker : hint_range(0.0, 1.5) = 1.0;
instance uniform vec3 inst_tint_mult = vec3(1.0, 1.0, 1.0);

void fragment() {
	vec2 prism_uv = UV * prism_tiling;
	vec3 tube_profile = texture(area_lum_tex, UV).rgb;
	float prism_rough = texture(prism_rough_tex, prism_uv).r;

	NORMAL_MAP = texture(prism_normal_tex, prism_uv).rgb;
	NORMAL_MAP_DEPTH = 1.15;

	if (is_lit) {
		// Subtle grazing falloff mimics light traveling through recessed K-12 prismatic acrylic
		// while preserving bright creamy-white OG fluorescent rectangles with soft warm rim falloff
		float ndv = clamp(dot(NORMAL, VIEW), 0.0001, 1.0);
		float acrylic_angle = mix(0.84, 1.0, pow(ndv, 0.32));
		float active_power = clamp(inst_flicker, 0.0, 1.5);

		// Subtle warm falloff where the recessed acrylic meets the inner troffer bezel lip
		float edge_u = min(UV.x, 1.0 - UV.x);
		float edge_v = min(UV.y, 1.0 - UV.y);
		float rim_soft = smoothstep(0.0, 0.032, edge_u) * smoothstep(0.0, 0.022, edge_v);
		vec3 rim_tint = mix(vec3(1.0, 0.94, 0.78), vec3(1.0), rim_soft);
		float rim_mult = mix(0.76, 1.0, rim_soft);

		ALBEDO = mix(vec3(0.42, 0.41, 0.35), vec3(0.98, 0.97, 0.89), clamp(active_power, 0.0, 1.0));
		ROUGHNESS = clamp(prism_rough * 0.9, 0.16, 0.42);
		SPECULAR = 0.55;
		EMISSION = tube_profile * lit_tint * rim_tint * inst_tint_mult * emission_strength * acrylic_angle * rim_mult * active_power;
	} else {
		// Dead/unlit fluorescent troffer in shadow alcove: dusty frosted acrylic catching room bounce
		ALBEDO = vec3(0.46, 0.45, 0.39);
		ROUGHNESS = clamp(prism_rough * 1.12, 0.24, 0.52);
		SPECULAR = 0.58;
		EMISSION = vec3(0.0);
	}
}
