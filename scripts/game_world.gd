extends Node3D
## Main gameplay scene: builds the world, runs the simulation loop, scoring and game flow.
## Also hosts the autopilot used by the --autotest / --shot dev flags.

enum State { COUNTDOWN, RIDING, CRASHED, OVER }

const SCORE_SPEED := 100.0 / 3.6       # score only accrues above 100 km/h
const NEAR_MISS_POINTS := 300
const COMBO_WINDOW := 4.0
const COMBO_MAX := 10
const HIGH_SPEED := 200.0 / 3.6         # high-speed bonus above 200 km/h

var road: Road
var traffic: Traffic
var rider: Rider
var hud: Hud
var audio: BikeAudio
var sun: DirectionalLight3D
var env: Environment
var backdrop: MeshInstance3D
var headlight: SpotLight3D
var sparks: GPUParticles3D
var sky_info := {}
var street_lights: StreetLightPool
var painted: PaintedStyle

var state := State.COUNTDOWN
var countdown := 3.0
var score := 0.0
var combo := 0
var combo_timer := 0.0
var near_misses := 0
var run_time := 0.0
var perf: PerfGovernor
var time_left := 60.0
var next_checkpoint := 2500.0
var oncoming_time := 0.0
var top_speed := 0.0
var paused := false
## Bonus streaks: points build up while the streak lasts and are banked (popup) when it ends.
## name -> {"on": bool, "t": seconds, "pts": float}
var streaks := {"HIGH SPEED": {"on": false, "t": 0.0, "pts": 0.0},
	"ONCOMING": {"on": false, "t": 0.0, "pts": 0.0},
	"WHEELIE": {"on": false, "t": 0.0, "pts": 0.0}}
var _thr_in := 0.0
var _brk_in := 0.0
var _slowmo_t := -1.0      # real seconds since the crash slow-motion started

# test harness
var autopilot := false
var _auto_lane := Road.LANE_W * 0.5
var _auto_log_t := 0.0
var _auto_stage := 0
var _until := 0.0
var _shot_times: Array = []
var _shot_dir := ""
var _shot_path := ""
var _shot_at := 0.0
var _crash_count := 0
var _gem_revives := 0          # revives bought with gems this run
var _ad_revives := 0           # revives earned by watching an ad this run
var _crash_v := 0.0            # speed (m/s) at the moment of the crash
var _crash_d := 0.0            # lateral position at the moment of the crash
var _invuln := 0.0             # seconds of traffic immunity left after a revive
var _blink_t := 0.0
const REVIVE_OFFER_SECONDS := 7.0
var _sim_time := 0.0
var _quitting := false
var _max_lean := 0.0
var _max_k := 0.0

func _ready() -> void:
	_cpuprof = Game.has_flag("cpuprof")
	var night := Game.time_of_day == Game.TimeOfDay.NIGHT
	var two_way := Game.mode == Game.Mode.TWO_WAY
	_apply_quality()
	_build_environment()
	road = Road.new()
	road.name = "Road"
	add_child(road)
	road.lamps_on = night or Game.rain
	road.route = Game.route
	road.setup(Game.run_seed, two_way, night)
	traffic = Traffic.new()
	traffic.name = "Traffic"
	add_child(traffic)
	traffic.setup(road, Game.run_seed, two_way, night)
	traffic.lights_on = night or Game.rain
	if road.lamps_on:
		street_lights = StreetLightPool.new()
		street_lights.name = "StreetLights"
		add_child(street_lights)
		street_lights.setup(road, [3, 5, 7][clampi(Game.scenery_detail, 0, 2)], night)
	traffic.near_miss.connect(_on_near_miss)
	traffic.passed.connect(_on_passed)
	traffic.honk.connect(_on_honk)
	rider = Rider.new()
	rider.name = "Rider"
	add_child(rider)
	rider.road = road
	rider.assist = Game.assist
	rider.power_mult = 1.0 + 0.07 * Game.upgrade_level("engine")
	rider.top_mult = 1.0 + 0.02 * Game.upgrade_level("engine")
	rider.brake_mult = 1.0 + 0.08 * Game.upgrade_level("brakes")
	rider.handling_mult = rider.base_handling * (1.0 + 0.05 * Game.upgrade_level("handling"))
	rider.bike.set_paint(Game.bike_color)
	rider.reset_at(4.0, Road.LANE_W * 0.5)
	rider.set_view(Game.view)
	rider.crashed.connect(_on_crash)
	rider.gear_changed.connect(_on_gear)
	if night or Game.rain:
		headlight = SpotLight3D.new()
		headlight.light_color = Color(1.0, 0.96, 0.88)
		headlight.light_energy = 28.0
		headlight.spot_range = 120.0
		headlight.spot_angle = 30.0
		headlight.spot_angle_attenuation = 0.7
		headlight.spot_attenuation = 0.9
		headlight.position = Vector3(0, 0.95, -1.05)
		headlight.rotation.x = deg_to_rad(-4.0)
		headlight.shadow_enabled = false
		rider.bike.lean_node.add_child(headlight)
	_build_sparks()
	road.update_stream(rider.s)
	for i in 40:
		road.update_stream(rider.s)
	# Pre-populate some traffic ahead so the road is never empty at the start.
	for i in 14:
		traffic._try_spawn(rider.s - 150.0, 30.0)
	rider.update_visuals(0.0)
	audio = BikeAudio.new()
	audio.name = "Audio"
	add_child(audio)
	audio.popped.connect(func(dl: float, st: float): rider.bike.flame(dl, st))
	hud = Hud.new()
	hud.name = "HUD"
	add_child(hud)
	hud.setup(self)
	perf = PerfGovernor.new()
	perf.name = "PerfGovernor"
	add_child(perf)
	perf.setup(Game.quality, self)
	perf.on_struggle = func():
		if rain:
			rain.half_rate = true
		if rider and rider.bike:
			rider.bike.mirror_half_rate = true
	# Live fallbacks when frames stay under 40 fps (e.g. the phone heats up), least visible first.
	perf.fallbacks = [
		func():
			if rain:
				rain.half_rate = true
			if rider and rider.bike:
				rider.bike.mirror_half_rate = true,
		func():
			if rider and rider.probe:
				rider.probe.update_mode = ReflectionProbe.UPDATE_ONCE,
		func():
			get_viewport().msaa_3d = Viewport.MSAA_DISABLED,
		func():
			if sun:
				sun.shadow_enabled = false,
		func(): get_viewport().scaling_3d_scale = minf(get_viewport().scaling_3d_scale, 0.85),
		func(): get_viewport().scaling_3d_scale = minf(get_viewport().scaling_3d_scale, 0.72),
	]
	if Game.has_flag("nohud"):
		hud.visible = false
	if Game.rain:
		_setup_rain()
	# Art style layer (docs/PAINTED_VELOCITY.md): Painted converts materials as nodes appear;
	# Original puts back anything a previous Painted run changed.
	if Game.art_style >= 1:
		painted = PaintedStyle.new()
		add_child(painted)
		ComicPost.attach(rider.camera)
	else:
		PaintedStyle.restore_all()
	if Game.mode == Game.Mode.TIME_TRIAL:
		time_left = 60.0
	# --- dev flags ---
	autopilot = Game.has_flag("autotest") or Game.has_flag("auto") or Game.benchmarking
	_until = float(Game.flag("until", "0"))
	if Game.has_flag("shot"):
		autopilot = autopilot or not Game.has_flag("noauto")
		_shot_path = String(Game.flag("shot"))
		_shot_at = float(Game.flag("at", "6"))
	if Game.has_flag("shots"):
		autopilot = true
		_shot_dir = String(Game.flag("shots"))
		DirAccess.make_dir_recursive_absolute(_shot_dir)
		_shot_times = [0.5, 3.5, 8.0, 14.0, 22.0, 32.0]
		if Game.has_flag("times"):
			_shot_times = []
			for x in String(Game.flag("times")).split(","):
				_shot_times.append(float(x))
	rider.autopilot_shifts = autopilot
	if Game.has_flag("nocountdown") or autopilot:
		countdown = 0.6 if autopilot else 0.0
	if Game.has_flag("pauseshot"):
		# Dev: open the pause menu after a moment and screenshot it (--pauseshot=PATH).
		get_tree().create_timer(2.5, true, false, true).timeout.connect(func():
			hud.toggle_pause()
			await get_tree().create_timer(0.6, true, false, true).timeout
			print("[pauseshot] vp=%s root=%s panel=%s" % [get_viewport().get_visible_rect().size, hud.root.size, hud.pause_panel.size if hud.pause_panel else Vector2.ZERO])
			await Game.save_shot(String(Game.flag("pauseshot")))
			get_tree().quit())
	if autopilot:
		print("[autotest] start mode=%s time=%s rain=%s seed=%d view=%d sky=%s" % [Game.MODE_NAMES[Game.mode], Game.TIME_NAMES[Game.time_of_day], str(Game.rain), Game.run_seed, Game.view, str(sky_info.get("id", -1))])

