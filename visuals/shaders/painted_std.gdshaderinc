// PAINTED VELOCITY - stand-in for StandardMaterial3D with the painted light model.
// Covers the StandardMaterial3D features the game's imported models use (albedo colour/texture,
// vertex colour, roughness/metallic/specular with textures and channels, normal map, ambient
// occlusion, UV1 scale/offset, alpha scissor). PaintedStyle only converts materials whose
// features are all covered; anything else keeps its original material.
uniform vec4 albedo : source_color = vec4(1.0);
uniform sampler2D texture_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_albedo_tex = false;
uniform bool use_vertex_color = false;
uniform float roughness = 1.0;
uniform float metallic = 0.0;
uniform float specular = 0.5;
uniform sampler2D texture_roughness : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_roughness_tex = false;
uniform vec4 roughness_channel = vec4(1.0, 0.0, 0.0, 0.0);
uniform sampler2D texture_metallic : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_metallic_tex = false;
uniform vec4 metallic_channel = vec4(1.0, 0.0, 0.0, 0.0);
uniform sampler2D texture_normal : hint_roughness_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_normal_tex = false;
uniform float normal_scale = 1.0;
uniform sampler2D texture_ao : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_ao_tex = false;
uniform vec4 ao_channel = vec4(1.0, 0.0, 0.0, 0.0);
uniform float ao_light_affect = 0.0;
uniform vec3 uv1_scale = vec3(1.0);
uniform vec3 uv1_offset = vec3(0.0);
uniform float alpha_scissor_threshold = 0.5;

void vertex() {
	UV = UV * uv1_scale.xy + uv1_offset.xy;
}

void fragment() {
	vec4 a = albedo;
	if (use_albedo_tex) {
		a *= texture(texture_albedo, UV);
	}
	if (use_vertex_color) {
		a *= COLOR;
	}
	ALBEDO = a.rgb;
	float r = roughness;
	if (use_roughness_tex) {
		r *= dot(texture(texture_roughness, UV), roughness_channel);
	}
	ROUGHNESS = r;
	float m = metallic;
	if (use_metallic_tex) {
		m *= dot(texture(texture_metallic, UV), metallic_channel);
	}
	METALLIC = m;
	SPECULAR = specular;
	if (use_normal_tex) {
		NORMAL_MAP = texture(texture_normal, UV).rgb;
		NORMAL_MAP_DEPTH = normal_scale;
	}
	if (use_ao_tex) {
		AO = dot(texture(texture_ao, UV), ao_channel);
		AO_LIGHT_AFFECT = ao_light_affect;
	}
#ifdef PV_SCISSOR
	ALPHA = a.a;
	ALPHA_SCISSOR_THRESHOLD = alpha_scissor_threshold;
#endif
}

#include "res://visuals/shaders/painted_light.gdshaderinc"
