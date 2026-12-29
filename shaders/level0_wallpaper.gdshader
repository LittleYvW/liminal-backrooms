shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

group_uniforms pbr_maps;
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D roughness_tex : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ao_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D organic_mask_tex : hint_default_white, filter_linear_mipmap, repeat_enable;

group_uniforms surface_tuning;
uniform vec3 albedo_tint : source_color = vec3(0.98, 0.96, 0.90);
uniform float normal_strength : hint_range(0.0, 2.5) = 1.05;
uniform float roughness_scale : hint_range(0.2, 1.5) = 1.0;
uniform float ao_strength : hint_range(0.0, 1.0) = 0.75;
uniform float ceiling_height : hint_range(2.0, 4.5) = 2.80;
uniform float story_height : hint_range(2.5, 6.0) = 3.60;
uniform bool use_story_modulo = false;
uniform bool has_baseboard = true;

// Cut panels use a common repeat in metres, including the exposed endcaps.
// Zero keeps the modular kit UVs and the original material response.
instance uniform vec2 paper_size_m = vec2(0.0);
instance uniform float print_contrast = 1.0;
instance uniform vec3 paper_tint = vec3(1.0);
// Linear tint (RGB) and specular scale (A) of a matte endcap return.
instance uniform vec4 edge_finish = vec4(1.0);
instance uniform bool chevron_print = false;

group_uniforms world_weathering;
uniform float macro_variation_strength : hint_range(0.0, 0.4) = 0.14;
uniform float floor_damp_height : hint_range(0.1, 1.2) = 0.48;
uniform float floor_damp_strength : hint_range(0.0, 0.6) = 0.24;
uniform float ceiling_patina_strength : hint_range(0.0, 0.4) = 0.12;
uniform float water_stain_strength : hint_range(0.0, 0.5) = 0.18;

varying vec3 v_world_pos;
varying vec4 v_paper_finish;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_paper_finish = vec4(paper_tint, 1.0) * mix(vec4(1.0), edge_finish, abs(NORMAL.x));
	if (paper_size_m.x > 0.0 && paper_size_m.y > 0.0) {
		// On an axis-aligned wall only one horizontal coordinate changes.
		UV = vec2(v_world_pos.x + v_world_pos.z, -v_world_pos.y) / paper_size_m;
	}
}

// Printed on the same embossed vinyl as the plain rolls. The two offset
// chevrons repeat every 94 x 281 mm, with four beads along each margin.
float chevron_ink(vec2 metres) {
	vec2 repeat_uv = metres * vec2(10.62, 3.56) + vec2(1.056, 0.832);
	vec2 footprint = fwidth(repeat_uv);
	float u = abs(fract(repeat_uv.x) - 0.5);
	float v = fract(repeat_uv.y + 0.5 * floor(repeat_uv.x));
	float edge = 0.5 * (footprint.y + 0.44 * footprint.x);
	float diagonal = v - u * 0.44;
	float broad = 1.0 - smoothstep(0.023, 0.050 + edge, abs(diagonal - 0.165));
	float fine = 1.0 - smoothstep(0.004, 0.020 + edge, abs(diagonal - 0.33));
	float arrows = (broad + 0.72 * fine) * (1.0 - smoothstep(0.20, 0.30, u));
	float rail = 1.0 - smoothstep(0.008, 0.028 + footprint.x * 0.5, abs(u - 0.37));
	vec2 bead = vec2(0.5 - u, (fract(v * 4.0 + 0.15) - 0.5) * 0.51);
	float beads = 1.0 - smoothstep(0.046, 0.12 + edge, length(bead));
	float ink = min(1.0, arrows + 0.74 * rail + beads);
	return mix(ink, 0.3, smoothstep(0.08, 0.23, max(footprint.x, footprint.y)));
}