# ------------------------------------------------------------------ rain

var rain: Rain

func _setup_rain() -> void:
	if Game.route == Game.Route.SNOW:
		# Snowfall instead of rain: flakes, a little less grip, no wet-road mirror.
		var sf := Snowfall.new()
		sf.name = "Snowfall"
		add_child(sf)
		sf.setup(rider)
		rider.grip = 0.82
		return
	rain = Rain.new()
	rain.name = "Rain"
	add_child(rain)
	rain.setup(rider, road, self)
	rider.grip = 0.78
	CarFactory.set_wet(true)
	CarPack.set_wet(true)
	road.set_wet(true)
	# Rain-soaked foliage under a grey sky reads darker and a little cooler.
	Vegetation.set_tint(Color(0.78, 0.84, 0.8) if Game.time_of_day != Game.TimeOfDay.NIGHT else Color(0.85, 0.9, 0.9))
	CarFactory.set_night(true)          # lights on in the rain
	audio.raining = true
	var rm: ShaderMaterial = road._mat_road
	rm.set_shader_parameter("wetness", 1.0)
	rm.set_shader_parameter("puddles", 1.0)
	var rt := rain.reflection_texture()
	rm.set_shader_parameter("has_reflection", rt != null)
	rm.set_shader_parameter("streak_taps", 10 if Game.road_reflections >= 2 else 6)
	rm.set_shader_parameter("debug_view", int(Game.flag("roaddebug", "0")))
	rm.set_shader_parameter("sky_spec_cut", 0.0 if Game.time_of_day == Game.TimeOfDay.NIGHT else 1.0)
	if rt:
		rm.set_shader_parameter("reflection_tex", rt)
	rider.bike.set_wet.call_deferred(true)

# ------------------------------------------------------------------ environment

## Phones have very high-DPI screens; render 3D below native resolution on lower settings.
func _apply_quality() -> void:
	var vp := get_viewport()
	vp.scaling_3d_scale = clampf(Game.render_scale, 0.5, 1.0)
	vp.msaa_3d = [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X][clampi(Game.antialiasing, 0, 2)]
	# Shadow map resolution follows the shadow setting (the atlas is shared by the whole scene).
	RenderingServer.directional_shadow_atlas_set_size([1024, 1024, 2048, 4096][clampi(Game.shadow_quality, 0, 3)], true)
	if Game.has_flag("shot") or Game.has_flag("shots"):
		vp.scaling_3d_scale = 1.0

