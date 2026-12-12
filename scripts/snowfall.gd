extends Node3D
class_name Snowfall
## Snow route + weather on: soft flakes drifting down around the rider (world-space particles in a
## box that follows the camera), lightly swirling. Replaces the rain effects on that route.

var rider: Rider
var flakes: GPUParticles3D

func setup(r: Rider) -> void:
	rider = r
	flakes = GPUParticles3D.new()
	flakes.amount = [600, 1500, 2600][clampi(Game.effects_quality, 0, 2)]
	flakes.lifetime = 5.0
	flakes.preprocess = 5.0
	flakes.local_coords = false
	flakes.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	flakes.visibility_aabb = AABB(Vector3(-60, -30, -80), Vector3(120, 60, 160))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(16, 6, 26)
	pm.direction = Vector3.DOWN
	pm.spread = 25.0
	pm.initial_velocity_min = 0.8
	pm.initial_velocity_max = 1.8
	pm.gravity = Vector3(0, -0.6, 0)
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 1.2
	pm.turbulence_noise_scale = 3.0
	pm.turbulence_influence_min = 0.05
	pm.turbulence_influence_max = 0.15
	pm.scale_min = 0.6
	pm.scale_max = 1.4
	flakes.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(0.06, 0.06)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.albedo_color = Color(1, 1, 1, 0.85)
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 1))
	g.set_color(1, Color(1, 1, 1, 0))
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.fill = GradientTexture2D.FILL_RADIAL
	gt.fill_from = Vector2(0.5, 0.5)
	gt.fill_to = Vector2(1.0, 0.5)
	gt.width = 32
	gt.height = 32
	m.albedo_texture = gt
	q.material = m
	flakes.draw_pass_1 = q
	add_child(flakes)

func _process(_dt: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam:
		flakes.global_position = cam.global_position + (-cam.global_basis.z) * 12.0 + Vector3.UP * 3.0
