extends CanvasLayer
class_name Hud
## In-game HUD and touch controls (pedals, optional steering buttons, tilt steering).

const ACCENT := Color(1.0, 0.7, 0.12)
const RED := Color(0.95, 0.22, 0.18)
const PANEL := Color(0.04, 0.05, 0.07, 0.62)

var world  # game_world.gd
var root: Control
var score_lbl: Label
var dist_lbl: Label
var info_lbl: Label
var combo_lbl: Label
var msg_lbl: Label
var popup_box: VBoxContainer
var speed_lbl: Label
var pedal_gas: Pedal
var pedal_brake: Pedal
var steer_l: Pedal
var steer_r: Pedal
var gear_up: Pedal
var gear_dn: Pedal
var gear_lbl: Label
var pause_btn: Button
var pause_panel: Control
var over_panel: Control
var _msg_t := 0.0
var _touches := {}      # index -> zone name
var _tilt_neutral := 0.0
var _tilt_smooth := 0.0
var _btn_steer := 0.0
var _font: Font
var speed_fx: ColorRect
var combo_bar: ColorRect       # drains as the combo window runs out
var streak_lbl: Label
var retry_btn: Button
var visor: ColorRect
var speed_blur: ColorRect
var lean_lbl: Label
var telem_lbl: Label
var _telem_t := 0.0

