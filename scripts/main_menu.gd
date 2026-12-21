extends Node3D
## Main menu: bike showroom on a turntable plus mode / time-of-day / settings UI.


var bike: BikeVisual
var cam: Camera3D
var turntable: Node3D
var ui: Control
var settings_panel: Control
var _t := 0.0
var best_lbl: Label
var cash_lbl: Label
var gem_lbl: Label
var garage_panel: Control
var _upgrade_rows := {}
var _paint_btns: Array[Button] = []
var _suit_btns: Array[Button] = []
var _browse := 0                  # bike shown in the garage (may not be owned yet)
var _bike_name: Label
var _bike_blurb: Label
var _bike_stats: Label
var _bike_btn: Button
var _turntable: Node3D

func _ready() -> void:
	if Benchmark.resume_if_needed():
		return          # a benchmark was interrupted (app closed): carry on with it
	_build_scene()
	_build_ui()
	_apply_menu_style()   # again, now that the key art exists
	if Game.bench_msg != "":
		_bench_popup(Game.bench_msg, false)
		Game.bench_msg = ""
	elif Game.has_flag("bench"):
		Benchmark.start()
	elif not Game.benchmarked and (OS.get_name() in ["Android", "iOS"] or Game.has_flag("benchfirst")) \
			and not (Game.has_flag("shot") or Game.has_flag("autotest") or Game.has_flag("shots")):
		_bench_popup("Welcome! Before your first ride, Throttle Rush takes a 2 minute test ride\nto pick the best graphics this phone can run at 40+ fps.", true)
	if Game.has_flag("shot") and Game.has_flag("menu"):
		if Game.has_flag("settings"):
			_show_settings(true)
			if Game.has_flag("tab"):
				_select_tab(int(Game.flag("tab", "0")))
		if Game.has_flag("garage"):
			_show_garage(true)
		if Game.has_flag("modes"):
			_set_page("modes")
		await get_tree().create_timer(float(Game.flag("at", "1.0"))).timeout
		await Game.save_shot(String(Game.flag("shot")))
		get_tree().quit()

func _build_scene() -> void:
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.035, 0.04, 0.055)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.5, 0.55, 0.7)
	env.ambient_light_energy = 0.35
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.glow_enabled = true
	env.glow_intensity = 0.5
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_light_color = env.background_color
	env.fog_depth_begin = 6.0
	env.fog_depth_end = 22.0
	env.fog_sky_affect = 1.0
	we.environment = env
	add_child(we)
	# Studio lights.
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-38, 35, 0)
	key.light_energy = 1.8
	key.shadow_enabled = true
	key.directional_shadow_max_distance = 20.0
	add_child(key)
	for p in [[Vector3(-3.5, 2.5, -3), Color(0.45, 0.6, 1.0), 4.0], [Vector3(3.5, 2.0, 2.5), Color(1.0, 0.7, 0.45), 3.0], [Vector3(-1, 3.5, 4), Color(1, 1, 1), 3.5]]:
		var o := OmniLight3D.new()
		o.position = p[0]
		o.light_color = p[1]
		o.light_energy = p[2]
		o.omni_range = 12.0
		add_child(o)
	# Glossy floor with a soft spotlight pool.
	var floor_mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(160, 160)
	floor_mi.mesh = pm
	var fm := ShaderMaterial.new()
	fm.shader = preload("res://shaders/showroom_floor.gdshader")
	floor_mi.material_override = fm
	add_child(floor_mi)
	turntable = Node3D.new()
	add_child(turntable)
	var disc := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 1.9
	cm.bottom_radius = 1.95
	cm.height = 0.06
	cm.radial_segments = 64
	disc.mesh = cm
	var dm := StandardMaterial3D.new()
	dm.albedo_color = Color(0.09, 0.09, 0.1)
	dm.metallic = 0.7
	dm.roughness = 0.25
	disc.material_override = dm
	disc.position.y = 0.03
	turntable.add_child(disc)
	_turntable = turntable
	_browse = Game.bike
	_spawn_bike(Game.bike)
	# Studio softboxes: bright panels around the bike that show up as long highlights in the paint.
	var soft := StandardMaterial3D.new()
	soft.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	soft.albedo_color = Color(1, 1, 1)
	soft.emission_enabled = true
	soft.emission = Color(1, 1, 1)
	soft.emission_energy_multiplier = 2.5
	soft.cull_mode = BaseMaterial3D.CULL_DISABLED
	for b in [[Vector3(0, 4.2, 0), Vector3(-PI * 0.5, 0, 0), Vector2(5.0, 1.4)],
			[Vector3(-4.5, 2.0, -1.0), Vector3(0, PI * 0.35, 0), Vector2(2.2, 3.2)],
			[Vector3(3.5, 1.8, -3.5), Vector3(0, -PI * 0.2, 0), Vector2(3.0, 2.0)],
			[Vector3(-1.5, 2.2, -5.0), Vector3(0, 0.15, 0), Vector2(4.0, 1.0)]]:
		var q := MeshInstance3D.new()
		var qm := QuadMesh.new()
		qm.size = b[2]
		q.mesh = qm
		q.material_override = soft
		q.position = b[0]
		q.rotation = b[1]
		q.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		q.layers = 4          # seen by the reflection probe, hidden from the camera
		add_child(q)
	var probe := ReflectionProbe.new()
	probe.update_mode = ReflectionProbe.UPDATE_ONCE
	probe.size = Vector3(20, 12, 20)
	probe.origin_offset = Vector3(0, 0.8, 0)
	probe.cull_mask = 1 | 4
	probe.ambient_mode = ReflectionProbe.AMBIENT_ENVIRONMENT
	add_child(probe)
	cam = Camera3D.new()
	cam.cull_mask = 0xFFFFF & ~4
	cam.fov = 38.0
	add_child(cam)
	# Frame the bike in the right half of the screen (the menu sits on the left).
	cam.look_at_from_position(Vector3(0.9, 1.25, 5.0), Vector3(-1.05, 0.58, 0.0))
	_apply_menu_style()
	# Narrower than 16:9 (tablets): keep the horizontal framing so the bike stays clear of the panel.
	var fit_cam := func():
		var vs := get_viewport().get_visible_rect().size
		cam.keep_aspect = Camera3D.KEEP_WIDTH if vs.x / maxf(vs.y, 1.0) < 1.77 else Camera3D.KEEP_HEIGHT
		cam.fov = 38.0 if cam.keep_aspect == Camera3D.KEEP_HEIGHT else 62.0
	get_viewport().size_changed.connect(fit_cam)
	fit_cam.call()

func _exit_tree() -> void:
	# The menu switches 3D rendering off behind the key art; the viewport outlives this scene.
	get_viewport().disable_3d = false

func _process(delta: float) -> void:
	_t += delta
	turntable.rotation.y = _t * 0.25 - 0.9
	bike.roll(delta * 0.0)

# ------------------------------------------------------------------ UI
# Everything is laid out with anchors and containers inside a safe-area margin, so it fits any
# phone / tablet aspect ratio (nothing is placed at fixed pixel positions).

const RED := Color(0.9, 0.13, 0.16)
const PANEL := Color(0.06, 0.065, 0.085, 0.86)
const F_LOGO := preload("res://assets/fonts/InterDisplay-BlackItalic.otf")
const F_BTN := preload("res://assets/fonts/Inter-ExtraBoldItalic.otf")
const F_SUB := preload("res://assets/fonts/Inter-SemiBoldItalic.otf")
const F_UI := preload("res://assets/fonts/Inter-SemiBold.otf")
const F_BODY := preload("res://assets/fonts/Inter-Medium.otf")

