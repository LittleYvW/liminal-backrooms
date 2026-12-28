shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

group_uniforms pbr_maps;
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D roughness_tex : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ao_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D organic_mask_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;

group_uniforms surface_tuning;
uniform float tile_meters : hint_range(0.4, 3.0) = 1.20;
uniform vec3 albedo_tint : source_color = vec3(0.96, 0.93, 0.88);
uniform float normal_strength : hint_range(0.0, 2.5) = 1.05;
uniform float ao_strength : hint_range(0.0, 1.0) = 0.80;
uniform float story_height : hint_range(2.5, 6.0) = 3.60;

group_uniforms dampness;
uniform float damp_coverage : hint_range(0.0, 1.0) = 0.46;
uniform float damp_darken : hint_range(0.0, 0.65) = 0.33;
uniform float wet_roughness_min : hint_range(0.20, 0.70) = 0.28;
uniform float wet_roughness_max : hint_range(0.35, 0.85) = 0.50;
uniform float wear_variation : hint_range(0.0, 0.35) = 0.16;
uniform float regional_drift : hint_range(0.0, 0.25) = 0.09;

varying vec3 v_world_pos;
varying vec3 v_world_normal;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	// Seamless world-space carpet projection: XZ on floors/treads/landings, vertical wrap on stair risers
	vec2 wp = v_world_pos.xz;
	vec3 an = abs(v_world_normal);
	vec2 riser_uv = (an.x > an.z) ? vec2(v_world_pos.z, v_world_pos.y) : vec2(v_world_pos.x, v_world_pos.y);
	vec2 world_uv = (an.y > 0.55) ? (wp / tile_meters) : (riser_uv / tile_meters);

	// Screen-space footprint & view-angle anti-moire terms (eliminates shimmer when walking at grazing angles!)
	float cam_dist = length(CAMERA_POSITION_WORLD - v_world_pos);
	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float dist_fade = 1.0 - smoothstep(1.8, 6.8, cam_dist);
	float angle_fade = smoothstep(0.14, 0.52, ndv);
	float micro_detail_weight = clamp(dist_fade * angle_fade, 0.15, 1.0);

	// Gentle mip bias at shallow grazing angles prevents any high-frequency carpet texture aliasing
	float uv_footprint = max(length(dFdx(world_uv)), length(dFdy(world_uv)));
	float grazing_lod_bias = clamp((1.0 - angle_fade) * 0.95 + smoothstep(0.002, 0.015, uv_footprint) * 0.6, 0.0, 1.6);

	vec3 base_albedo = texture(albedo_tex, world_uv, grazing_lod_bias).rgb * albedo_tint;
	float dry_rough = texture(roughness_tex, world_uv, grazing_lod_bias).r;
	float base_ao = mix(1.0, texture(ao_tex, world_uv, grazing_lod_bias).r, ao_strength * mix(0.45, 1.0, micro_detail_weight));

	// Per-floor offset keeps dampness patterns unique across vertical floors
	float floor_idx = floor((v_world_pos.y + 0.5) / story_height);
	vec2 floor_off = vec2(floor_idx * 0.371, floor_idx * 0.619);

	// Dual co-prime rotated hardware-filtered world-space organic masks (silky smooth, infinite non-tiling!)
	mat2 rot_a = mat2(vec2(0.866, 0.5), vec2(-0.5, 0.866));
	vec3 mask_a = texture(organic_mask_tex, wp / 7.3 + vec2(0.17, 0.43) + floor_off).rgb;
	vec3 mask_b = texture(organic_mask_tex, (rot_a * wp) / 11.7 + vec2(0.61, 0.29) - floor_off * 0.7).rgb;
	// Ultra-low-frequency regional carpet shading drift across miles of seamless Berber carpeting
	vec3 mask_region = texture(organic_mask_tex, wp / 39.0 + vec2(0.09, 0.77) + floor_off * 0.4).rgb;

	float damp_field = mask_a.r * 0.55 + mask_b.r * 0.30 + mask_a.g * 0.15;
	float damp_detail = mask_a.b * 0.60 + mask_b.g * 0.40;

	// Subtle regional wetness & tonal drift
	float local_cov = clamp(damp_coverage + (mask_region.g - 0.5) * 0.14, 0.15, 0.82);
	float threshold = mix(0.76, 0.46, local_cov);
	float damp_body = smoothstep(threshold, threshold + 0.26, damp_field);
	float wet_core = smoothstep(threshold + 0.08, threshold + 0.30, damp_field + (damp_detail - 0.5) * 0.12);

	// Subtle macro foot-traffic & regional age discoloration across the infinite level
	float wear = (mask_b.r * 0.6 + mask_a.g * 0.4 - 0.5) * 2.0;
	base_albedo *= (1.0 + wear * wear_variation);
	vec3 region_tint = mix(vec3(0.94, 0.96, 0.90), vec3(1.06, 1.01, 0.94), mask_region.r);
	base_albedo *= mix(vec3(1.0), region_tint, regional_drift * 2.0);

	// Physical damp tight-knit Berber carpet response: soft absorption darkening + velvet-damp sheen
	vec3 damp_albedo = base_albedo * mix(
		vec3(1.0),
		vec3(1.0 - damp_darken, 1.0 - damp_darken * 1.04, 1.0 - damp_darken * 1.14),
		damp_body
	);

	float wet_rough_target = mix(wet_roughness_max, wet_roughness_min, clamp(wet_core * (0.78 + 0.30 * damp_detail), 0.0, 1.0));
	float final_rough = mix(dry_rough, wet_rough_target, clamp(damp_body * 0.50 + wet_core * 0.50, 0.0, 1.0));

	// Geometric specular AA: softly raises minimum roughness when pixel covers many carpet tufts
	float spec_aa_boost = clamp(uv_footprint * 8.0, 0.0, 0.12);

	ALBEDO = clamp(damp_albedo, vec3(0.02), vec3(0.85));
	NORMAL_MAP = texture(normal_tex, world_uv, grazing_lod_bias).rgb;
	NORMAL_MAP_DEPTH = mix(normal_strength, normal_strength * 0.68, wet_core) * micro_detail_weight;
	ROUGHNESS = clamp(final_rough + spec_aa_boost, 0.42, 0.98);
	SPECULAR = mix(0.24, 0.40, wet_core);
	AO = base_ao;
	AO_LIGHT_AFFECT = 0.30;
}
