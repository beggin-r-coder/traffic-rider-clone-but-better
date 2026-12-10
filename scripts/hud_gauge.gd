extends Control
class_name HudGauge
## Chase-camera instrument cluster: a 260 degree rev arc that fills from white through amber to red
## at the redline, a bright marker at the current rpm, big digital speed in the middle, the gear in
## a box at the bottom (it flashes as a shift light near the redline) and the lean angle.

const SWEEP_START := 140.0       # degrees, screen space (0 = right, y down): bottom left
const SWEEP := 260.0             # clockwise over the top to bottom right
const AMBER := Color(1.0, 0.68, 0.14)
const RED := Color(1.0, 0.2, 0.16)
const SPEED_TOP := 320.0          # km/h for the outer speed ring

var rpm := 0.0
var redline := 14000.0
var max_rpm := 15000.0
var speed_kmh := 0.0
var gear := 1
var lean_deg := 0.0
var knee_down := false
var throttle := 0.0
var brake := 0.0
var limiter := false

var _rpm_s := 0.0                # needle damping
var _spd_s := 0.0
var _flash := 0.0
var _f_big: Font = preload("res://assets/fonts/InterDisplay-BlackItalic.otf")
var _f_med: Font = preload("res://assets/fonts/Inter-SemiBold.otf")
var _f_gear: Font = preload("res://assets/fonts/Inter-ExtraBoldItalic.otf")

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func set_bike(red: float) -> void:
	redline = red
	max_rpm = ceilf((red + 1000.0) / 1000.0) * 1000.0

func update_values(dt: float) -> void:
	_rpm_s = lerpf(_rpm_s, rpm, 1.0 - exp(-dt * 18.0))
	_spd_s = lerpf(_spd_s, speed_kmh, 1.0 - exp(-dt * 10.0))
	_flash += dt
	queue_redraw()

func _ang(frac: float) -> float:
	return deg_to_rad(SWEEP_START + SWEEP * clampf(frac, 0.0, 1.0))

