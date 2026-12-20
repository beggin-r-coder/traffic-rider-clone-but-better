shader_type spatial;
render_mode cull_disabled, depth_draw_opaque;
// 3D roadside trees (scripts/tree_gen.gd): bark and foliage in one surface, one draw call.
// Foliage (UV >= 0): alpha-cut cards from the foliage atlas, canopy-volume normals, backlight.
// Bark (negative UV): tiled inside the atlas' bark cell (1024..2048 px on both axes).
// UV2: x = height in the tree, y = floor(random * 16) + AO. INSTANCE_CUSTOM.r = per-tree random.
uniform sampler2D tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec3 tint : source_color = vec3(1.0);
uniform float wind = 1.0;
uniform float tex_px = 2048.0;
instance uniform float snow = 0.0; // snow route: frost on the upward-facing foliage (set per node)

varying float v_ao;
varying float v_rand;
varying float v_leaf;

void vertex() {
	vec3 ip = MODEL_MATRIX[3].xyz;
	float ph = fract(ip.x * 0.137 + ip.z * 0.171) * 6.2831853;
	float h = UV2.x;
	float vr = floor(UV2.y) / 16.0;
	v_leaf = UV.x >= 0.0 ? 1.0 : 0.0;
	// Whole-tree sway grows with height; leaves also flutter a little along their normal.
	vec2 sway = vec2(sin(TIME * 1.1 + ph), cos(TIME * 0.8 + ph * 1.3)) * 0.05 * h * h * wind;
	VERTEX.xz += sway * mix(0.7, 1.0, v_leaf);
	VERTEX += NORMAL * sin(TIME * 2.7 + vr * 37.0 + ph) * 0.035 * wind * h * v_leaf;
	v_ao = fract(UV2.y);
	v_rand = INSTANCE_CUSTOM.r;
}

void fragment() {
	// Cards are lit from both sides with the canopy normal, not their flipped face normal.
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	vec3 var_tint = mix(vec3(0.86, 0.92, 0.82), vec3(1.1, 1.08, 0.94), v_rand);
	if (v_leaf > 0.5) {
		vec4 c = texture(tex, UV);
		// Keep thin twigs from dissolving in the distance (coverage drops with each mip).
		vec2 px = UV * tex_px;
		float lod = max(log2(max(length(dFdx(px)), length(dFdy(px)))), 0.0);
		ALPHA = c.a * (1.0 + lod * 0.45);
		ALPHA_SCISSOR_THRESHOLD = 0.5;
		ALBEDO = c.rgb * 1.1 * tint * var_tint * mix(0.68, 1.05, v_ao);
		if (snow > 0.0) {
			float up = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).y;
			float lum = dot(c.rgb, vec3(0.3, 0.6, 0.1));
			float s = snow * smoothstep(0.15, 0.55, up + lum * 1.0 - 0.3 + v_rand * 0.25) * smoothstep(0.45, 0.85, v_ao);
			ALBEDO = mix(ALBEDO, vec3(0.92, 0.95, 1.0), s * 0.8);
			// Snow catches the bright overcast sky even on the shaded side.
			EMISSION = vec3(0.1, 0.11, 0.13) * s;
		}
		BACKLIGHT = vec3(0.45, 0.52, 0.2) * v_ao;
		ROUGHNESS = 0.78;
		SPECULAR = 0.3;
	} else {
		vec2 tuv = vec2(0.5) + fract(UV) * 0.5;
		vec4 c = textureGrad(tex, tuv, dFdx(UV) * 0.5, dFdy(UV) * 0.5);
		ALPHA = 1.0;
		ALPHA_SCISSOR_THRESHOLD = 0.5;
		ALBEDO = c.rgb * vec3(1.15, 1.0, 0.85) * mix(vec3(1.0), tint, 0.5) * mix(0.95, 1.12, v_rand) * mix(0.6, 1.0, v_ao);
		ROUGHNESS = 0.92;
		SPECULAR = 0.2;
	}
	AO = v_ao;
	AO_LIGHT_AFFECT = 0.2;
}
