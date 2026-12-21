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
var gauge: HudGauge
var speedo: BrushSpeedo
var burst: TextureRect          # manga speed lines from the screen edges (speed, near passes)
var _burst_kick := 0.0
var score_plate: Control
var combo_box: Control
var combo_num: Label
var combo_segs: Array[ColorRect] = []
var splash_root: Control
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
	bm.set_shader_parameter("samples", 8 if Game.effects_quality >= 2 else 5)
	speed_blur.material = bm
	speed_blur.visible = false
	root.add_child(speed_blur)
	speed_fx = ColorRect.new()
	speed_fx.set_anchors_preset(Control.PRESET_FULL_RECT)
	speed_fx.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sm := ShaderMaterial.new()
	sm.shader = preload("res://shaders/speed_lines.gdshader")
	if Game.art_style >= 1:
		sm.shader = load("res://visuals/shaders/speed_streaks_painted.gdshader")
		if Game.art_style == 2:      # Comic: white and teal strokes
			sm.set_shader_parameter("tint_warm", Color(1, 0.98, 0.94))
			sm.set_shader_parameter("tint_cool", Color(0.25, 0.9, 0.85))
		elif Game.art_style == 3:    # Manga: alternating ink and paper
			sm.set_shader_parameter("tint_warm", Color(0.05, 0.05, 0.06))
			sm.set_shader_parameter("tint_cool", BrushUI.CREAM)
			sm.set_shader_parameter("manga", true)
	speed_fx.material = sm
	root.add_child(speed_fx)
	burst = TextureRect.new()
	burst.texture = BrushUI.EDGE_BURST
	burst.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	burst.stretch_mode = TextureRect.STRETCH_SCALE
	burst.set_anchors_preset(Control.PRESET_FULL_RECT)
	burst.mouse_filter = Control.MOUSE_FILTER_IGNORE
	burst.modulate.a = 0.0
	if Game.art_style == 3:
		burst.modulate = Color(1, 1, 1, 0)
	root.add_child(burst)
	visor = ColorRect.new()
	visor.set_anchors_preset(Control.PRESET_FULL_RECT)
	visor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var vm := ShaderMaterial.new()
	vm.shader = preload("res://shaders/helmet_visor.gdshader")
	visor.material = vm
	root.add_child(visor)

	# --- top-left: score (brush-ink plate) ---
	var tl := Control.new()
	score_plate = tl
	tl.position = Vector2(14, 10)
	tl.rotation_degrees = -3.0
	tl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(tl)
	var plate := PanelContainer.new()
	plate.add_theme_stylebox_override("panel", BrushUI.stroke_box("ink", 30, 64, 4))
	plate.position = Vector2(0, 24)
	plate.custom_minimum_size = Vector2(290, 0)
	plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tl.add_child(plate)
	score_lbl = BrushUI.label("0", 52, BrushUI.CREAM, BrushUI.F_COMIC)
	plate.add_child(score_lbl)
	var tag := PanelContainer.new()
	tag.add_theme_stylebox_override("panel", BrushUI.stroke_box("red", 20, 34, 0))
	tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tag.add_child(BrushUI.label("SCORE", 20, BrushUI.CREAM, BrushUI.F_COMIC))
	tl.add_child(tag)
	dist_lbl = BrushUI.label("0.00 km", 22, BrushUI.CREAM, BrushUI.F_COMIC, 5)
	dist_lbl.position = Vector2(24, 104)
	tl.add_child(dist_lbl)

	# --- top-center: mode info ---
	info_lbl = BrushUI.label("", 38, Color.WHITE, BrushUI.F_COMIC, 8)
	info_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	info_lbl.set_anchors_preset(Control.PRESET_CENTER_TOP)
	info_lbl.position = Vector2(-200, 18)
	info_lbl.size = Vector2(400, 44)
	if Game.art_style == 3:
		info_lbl.add_theme_font_override("font", BrushUI.F_BRUSH)
	root.add_child(info_lbl)
	combo_lbl = _label("", 24, ACCENT)
	combo_lbl.visible = false
	combo_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	combo_lbl.set_anchors_preset(Control.PRESET_CENTER_TOP)
	combo_lbl.position = Vector2(-200, 58)
	combo_lbl.size = Vector2(400, 34)
	combo_lbl.pivot_offset = Vector2(200, 17)
	root.add_child(combo_lbl)
	_build_combo_box()
	combo_bar = ColorRect.new()
	combo_bar.color = ACCENT
	combo_bar.set_anchors_preset(Control.PRESET_CENTER_TOP)
	combo_bar.position = Vector2(-90, 94)
	combo_bar.size = Vector2(180, 5)
	combo_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(combo_bar)
	# Live bonus streak (HIGH SPEED / ONCOMING / WHEELIE) under the score panel.
	streak_lbl = BrushUI.label("", 26, BrushUI.CREAM if Game.art_style == 3 else BrushUI.TEAL, BrushUI.F_COMIC, 6)
	streak_lbl.position = Vector2(24, 140)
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
	splash_root = Control.new()
	splash_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	splash_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(splash_root)

	# --- big centre message ---
	msg_lbl = BrushUI.label("", 110, BrushUI.CREAM, BrushUI.F_BRUSH, 16)
	msg_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	msg_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	msg_lbl.set_anchors_preset(Control.PRESET_CENTER)
	msg_lbl.position = Vector2(-400, -150)
	msg_lbl.size = Vector2(800, 140)
	root.add_child(msg_lbl)

	# --- compact speed readout (chase view only; in first person the bike's own dash shows it) ---
	speed_lbl = _label("", 30, Color.WHITE)
	speed_lbl.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	speed_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	speed_lbl.position = Vector2(-430, 26)
	speed_lbl.size = Vector2(320, 44)
	root.add_child(speed_lbl)

	# --- chase-view instrument cluster (bottom centre) ---
	gauge = HudGauge.new()
	gauge.set_bike(w.rider.REDLINE)
	root.add_child(gauge)
	gauge.visible = false
	speedo = BrushSpeedo.new()
	speedo.redline = w.rider.REDLINE
	root.add_child(speedo)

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
	pause_btn.add_theme_font_override("font", BrushUI.F_COMIC)
	pause_btn.add_theme_font_size_override("font_size", 40)
	pause_btn.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	pause_btn.position = Vector2(-96, 14)
	pause_btn.size = Vector2(80, 66)
	pause_btn.focus_mode = Control.FOCUS_NONE
	_style_button(pause_btn, BrushUI.INK)
	for st in ["normal", "hover", "pressed"]:
		var pb := pause_btn.get_theme_stylebox(st).duplicate() as StyleBoxFlat
		pb.set_corner_radius_all(4)
		pb.skew = Vector2(0.18, 0)
		pb.border_color = BrushUI.CREAM
		pb.set_border_width_all(3)
		pause_btn.add_theme_stylebox_override(st, pb)
	pause_btn.add_theme_color_override("font_color", BrushUI.CREAM)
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
	_brushify(retry_btn, "red", 46)
	retry_btn.pressed.connect(func(): world.restart())
	retry_btn.visible = false
	root.add_child(retry_btn)

	_build_blackout()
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
	# Gauge in the free strip between the left controls and the pedals.
	var left_edge := (324.0 if touch else 26.0 + pw) + 12.0
	var right_edge := (pedal_brake.position.x if touch else pedal_gas.position.x) - 12.0
	# Kept to the left of centre so the bike (centre of the chase view) stays fully visible.
	var gw := clampf(minf(right_edge - left_edge, vs.x * 0.5 - left_edge - 40.0), 190.0, 262.0)
	var gh := gw * 250.0 / 300.0
	gauge.size = Vector2(gw, gh)
	gauge.position = Vector2(left_edge, vs.y - gh - 6.0)
	# Brush speedo: to the right of centre when there is room (clear of the bike), else left.
	var sw := clampf(right_edge - left_edge, 250.0, 340.0)
	speedo.size = Vector2(sw, sw * 150.0 / 340.0)
	var sx := right_edge - sw
	if sx < vs.x * 0.5 + 70.0:
		sx = left_edge
	speedo.position = Vector2(sx, vs.y - speedo.size.y - 8.0)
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
	_tick_revive(dt)
	var r: Rider = world.rider
	if gear_lbl.visible:
		gear_lbl.text = str(r.gear)
		gear_lbl.add_theme_color_override("font_color", Color(1, 0.3, 0.25) if r.rpm > r.REDLINE * 0.97 else Color.WHITE)
		gear_up.active = _held("up")
		gear_dn.active = _held("down")
	score_lbl.text = _fmt(int(world.score))
	dist_lbl.text = "%.2f km   %s" % [r.distance / 1000.0, Game.MODE_NAMES[Game.mode]]
	var vs := root.get_viewport_rect().size
	var sfx_mat := speed_fx.material as ShaderMaterial
	sfx_mat.set_shader_parameter("amount", clampf((r.kmh() - 135.0) / 120.0, 0.0, 1.0) if not r.is_crashed else 0.0)
	sfx_mat.set_shader_parameter("aspect", vs.x / maxf(vs.y, 1.0))
	# Motion blur (Settings): the sides of the screen smear with speed, so the cars and scenery
	# being passed streak by while the road ahead and the bike stay sharp.
	var blur := clampf((r.kmh() - 90.0) / 170.0, 0.0, 1.0) if not r.is_crashed else 0.0
	speed_blur.visible = Game.effects_quality >= 1 and Game.motion_blur and blur > 0.01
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
	# Chase view: the gauge cluster replaces the text readout (first person uses the bike's dash).
	var chase := Game.view != Game.View.FIRST_PERSON
	speed_lbl.visible = false
	gauge.visible = false
	lean_lbl.visible = not chase
	speedo.visible = not r.is_crashed and (over_panel == null or not over_panel.visible)
	if speedo.visible:
		speedo.rpm = r.rpm
		speedo.speed_kmh = r.kmh()
		speedo.gear = r.gear
		speedo.limiter = r.rpm > r.REDLINE * 1.0
		speedo.update_values(dt)
	# Ink speed lines from the edges: build with speed, punch on near passes.
	_burst_kick = move_toward(_burst_kick, 0.0, dt * 2.2)
	var ba := clampf((r.kmh() - 190.0) / 90.0, 0.0, 1.0) * 0.45 + _burst_kick
	if Game.art_style == 0:
		ba *= 0.6
	elif Game.art_style == 3:
		ba = smoothstep(135.0, 290.0, r.kmh()) * 0.70 + _burst_kick
	burst.modulate.a = clampf(ba, 0.0, 0.95) if not r.is_crashed else 0.0
	burst.visible = burst.modulate.a > 0.01
	if burst.visible and Game.art_style != 3:
		# A slight shimmer so the lines feel drawn, not pasted.
		burst.scale = Vector2.ONE * (1.0 + 0.015 * sin(world.run_time * 37.0))
		burst.pivot_offset = burst.size * 0.5
	if gauge.visible:
		gauge.rpm = r.rpm
		gauge.speed_kmh = r.kmh()
		gauge.gear = r.gear
		gauge.lean_deg = rad_to_deg(r.lean)
		gauge.knee_down = r.knee_scrape > 0.5
		gauge.throttle = r.throttle
		gauge.brake = r.brake
		gauge.limiter = r.rpm > r.REDLINE * 1.0
		gauge.update_values(dt)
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
	if Game.art_style == 3 and info_lbl.text == "" and world.is_riding():
		var hot := r.rpm >= r.REDLINE * 0.93
		info_lbl.text = "REDLINE!" if hot else "NO LIMIT"
		info_lbl.add_theme_color_override("font_color", BrushUI.RED if hot else BrushUI.CREAM)
	combo_lbl.text = ("COMBO x%d" % world.combo) if world.combo > 1 else ""
	_update_combo_box()
	combo_bar.visible = false
	if false:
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
	pedal_gas.amount = r.throttle
	pedal_brake.amount = r.brake if world.is_riding() else 0.0
	pedal_brake.abs_on = r.slip_front > 0.3 and r.brake > 0.3 and world.is_riding()
	steer_l.active = _held("left")
	steer_r.active = _held("right")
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
	if combo_box:
		combo_box.scale = Vector2(1.3, 1.3)
		var tw := create_tween()
		tw.tween_property(combo_box, "scale", Vector2.ONE, 0.25).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