var home: Control
var bg: TextureRect
var _shade: Control
var _title_top: Label
var _title_bottom: Label
var _title_tag: PanelContainer
var _underline: TextureRect
var _secondary: Array[Button] = []
var _mode_btn: Button
var _route_btn: Button
var _time_btn: Button
var _weather_btn: Button
var _tab_pages: Array[Control] = []
var mode_page: Control
var _mode_cards: Array[PanelContainer] = []
var _mode_best: Array[Label] = []
var _setup_vals := {}           # setup row name -> value Label
var _tab_btns: Array[Button] = []

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	ui = Control.new()
	ui.set_anchors_preset(Control.PRESET_FULL_RECT)
	var th := Theme.new()
	th.default_font = F_UI
	th.default_font_size = 22
	ui.theme = th
	layer.add_child(ui)
	# Key art background (the home page); the 3D showroom shows through in the garage.
	bg = TextureRect.new()
	bg.texture = load("res://assets/ui/menu_bg.jpg") if ResourceLoader.exists("res://assets/ui/menu_bg.jpg") else null
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(bg)
	_shade = Control.new()
	_shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	_shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(_shade)
	_shade.add_child(_gradient(Vector2(0, 0), Vector2(1, 0), Color(0, 0, 0, 0.78), Color(0, 0, 0, 0.0), Control.PRESET_LEFT_WIDE, 0.55))
	_shade.add_child(_gradient(Vector2(1, 0), Vector2(0, 0), Color(0, 0, 0, 0.6), Color(0, 0, 0, 0.0), Control.PRESET_RIGHT_WIDE, 0.45))
	_shade.add_child(_gradient(Vector2(0, 1), Vector2(0, 0), Color(0, 0, 0, 0.75), Color(0, 0, 0, 0.0), Control.PRESET_BOTTOM_WIDE, 0.3))
	_shade.add_child(_gradient(Vector2(0, 0), Vector2(0, 1), Color(0, 0, 0, 0.55), Color(0, 0, 0, 0.0), Control.PRESET_TOP_WIDE, 0.22))

	var safe := _safe_margin()
	ui.add_child(safe)
	home = Control.new()
	home.mouse_filter = Control.MOUSE_FILTER_IGNORE
	safe.add_child(home)

	# --- left: ink strokes behind the logo and the menu (brush-ink style) ---
	var strokes := TextureRect.new()
	strokes.texture = BrushUI.MENU_STROKES
	strokes.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	strokes.stretch_mode = TextureRect.STRETCH_SCALE
	strokes.mouse_filter = Control.MOUSE_FILTER_IGNORE
	strokes.set_anchors_preset(Control.PRESET_FULL_RECT)
	strokes.anchor_right = 0.75
	ui.add_child(strokes)
	ui.move_child(strokes, _shade.get_index() + 1)
	var half := BrushUI.tex(BrushUI.HALFTONE, Vector2.ZERO, Vector2(300, 300), 0.0, Color(1, 1, 1, 0.55))
	half.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	half.position = Vector2(0, -300)
	half.anchor_top = 1.0
	half.anchor_bottom = 1.0
	ui.add_child(half)
	ui.move_child(half, strokes.get_index() + 1)

	# --- top left: logo ---
	var logo := Control.new()
	logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	logo.position = Vector2(6, -6)
	logo.rotation_degrees = -7.0
	home.add_child(logo)
	var l1 := BrushUI.label("THROTTLE", 92, BrushUI.CREAM, null, 4, BrushUI.CREAM)
	logo.add_child(l1)
	var l2 := BrushUI.label("RUSH", 92, BrushUI.RED, null, 12, BrushUI.INK)
	l2.position = Vector2(170, 82)
	logo.add_child(l2)
	var tagbar := PanelContainer.new()
	tagbar.add_theme_stylebox_override("panel", BrushUI.stroke_box("ink", 26, 44, 4))
	tagbar.position = Vector2(4, 196)
	tagbar.add_child(BrushUI.label("HIGHWAY  ×  TRAFFIC  ×  300 KM/H", 17, BrushUI.CREAM, BrushUI.F_COMIC))
	logo.add_child(tagbar)
	_title_top = l1
	_title_bottom = l2
	_title_tag = tagbar
	_underline = BrushUI.tex(BrushUI.SLASH_RED, Vector2(3, 188), Vector2(420, 41))
	logo.add_child(_underline)

	# --- top right: cash + settings ---
	var top := HBoxContainer.new()
	top.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	top.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	top.add_theme_constant_override("separation", 6)
	top.alignment = BoxContainer.ALIGNMENT_END
	home.add_child(top)
	var pill := PanelContainer.new()
	pill.add_theme_stylebox_override("panel", BrushUI.stroke_box("ink", 30, 46, 6))
	var ph := HBoxContainer.new()
	ph.add_theme_constant_override("separation", 10)
	pill.add_child(ph)
	var coin := MenuIcon.new()
	coin.kind = "coin"
	coin.custom_minimum_size = Vector2(28, 28)
	ph.add_child(coin)
	cash_lbl = BrushUI.label("", 30, BrushUI.CREAM, BrushUI.F_COMIC)
	ph.add_child(cash_lbl)
	top.add_child(pill)
	var gpill := PanelContainer.new()
	gpill.add_theme_stylebox_override("panel", BrushUI.stroke_box("ink", 30, 46, 6))
	var gh := HBoxContainer.new()
	gh.add_theme_constant_override("separation", 10)
	gpill.add_child(gh)
	var gem := MenuIcon.new()
	gem.kind = "gem"
	gem.custom_minimum_size = Vector2(28, 28)
	gh.add_child(gem)
	gem_lbl = BrushUI.label("", 30, BrushUI.TEAL, BrushUI.F_COMIC)
	gh.add_child(gem_lbl)
	top.add_child(gpill)

	# --- left: menu column (big brush strokes) ---
	var col := VBoxContainer.new()
	col.anchor_top = 0.5
	col.anchor_bottom = 0.5
	col.offset_top = -40
	col.position.x = 0
	col.grow_vertical = Control.GROW_DIRECTION_BOTH
	col.add_theme_constant_override("separation", 4)
	col.rotation_degrees = -4.0
	home.add_child(col)
	var ride := BrushUI.button("»  RIDE", "red", 70, Vector2(500, 126))
	ride.pressed.connect(func(): _set_page("modes"))
	col.add_child(ride)
	var gar := BrushUI.button("GARAGE", "ink", 40, Vector2(380, 82))
	gar.pressed.connect(func(): _show_garage(true))
	col.add_child(gar)
	var setb := BrushUI.button("SETTINGS", "ink", 40, Vector2(380, 82))
	setb.pressed.connect(func(): _show_settings(true))
	col.add_child(setb)
	_add_btn_icon(gar, "bike")
	_add_btn_icon(setb, "gear")
	_secondary.assign([gar, setb])
	for bb in [gar, setb]:
		bb.add_theme_stylebox_override("normal", BrushUI.stroke_box("ink", 92, 60, 8))
		bb.add_theme_stylebox_override("hover", BrushUI.stroke_box("ink", 92, 60, 8, Color(1.6, 1.4, 1.4)))
		bb.add_theme_stylebox_override("pressed", BrushUI.stroke_box("ink", 98, 54, 8, Color(2.0, 1.6, 1.6)))

	# --- bottom: best results + credit ---
	var bottom := HBoxContainer.new()
	bottom.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bottom.grow_vertical = Control.GROW_DIRECTION_BEGIN
	bottom.add_theme_constant_override("separation", 14)
	home.add_child(bottom)
	var trophy := MenuIcon.new()
	trophy.kind = "trophy"
	trophy.custom_minimum_size = Vector2(26, 26)
	bottom.add_child(trophy)
	best_lbl = BrushUI.label("", 24, BrushUI.CREAM, BrushUI.F_COMIC)
	bottom.add_child(best_lbl)
	var fill := Control.new()
	fill.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(fill)
	var credit := _text("Sport bike model by Hari (Sketchfab)  ·  City: \"Cyberpunk City\" and \"city\" by golukumar (Sketchfab, CC-BY 4.0)  ·  Full credits: Settings > About", F_BODY, 12, Color(1, 1, 1, 0.35))
	credit.add_theme_constant_override("outline_size", 0)
	bottom.add_child(credit)

	_build_settings(safe)
	_build_garage(safe)
	_build_modes(safe)
	bike.set_paint(Game.bike_color)
	_select_mode(Game.mode)
	_select_time(Game.time_of_day)
	cash_lbl.text = _money(Game.cash)
	gem_lbl.text = str(Game.gems)
	_set_page("home")