func _build_environment() -> void:
	var tod := Game.time_of_day
	var we := WorldEnvironment.new()
	env = Environment.new()
	# --- sky: a cloudy panorama picked for the time of day ---
	# Rain: overcast skies (night keeps its own).
	var sky_tod := tod
	if Game.rain and tod != Game.TimeOfDay.NIGHT:
		sky_tod = Game.TimeOfDay.CLOUDY
	var sky_id := int(Game.flag("sky", str(SkyLibrary.pick(sky_tod, Game.run_seed))))
	var sky_e := SkyLibrary.entry(sky_id)
	var pano: Texture2D = load(SkyLibrary.path(sky_id))
	var v_range := float(sky_e.get("v_range", 1.0))
	var info := SkyLibrary.analyze(pano, v_range)
	# Sun position measured on the HDR source (more precise than the clipped LDR image).
	info["sun_u"] = float(sky_e["sun_u"])
	info["sun_v"] = float(sky_e["sun_v"])
	sky_info = info
	sky_info["id"] = sky_e["id"]
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = preload("res://shaders/sky_panorama.gdshader")
	sky_mat.set_shader_parameter("panorama", pano)
	sky_mat.set_shader_parameter("v_range", v_range)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = [Sky.RADIANCE_SIZE_64, Sky.RADIANCE_SIZE_128, Sky.RADIANCE_SIZE_128, Sky.RADIANCE_SIZE_256][Game.preset if Game.preset <= 3 else Game.quality]
	sky.process_mode = Sky.PROCESS_MODE_QUALITY
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.05
	env.tonemap_white = 6.0
	env.glow_enabled = Game.bloom
	env.glow_intensity = 0.6
	env.glow_bloom = 0.05
	env.glow_hdr_threshold = 1.2
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_depth_curve = 1.6
	env.fog_sky_affect = 0.0
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.12
	env.adjustment_contrast = 1.08
	sun = DirectionalLight3D.new()
	sun.shadow_enabled = Game.shadow_quality > 0 and not Game.has_flag("noshadow")
	# Medium: one cascade (cheapest); High: two; Ultra: four cascades reaching further.
	sun.directional_shadow_mode = [DirectionalLight3D.SHADOW_ORTHOGONAL, DirectionalLight3D.SHADOW_ORTHOGONAL,
		DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS, DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS][clampi(Game.shadow_quality, 0, 3)]
	sun.directional_shadow_max_distance = [50.0, 50.0, 70.0, 110.0][clampi(Game.shadow_quality, 0, 3)]
	sun.shadow_blur = 1.0
	# Rotate the panorama so its sun sits where it lights the scene nicely at the start
	# (ahead for sunsets, off to the side during the day), then aim the light at it.
	var desired_az: float
	var exposure := 1.0
	var sun_energy := 1.5
	var amb_energy := 1.05
	var min_elev := deg_to_rad(12.0)
	match tod:
		Game.TimeOfDay.SUNSET:
			desired_az = deg_to_rad(-18.0)
			sky_mat.set_shader_parameter("sun_boost", 0.6)
			exposure = 0.92
			sun_energy = 1.5
			amb_energy = 1.0
			min_elev = deg_to_rad(6.0)
		Game.TimeOfDay.NIGHT:
			desired_az = deg_to_rad(25.0)
			exposure = 1.0          # the night panoramas are exposed dark already (real stars)
			sun_energy = 0.28
			amb_energy = 0.55
			sky_mat.set_shader_parameter("star_amount", 0.35)
			sky_mat.set_shader_parameter("sun_boost", 1.0)
		Game.TimeOfDay.CLOUDY:
			desired_az = deg_to_rad(40.0)
			sun_energy = 0.95
			amb_energy = 1.45
			sun.shadow_opacity = 0.55
		_:
			desired_az = deg_to_rad(-55.0)
			exposure = 0.9
	if Game.rain:
		exposure *= 0.85 if tod != Game.TimeOfDay.NIGHT else 0.45
		sun_energy *= 0.4
		amb_energy *= 1.25
		sky_mat.set_shader_parameter("sun_boost", 0.2)
	if Game.art_style >= 1:
		PaintedStyle.tune_sky(sky_mat, tod)
	var rot: float = desired_az - (float(info["sun_u"]) - 0.5) * TAU
	sky_mat.set_shader_parameter("rotation", rot)
	sky_mat.set_shader_parameter("exposure", exposure)
	var sun_dir := SkyLibrary.uv_to_dir(float(info["sun_u"]), float(info["sun_v"]), rot)
	# Keep the light a little above the horizon so shadows stay readable.
	var flat := Vector3(sun_dir.x, 0.0, sun_dir.z).normalized()
	var elev := clampf(asin(clampf(sun_dir.y, -1.0, 1.0)), min_elev, deg_to_rad(70.0))
	var light_dir := (flat * cos(elev) + Vector3.UP * sin(elev)).normalized()
	sun.basis = Basis.looking_at(-light_dir, Vector3.UP if absf(light_dir.y) < 0.99 else Vector3.FORWARD)
	var sc: Color = info["sun_color"]
	var scn := Color(sc.r, sc.g, sc.b) / maxf(maxf(sc.r, sc.g), maxf(sc.b, 0.001))
	sun.light_color = Color(1, 1, 1).lerp(scn, 0.55 if tod != Game.TimeOfDay.DAY else 0.3)
	sun.light_energy = sun_energy
	if tod == Game.TimeOfDay.NIGHT:
		sun.light_color = Color(0.62, 0.7, 1.0)
		sun.shadow_enabled = false
		env.glow_intensity = 0.9
		env.glow_hdr_threshold = 0.9
	# City at night: light spill from windows, signs and street lamps lifts the shadows.
	if Game.route == Game.Route.CITY and tod == Game.TimeOfDay.NIGHT:
		amb_energy *= 2.6
		env.tonemap_exposure *= 1.25
	env.ambient_light_energy = amb_energy
	# Fog takes the horizon colour of the panorama so the land melts into the sky.
	var hz: Color = info["horizon"]
	hz = Color(hz.r, hz.g, hz.b) * exposure
	env.fog_light_color = hz
	match tod:
		Game.TimeOfDay.NIGHT:
			env.fog_depth_begin = 30.0
			env.fog_depth_end = 650.0
		Game.TimeOfDay.CLOUDY:
			env.fog_depth_begin = 60.0
			env.fog_depth_end = 900.0
		_:
			env.fog_depth_begin = 120.0
			env.fog_depth_end = 1300.0
	sky_mat.set_shader_parameter("ground_color", Color(hz.r * 0.35, hz.g * 0.38, hz.b * 0.3))
	if Game.rain:
		# Overcast downpour: no hard shadows, close grey mist, muted colours.
		sun.shadow_enabled = false
		var grey := (hz.r + hz.g + hz.b) / 3.0
		env.fog_light_color = Color(grey, grey * 1.02, grey * 1.06).lerp(hz, 0.3) * 0.9
		env.fog_depth_begin = 8.0
		env.fog_depth_end = 320.0 if tod != Game.TimeOfDay.NIGHT else 260.0
		env.fog_depth_curve = 1.25
		env.adjustment_saturation = 0.88
		env.adjustment_contrast = 1.12
		# Wide, soft bloom so lights glow through the wet air.
		env.glow_enabled = Game.bloom
		env.glow_hdr_threshold = 0.8
		env.glow_intensity = 0.9
		env.glow_bloom = 0.12
		env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT if false else Environment.GLOW_BLEND_MODE_ADDITIVE
		for lvl in 7:
			env.set_glow_level(lvl, [0.0, 0.6, 0.8, 1.0, 1.0, 0.8, 0.5][lvl])
		env.tonemap_exposure = 1.2
		env.ambient_light_energy = amb_energy * 1.3
		# Overcast light comes from the whole sky: aim the light almost straight down, soft and neutral.
		var night_r := tod == Game.TimeOfDay.NIGHT
		sun.basis = Basis.looking_at(Vector3(0.15, -1.0, 0.25).normalized(), Vector3.FORWARD)
		sun.light_energy = 0.25 if night_r else 1.0
		sun.light_color = Color(0.86, 0.9, 1.0)
	if Game.art_style >= 1:
		PaintedStyle.grade_environment(env, tod, Game.rain)
		PaintedStyle.apply_globals(tod, Game.rain)
	we.environment = env
	# Distance blur: soft depth of field far down the road (near and mid range stay sharp).
	if Game.distance_blur:
		var ca := CameraAttributesPractical.new()
		ca.dof_blur_far_enabled = true
		ca.dof_blur_far_distance = 130.0
		ca.dof_blur_far_transition = 160.0
		ca.dof_blur_amount = 0.06
		we.camera_attributes = ca
	add_child(we)
	add_child(sun)
	# Distant mountain silhouette ring that follows the camera.
	backdrop = MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 1400.0
	cyl.bottom_radius = 1400.0
	cyl.height = 400.0
	cyl.radial_segments = 64
	cyl.rings = 1
	cyl.cap_top = false
	cyl.cap_bottom = false
	backdrop.mesh = cyl
	var bm := ShaderMaterial.new()
	bm.shader = preload("res://shaders/backdrop.gdshader")
	# Mountains take on the sky's horizon colour (aerial perspective).
	var far_col := hz.lerp(Color(hz.r * 0.7, hz.g * 0.78, hz.b * 0.92), 0.5)
	var near_col := hz.lerp(Color(0.18, 0.24, 0.24) * maxf(exposure, 0.15), 0.55)
	bm.set_shader_parameter("far_color", far_col)
	bm.set_shader_parameter("near_color", near_col)
	if Game.art_style >= 1:
		PaintedStyle.tune_backdrop(bm, hz, tod)
	backdrop.material_override = bm
	backdrop.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(backdrop)

