shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

group_uniforms diffuser_maps;
uniform sampler2D area_lum_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D prism_normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D prism_rough_tex : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;

group_uniforms fluorescent_state;
uniform bool is_lit = true;
uniform vec3 lit_tint : source_color = vec3(0.98, 0.985, 0.80);
uniform float emission_strength : hint_range(0.0, 16.0) = 6.2;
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
		// Subtle grazing falloff mimics light traveling through recessed prismatic acrylic
		// while preserving crisp bright white fluorescent panels at grazing room angles (OGLevel0.jpg)
		float ndv = clamp(dot(NORMAL, VIEW), 0.0001, 1.0);
		float acrylic_angle = mix(0.86, 1.0, pow(ndv, 0.35));
		float active_power = clamp(inst_flicker, 0.0, 1.5);

		ALBEDO = mix(vec3(0.38, 0.37, 0.31), vec3(0.96, 0.97, 0.90), clamp(active_power, 0.0, 1.0));
		ROUGHNESS = clamp(prism_rough * 0.9, 0.16, 0.42);
		SPECULAR = 0.55;
		EMISSION = tube_profile * lit_tint * inst_tint_mult * emission_strength * acrylic_angle * active_power;
	} else {
		// Dead/unlit fluorescent troffer in shadow alcove: dark frosted acrylic catching bounce light
		ALBEDO = vec3(0.36, 0.35, 0.30);
		ROUGHNESS = clamp(prism_rough * 1.15, 0.22, 0.52);
		SPECULAR = 0.62;
		EMISSION = vec3(0.0);
	}
}
