shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Clean matte-enameled painted off-white commercial ceiling T-bar grid & wall-top trim.
// Shares the real-time shadowed carpet-bounce light model with level0_ceiling_tile.gdshader
// on downward-facing ceiling runners (reading slightly cleaner/paler than porous mineral tiles,
// matching OGLevel0.jpg with zero dark CG grid outlines), while using standard Lambert shading
// on vertical wall-top edge trim strips.

group_uniforms pbr_maps;
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D roughness_tex : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;

group_uniforms surface_tuning;
uniform vec3 albedo_tint : source_color = vec3(1.0, 0.992, 0.955);
uniform float roughness_scale : hint_range(0.5, 1.2) = 1.0;

group_uniforms carpet_bounce_lighting;
uniform float bounce_strength : hint_range(0.0, 2.0) = 0.305;
uniform vec3 bounce_tint : source_color = vec3(1.0, 0.90, 0.47);
uniform float direct_strength : hint_range(0.0, 1.5) = 0.16;
uniform float prox_tame_strength : hint_range(0.0, 0.90) = 0.58;

varying vec3 v_world_pos;
varying vec3 v_world_normal;
varying vec3 v_geom_n_view;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_geom_n_view = normalize((MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec2 world_uv = v_world_pos.xz * 1.5;
	vec3 base_albedo = texture(albedo_tex, world_uv).rgb * albedo_tint;
	float base_rough = texture(roughness_tex, world_uv).r * roughness_scale;

	// Gently mute vertical wall-top trim moldings so they blend organically into ceiling corners
	float is_ceiling = smoothstep(-0.35, -0.75, v_world_normal.y);
	base_albedo *= mix(vec3(0.76, 0.74, 0.62), vec3(1.0), is_ceiling);

	ALBEDO = clamp(base_albedo, vec3(0.10), vec3(0.98));
	ROUGHNESS = clamp(base_rough, 0.76, 0.96);
	SPECULAR = 0.16;
}

void light() {
	vec3 geom_n = normalize(v_geom_n_view);
	float raw_geom_ndotl = dot(geom_n, LIGHT);
	float geom_ndotl = max(raw_geom_ndotl, 0.0);
	float map_ndotl = max(dot(NORMAL, LIGHT), 0.0);

	float is_ceiling = smoothstep(-0.35, -0.75, v_world_normal.y);
	float below_plane = smoothstep(0.0, 0.004, raw_geom_ndotl);
	float prox_tame = mix(1.0, 1.0 - prox_tame_strength, smoothstep(0.025, 0.16, geom_ndotl));

	vec3 ceil_diffuse = (
		bounce_tint * (bounce_strength * below_plane * prox_tame)
		+ vec3(direct_strength * map_ndotl)
	);
	vec3 std_diffuse = vec3(map_ndotl);

	DIFFUSE_LIGHT += mix(std_diffuse, ceil_diffuse, is_ceiling) * ATTENUATION * LIGHT_COLOR / PI;

	vec3 hv = LIGHT + VIEW;
	vec3 h_vec = hv / max(length(hv), 0.0001);
	float ndoth = max(dot(NORMAL, h_vec), 0.0);
	float spec_pow = mix(8.0, 32.0, 1.0 - ROUGHNESS);
	float spec_term = pow(max(ndoth, 0.0001), spec_pow) * (1.0 - ROUGHNESS) * 0.04 * map_ndotl;
	SPECULAR_LIGHT += LIGHT_COLOR * ATTENUATION * spec_term;
}
