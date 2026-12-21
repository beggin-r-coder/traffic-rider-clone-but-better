extends MeshInstance3D
class_name ComicPost
## Screen-space ink pass for the Comic (2) and Manga (3) art styles: a full-screen quad parented
## to a camera, drawn with visuals/shaders/comic_post.gdshader. It lives on its own render layer
## so mirrors, the wet-road reflection camera and reflection probes never see it.

const LAYER := 1 << 19

## Adds the pass under `cam` when the current art style wants it. Returns it (or null).
static func attach(cam: Camera3D) -> ComicPost:
	if cam == null or Game.art_style < 2 or Game.has_flag("noink"):
		return null
	var p := ComicPost.new()
	p.name = "ComicPost"
	var q := QuadMesh.new()
	q.size = Vector2(2, 2)
	p.mesh = q
	p.layers = LAYER
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.extra_cull_margin = 16384.0
	p.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	var m := ShaderMaterial.new()
	m.shader = load("res://visuals/shaders/comic_post.gdshader")
	m.render_priority = Material.RENDER_PRIORITY_MIN
	m.set_shader_parameter("mono", Game.art_style == 3)
	if Game.art_style == 3:
		m.set_shader_parameter("moonlight", Game.time_of_day == Game.TimeOfDay.NIGHT)
		m.set_shader_parameter("line_px", 1.14)
		m.set_shader_parameter("value_edge", 0.235)
		m.set_shader_parameter("hatch_px", 4.15)
	if Game.has_flag("ink"):
		m.set_shader_parameter("strength", float(Game.flag("ink", "1")))
	p.material_override = m
	p.position = Vector3(0, 0, -0.2)
	cam.add_child(p)
	return p

var _env: Environment

func _ready() -> void:
	# The environment may be assigned later in the same frame; look for it once things settle.
	_hook_env.call_deferred()

func _process(_delta: float) -> void:
	if _env == null:
		_hook_env()
	elif material_override:
		_push(_env)

func _exit_tree() -> void:
	if _env:
		unprepare_env(_env)
		_env = null

func _hook_env() -> void:
	if _env != null or not is_inside_tree():
		return
	var cam := get_parent() as Camera3D
	var env: Environment = cam.environment if cam else null
	if env == null:
		env = get_viewport().find_world_3d().environment
	if env == null:
		var we := get_tree().root.find_child("WorldEnvironment", true, false) as WorldEnvironment
		env = we.environment if we else null
	if env == null:
		return
	_env = env
	prepare_env(env)
	_push(env)

func _push(env: Environment) -> void:
	var m := material_override as ShaderMaterial
	m.set_shader_parameter("hdr_exposure", _hdr_exposure(env))
	m.set_shader_parameter("agx_contrast", env.tonemap_agx_contrast)
	# Same white as the engine: Mobile limits AgX to 2.0, the others use max(2, white).
	var method := RenderingServer.get_current_rendering_method()
	var mobile := method == "mobile"
	m.set_shader_parameter("linear_out", method != "gl_compatibility")
	m.set_shader_parameter("srgb_in", method == "gl_compatibility")
	m.set_shader_parameter("agx_white", 2.0 if mobile else maxf(2.0, env.tonemap_white))
	if Game.has_flag("pvdump") and Engine.get_process_frames() % 60 == 0:
		print("[comic] exp=%.3f contrast=%.3f white=%.2f tm=%d" % [_hdr_exposure(env), env.tonemap_agx_contrast, env.tonemap_white, env.tonemap_mode])

## The screen texture holds linear HDR colour (before tonemapping) on every renderer, and the
## environment's tonemapper would run again on the inked result (grey paper, crushed ink). So
## the pass tonemaps the frame itself and the environment is switched to Linear at exposure 1
## while the pass is active (the original values are kept in metadata; unprepare_env puts them
## back).
static func prepare_env(env: Environment) -> void:
	if env == null:
		return
	if not env.has_meta("comic_tm"):
		env.set_meta("comic_tm", env.tonemap_mode)
		env.set_meta("comic_exp", env.tonemap_exposure)
	elif env.tonemap_mode != Environment.TONE_MAPPER_LINEAR or env.tonemap_exposure != 1.0:
		# Something re-graded the environment since: take its new values as the originals.
		env.set_meta("comic_tm", env.tonemap_mode)
		env.set_meta("comic_exp", env.tonemap_exposure)
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.tonemap_exposure = 1.0

static func unprepare_env(env: Environment) -> void:
	if env == null or not env.has_meta("comic_tm"):
		return
	env.tonemap_mode = env.get_meta("comic_tm")
	env.tonemap_exposure = env.get_meta("comic_exp")
	env.remove_meta("comic_tm")
	env.remove_meta("comic_exp")

func _hdr_exposure(env: Environment) -> float:
	if env.tonemap_mode != Environment.TONE_MAPPER_LINEAR or env.tonemap_exposure != 1.0:
		prepare_env(env)
	return float(env.get_meta("comic_exp", 1.0))
