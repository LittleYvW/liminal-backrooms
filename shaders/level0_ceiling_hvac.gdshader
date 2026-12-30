shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Commercial painted off-white 4-way louvered steel ceiling HVAC diffuser.
// Shares the real-time shadowed carpet-bounce lighting model with ceiling tiles & T-bars so
// vents integrate seamlessly into lit bays and shadowed alcoves without turning dark/cool.

group_uniforms pbr_maps;
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D roughness_tex : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ao_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;

group_uniforms surface_tuning;
uniform vec3 albedo_tint : source_color = vec3(0.97, 0.96, 0.915);
uniform float normal_strength : hint_range(0.0, 2.0) = 0.85;

group_uniforms carpet_bounce_lighting;
uniform float bounce_strength : hint_range(0.0, 2.0) = 0.232;
uniform vec3 bounce_tint : source_color = vec3(0.99, 0.958, 0.81);
uniform float direct_strength : hint_range(0.0, 1.5) = 0.045;
uniform float prox_tame_strength : hint_range(0.0, 0.90) = 0.36;

varying vec3 v_world_normal;
varying vec3 v_geom_n_view;

void vertex() {
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_geom_n_view = normalize((MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 base_albedo = texture(albedo_tex, UV).rgb * albedo_tint;
	float base_rough = texture(roughness_tex, UV).r;
	float base_ao = texture(ao_tex, UV).r;

	base_albedo *= mix(1.0, base_ao, 0.16);

	ALBEDO = clamp(base_albedo, vec3(0.08), vec3(0.96));
	NORMAL_MAP = texture(normal_tex, UV).rgb;
	NORMAL_MAP_DEPTH = normal_strength;
	ROUGHNESS = clamp(base_rough, 0.56, 0.96);
	SPECULAR = 0.22;
	AO = base_ao;
	AO_LIGHT_AFFECT = 0.24;
}

void light() {
	vec3 geom_n = normalize(v_geom_n_view);
	float raw_geom_ndotl = dot(geom_n, LIGHT);
	float geom_ndotl = max(raw_geom_ndotl, 0.0);
	float map_ndotl = max(dot(NORMAL, LIGHT), 0.0);

	float is_ceiling = smoothstep(-0.35, -0.75, v_world_normal.y);
	float below_plane = smoothstep(0.0, 0.004, raw_geom_ndotl);
	vec3 bounce_dir = normalize(mix(LIGHT, geom_n, 0.85));
	float bounce_relief = clamp(dot(NORMAL, bounce_dir), 0.52, 1.0);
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
	float spec_pow = mix(8.0, 32.0, 1.0 - ROUGHNESS);
	float spec_term = pow(max(ndoth, 0.0001), spec_pow) * (1.0 - ROUGHNESS) * 0.045 * map_ndotl;
	SPECULAR_LIGHT += LIGHT_COLOR * ATTENUATION * spec_term;
}
