shader_type spatial;
render_mode cull_disabled;
// Rider: one texture, separate finishes per part from the vertex-colour mask baked by
// scripts/tools/rider_smooth_bake.gd (R helmet, G gloves, B boots, rest = leather suit).

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic;

void fragment() {
	vec4 c = texture(albedo_tex, UV);
	ALBEDO = c.rgb;
	float helmet = clamp(COLOR.r, 0.0, 1.0);
	float glove = clamp(COLOR.g, 0.0, 1.0);
	float boot = clamp(COLOR.b, 0.0, 1.0);
	float suit = clamp(1.0 - helmet - glove - boot, 0.0, 1.0);
	float lum = dot(c.rgb, vec3(0.333));
	// Leather: satin, a little shinier on the light panels; helmet: glossy shell under a clear coat;
	// gloves: duller; boots: semi-gloss.
	ROUGHNESS = suit * mix(0.52, 0.36, lum) + helmet * 0.2 + glove * 0.6 + boot * 0.38;
	SPECULAR = 0.5 + 0.2 * helmet;
	CLEARCOAT = helmet;
	CLEARCOAT_ROUGHNESS = 0.06;
	RIM = 0.3 * (suit + glove);
	RIM_TINT = 0.6;
}
