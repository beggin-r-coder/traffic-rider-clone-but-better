shader_type spatial;
render_mode cull_back;
// Open sea: two scrolling wave normal layers (procedural), sky reflection through the engine's
// radiance, deep blue-green colour, and a band of animated foam where it meets the beach
// (UV.x = metres from the guard rail; the shoreline is around 25-30 m).

uniform vec3 deep = vec3(0.02, 0.09, 0.14);
uniform vec3 shallow = vec3(0.07, 0.24, 0.26);

varying vec3 wpos;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}
float waves(vec2 p, float t) {
	return noise(p * 0.35 + vec2(t * 0.05, t * 0.03)) * 0.5
		+ noise(p * 0.9 - vec2(t * 0.09, -t * 0.04)) * 0.3
		+ noise(p * 2.3 + vec2(-t * 0.16, t * 0.11)) * 0.2;
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float t = TIME;
	vec2 p = wpos.xz;
	float e = 0.25;
	float h = waves(p, t);
	float hx = waves(p + vec2(e, 0.0), t);
	float hz = waves(p + vec2(0.0, e), t);
	// Calmer far away (less aliasing / shimmer).
	float far = clamp(length(wpos - CAMERA_POSITION_WORLD) / 400.0, 0.0, 1.0);
	float amp = mix(1.6, 0.4, far);
	vec3 n_world = normalize(vec3((h - hx) * amp, 1.0, (h - hz) * amp));
	NORMAL = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz);
	float shore = UV.x;
	float shallow_k = 1.0 - smoothstep(28.0, 90.0, shore);
	vec3 col = mix(deep, shallow, shallow_k);
	// Foam: breaking lines rolling in to the beach.
	float band = 1.0 - smoothstep(27.0, 40.0, shore);
	float rollers = smoothstep(0.62, 0.95, sin(shore * 0.9 + t * 1.6 + noise(p * 0.2) * 4.0) * 0.5 + 0.5);
	float foam = band * (rollers * 0.8 + (1.0 - smoothstep(27.0, 31.0, shore)) * 0.7) * (0.6 + 0.6 * noise(p * 1.7 + t * 0.4));
	foam = clamp(foam, 0.0, 1.0);
	ALBEDO = mix(col, vec3(0.88, 0.9, 0.9), foam);
	ROUGHNESS = mix(0.04, 0.8, foam);
	METALLIC = 0.0;
	SPECULAR = 0.6;
}
