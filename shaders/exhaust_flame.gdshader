shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;
// Exhaust flame on three crossed planes (UV.y = 0 at the nozzle -> 1 at the tip, UV.x across).
// Turbulent fractal noise scrolls out of the pipe; a cone mask eaten by the noise gives the
// flickering tongues; colour runs from a blue-white core to yellow, orange and dark red tips.

uniform float intensity : hint_range(0.0, 1.0) = 0.0;   // 0 off .. 1 full pop
uniform float reach : hint_range(0.0, 1.0) = 1.0;       // how far down the plane it burns
uniform float seed = 0.0;
uniform float energy = 3.0;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}
float fbm(vec2 p) {
	float s = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) { s += a * vnoise(p); p *= 2.07; a *= 0.5; }
	return s;
}

void fragment() {
	float t = TIME;
	vec2 uv = UV;
	// Noise streams outwards from the nozzle, faster near the pipe.
	float n = fbm(vec2(uv.x * 3.0 + seed, uv.y * 4.0 - t * 9.0));
	float n2 = fbm(vec2(uv.x * 7.0 - seed, uv.y * 9.0 - t * 15.0));
	// Cone: wide at the nozzle, narrowing; wobble sideways further out.
	float y = uv.y / max(reach, 0.05);
	float w = mix(0.36, 0.03, clamp(y, 0.0, 1.0)) * (0.75 + 0.6 * n);
	float dx = abs(uv.x - 0.5 + (n2 - 0.5) * 0.22 * y);
	float body = smoothstep(w, w * 0.25, dx);
	// The tip is eaten by the turbulence: ragged tongues.
	body *= smoothstep(1.0, 0.55, y + (n - 0.5) * 0.6);
	body *= smoothstep(0.0, 0.04, uv.y);
	float heat = clamp(body * (1.25 - y) * (0.7 + 0.6 * n2), 0.0, 1.0);
	vec3 deep = vec3(0.5, 0.06, 0.01);
	vec3 orange = vec3(1.0, 0.36, 0.05);
	vec3 yellow = vec3(1.0, 0.8, 0.35);
	vec3 white = vec3(1.0, 0.97, 0.9);
	vec3 col = mix(deep, orange, smoothstep(0.05, 0.35, heat));
	col = mix(col, yellow, smoothstep(0.35, 0.65, heat));
	col = mix(col, white, smoothstep(0.7, 0.95, heat));
	// Blue core right at the nozzle.
	float core = smoothstep(0.18, 0.0, uv.y) * smoothstep(0.12, 0.0, abs(uv.x - 0.5));
	col = mix(col, vec3(0.35, 0.55, 1.0), core * 0.6);
	// Fade planes seen edge-on (no hard lines).
	float facing = abs(dot(NORMAL, VIEW));
	float a = heat * intensity * smoothstep(0.05, 0.45, facing);
	ALBEDO = col * a * energy;
	ALPHA = clamp(a, 0.0, 1.0);
}