func setup(w) -> void:
	world = w
	layer = 5
	process_mode = Node.PROCESS_MODE_ALWAYS
	root = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var th := Theme.new()
	th.default_font = preload("res://assets/fonts/Inter-SemiBold.otf")
	root.theme = th
	add_child(root)
	_font = preload("res://assets/fonts/Inter-SemiBold.otf")
	# Radial speed blur (first child: it samples the 3D frame). Off on low graphics.
	speed_blur = ColorRect.new()
	speed_blur.set_anchors_preset(Control.PRESET_FULL_RECT)
	speed_blur.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bm := ShaderMaterial.new()
	bm.shader = preload("res://shaders/speed_blur.gdshader")
	bm.set_shader_parameter("samples", 8 if Game.quality >= 2 else 5)
	speed_blur.material = bm
	speed_blur.visible = false
	root.add_child(speed_blur)
	speed_fx = ColorRect.new()
	speed_fx.set_anchors_preset(Control.PRESET_FULL_RECT)
	speed_fx.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sm := ShaderMaterial.new()
	sm.shader = preload("res://shaders/speed_lines.gdshader")
	speed_fx.material = sm
	root.add_child(speed_fx)
	visor = ColorRect.new()
	visor.set_anchors_preset(Control.PRESET_FULL_RECT)
	visor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var vm := ShaderMaterial.new()
	vm.shader = preload("res://shaders/helmet_visor.gdshader")
	visor.material = vm
	root.add_child(visor)

	# --- top-left: score ---
	var tl := _panel(Vector2(18, 14), Vector2(270, 84))
	score_lbl = _label("0", 40, Color.WHITE)
	score_lbl.position = Vector2(16, 2)
	tl.add_child(score_lbl)
	dist_lbl = _label("0.00 km", 20, Color(0.8, 0.84, 0.9))
	dist_lbl.position = Vector2(18, 50)
	tl.add_child(dist_lbl)

	# --- top-center: mode info ---
	info_lbl = _label("", 30, Color.WHITE)
	info_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	info_lbl.set_anchors_preset(Control.PRESET_CENTER_TOP)
	info_lbl.position = Vector2(-200, 18)
	info_lbl.size = Vector2(400, 44)
	root.add_child(info_lbl)
	combo_lbl = _label("", 24, ACCENT)
	combo_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	combo_lbl.set_anchors_preset(Control.PRESET_CENTER_TOP)
	combo_lbl.position = Vector2(-200, 58)
	combo_lbl.size = Vector2(400, 34)
	combo_lbl.pivot_offset = Vector2(200, 17)
	root.add_child(combo_lbl)
	combo_bar = ColorRect.new()
	combo_bar.color = ACCENT
	combo_bar.set_anchors_preset(Control.PRESET_CENTER_TOP)
	combo_bar.position = Vector2(-90, 94)
	combo_bar.size = Vector2(180, 5)
	combo_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(combo_bar)
	# Live bonus streak (HIGH SPEED / ONCOMING / WHEELIE) under the score panel.
	streak_lbl = _label("", 22, Color(0.55, 0.9, 1.0))
	streak_lbl.position = Vector2(24, 104)
	streak_lbl.size = Vector2(420, 30)
	root.add_child(streak_lbl)

	# --- popups (near misses) ---
	popup_box = VBoxContainer.new()
	popup_box.set_anchors_preset(Control.PRESET_CENTER_TOP)
	popup_box.position = Vector2(-300, 120)
	popup_box.size = Vector2(600, 200)
	popup_box.alignment = BoxContainer.ALIGNMENT_BEGIN
	popup_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(popup_box)

	# --- big centre message ---
	msg_lbl = _label("", 84, Color.WHITE)
	msg_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	msg_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	msg_lbl.set_anchors_preset(Control.PRESET_CENTER)
	msg_lbl.position = Vector2(-400, -150)
	msg_lbl.size = Vector2(800, 140)
	msg_lbl.add_theme_constant_override("outline_size", 14)
	root.add_child(msg_lbl)

	# --- compact speed readout (chase view only; in first person the bike's own dash shows it) ---
	speed_lbl = _label("", 30, Color.WHITE)
	speed_lbl.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	speed_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	speed_lbl.position = Vector2(-430, 26)
	speed_lbl.size = Vector2(320, 44)
	root.add_child(speed_lbl)

	# --- pedals / steering buttons ---
	pedal_gas = Pedal.new()
	pedal_gas.kind = "gas"
	root.add_child(pedal_gas)
	pedal_brake = Pedal.new()
	pedal_brake.kind = "brake"
	root.add_child(pedal_brake)
	steer_l = Pedal.new()
	steer_l.kind = "left"
	root.add_child(steer_l)
	steer_r = Pedal.new()
	steer_r.kind = "right"
	root.add_child(steer_r)
	gear_up = Pedal.new()
	gear_up.kind = "up"
	root.add_child(gear_up)
	gear_dn = Pedal.new()
	gear_dn.kind = "down"
	root.add_child(gear_dn)
	gear_lbl = _label("", 40, Color.WHITE)
	gear_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(gear_lbl)
	w.rider.shift_result.connect(_on_shift_result)
	_layout_controls()
	get_viewport().size_changed.connect(_layout_controls)

	# --- pause button ---
	pause_btn = Button.new()
	pause_btn.text = "II"
	pause_btn.add_theme_font_size_override("font_size", 30)
	pause_btn.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	pause_btn.position = Vector2(-92, 16)
	pause_btn.size = Vector2(74, 64)
	pause_btn.focus_mode = Control.FOCUS_NONE
	_style_button(pause_btn, PANEL)
	pause_btn.pressed.connect(toggle_pause)
	root.add_child(pause_btn)

	# Lean angle readout (bottom centre).
	lean_lbl = _label("", 26, Color(1, 1, 1, 0.85))
	lean_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lean_lbl.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	lean_lbl.position = Vector2(-100, -54)
	lean_lbl.size = Vector2(200, 36)
	lean_lbl.add_theme_constant_override("outline_size", 6)
	lean_lbl.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	root.add_child(lean_lbl)

	# Riding telemetry overlay (Settings -> Debug telemetry, F3, or --telemetry).
	telem_lbl = Label.new()
	telem_lbl.position = Vector2(20, 140)
	telem_lbl.add_theme_font_size_override("font_size", 15)
	telem_lbl.add_theme_color_override("font_color", Color(0.75, 1.0, 0.8))
	telem_lbl.add_theme_constant_override("outline_size", 4)
	telem_lbl.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	telem_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(telem_lbl)

	# Quick retry after a crash (no waiting for the results panel).
	retry_btn = Button.new()
	retry_btn.text = "RETRY"
	retry_btn.add_theme_font_size_override("font_size", 34)
	retry_btn.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	retry_btn.position = Vector2(-130, -190)
	retry_btn.size = Vector2(260, 78)
	retry_btn.focus_mode = Control.FOCUS_NONE
	_style_button(retry_btn, Color(0.9, 0.13, 0.16))
	retry_btn.pressed.connect(func(): world.restart())
	retry_btn.visible = false
	root.add_child(retry_btn)

	_tilt_neutral = _raw_tilt()
	show_message("3", 1.0)