func _build_sparks() -> void:
	sparks = GPUParticles3D.new()
	sparks.amount = 64
	sparks.lifetime = 0.45
	sparks.emitting = false
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0, 0.6, 1)
	pm.spread = 35.0
	pm.initial_velocity_min = 4.0
	pm.initial_velocity_max = 10.0
	pm.gravity = Vector3(0, -9.8, 0)
	pm.scale_min = 0.6
	pm.scale_max = 1.2
	sparks.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(0.03, 0.12)
	var sm := StandardMaterial3D.new()
	sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sm.albedo_color = Color(1.0, 0.75, 0.3)
	sm.emission_enabled = true
	sm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	sm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	q.material = sm
	sparks.draw_pass_1 = q
	add_child(sparks)

# ------------------------------------------------------------------ main loop

func _process(delta: float) -> void:
	if paused:
		return
	var dt := minf(delta, 0.1)
	_update_slowmo(delta)
	_sim_time += dt
	Game.harness_time += dt
	# Fixed sub-steps for stable bike dynamics.
	var steps := maxi(1, ceili(dt / (1.0 / 60.0)))
	var h := dt / steps
	var pr := _cpuprof
	var t0 := Time.get_ticks_usec() if pr else 0
	for i in steps:
		_step(h)
	if pr:
		t0 = Time.get_ticks_usec()
	rider.update_visuals(dt)
	if pr:
		t0 = _prof("rider visuals+IK", t0)
	if street_lights:
		street_lights.update(rider.s)
	if rain:
		rain.update(dt)
		rider.bike.set_wet_speed(clampf(rider.v / 50.0, 0.0, 1.0))
	if pr:
		t0 = _prof("lights+rain", t0)
	_update_effects(dt)
	if pr:
		t0 = _prof("effects", t0)
	hud.refresh(dt)
	if pr:
		t0 = _prof("hud", t0)
	audio.update(rider, dt)
	if pr:
		t0 = _prof("audio", t0)
		_prof_frame()
	_harness(dt)
	if Game.has_flag("perfprobe"):
		_perf_probe(delta)

# Dev: CPU time per subsystem (--cpuprof). Reports average, worst frame and frames over 4 ms.
var _cpuprof := false
var _pf := {}
var _pf_frames := 0
var _pf_total := 0
var _pf_worst := 0
var _pf_over := 0
var _pf_frame_us := 0
var _pf_t := 0.0
func _prof(name: String, t0: int) -> int:
	var now := Time.get_ticks_usec()
	var us := now - t0
	var e: Array = _pf.get(name, [0, 0])
	e[0] += us
	e[1] = maxi(e[1], us)
	_pf[name] = e
	_pf_frame_us += us
	return now

func _prof_frame() -> void:
	_pf_frames += 1
	_pf_total += _pf_frame_us
	_pf_worst = maxi(_pf_worst, _pf_frame_us)
	if _pf_frame_us > 4000:
		_pf_over += 1
	_pf_frame_us = 0
	_pf_t += 1.0 / 60.0
	if _pf_t >= float(Game.flag("cpuwin", "10")):
		_pf_t = 0.0
		var n := float(maxi(_pf_frames, 1))
		print("[cpu] frames=%d avg=%.2fms worst=%.2fms over4ms=%d" % [_pf_frames, _pf_total / n / 1000.0, _pf_worst / 1000.0, _pf_over])
		var keys := _pf.keys()
		keys.sort_custom(func(a, b): return _pf[a][0] > _pf[b][0])
		for k in keys:
			print("[cpu]   %-28s avg=%.3fms max=%.2fms" % [k, _pf[k][0] / n / 1000.0, _pf[k][1] / 1000.0])
		var rp: Dictionary = RiderModel.cpu_prof
		var rk := rp.keys()
		rk.sort_custom(func(a, b): return rp[a][0] > rp[b][0])
		for k in rk:
			print("[cpu]       rider %-20s avg=%.3fms max=%.2fms" % [k, rp[k][0] / n / 1000.0, rp[k][1] / 1000.0])
		rp.clear()
		_pf.clear()
		_pf_frames = 0
		_pf_total = 0
		_pf_worst = 0
		_pf_over = 0

