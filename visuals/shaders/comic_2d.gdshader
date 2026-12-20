shader_type canvas_item;
// COMIC / MANGA for flat images (the home-screen key art): the 2D counterpart of
// comic_post.gdshader - posterised values, ink on strong value edges, halftone in the mid-darks,
// hatching in the deep shadows. mono = black ink on paper with only strong reds kept.
uniform bool mono = false;
uniform vec3 ink : source_color = vec3(0.045, 0.04, 0.06);
uniform vec3 paper : source_color = vec3(0.96, 0.95, 0.92);
uniform vec3 shade_tint : source_color = vec3(0.25, 0.4, 0.45);
uniform float dot_px = 4.0;
uniform float hatch_px = 4.5;
uniform float value_edge = 0.2;

const vec3 LUMA = vec3(0.2126, 0.7152, 0.0722);

void fragment() {
	vec3 c0 = texture(TEXTURE, UV).rgb;
	float sc = max(1.0 / SCREEN_PIXEL_SIZE.y / 720.0, 0.6);
	vec2 o = TEXTURE_PIXEL_SIZE * 2.0;
	float l1 = dot(texture(TEXTURE, UV + vec2(o.x, 0.0)).rgb, LUMA);
	float l2 = dot(texture(TEXTURE, UV - vec2(o.x, 0.0)).rgb, LUMA);
	float l3 = dot(texture(TEXTURE, UV + vec2(0.0, o.y)).rgb, LUMA);
	float l4 = dot(texture(TEXTURE, UV - vec2(0.0, o.y)).rgb, LUMA);
	float edge = smoothstep(value_edge, value_edge * 1.8, length(vec2(l1 - l2, l3 - l4)));
	float t = dot(c0, LUMA);
	float tq = 0.21 + 0.18 * smoothstep(0.17, 0.2, t) + 0.25 * smoothstep(0.38, 0.41, t)
			+ 0.22 * smoothstep(0.6, 0.63, t) + 0.16 * smoothstep(0.84, 0.88, t);
	float tp = mix(t, tq, 0.7);
	vec2 fp = FRAGCOORD.xy / sc;
	mat2 r45 = mat2(vec2(0.7071, 0.7071), vec2(-0.7071, 0.7071));
	float h1 = abs(fract((fp.x + fp.y) / hatch_px) - 0.5);
	float h2 = abs(fract((fp.x - fp.y) / hatch_px) - 0.5);
	float aa = 0.08;
	vec3 outc;
	if (mono) {
		float v = clamp(pow(tp, 0.65) * 1.05, 0.0, 1.0);
		vec2 gm = fract(r45 * fp / (dot_px * 1.2)) - 0.5;
		float tr = 0.62 * sqrt(clamp((0.76 - v) / 0.76, 0.0, 1.0));
		vec3 base = mix(paper, ink, (1.0 - smoothstep(tr - aa, tr + aa, length(gm))) * step(0.02, tr));
		float mh = (1.0 - smoothstep(0.12, 0.2, h1)) * (1.0 - smoothstep(0.26, 0.3, v));
		mh = max(mh, (1.0 - smoothstep(0.12, 0.2, h2)) * (1.0 - smoothstep(0.15, 0.18, v)));
		base = mix(base, ink, mh);
		base = mix(base, ink, 1.0 - smoothstep(0.07, 0.1, v));
		float red = smoothstep(0.3, 0.5, c0.r - max(c0.g, c0.b)) * smoothstep(0.15, 0.3, c0.r);   // tail lights, not sunset clouds
		outc = mix(base, c0 * 1.2, red);
		outc = mix(outc, ink, edge * (1.0 - red * 0.6));
	} else {
		vec3 col = c0 * pow(tp, 0.8) / max(t, 1e-3);
		float lum = dot(col, LUMA);
		col = mix(vec3(lum), col, 1.2 * mix(0.5, 1.0, smoothstep(0.08, 0.45, t)));
		col *= mix(vec3(0.8, 1.02, 0.92), vec3(1.06, 1.0, 0.9), smoothstep(0.15, 0.75, t));
		vec2 g = fract(r45 * fp / dot_px) - 0.5;
		float dark = 1.0 - smoothstep(0.12, 0.62, t);
		float rad = 0.62 * sqrt(dark);
		float dots = (1.0 - smoothstep(rad - aa, rad + aa, length(g))) * step(0.04, dark);
		float hatch = (1.0 - smoothstep(0.12, 0.2, h1)) * (1.0 - smoothstep(0.17, 0.2, t));
		outc = mix(col, col * shade_tint * 1.4, dots * 0.6);
		outc = mix(outc, ink, hatch * 0.7);
		outc = mix(outc, ink, edge);
	}
	COLOR = vec4(outc, texture(TEXTURE, UV).a) * COLOR;
}
