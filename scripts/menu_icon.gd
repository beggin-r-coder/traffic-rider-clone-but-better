extends Control
class_name MenuIcon
## Small vector icons for the menus, drawn with canvas primitives (crisp at any size, no image
## assets): play, chevrons, bike, road, sun, moon, cloud, rain, gear, coin, gem, trophy.

var kind := "play":
	set(v):
		kind = v
		queue_redraw()
var color := Color.WHITE

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)

func _draw() -> void:
	var s := minf(size.x, size.y)
	if s <= 0.0:
		return
	var o := (size - Vector2(s, s)) * 0.5
	var c := o + Vector2(s, s) * 0.5
	var w := maxf(2.0, s * 0.08)
	match kind:
		"play":
			draw_colored_polygon(PackedVector2Array([o + Vector2(0.22, 0.1) * s, o + Vector2(0.88, 0.5) * s, o + Vector2(0.22, 0.9) * s]), color)
		"chevrons":
			for k in 2:
				var x := o.x + s * (0.12 + 0.4 * k)
				draw_polyline(PackedVector2Array([Vector2(x, o.y + s * 0.15), Vector2(x + s * 0.32, c.y), Vector2(x, o.y + s * 0.85)]), Color(color, 0.85), w * 1.2, true)
		"bike":
			var r := s * 0.19
			var rw := o + Vector2(0.22, 0.68) * s
			var fw := o + Vector2(0.8, 0.68) * s
			draw_arc(rw, r, 0, TAU, 28, color, w, true)
			draw_arc(fw, r, 0, TAU, 28, color, w, true)
			# frame, tank/seat, bars
			draw_polyline(PackedVector2Array([rw, o + Vector2(0.45, 0.62) * s, o + Vector2(0.62, 0.4) * s, fw]), color, w, true)
			draw_colored_polygon(PackedVector2Array([o + Vector2(0.3, 0.42) * s, o + Vector2(0.62, 0.36) * s, o + Vector2(0.58, 0.5) * s, o + Vector2(0.36, 0.52) * s]), color)
			draw_line(o + Vector2(0.62, 0.4) * s, o + Vector2(0.7, 0.26) * s, color, w, true)
			draw_line(o + Vector2(0.64, 0.26) * s, o + Vector2(0.78, 0.26) * s, color, w, true)
		"pin":
			var top := o + Vector2(0.5, 0.36) * s
			draw_colored_polygon(PackedVector2Array([top + Vector2(-0.27, 0.08) * s, o + Vector2(0.5, 0.92) * s, top + Vector2(0.27, 0.08) * s]), color)
			draw_circle(top, s * 0.29, color)
			draw_circle(top, s * 0.11, Color(0, 0, 0, 0.75))
		"road":
			draw_line(o + Vector2(0.38, 0.12) * s, o + Vector2(0.1, 0.9) * s, color, w, true)
			draw_line(o + Vector2(0.62, 0.12) * s, o + Vector2(0.9, 0.9) * s, color, w, true)
			for k in 3:
				var y0 := 0.16 + k * 0.27
				draw_line(o + Vector2(0.5, y0) * s, o + Vector2(0.5, y0 + 0.14) * s, color, w * (0.8 + k * 0.25), true)
		"sun":
			draw_circle(c, s * 0.2, color)
			for k in 8:
				var a := TAU * k / 8.0
				var d := Vector2(cos(a), sin(a))
				draw_line(c + d * s * 0.3, c + d * s * 0.44, color, w, true)
		"moon":
			var pts := PackedVector2Array()
			for k in 25:
				var a := lerpf(-PI * 0.6, PI * 1.6, k / 24.0)
				pts.append(c + Vector2(cos(a), sin(a)) * s * 0.38)
			for k in 25:
				var a := lerpf(PI * 1.35, -PI * 0.35, k / 24.0)
				pts.append(c + Vector2(0.16, -0.12) * s + Vector2(cos(a), sin(a)) * s * 0.3)
			draw_colored_polygon(pts, color)
		"cloud", "rain":
			var base := o + Vector2(0.5, 0.52 if kind == "cloud" else 0.42) * s
			draw_circle(base + Vector2(-0.2, 0.04) * s, s * 0.16, color)
			draw_circle(base + Vector2(0.0, -0.08) * s, s * 0.22, color)
			draw_circle(base + Vector2(0.22, 0.04) * s, s * 0.15, color)
			draw_rect(Rect2(base + Vector2(-0.2, 0.0) * s, Vector2(0.42, 0.2) * s), color)
			if kind == "rain":
				for k in 3:
					var p := base + Vector2(-0.18 + k * 0.18, 0.32) * s
					draw_line(p, p + Vector2(-0.06, 0.2) * s, color, w, true)
		"gear":
			for k in 8:
				var a := TAU * k / 8.0
				var d := Vector2(cos(a), sin(a))
				var t := Vector2(-d.y, d.x)
				draw_colored_polygon(PackedVector2Array([c + d * s * 0.3 - t * s * 0.09, c + d * s * 0.48 - t * s * 0.07, c + d * s * 0.48 + t * s * 0.07, c + d * s * 0.3 + t * s * 0.09]), color)
			draw_arc(c, s * 0.25, 0, TAU, 32, color, s * 0.14, true)
		"coin":
			draw_circle(c, s * 0.46, Color(1.0, 0.72, 0.15))
			draw_arc(c, s * 0.34, 0, TAU, 28, Color(0.75, 0.45, 0.05), maxf(1.5, s * 0.07), true)
			draw_string(get_theme_default_font(), c + Vector2(-s * 0.15, s * 0.19), "$", HORIZONTAL_ALIGNMENT_LEFT, -1, int(s * 0.55), Color(0.5, 0.28, 0.02))
		"gem":
			# Cut gem: table on top, crown facets, pointed pavilion.
			var top := [o + Vector2(0.3, 0.14) * s, o + Vector2(0.7, 0.14) * s]
			var mid := [o + Vector2(0.06, 0.38) * s, o + Vector2(0.94, 0.38) * s]
			var tip := o + Vector2(0.5, 0.92) * s
			draw_colored_polygon(PackedVector2Array([top[0], top[1], mid[1], tip, mid[0]]), Color(0.2, 0.85, 1.0))
			draw_colored_polygon(PackedVector2Array([top[0], top[1], mid[1], mid[0]]), Color(0.55, 0.95, 1.0))
			draw_colored_polygon(PackedVector2Array([mid[0], o + Vector2(0.38, 0.38) * s, tip]), Color(0.1, 0.62, 0.9))
			draw_colored_polygon(PackedVector2Array([o + Vector2(0.62, 0.38) * s, mid[1], tip]), Color(0.08, 0.5, 0.8))
		"trophy":
			draw_colored_polygon(PackedVector2Array([o + Vector2(0.22, 0.1) * s, o + Vector2(0.78, 0.1) * s, o + Vector2(0.7, 0.42) * s, o + Vector2(0.5, 0.58) * s, o + Vector2(0.3, 0.42) * s]), color)
			draw_arc(o + Vector2(0.22, 0.26) * s, s * 0.12, PI * 0.5, PI * 1.5, 12, color, w * 0.8, true)
			draw_arc(o + Vector2(0.78, 0.26) * s, s * 0.12, -PI * 0.5, PI * 0.5, 12, color, w * 0.8, true)
			draw_rect(Rect2(o + Vector2(0.44, 0.56) * s, Vector2(0.12, 0.18) * s), color)
			draw_rect(Rect2(o + Vector2(0.28, 0.76) * s, Vector2(0.44, 0.12) * s), color)