## Full-rect margin container inset by the device safe area (notches, rounded corners).
func _safe_margin() -> MarginContainer:
	var m := MarginContainer.new()
	m.set_anchors_preset(Control.PRESET_FULL_RECT)
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var apply := func():
		var l := 40.0
		var r := 40.0
		var t := 26.0
		var b := 22.0
		var win := DisplayServer.window_get_size()
		var sa := DisplayServer.get_display_safe_area()
		if win.x > 0 and sa.size.x > 0 and ui.size.x > 0:
			var k := ui.size.x / float(win.x)
			l = maxf(l, sa.position.x * k + 12.0)
			r = maxf(r, (win.x - sa.end.x) * k + 12.0)
			t = maxf(t, sa.position.y * k + 8.0)
			b = maxf(b, (win.y - sa.end.y) * k + 8.0)
		m.add_theme_constant_override("margin_left", int(l))
		m.add_theme_constant_override("margin_right", int(r))
		m.add_theme_constant_override("margin_top", int(t))
		m.add_theme_constant_override("margin_bottom", int(b))
	ui.resized.connect(apply)
	apply.call_deferred()
	return m

func _gradient(from: Vector2, to: Vector2, c0: Color, c1: Color, preset: int, frac: float) -> TextureRect:
	var tr := TextureRect.new()
	var g := Gradient.new()
	g.set_color(0, c0)
	g.set_color(1, c1)
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.fill_from = from
	gt.fill_to = to
	gt.width = 64
	gt.height = 64
	tr.texture = gt
	tr.set_anchors_preset(preset)
	match preset:
		Control.PRESET_LEFT_WIDE:
			tr.anchor_right = frac
		Control.PRESET_RIGHT_WIDE:
			tr.anchor_left = 1.0 - frac
		Control.PRESET_BOTTOM_WIDE:
			tr.anchor_top = 1.0 - frac
		Control.PRESET_TOP_WIDE:
			tr.anchor_bottom = frac
	tr.offset_left = 0
	tr.offset_right = 0
	tr.offset_top = 0
	tr.offset_bottom = 0
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_SCALE
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return tr

## Slanted menu button with an icon on the left; `primary` = the big red RIDE button.
func _menu_button(t: String, icon: String, primary: bool) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(420, 92 if primary else 62)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.text = t
	b.add_theme_font_override("font", F_BTN)
	b.add_theme_font_size_override("font_size", 38 if primary else 22)
	for st in ["normal", "hover", "pressed"]:
		var sb := StyleBoxFlat.new()
		if primary:
			sb.bg_color = RED.lightened(0.08 if st == "hover" else (0.18 if st == "pressed" else 0.0))
			sb.border_color = Color(1, 0.45, 0.45, 0.9)
			sb.border_width_top = 2
			sb.border_width_bottom = 2
			sb.shadow_color = Color(1, 0.1, 0.12, 0.45)
			sb.shadow_size = 16
		else:
			sb.bg_color = Color(0.08, 0.085, 0.11, 0.78).lightened(0.08 if st == "hover" else (0.16 if st == "pressed" else 0.0))
			sb.border_color = Color(1, 1, 1, 0.16)
			sb.set_border_width_all(1)
			sb.border_width_left = 4
		sb.skew = Vector2(0.22, 0)
		sb.set_corner_radius_all(4)
		sb.content_margin_left = 92 if primary else 78
		sb.content_margin_right = 28
		b.add_theme_stylebox_override(st, sb)
	for c in ["font_color", "font_hover_color", "font_pressed_color"]:
		b.add_theme_color_override(c, Color.WHITE)
	var ic := MenuIcon.new()
	ic.kind = icon
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ic.set_anchors_preset(Control.PRESET_CENTER_LEFT)
	var isz := 40.0 if primary else 32.0
	ic.custom_minimum_size = Vector2(isz, isz)
	ic.size = Vector2(isz, isz)
	ic.position = Vector2(30 if primary else 26, -isz * 0.5)
	b.add_child(ic)
	if primary:
		var chev := MenuIcon.new()
		chev.kind = "chevrons"
		chev.mouse_filter = Control.MOUSE_FILTER_IGNORE
		chev.set_anchors_preset(Control.PRESET_CENTER_RIGHT)
		chev.size = Vector2(34, 30)
		chev.position = Vector2(-62, -15)
		b.add_child(chev)
	return b

func _icon_button(icon: String, sz: float) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(sz, sz)
	for st in ["normal", "hover", "pressed"]:
		b.add_theme_stylebox_override(st, _box(Color(0, 0, 0, 0.45 if st == "normal" else 0.65), int(sz * 0.5), Color(1, 1, 1, 0.14), 1, 0, 0))
	var ic := MenuIcon.new()
	ic.kind = icon
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ic.set_anchors_preset(Control.PRESET_FULL_RECT)
	ic.offset_left = sz * 0.2
	ic.offset_top = sz * 0.2
	ic.offset_right = -sz * 0.2
	ic.offset_bottom = -sz * 0.2
	b.add_child(ic)
	return b

func _box(c: Color, radius: int, border: Color, bw: int, mh: int, mv: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = c
	sb.set_corner_radius_all(radius)
	sb.border_color = border
	sb.set_border_width_all(bw)
	sb.content_margin_left = mh
	sb.content_margin_right = mh
	sb.content_margin_top = mv
	sb.content_margin_bottom = mv
	return sb

func _text(t: String, f: Font, sz: int, col: Color) -> Label:
	var l := Label.new()
	l.text = t
	l.add_theme_font_override("font", f)
	l.add_theme_font_size_override("font_size", sz)
	l.add_theme_color_override("font_color", col)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.5))
	l.add_theme_constant_override("outline_size", 3)
	return l

func _money(v: int) -> String:
	var s := str(v)
	var out := ""
	while s.length() > 3:
		out = "," + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	return s + out

func _update_ride_setup() -> void:
	if mode_page:
		_refresh_modes()
	if _mode_btn == null:
		return
	_route_btn.text = "ROUTE   " + String(Game.ROUTE_NAMES[Game.route]).to_upper()
	_mode_btn.text = "MODE   " + String(Game.MODE_NAMES[Game.mode]).to_upper()
	_time_btn.text = "TIME   " + String(Game.TIME_NAMES[Game.time_of_day]).to_upper()
	(_time_btn.get_child(0) as MenuIcon).kind = "moon" if Game.time_of_day == Game.TimeOfDay.NIGHT else "sun"
	_weather_btn.text = "WEATHER   " + (("SNOW" if Game.route == Game.Route.SNOW else "RAIN") if Game.rain else "CLEAR")
	(_weather_btn.get_child(0) as MenuIcon).kind = "rain" if Game.rain else "cloud"
	for b in [_time_btn, _weather_btn]:
		(b.get_child(0) as MenuIcon).queue_redraw()

