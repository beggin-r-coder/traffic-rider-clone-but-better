shader_type spatial;
// Photo-textured traffic car body. Lamps light up on the car's own lamp texels (a baked mask:
// R = tail lamps, G = headlights), so lit lamps sit exactly on the body instead of on floating
// quads. Per-car state comes from instance uniforms: no per-car material, no extra draw calls.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D lamp_mask : hint_default_black, filter_linear_mipmap;
uniform float rough = 0.32;
uniform float metal = 0.15;
uniform float spec = 0.6;
uniform float coat = 0.5;
uniform float coat_rough = 0.12;
uniform mat4 to_car;          // Body mesh space -> car space (x right, -z forward)
uniform float blink_x = 0.6;  // indicators: lamp texels further out than this (|x|, m)

instance uniform float tail_level = 0.0;  // 0 off, ~0.3 lights on, 1 braking
instance uniform float head_level = 0.0;
instance uniform float blink = 0.0;       // -1 left, +1 right, 0 off

varying float car_x;

void vertex() {
	car_x = (to_car * vec4(VERTEX, 1.0)).x;
}

void fragment() {
	vec4 tex = texture(albedo_tex, UV);
	vec2 m = texture(lamp_mask, UV).rg;
	ALBEDO = tex.rgb;
	ROUGHNESS = mix(rough, 0.08, max(m.r, m.g));
	METALLIC = metal;
	SPECULAR = spec;
	CLEARCOAT = coat;
	CLEARCOAT_ROUGHNESS = coat_rough;
	float lum = dot(tex.rgb, vec3(0.333));
	// Lit tail lamp: the lens's own detail stays visible, pushed towards a hot red.
	vec3 e = m.r * tail_level * (vec3(1.0, 0.05, 0.02) * 2.2 + tex.rgb * vec3(2.0, 0.3, 0.3));
	e += m.g * head_level * vec3(1.0, 0.95, 0.86) * (0.6 + 2.2 * lum);
	if (blink != 0.0) {
		float on = step(fract(TIME * 1.43), 0.5);
		float outer = smoothstep(blink_x - 0.04, blink_x + 0.04, car_x * blink);
		e += (m.r + m.g) * outer * on * vec3(1.0, 0.5, 0.04) * 4.0;
	}
	EMISSION = e;
}