func _draw() -> void:
	var s := minf(size.x / 300.0, size.y / 250.0)      # layout is designed at 300 x 250
	var c := Vector2(size.x * 0.5, 138.0 * s)
	var R := 112.0 * s

	# --- glass backdrop with a soft edge ---
	for i in 6:
		var k := float(i) / 5.0
		draw_circle(c, R + (22.0 - k * 10.0) * s, Color(0.02, 0.025, 0.035, 0.08 + k * 0.1))
	draw_circle(c, R + 8.0 * s, Color(0.03, 0.035, 0.05, 0.42))
	draw_arc(c, R + 8.0 * s, 0.0, TAU, 72, Color(1, 1, 1, 0.08), 1.5 * s, true)

	# --- outer thin speed ring (fills with speed) ---
	var sf := clampf(_spd_s / SPEED_TOP, 0.0, 1.0)
	draw_arc(c, R + 3.0 * s, _ang(0.0), _ang(1.0), 64, Color(1, 1, 1, 0.07), 3.0 * s, true)
	if sf > 0.002:
		draw_arc(c, R + 3.0 * s, _ang(0.0), _ang(sf), maxi(4, int(64 * sf)), Color(0.55, 0.85, 1.0, 0.75), 3.0 * s, true)

	# --- rev arc track ---
	var tr := R - 12.0 * s
	var tw := 13.0 * s
	draw_arc(c, tr, _ang(0.0), _ang(1.0), 72, Color(1, 1, 1, 0.09), tw, true)
	# Redline zone on the track.
	var rf := redline / max_rpm
	draw_arc(c, tr, _ang(rf), _ang(1.0), 16, Color(RED.r, RED.g, RED.b, 0.35), tw, true)

	# --- rev fill: segments coloured white -> amber -> red ---
	var f := clampf(_rpm_s / max_rpm, 0.0, 1.0)
	var segs := maxi(1, int(f * 60.0))
	for i in segs:
		var a0 := float(i) / segs * f
		var a1 := float(i + 1) / segs * f
		var x := a1 / rf
		var col := Color(0.95, 0.97, 1.0).lerp(AMBER, smoothstep(0.62, 0.86, x)).lerp(RED, smoothstep(0.9, 0.99, x))
		draw_arc(c, tr, _ang(a0), _ang(a1) + 0.004, 3, col, tw, true)
	# Bright marker at the tip, with a glow.
	var tip_a := _ang(f)
	var dir := Vector2(cos(tip_a), sin(tip_a))
	var hot := _rpm_s > redline * 0.92
	var mk := RED if hot else Color(1, 1, 1)
	draw_line(c + dir * (tr - tw * 0.9), c + dir * (tr + tw * 0.9), Color(mk.r, mk.g, mk.b, 0.25), 9.0 * s, true)
	draw_line(c + dir * (tr - tw * 0.75), c + dir * (tr + tw * 0.75), mk, 3.5 * s, true)

	# --- ticks and numbers (x1000) ---
	var steps := int(max_rpm / 1000.0)
	var every := 2 if steps > 12 else 1
	for k in steps + 1:
		var fr := k * 1000.0 / max_rpm
		var a := _ang(fr)
		var d := Vector2(cos(a), sin(a))
		var red_zone := k * 1000.0 >= redline
		var tcol := Color(1.0, 0.4, 0.35, 0.9) if red_zone else Color(1, 1, 1, 0.75)
		draw_line(c + d * (tr - tw * 0.5 - 6.0 * s), c + d * (tr - tw * 0.5 - 1.0 * s), tcol, 2.0 * s, true)
		if k % every == 0:
			var t := str(k)
			var fs := int(13.0 * s)
			var ts := _f_med.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
			var p := c + d * (tr - tw * 0.5 - 17.0 * s)
			draw_string(_f_med, p + Vector2(-ts.x * 0.5, ts.y * 0.32), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, tcol)
		if k < steps:
			var ah := _ang(fr + 500.0 / max_rpm)
			var dh := Vector2(cos(ah), sin(ah))
			draw_line(c + dh * (tr - tw * 0.5 - 4.0 * s), c + dh * (tr - tw * 0.5 - 1.0 * s), Color(1, 1, 1, 0.35), 1.5 * s, true)

	# --- digital speed ---
	var spd := str(int(round(speed_kmh)))
	var fsz := int(62.0 * s)
	var sw := _f_big.get_string_size(spd, HORIZONTAL_ALIGNMENT_LEFT, -1, fsz)
	var sp := c + Vector2(-sw.x * 0.5 - 2.0 * s, 16.0 * s)
	draw_string(_f_big, sp + Vector2(2, 3) * s, spd, HORIZONTAL_ALIGNMENT_LEFT, -1, fsz, Color(0, 0, 0, 0.45))
	draw_string(_f_big, sp, spd, HORIZONTAL_ALIGNMENT_LEFT, -1, fsz, Color.WHITE)
	_text_c("KM/H", c + Vector2(0, 36.0 * s), int(13.0 * s), Color(1, 1, 1, 0.6))

	# --- lean angle (above the speed) ---
	var la := absi(int(round(lean_deg)))
	if la >= 3:
		var lt := "%s %d°" % ["L" if lean_deg < 0.0 else "R", la]
		_text_c(lt, c + Vector2(0, -42.0 * s), int(16.0 * s), Color(1.0, 0.58, 0.18) if knee_down else Color(1, 1, 1, 0.8))

	# --- gear box in the gap at the bottom (shift light) ---
	var gb := Rect2(c + Vector2(-27.0, 56.0) * s, Vector2(54.0, 48.0) * s)
	var shift := _rpm_s > redline - 700.0 or limiter
	var on := shift and fmod(_flash * 10.0, 2.0) < 1.2
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(RED.r, RED.g, RED.b, 0.9) if on else Color(0.04, 0.045, 0.06, 0.82)
	sb.border_color = RED if shift else Color(1, 1, 1, 0.22)
	sb.set_border_width_all(int(maxf(2.0 * s, 1.0)))
	sb.set_corner_radius_all(int(9.0 * s))
	if on:
		sb.shadow_color = Color(RED.r, RED.g, RED.b, 0.55)
		sb.shadow_size = int(10.0 * s)
	draw_style_box(sb, gb)
	var gt := "N" if gear <= 0 else str(gear)
	var gfs := int(36.0 * s)
	var gw := _f_gear.get_string_size(gt, HORIZONTAL_ALIGNMENT_LEFT, -1, gfs)
	draw_string(_f_gear, gb.get_center() + Vector2(-gw.x * 0.5 - 1.0 * s, gw.y * 0.33), gt, HORIZONTAL_ALIGNMENT_LEFT, -1, gfs, Color.WHITE)

	# --- throttle / brake bars either side of the gear box ---
	_bar(Rect2(gb.position + Vector2(-20.0 * s, 4.0 * s), Vector2(7.0 * s, gb.size.y - 8.0 * s)), throttle, Color(0.3, 0.95, 0.55))
	_bar(Rect2(gb.position + Vector2(gb.size.x + 13.0 * s, 4.0 * s), Vector2(7.0 * s, gb.size.y - 8.0 * s)), brake, RED)

func _bar(r: Rect2, v: float, col: Color) -> void:
	draw_rect(r, Color(1, 1, 1, 0.1))
	var h := r.size.y * clampf(v, 0.0, 1.0)
	if h > 0.5:
		draw_rect(Rect2(r.position + Vector2(0, r.size.y - h), Vector2(r.size.x, h)), col)

func _text_c(t: String, p: Vector2, fs: int, col: Color) -> void:
	var w := _f_med.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	draw_string(_f_med, p - Vector2(w * 0.5, 0), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
