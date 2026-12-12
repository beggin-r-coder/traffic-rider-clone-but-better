extends Node3D
class_name RaceFx
## Tyre effects in world space: smoke off the rear tyre when it slides or locks under hard braking,
## and dark skid marks laid on the road behind it (a pooled MultiMesh of thin quads, oldest reused).

const MARKS := 360
const MARK_STEP := 0.22          # metres between skid-mark quads

var smoke: GPUParticles3D
var marks: MultiMeshInstance3D
var _mm: MultiMesh
var _next := 0
var _last := Vector3.INF

func _ready() -> void:
	# Tyre smoke: lit, billowing puffs from a baked 8x8 flipbook (tools/gen_smoke_flipbook.py).
	# Each puff boils through the flipbook over its life, swells, turns slowly and fades; the
	# emitter stays in world space so a trail is left behind the bike.
	smoke = GPUParticles3D.new()
	smoke.amount = 110 if Game.effects_quality >= 1 else 40
	smoke.lifetime = 2.0
	smoke.local_coords = false
	smoke.emitting = false
	smoke.fixed_fps = 30
	smoke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	smoke.visibility_aabb = AABB(Vector3(-40, -2, -40), Vector3(80, 14, 80))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.12
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 75.0
	pm.initial_velocity_min = 0.4
	pm.initial_velocity_max = 1.6
	pm.gravity = Vector3(0, 0.35, 0)
	pm.damping_min = 0.8
	pm.damping_max = 1.6
	pm.angle_min = 0.0
	pm.angle_max = 360.0
	pm.angular_velocity_min = -25.0
	pm.angular_velocity_max = 25.0
	pm.scale_min = 0.5
	pm.scale_max = 1.25
	pm.anim_speed_min = 1.0
	pm.anim_speed_max = 1.0
	pm.anim_offset_max = 0.12
	var c := Curve.new()
	c.add_point(Vector2(0, 0.3))
	c.add_point(Vector2(0.35, 1.3))
	c.add_point(Vector2(1, 2.8))
	var ct := CurveTexture.new()
	ct.curve = c
	pm.scale_curve = ct
	var a := Gradient.new()
	a.set_color(0, Color(0.8, 0.8, 0.82, 0.0))
	a.add_point(0.06, Color(0.8, 0.8, 0.82, 0.5))
	a.add_point(0.5, Color(0.78, 0.78, 0.8, 0.26))
	a.set_color(a.get_point_count() - 1, Color(0.75, 0.75, 0.78, 0.0))
	var at := GradientTexture1D.new()
	at.gradient = a
	pm.color_ramp = at
	smoke.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(1.1, 1.1)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.particles_anim_h_frames = 8
	m.particles_anim_v_frames = 8
	m.particles_anim_loop = false
	m.vertex_color_use_as_albedo = true
	m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	m.albedo_texture = preload("res://assets/fx/smoke_flipbook.png")
	m.roughness = 1.0
	m.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	m.proximity_fade_enabled = true
	m.proximity_fade_distance = 0.5
	m.backlight_enabled = true
	m.backlight = Color(0.35, 0.35, 0.35)
	q.material = m
	smoke.draw_pass_1 = q
	add_child(smoke)

	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.use_colors = true
	var mq := QuadMesh.new()
	mq.size = Vector2(0.1, MARK_STEP * 1.15)
	mq.orientation = PlaneMesh.FACE_Y
	_mm.mesh = mq
	_mm.instance_count = MARKS
	_mm.visible_instance_count = 0
	marks = MultiMeshInstance3D.new()
	marks.multimesh = _mm
	marks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mm := StandardMaterial3D.new()
	mm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mm.vertex_color_use_as_albedo = true
	mm.albedo_color = Color(0.02, 0.02, 0.02, 1.0)
	mm.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	marks.material_override = mm
	add_child(marks)

## Called every frame: `contact` = rear tyre contact point (world), `heading` = travel direction,
## `up` = road normal, `amount` 0..1 = how hard the tyre is sliding / locked.
func update_tyre(contact: Vector3, heading: Vector3, up: Vector3, amount: float) -> void:
	smoke.emitting = amount > 0.3
	if smoke.emitting:
		smoke.global_position = contact + up * 0.12
		smoke.amount_ratio = clampf(amount * 1.2, 0.3, 1.0)
	if amount < 0.25:
		_last = Vector3.INF
		return
	if _last == Vector3.INF:
		_last = contact
		return
	var seg := contact - _last
	if seg.length() < MARK_STEP:
		return
	var mid := (_last + contact) * 0.5 + up * 0.012
	var fwd := seg.normalized()
	var right := fwd.cross(up).normalized()
	var b := Basis(right, up, -fwd)
	_mm.set_instance_transform(_next, Transform3D(b, mid))
	_mm.set_instance_color(_next, Color(0, 0, 0, clampf(amount, 0.3, 0.75)))
	_next = (_next + 1) % MARKS
	_mm.visible_instance_count = mini(_mm.visible_instance_count + 1, MARKS)
	marks.custom_aabb = AABB(contact - Vector3(400, 50, 400), Vector3(800, 100, 800))
	_last = contact
