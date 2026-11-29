shader_type spatial;
render_mode unshaded, blend_add, cull_back, depth_draw_never, shadows_disabled;
// Volumetric exhaust flame. The mesh is just a box around the flame (local Z = out of the pipe);
// each pixel marches a ray through it and accumulates emission from a turbulent cone of flame:
// pipe-sized at the outlet, swelling, then breaking up into tongues at the tip. Animated 3D noise
// streams outwards; the hot inner core is blue-white, then yellow, orange and dark red at the edges.

uniform float intensity : hint_range(0.0, 1.0) = 0.0;
uniform float reach : hint_range(0.0, 1.0) = 1.0;
uniform float seed = 0.0;
uniform float half_w = 0.11;
uniform float length = 0.5;
uniform float radius0 = 0.035;
uniform float energy = 2.6;

varying vec3 v_obj;
varying vec3 v_cam;

void vertex() {
	v_obj = VERTEX;
	v_cam = (inverse(MODEL_MATRIX) * vec4(CAMERA_POSITION_WORLD, 1.0)).xyz;
}

float hash3(vec3 p) {
	p = fract(p * 0.3183099 + vec3(0.71, 0.113, 0.419));
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}
float noise3(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash3(i), hash3(i + vec3(1, 0, 0)), f.x),
				mix(hash3(i + vec3(0, 1, 0)), hash3(i + vec3(1, 1, 0)), f.x), f.y),
			mix(mix(hash3(i + vec3(0, 0, 1)), hash3(i + vec3(1, 0, 1)), f.x),
				mix(hash3(i + vec3(0, 1, 1)), hash3(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}
float fbm3(vec3 p) {
	return noise3(p) * 0.55 + noise3(p * 2.13) * 0.3 + noise3(p * 4.37) * 0.15;
}

vec3 ramp(float t) {
	vec3 c = mix(vec3(0.35, 0.03, 0.0), vec3(1.0, 0.28, 0.03), smoothstep(0.05, 0.35, t));
	c = mix(c, vec3(1.0, 0.68, 0.22), smoothstep(0.35, 0.65, t));
	c = mix(c, vec3(1.0, 0.95, 0.82), smoothstep(0.7, 1.0, t));
	return c;
}

void fragment() {
	vec3 ro = v_obj;
	vec3 rd = normalize(v_obj - v_cam);
	// Exit distance through the box (slab test).
	vec3 bmin = vec3(-half_w, -half_w, -length * 0.5);
	vec3 bmax = vec3(half_w, half_w, length * 0.5);
	vec3 inv = 1.0 / (rd + vec3(1e-6));
	vec3 t0 = (bmin - ro) * inv;
	vec3 t1 = (bmax - ro) * inv;
	vec3 tf = max(t0, t1);
	float tex = max(min(min(tf.x, tf.y), tf.z), 0.0);
	const int STEPS = 18;
	float dt = tex / float(STEPS);
	float t = dt * hash3(vec3(FRAGCOORD.xy, TIME * 60.0));
	vec3 acc = vec3(0.0);
	float L = length * max(reach, 0.08);
	float time = TIME * 1.0;
	for (int i = 0; i < STEPS; i++) {
		vec3 p = ro + rd * t;
		float z = p.z + length * 0.5;        // 0 at the outlet
		float z01 = z / L;
		if (z01 > 0.0 && z01 < 1.0) {
			// Turbulence streaming out of the pipe (faster near the outlet).
			vec3 q = vec3(p.xy * 26.0, z * 11.0 - time * 16.0) + seed;
			float n = fbm3(q);
			float n2 = fbm3(q * 1.9 + 7.3);
			// Cone profile: pipe-sized at the lip, swelling, then closing into ragged tongues.
			float r = mix(radius0 * 1.05, half_w * 0.8, sin(min(z01 * 1.6, 1.0) * 1.5708)) * (1.0 - pow(z01, 3.0));
			vec2 off = (vec2(n, n2) - 0.5) * 0.06 * z01;
			float d = length(p.xy + off) / max(r, 1e-3);
			float dens = smoothstep(1.0, 0.25, d + (n - 0.5) * 1.1 * z01);
			dens *= 1.0 - smoothstep(0.55, 1.0, z01 + (n2 - 0.5) * 0.5);
			float temp = dens * (1.2 - 0.9 * z01) * (0.75 + 0.5 * n);
			vec3 col = ramp(clamp(temp, 0.0, 1.0));
			// Blue-white core right out of the pipe.
			float core = (1.0 - smoothstep(0.0, 0.22, z01)) * (1.0 - smoothstep(0.0, 0.55, d));
			col = mix(col, vec3(0.55, 0.7, 1.0), core * 0.55);
			acc += col * dens * (0.6 + temp) * dt;
		}
		t += dt;
	}
	acc *= 38.0 * intensity;
	ALBEDO = acc * energy;
	ALPHA = clamp(max(acc.r, max(acc.g, acc.b)), 0.0, 1.0);
}