func _layout_controls() -> void:
	var vs := root.get_viewport_rect().size
	var touch := Game.steering == Game.Steering.TOUCH
	var pw := 150.0
	var ph := 210.0
	pedal_gas.position = Vector2(vs.x - pw - 26, vs.y - ph - 22)
	pedal_gas.size = Vector2(pw, ph)
	if touch:
		pedal_brake.position = Vector2(vs.x - pw * 2 - 44, vs.y - ph * 0.72 - 22)
		pedal_brake.size = Vector2(pw * 0.9, ph * 0.72)
		steer_l.visible = true
		steer_r.visible = true
		steer_l.position = Vector2(26, vs.y - 170)
		steer_l.size = Vector2(140, 148)
		steer_r.position = Vector2(184, vs.y - 170)
		steer_r.size = Vector2(140, 148)
	else:
		pedal_brake.position = Vector2(26, vs.y - ph * 0.8 - 22)
		pedal_brake.size = Vector2(pw, ph * 0.8)
		steer_l.visible = false
		steer_r.visible = false
	# Manual gearbox: shift buttons on the left, above the steering arrows / brake.
	var manual := Game.manual_gears
	gear_up.visible = manual
	gear_dn.visible = manual
	gear_lbl.visible = manual
	if manual:
		var top_y := (vs.y - 170.0) if touch else (vs.y - ph * 0.8 - 22.0)
		var bw := 96.0
		var bh := 78.0
		gear_dn.position = Vector2(26, top_y - bh - 14)
		gear_dn.size = Vector2(bw, bh)
		gear_up.position = Vector2(26, top_y - bh * 2 - 24)
		gear_up.size = Vector2(bw, bh)
		gear_lbl.position = Vector2(26 + bw + 10, top_y - bh * 1.5 - 44)
		gear_lbl.size = Vector2(60, 60)

func _panel(pos: Vector2, sz: Vector2) -> Panel:
	var p := Panel.new()
	p.position = pos
	p.size = sz
	var sb := StyleBoxFlat.new()
	sb.bg_color = PANEL
	sb.set_corner_radius_all(14)
	p.add_theme_stylebox_override("panel", sb)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(p)
	return p

