extends SubViewport
class_name DashDisplay
## Live TFT dash for the R1: redraws the screen area of the bike's display texture with the
## current speed, RPM, gear, mode line and clock. Only re-renders when a shown value changes.
##
## The display mesh samples the photo flipped vertically, so the overlay is drawn flipped too.

const SCREEN_CENTER := Vector2(495, 323)      # centre of the TFT in the 1024x512 texture
const SCREEN_SIZE := Vector2(330, 128)        # active screen area (pixels)

var speed := 0.0
var rpm := 1300.0
var gear := 1
var redline := 14000.0
var style := "tft"            # "tft" (R1 screen overlay) or "zx6r" (full analog/LCD cluster)
var trip_km := 26.3
var odo_km := 4812.0
var _shown := Vector3(-1, -1, -1)
# Warning-light / mini-gauge inputs (set by Rider every frame).
var indicator := 0           # -1 left, +1 right, 0 off
var tc_on := false
var abs_on := false
var lights_on := false
var lean_deg := 0.0
var coolant := 0.0           # 0..1
var start_ms := Time.get_ticks_msec()
var _lamp_key := -1
var _canvas: Control
var _last_ms := -1

func _init() -> void:
	size = Vector2i(1024, 512)
	transparent_bg = false
	disable_3d = true
	render_target_update_mode = SubViewport.UPDATE_ONCE

func setup(photo: Texture2D, dash_style: String = "tft") -> void:
	style = dash_style
	if style == "zx6r":
		size = Vector2i(int(ClusterZX6R.W), int(ClusterZX6R.H))
		var cl := ClusterZX6R.new()
		cl.dash = self
		cl.size = Vector2(size)
		_canvas = cl
		add_child(cl)
		return
	if photo:
		var bg := TextureRect.new()
		bg.texture = photo
		bg.size = Vector2(1024, 512)
		add_child(bg)
	var dc := DashCanvas.new()
	dc.dash = self
	dc.size = Vector2(1024, 512)
	_canvas = dc
	add_child(dc)

func set_values(kmh: float, r: float, g: int) -> void:
	speed = kmh
	rpm = r
	gear = g
	var now := Time.get_ticks_msec()
	if _last_ms >= 0:
		var km := kmh * (now - _last_ms) / 3600000.0
		trip_km += km
		odo_km += km
	_last_ms = now
	# The analog needle needs finer steps than the TFT bar graph.
	var key := Vector3(int(round(kmh)), int(r / (50.0 if style == "zx6r" else 200.0)), g)
	var lamps := (indicator + 1) + 3 * int(tc_on) + 6 * int(abs_on) + 12 * int(lights_on) + 24 * int(fmod(now / 1000.0, 0.8) < 0.4) + 48 * int(now - start_ms < 2500) + 96 * int(round(lean_deg / 3.0)) + 9600 * int(coolant * 20.0)
	if key != _shown or lamps != _lamp_key or fmod(Time.get_ticks_msec() / 1000.0, 0.25) < 0.02:
		_lamp_key = lamps
		_shown = key
		_canvas.queue_redraw()
		render_target_update_mode = SubViewport.UPDATE_ONCE

class DashCanvas extends Control:
	var dash: DashDisplay

	func _draw() -> void:
		var f := ThemeDB.fallback_font
		var c := DashDisplay.SCREEN_CENTER
		var sz := DashDisplay.SCREEN_SIZE
		# Flip vertically about the screen centre (see class note).
		draw_set_transform(c, 0.0, Vector2(1, -1))
		var hw := sz.x * 0.5
		var hh := sz.y * 0.5
		draw_rect(Rect2(-hw, -hh, sz.x, sz.y), Color(0.01, 0.012, 0.015))
		var white := Color(0.93, 0.95, 0.97)
		var dim := Color(0.35, 0.37, 0.4)
		var red := Color(1.0, 0.16, 0.12)
		var rpm := dash.rpm
		var red_from := dash.redline - 1500.0
		var shift := rpm > dash.redline - 1100.0 and fmod(Time.get_ticks_msec() / 90.0, 2.0) < 1.0
		# --- tach: 28 segments rising left to right (R1 style), x1000 r/min ---
		var segs := int(ceil(dash.redline / 500.0))
		var x0 := -hw + 10.0
		var w := sz.x - 20.0
		var seg_w := w / segs
		for i in segs:
			var v := (i + 1) * 500.0
			var hgt := lerpf(6.0, 26.0, pow(float(i) / (segs - 1), 1.4))
			var x := x0 + i * seg_w
			var y := -hh + 34.0 - hgt
			var col := dim
			if v <= rpm:
				col = red if v > red_from else white
			if v > red_from and v > rpm:
				col = Color(0.45, 0.08, 0.06)
			if shift:
				col = red
			draw_rect(Rect2(x + 1, y, seg_w - 2, hgt), col)
		for n in range(4, int(segs / 2) + 1, 2):
			var x := x0 + (n * 2 - 1) * seg_w + seg_w * 0.5
			draw_string(f, Vector2(x - 6, -hh + 47), str(n), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, red if n * 1000.0 > red_from else white)
		draw_string(f, Vector2(-hw + 8, -hh + 47), "x1000r/min", HORIZONTAL_ALIGNMENT_LEFT, -1, 9, dim)
		# --- speed ---
		var sp := str(int(round(dash.speed)))
		var fs := 46
		var tw := f.get_string_size(sp, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		draw_string(f, Vector2(18 - tw, hh - 26), sp, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, red if Game.art_style == 3 else white)
		draw_string(f, Vector2(22, hh - 30), "km/h", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, white)
		# --- gear indicator ---
		var gb := Rect2(hw - 74, -hh + 54, 52, 52)
		draw_rect(gb, Color(0.6, 0.62, 0.66), false, 2.0)
		var gtxt := "N" if dash.gear <= 0 else str(dash.gear)
		var gcol := Color(0.2, 0.95, 0.35) if dash.gear <= 0 else white
		var gw := f.get_string_size(gtxt, HORIZONTAL_ALIGNMENT_LEFT, -1, 42).x
		draw_string(f, Vector2(gb.position.x + (gb.size.x - gw) * 0.5, gb.end.y - 9), gtxt, HORIZONTAL_ALIGNMENT_LEFT, -1, 42, gcol)
		# --- left info column ---
		draw_string(f, Vector2(-hw + 10, -hh + 72), "C.TEMP  92°C", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, white)
		draw_string(f, Vector2(-hw + 10, -hh + 88), "A.TEMP  24°C", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, white)
		# --- bottom mode line + clock ---
		draw_rect(Rect2(-hw + 6, hh - 18, sz.x - 12, 14), Color(0.12, 0.13, 0.15))
		draw_string(f, Vector2(-hw + 10, hh - 7), "MODE-A  PWR 1  TCS 3  SCS 2  EBM 1", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, white)
		var t := Time.get_time_dict_from_system()
		draw_string(f, Vector2(hw - 42, hh - 7), "%d:%02d" % [t.hour, t.minute], HORIZONTAL_ALIGNMENT_LEFT, -1, 10, white)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