# ------------------------------------------------------------------ settings

func _build_settings(parent: Control) -> void:
	settings_panel = PanelContainer.new()
	settings_panel.add_theme_stylebox_override("panel", _box(Color(0.045, 0.05, 0.065, 0.97), 18, Color(1, 1, 1, 0.08), 1, 30, 22))
	settings_panel.visible = false
	parent.add_child(settings_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	settings_panel.add_child(v)
	# Header: title, tabs, done.
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 18)
	v.add_child(head)
	head.add_child(_text("SETTINGS", F_LOGO, 34, Color.WHITE))
	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 6)
	tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tabs.alignment = BoxContainer.ALIGNMENT_CENTER
	head.add_child(tabs)
	var done := _flat_button("DONE", RED, 20)
	done.custom_minimum_size = Vector2(130, 48)
	done.pressed.connect(func(): _show_settings(false))
	head.add_child(done)
	var line := ColorRect.new()
	line.color = Color(1, 1, 1, 0.08)
	line.custom_minimum_size = Vector2(0, 1)
	v.add_child(line)
	# Pages (each scrolls, so nothing can run off the screen).
	var pages := {
		"CONTROLS": [
			["cycle", "Steering", ["Tilt", "Touch buttons"], func(): return Game.steering, func(i): Game.steering = i],
			["slider", "Tilt sensitivity", 0.5, 2.0, func(): return Game.tilt_sensitivity, func(x): Game.tilt_sensitivity = x],
			["slider", "Button sensitivity", 0.3, 2.0, func(): return Game.button_sensitivity, func(x): Game.button_sensitivity = x],
			["cycle", "Gearbox", ["Automatic", "Manual"], func(): return 1 if Game.manual_gears else 0, func(i): Game.manual_gears = i == 1],
			["cycle", "Steering assist", ["Off (pro lean)", "On"], func(): return 1 if Game.assist else 0, func(i): Game.assist = i == 1],
		],
		"CAMERA": [
			["cycle", "Camera", ["Cockpit", "Chase"], func(): return 1 if Game.view == Game.View.CHASE else 0, func(i): Game.view = Game.View.CHASE if i == 1 else Game.View.FIRST_PERSON],
			["slider", "Field of view", 45.0, 85.0, func(): return Game.cam_fov, func(x): Game.cam_fov = x],
			["slider", "Cockpit height", -0.12, 0.15, func(): return Game.cam_height, func(x): Game.cam_height = x],
			["slider", "Cockpit forward", -0.15, 0.15, func(): return Game.cam_forward, func(x): Game.cam_forward = x],
			["slider", "Look down", -22.0, -2.0, func(): return Game.cam_pitch, func(x): Game.cam_pitch = x],
			["slider", "Chase height", -0.3, 0.8, func(): return Game.chase_height, func(x): Game.chase_height = x],
			["slider", "Chase forward", -1.5, 1.0, func(): return Game.chase_forward, func(x): Game.chase_forward = x],
			["cycle", "Helmet view", ["Off", "On"], func(): return 1 if Game.helmet_view else 0, func(i): Game.helmet_view = i == 1],
			["slider", "Camera effects", 0.0, 1.0, func(): return Game.camera_effects, func(x): Game.camera_effects = x],
		],
		"GAMEPLAY": [
			["cycle", "Handling", ["Assisted", "Advanced", "Simulation"], func(): return Game.handling, func(i): Game.handling = i],
			["cycle", "Debug telemetry", ["Off", "On"], func(): return 1 if Game.debug_overlay else 0, func(i): Game.debug_overlay = i == 1],
		],
		"GRAPHICS": [
			["button", "Find the best settings for this phone (2 min test ride)", "RUN BENCHMARK", func(): _show_settings(false); Benchmark.start()],
			["cycle", "Art style", Game.ART_STYLE_NAMES, func(): return Game.art_style, func(i): Game.art_style = i; _apply_menu_style()],
			["cycle", "Graphics preset", Game.PRESET_NAMES, func(): return Game.preset,
				func(i): Game.apply_preset(i if i != Game.Preset.CUSTOM else (0 if Game.preset == Game.Preset.ULTRA else Game.Preset.ULTRA))],
			["cycle", "Auto graphics (keeps 45+ fps)", ["Off", "On"], func(): return 1 if Game.auto_quality else 0, func(i): Game.auto_quality = i == 1],
			["cycle", "Frame rate", ["30 (battery)", "60", "90", "120"], func(): return maxi([30, 60, 90, 120].find(Game.frame_rate), 0), func(i): Game.frame_rate = [30, 60, 90, 120][i]; Engine.max_fps = Game.frame_rate],
			["cycle", "3D resolution", RES_NAMES, func(): return _res_index(), func(i): Game.set_graphics("render_scale", RES_STEPS[i])],
			["cycle", "Dynamic resolution", ["Off", "On"], func(): return 1 if Game.dynamic_resolution else 0, func(i): Game.dynamic_resolution = i == 1],
			["cycle", "Shadows", ["Off", "Medium", "High", "Ultra"], func(): return Game.shadow_quality, func(i): Game.set_graphics("shadow_quality", i)],
			["cycle", "Wet road reflections", ["Off", "Low", "High", "Ultra"], func(): return Game.road_reflections, func(i): Game.set_graphics("road_reflections", i)],
			["cycle", "Mirrors", ["Static", "30 Hz", "Every frame"], func(): return Game.mirror_quality, func(i): Game.set_graphics("mirror_quality", i)],
			["cycle", "Bike reflections", ["Sky only", "Smooth", "Every frame"], func(): return Game.bike_reflections, func(i): Game.set_graphics("bike_reflections", i)],
			["cycle", "Anti-aliasing", ["Off", "MSAA 2x", "MSAA 4x"], func(): return Game.antialiasing, func(i): Game.set_graphics("antialiasing", i)],
			["cycle", "Scenery detail", ["Low", "Medium", "High"], func(): return Game.scenery_detail, func(i): Game.set_graphics("scenery_detail", i)],
			["cycle", "Effects (rain, smoke, snow)", ["Low", "Medium", "High"], func(): return Game.effects_quality, func(i): Game.set_graphics("effects_quality", i)],
			["cycle", "Bloom", ["Off", "On"], func(): return 1 if Game.bloom else 0, func(i): Game.set_graphics("bloom", i == 1)],
			["cycle", "Motion blur", ["Off", "On"], func(): return 1 if Game.motion_blur else 0, func(i): Game.motion_blur = i == 1],
			["cycle", "Distance blur", ["Off", "On"], func(): return 1 if Game.distance_blur else 0, func(i): Game.distance_blur = i == 1],
			["cycle", "Performance overlay", ["Off", "On"], func(): return 1 if Game.perf_overlay else 0, func(i): Game.perf_overlay = i == 1],
		],
		"SOUND": [
			["slider", "Volume", 0.0, 1.0, func(): return Game.sfx_volume, func(x): Game.sfx_volume = x],
			["cycle", "Vibration", ["Off", "On"], func(): return 1 if Game.vibration else 0, func(i): Game.vibration = i == 1],
		],
		"ABOUT": [
			["about"],
		],
	}
	var body := Control.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(body)
	var k := 0
	for title in pages:
		var tb := _tab_button(title)
		var idx := k
		tb.pressed.connect(func(): _select_tab(idx))
		tabs.add_child(tb)
		_tab_btns.append(tb)
		var sc := ScrollContainer.new()
		sc.set_anchors_preset(Control.PRESET_FULL_RECT)
		sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		body.add_child(sc)
		var list := VBoxContainer.new()
		list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		list.add_theme_constant_override("separation", 6)
		sc.add_child(list)
		for row in pages[title]:
			if row[0] == "cycle":
				list.add_child(_cycle_row(row[1], row[2], row[3], row[4]))
			elif row[0] == "about":
				list.add_child(_about_view(sc))
			elif row[0] == "button":
				var br := _row_shell(row[1])
				var b := _flat_button(row[2], RED, 19)
				b.custom_minimum_size = Vector2(330, 50)
				b.pressed.connect(row[3])
				br.add_child(b)
				list.add_child(br)
			else:
				list.add_child(_slider_row(row[1], row[2], row[3], row[4], row[5]))
		_tab_pages.append(sc)
		k += 1
	_select_tab(0)