func _label(text: String, size: int, col: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	l.add_theme_constant_override("outline_size", 6)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l

func _style_button(b: Button, bg: Color) -> void:
	for st in ["normal", "hover", "pressed", "focus"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = bg if st != "pressed" else bg.lightened(0.2)
		if st == "hover":
			sb.bg_color = bg.lightened(0.08)
		sb.set_corner_radius_all(14)
		sb.content_margin_left = 18
		sb.content_margin_right = 18
		sb.content_margin_top = 8
		sb.content_margin_bottom = 8
		if st == "focus":
			sb.draw_center = false
			sb.border_color = Color(1, 1, 1, 0.0)
		b.add_theme_stylebox_override(st, sb)
	b.add_theme_color_override("font_color", Color.WHITE)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	b.add_theme_color_override("font_pressed_color", Color.WHITE)

# ------------------------------------------------------------------ input

func _input(e: InputEvent) -> void:
	if (pause_panel and pause_panel.visible) or (over_panel and over_panel.visible):
		return
	if e is InputEventScreenTouch:
		if e.pressed:
			var z := _zone_at(e.position)
			if z == "up" or z == "down":
				if z == "up":
					world.rider.shift_up()
				else:
					world.rider.shift_down()
				get_viewport().set_input_as_handled()
				return
			if z != "":
				_touches[e.index] = z
				get_viewport().set_input_as_handled()
		else:
			_touches.erase(e.index)
	elif e is InputEventScreenDrag:
		if _touches.has(e.index):
			var z := _zone_at(e.position)
			if z != "":
				_touches[e.index] = z

func _zone_at(p: Vector2) -> String:
	for pd in [pedal_gas, pedal_brake, steer_l, steer_r, gear_up, gear_dn]:
		if pd.visible and pd.get_global_rect().grow(18).has_point(p):
			return pd.kind
	return ""

func _unhandled_input(e: InputEvent) -> void:
	# Keyboard E/Q and gamepad shoulder buttons (see the shift_up / shift_down actions).
	if e.is_echo() or not (Game.manual_gears and world and world.rider):
		return
	if e.is_action_pressed("shift_up"):
		world.rider.shift_up()
	elif e.is_action_pressed("shift_down"):
		world.rider.shift_down()

func _on_shift_result(kind: String) -> void:
	match kind:
		"match":
			show_message("REV MATCH  +100", 0.8)
			world.score += 100
			Haptics.pulse(18, 0.45)
		"rough":
			show_message("ROUGH DOWNSHIFT", 0.8)
			Haptics.pulse(60, 0.8)
		"overrev":
			show_message("TOO FAST FOR GEAR %d" % (world.rider.gear - 1), 0.8)

func _held(kind: String) -> bool:
	return _touches.values().has(kind)

func throttle_input() -> float:
	return 1.0 if _held("gas") else 0.0

func brake_input() -> float:
	return 1.0 if _held("brake") else 0.0

func _raw_tilt() -> float:
	var a := Input.get_accelerometer()
	if a == Vector3.ZERO:
		return 0.0
	# Landscape: steering-wheel style tilt shows up on the device's long (y) axis.
	var t := atan2(a.y, sqrt(a.x * a.x + a.z * a.z))
	if DisplayServer.screen_get_orientation() == DisplayServer.SCREEN_REVERSE_LANDSCAPE:
		t = -t
	return t

func steer_input() -> float:
	if Game.steering == Game.Steering.TOUCH:
		var target := 0.0
		if _held("left"):
			target -= 1.0
		if _held("right"):
			target += 1.0
		# Button sensitivity: how far the bike leans and how quickly the input builds up.
		var sens := clampf(Game.button_sensitivity, 0.2, 2.0)
		target *= clampf(0.45 + 0.55 * sens, 0.3, 1.0)
		var rate := 1.5 + 2.0 * sens
		if target == 0.0:
			rate *= 1.4   # let go: recentre a little quicker
		_btn_steer = move_toward(_btn_steer, target, rate * get_process_delta_time())
		return _btn_steer
	var t := _raw_tilt() - _tilt_neutral
	var full := deg_to_rad(24.0) / maxf(Game.tilt_sensitivity, 0.2)
	var dead := deg_to_rad(1.5)
	var x := 0.0
	if absf(t) > dead:
		x = clampf((absf(t) - dead) / full, 0.0, 1.0)
		# Response curve: gentle near the centre for fine lane corrections, steep towards full
		# tilt for fast swerves.
		x = (0.4 * x + 0.6 * x * x) * signf(t)
	# Frame-rate independent smoothing (~30 ms) that filters sensor noise without feeling laggy.
	var k := 1.0 - exp(-11.0 * get_process_delta_time())
	_tilt_smooth = lerpf(_tilt_smooth, x, k)
	return _tilt_smooth

func recenter_tilt() -> void:
	_tilt_neutral = _raw_tilt()
	_tilt_smooth = 0.0

# ------------------------------------------------------------------ per-frame

func refresh(dt: float) -> void:
	var r: Rider = world.rider
	if gear_lbl.visible:
		gear_lbl.text = str(r.gear)
		gear_lbl.add_theme_color_override("font_color", Color(1, 0.3, 0.25) if r.rpm > r.REDLINE * 0.97 else Color.WHITE)
		gear_up.active = false
		gear_dn.active = false
	score_lbl.text = _fmt(int(world.score))
	dist_lbl.text = "%.2f km   %s" % [r.distance / 1000.0, Game.MODE_NAMES[Game.mode]]
	var vs := root.get_viewport_rect().size
	var sfx_mat := speed_fx.material as ShaderMaterial
	sfx_mat.set_shader_parameter("amount", clampf((r.kmh() - 170.0) / 110.0, 0.0, 1.0) if not r.is_crashed else 0.0)
	sfx_mat.set_shader_parameter("aspect", vs.x / maxf(vs.y, 1.0))
	# Motion blur (Settings): the sides of the screen smear with speed, so the cars and scenery
	# being passed streak by while the road ahead and the bike stay sharp.
	var blur := clampf((r.kmh() - 90.0) / 170.0, 0.0, 1.0) if not r.is_crashed else 0.0
	speed_blur.visible = Game.quality >= 1 and Game.motion_blur and blur > 0.01
	if speed_blur.visible:
		(speed_blur.material as ShaderMaterial).set_shader_parameter("amount", blur)
	var la := absi(int(round(rad_to_deg(r.lean))))
	lean_lbl.text = ("%s %d°" % ["L" if r.lean < 0.0 else "R", la]) if la >= 5 and world.is_riding() else ""
	lean_lbl.add_theme_color_override("font_color", Color(1.0, 0.55, 0.15) if r.knee_scrape > 0.5 else Color(1, 1, 1, 0.85))
	visor.visible = Game.helmet_view and Game.view == Game.View.FIRST_PERSON and not r.is_crashed
	if visor.visible:
		var vmat := visor.material as ShaderMaterial
		vmat.set_shader_parameter("aspect", vs.x / maxf(vs.y, 1.0))
		vmat.set_shader_parameter("speed", clampf((r.kmh() - 150.0) / 150.0, 0.0, 1.0))
	speed_lbl.visible = Game.view != Game.View.FIRST_PERSON
	speed_lbl.text = "%d km/h   %s" % [int(round(r.kmh())), ("G%d" % r.gear)]
	if Game.mode == Game.Mode.TIME_TRIAL:
		info_lbl.text = "%.1f" % world.time_left
		info_lbl.add_theme_color_override("font_color", RED if world.time_left < 10.0 else Color.WHITE)
	elif Game.mode == Game.Mode.TWO_WAY and r.d < -0.3 and r.v > Rider.G:
		info_lbl.text = "ONCOMING x2"
		info_lbl.add_theme_color_override("font_color", ACCENT)
	elif r.v < 100.0 / 3.6 and world.is_riding() and world.run_time > 2.0:
		info_lbl.text = "100+ KM/H TO SCORE"
		info_lbl.add_theme_color_override("font_color", Color(1, 1, 1, 0.7))
	else:
		info_lbl.text = ""
	combo_lbl.text = ("COMBO x%d" % world.combo) if world.combo > 1 else ""
	combo_bar.visible = world.combo > 1
	if combo_bar.visible:
		var f: float = clampf(world.combo_timer / world.COMBO_WINDOW, 0.0, 1.0)
		combo_bar.size.x = 180.0 * f
		combo_bar.position.x = -90.0 * f
		combo_bar.color = ACCENT if f > 0.3 else RED
	streak_lbl.text = world.active_streak()
	telem_lbl.visible = Game.debug_overlay
	if telem_lbl.visible:
		_telem_t -= dt
		if _telem_t <= 0.0:
			_telem_t = 0.1
			telem_lbl.text = _telemetry_text(r)
	pedal_gas.active = r.throttle > 0.1
	pedal_brake.active = r.brake > 0.1 and world.is_riding()
	steer_l.active = _held("left")
	steer_r.active = _held("right")
	for p in [pedal_gas, pedal_brake, steer_l, steer_r]:
		p.queue_redraw()
	if world.is_countdown():
		var n := int(ceil(world.countdown))
		if n > 0:
			msg_lbl.text = str(n)
			msg_lbl.modulate.a = 1.0
	elif _msg_t > 0.0:
		_msg_t -= dt
		msg_lbl.modulate.a = clampf(_msg_t * 3.0, 0.0, 1.0)
	else:
		msg_lbl.text = ""

func _fmt(n: int) -> String:
	var s := str(absi(n))
	var out := ""
	while s.length() > 3:
		out = "," + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	return s + out

func show_message(text: String, t: float) -> void:
	msg_lbl.text = text
	msg_lbl.modulate.a = 1.0
	_msg_t = t

func _telemetry_text(r: Rider) -> String:
	var t: Dictionary = r.telemetry
	if t.is_empty():
		return ""
	var preset: String = ["Assisted", "Advanced", "Simulation"][int(t["handling"])]
	return "\n".join([
		"TELEMETRY  [%s]  fps %d" % [preset, Engine.get_frames_per_second()],
		"speed %5.1f km/h  rpm %5d  gear %d" % [t["speed_kmh"], int(t["rpm"]), t["gear"]],
		"thr %.2f  brk %.2f (F %.2f R %.2f)  steer in %+.2f  bar %+.1f deg" % [t["throttle"], t["brake"], t["brake_front"], t["brake_rear"], t["steer_input"], t["steer_angle_deg"]],
		"lean tgt %+5.1f  act %+5.1f  chassis %+5.1f  rate %+5.0f deg/s" % [t["lean_target_deg"], t["lean_deg"], t["chassis_lean_deg"], t["lean_rate_dps"]],
		"acc long %+.2f g  lat %+.2f g" % [t["accel_long_g"], t["accel_lat_g"]],
		"load F %4d N  R %4d N   susp F %+4.0f mm  R %+4.0f mm" % [int(t["fz_front_n"]), int(t["fz_rear_n"]), t["susp_front_mm"], t["susp_rear_mm"]],
		"grip use F %.2f  R %.2f   slip F %.2f  R %.2f  %s" % [t["grip_use_front"], t["grip_use_rear"], t["slip_front"], t["slip_rear"], "FRONT LOCK" if t["front_locked"] else ""],
		"CdA %.3f m2  surface grip %.2f  rear lift %.2f" % [t["cda_m2"], t["surface_grip"], t["rear_lift"]],
		"rider: tuck %.2f crouch %.2f brake %.2f hang %+.2f (%+.2f m)  leg: %s  knee %s" % [t["tuck"], t["crouch"], t["brake_posture"], t["hang"], t["rider_shift_m"], t["leg_dangle"], "DOWN" if t["knee_scrape"] > 0.5 else "-"],
	])

func combo_flash() -> void:
	combo_lbl.scale = Vector2(1.35, 1.35)
	var tw := create_tween()
	tw.tween_property(combo_lbl, "scale", Vector2.ONE, 0.25).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

func show_retry(on: bool) -> void:
	if not on:
		retry_btn.visible = false
		return
	# Appear after the impact has played out a little.
	get_tree().create_timer(0.45, true, false, true).timeout.connect(func():
		if world.state == world.State.CRASHED:
			retry_btn.visible = true)

func popup(text: String, combo: int) -> void:
	var l := _label(text, 30 if combo < 3 else 34, ACCENT if combo < 3 else Color(1, 0.45, 0.2))
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.custom_minimum_size = Vector2(600, 40)
	popup_box.add_child(l)
	popup_box.move_child(l, 0)
	l.pivot_offset = Vector2(300, 20)
	l.scale = Vector2(1.4, 1.4)
	var tw := create_tween()
	tw.tween_property(l, "scale", Vector2.ONE, 0.18).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_interval(1.1)
	tw.tween_property(l, "modulate:a", 0.0, 0.4)
	tw.tween_callback(l.queue_free)
	while popup_box.get_child_count() > 3:
		popup_box.get_child(popup_box.get_child_count() - 1).queue_free()
		break

# ------------------------------------------------------------------ panels

func _modal(title: String) -> Array:
	var shade := ColorRect.new()
	shade.color = Color(0, 0, 0, 0.55)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(shade)
	var box := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.07, 0.1, 0.94)
	sb.set_corner_radius_all(22)
	sb.content_margin_left = 40
	sb.content_margin_right = 40
	sb.content_margin_top = 26
	sb.content_margin_bottom = 30
	sb.border_color = Color(1, 1, 1, 0.08)
	sb.set_border_width_all(2)
	box.add_theme_stylebox_override("panel", sb)
	var cc := CenterContainer.new()
	cc.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.add_child(cc)
	cc.add_child(box)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	box.add_child(v)
	var t := _label(title, 46, Color.WHITE)
	t.add_theme_font_override("font", preload("res://assets/fonts/InterDisplay-BlackItalic.otf"))
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(t)
	return [shade, box, v]

func _center(_box: Control) -> void:
	pass

func _button(parent: Control, text: String, cb: Callable, primary: bool = false) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(340, 64)
	b.add_theme_font_size_override("font_size", 28)
	b.focus_mode = Control.FOCUS_NONE
	_style_button(b, Color(0.9, 0.13, 0.16) if primary else Color(0.16, 0.17, 0.22))
	b.pressed.connect(cb)
	parent.add_child(b)
	return b

func toggle_pause() -> void:
	if over_panel and over_panel.visible:
		return
	if pause_panel and pause_panel.visible:
		pause_panel.queue_free()
		pause_panel = null
		world.set_paused(false)
		_tilt_neutral = _raw_tilt()
		return
	world.set_paused(true)
	_touches.clear()
	var m := _modal("PAUSED")
	pause_panel = m[0]
	var v: VBoxContainer = m[2]
	# Buttons in pairs to keep the panel short enough for a phone screen.
	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 10)
	v.add_child(top_row)
	var rb := _button(top_row, "Resume", toggle_pause, true)
	rb.custom_minimum_size = Vector2(220, 60)
	if Game.steering == Game.Steering.TILT:
		var rc := _button(top_row, "Re-centre tilt", func():
			recenter_tilt()
			toggle_pause())
		rc.custom_minimum_size = Vector2(220, 60)
	# Camera: Cockpit / Chase (switches live), with that view's sliders underneath.
	var cam_box := VBoxContainer.new()
	cam_box.add_theme_constant_override("separation", 8)
	v.add_child(cam_box)
	_build_cam_controls(cam_box)
	# Live preview while paused: keep the camera updating.
	world.rider.update_visuals(0.0)
	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", 10)
	v.add_child(bottom)
	var r1 := _button(bottom, "Restart", func(): world.restart())
	var r2 := _button(bottom, "Main Menu", func(): world.quit_to_menu())
	r1.custom_minimum_size = Vector2(220, 60)
	r2.custom_minimum_size = Vector2(220, 60)
	_center(m[1])