## Ink speed-line punch (near passes).
func burst_kick(amount: float) -> void:
	_burst_kick = maxf(_burst_kick, amount)

func show_retry(on: bool) -> void:
	if not on:
		retry_btn.visible = false
		return
	# Appear after the impact has played out a little.
	get_tree().create_timer(0.45, true, false, true).timeout.connect(func():
		if world.state == world.State.CRASHED:
			retry_btn.visible = true)

## Brush splash for scoring events: "NEAR PASS!  +500", streak bonuses, combo ends.
func popup(text: String, combo: int) -> void:
	var title := text
	var pts := ""
	var k := text.rfind("  +")
	if k > 0:
		title = text.substr(0, k)
		pts = text.substr(k + 2)
	var big := false
	if title.ends_with("NEAR MISS") or title.ends_with("CLOSE CALL"):
		big = true
		var close := title.ends_with("CLOSE CALL")
		title = title.replace("CLOSE CALL", "PERFECT PASS!").replace("NEAR MISS", "NEAR PASS!")
		burst_kick(0.9 if close else 0.6)
	_splash(title, pts, big, combo)

func _splash(title: String, pts: String, big: bool, combo: int) -> void:
	# One big splash at a time; small ones stack below it briefly.
	if big:
		for c in splash_root.get_children():
			if Game.art_style != 3 or c.get_meta("big", false):
				c.queue_free()
	var vs := root.get_viewport_rect().size
	var n := Control.new()
	n.mouse_filter = Control.MOUSE_FILTER_IGNORE
	n.set_meta("big", big)
	var manga := Game.art_style == 3
	var y := vs.y * (0.2 if big else 0.36)
	n.position = Vector2(vs.x - 300.0, 103.0 if big else 232.0) if manga else Vector2(vs.x * 0.5, y)
	n.rotation_degrees = -7.0
	splash_root.add_child(n)
	var fs := 78 if big else 40
	if manga:
		fs = clampi(int(505.0 / maxf(title.length(), 1)), 20, 48) if big else 24
	var sl := BrushUI.tex(BrushUI.SLASH_RED, Vector2(-380, -30) if big else Vector2(-230, -8), Vector2(760, 120) if big else Vector2(460, 66), 0.0)
	if manga:
		sl.texture = BrushUI.TEX["cream"] if big else BrushUI.TEX["black"]
		sl.size = Vector2(390, 84 if big else 57)
		sl.position = -sl.size * 0.5
	n.add_child(sl)
	var t := BrushUI.label(title, fs, BrushUI.CREAM, BrushUI.F_BRUSH, 14 if big else 9)
	if manga and big:
		t.add_theme_color_override("font_color", BrushUI.INK)
		t.add_theme_color_override("font_outline_color", BrushUI.CREAM)
		t.add_theme_constant_override("outline_size", 2)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	t.size = Vector2(900, fs * 1.4)
	t.position = Vector2(-450, -fs * 0.7)
	n.add_child(t)
	if pts != "":
		var pcol := BrushUI.RED if combo >= 3 or big else BrushUI.TEAL
		var p := BrushUI.label(pts, int(fs * 0.95), pcol, BrushUI.F_COMIC, 12 if big else 8)
		p.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		p.size = Vector2(500, fs * 1.2)
		p.position = Vector2(-120, fs * 0.55)
		if manga:
			p.add_theme_font_override("font", BrushUI.F_BRUSH)
			p.add_theme_color_override("font_color", BrushUI.RED)
			p.add_theme_font_size_override("font_size", 54 if big else 32)
			p.position = Vector2(-213, 19 if big else 12)
		n.add_child(p)
	n.scale = Vector2(0.72, 0.72) if manga else Vector2(1.7, 1.7)
	n.modulate.a = 0.0
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(n, "scale", Vector2.ONE, 0.2).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(n, "modulate:a", 1.0, 0.08)
	tw.chain().tween_interval(0.75 if big else 1.0)
	tw.chain().tween_property(n, "modulate:a", 0.0, 0.3)
	tw.parallel().tween_property(n, "position:x", n.position.x + 60.0, 0.3)
	tw.chain().tween_callback(n.queue_free)
	while splash_root.get_child_count() > 4:
		splash_root.get_child(0).free()

