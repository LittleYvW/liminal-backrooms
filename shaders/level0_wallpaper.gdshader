shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

group_uniforms pbr_maps;
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D roughness_tex : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ao_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;

group_uniforms surface_tuning;
uniform vec3 albedo_tint : source_color = vec3(0.98, 0.96, 0.90);
uniform float normal_strength : hint_range(0.0, 2.5) = 1.05;
uniform float roughness_scale : hint_range(0.2, 1.5) = 1.0;
uniform float ao_strength : hint_range(0.0, 1.0) = 0.75;
uniform float ceiling_height : hint_range(2.0, 4.5) = 2.80;
uniform float story_height : hint_range(2.5, 6.0) = 3.60;
uniform bool use_story_modulo = false;
uniform bool has_baseboard = true;

// Zero keeps the kit UVs. Cut-to-length runs specify the print width in metres.
instance uniform float paper_width_m = 0.0;
instance uniform float print_contrast = 1.0;

group_uniforms world_weathering;
uniform float macro_variation_strength : hint_range(0.0, 0.4) = 0.14;
uniform float floor_damp_height : hint_range(0.1, 1.2) = 0.48;
uniform float floor_damp_strength : hint_range(0.0, 0.6) = 0.24;
uniform float ceiling_patina_strength : hint_range(0.0, 0.4) = 0.12;
uniform float water_stain_strength : hint_range(0.0, 0.5) = 0.18;

varying vec3 v_world_pos;

float hash31(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float noise3d(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);

	float n000 = hash31(i + vec3(0.0, 0.0, 0.0));
	float n100 = hash31(i + vec3(1.0, 0.0, 0.0));
	float n010 = hash31(i + vec3(0.0, 1.0, 0.0));
	float n110 = hash31(i + vec3(1.0, 1.0, 0.0));
	float n001 = hash31(i + vec3(0.0, 0.0, 1.0));
	float n101 = hash31(i + vec3(1.0, 0.0, 1.0));
	float n011 = hash31(i + vec3(0.0, 1.0, 1.0));
	float n111 = hash31(i + vec3(1.0, 1.0, 1.0));

	float nx00 = mix(n000, n100, f.x);
	float nx10 = mix(n010, n110, f.x);
	float nx01 = mix(n001, n101, f.x);
	float nx11 = mix(n011, n111, f.x);
	float nxy0 = mix(nx00, nx10, f.y);
	float nxy1 = mix(nx01, nx11, f.y);
	return mix(nxy0, nxy1, f.z);
}

float fbm3d(vec3 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		v += a * noise3d(p);
		p = p * 2.03 + vec3(17.1, 31.7, 11.3);
		a *= 0.5;
	}
	return v;
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	if (paper_width_m > 0.0) {
		// On an axis-aligned wall only one horizontal coordinate changes.
		UV = vec2((v_world_pos.x + v_world_pos.z) / paper_width_m, -v_world_pos.y / 1.2);
	}
}

void fragment() {
	vec3 print_color = texture(albedo_tex, UV).rgb;
	// Preserve the yellow stock while bringing out the fine printed lines.
	vec3 base_albedo = mix(vec3(0.47, 0.40, 0.17), print_color, print_contrast) * albedo_tint;
	float base_rough = texture(roughness_tex, UV).r * roughness_scale;
	float base_ao = mix(1.0, texture(ao_tex, UV).r, ao_strength);

	// Story-local height so capillary dampness & ceiling patina work identically on every multi-story floor
	float local_y = use_story_modulo ? mod(v_world_pos.y, story_height) : v_world_pos.y;

	// Macro world-space variation breaks any modular wall tiling across infinite rooms
	float macro_a = fbm3d(v_world_pos * 0.26 + vec3(1.4, 0.3, 2.7));
	float macro_b = fbm3d(v_world_pos * 0.68 + vec3(8.2, 4.1, 3.9));
	float macro_shift = (macro_a - 0.5) * 2.0;

	vec3 aged_warm = vec3(0.75, 0.66, 0.39);
	vec3 aged_olive = vec3(0.61, 0.60, 0.36);
	vec3 macro_tint = mix(aged_olive, aged_warm, clamp(macro_b * 1.15, 0.0, 1.0));
	base_albedo = mix(base_albedo, base_albedo * (macro_tint * 1.38), macro_variation_strength * abs(macro_shift));
	base_albedo *= (1.0 + macro_shift * (macro_variation_strength * 0.55));

	// Capillary rising damp from the damp Berber carpet
	float damp_noise = fbm3d(vec3(v_world_pos.x * 0.9, local_y * 1.6, v_world_pos.z * 0.9) + vec3(5.3, 0.0, 9.1));
	float damp_edge = floor_damp_height * (0.55 + 0.95 * damp_noise);
	float floor_damp = 1.0 - smoothstep(has_baseboard ? 0.08 : 0.01, max(0.14, damp_edge), local_y);
	if (has_baseboard) {
		floor_damp *= smoothstep(0.05, 0.11, local_y);
	}
	// Physical carpet-pile tuck shadow crease right at y=0..6cm where OG wallpaper meets damp Berber carpet
	float carpet_crease = has_baseboard
		? (1.0 - smoothstep(0.08, 0.135, local_y)) * smoothstep(0.05, 0.095, local_y) * 0.14
		: (1.0 - smoothstep(0.0, 0.060, local_y)) * 0.42;

	// Subtle irregular mid-wall water/humidity patina patches
	float blotch_n = fbm3d(v_world_pos * vec3(0.45, 0.32, 0.45) + vec3(23.0, 7.0, 14.0));
	float blotch = smoothstep(0.62, 0.84, blotch_n) * water_stain_strength;

	// Subtle upper ceiling dust/air-current darkening (bounded within active ceiling range so stairwell slabs stay clean)
	float ceil_patina = smoothstep(ceiling_height - 0.26, ceiling_height, local_y)
		* (1.0 - smoothstep(ceiling_height + 0.04, ceiling_height + 0.15, local_y))
		* (0.65 + 0.35 * macro_b) * ceiling_patina_strength;

	float total_damp = clamp(floor_damp * floor_damp_strength + blotch * 0.65, 0.0, 0.65);
	vec3 damp_color_mult = mix(vec3(1.0), vec3(0.70, 0.66, 0.53), total_damp);
	base_albedo *= damp_color_mult;
	base_albedo *= (1.0 - ceil_patina);
	base_albedo *= (1.0 - carpet_crease);

	ALBEDO = clamp(base_albedo, vec3(0.03), vec3(0.95));
	NORMAL_MAP = texture(normal_tex, UV).rgb;
	NORMAL_MAP_DEPTH = normal_strength;
	ROUGHNESS = clamp(base_rough - total_damp * 0.18 + ceil_patina * 0.12, 0.48, 0.97);
	SPECULAR = mix(0.32, 0.46, total_damp);
	AO = clamp(base_ao * (1.0 - ceil_patina * 0.35) * (1.0 - carpet_crease * 0.6), 0.2, 1.0);
	AO_LIGHT_AFFECT = 0.22;
}
