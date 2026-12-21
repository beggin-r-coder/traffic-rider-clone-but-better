extends Control
class_name BrushSpeedo
## Brush-ink speed readout: a slanted segmented rev bar (cream → orange → red), the speed in big
## comic numerals with "km/h", and the gear in a red-edged box. Drawn, no textures.

var rpm := 0.0
var redline := 12000.0
var speed_kmh := 0.0
var gear := 1
var limiter := false
var _shown_rpm := 0.0
var _t := 0.0

const SEGS := 16

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func update_values(dt: float) -> void:
	_t += dt
	_shown_rpm = lerpf(_shown_rpm, rpm, 1.0 - exp(-14.0 * dt))
	queue_redraw()

func _draw() -> void:
	var s := size.y / 150.0                       # designed at 340 x 150
	var skew := 0.32
	# Rev bar: segments rising to the right, slanted like brush ticks.
	var frac := clampf(_shown_rpm / maxf(redline, 1.0), 0.0, 1.05)
	var bar_x := 10.0 * s
	var bar_w := size.x - 20.0 * s
	var seg_w := bar_w / SEGS
	for i in SEGS:
		var f := (i + 1.0) / SEGS
		var h := lerpf(10.0, 30.0, f) * s
		var x0 := bar_x + i * seg_w
		var y1 := 50.0 * s
		var col: Color
		if f > 0.85:
			col = BrushUI.RED
		elif f > 0.65 and Game.art_style != 3:
			col = Color(1.0, 0.55, 0.1)
		else:
			col = BrushUI.CREAM
		var lit := f <= frac + 0.001
		if limiter and f > 0.85:
			lit = fmod(_t * 14.0, 2.0) < 1.0
		var c := col if lit else Color(0.1, 0.1, 0.12, 0.6)
		var w := seg_w * 0.72
		var pts := PackedVector2Array([
			Vector2(x0 + h * skew, y1 - h), Vector2(x0 + w + h * skew, y1 - h),
			Vector2(x0 + w, y1), Vector2(x0, y1)])
		draw_colored_polygon(pts, Color(0, 0, 0, 0.55) if not lit else c.darkened(0.55))
		var inner := PackedVector2Array([pts[0] + Vector2(1.5, 1.5) * s, pts[1] + Vector2(-1.5, 1.5) * s,
			pts[2] + Vector2(-1.5, -1.5) * s, pts[3] + Vector2(1.5, -1.5) * s])
		draw_colored_polygon(inner, c)
	# Speed: big numerals with an ink outline, "km/h" beside.
	var f_big := BrushUI.F_COMIC
	var spd := str(int(round(speed_kmh)))
	var fs := int(84 * s)
	var sw := f_big.get_string_size(spd, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var base := Vector2(size.x - 150.0 * s - sw, 138.0 * s)
	draw_string_outline(f_big, base, spd, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, int(10 * s), BrushUI.INK)
	draw_string(f_big, base, spd, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, BrushUI.RED if Game.art_style == 3 and not limiter else BrushUI.CREAM)
	var unit_p := base + Vector2(sw + 6.0 * s, 0)
	draw_string_outline(f_big, unit_p, "km/h", HORIZONTAL_ALIGNMENT_LEFT, -1, int(30 * s), int(6 * s), BrushUI.INK)
	draw_string(f_big, unit_p, "km/h", HORIZONTAL_ALIGNMENT_LEFT, -1, int(30 * s), BrushUI.CREAM)
	# Gear box: ink with a red rim, slanted.
	var gx := size.x - 74.0 * s
	var gy := 70.0 * s
	var gw := 62.0 * s
	var gh := 72.0 * s
	var box := PackedVector2Array([Vector2(gx + 12 * s, gy), Vector2(gx + gw + 12 * s, gy),
		Vector2(gx + gw, gy + gh), Vector2(gx, gy + gh)])
	draw_colored_polygon(box, BrushUI.INK)
	var rim := box.duplicate()
	rim.append(box[0])
	draw_polyline(rim, BrushUI.RED, 4.0 * s, true)
	var gt := "N" if gear <= 0 else str(gear)
	var gfs := int(60 * s)
	var gwid := f_big.get_string_size(gt, HORIZONTAL_ALIGNMENT_LEFT, -1, gfs).x
	draw_string(f_big, Vector2(gx + 6 * s + (gw - gwid) * 0.5, gy + gh - 12 * s), gt, HORIZONTAL_ALIGNMENT_LEFT, -1, gfs,
		BrushUI.RED if limiter or Game.art_style == 3 else BrushUI.CREAM)