func _build_cam_controls(box: VBoxContainer) -> void:
	for c in box.get_children():
		c.queue_free()
	var chase := Game.view == Game.View.CHASE
	var cb := _button(box, "Camera: " + ("Chase" if chase else "Cockpit"), func(): pass)
	cb.pressed.connect(func():
		Game.view = Game.View.FIRST_PERSON if Game.view == Game.View.CHASE else Game.View.CHASE
		Game.save()
		world.rider.set_view(Game.view)
		_preview_camera()
		_build_cam_controls.call_deferred(box))
	var rows: Array
	if chase:
		rows = [["Height", -0.3, 0.8, "chase_height"], ["Forward", -1.5, 1.0, "chase_forward"]]
	else:
		var hv := _button(box, "Helmet view: " + ("On" if Game.helmet_view else "Off"), func(): pass)
		hv.pressed.connect(func():
			Game.helmet_view = not Game.helmet_view
			Game.save()
			hv.text = "Helmet view: " + ("On" if Game.helmet_view else "Off"))
		rows = [["Height", -0.12, 0.15, "cam_height"], ["Forward", -0.15, 0.15, "cam_forward"],
				["Field of view", 45.0, 85.0, "cam_fov"], ["Look down", -22.0, -2.0, "cam_pitch"]]
	var pg := GridContainer.new()
	pg.columns = 2
	pg.add_theme_constant_override("h_separation", 20)
	box.add_child(pg)
	for row in rows:
		pg.add_child(_label(row[0], 22, Color(0.85, 0.88, 0.95)))
		var sl := HSlider.new()
		sl.min_value = row[1]
		sl.max_value = row[2]
		sl.step = (row[2] - row[1]) / 60.0
		sl.value = Game.get(row[3])
		sl.custom_minimum_size = Vector2(240, 44)
		var key: String = row[3]
		var on_change := func(x: float):
			Game.set(key, x)
			Game.save()
			_preview_camera()
		sl.value_changed.connect(on_change)
		pg.add_child(sl)

