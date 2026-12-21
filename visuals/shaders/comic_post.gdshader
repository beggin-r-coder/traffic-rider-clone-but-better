shader_type spatial;
// COMIC / MANGA - screen-space ink pass (art styles 2 Comic and 3 Manga, on top of Painted).
// A full-screen quad parented to the camera (scripts/visuals/comic_post.gd). It reads the
// rendered colour and depth and redraws the frame as printed comic art:
//   - ink outlines from depth discontinuities (silhouettes, horizon) and strong value edges,
//     thinning with distance,
//   - flat posterised values (colour kept per pixel),
//   - halftone dots in the mid-darks, diagonal hatching and cross-hatching in the deep shadows,
//   - paper grain;
//   mono = true: black ink on paper (manga screentone), only strong reds (tail lights,
//   speedo) keep their colour.
// Drawn first in the transparent pass (render_priority -128 on the material), so rain, flares
// and glass still draw on top of it.
render_mode unshaded, cull_disabled, depth_test_disabled, depth_draw_never, fog_disabled, shadows_disabled;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform bool mono = false;
uniform bool moonlight = false;
uniform float strength = 1.0;           // 0 = pass-through (for checking)
uniform vec3 ink : source_color = vec3(0.045, 0.04, 0.06);
uniform vec3 paper : source_color = vec3(0.96, 0.95, 0.92);
uniform vec3 shade_tint : source_color = vec3(0.25, 0.4, 0.45);   // colour of halftone dots (Comic)
uniform float line_px = 1.7;            // outline half-width in pixels at 720p
uniform float dot_px = 4.0;             // halftone cell size in pixels at 720p
uniform float hatch_px = 4.5;
uniform float depth_edge = 0.035;
uniform float value_edge = 0.33;
uniform float saturation = 1.38;
// The screen texture is linear HDR before tonemapping: the pass tonemaps it itself (the engine's AgX, at this
// exposure) and the environment's tonemapper is set to Linear (scripts/visuals/comic_post.gd).
// 0 = treat the input as display colour (no environment hooked up yet).
uniform float hdr_exposure = 0.0;
// Forward+/Mobile encode the (Linear-tonemapped) output to sRGB afterwards, so the pass hands
// back linear values; Compatibility shows them as they are.
uniform bool linear_out = true;
// Compatibility samples the screen copy sRGB-encoded (measured): decode before tonemapping.
uniform bool srgb_in = false;

const vec3 LUMA = vec3(0.2126, 0.7152, 0.0722);

float lin_depth(vec2 uv, mat4 inv_proj) {
	float d = texture(depth_tex, uv).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 ndc = vec3(uv, d) * 2.0 - 1.0;
#else
	vec3 ndc = vec3(uv * 2.0 - 1.0, d);
#endif
	vec4 v = inv_proj * vec4(ndc, 1.0);
	return clamp(-v.z / max(abs(v.w), 1e-6) * sign(v.w), 0.01, 5000.0);
}

// Perceptual tone of a display colour, for the tone decisions.
float tone(vec3 c) {
	return clamp(dot(c, LUMA), 0.0, 1.0);   // input is display-encoded already
}

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

uniform float agx_contrast = 1.25;
uniform float agx_white = 2.0;

// The engine's AgX (Godot 4.7: Rec.2020 inset, allenwp curve, outset), returning display sRGB.
vec3 agx(vec3 c) {
	const mat3 inset = mat3(vec3(0.544814746488245, 0.140416948464053, 0.0888104196149096),
			vec3(0.373787398372697, 0.754137554567394, 0.178871756420858),
			vec3(0.0813978551390581, 0.105445496968552, 0.732317823964232));
	const mat3 outset = mat3(vec3(1.96488741169489, -0.299313364904742, -0.164352742528393),
			vec3(-0.855988495690215, 1.32639796461980, -0.238183969428088),
			vec3(-0.108898916004672, -0.0270845997150571, 1.40253671195648));
	const float cp = 0.18;
	const float shoulder_max = 1.0 - cp;
	float toe_a = (1.0 / cp - 1.0) * pow(cp, agx_contrast);
	float sd = pow(cp, agx_contrast) + toe_a;
	float slope = agx_contrast * pow(cp, agx_contrast - 1.0) * toe_a / (sd * sd);
	float w = (agx_white - cp) * (agx_white - cp) / shoulder_max * slope;
	vec3 x = inset * max(c, vec3(0.0));
	vec3 sh = x - cp;
	vec3 ss = slope * sh;
	sh = ss * (1.0 + sh / w) / (1.0 + ss / shoulder_max) + cp;
	vec3 t = pow(x, vec3(agx_contrast));
	t = t / (t + toe_a);
	x = mix(sh, t, lessThan(x, vec3(cp)));
	x = outset * min(x, vec3(1.0));
	x = clamp(x, 0.0, 1.0);
	return mix(1.055 * pow(x, vec3(1.0 / 2.4)) - 0.055, 12.92 * x, lessThan(x, vec3(0.0031308)));
}

