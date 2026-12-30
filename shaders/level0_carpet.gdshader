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
uniform vec3 albedo_tint : source_color = vec3(1.0, 0.99, 0.93);
uniform float normal_strength : hint_range(0.0, 2.5) = 1.15;
uniform float ao_strength : hint_range(0.0, 1.0) = 0.72;
uniform float pile_grazing_lift : hint_range(0.0, 0.35) = 0.14;
uniform float story_height : hint_range(2.5, 6.0) = 3.60;

group_uniforms dampness;
uniform float damp_coverage : hint_range(0.0, 1.0) = 0.42;
uniform float damp_darken : hint_range(0.0, 0.65) = 0.28;
uniform float wet_roughness_min : hint_range(0.20, 0.98) = 0.52;
uniform float wet_roughness_max : hint_range(0.35, 0.99) = 0.74;
uniform vec2 damp_phase_offset = vec2(0.58594, 0.64844);
uniform float wear_variation : hint_range(0.0, 0.35) = 0.11;
uniform float regional_drift : hint_range(0.0, 0.25) = 0.06;

// Optional world XZ centre and radius in metres. The other surfaces in
// ArchVisualMesh use instance slots 0–4 for wallpaper.
instance uniform vec3 damp_patch : instance_index(5) = vec3(0.0);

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

	// Restrained screen-space footprint & angle anti-moire (preserves dry midground carpet grain without shimmer)
	float cam_dist = length(CAMERA_POSITION_WORLD - v_world_pos);
	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float dist_fade = 1.0 - smoothstep(3.0, 12.5, cam_dist);
	float angle_fade = smoothstep(0.10, 0.48, ndv);
	float micro_detail_weight = clamp(dist_fade * mix(0.45, 1.0, angle_fade), 0.28, 1.0);

	float uv_footprint = max(length(dFdx(world_uv)), length(dFdy(world_uv)));
	float grazing_lod_bias = clamp((1.0 - angle_fade) * 0.30 + smoothstep(0.004, 0.022, uv_footprint) * 0.30, 0.0, 0.65);

	vec3 base_albedo = texture(albedo_tex, world_uv, grazing_lod_bias).rgb * albedo_tint;
	float dry_rough = texture(roughness_tex, world_uv, grazing_lod_bias).r;
	float raw_ao = texture(ao_tex, world_uv, grazing_lod_bias).r;
	float base_ao = mix(1.0, raw_ao, ao_strength * mix(0.60, 1.0, micro_detail_weight));
	// Fold subtle tuft micro-AO into albedo so commercial dry fiber stipple stays readable across midground
	base_albedo *= mix(1.0, raw_ao, 0.22 * mix(0.70, 1.0, micro_detail_weight));

	// Per-floor offset keeps macro wear & sparse dampness unique across vertical floors
	float floor_idx = floor((v_world_pos.y + 0.5) / story_height);
	vec2 floor_off = vec2(floor_idx * 0.371, floor_idx * 0.619);

	// Domain-warped & anisotropically stretched co-prime organic masks (seamless broadloom, zero circular blobs!)
	mat2 rot_a = mat2(vec2(0.866, 0.5), vec2(-0.5, 0.866));
	mat2 rot_b = mat2(vec2(0.643, -0.766), vec2(0.766, 0.643));

	vec3 mask_warp = texture(organic_mask_tex, (rot_a * wp) / 17.5 + vec2(0.61, 0.29) + damp_phase_offset * 0.35 - floor_off * 0.7).rgb;
	vec2 warp_off = (mask_warp.rg - 0.5) * 2.8;

	vec3 mask_damp = texture(organic_mask_tex, (wp + warp_off) / 13.2 + damp_phase_offset + floor_off).rgb;
	// Subtle elongated commercial foot-traffic & pile-direction nap bands (two crossed non-grid angles)
	vec2 nap_uv_a = (rot_a * wp) * vec2(1.0 / 16.5, 1.0 / 6.2) + vec2(0.31, 0.19) + floor_off * 0.5;
	vec2 nap_uv_b = (rot_b * wp) * vec2(1.0 / 12.8, 1.0 / 5.4) + vec2(0.73, 0.52) - floor_off * 0.4;
	float nap_a = texture(organic_mask_tex, nap_uv_a).g;
	float nap_b = texture(organic_mask_tex, nap_uv_b).b;
	// Ultra-low-frequency regional carpet shading drift across the infinite level
	vec3 mask_region = texture(organic_mask_tex, wp / 41.0 + vec2(0.09, 0.77) + floor_off * 0.4).rgb;

	float damp_field = mask_damp.r * 0.56 + mask_damp.g * 0.28 + mask_warp.b * 0.16;
	float damp_detail = mask_damp.b * 0.58 + mask_warp.g * 0.42;

	// Wet pile wicks out from the partition. A thin film collects farther
	// into the aisle, crossing the chunk boundary in world coordinates.
	float film = 0.0;
	float falloff = 0.0;
	if (damp_patch.z > 0.0) {
		vec2 local = wp - damp_patch.xy;
		falloff = 1.0 - smoothstep(0.5 * damp_patch.z, damp_patch.z, length(local - vec2(0.85, -0.56)));
		vec2 wick = local + warp_off * 0.35;
		vec2 pool = wick - vec2(1.8, -1.65);
		wick.y -= 0.34 * max(wick.x, 0.0);
		wick.x *= wick.x < 0.0 ? 0.85 : 0.13;
		float streak = 1.0 - smoothstep(0.05, 1.0, length(wick / vec2(1.0, 2.14)));

		pool.y -= 0.12 * pool.x;
		float radius = length(pool / vec2(2.15, 1.60));
		float soaked = 1.0 - smoothstep(0.96, 1.70, radius);
		float edge = radius - 0.86 * (damp_detail - 0.5) - 0.34 * (nap_b - 0.5);
		film = falloff * (1.0 - smoothstep(0.25, 1.0, edge));
		float moisture = 0.54 + max(0.27 * streak, 0.19 * soaked) + 0.17 * (damp_field - 0.55);
		damp_field = mix(damp_field, moisture, falloff);
	}

	// Two-tier sparse physical moisture model (~72% dry matte carpet, ~28% organic damp zones with soaked cores)
	float local_cov = clamp(damp_coverage + (mask_region.g - 0.5) * 0.10, 0.14, 0.62);
	float threshold = mix(0.74, 0.56, local_cov);
	float damp_apron = smoothstep(threshold - 0.09, threshold + 0.14, damp_field);
	float wet_core = smoothstep(threshold - 0.03, threshold + 0.22, damp_field + (damp_detail - 0.5) * 0.14);
	float damp_total = clamp(damp_apron * 0.44 + wet_core * 0.56, 0.0, 1.0);

	// At grazing angles the surface reflection masks absorption in the pile.
	// Keep the saturated fringe darker and softer than the film.
	float grazing = 1.0 - ndv;
	damp_total *= 1.0 - film * grazing * grazing;
	float sheen = max(wet_core * (1.0 - 0.55 * falloff), film);
	float wet_sheen_mask = sheen * sheen;
	wet_core = max(wet_core, film);

	// Restrained foot-traffic, pile-nap & regional tonal wear across seamless broadloom carpet
	float traffic_nap = ((nap_a * 0.58 + nap_b * 0.42) - 0.5) * 2.0;
	float broad_wear = (mask_warp.r * 0.65 + mask_damp.g * 0.35 - 0.5) * 2.0;
	base_albedo *= (1.0 + (traffic_nap * 0.62 + broad_wear * 0.38) * wear_variation);
	vec3 region_tint = mix(vec3(0.96, 0.98, 0.94), vec3(1.04, 1.01, 0.96), mask_region.r);
	base_albedo *= mix(vec3(1.0), region_tint, regional_drift * 1.6);

	// Authentic wet tan-carpet optical absorption: darkens & shifts slightly cooler olive-greyish-brown in soaked cores
	vec3 damp_albedo = base_albedo * mix(
		vec3(1.0),
		vec3(1.0 - damp_darken * 1.12, 1.0 - damp_darken * 1.00, 1.0 - damp_darken * 0.92),
		damp_total
	);

	// Dry short-pile grazing scatter (suppressed in damp matted cores so dry/wet contrast reads photographically at grazing distance!)
	float is_horizontal = smoothstep(0.45, 0.85, an.y);
	float dry_pile_scatter = grazing * grazing * is_horizontal * (1.0 - damp_apron * 0.88) * pile_grazing_lift;
	damp_albedo *= vec3(1.0 + dry_pile_scatter * 1.02, 1.0 + dry_pile_scatter * 0.98, 1.0 + dry_pile_scatter * 0.86);

	// Physical damp-carpet fibrous sheen ONLY inside soaked cores (dry ~74% stays pure matte 0.92-0.99 / SPECULAR=0.05!):
	// Softly feathered wet_sheen_mask + preserved tuft normals yield authentic damp-wool grazing reflection (never a hard liquid puddle!).
	float micro_wet = clamp(wet_sheen_mask * (0.80 + 0.24 * damp_detail) + (0.86 - raw_ao) * 0.24 * wet_core, 0.0, 1.0);
	float wet_rough_target = mix(wet_roughness_max, wet_roughness_min, micro_wet);
	float wet_blend = clamp(damp_apron * 0.20 + wet_core * 0.80, 0.0, 1.0);
	float final_rough = mix(dry_rough, wet_rough_target, wet_blend);

	// Geometric specular AA: softly raises minimum roughness when pixel covers many carpet tufts
	float spec_aa_boost = clamp(uv_footprint * 5.0, 0.0, 0.08);

	ALBEDO = clamp(damp_albedo, vec3(0.03), vec3(0.86));
	NORMAL_MAP = texture(normal_tex, world_uv, grazing_lod_bias).rgb;
	NORMAL_MAP_DEPTH = mix(normal_strength, normal_strength * 0.76, wet_core) * micro_detail_weight;
	ROUGHNESS = clamp(final_rough + spec_aa_boost, 0.50, 0.99);
	SPECULAR = mix(0.05, 0.26, clamp(damp_apron * 0.16 + wet_sheen_mask * 0.84, 0.0, 1.0));
	AO = base_ao;
	AO_LIGHT_AFFECT = 0.24;
}