## While paused: let the camera settle on the new settings so the change is visible right away.
func _preview_camera() -> void:
	for i in 8:
		world.rider.update_visuals(0.12)

func show_game_over(score: int, distance: float, top: float, near: int, earned: int, is_best: bool) -> void:
	if pause_panel:
		pause_panel.queue_free()
		pause_panel = null
	_touches.clear()
	var m := _modal("NEW BEST!" if is_best else "RUN OVER")
	over_panel = m[0]
	var v: VBoxContainer = m[2]
	var big := _label(_fmt(score), 64, ACCENT)
	big.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(big)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 40)
	grid.add_theme_constant_override("v_separation", 4)
	v.add_child(grid)
	for row in [["Best", _fmt(Game.best_score(Game.mode))], ["Distance", "%.2f km" % (distance / 1000.0)],
			["Top speed", "%d km/h" % int(top)], ["Near misses", str(near)], ["Cash earned", "$%d" % earned]]:
		var a := _label(row[0], 24, Color(0.75, 0.78, 0.85))
		var b := _label(row[1], 24, Color.WHITE)
		b.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(a)
		grid.add_child(b)
	var sp := Control.new()
	sp.custom_minimum_size = Vector2(0, 8)
	v.add_child(sp)
	_button(v, "Ride Again", func(): world.restart(), true)
	_button(v, "Main Menu", func(): world.quit_to_menu())
	_center(m[1])