## Credits and licences: the asset credits, then the engine's MIT licence and the licences of
## the third-party code built into it (all required to be shown in the app). Filled in lazily,
## the first time the page is opened.
func _about_view(page: Control) -> Control:
	var rt := RichTextLabel.new()
	rt.bbcode_enabled = true
	rt.fit_content = true
	rt.scroll_active = false
	rt.selection_enabled = false
	rt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rt.add_theme_font_size_override("normal_font_size", 17)
	rt.add_theme_font_size_override("bold_font_size", 21)
	rt.add_theme_color_override("default_color", Color(1, 1, 1, 0.8))
	page.visibility_changed.connect(func():
		if page.visible and rt.text == "":
			rt.text = _about_text())
	return rt

func _about_text() -> String:
	var t := "[b]THROTTLE RUSH[/b]  v%s\n\n" % ProjectSettings.get_setting("application/config/version", "")
	t += "All vehicles in this game are fictional. Any resemblance to real products is coincidental.\n\n"
	t += "[b]Credits[/b]\n"
	var f := FileAccess.open("res://CREDITS.txt", FileAccess.READ)
	if f:
		t += f.get_as_text().replace("[", "[lb]") + "\n"
	var fl := FileAccess.open("res://assets/fonts/LICENSE-Inter.txt", FileAccess.READ)
	if fl:
		t += "[b]Font license (Inter)[/b]\n" + fl.get_as_text().replace("[", "[lb]") + "\n"
	for lf in [["Bangers", "res://assets/fonts/OFL-Bangers.txt"], ["Permanent Marker", "res://assets/fonts/LICENSE-PermanentMarker.txt"]]:
		var fx := FileAccess.open(lf[1], FileAccess.READ)
		if fx:
			t += "[b]Font license (%s)[/b]\n" % lf[0] + fx.get_as_text().replace("[", "[lb]") + "\n"
	t += "[b]Engine[/b]\nThis game uses the Godot Engine (godotengine.org), available under the following license:\n\n"
	t += Engine.get_license_text().replace("[", "[lb]") + "\n"
	t += "[b]Third-party components in the engine[/b]\n"
	var lic := Engine.get_license_info()
	var used := {}
	for comp in Engine.get_copyright_info():
		var lines := ""
		for part in comp["parts"]:
			for c in part["copyright"]:
				lines += "  (c) " + String(c) + "\n"
			used[part["license"]] = true
		t += "%s\n%s" % [comp["name"], lines.replace("[", "[lb]")]
	t += "\n[b]License texts[/b]\n"
	for k in used:
		if lic.has(k):
			t += "\n[b]%s[/b]\n%s\n" % [k, String(lic[k]).replace("[", "[lb]")]
	return t

## Suit swatch: the colourway as a diagonal two-tone tile inside a rounded border (white when
## selected).
func b_style_border(b: Button, st: String, tex_box: StyleBoxTexture, on: bool) -> void:
	var frame := StyleBoxFlat.new()
	frame.draw_center = false
	frame.set_corner_radius_all(12)
	frame.border_color = Color.WHITE if on else Color(1, 1, 1, 0.15)
	frame.set_border_width_all(4 if on else 2)
	b.add_theme_stylebox_override(st, tex_box)
	if b.get_child_count() == 0:
		var p := Panel.new()
		p.set_anchors_preset(Control.PRESET_FULL_RECT)
		p.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(p)
	(b.get_child(0) as Panel).add_theme_stylebox_override("panel", frame)

func _select_tab(i: int) -> void:
	for k in _tab_pages.size():
		_tab_pages[k].visible = k == i
		var on := k == i
		for st in ["normal", "hover", "pressed"]:
			var sb := _box(Color(1, 1, 1, 0.1) if on else Color(0, 0, 0, 0), 8, RED if on else Color(0, 0, 0, 0), 0, 16, 8)
			sb.border_width_bottom = 3 if on else 0
			_tab_btns[k].add_theme_stylebox_override(st, sb)
		_tab_btns[k].add_theme_color_override("font_color", Color.WHITE if on else Color(1, 1, 1, 0.55))
		_tab_btns[k].add_theme_color_override("font_hover_color", Color.WHITE)

func _tab_button(t: String) -> Button:
	var b := Button.new()
	b.text = t
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_override("font", F_BTN)
	b.add_theme_font_size_override("font_size", 16)
	return b