void fragment() {
	vec3 print_color = texture(albedo_tex, UV).rgb;
	if (chevron_print) {
		float ink = chevron_ink(vec2(v_world_pos.x + v_world_pos.z, -v_world_pos.y));
		print_color *= mix(vec3(1.0), vec3(0.704, 0.693, 0.707), ink);
	}
	// Preserve the yellow stock while bringing out the fine printed lines.
	vec3 base_albedo = mix(vec3(0.47, 0.40, 0.17), print_color, print_contrast) * albedo_tint * v_paper_finish.rgb;
	float base_rough = texture(roughness_tex, UV).r * roughness_scale;
	float base_ao = mix(1.0, texture(ao_tex, UV).r, ao_strength);

	// Story-local height so capillary dampness & ceiling patina work identically on every multi-story floor
	float local_y = use_story_modulo ? mod(v_world_pos.y, story_height) : v_world_pos.y;
	float floor_idx = use_story_modulo ? floor((v_world_pos.y + 0.5) / story_height) : 0.0;

	// Dual co-prime rotated hardware-filtered world-space organic masks (replaces 128-hash 3D FBM!)
	vec2 wall_p = vec2(
		v_world_pos.x + v_world_pos.z + (v_world_pos.x - v_world_pos.z) * 0.37 + floor_idx * 4.13,
		local_y + floor_idx * 2.71
	);
	vec3 om1 = texture(organic_mask_tex, wall_p / 11.5 + vec2(0.13, 0.27)).rgb;
	vec2 rot_p = vec2(wall_p.x * 0.866 - wall_p.y * 0.5, wall_p.x * 0.5 + wall_p.y * 0.866);
	vec3 om2 = texture(organic_mask_tex, rot_p / 7.3 + vec2(0.59, 0.41)).rgb;

	float macro_a = om1.r * 0.70 + om2.r * 0.30;
	float macro_b = om1.g * 0.65 + om2.g * 0.35;
	float macro_shift = (macro_a - 0.5) * 2.0;

	vec3 aged_warm = vec3(0.75, 0.66, 0.39);
	vec3 aged_olive = vec3(0.61, 0.60, 0.36);
	vec3 macro_tint = mix(aged_olive, aged_warm, clamp(macro_b * 1.15, 0.0, 1.0));
	base_albedo = mix(base_albedo, base_albedo * (macro_tint * 1.38), macro_variation_strength * abs(macro_shift));
	base_albedo *= (1.0 + macro_shift * (macro_variation_strength * 0.55));

	// Capillary rising damp from the damp Berber carpet
	float damp_noise = om1.g * 0.45 + om1.b * 0.25 + om2.b * 0.30;
	float damp_edge = floor_damp_height * (0.55 + 0.95 * damp_noise);
	float floor_damp = 1.0 - smoothstep(has_baseboard ? 0.08 : 0.01, max(0.14, damp_edge), local_y);
	if (has_baseboard) {
		floor_damp *= smoothstep(0.05, 0.11, local_y);
	}
	// Subtle physical carpet-pile tuck shadow crease right at y=0..3cm (matches real multi-bounce OG wall bottoms)
	float carpet_crease = has_baseboard
		? (1.0 - smoothstep(0.08, 0.135, local_y)) * smoothstep(0.05, 0.095, local_y) * 0.10
		: (1.0 - smoothstep(0.0, 0.030, local_y)) * 0.16;

	// Subtle irregular mid-wall water/humidity patina patches
	float blotch_n = om2.r * 0.65 + om2.g * 0.35;
	float blotch = smoothstep(0.62, 0.84, blotch_n) * water_stain_strength;

	// Subtle upper ceiling dust/air-current darkening (bounded within active ceiling range so stairwell slabs stay clean)
	float ceil_patina = smoothstep(ceiling_height - 0.26, ceiling_height, local_y)
		* (1.0 - smoothstep(ceiling_height + 0.04, ceiling_height + 0.15, local_y))
		* (0.65 + 0.35 * macro_b) * ceiling_patina_strength;

	float total_damp = clamp(floor_damp * floor_damp_strength * 0.72 + blotch * 0.65, 0.0, 0.58);
	vec3 damp_color_mult = mix(vec3(1.0), vec3(0.75, 0.70, 0.56), total_damp);
	base_albedo *= damp_color_mult;
	base_albedo *= (1.0 - ceil_patina);
	base_albedo *= (1.0 - carpet_crease);

	ALBEDO = clamp(base_albedo, vec3(0.03), vec3(0.95));
	NORMAL_MAP = texture(normal_tex, UV).rgb;
	NORMAL_MAP_DEPTH = normal_strength;
	ROUGHNESS = clamp(base_rough - total_damp * 0.18 + ceil_patina * 0.12, 0.48, 0.97);
	ROUGHNESS = min(1.0, ROUGHNESS + (1.0 - v_paper_finish.a) * 0.30);
	SPECULAR = mix(0.32, 0.46, total_damp) * v_paper_finish.a;
	AO = clamp(base_ao * (1.0 - ceil_patina * 0.35) * (1.0 - carpet_crease * 0.35), 0.25, 1.0);
	AO_LIGHT_AFFECT = 0.22;
}
