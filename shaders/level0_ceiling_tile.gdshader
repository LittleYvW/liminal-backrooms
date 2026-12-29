shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

group_uniforms pbr_maps;
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D roughness_tex : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ao_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D organic_mask_tex : hint_default_white, filter_linear_mipmap, repeat_enable;

group_uniforms tile_variation;
uniform vec3 albedo_tint : source_color = vec3(0.98, 0.96, 0.90);
uniform float normal_strength : hint_range(0.0, 2.5) = 0.78;
uniform float per_tile_tint_variance : hint_range(0.0, 0.15) = 0.028;
uniform float macro_patina_strength : hint_range(0.0, 0.25) = 0.065;
uniform float water_ring_chance : hint_range(0.0, 0.4) = 0.045;
uniform float story_height : hint_range(2.5, 6.0) = 3.60;

group_uniforms carpet_bounce_lighting;
uniform float bounce_strength : hint_range(0.0, 2.0) = 0.28;
uniform vec3 bounce_tint : source_color = vec3(1.0, 0.89, 0.44);
uniform float direct_strength : hint_range(0.0, 1.5) = 0.16;
uniform float prox_tame_strength : hint_range(0.0, 0.90) = 0.58;

varying vec3 v_world_pos;
varying vec3 v_world_normal;
varying vec3 v_tangent_world;
varying vec3 v_geom_n_view;

float hash21(vec2 p) {
	p = fract(p * vec2(234.34, 435.345));
	p += dot(p, p + 34.23);
	return fract(p.x * p.y);
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_tangent_world = normalize((MODEL_MATRIX * vec4(TANGENT, 0.0)).xyz);
	v_geom_n_view = normalize((MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	// Rotation-invariant 0.60m x 1.20m acoustic tile ID (handles 0/90/180/270 deg without mid-tile seams!)
	float floor_idx = floor((v_world_pos.y + 0.5) / story_height);
	vec2 tile_pitch = (abs(v_tangent_world.x) > 0.5) ? vec2(0.60, 1.20) : vec2(1.20, 0.60);
	vec2 tile_id = floor(v_world_pos.xz / tile_pitch) + vec2(floor_idx * 17.3, floor_idx * 31.7);
	float h1 = hash21(tile_id + vec2(1.7, 3.1));
	float h2 = hash21(tile_id + vec2(19.3, 7.9));
	float h3 = hash21(tile_id + vec2(41.2, 11.4));

	// Per-tile deterministic UV mirroring eliminates repeating mineral-fissure patterns across neighbors
	bool flip_x = (h1 > 0.5);
	bool flip_y = (h2 > 0.5);
	vec2 tile_uv = vec2(flip_x ? (1.0 - UV.x) : UV.x, flip_y ? (1.0 - UV.y) : UV.y);

	vec3 base_albedo = texture(albedo_tex, tile_uv).rgb * albedo_tint;
	float base_rough = texture(roughness_tex, tile_uv).r;
	float base_ao = texture(ao_tex, tile_uv).r;
	vec3 nrm_sample = texture(normal_tex, tile_uv).rgb;
	if (flip_x) {
		nrm_sample.x = 1.0 - nrm_sample.x;
	}
	if (flip_y) {
		nrm_sample.y = 1.0 - nrm_sample.y;
	}

	// Subtle per-panel yellowing & brightness drift + smooth world-space organic ceiling patina
	vec3 warm_yellow = vec3(0.99, 0.94, 0.77);
	base_albedo *= mix(vec3(1.0), warm_yellow, h1 * per_tile_tint_variance * 2.8);
	base_albedo *= (1.0 + (h2 - 0.5) * per_tile_tint_variance * 1.3);

	vec2 org_uv = v_world_pos.xz / 10.5 + vec2(floor_idx * 0.37, floor_idx * 0.61);
	vec3 org = texture(organic_mask_tex, org_uv).rgb;
	float patina_shift = (org.r * 0.65 + org.g * 0.35 - 0.5) * 2.0;
	base_albedo *= (1.0 + patina_shift * macro_patina_strength);

	// Rare, organically warped subtle water stain (no geometric bullseye circles in foreground)
	if (h3 < water_ring_chance) {
		vec2 center = vec2(0.30 + h1 * 0.40, 0.25 + h2 * 0.50);
		vec2 d = (UV - center) * vec2(1.0, 1.85);
		float warp = (org.g - 0.5) * 0.14 + (org.b - 0.5) * 0.08;
		float r = length(d) + warp;
		float ring_r = 0.20 + h1 * 0.14;
		float inner = 1.0 - smoothstep(0.0, ring_r, r);
		float dr = (r - ring_r * 0.86) / 0.065;
		float edge_band = exp(-(dr * dr));
		float stain = clamp(inner * 0.40 + edge_band * 0.55, 0.0, 1.0);
		vec3 stain_col = vec3(0.76, 0.69, 0.48);
		base_albedo = mix(base_albedo, base_albedo * stain_col, stain * 0.34);
	}

	// Fold subtle porous pit micro-AO into albedo so mineral stipple stays crisp under diffuse carpet bounce
	base_albedo *= mix(1.0, base_ao, 0.17);

	ALBEDO = clamp(base_albedo, vec3(0.05), vec3(0.94));
	NORMAL_MAP = nrm_sample;
	NORMAL_MAP_DEPTH = normal_strength;
	ROUGHNESS = clamp(base_rough, 0.85, 0.99);
	SPECULAR = 0.14;
	AO = base_ao;
	AO_LIGHT_AFFECT = 0.22;
}

void light() {
	vec3 geom_n = normalize(v_geom_n_view);
	float raw_geom_ndotl = dot(geom_n, LIGHT);
	float geom_ndotl = max(raw_geom_ndotl, 0.0);
	float map_ndotl = max(dot(NORMAL, LIGHT), 0.0);

	float is_ceiling = smoothstep(-0.35, -0.75, v_world_normal.y);
	float below_plane = smoothstep(0.0, 0.004, raw_geom_ndotl);

	// Real-time shadowed floor/wall bounce reaching the ceiling from below:
	// - Respects real-time wall shadows via ATTENUATION (dark unlit alcoves stay dark)
	// - Eliminates 5.5cm grazing hotspots & radial sunburst streaks
	// - Shades mineral-fiber normal relief softly from below like real carpet bounce
	vec3 bounce_dir = normalize(mix(LIGHT, geom_n, 0.90));
	float bounce_relief = clamp(dot(NORMAL, bounce_dir), 0.50, 1.0);
	float prox_tame = mix(1.0, 1.0 - prox_tame_strength, smoothstep(0.025, 0.16, geom_ndotl));

	vec3 ceil_diffuse = (
		bounce_tint * (bounce_strength * below_plane * prox_tame * bounce_relief)
		+ vec3(direct_strength * map_ndotl)
	);
	vec3 std_diffuse = vec3(map_ndotl);

	DIFFUSE_LIGHT += mix(std_diffuse, ceil_diffuse, is_ceiling) * ATTENUATION * LIGHT_COLOR / PI;

	vec3 hv = LIGHT + VIEW;
	vec3 h_vec = hv / max(length(hv), 0.0001);
	float ndoth = max(dot(NORMAL, h_vec), 0.0);
	float spec_pow = mix(6.0, 22.0, 1.0 - ROUGHNESS);
	float spec_term = pow(max(ndoth, 0.0001), spec_pow) * (1.0 - ROUGHNESS) * 0.03 * map_ndotl;
	SPECULAR_LIGHT += LIGHT_COLOR * ATTENUATION * spec_term;
}