## "x15 COMBO" block on the left with a draining segmented timer.
func _build_combo_box() -> void:
	combo_box = Control.new()
	combo_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	combo_box.position = Vector2(26, 190)
	combo_box.rotation_degrees = -8.0
	combo_box.visible = false
	root.add_child(combo_box)
	combo_num = BrushUI.label("x2", 104, BrushUI.RED, BrushUI.F_COMIC, 16)
	if Game.art_style == 3:
		combo_box.position = Vector2(18, 14)
		combo_box.add_child(BrushUI.tex(BrushUI.SPLAT_BLACK, Vector2(-80, -45), Vector2(405, 263)))
		combo_num.add_theme_font_override("font", BrushUI.F_BRUSH)
		combo_num.add_theme_font_size_override("font_size", 82)
	combo_box.add_child(combo_num)
	var cw := BrushUI.label("COMBO", 46, BrushUI.CREAM, BrushUI.F_BRUSH, 10)
	cw.position = Vector2(4, 104)
	combo_box.add_child(cw)
	for i in 10:
		var seg := ColorRect.new()
		seg.size = Vector2(20, 11)
		seg.position = Vector2(8 + i * 24, 172)
		seg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		combo_box.add_child(seg)
		combo_segs.append(seg)

func _update_combo_box() -> void:
	var on: bool = world.combo > 1
	combo_box.visible = on
	if Game.art_style == 3:
		# The splatter and its timer bar end near y 232; the plate drops below that.
		score_plate.position = Vector2(18, 244) if on else Vector2(14, 10)
		streak_lbl.position.y = 380.0 if on else 140.0
	if not on:
		return
	combo_num.text = "x%d" % world.combo
	combo_box.pivot_offset = Vector2(60, 100)
	var f: float = clampf(world.combo_timer / world.COMBO_WINDOW, 0.0, 1.0)
	var lit := int(ceil(f * 10.0))
	for i in 10:
		var c := Color(0.15, 0.15, 0.17, 0.7)
		if i < lit:
			c = BrushUI.TEAL if i < 4 else BrushUI.CREAM
			if f < 0.3:
				c = BrushUI.RED
		if Game.art_style == 3:
			c = BrushUI.RED if i < lit else BrushUI.INK
		combo_segs[i].color = c