# ------------------------------------------------------------------ widgets

class Pedal extends Control:
	var kind := "gas"
	var active := false

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var rect := Rect2(Vector2.ZERO, size)
		var sb := StyleBoxFlat.new()
		var base := Color(0.05, 0.06, 0.08, 0.45)
		if active:
			base = Color(0.25, 0.27, 0.32, 0.6)
		sb.bg_color = base
		sb.set_corner_radius_all(22)
		sb.border_color = Color(1, 1, 1, 0.35 if active else 0.18)
		sb.set_border_width_all(3)
		draw_style_box(sb, rect)
		var c := size * 0.5
		var col := Color(1, 1, 1, 0.85 if active else 0.6)
		match kind:
			"gas":
				# ribbed pedal + up arrow
				for i in 5:
					var y := size.y * 0.3 + i * size.y * 0.1
					draw_line(Vector2(size.x * 0.3, y), Vector2(size.x * 0.7, y), col, 6.0)
				_label("GAS", col)
			"brake":
				draw_rect(Rect2(size.x * 0.28, size.y * 0.28, size.x * 0.44, size.y * 0.36), col, false, 5.0)
				for i in 3:
					var y2 := size.y * 0.36 + i * size.y * 0.1
					draw_line(Vector2(size.x * 0.34, y2), Vector2(size.x * 0.66, y2), col, 4.0)
				_label("BRAKE", col)
			"left":
				draw_colored_polygon(PackedVector2Array([c + Vector2(-34, 0), c + Vector2(24, -36), c + Vector2(24, 36)]), col)
			"right":
				draw_colored_polygon(PackedVector2Array([c + Vector2(34, 0), c + Vector2(-24, -36), c + Vector2(-24, 36)]), col)
			"up":
				draw_colored_polygon(PackedVector2Array([c + Vector2(0, -30), c + Vector2(20, -2), c + Vector2(-20, -2)]), col)
				_label("UP", col)
			"down":
				draw_colored_polygon(PackedVector2Array([c + Vector2(0, 0), c + Vector2(20, -28), c + Vector2(-20, -28)]), col)
				_label("DOWN", col)

	func _label(t: String, col: Color) -> void:
		var f := ThemeDB.fallback_font
		var w := f.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, 22).x
		draw_string(f, Vector2((size.x - w) * 0.5, size.y - 22), t, HORIZONTAL_ALIGNMENT_LEFT, -1, 22, col)
