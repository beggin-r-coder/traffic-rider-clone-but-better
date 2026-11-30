shader_type spatial;
// Textured terrain for the open routes. Colour still comes from the vertex palette (COLOR.rgb,
// designed per zone in RouteKit.ground_color); the textures add real surface detail by
// multiplying with their own normalised colour (texture / its mean colour), so sand ripples,
// gravel, grass tufts and rock strata show without shifting the palette.
//   tex_a: flat ground, tex_b: second flat ground (COLOR.a = weight), tex_s: steep slopes
//   (tri-planar). Two scales are blended to break up tiling. Normal maps are applied in world
// space (the terrain has no tangents).

uniform sampler2D tex_a : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D nor_a : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_b : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D nor_b : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_s : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D nor_s : hint_normal, filter_linear_mipmap, repeat_enable;
uniform vec3 mean_a = vec3(0.3);
uniform vec3 mean_b = vec3(0.3);
uniform vec3 mean_s = vec3(0.3);
uniform float scale_a = 6.0;
uniform float scale_b = 6.0;
uniform float scale_s = 9.0;
uniform float detail = 0.85;
uniform float bump = 0.6;
uniform float wetness = 0.0;
uniform float steep_lo = 0.32;
uniform float steep_hi = 0.55;

varying vec3 wpos;
varying vec3 wnrm;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

float lum(vec3 c) { return dot(c, vec3(0.2126, 0.7152, 0.0722)); }
// Detail as a brightness ratio (keeps the palette, avoids per-channel blow-ups) with a touch of
// the texture's own hue variation.
vec3 detail_of(vec3 c, vec3 mean) {
	float r = lum(c) / max(lum(mean), 0.01);
	vec3 hue = (c / max(lum(c), 0.01)) / (mean / max(lum(mean), 0.01));
	return clamp(r, 0.25, 1.9) * mix(vec3(1.0), clamp(hue, vec3(0.7), vec3(1.3)), 0.25);
}

vec3 two_scale(sampler2D t, vec2 uv) {
	return mix(texture(t, uv).rgb, texture(t, uv * 0.23 + vec2(0.37, 0.61)).rgb, 0.35);
}

void fragment() {
	vec3 n = normalize(wnrm);
	if (n.y < 0.0) n = -n;              // terrain faces up whatever the mesh winding
	float slope = 1.0 - clamp(n.y, 0.0, 1.0);
	float steep = smoothstep(steep_lo, steep_hi, slope);
	vec2 uva = wpos.xz / scale_a;
	vec2 uvb = wpos.xz / scale_b;
	// Mean colour = the 1x1 mip (same colour space as the samples, whatever the renderer).
	vec3 ma = textureLod(tex_a, vec2(0.5), 12.0).rgb;
	vec3 mb = textureLod(tex_b, vec2(0.5), 12.0).rgb;
	vec3 ms = textureLod(tex_s, vec2(0.5), 12.0).rgb;
	vec3 ca = detail_of(two_scale(tex_a, uva), ma);
	vec3 cb = detail_of(two_scale(tex_b, uvb), mb);
	vec3 flat_d = mix(ca, cb, COLOR.a);
	vec3 na = texture(nor_a, uva).rgb * 2.0 - 1.0;
	vec3 nb = texture(nor_b, uvb).rgb * 2.0 - 1.0;
	vec3 flat_n = mix(na, nb, COLOR.a);
	// Steep: tri-planar on the two vertical planes.
	vec3 w = abs(n);
	w = w / (w.x + w.z + 1e-3);
	vec3 sx = texture(tex_s, wpos.zy / scale_s).rgb;
	vec3 sz = texture(tex_s, wpos.xy / scale_s).rgb;
	vec3 cs = detail_of(sx * w.x + sz * w.z, ms);
	vec3 d = mix(flat_d, cs, steep);
	vec3 col = COLOR.rgb * mix(vec3(1.0), d, detail);
	// World-space bump for flat ground (tangent = +X, bitangent = +Z).
	vec3 nw = normalize(n + (vec3(1.0, 0.0, 0.0) * flat_n.x - vec3(0.0, 0.0, 1.0) * flat_n.y) * bump * (1.0 - steep));
	NORMAL = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz);
	float wet = wetness;
	col *= mix(1.0, 0.62, wet);
	ALBEDO = col;
	ROUGHNESS = mix(0.95, 0.45, wet);
	SPECULAR = mix(0.05, 0.25, wet);
}