## Brush look for an existing button.
func _brushify(b: Button, kind: String, fs: int) -> void:
	b.add_theme_font_override("font", BrushUI.F_BRUSH)
	b.add_theme_font_size_override("font_size", fs)
	b.add_theme_stylebox_override("normal", BrushUI.stroke_box(kind, 40, 60, 8))
	b.add_theme_stylebox_override("hover", BrushUI.stroke_box(kind, 40, 60, 8, Color(1.12, 1.12, 1.12)))
	b.add_theme_stylebox_override("pressed", BrushUI.stroke_box(kind, 46, 54, 8, Color(1.3, 1.25, 1.25)))
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	for c in ["font_color", "font_hover_color", "font_pressed_color"]:
		b.add_theme_color_override(c, BrushUI.CREAM)

# ------------------------------------------------------------------ crash blackout + revive

var black: ColorRect
var crash_lbl: Label
var revive_box: VBoxContainer
var _revive_fill: ColorRect
var _revive_left := 0.0
var _revive_len := 0.0
var _revive_on := false
var _black_tw: Tween

func _build_blackout() -> void:
	black = ColorRect.new()
	black.color = Color.BLACK
	black.set_anchors_preset(Control.PRESET_FULL_RECT)
	black.mouse_filter = Control.MOUSE_FILTER_STOP
	black.visible = false
	root.add_child(black)
	crash_lbl = Label.new()
	crash_lbl.text = "CRASHED"
	crash_lbl.add_theme_font_override("font", BrushUI.F_BRUSH)
	crash_lbl.add_theme_font_size_override("font_size", 130)
	crash_lbl.add_theme_color_override("font_outline_color", BrushUI.RED)
	crash_lbl.add_theme_constant_override("outline_size", 6)
	crash_lbl.add_theme_color_override("font_color", Color.WHITE)
	crash_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	crash_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	crash_lbl.set_anchors_preset(Control.PRESET_FULL_RECT)
	crash_lbl.offset_bottom = -230.0
	crash_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	black.add_child(crash_lbl)
	revive_box = VBoxContainer.new()
	revive_box.set_anchors_preset(Control.PRESET_FULL_RECT)
	revive_box.offset_top = 330.0
	revive_box.alignment = BoxContainer.ALIGNMENT_BEGIN
	revive_box.add_theme_constant_override("separation", 16)
	revive_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	black.add_child(revive_box)

