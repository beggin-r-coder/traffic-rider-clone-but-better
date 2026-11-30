shader_type canvas_item;
// Speed / motion blur: samples the frame along the line from the vanishing point, strongest at
// the left and right of the screen (where passing cars and roadside objects are), weaker at the
// top, and none in the centre or the bottom middle (the road ahead, the bike and the rider's
// hands stay sharp). Light chromatic fringe.
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float amount = 0.0;          // 0..1
uniform vec2 focus = vec2(0.5, 0.42);
uniform int samples = 10;

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 dir = uv - focus;
	float side = smoothstep(0.12, 0.45, abs(dir.x));                 // left / right edges
	float top = smoothstep(0.18, 0.42, -dir.y) * 0.5;                  // sky / overhead, gentler
	float m = max(side, top);
	// Below the horizon in the middle: the bike, the rider's hands and the road just ahead.
	m *= mix(1.0, smoothstep(0.2, 0.36, abs(dir.x)), step(0.08, dir.y));
	float k = amount * m * 0.11;
	vec3 acc = vec3(0.0);
	float wsum = 0.0;
	for (int i = 0; i < samples; i++) {
		float t = float(i) / float(samples - 1);
		vec2 o = dir * vec2(1.0, 0.7) * k * t;
		float w = 1.0 - t * 0.55;
		acc.r += texture(screen_tex, uv - o * 1.1).r * w;
		acc.g += texture(screen_tex, uv - o).g * w;
		acc.b += texture(screen_tex, uv - o * 0.9).b * w;
		wsum += w;
	}
	COLOR = vec4(acc / wsum, smoothstep(0.0, 0.01, k));
}