# Dev: logs averaged render/CPU costs (draw calls, objects, triangles are device independent).
var _pp := {"n": 0, "dc": 0.0, "obj": 0.0, "tri": 0.0, "cpu": 0.0, "max_dc": 0.0, "t": 0.0}
var _pp_dumped := false
var _tri_groups := {}
func _perf_probe(delta: float) -> void:
	_pp["t"] += delta
	if _sim_time < 2.0:
		return
	if not _pp_dumped:
		_pp_dumped = true
		# Visible geometry within 250 m of the camera, by top-level owner and kind.
		var cam := get_viewport().get_camera_3d()
		var groups := {}
		var stack: Array[Node] = [self]
		while not stack.is_empty():
			var n: Node = stack.pop_back()
			for c in n.get_children():
				stack.append(c)
			if n is GeometryInstance3D and (n as GeometryInstance3D).is_visible_in_tree():
				var gi := n as GeometryInstance3D
				if cam and gi.global_position.distance_to(cam.global_position) > 250.0 and not (gi is MultiMeshInstance3D):
					continue
				var top: Node = n
				while top.get_parent() != self and top.get_parent() != null:
					top = top.get_parent()
				var surf := 1
				if gi is MeshInstance3D and (gi as MeshInstance3D).mesh:
					surf = (gi as MeshInstance3D).mesh.get_surface_count()
				var key := "%s/%s" % [top.name, gi.get_class()]
				groups[key] = groups.get(key, 0) + surf
				if Game.has_flag("tridump"):
					var tm: Mesh = null
					var inst := 1
					if gi is MeshInstance3D:
						tm = (gi as MeshInstance3D).mesh
					elif gi is MultiMeshInstance3D and (gi as MultiMeshInstance3D).multimesh:
						tm = (gi as MultiMeshInstance3D).multimesh.mesh
						inst = (gi as MultiMeshInstance3D).multimesh.visible_instance_count
						if inst < 0:
							inst = (gi as MultiMeshInstance3D).multimesh.instance_count
					if tm:
						var tris := 0
						for si in tm.get_surface_count():
							var ia = tm.surface_get_arrays(si)[Mesh.ARRAY_INDEX] if tm is ArrayMesh else null
							tris += (ia.size() if ia != null and ia.size() > 0 else (tm.surface_get_arrays(si)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()) / 3
						var tk := "%s :: %s" % [top.name, String(gi.name).left(24)]
						_tri_groups[tk] = _tri_groups.get(tk, 0) + tris * inst
		var tks := _tri_groups.keys()
		tks.sort_custom(func(a, b): return _tri_groups[a] > _tri_groups[b])
		for k in tks.slice(0, 25):
			print("[tris] %-50s %dk" % [k, _tri_groups[k] / 1000])
		var keys := groups.keys()
		keys.sort_custom(func(a, b): return groups[a] > groups[b])
		for k in keys.slice(0, 14):
			print("[perf] group %s surfaces=%d" % [k, groups[k]])
		if Game.has_flag("bikedump"):
			var all: Array[Node] = rider.find_children("*", "GeometryInstance3D", true, false)
			for gi: GeometryInstance3D in all:
				if not gi.is_visible_in_tree():
					continue
				var mats := []
				if gi is MeshInstance3D and (gi as MeshInstance3D).mesh:
					var mi := gi as MeshInstance3D
					for si in mi.mesh.get_surface_count():
						var m := mi.get_active_material(si)
						mats.append(m.resource_name if m and m.resource_name != "" else (m.get_class() if m else "null"))
				print("[bike] %s layers=%d shadow=%d mats=%s" % [rider.get_path_to(gi), gi.layers, gi.cast_shadow, mats])
	var dc := Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
	_pp["n"] += 1
	_pp["dc"] += dc
	_pp["max_dc"] = maxf(_pp["max_dc"], dc)
	_pp["obj"] += Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)
	_pp["tri"] += Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
	_pp["cpu"] += Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
	if _pp["t"] >= float(Game.flag("perfwin", "3")):
		var n: float = maxf(_pp["n"], 1)
		print("[perf] t=%.0f fps=%.1f dc=%.0f max_dc=%.0f obj=%.0f tri=%.0fk cpu_ms=%.2f vram=%.0fMB nodes=%d" % [_sim_time, Engine.get_frames_per_second(), _pp["dc"] / n, _pp["max_dc"], _pp["obj"] / n, _pp["tri"] / n / 1000.0, _pp["cpu"] / n, Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0, int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))])
		_pp = {"n": 0, "dc": 0.0, "obj": 0.0, "tri": 0.0, "cpu": 0.0, "max_dc": 0.0, "t": 0.0}

func _step(dt: float) -> void:
	match state:
		State.COUNTDOWN:
			countdown -= dt
			rider.throttle = 0.0
			rider.brake = 1.0
			rider.steer = 0.0
			if countdown <= 0.0:
				state = State.RIDING
				hud.show_message("GO!", 0.8)
		State.RIDING:
			run_time += dt
			_read_input(dt)
			if Game.has_flag("fakepass") and _sim_time >= float(Game.flag("fakepass")) and combo == 0:
				# Dev: fake a near pass on a running combo to check the splash UI (--fakepass=T).
				combo = 7
				combo_timer = COMBO_WINDOW * 0.7
				hud.popup("CLOSE CALL  +%d" % 1250, combo)
				hud.combo_flash()
			if Game.has_flag("crashat") and run_time >= float(Game.flag("crashat")) and _crash_count == 0 and _gem_revives + _ad_revives == 0:
				rider.crash("test")
		State.CRASHED, State.OVER:
			rider.throttle = 0.0
	var t0 := Time.get_ticks_usec() if _cpuprof else 0
	rider.simulate(dt)
	if _cpuprof:
		t0 = _prof("  physics", t0)
	road.update_stream(rider.s)
	if _cpuprof:
		t0 = _prof("  road stream (chunks)", t0)
	traffic.update(dt, rider.s, rider.d, rider.v)
	if _cpuprof:
		t0 = _prof("  traffic", t0)
	if state == State.RIDING:
		var hit := traffic.check_player(rider.s, rider.d, rider.v, Rider.BIKE_HALF_LEN, Rider.BIKE_HALF_W)
		if hit and Game.benchmarking:
			hit = null      # benchmark rides through traffic: it must never end in a crash
		if _invuln > 0.0:
			_invuln -= dt
			hit = null      # just revived: ghost through traffic for a moment
			_blink_t += dt
			rider.bike.visible = Game.view != Game.View.CHASE or _invuln <= 0.0 or fmod(_blink_t, 0.24) < 0.16
			if _invuln <= 0.0:
				rider.bike.visible = true
		if hit:
			if autopilot:
				print("[autotest] hit car ds=%.2f dd=%.2f car_d=%.2f target_d=%.2f car_v=%.1f kind=%s player_d=%.2f psi=%.3f auto_lane=%.2f" % [hit.s - rider.s, hit.d - rider.d, hit.d, hit.target_d, hit.speed, hit.kind, rider.d, rider.psi, _auto_lane])
			hit.speed *= 0.6
			rider.crash("car")
		else:
			_score(dt)

