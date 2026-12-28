shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

group_uniforms pbr_maps;
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D roughness_tex : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ao_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;

group_uniforms tile_variation;
uniform vec3 albedo_tint : source_color = vec3(0.95, 0.95, 0.90);
uniform float normal_strength : hint_range(0.0, 2.5) = 1.1;
uniform float per_tile_tint_variance : hint_range(0.0, 0.15) = 0.055;
uniform float water_ring_chance : hint_range(0.0, 0.4) = 0.15;
uniform float story_height : hint_range(2.5, 6.0) = 3.60;

varying vec3 v_world_pos;

float hash21(vec2 p) {
	p = fract(p * vec2(234.34, 435.345));
	p += dot(p, p + 34.23);
	return fract(p.x * p.y);
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 base_albedo = texture(albedo_tex, UV).rgb * albedo_tint;
	float base_rough = texture(roughness_tex, UV).r;
	float base_ao = texture(ao_tex, UV).r;

	// Deterministic 0.6m x 1.2m acoustic panel cell ID in 3D world space (unique per floor!)
	float floor_idx = floor((v_world_pos.y + 0.5) / story_height);
	vec2 tile_id = floor(v_world_pos.xz / vec2(0.60, 1.20)) + vec2(floor_idx * 17.3, floor_idx * 31.7);
	float h1 = hash21(tile_id + vec2(1.7, 3.1));
	float h2 = hash21(tile_id + vec2(19.3, 7.9));
	float h3 = hash21(tile_id + vec2(41.2, 11.4));

	// Subtle per-panel yellowing and brightness drift
	vec3 warm_yellow = vec3(0.99, 0.94, 0.77);
	base_albedo *= mix(vec3(1.0), warm_yellow, h1 * per_tile_tint_variance * 3.0);
	base_albedo *= (1.0 + (h2 - 0.5) * per_tile_tint_variance * 1.4);

	// Restrained water-stain ring on a small fraction of panels (classic aged drop ceiling)
	if (h3 < water_ring_chance) {
		vec2 center = vec2(0.32 + h1 * 0.36, 0.25 + h2 * 0.50);
		vec2 d = (UV - center) * vec2(1.0, 1.85);
		float r = length(d);
		float ring_r = 0.22 + h1 * 0.16;
		float inner = 1.0 - smoothstep(0.0, ring_r, r);
		float dr = (r - ring_r * 0.85) / 0.055;
		float edge_band = exp(-(dr * dr));
		float stain = clamp(inner * 0.45 + edge_band * 0.75, 0.0, 1.0);
		vec3 stain_col = vec3(0.74, 0.67, 0.46);
		base_albedo = mix(base_albedo, base_albedo * stain_col, stain * 0.44);
	}

	ALBEDO = clamp(base_albedo, vec3(0.05), vec3(0.94));
	NORMAL_MAP = texture(normal_tex, UV).rgb;
	NORMAL_MAP_DEPTH = normal_strength;
	ROUGHNESS = clamp(base_rough, 0.78, 0.98);
	SPECULAR = 0.24;
	AO = base_ao;
	AO_LIGHT_AFFECT = 0.25;
}