func _row_shell(title: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	row.custom_minimum_size = Vector2(0, 58)
	var l := _text(title, F_UI, 21, Color(0.9, 0.92, 0.97))
	l.add_theme_constant_override("outline_size", 0)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(l)
	return row

const RES_STEPS := [1.0, 0.9, 0.8, 0.7, 0.6]
const RES_NAMES := ["100% (native)", "90%", "80%", "70%", "60%"]

func _res_index() -> int:
	var best := 0
	for i in RES_STEPS.size():
		if absf(RES_STEPS[i] - Game.render_scale) < absf(RES_STEPS[best] - Game.render_scale):
			best = i
	return best

## Every cycle row re-reads its value after any change (a preset changes many rows at once).
var _row_refresh: Array[Callable] = []

func _cycle_row(title: String, options: Array, getter: Callable, setter: Callable) -> Control:
	var row := _row_shell(title)
	var box := HBoxContainer.new()
	box.custom_minimum_size = Vector2(330, 50)
	box.add_theme_constant_override("separation", 0)
	row.add_child(box)
	var prev := _flat_button("‹", Color(1, 1, 1, 0.08), 26)
	prev.custom_minimum_size = Vector2(54, 50)
	var val := _text(options[getter.call()], F_BTN, 19, Color.WHITE)
	val.add_theme_constant_override("outline_size", 0)
	val.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	val.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	val.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var nxt := _flat_button("›", Color(1, 1, 1, 0.08), 26)
	nxt.custom_minimum_size = Vector2(54, 50)
	var step := func(d: int):
		var i: int = posmod(int(getter.call()) + d, options.size())
		setter.call(i)
		for r in _row_refresh:
			r.call()
		Game.save()
	_row_refresh.append(func(): if is_instance_valid(val): val.text = options[clampi(int(getter.call()), 0, options.size() - 1)])
	prev.pressed.connect(func(): step.call(-1))
	nxt.pressed.connect(func(): step.call(1))
	box.add_child(prev)
	box.add_child(val)
	box.add_child(nxt)
	return row

func _slider_row(title: String, lo: float, hi: float, getter: Callable, setter: Callable) -> Control:
	var row := _row_shell(title)
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = (hi - lo) / 100.0
	s.value = getter.call()
	s.custom_minimum_size = Vector2(330, 50)
	var track := StyleBoxFlat.new()
	track.bg_color = Color(1, 1, 1, 0.14)
	track.set_corner_radius_all(3)
	track.content_margin_top = 3
	track.content_margin_bottom = 3
	var fill := track.duplicate() as StyleBoxFlat
	fill.bg_color = RED
	s.add_theme_stylebox_override("slider", track)
	s.add_theme_stylebox_override("grabber_area", fill)
	s.add_theme_stylebox_override("grabber_area_highlight", fill)
	var knob := GradientTexture2D.new()
	var kg := Gradient.new()
	kg.set_color(0, Color.WHITE)
	kg.add_point(0.62, Color.WHITE)
	kg.set_color(kg.get_point_count() - 1, Color(1, 1, 1, 0))
	knob.gradient = kg
	knob.fill = GradientTexture2D.FILL_RADIAL
	knob.fill_from = Vector2(0.5, 0.5)
	knob.fill_to = Vector2(1.0, 0.5)
	knob.width = 30
	knob.height = 30
	s.add_theme_icon_override("grabber", knob)
	s.add_theme_icon_override("grabber_highlight", knob)
	var cb := func(x: float):
		setter.call(x)
		Game.save()
	s.value_changed.connect(cb)
	row.add_child(s)
	return row

func _flat_button(t: String, bg_c: Color, fs: int) -> Button:
	var b := Button.new()
	b.text = t
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_override("font", F_BTN)
	b.add_theme_font_size_override("font_size", fs)
	for st in ["normal", "hover", "pressed"]:
		var sb := _box(bg_c.lightened(0.1 if st == "hover" else (0.2 if st == "pressed" else 0.0)), 8, Color(0, 0, 0, 0), 0, 14, 4)
		b.add_theme_stylebox_override(st, sb)
	for c in ["font_color", "font_hover_color", "font_pressed_color"]:
		b.add_theme_color_override(c, Color.WHITE)
	return b

# ------------------------------------------------------------------ garage

func _build_garage(parent: Control) -> void:
	garage_panel = PanelContainer.new()
	garage_panel.add_theme_stylebox_override("panel", _box(Color(0.045, 0.05, 0.065, 0.9), 18, Color(1, 1, 1, 0.08), 1, 28, 20))
	garage_panel.visible = false
	garage_panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	parent.add_child(garage_panel)
	# Left half of the screen (the bike is framed on the right).
	var fit := func():
		garage_panel.custom_minimum_size.x = clampf(ui.size.x * 0.5, 520.0, 720.0)
	ui.resized.connect(fit)
	fit.call_deferred()
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	garage_panel.add_child(sc)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 12)
	sc.add_child(v)
	var head := HBoxContainer.new()
	v.add_child(head)
	var gt := _text("GARAGE", F_LOGO, 34, Color.WHITE)
	gt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(gt)
	var back := _flat_button("DONE", RED, 20)
	back.custom_minimum_size = Vector2(130, 48)
	back.pressed.connect(func(): _show_garage(false))
	head.add_child(back)
	# --- bike selector ---
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	v.add_child(row)
	var prev := _flat_button("‹", Color(1, 1, 1, 0.08), 30)
	prev.custom_minimum_size = Vector2(54, 64)
	prev.pressed.connect(func(): _browse_bike(-1))
	row.add_child(prev)
	var nb := VBoxContainer.new()
	nb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nb.add_theme_constant_override("separation", 0)
	_bike_name = _text("", F_BTN, 26, Color.WHITE)
	_bike_name.clip_text = true
	_bike_blurb = _text("", F_BODY, 14, Color(1, 1, 1, 0.6))
	_bike_blurb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	nb.add_child(_bike_name)
	nb.add_child(_bike_blurb)
	row.add_child(nb)
	var nxt := _flat_button("›", Color(1, 1, 1, 0.08), 30)
	nxt.custom_minimum_size = Vector2(54, 64)
	nxt.pressed.connect(func(): _browse_bike(1))
	row.add_child(nxt)
	_bike_btn = _flat_button("", RED, 18)
	_bike_btn.custom_minimum_size = Vector2(130, 64)
	_bike_btn.pressed.connect(_bike_action)
	v.add_child(_bike_btn)
	_bike_stats = _text("", F_SUB, 15, Color(0.85, 0.88, 0.95))
	v.add_child(_bike_stats)
	v.add_child(_text("PAINT", F_BTN, 15, Color(1, 1, 1, 0.55)))
	var paints := HFlowContainer.new()
	paints.add_theme_constant_override("h_separation", 8)
	paints.add_theme_constant_override("v_separation", 8)
	v.add_child(paints)
	for i in BikeVisual.PAINTS.size():
		var b := Button.new()
		b.custom_minimum_size = Vector2(58, 48)
		b.focus_mode = Control.FOCUS_NONE
		b.tooltip_text = BikeVisual.PAINTS[i][0]
		var pick := func():
			Game.bike_color = i
			Game.save()
			bike.set_paint(i)
			_refresh_garage()
		b.pressed.connect(pick)
		paints.add_child(b)
		_paint_btns.append(b)
	v.add_child(_text("RIDER SUIT", F_BTN, 15, Color(1, 1, 1, 0.55)))
	var suits := HFlowContainer.new()
	suits.add_theme_constant_override("h_separation", 8)
	suits.add_theme_constant_override("v_separation", 8)
	v.add_child(suits)
	for i in Game.SUIT_COLORS.size():
		var b := Button.new()
		b.custom_minimum_size = Vector2(58, 48)
		b.focus_mode = Control.FOCUS_NONE
		b.tooltip_text = Game.SUIT_COLORS[i][0]
		b.pressed.connect(func():
			Game.suit_color = i
			Game.save()
			_refresh_garage())
		suits.add_child(b)
		_suit_btns.append(b)
	v.add_child(_text("UPGRADES", F_BTN, 15, Color(1, 1, 1, 0.55)))
	for kind in ["engine", "brakes", "handling"]:
		var info: Array = Game.UPGRADE_INFO[kind]
		var r := HBoxContainer.new()
		r.add_theme_constant_override("separation", 12)
		v.add_child(r)
		var name_box := VBoxContainer.new()
		name_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_box.add_theme_constant_override("separation", -2)
		name_box.add_child(_text(info[0], F_BTN, 21, Color.WHITE))
		var sub := _text(info[1], F_BODY, 13, Color(1, 1, 1, 0.55))
		name_box.add_child(sub)
		r.add_child(name_box)
		var pips := _text("", F_UI, 20, RED)
		pips.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		r.add_child(pips)
		var buy := _flat_button("", RED, 18)
		buy.custom_minimum_size = Vector2(120, 50)
		var do_buy := func():
			Game.buy_upgrade(kind)
			_refresh_garage()
		buy.pressed.connect(do_buy)
		r.add_child(buy)
		_upgrade_rows[kind] = [pips, buy]
	_refresh_garage()

func _set_page(p: String) -> void:
	home.visible = p == "home"
	if mode_page:
		mode_page.visible = p == "modes"
		if p == "modes":
			_refresh_modes()
	settings_panel.visible = p == "settings"
	garage_panel.visible = p == "garage"
	# The key art covers the 3D showroom except in the garage (no 3D rendering behind it).
	bg.visible = p != "garage" and bg.texture != null
	get_viewport().disable_3d = bg.visible
	(_shade.get_child(1) as CanvasItem).visible = p != "garage"

func _spawn_bike(i: int) -> void:
	if bike:
		bike.queue_free()
	bike = BikeVisual.new()
	bike.def = BikeDefs.get_def(i)
	bike.position.y = 0.06
	_turntable.add_child(bike)
	bike.set_paint(Game.bike_color)