func _read_input(dt: float) -> void:
	if autopilot:
		_autopilot(dt)
		return
	var t := hud.throttle_input()
	var b := hud.brake_input()
	t = maxf(t, Input.get_action_strength("throttle"))
	b = maxf(b, Input.get_action_strength("brake"))
	var st := Input.get_axis("steer_left", "steer_right")
	if absf(st) < 0.01:
		st = hud.steer_input()
	# Throttle rolls on quickly but not instantly; the brake bites at once (35%) and then builds,
	# so a tap scrubs speed and a hold stops hard. Releases are near-instant.
	_thr_in = move_toward(_thr_in, t, dt * (9.0 if t > _thr_in else 14.0))
	if b > 0.0:
		_brk_in = maxf(_brk_in, minf(b, 0.35))
		_brk_in = move_toward(_brk_in, b, dt * 2.6)
	else:
		_brk_in = move_toward(_brk_in, 0.0, dt * 12.0)
	rider.throttle = _thr_in
	rider.brake = _brk_in
	rider.steer = clampf(st, -1.0, 1.0)

func _score(dt: float) -> void:
	top_speed = maxf(top_speed, rider.kmh())
	var oncoming := Game.mode == Game.Mode.TWO_WAY and rider.d < -0.3
	if oncoming:
		oncoming_time += dt
	var base := 0.0
	if rider.v > SCORE_SPEED:
		var mult := 1.0 + (rider.v - SCORE_SPEED) / 25.0
		base = rider.v * dt * 0.5 * mult
		score += base
	# Bonus streaks (each adds on top of the distance score while it lasts).
	_streak("HIGH SPEED", rider.v > HIGH_SPEED, base * 0.5, dt)
	_streak("ONCOMING", oncoming and rider.v > SCORE_SPEED, base, dt)
	_streak("WHEELIE", rider.wheelie_angle > deg_to_rad(8.0) and rider.v > 8.0, 140.0 * dt * (1.0 + rider.wheelie_angle / Rider.WHEELIE_MAX), dt)
	if combo_timer > 0.0:
		combo_timer -= dt
		if combo_timer <= 0.0:
			if combo > 1:
				hud.popup("COMBO ENDED  x%d" % combo, 1)
			combo = 0
	if Game.mode == Game.Mode.TIME_TRIAL:
		time_left -= dt
		if rider.distance >= next_checkpoint:
			var bonus := maxf(20.0, 40.0 - next_checkpoint / 2500.0 * 3.0)
			time_left += bonus
			next_checkpoint += 2500.0
			hud.show_message("CHECKPOINT  +%ds" % int(bonus), 1.6)
			if audio:
				audio.play_bonus()
		if time_left <= 0.0:
			time_left = 0.0
			state = State.CRASHED
			rider.controls_enabled = false
			rider.crash_time = 0.0
			hud.show_message("TIME UP", 2.0)
			_game_over_delayed()

## Streak bookkeeping: accumulate while active; bank with a popup when it ends (if it lasted).
func _streak(name: String, active: bool, pts: float, dt: float) -> void:
	var st: Dictionary = streaks[name]
	if active:
		st["on"] = true
		st["t"] += dt
		st["pts"] += pts
		score += pts
	elif st["on"]:
		st["on"] = false
		if st["t"] > 1.5 and st["pts"] >= 50.0:
			hud.popup("%s  %.1fs  +%d" % [name, st["t"], int(st["pts"])], 1)
			if autopilot:
				print("[autotest] bonus %s %.1fs +%d" % [name, st["t"], int(st["pts"])])
			if audio:
				audio.play_bonus()
		st["t"] = 0.0
		st["pts"] = 0.0

## The live streak to show under the score line ("" if none).
func active_streak() -> String:
	var best := ""
	var best_pts := 0.0
	for n in streaks:
		var st: Dictionary = streaks[n]
		if st["on"] and st["t"] > 0.5 and st["pts"] >= best_pts:
			best = "%s  +%d" % [n, int(st["pts"])]
			best_pts = st["pts"]
	return best

func _game_over_delayed() -> void:
	await get_tree().create_timer(1.5).timeout
	_game_over()

func _on_near_miss(clearance: float, oncoming: bool) -> void:
	if state != State.RIDING:
		return
	near_misses += 1
	combo = mini(combo + 1, COMBO_MAX) if combo_timer > 0.0 else 1
	combo_timer = COMBO_WINDOW
	var close := clearance < 0.45
	# Faster and closer pays more; oncoming doubles; the combo multiplies.
	var speed_f := clampf(rider.v / 27.8, 0.8, 2.6)
	var pts := int(NEAR_MISS_POINTS * speed_f * (1.6 if close else 1.0) * (2.0 if oncoming else 1.0) * combo)
	score += pts
	var label := "CLOSE CALL" if close else "NEAR MISS"
	if oncoming:
		label = "ONCOMING " + label
	hud.popup("%s  +%d" % [label, pts], combo)
	hud.combo_flash()
	if autopilot:
		print("[autotest] %s clear=%.2f kmh=%.0f combo=%d +%d" % [label, clearance, rider.kmh(), combo, pts])
	Haptics.pulse(45 if close else 25, 0.9 if close else 0.5)
	rider.kick_fov(4.5 if close else 2.5)
	if audio:
		audio.play_whoosh(rider.v)
		audio.pass_reflection(1.0)
		if randf() < 0.45:
			audio.play_horn()
	if Game.mode == Game.Mode.TIME_TRIAL:
		time_left += 1.0