## The crash: the screen cuts straight to black, then "CRASHED" slams in.
func crash_blackout() -> void:
	_touches.clear()
	retry_btn.visible = false
	if _black_tw:
		_black_tw.kill()
	black.visible = true
	black.modulate.a = 1.0
	crash_lbl.visible = false
	revive_box.visible = false
	_revive_on = false
	await get_tree().create_timer(0.32, true, false, true).timeout
	if not black.visible:
		return
	crash_lbl.visible = true
	crash_lbl.pivot_offset = crash_lbl.size * 0.5
	crash_lbl.scale = Vector2(1.7, 1.7)
	crash_lbl.modulate = Color(1, 0.25, 0.2, 0.0)
	var tw := create_tween().set_parallel()
	tw.tween_property(crash_lbl, "scale", Vector2.ONE, 0.22).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	tw.tween_property(crash_lbl, "modulate", Color(1, 1, 1, 1), 0.3)
	# Impact shake of the title as it lands.
	var tw2 := create_tween()
	tw2.tween_interval(0.2)
	for k in 5:
		var off := Vector2(randf_range(-1, 1), randf_range(-1, 1)) * 14.0 * (1.0 - k / 5.0)
		tw2.tween_property(crash_lbl, "position", off, 0.035)
	tw2.tween_property(crash_lbl, "position", Vector2.ZERO, 0.04)

## Offer a revive under the title: watch an ad (if `ad_ok`) or pay `gem_cost` gems (-1 = not
## offered). Declines by itself after `seconds`.
func show_revive_offer(gem_cost: int, ad_ok: bool, seconds: float) -> void:
	for c in revive_box.get_children():
		c.queue_free()
	revive_box.visible = true
	var q := _label("CONTINUE?", 34, Color(1, 1, 1, 0.92))
	q.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	revive_box.add_child(q)
	# Countdown bar.
	var bar_c := CenterContainer.new()
	bar_c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	revive_box.add_child(bar_c)
	var bar := ColorRect.new()
	bar.color = Color(1, 1, 1, 0.12)
	bar.custom_minimum_size = Vector2(420, 8)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar_c.add_child(bar)
	_revive_fill = ColorRect.new()
	_revive_fill.color = Color(1.0, 0.75, 0.2)
	_revive_fill.size = Vector2(420, 8)
	_revive_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_child(_revive_fill)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 22)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	revive_box.add_child(row)
	if ad_ok:
		var b := _icon_btn(row, "play", "WATCH AD", "free revive", Color(0.13, 0.62, 0.32))
		b.pressed.connect(func():
			_revive_on = false
			world.revive_with_ad())
	if gem_cost >= 0:
		var enough := Game.gems >= gem_cost
		var b := _icon_btn(row, "gem", "REVIVE  %d" % gem_cost, "you have %d" % Game.gems, Color(0.12, 0.42, 0.85))
		b.disabled = not enough
		if not enough:
			b.modulate.a = 0.45
		b.pressed.connect(func():
			_revive_on = false
			world.revive_with_gems())
	var no := Button.new()
	no.text = "No thanks"
	no.flat = true
	no.focus_mode = Control.FOCUS_NONE
	no.add_theme_font_size_override("font_size", 24)
	no.add_theme_color_override("font_color", Color(1, 1, 1, 0.55))
	no.add_theme_color_override("font_hover_color", Color(1, 1, 1, 0.8))
	no.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	no.pressed.connect(func():
		_revive_on = false
		world.decline_revive())
	revive_box.add_child(no)
	revive_box.modulate.a = 0.0
	create_tween().tween_property(revive_box, "modulate:a", 1.0, 0.25)
	_revive_len = seconds
	_revive_left = seconds
	_revive_on = true