func _browse_bike(step: int) -> void:
	_browse = posmod(_browse + step, BikeDefs.count())
	if _browse in Game.owned_bikes:
		Game.bike = _browse
		Game.save()
	_spawn_bike(_browse)
	_refresh_garage()

func _bike_action() -> void:
	if _browse in Game.owned_bikes:
		return
	var price: int = BikeDefs.get_def(_browse)["price"]
	if Game.cash < price:
		return
	Game.cash -= price
	Game.owned_bikes.append(_browse)
	Game.bike = _browse
	Game.save()
	_refresh_garage()

func _refresh_garage() -> void:
	cash_lbl.text = _money(Game.cash)
	var d := BikeDefs.get_def(_browse)
	_bike_name.text = d["name"]
	_bike_blurb.text = d["blurb"]
	var gt: Array = d["gear_top"]
	_bike_stats.text = "%d hp   ·   %d km/h   ·   %d kg   ·   handling %d%%" % [int(d["power"] / 745.7 * 1.12), int(gt[-1] * 3.6), int(d["mass"]) - 80, int(d["handling"] * 100.0)]
	var owned: bool = _browse in Game.owned_bikes
	if owned:
		_bike_btn.text = "RIDING" if Game.bike == _browse else "OWNED"
		_bike_btn.disabled = true
	else:
		_bike_btn.text = "BUY  $%s" % _money(int(d["price"]))
		_bike_btn.disabled = Game.cash < int(d["price"])
	_bike_btn.modulate.a = 0.6 if _bike_btn.disabled and not owned else 1.0
	for i in _paint_btns.size():
		var b := _paint_btns[i]
		var col: Color = BikeVisual.PAINTS[i][4] if i > 0 else BikeVisual.factory_swatch(d)
		for st in ["normal", "hover", "pressed"]:
			var sb := StyleBoxFlat.new()
			sb.bg_color = col if st != "hover" else col.lightened(0.1)
			sb.set_corner_radius_all(12)
			sb.border_color = Color.WHITE if i == Game.bike_color else Color(1, 1, 1, 0.15)
			sb.set_border_width_all(4 if i == Game.bike_color else 2)
			b.add_theme_stylebox_override(st, sb)
	for i in _suit_btns.size():
		var sc: Array = Game.SUIT_COLORS[i]
		for st in ["normal", "hover", "pressed"]:
			var sb := StyleBoxTexture.new()
			var g := Gradient.new()
			g.set_color(0, sc[1])
			g.set_color(1, sc[2])
			g.set_offset(0, 0.62)
			g.set_offset(1, 0.63)
			var swt := GradientTexture2D.new()
			swt.gradient = g
			swt.width = 58
			swt.height = 48
			swt.fill_from = Vector2(0, 0)
			swt.fill_to = Vector2(1, 1)
			sb.texture = swt
			b_style_border(_suit_btns[i], st, sb, i == Game.suit_color)
	for kind in _upgrade_rows:
		var lvl := Game.upgrade_level(kind)
		var pips: Label = _upgrade_rows[kind][0]
		var buy: Button = _upgrade_rows[kind][1]
		var t := ""
		for k in Game.UPGRADE_MAX:
			t += "▰" if k < lvl else "▱"
		pips.text = t
		if lvl >= Game.UPGRADE_MAX:
			buy.text = "MAX"
			buy.disabled = true
		else:
			var cost := Game.upgrade_cost(kind)
			buy.text = "$%d" % cost
			buy.disabled = Game.cash < cost
		buy.modulate.a = 0.45 if buy.disabled else 1.0

func _show_garage(on: bool) -> void:
	_set_page("garage" if on else "home")
	if on:
		_refresh_garage()
	elif _browse != Game.bike:
		# Left the garage looking at a bike that isn't owned: back to the one being ridden.
		_browse = Game.bike
		_spawn_bike(Game.bike)

func _show_settings(on: bool) -> void:
	_set_page("settings" if on else "home")

## Benchmark intro (auto-starts) or result message.
func _bench_popup(msg: String, intro: bool) -> void:
	var layer := CanvasLayer.new()
	layer.layer = 60
	add_child(layer)
	var shade := ColorRect.new()
	shade.color = Color(0, 0, 0, 0.7)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(shade)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(center)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _box(Color(0.045, 0.05, 0.065, 0.96), 18, Color(1, 1, 1, 0.1), 1, 36, 28))
	center.add_child(panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 18)
	panel.add_child(v)
	v.add_child(_text("GRAPHICS SET UP" if not intro else "OPTIMISING FOR YOUR PHONE", F_BTN, 30, Color.WHITE))
	var body := _text(msg, F_UI, 21, Color(0.9, 0.92, 0.97))
	body.add_theme_constant_override("outline_size", 0)
	v.add_child(body)
	var btn := _flat_button("OK" if not intro else "START NOW", RED, 22)
	btn.custom_minimum_size = Vector2(220, 56)
	btn.size_flags_horizontal = Control.SIZE_SHRINK_END
	v.add_child(btn)
	if intro:
		var started := [false]
		var go := func():
			if started[0]:
				return
			started[0] = true
			layer.queue_free()
			Benchmark.start()
		btn.pressed.connect(go)
		# Starts by itself after a few seconds.
		var left := [5]
		btn.text = "START NOW (%d)" % left[0]
		var tm := Timer.new()
		tm.wait_time = 1.0
		layer.add_child(tm)
		tm.timeout.connect(func():
			left[0] -= 1
			if left[0] <= 0:
				go.call()
			elif is_instance_valid(btn):
				btn.text = "START NOW (%d)" % left[0])
		tm.start()
		if Game.has_flag("introshot"):
			tm.stop()
			await get_tree().create_timer(1.5).timeout
			await Game.save_shot(String(Game.flag("introshot")))
			get_tree().quit()
	else:
		btn.pressed.connect(func(): layer.queue_free())

func _select_mode(i: int) -> void:
	Game.mode = i
	Game.save()
	_update_ride_setup()
	_update_best()

func _select_time(i: int) -> void:
	Game.time_of_day = i
	Game.save()
	_update_ride_setup()

func _update_best() -> void:
	if best_lbl:
		best_lbl.text = "BEST  %s   ·   %.1f KM" % [_money(Game.best_score(Game.mode)), Game.best_distance / 1000.0]

func _start() -> void:
	Game.save()
	Game.run_seed = randi() % 100000
	get_tree().change_scene_to_file("res://scenes/game.tscn")

