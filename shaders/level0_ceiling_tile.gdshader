shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

group_uniforms pbr_maps;
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D roughness_tex : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ao_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D organic_mask_tex : hint_default_white, filter_linear_mipmap, repeat_enable;

group_uniforms tile_variation;
uniform vec3 albedo_tint : source_color = vec3(0.99, 0.975, 0.935);
uniform float normal_strength : hint_range(0.0, 2.5) = 0.44;
uniform float per_tile_tint_variance : hint_range(0.0, 0.15) = 0.026;
uniform float macro_patina_strength : hint_range(0.0, 0.25) = 0.032;
uniform float water_ring_chance : hint_range(0.0, 0.4) = 0.022;
uniform float edge_recess_ao : hint_range(0.0, 0.45) = 0.17;
uniform float story_height : hint_range(2.5, 6.0) = 3.60;

group_uniforms carpet_bounce_lighting;
uniform float bounce_strength : hint_range(0.0, 2.0) = 0.225;
uniform vec3 bounce_tint : source_color = vec3(0.99, 0.955, 0.79);
uniform float direct_strength : hint_range(0.0, 1.5) = 0.045;
uniform float prox_tame_strength : hint_range(0.0, 0.90) = 0.36;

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
	// Support both 60x120 full tiles (UV.x in [0,1], UV.y in [0,1]) and 60x60 half tiles (UV.x in [2,3], UV.y in [0,0.5])
	bool is_half_tile = (UV.x > 1.5);
	float u_local = clamp(UV.x - (is_half_tile ? 2.0 : 0.0), 0.0, 1.0);
	float v_span = is_half_tile ? 0.5 : 1.0;
	float v_local = clamp(UV.y, 0.0, v_span);

	// Rotation-invariant acoustic tile ID (handles 0/90/180/270 deg + 60x60 half tiles without mid-tile seams!)
	float floor_idx = floor((v_world_pos.y + 0.5) / story_height);
	vec2 tile_pitch = (abs(v_tangent_world.x) > 0.5)
		? vec2(0.60, is_half_tile ? 0.60 : 1.20)
		: vec2(is_half_tile ? 0.60 : 1.20, 0.60);
	vec2 tile_id = floor(v_world_pos.xz / tile_pitch) + vec2(floor_idx * 17.3, floor_idx * 31.7);
	float h1 = hash21(tile_id + vec2(1.7, 3.1));
	float h2 = hash21(tile_id + vec2(19.3, 7.9));
	float h3 = hash21(tile_id + vec2(41.2, 11.4));

	// Per-tile deterministic UV mirroring eliminates repeating pinhole/fissure patterns across neighbors
	bool flip_x = (h1 > 0.5);
	bool flip_y = (h2 > 0.5);
	vec2 tile_uv = vec2(flip_x ? (1.0 - u_local) : u_local, flip_y ? (v_span - v_local) : v_local);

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

	// Subtle per-panel yellowing & brightness drift + restrained world-space organic ceiling patina
	vec3 warm_yellow = vec3(0.99, 0.945, 0.80);
	base_albedo *= mix(vec3(1.0), warm_yellow, h1 * per_tile_tint_variance * 2.5);
	base_albedo *= (1.0 + (h2 - 0.5) * per_tile_tint_variance * 1.4);

	vec2 org_uv = v_world_pos.xz / 10.5 + vec2(floor_idx * 0.37, floor_idx * 0.61);
	vec3 org = texture(organic_mask_tex, org_uv).rgb;
	float patina_shift = (org.r * 0.65 + org.g * 0.35 - 0.5) * 2.0;
	base_albedo *= (1.0 + patina_shift * macro_patina_strength);

	// Ultra-sparse, organically warped faint water stain in roaming zones (keep OG opening vista clean!)
	bool in_og_opening = (
		v_world_pos.y > 0.0 && v_world_pos.y < 3.4
		&& v_world_pos.x > 1.0 && v_world_pos.x < 12.5
		&& v_world_pos.z > -4.0 && v_world_pos.z < 14.5
	);
	if (!in_og_opening && h3 < water_ring_chance) {
		vec2 center = vec2(0.30 + h1 * 0.40, (0.25 + h2 * 0.50) * v_span);
		vec2 d = (vec2(u_local, v_local) - center) * vec2(1.0, 1.85);
		float warp = (org.g - 0.5) * 0.14 + (org.b - 0.5) * 0.08;
		float r = length(d) + warp;
		float ring_r = 0.20 + h1 * 0.14;
		float inner = 1.0 - smoothstep(0.0, ring_r, r);
		float dr = (r - ring_r * 0.86) / 0.065;
		float edge_band = exp(-(dr * dr));
		float stain = clamp(inner * 0.38 + edge_band * 0.52, 0.0, 1.0);
		vec3 stain_col = vec3(0.80, 0.74, 0.56);
		base_albedo = mix(base_albedo, base_albedo * stain_col, stain * 0.24);
	}

	// Physical 3.8mm recessed T-bar seating micro-occlusion along all 4 exposed tile edges (0.592m x 1.192m / 0.592m)
	// T-bar flange covers outer 7mm of tile; soft contact shadow feathers cleanly over ~20mm inward
	float dx_m = min(u_local, 1.0 - u_local) * 0.592 - 0.007;
	float dz_m = min(v_local, v_span - v_local) * 1.192 - 0.007;
	float edge_m = max(min(dx_m, dz_m), 0.0);
	float recess_ao = mix(1.0 - edge_recess_ao, 1.0, smoothstep(0.0, 0.018, edge_m));
	base_albedo *= recess_ao;

	// Subtle porous pinhole micro-AO fold so acoustic grain stays crisp under diffuse bounce without looking dirty
	base_albedo *= mix(1.0, base_ao, 0.16);

	ALBEDO = clamp(base_albedo, vec3(0.06), vec3(0.96));
	NORMAL_MAP = nrm_sample;
	NORMAL_MAP_DEPTH = normal_strength;
	ROUGHNESS = clamp(base_rough, 0.86, 0.99);
	SPECULAR = 0.12;
	AO = base_ao * recess_ao;
	AO_LIGHT_AFFECT = 0.20;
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
	// - Soft proximity taming preserves a natural warm glow halo near lit troffers without 5.5cm hotspots
	vec3 bounce_dir = normalize(mix(LIGHT, geom_n, 0.88));
	float bounce_relief = clamp(dot(NORMAL, bounce_dir), 0.56, 1.0);
	float prox_tame = mix(1.0, 1.0 - prox_tame_strength, smoothstep(0.03, 0.22, geom_ndotl));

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
	float spec_term = pow(max(ndoth, 0.0001), spec_pow) * (1.0 - ROUGHNESS) * 0.025 * map_ndotl;
	SPECULAR_LIGHT += LIGHT_COLOR * ATTENUATION * spec_term;
}