## Ordinary close pass: a softer whoosh, and it keeps a running combo alive.
func _on_passed(clearance: float, rel_speed: float, oncoming: bool) -> void:
	if state != State.RIDING:
		return
	if combo > 0:
		combo_timer = maxf(combo_timer, COMBO_WINDOW * 0.6)
	if audio:
		audio.play_whoosh(rel_speed, -13.0 + (PASS_LOUD - clearance) * 2.0)
		audio.pass_reflection((PASS_LOUD - clearance) / PASS_LOUD)

const PASS_LOUD := 2.8

func _on_honk(distance: float) -> void:
	if state == State.RIDING and audio:
		audio.play_horn(clampf(-4.0 - distance * 0.12, -18.0, -4.0))

func _on_gear(g: int) -> void:
	if audio:
		audio.on_shift(g)
	if state == State.RIDING and g > 1:
		Haptics.pulse(14, 0.4)

func _on_crash(reason: String) -> void:
	state = State.CRASHED
	_crash_v = rider.v
	_crash_d = rider.d
	# Hard cut to black on impact: one heavy thud, the engine dies, "CRASHED" slams in, then the
	# revive offer.
	if audio:
		audio.play_thud()
		audio.blackout(true)
	Haptics.pulse(320, 1.0)
	hud.crash_blackout()
	if autopilot:
		_crash_count += 1
		print("[autotest] crash reason=%s t=%.1f s=%.0f kmh=%.0f score=%d" % [reason, run_time, rider.s, rider.kmh(), int(score)])
	await get_tree().create_timer(1.1, true, false, true).timeout
	if state == State.CRASHED:
		_offer_revive()

func _gem_cost() -> int:
	return Game.REVIVE_GEM_COSTS[_gem_revives] if _gem_revives < Game.REVIVE_GEM_COSTS.size() else -1

func _offer_revive() -> void:
	var cost := _gem_cost()
	var ad_ok := _ad_revives < Game.REVIVE_ADS_PER_RUN and Ads.rewarded_available()
	if cost < 0 and not ad_ok:
		decline_revive()
		return
	if autopilot and not Game.has_flag("reviveui"):
		# Tests: --revive=ad / --revive=gems exercise a revive path; otherwise decline at once.
		var how := String(Game.flag("revive", "no"))
		print("[autotest] revive offer gems=%d ad=%s have=%d choose=%s" % [cost, str(ad_ok), Game.gems, how])
		if how == "ad" and ad_ok:
			revive_with_ad()
		elif how == "gems" and cost >= 0 and Game.gems >= cost:
			revive_with_gems()
		else:
			decline_revive()
		return
	hud.show_revive_offer(cost, ad_ok, REVIVE_OFFER_SECONDS)

func revive_with_ad() -> void:
	if state != State.CRASHED:
		return
	Ads.show_rewarded(func(ok: bool):
		if state != State.CRASHED:
			return
		if ok:
			_ad_revives += 1
			_revive()
		else:
			_offer_revive())

func revive_with_gems() -> void:
	if state != State.CRASHED:
		return
	var cost := _gem_cost()
	if cost >= 0 and Game.spend_gems(cost):
		_gem_revives += 1
		_revive()

func decline_revive() -> void:
	if state != State.CRASHED:
		return
	hud.end_blackout_offer()
	_game_over()

## Back on the bike where the crash happened: centred in the nearest lane, traffic cleared around
## it, rolling at a good part of the old speed, briefly immune to traffic.
func _revive() -> void:
	var lane := _crash_d
	var best := INF
	for ld in traffic.lanes_for(1):
		if absf(float(ld) - _crash_d) < best:
			best = absf(float(ld) - _crash_d)
			lane = float(ld)
	traffic.clear_range(rider.s - 40.0, rider.s + 160.0)
	rider.revive(rider.s, lane, clampf(_crash_v * 0.65, 12.0, 32.0))
	state = State.RIDING
	_invuln = 2.5
	_blink_t = 0.0
	combo = 0
	combo_timer = 0.0
	sparks.emitting = false
	if audio:
		audio.blackout(false)
	hud.lift_blackout()
	hud.show_message("GO!", 0.8)
	if autopilot:
		print("[autotest] revived s=%.0f d=%.2f v=%.1f gems=%d" % [rider.s, rider.d, rider.v, Game.gems])

func _update_slowmo(delta: float) -> void:
	if _slowmo_t < 0.0:
		return
	_slowmo_t += delta / maxf(Engine.time_scale, 0.01)      # real time
	Engine.time_scale = lerpf(0.25, 1.0, smoothstep(0.45, 1.6, _slowmo_t))
	if _slowmo_t > 1.6:
		Engine.time_scale = 1.0
		_slowmo_t = -1.0

func _game_over() -> void:
	if state == State.OVER:
		return
	state = State.OVER
	_slowmo_t = -1.0
	Engine.time_scale = 1.0
	if perf:
		perf.end_of_run(run_time)
	hud.show_retry(false)
	var earned := int(score / 25.0) + near_misses * 5
	var gems_won := Game.gems_for_run(rider.distance, int(score) > Game.best_score(Game.mode))
	var is_best := Game.submit_run(Game.mode, int(score), rider.distance, earned, gems_won)
	hud.show_game_over(int(score), rider.distance, top_speed, near_misses, earned, is_best, gems_won)
	if Game.has_flag("overshot"):
		# Dev: screenshot the results screen (--overshot=PATH) and quit.
		await get_tree().create_timer(0.9).timeout
		await Game.save_shot(String(Game.flag("overshot")))
		get_tree().quit()
		return
	if autopilot:
		print("[autotest] game_over score=%d dist=%.0f top=%.0f near=%d earned=%d best=%s" % [int(score), rider.distance, top_speed, near_misses, earned, str(is_best)])
		if _until <= 0.0 or Game.harness_time < _until:
			await get_tree().create_timer(1.0).timeout
			if not _quitting:
				restart()

func _update_effects(dt: float) -> void:
	var cam := rider.camera.global_position
	backdrop.global_position = Vector3(cam.x, road.center_at(rider.s).y + 120.0, cam.z)
	if rider.scrape > 0.5:
		var t := rider.bike.global_transform
		var side := signf(rider.d) if not rider.is_crashed else 0.0
		sparks.global_transform = Transform3D(t.basis, t.origin + t.basis.x * side * 0.45 + Vector3.UP * 0.2)
		sparks.emitting = true
	elif not rider.is_crashed or rider.crash_time > 1.5:
		sparks.emitting = false
	if sun.shadow_enabled:
		# Keep the shadow-casting light tracking the player (directional, so only orientation matters).
		pass