func _spacer(h: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(0, h)
	return c

func _style_title(manga: bool) -> void:
	_title_top.text = "NO" if manga else "THROTTLE"
	_title_bottom.text = "LIMIT" if manga else "RUSH"
	_title_bottom.position = Vector2(53, 74) if manga else Vector2(170, 82)
	_title_bottom.add_theme_font_size_override("font_size", 109 if manga else 92)
	_title_bottom.add_theme_color_override("font_color", BrushUI.CREAM if manga else BrushUI.RED)
	_title_tag.visible = not manga
	_underline.visible = manga
	for b in _secondary:
		var kind := "cream" if manga else "ink"
		var color := BrushUI.INK if manga else BrushUI.CREAM
		for property in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_outline_color"]:
			b.add_theme_color_override(property, color)
		b.get_child(0).visible = not manga
		var margin := 52 if manga else 92
		b.add_theme_stylebox_override("normal", BrushUI.stroke_box(kind, margin, 60, 8))
		b.add_theme_stylebox_override("hover", BrushUI.stroke_box(kind, margin, 60, 8, Color(1.6, 1.4, 1.4)))
		b.add_theme_stylebox_override("pressed", BrushUI.stroke_box(kind, margin + 6, 54, 8, Color(2.0, 1.6, 1.6)))

## Comic / Manga ink pass on the garage camera, refreshed when the art style setting changes.
func _apply_menu_style() -> void:
	if cam == null:
		return
	var old := cam.get_node_or_null("ComicPost")
	if old:
		old.free()
	ComicPost.attach(cam)
	# The home-screen key art: Comic and Manga have their own renders of the game in that style;
	# anything else gets the same print look in 2D.
	if bg:
		_style_title(Game.art_style == 3)
		var key := "res://assets/ui/menu_bg_%s.jpg" % ["", "", "comic", "manga"][Game.art_style]
		if Game.art_style >= 2 and ResourceLoader.exists(key):
			bg.texture = load(key)
			bg.material = null
		elif Game.art_style >= 2:
			var m := ShaderMaterial.new()
			m.shader = load("res://visuals/shaders/comic_2d.gdshader")
			m.set_shader_parameter("mono", Game.art_style == 3)
			bg.material = m
		else:
			bg.texture = load("res://assets/ui/menu_bg.jpg") if ResourceLoader.exists("res://assets/ui/menu_bg.jpg") else null
			bg.material = null

# ------------------------------------------------------------------ mode select (testing)

const MODE_BLURB := [
	"Traffic flows with you.\nSplit lanes, chain near passes.",
	"Oncoming lanes.\nRide against traffic for x2.",
	"Beat the clock.\nCheckpoints add time.",
]

## Brush icon on the left of a stroke button.
func _add_btn_icon(b: Button, icon: String) -> void:
	var ic := MenuIcon.new()
	ic.kind = icon
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ic.set_anchors_preset(Control.PRESET_CENTER_LEFT)
	ic.size = Vector2(34, 34)
	ic.position = Vector2(42, -17)
	b.add_child(ic)

## Mode select: pick a mode card, set route / time / weather / camera / art style, RIDE.
func _build_modes(parent: Control) -> void:
	mode_page = Control.new()
	mode_page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mode_page.visible = false
	parent.add_child(mode_page)
	var title := Control.new()
	title.rotation_degrees = -5.0
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mode_page.add_child(title)
	title.add_child(BrushUI.label("SELECT", 70, BrushUI.CREAM, null, 3, BrushUI.CREAM))
	var t2 := BrushUI.label("MODE", 70, BrushUI.RED, null, 10, BrushUI.INK)
	t2.position = Vector2(300, 0)
	title.add_child(t2)
	var tag := PanelContainer.new()
	tag.add_theme_stylebox_override("panel", BrushUI.stroke_box("red", 24, 40, 2))
	tag.add_child(BrushUI.label("TEST BUILD  ·  PICK & RIDE", 18, BrushUI.CREAM, BrushUI.F_COMIC))
	tag.position = Vector2(8, 96)
	title.add_child(tag)

	# Mode cards.
	var cards := HBoxContainer.new()
	cards.set_anchors_preset(Control.PRESET_CENTER)
	cards.add_theme_constant_override("separation", 18)
	cards.position = Vector2(-570, -170)
	mode_page.add_child(cards)
	for i in Game.MODE_NAMES.size():
		var card := PanelContainer.new()
		card.custom_minimum_size = Vector2(360, 210)
		card.rotation_degrees = -3.0
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", 2)
		v.mouse_filter = Control.MOUSE_FILTER_IGNORE
		card.add_child(v)
		v.add_child(BrushUI.label(String(Game.MODE_NAMES[i]).to_upper(), 50, BrushUI.CREAM, BrushUI.F_COMIC))
		var d := BrushUI.label(MODE_BLURB[i], 19, Color(1, 1, 1, 0.82), BrushUI.F_COMIC)
		v.add_child(d)
		var best := BrushUI.label("", 26, BrushUI.TEAL, BrushUI.F_COMIC)
		v.add_child(best)
		_mode_best.append(best)
		var hit := Button.new()
		hit.flat = true
		hit.focus_mode = Control.FOCUS_NONE
		hit.set_anchors_preset(Control.PRESET_FULL_RECT)
		for st in ["normal", "hover", "pressed", "focus"]:
			hit.add_theme_stylebox_override(st, StyleBoxEmpty.new())
		var idx := i
		hit.pressed.connect(func(): _select_mode(idx))
		card.add_child(hit)
		cards.add_child(card)
		_mode_cards.append(card)

	# Ride setup rows (tap to cycle).
	var rows := HBoxContainer.new()
	rows.set_anchors_preset(Control.PRESET_CENTER)
	rows.position = Vector2(-560, 100)
	rows.add_theme_constant_override("separation", 10)
	mode_page.add_child(rows)
	var defs := [
		["ROUTE", func():
			Game.route = (Game.route + 1) % Game.ROUTE_NAMES.size()],
		["TIME", func(): Game.time_of_day = (Game.time_of_day + 1) % Game.TIME_NAMES.size()],
		["WEATHER", func(): Game.rain = not Game.rain],
		["CAMERA", func(): Game.view = Game.View.CHASE if Game.view == Game.View.FIRST_PERSON else Game.View.FIRST_PERSON],
		["STYLE", func():
			Game.art_style = (Game.art_style + 1) % Game.ART_STYLE_NAMES.size()
			_apply_menu_style()],
	]
	for dfn in defs:
		var cell := VBoxContainer.new()
		cell.add_theme_constant_override("separation", -6)
		cell.add_child(BrushUI.label(dfn[0], 18, Color(1, 1, 1, 0.75), BrushUI.F_COMIC))
		var b := BrushUI.button("", "ink", 28, Vector2(214, 64))
		var cb: Callable = dfn[1]
		b.pressed.connect(func():
			cb.call()
			Game.save()
			_refresh_modes())
		cell.add_child(b)
		_setup_vals[dfn[0]] = b
		rows.add_child(cell)

	# Back / ride.
	var back := BrushUI.button("‹  BACK", "ink", 34, Vector2(240, 76))
	back.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	back.position = Vector2(0, -86)
	back.pressed.connect(func(): _set_page("home"))
	mode_page.add_child(back)
	var go := BrushUI.button("RIDE  »", "red", 64, Vector2(440, 116))
	go.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	go.position = Vector2(-450, -124)
	go.rotation_degrees = -4.0
	go.pressed.connect(_start)
	mode_page.add_child(go)

func _refresh_modes() -> void:
	if mode_page == null:
		return
	for i in _mode_cards.size():
		var on := i == Game.mode
		var card := _mode_cards[i]
		card.add_theme_stylebox_override("panel", BrushUI.stroke_box("red_rim" if on else "ink", 44, 60, 22))
		card.scale = Vector2(1.06, 1.06) if on else Vector2.ONE
		card.pivot_offset = card.custom_minimum_size * 0.5
		card.modulate = Color.WHITE if on else Color(1, 1, 1, 0.85)
		_mode_best[i].text = "BEST  %s" % _money(Game.best_score(i))
	var weather := ("SNOW" if Game.route == Game.Route.SNOW else "RAIN") if Game.rain else "CLEAR"
	var vals := {
		"ROUTE": String(Game.ROUTE_NAMES[Game.route]),
		"TIME": String(Game.TIME_NAMES[Game.time_of_day]),
		"WEATHER": weather,
		"CAMERA": "COCKPIT" if Game.view == Game.View.FIRST_PERSON else "CHASE",
		"STYLE": String(Game.ART_STYLE_NAMES[Game.art_style]),
	}
	for k in vals:
		(_setup_vals[k] as Button).text = String(vals[k]).to_upper()