func _icon_btn(parent: Control, icon: String, text: String, sub: String, bg: Color) -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(300, 96)
	b.focus_mode = Control.FOCUS_NONE
	_style_button(b, bg)
	parent.add_child(b)
	var h := HBoxContainer.new()
	h.set_anchors_preset(Control.PRESET_FULL_RECT)
	h.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_theme_constant_override("separation", 14)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(h)
	var ic := MenuIcon.new()
	ic.kind = icon
	ic.custom_minimum_size = Vector2(40, 40)
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(ic)
	var v := VBoxContainer.new()
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", -2)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(v)
	var t := _label(text, 30, Color.WHITE)
	t.add_theme_font_override("font", BrushUI.F_BRUSH)
	t.add_theme_color_override("font_outline_color", BrushUI.INK)
	t.add_theme_constant_override("outline_size", 10)
	v.add_child(t)
	v.add_child(_label(sub, 18, Color(1, 1, 1, 0.7)))
	return b

func _tick_revive(dt: float) -> void:
	if not _revive_on:
		return
	_revive_left -= dt
	if _revive_fill:
		_revive_fill.size.x = 420.0 * clampf(_revive_left / maxf(_revive_len, 0.01), 0.0, 1.0)
	if _revive_left <= 0.0:
		_revive_on = false
		world.decline_revive()

## Revived: the black lifts and the ride carries on.
func lift_blackout() -> void:
	_revive_on = false
	revive_box.visible = false
	crash_lbl.visible = false
	_touches.clear()
	if _black_tw:
		_black_tw.kill()
	_black_tw = create_tween()
	_black_tw.tween_property(black, "modulate:a", 0.0, 0.45).set_trans(Tween.TRANS_SINE)
	_black_tw.tween_callback(func(): black.visible = false)

## No revive: keep the black behind the results panel.
func end_blackout_offer() -> void:
	_revive_on = false
	revive_box.visible = false

# ------------------------------------------------------------------ panels

func _modal(title: String) -> Array:
	var shade := ColorRect.new()
	shade.color = Color(0, 0, 0, 0.55)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(shade)
	var box := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.035, 0.03, 0.035, 0.94)
	sb.set_corner_radius_all(4)
	sb.skew = Vector2(0.06, 0)
	sb.content_margin_left = 40
	sb.content_margin_right = 40
	sb.content_margin_top = 26
	sb.content_margin_bottom = 30
	sb.border_color = BrushUI.RED
	sb.set_border_width_all(0)
	sb.border_width_left = 8
	sb.border_width_bottom = 4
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
	var b := BrushUI.button(text.to_upper(), "red" if primary else "ink", 32, Vector2(380, 72))
	b.alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.pressed.connect(cb)
	parent.add_child(b)
	return b

func toggle_pause() -> void:
	if over_panel and over_panel.visible:
		return
	if black and black.visible:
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

