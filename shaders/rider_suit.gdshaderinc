// Rider: one texture, separate finishes per part from the vertex-colour mask baked by
// scripts/tools/rider_smooth_bake.gd (R helmet, G gloves, B boots, rest = leather suit).
// The suit is recoloured here: the light leather panels take `suit_main`, the (originally red)
// accents take `suit_accent`, and the gloves are re-dyed (`glove_main` for the leather,
// `glove_accent` for the knuckle armour and stitching). Shading and folds come from the texture's
// brightness, so the leather keeps its detail in any colour.
// First-person arm copies set `near_fade`: geometry closer than that to the camera is dithered
// away so the stretched sleeve behind the elbow never crosses the lens.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic;
uniform vec3 suit_main : source_color = vec3(0.92, 0.92, 0.94);
uniform vec3 suit_accent : source_color = vec3(0.85, 0.1, 0.08);
uniform vec3 glove_main : source_color = vec3(0.1, 0.1, 0.11);
uniform vec3 glove_accent : source_color = vec3(0.6, 0.6, 0.62);
#ifdef NEAR_FADE
uniform float near_fade = 0.3;
#endif

float bayer4(vec2 p) {
	ivec2 i = ivec2(mod(p, 4.0));
	int idx = i.x + i.y * 4;
	float m[16] = float[16](0.0, 8.0, 2.0, 10.0, 12.0, 4.0, 14.0, 6.0, 3.0, 11.0, 1.0, 9.0, 15.0, 7.0, 13.0, 5.0);
	return (m[idx] + 0.5) / 16.0;
}

void fragment() {
#ifdef NEAR_FADE
	// The inside of a sleeve next to the lens is never wanted: drop back faces outright.
	if (!FRONT_FACING) {
		discard;
	}
	float k = smoothstep(near_fade, near_fade + 0.12, length(VERTEX));
	if (k < bayer4(FRAGCOORD.xy)) {
		discard;
	}
#endif
	vec4 c = texture(albedo_tex, UV);
	float helmet = clamp(COLOR.r, 0.0, 1.0);
	float glove = clamp(COLOR.g, 0.0, 1.0);
	float boot = clamp(COLOR.b, 0.0, 1.0);
	float suit = clamp(1.0 - helmet - glove - boot, 0.0, 1.0);
	float lum = dot(c.rgb, vec3(0.299, 0.587, 0.114));
	float redness = clamp((c.r - max(c.g, c.b)) * 3.0, 0.0, 1.0);
	vec3 col = c.rgb;
	// Suit: light panels -> main colour, red accents -> accent colour (both keep the shading).
	float panel = smoothstep(0.2, 0.5, lum) * (1.0 - redness);
	col = mix(col, suit_main * clamp(lum / 0.72, 0.0, 1.25), panel * suit);
	col = mix(col, suit_accent * clamp(c.r / 0.8, 0.3, 1.2), redness * suit);
	// Dark leather picks up a hint of the main colour so it reads as one suit.
	col = mix(col, col * mix(vec3(1.0), suit_main * 1.4, 0.18), (1.0 - panel) * (1.0 - redness) * suit);
	// Gloves: re-dye the leather, turn the gold stitching / knuckle armour into the accent colour.
	float g_hi = smoothstep(0.16, 0.4, lum);
	vec3 gcol = mix(glove_main * clamp(lum / 0.12, 0.3, 1.6), glove_accent * clamp(lum / 0.45, 0.3, 1.3), g_hi);
	col = mix(col, gcol, glove);
	ALBEDO = col;
	// Leather: satin, a little shinier on the light panels; helmet: glossy shell under a clear coat;
	// gloves: duller; boots: semi-gloss.
	ROUGHNESS = suit * mix(0.52, 0.36, lum) + helmet * 0.2 + glove * 0.6 + boot * 0.38;
	SPECULAR = 0.5 + 0.2 * helmet;
	CLEARCOAT = helmet;
	CLEARCOAT_ROUGHNESS = 0.06;
	RIM = 0.3 * (suit + glove);
	RIM_TINT = 0.6;
}
