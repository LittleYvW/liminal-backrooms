shader_type spatial;
render_mode blend_mul, depth_draw_never, unshaded, cull_back, fog_disabled;

// View-angle-independent physical carpet-contact hemisphere AO skirt.
// Multiplies directly onto the already-lit carpet (100% compatible with custom level0_carpet.gdshader,
// zero Z-fighting in Reverse-Z, zero VolumetricFog outline via fog_disabled, zero pitch-angle SSAO pop!).

uniform sampler2D ao_tex : filter_linear_mipmap, repeat_disable;
uniform float ao_strength : hint_range(0.0, 0.95) = 0.56;
uniform vec3 shadow_tint : source_color = vec3(0.86, 0.80, 0.66);

void fragment() {
	float mask = texture(ao_tex, UV).a;
	// Smoothly darken lit carpet proportional to wall-base proximity; strictly vec3(1.0) at mask==0!
	float atten = 1.0 - mask * ao_strength;
	vec3 tint = mix(vec3(1.0), shadow_tint, mask * 0.65);
	ALBEDO = clamp(tint * atten, vec3(0.24), vec3(1.0));
}
