shader_type spatial;
render_mode cull_disabled;
// City kit buildings (one surface each, see scripts/tools/city_kit_bake.gd --merge).
// COLOR.rgb = tint, COLOR.a = layer / 255 (0-99: Hong Kong street textures, 100+: cyberpunk
// atlases, 255: untextured, tint only). UV2.x = emission (neon signs, ad screens).

uniform sampler2DArray hk_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray cy_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float neon = 0.4;         // sign / screen emission: day ~0.4, night or rain ~1.4
uniform float windows = 0.0;      // lit windows at night
uniform float wet = 0.0;

varying float v_layer;
varying float v_emit;
varying vec3 v_tint;
varying vec3 v_wpos;
varying vec3 v_wnrm;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

void vertex() {
	v_layer = floor(COLOR.a * 255.0 + 0.5);
	v_emit = UV2.x;
	v_tint = COLOR.rgb;
	v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 alb;
	bool textured = v_layer < 254.5;
	if (!textured) {
		alb = v_tint;
	} else if (v_layer < 99.5) {
		alb = texture(hk_tex, vec3(UV, v_layer)).rgb * v_tint;
	} else {
		alb = texture(cy_tex, vec3(UV, v_layer - 100.0)).rgb * v_tint;
	}
	// Untextured walls: a curtain-wall window grid (floors 3.6 m, bays 2.0 m) in world space, so
	// big flat facades read as glass towers; random windows lit at night.
	float lit_win = 0.0;
	if (!textured && abs(v_wnrm.y) < 0.4) {
		vec2 fp = vec2(dot(v_wpos.xz, normalize(vec2(-v_wnrm.z, v_wnrm.x))), v_wpos.y);
		vec2 cell = fp / vec2(2.0, 3.6);
		vec2 id = floor(cell);
		vec2 f = fract(cell);
		float win = step(0.08, f.x) * step(f.x, 0.92) * step(0.18, f.y) * step(f.y, 0.9);
		vec3 glass = mix(vec3(0.05, 0.07, 0.1), vec3(0.12, 0.15, 0.2), hash(id));
		alb = mix(alb * 0.8, glass, win * 0.85);
		float hv = hash(id + floor(v_wpos.xz * 0.01));
		lit_win = win * step(0.72, hv) * (0.4 + 0.6 * hash(id * 1.7));
	}
	ALBEDO = alb;
	float lum = dot(alb, vec3(0.299, 0.587, 0.114));
	ROUGHNESS = textured ? mix(0.8, 0.35, wet) : mix(0.45, 0.15, wet);
	METALLIC = textured ? 0.0 : 0.5;
	SPECULAR = mix(0.4, 0.7, wet);
	vec3 e = alb * v_emit * neon;
	// Night: the bright parts of facades (window glass with lights, shop fronts) glow warmly.
	if (textured && v_emit < 0.01) {
		e += alb * vec3(1.15, 1.0, 0.8) * smoothstep(0.45, 0.8, lum) * windows;
	}
	e += mix(vec3(1.0, 0.78, 0.5), vec3(0.75, 0.85, 1.0), step(0.5, fract(lit_win * 7.0))) * lit_win * windows * 0.55;
	EMISSION = e;
}