func show_game_over(score: int, distance: float, top: float, near: int, earned: int, is_best: bool, gems_won: int = 0) -> void:
	if pause_panel:
		pause_panel.queue_free()
		pause_panel = null
	_touches.clear()
	for c in splash_root.get_children():
		c.queue_free()
	combo_box.visible = false
	for c in [pedal_gas, pedal_brake, steer_l, steer_r, gear_up, gear_dn, gear_lbl, pause_btn, retry_btn]:
		c.visible = false
	# Lift the crash blackout: the results sit over the scene.
	if black and black.visible:
		if _black_tw:
			_black_tw.kill()
		crash_lbl.visible = false
		revive_box.visible = false
		_black_tw = create_tween()
		_black_tw.tween_property(black, "modulate:a", 0.0, 0.35)
		_black_tw.tween_callback(func(): black.visible = false)
	# Full-screen results in the brush-ink style: strokes on the left, the scene on the right.
	over_panel = Control.new()
	over_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(over_panel)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.35)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	over_panel.add_child(dim)
	var strokes := TextureRect.new()
	strokes.texture = BrushUI.MENU_STROKES
	strokes.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	strokes.stretch_mode = TextureRect.STRETCH_SCALE
	strokes.set_anchors_preset(Control.PRESET_FULL_RECT)
	strokes.anchor_right = 0.85
	strokes.mouse_filter = Control.MOUSE_FILTER_IGNORE
	over_panel.add_child(strokes)
	var col := Control.new()
	col.position = Vector2(40, 18)
	col.rotation_degrees = -5.0
	over_panel.add_child(col)
	var tag := PanelContainer.new()
	tag.add_theme_stylebox_override("panel", BrushUI.stroke_box("red", 24, 50, 2))
	tag.add_child(BrushUI.label("RIDE COMPLETE  //", 26, BrushUI.CREAM, BrushUI.F_COMIC))
	col.add_child(tag)
	var head := BrushUI.label("NEW RECORD" if is_best else "RUN OVER", 82, BrushUI.CREAM, BrushUI.F_BRUSH, 14)
	head.position = Vector2(0, 40)
	col.add_child(head)
	var big := BrushUI.label(_fmt(score), 118, BrushUI.RED, BrushUI.F_COMIC, 18)
	big.position = Vector2(10, 140)
	col.add_child(big)
	var rows := VBoxContainer.new()
	rows.position = Vector2(14, 290)
	rows.add_theme_constant_override("separation", 2)
	col.add_child(rows)
	for row in [["TOP SPEED", "%d km/h" % int(top)], ["NEAR PASSES", str(near)],
			["DISTANCE", "%.2f km" % (distance / 1000.0)], ["BEST", _fmt(Game.best_score(Game.mode))],
			["EARNED", "$%s   +%d gems" % [_fmt(earned), gems_won]]]:
		var pc := PanelContainer.new()
		pc.add_theme_stylebox_override("panel", BrushUI.stroke_box("ink", 30, 70, 0))
		pc.custom_minimum_size = Vector2(500, 0)
		var h := HBoxContainer.new()
		pc.add_child(h)
		var a_l := BrushUI.label(row[0], 28, BrushUI.CREAM, BrushUI.F_COMIC)
		a_l.custom_minimum_size = Vector2(200, 0)
		h.add_child(a_l)
		h.add_child(BrushUI.label(row[1], 30, BrushUI.RED, BrushUI.F_COMIC))
		rows.add_child(pc)
	var btns := VBoxContainer.new()
	btns.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	btns.position = Vector2(30, -196)
	btns.rotation_degrees = -4.0
	btns.add_theme_constant_override("separation", 0)
	over_panel.add_child(btns)
	var again := BrushUI.button("RIDE AGAIN  »", "red", 54, Vector2(470, 104))
	again.pressed.connect(func(): world.restart())
	btns.add_child(again)
	var menu := BrushUI.button("MAIN MENU", "ink", 30, Vector2(300, 70))
	menu.pressed.connect(func(): world.quit_to_menu())
	btns.add_child(menu)
	# Slam in.
	col.modulate.a = 0.0
	col.position.x -= 120.0
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(col, "modulate:a", 1.0, 0.25)
	tw.tween_property(col, "position:x", 40.0, 0.35).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

# ------------------------------------------------------------------ widgets

