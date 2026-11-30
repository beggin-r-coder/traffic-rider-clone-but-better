shader_type spatial;
// Rock prop with snow settled on its upward-facing surfaces (world-space normal), broken up by
// noise so the snow line is irregular; the rock texture shows on the sides.
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap;
uniform vec3 snow_color : source_color = vec3(0.9, 0.93, 0.97);

varying vec3 wn;
varying vec3 wp;

void vertex() {
	wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float noise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}

void fragment() {
	vec3 rock = texture(albedo_tex, UV).rgb * vec3(0.85, 0.88, 0.95);
	float n = noise(wp.xz * 1.7) * 0.6 + noise(wp.xz * 6.0) * 0.4;
	float cover = smoothstep(0.35, 0.65, wn.y + (n - 0.5) * 0.5);
	ALBEDO = mix(rock, snow_color, cover);
	NORMAL_MAP = mix(texture(normal_tex, UV).rgb, vec3(0.5, 0.5, 1.0), cover);
	ROUGHNESS = mix(0.85, 0.55, cover);
	SPECULAR = mix(0.3, 0.45, cover);
}
