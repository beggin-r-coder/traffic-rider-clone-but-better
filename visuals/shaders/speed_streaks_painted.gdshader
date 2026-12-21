shader_type canvas_item;
// PAINTED VELOCITY - illustrated speed streaks (Painted art style; replaces speed_lines).
// Crisp tapered strokes like hand-inked anime speed lines: long thin wedges radiating from the
// vanishing point, densest at the frame edges, a warm light tint with a few cool accents.
// Same uniforms as shaders/speed_lines.gdshader so the HUD drives it unchanged.
uniform bool manga = false;
uniform float amount = 0.0;
uniform float aspect = 1.777;
uniform vec3 tint_warm : source_color = vec3(1.0, 0.96, 0.88);
uniform vec3 tint_cool : source_color = vec3(0.75, 0.85, 1.0);

float hash(float n) { return fract(sin(n) * 43758.5453); }

void fragment() {
	vec2 p = (UV - vec2(0.5, 0.46)) * vec2(aspect, 1.0);
	float r = length(p);
	float a = atan(p.y, p.x) / 6.2831853 + 0.5;
	float CELLS = manga ? 390.0 : 150.0;
	float cell = floor(a * CELLS);
	float h = hash(cell);
	float h2 = hash(cell + 31.7);
	// Each live cell carries one stroke sliding outwards; length and speed vary per stroke.
	float live = step(0.62 - 0.25 * amount, h);
	float t = fract(h2 * 5.0 + TIME * (1.6 + h * 2.2));
	float head = mix(0.3, 1.5, t);
	float len = mix(0.18, 0.55, h2) * (0.6 + 0.6 * amount);
	float along = clamp((head - r) / len, 0.0, 1.0);          // 0 at the head .. 1 at the tail
	float inside = step(r, head) * step(head - len, r);
	// Tapered wedge: full width near the head, thinning to a point at the tail.
	float width = (1.0 - along) * mix(0.25, 0.55, h);
	float x = abs(fract(a * CELLS) - 0.5) * 2.0;
	float aa = fwidth(a * CELLS) * 2.0;
	float stroke = 1.0 - smoothstep(width - aa, width + aa, x);
	float mask = smoothstep(0.34, 0.8, r);
	vec3 col = mix(tint_warm, tint_cool, step(0.85, h2));
	if (manga) {
		mask *= smoothstep(0.22,0.45,abs(UV.x-0.5));
		col = mix(tint_warm,tint_cool,step(0.6,h2));
	}
	COLOR = vec4(col, stroke * inside * live * mask * amount * (manga ? 0.92 : 0.5));
}