class Pedal extends Control:
	var kind := "gas"
	var active := false
	var amount := 0.0          # actual input (throttle / brake 0..1) for the fill
	var abs_on := false
	var _press := 0.0          # animated 0..1
	var _t := 0.0
	static var _font: Font
	static var _font_b: Font

	const GAS_COL := Color(0.25, 0.95, 0.85)      # teal, as the brush UI accent
	const BRAKE_COL := Color(1.0, 0.24, 0.2)
	const NEUTRAL_COL := Color(0.85, 0.9, 1.0)

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		if _font == null:
			_font = preload("res://assets/fonts/Inter-SemiBold.otf")
			_font_b = preload("res://assets/fonts/Inter-ExtraBoldItalic.otf")

	func _process(dt: float) -> void:
		if not visible:
			return
		_t += dt
		var want := 1.0 if active else 0.0
		var np := move_toward(_press, want, dt * (14.0 if active else 7.0))
		if absf(np - _press) > 0.001 or active or amount > 0.01 or abs_on:
			_press = np
			queue_redraw()

	func _accent() -> Color:
		match kind:
			"gas":
				# Manga keeps to ink, cream and vermilion.
				return BrushUI.CREAM if Game.art_style == 3 else GAS_COL
			"brake":
				return BRAKE_COL
		return NEUTRAL_COL

	func _draw() -> void:
		var acc := _accent()
		# Press: the whole button sinks a little (scaled about its centre).
		var sc := 1.0 - 0.05 * _press
		var c := size * 0.5
		draw_set_transform(c * (1.0 - sc) + Vector2(0, 3.0 * _press), 0.0, Vector2(sc, sc))
		var rect := Rect2(Vector2.ZERO, size)
		var rad := int(minf(size.x, size.y) * 0.2)
		# Drop shadow.
		var sh := StyleBoxFlat.new()
		sh.bg_color = Color(0, 0, 0, 0.0)
		sh.set_corner_radius_all(rad)
		sh.shadow_color = Color(0, 0, 0, 0.35 * (1.0 - _press * 0.6))
		sh.shadow_size = 10
		sh.shadow_offset = Vector2(0, 5)
		draw_style_box(sh, rect)
		# Glass body.
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.05, 0.06, 0.08, 0.5).lerp(Color(acc.r * 0.25, acc.g * 0.25, acc.b * 0.25, 0.62), _press)
		sb.set_corner_radius_all(rad)
		sb.border_color = Color(1, 1, 1, 0.16).lerp(Color(acc.r, acc.g, acc.b, 0.95), _press)
		sb.set_border_width_all(2 if _press < 0.5 else 3)
		if _press > 0.05:
			sb.shadow_color = Color(acc.r, acc.g, acc.b, 0.35 * _press)
			sb.shadow_size = int(14.0 * _press)
		draw_style_box(sb, rect)
		# Input fill rising from the bottom (gas / brake).
		if kind in ["gas", "brake"] and amount > 0.01:
			var inset := 5.0
			var h := (size.y - inset * 2.0) * clampf(amount, 0.0, 1.0)
			var fill := StyleBoxFlat.new()
			fill.bg_color = Color(acc.r, acc.g, acc.b, 0.28)
			fill.set_corner_radius_all(maxi(rad - 4, 2))
			draw_style_box(fill, Rect2(inset, size.y - inset - h, size.x - inset * 2.0, h))
			draw_line(Vector2(inset + 8, size.y - inset - h), Vector2(size.x - inset - 8, size.y - inset - h), Color(acc.r, acc.g, acc.b, 0.9), 2.0)
		var col := Color(1, 1, 1, 0.62).lerp(Color.WHITE, _press)
		match kind:
			"gas":
				_plate(Rect2(size.x * 0.28, size.y * 0.14, size.x * 0.44, size.y * 0.5), 4, col)
				_label("GAS", col)
			"brake":
				_plate(Rect2(size.x * 0.2, size.y * 0.2, size.x * 0.6, size.y * 0.36), 3, col)
				_label("BRAKE", col)
				if abs_on and fmod(_t * 9.0, 2.0) < 1.1:
					var chip := Rect2(size.x * 0.5 - 24, 8, 48, 22)
					var cb := StyleBoxFlat.new()
					cb.bg_color = Color(1.0, 0.62, 0.1, 0.95)
					cb.set_corner_radius_all(6)
					draw_style_box(cb, chip)
					_text("ABS", chip.get_center() + Vector2(0, 6), 15, Color(0.1, 0.06, 0.0), true)
			"left":
				_chevron(c, -1.0, col)
			"right":
				_chevron(c, 1.0, col)
			"up":
				_shift_arrow(c + Vector2(0, -8), -1.0, col)
				_label("SHIFT +", col, 15)
			"down":
				_shift_arrow(c + Vector2(0, -8), 1.0, col)
				_label("SHIFT −", col, 15)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	## Pedal: a tapered aluminium plate with rubber grip ribs, on a hinge at the bottom.
	func _plate(r: Rect2, ribs: int, col: Color) -> void:
		var top_w := r.size.x
		var bot_w := r.size.x * 0.72
		var cx := r.position.x + r.size.x * 0.5
		var y0 := r.position.y
		var y1 := r.end.y
		var poly := PackedVector2Array([
			Vector2(cx - top_w * 0.5, y0 + 6), Vector2(cx - top_w * 0.5 + 6, y0), Vector2(cx + top_w * 0.5 - 6, y0),
			Vector2(cx + top_w * 0.5, y0 + 6), Vector2(cx + bot_w * 0.5, y1), Vector2(cx - bot_w * 0.5, y1)])
		draw_colored_polygon(poly, Color(col.r, col.g, col.b, col.a * 0.22))
		var outline := poly.duplicate()
		outline.append(poly[0])
		draw_polyline(outline, Color(col.r, col.g, col.b, col.a * 0.85), 3.0, true)
		# Grip ribs, narrowing with the plate.
		for i in ribs:
			var t := (i + 1.0) / (ribs + 1.0)
			var y := lerpf(y0, y1, t)
			var hw := lerpf(top_w, bot_w, t) * 0.5 - 9.0
			draw_line(Vector2(cx - hw, y), Vector2(cx + hw, y), col, 4.0, true)
		# Hinge rod.
		draw_line(Vector2(cx - bot_w * 0.35, y1 + 7), Vector2(cx + bot_w * 0.35, y1 + 7), Color(col.r, col.g, col.b, col.a * 0.7), 5.0, true)
		draw_circle(Vector2(cx, y1 + 7), 5.0, col)

	func _chevron(c: Vector2, d: float, col: Color) -> void:
		for k in 2:
			var o := c + Vector2(d * (k * 22.0 - 10.0), 0)
			var a := col if k == 1 else Color(col.r, col.g, col.b, col.a * 0.55)
			var pts := PackedVector2Array([o + Vector2(-d * 16, -28), o + Vector2(d * 12, 0), o + Vector2(-d * 16, 28)])
			draw_polyline(pts, a, 9.0, true)

	func _shift_arrow(c: Vector2, d: float, col: Color) -> void:
		var pts := PackedVector2Array([c + Vector2(-18, -8.0 * d), c + Vector2(0, 10.0 * d), c + Vector2(18, -8.0 * d)])
		draw_polyline(pts, col, 7.0, true)

	func _label(t: String, col: Color, fs: int = 19) -> void:
		_text(t, Vector2(size.x * 0.5, size.y - 16), fs, col)

	func _text(t: String, p: Vector2, fs: int, col: Color, bold: bool = false) -> void:
		var f := _font_b if bold else _font
		var w := f.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		draw_string(f, Vector2(p.x - w * 0.5, p.y), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