vec3 srgb_to_linear(vec3 c) {
	c = clamp(c, 0.0, 1.0);
	return mix(pow((c + 0.055) / 1.055, vec3(2.4)), c / 12.92, lessThan(c, vec3(0.04045)));
}

vec3 to_display(vec3 c) {
	if (hdr_exposure <= 0.0) {
		return c;
	}
	if (srgb_in) {
		c = srgb_to_linear(c);
	}
	return agx(c * hdr_exposure);
}

vec3 from_display(vec3 c) {
	if (hdr_exposure <= 0.0 || !linear_out) {
		return c;
	}
	return srgb_to_linear(c);
}

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

void fragment() {
	vec2 uv = SCREEN_UV;
	vec3 c0 = to_display(texture(screen_tex, uv).rgb);
	if (strength < -5.0) {
		ALBEDO = from_display(vec3(-strength - 9.0));   // debug: constant output level
	} else if (strength < 0.0) {
		ALBEDO = from_display(vec3(step(-strength, tone(c0))));   // debug: tone threshold mask
	} else if (strength == 0.0) {
		ALBEDO = from_display(c0);
	} else {
		float sc = max(VIEWPORT_SIZE.y / 720.0, 0.6);
		vec2 o = line_px * sc / VIEWPORT_SIZE;
		// --- ink lines ---
		float dc = lin_depth(uv, INV_PROJECTION_MATRIX);
		float d1 = lin_depth(uv + vec2(o.x, 0.0), INV_PROJECTION_MATRIX);
		float d2 = lin_depth(uv - vec2(o.x, 0.0), INV_PROJECTION_MATRIX);
		float d3 = lin_depth(uv + vec2(0.0, o.y), INV_PROJECTION_MATRIX);
		float d4 = lin_depth(uv - vec2(0.0, o.y), INV_PROJECTION_MATRIX);
		// Outward jumps only (the near side of a silhouette gets the line, like a drawn contour).
		float jump = max(max(d1, d2), max(d3, d4)) - dc;
		float e_depth = smoothstep(depth_edge, depth_edge * 2.5, jump / max(dc, 0.3));
		float l0 = tone(c0);
		float l1 = tone(to_display(texture(screen_tex, uv + vec2(o.x, 0.0)).rgb));
		float l2 = tone(to_display(texture(screen_tex, uv - vec2(o.x, 0.0)).rgb));
		float l3 = tone(to_display(texture(screen_tex, uv + vec2(0.0, o.y)).rgb));
		float l4 = tone(to_display(texture(screen_tex, uv - vec2(0.0, o.y)).rgb));
		float grad = length(vec2(l1 - l2, l3 - l4));
		float e_val = smoothstep(value_edge, value_edge * 1.6, grad) * 0.75;
		float far = smoothstep(120.0, 700.0, dc);
		float edge = max(e_depth * (1.0 - 0.6 * far), e_val * (1.0 - far));

		// --- flat values (posterise the tone, keep the hue) ---
		float t = l0;
		float tq = 0.21 + 0.18 * smoothstep(0.17, 0.2, t) + 0.25 * smoothstep(0.38, 0.41, t)
				+ 0.22 * smoothstep(0.6, 0.63, t) + 0.16 * smoothstep(0.84, 0.88, t);
		float tp = mix(t, tq, 0.7);
		// Comic lifts the darks a little (printed colour never goes muddy); Manga keeps the values.
		float tc = mono ? tp : pow(tp, 0.72);
		vec3 col = c0 * tc / max(t, 1e-3);
		float lum = dot(col, LUMA);
		col = mix(vec3(lum), col, saturation * mix(0.5, 1.0, smoothstep(0.08, 0.45, t)));   // darks less saturated

		// --- printing: halftone dots, hatching ---
		vec2 fp = FRAGCOORD.xy / sc;
		mat2 r45 = mat2(vec2(0.7071, 0.7071), vec2(-0.7071, 0.7071));
		vec2 g = fract(r45 * fp / dot_px) - 0.5;
		float dark = 1.0 - smoothstep(0.12, 0.62, t);
		float rad = 0.62 * sqrt(dark);
		float aa = 0.08;
		float dots = (1.0 - smoothstep(rad - aa, rad + aa, length(g))) * step(0.04, dark);
		float h1 = abs(fract((fp.x + fp.y) / hatch_px) - 0.5);
		float h2 = abs(fract((fp.x - fp.y) / hatch_px) - 0.5);
		float hatch = (1.0 - smoothstep(0.12, 0.2, h1)) * (1.0 - smoothstep(0.17, 0.2, t));
		hatch = max(hatch, (1.0 - smoothstep(0.12, 0.2, h2)) * (1.0 - smoothstep(0.09, 0.11, t)));
		float grain = 0.97 + 0.03 * hash(floor(FRAGCOORD.xy / (1.5 * sc)));

		vec3 outc;
		if (mono) {
			// Work directly in display tones. Leave large areas of bare paper
			// in daylight and reserve solid black for contact shadows and ink.
			vec3 stock = moonlight ? vec3(0.995,0.992,0.985) : vec3(1.0,0.978,0.946);
			vec3 carbon = vec3(0.027,0.021,0.026);
			float v = moonlight ? t : t * 1.14;
			float wash = 0.29 * smoothstep(0.035,0.22,v)
				+ 0.40 * smoothstep(0.16,0.415,v)
				+ 0.31 * smoothstep(0.36,0.64,v);
			float coverage = mix(wash,t,0.20);
			float middle = smoothstep(0.015,0.30,coverage)*(1.0-smoothstep(0.62,0.98,coverage));

			// Concentrate ink on the darker side. Keep a white cut on the
			// opposite side of reflective panels, lane paint and chrome.
			float ridge = t - 0.25*(l1+l2+l3+l4);
			float scratch = smoothstep(0.028,0.14,ridge)*(1.0-far);
			float pressure = smoothstep(0.032,0.14,-ridge)*(1.0-far);
			float contour = max(e_depth*(1.0-0.72*far),
				e_val*(1.0-far)*(1.0-smoothstep(-0.025,0.018,ridge)));
			float spacing = max(3.6/sc,hatch_px);
			float tooth = (grain-0.985)*2.8;
			float diagonal = abs(fract((fp.x*0.72+fp.y+tooth)/spacing)-0.5);
			float opposite = abs(fract((fp.x-fp.y*0.81-tooth)/(spacing*1.28))-0.5);
			float lines = 1.0-smoothstep(0.025,0.17,diagonal);
			float cross_ink = (1.0-smoothstep(0.025,0.15,opposite))*(1.0-smoothstep(0.18,0.54,coverage));
			float dry_ink = max(lines,cross_ink);
			// Replace part of the wash with strokes. Lift the space between
			// them so overlapping screens cannot black out the whole surface.
			coverage += middle*(0.105-0.38*dry_ink)*(1.0-0.78*far);
			coverage *= 1.0-max(contour,pressure*0.78)*(1.0-scratch);
			coverage = mix(coverage,1.0,scratch*0.94);
			vec3 base = mix(carbon,stock,clamp(coverage+tooth*0.32,0.0,1.0));
			// Reserve vermilion for strongly red paint, dash markings and lamps.
			float red = smoothstep(0.21,0.43,c0.r-max(c0.g,c0.b))*smoothstep(0.29,0.58,c0.r);
			vec3 accent = mix(vec3(0.58,0.004,0.03),vec3(1.0,0.037,0.055),smoothstep(0.42,0.92,c0.r));
			outc = mix(base,accent*(1.0-0.25*contour-0.12*dry_ink*middle),red)*grain;
		} else {
			// Comic: flat colour, tinted halftone in the mid-darks, ink hatching in the deep shadows.
			// Split tone like a printed colour comic: teal shadows, warm lights.
			float lt = smoothstep(0.15, 0.75, t);
			col *= mix(vec3(0.88, 1.0, 0.95), vec3(1.06, 1.0, 0.9), lt);
			outc = mix(col, col * shade_tint * 1.4, dots * 0.6);
			outc = mix(outc, ink, hatch * 0.7);
			outc = mix(outc, ink, edge);
			outc *= grain;
		}
		ALBEDO = from_display(mix(c0, outc, strength));
	}
}