# ------------------------------------------------------------------ flow

func is_riding() -> bool:
	return state == State.RIDING

func is_countdown() -> bool:
	return state == State.COUNTDOWN

func set_paused(p: bool) -> void:
	paused = p
	get_tree().paused = false
	if audio:
		audio.set_paused(p)

func restart() -> void:
	Engine.time_scale = 1.0
	Game.run_seed = randi() % 100000
	get_tree().reload_current_scene()

func quit_to_menu() -> void:
	Engine.time_scale = 1.0
	get_tree().change_scene_to_file("res://scenes/main_menu.tscn")

func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventKey and e.pressed and not e.echo and (e as InputEventKey).keycode == KEY_F3:
		Game.debug_overlay = not Game.debug_overlay
		Game.save()
	elif e.is_action_pressed("pause") and state == State.RIDING:
		hud.toggle_pause()

# ------------------------------------------------------------------ autopilot & test harness

func _autopilot(dt: float = 1.0 / 60.0) -> void:
	var lanes := [-1.5, -0.5, 0.5, 1.5]
	var best_d := _auto_lane
	var best_score := -1e9
	for l in lanes:
		var ld: float = l * Road.LANE_W
		var gap := traffic.gap_ahead(rider.s, ld, 0.9)
		var closing := traffic.closing_speed_ahead(rider.s, ld, 0.9, rider.v)
		var ttc := (gap - closing * closing / 16.0) / maxf(closing, 1.0)
		var sc := minf(ttc, 8.0) - absf(ld - rider.d) * 0.25
		if traffic.occupied(rider.s + 2.0, rider.s + 8.0 + rider.v * 1.3, ld, 0.6):
			sc -= 10.0
		if absf(ld - _auto_lane) < 0.1:
			sc += 0.8
		# Path to the lane must be clear right next to us.
		var mid := (ld + rider.d) * 0.5
		if absf(ld - rider.d) > 1.0 and traffic.occupied(rider.s - 5.0, rider.s + 6.0 + rider.v * 0.9, mid, absf(ld - rider.d) * 0.5 + 0.5):
			sc -= 20.0
		if sc > best_score:
			best_score = sc
			best_d = ld
	_auto_lane = best_d
	var aim := _auto_lane
	if Game.has_flag("risky"):
		# Test rider who passes close: ride near the lane line on the road-centre side.
		aim -= signf(_auto_lane) * 1.15
	var err := aim - rider.d
	# Steer like a person: progressive inputs, not bang-bang between full left and full right.
	var want := clampf(err * 0.38 - rider.psi * 2.4, -0.85, 0.85)
	rider.steer = move_toward(rider.steer, want, dt * 2.2)
	var gap_here := traffic.gap_ahead(rider.s, rider.d, 0.7)
	var closing_here := traffic.closing_speed_ahead(rider.s, rider.d, 0.7, rider.v)
	var need := closing_here * closing_here / (14.0 * rider.grip) + closing_here * 0.6 + 8.0
	var limit := 58.0
	# Slow for tight bends.
	var k := absf(road.curvature_at(rider.s + rider.v * 1.5))
	if k > 0.0001:
		limit = minf(limit, sqrt(G_LAT / k))
	if gap_here < need and closing_here > 0.0:
		rider.throttle = 0.0
		rider.brake = clampf((need - gap_here) / need * 3.0, 0.5, 1.0)
	elif rider.v > limit:
		rider.throttle = 0.0
		rider.brake = 0.3
	else:
		rider.throttle = 1.0
		rider.brake = 0.0

const G_LAT := 7.5

func _harness(dt: float) -> void:
	if not (autopilot or _shot_path != "" or _shot_dir != ""):
		return
	_auto_log_t += dt
	_max_lean = maxf(_max_lean, absf(rider.lean))
	_max_k = maxf(_max_k, absf(road.curvature_at(rider.s)))
	if Game.has_flag("autotest") and _auto_log_t >= 5.0:
		_auto_log_t = 0.0
		_auto_stage += 1
		var ml := _max_lean
		var mk := _max_k
		_max_lean = 0.0
		_max_k = 0.0
		print("[autotest] stage=%d t=%.1f state=%d s=%.0f d=%.2f kmh=%.0f gear=%d rpm=%.0f lean=%.1f maxlean=%.0f minR=%.0f score=%d near=%d cars=%d chunks=%d fps=%.0f knee=%.2f sway=%.1f" % [
			_auto_stage, _sim_time, state, rider.s, rider.d, rider.kmh(), rider.gear, rider.rpm,
			rad_to_deg(rider.lean), rad_to_deg(ml), 1.0 / maxf(mk, 1e-5), int(score), near_misses, traffic.cars.size(), road.chunk_count(), Engine.get_frames_per_second(), rider.knee_min_h, rad_to_deg(rider.wob_peak)])
		rider.wob_peak = 0.0
		if Game.has_flag("camlog"):
			var cl: Vector3 = rider.bike.lean_node.global_transform.affine_inverse() * rider.camera.global_position
			var fwd: Vector3 = rider.bike.lean_node.global_transform.basis.inverse() * -rider.camera.global_transform.basis.z
			print("[camlog] y=%.3f z=%.3f yaw=%.1f tuck=%.2f" % [cl.y, cl.z, rad_to_deg(atan2(-fwd.x, -fwd.z)), rider.model._tuck])
		rider.knee_min_h = 9.0
	if _shot_path != "" and _sim_time >= _shot_at:
		var p := _shot_path
		_shot_path = ""
		await Game.save_shot(p)
		if Game.has_flag("reflshot") and rain and rain.refl_vp:
			rain.refl_vp.get_texture().get_image().save_png(p.replace(".png", "_refl.png"))
		_quit()
		return
	if _shot_dir != "" and not _shot_times.is_empty() and _sim_time >= float(_shot_times[0]):
		var t: float = _shot_times.pop_front()
		await Game.save_shot("%s/t%05.1f.png" % [_shot_dir, t])
		if _shot_times.is_empty():
			_quit()
			return
	if _until > 0.0 and Game.harness_time >= _until and not _quitting:
		print("[autotest] done total_t=%.1f s=%.0f score=%d near=%d crashes=%d top=%.0f" % [Game.harness_time, rider.s, int(score), near_misses, _crash_count, top_speed])
		_quit()

func _quit() -> void:
	_quitting = true
	get_tree().quit()
