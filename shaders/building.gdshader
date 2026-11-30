shader_type spatial;
render_mode cull_disabled;
// City buildings: UV = facade metres (x along, y up; y < 0 = roof), COLOR.rgb = facade tint,
// COLOR.a = seed (>= 0.99 means an all-glass tower). Draws floors, window grid with frames,
// glass that reflects the sky, a lit shop-front band on the ground floor and, at night, a random
// pattern of lit windows (warm / cool) that changes per building.

uniform float night = 0.0;
uniform float wet = 0.0;
// Facade materials (Poly Haven, CC0): brick, concrete tiles, plaster/concrete; detail is
// normalised by each texture's mean colour so the building tint sets the colour.
uniform sampler2D fac0 : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D fac1 : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D fac2 : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 mean0 = vec3(0.4);
uniform vec3 mean1 = vec3(0.04);
uniform vec3 mean2 = vec3(0.26);

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

void fragment() {
	vec3 tint = COLOR.rgb;
	float seed = COLOR.a;
	bool tower = seed > 0.985;
	if (UV.y < -0.5) {
		// Roof: dark gravel / membrane with a little noise.
		ALBEDO = vec3(0.16, 0.16, 0.17) * (0.85 + 0.3 * hash(floor(UV * 3.0) + seed));
		ROUGHNESS = 0.9;
	} else {
		float floor_h = tower ? 3.6 : mix(3.0, 3.6, fract(seed * 7.3));
		float bay = tower ? 1.8 : mix(2.2, 3.4, fract(seed * 13.1));
		vec2 cell = vec2(UV.x / bay, (UV.y - 4.0) / floor_h);
		vec2 id = floor(cell);
		vec2 f = fract(cell);
		float win_w = tower ? 0.92 : mix(0.45, 0.7, fract(seed * 5.7));
		float win_h = tower ? 0.86 : 0.58;
		float in_win = step(abs(f.x - 0.5), win_w * 0.5) * step(abs(f.y - 0.52), win_h * 0.5);
		float ground = step(UV.y, 4.0);
		in_win *= 1.0 - ground;
		// Facade: concrete / stone with gentle variation and a dark plinth.
		float which = fract(seed * 11.0) * 3.0;
		vec2 fuv = UV / 3.0;
		vec3 tc = which < 1.0 ? texture(fac0, fuv).rgb : (which < 2.0 ? texture(fac1, fuv * 1.5).rgb : texture(fac2, fuv).rgb);
		vec3 tm = which < 1.0 ? textureLod(fac0, vec2(0.5), 12.0).rgb : (which < 2.0 ? textureLod(fac1, vec2(0.5), 12.0).rgb : textureLod(fac2, vec2(0.5), 12.0).rgb);
		float tl = dot(tc, vec3(0.2126, 0.7152, 0.0722)) / max(dot(tm, vec3(0.2126, 0.7152, 0.0722)), 0.01);
		vec3 det = vec3(clamp(tl, 0.3, 1.8));
		// Brick keeps some of its own colour.
		if (which < 1.0) det = mix(det, clamp(tc / max(tm, vec3(0.01)), vec3(0.3), vec3(1.8)), 0.5);
		vec3 wall = tint * (0.88 + 0.16 * hash(id + seed)) * mix(vec3(1.0), det, 0.8);
		wall = mix(wall, wall * 0.55, ground);
		vec3 glass = mix(vec3(0.06, 0.08, 0.1), vec3(0.12, 0.18, 0.24), hash(id * 1.7 + seed));
		vec3 col = mix(wall, glass, in_win);
		ALBEDO = col;
		ROUGHNESS = mix(0.85 - 0.4 * wet, 0.06, in_win);
		METALLIC = in_win * 0.6;
		SPECULAR = mix(0.3, 0.8, in_win);
		// Night: a random share of windows lit (some warm, some cool), ground-floor shops lit.
		float lit = step(0.66 - 0.14 * fract(seed * 3.1), hash(id + seed * 17.0)) * in_win;
		vec3 lamp = mix(vec3(1.0, 0.72, 0.42), vec3(0.75, 0.85, 1.0), step(0.7, hash(id * 3.3 + seed)));
		float shop = ground * step(0.6, UV.y) * step(UV.y, 3.4) * step(0.15, fract(UV.x / 6.0)) * step(fract(UV.x / 6.0), 0.9);
		EMISSION = night * (lamp * lit * (0.35 + 0.5 * hash(id + 0.3)) * 0.9 + vec3(1.0, 0.8, 0.55) * shop * 0.55);
		if (shop > 0.5) {
			ALBEDO = mix(ALBEDO, vec3(0.08, 0.09, 0.1), 0.8);
			ROUGHNESS = 0.1;
		}
	}
}
