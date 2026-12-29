shader_type spatial;
render_mode blend_mul, depth_draw_never, unshaded, cull_back, fog_disabled;

// View-angle-independent physical carpet-contact hemisphere AO skirt.
// Multiplies directly onto the already-lit carpet (100% compatible with custom level0_carpet.gdshader,
// zero Z-fighting in Reverse-Z, zero VolumetricFog outline via fog_disabled, zero pitch-angle SSAO pop!).

uniform sampler2D ao_tex : filter_linear_mipmap, repeat_disable;
uniform float ao_strength : hint_range(0.0, 0.95) = 0.30;
uniform vec3 shadow_tint : source_color = vec3(0.92, 0.86, 0.70);

void fragment() {
	float raw_mask = clamp(texture(ao_tex, UV).a, 0.0, 1.0);
	// Tighter physically-grounded falloff (avoids heavy charcoal halo while locking wall-base contact at all pitch angles)
	float mask = raw_mask * pow(max(raw_mask, 0.0001), 0.35);
	float atten = 1.0 - mask * ao_strength;
	vec3 tint = mix(vec3(1.0), shadow_tint, mask * 0.55);
	ALBEDO = clamp(tint * atten, vec3(0.45), vec3(1.0));
}
