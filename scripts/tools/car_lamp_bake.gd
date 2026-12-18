extends Node
## Dev tool: finds the lamps painted in each traffic car's photo texture and bakes
##  - assets/traffic/car_N_lamps.png: R = tail lamp texels, G = headlight texels (the car body
##    shader makes exactly these glow, so lit lamps sit on the car's own lamps), and
##  - assets/traffic/car_lamps.json: per car and side, the lamp centre, surface normal and size in
##    game space (night glow flares and indicators are placed there, on the body surface).
## Tail lamps: red texels on rear-facing triangles. Headlights: bright, high-contrast texels on
## front-facing triangles in the headlight band at the front corners.
## Run: godot --headless --path . res://scenes/car_lamp_bake.tscn

func _ready() -> void:
	var out := {}
	for k in CarPack.count():
		out[str(k)] = _bake(k)
	var f := FileAccess.open("res://assets/traffic/car_lamps.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(out, "  "))
	f.close()
	print("[lampbake] done")
	get_tree().quit()

func _bake(k: int) -> Dictionary:
	var t: Dictionary = CarPack.template(k)
	var body: MeshInstance3D = (t["node"] as Node3D).get_node("Body")
	var xf := body.transform
	var img: Image = load("res://assets/traffic/car_%d.png" % (k + 1)).get_image()
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	var W := img.get_width()
	var H := img.get_height()
	var mask := Image.create(W, H, false, Image.FORMAT_RGBA8)
	mask.fill(Color(0, 0, 0, 1))
	var width: float = t["width"]
	var height: float = t["height"]
	var rear_z: float = t["rear_z"]
	var front_z: float = t["front_z"]
	var red_paint := _red_paint(img)
	# side (-1/+1) -> accumulators: sum pos, sum normal, count, aabb
	var acc := {"tail": {}, "head": {}}
	for kind in acc:
		for side in [-1, 1]:
			acc[kind][side] = {"p": Vector3.ZERO, "n": Vector3.ZERO, "c": 0, "min": Vector3.ONE * 99.0, "max": -Vector3.ONE * 99.0}
	var cand := {}   # texel index -> [kind, pos, normal]
	var mesh := body.mesh
	for si in mesh.get_surface_count():
		var a := mesh.surface_get_arrays(si)
		var vs: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		var uvs: PackedVector2Array = a[Mesh.ARRAY_TEX_UV]
		var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX]
		if idx.is_empty():
			idx.resize(vs.size())
			for i in vs.size():
				idx[i] = i
		for ti in idx.size() / 3:
			var i0 := idx[ti * 3]
			var i1 := idx[ti * 3 + 1]
			var i2 := idx[ti * 3 + 2]
			var p0 := xf * vs[i0]
			var p1 := xf * vs[i1]
			var p2 := xf * vs[i2]
			var n := (p1 - p0).cross(p2 - p0)
			if n.length() < 1e-9:
				continue
			n = n.normalized()
			var cz := (p0.z + p1.z + p2.z) / 3.0
			# Godot's front faces are clockwise: flip if the normal points into the car.
			var cen := (p0 + p1 + p2) / 3.0
			if n.dot(cen - Vector3(0, height * 0.45, 0)) < 0.0:
				n = -n
			var rear := n.z > 0.3 and cz > 0.0
			var front := n.z < -0.3 and cz < 0.0
			if not rear and not front:
				continue
			var u0 := uvs[i0] * Vector2(W, H)
			var u1 := uvs[i1] * Vector2(W, H)
			var u2 := uvs[i2] * Vector2(W, H)
			var x0 := clampi(int(floor(minf(u0.x, minf(u1.x, u2.x)))), 0, W - 1)
			var x1 := clampi(int(ceil(maxf(u0.x, maxf(u1.x, u2.x)))), 0, W - 1)
			var y0 := clampi(int(floor(minf(u0.y, minf(u1.y, u2.y)))), 0, H - 1)
			var y1 := clampi(int(ceil(maxf(u0.y, maxf(u1.y, u2.y)))), 0, H - 1)
			var den := (u1.y - u2.y) * (u0.x - u2.x) + (u2.x - u1.x) * (u0.y - u2.y)
			if absf(den) < 1e-6:
				continue
			for py in range(y0, y1 + 1):
				for px in range(x0, x1 + 1):
					var q := Vector2(px + 0.5, py + 0.5)
					var b0 := ((u1.y - u2.y) * (q.x - u2.x) + (u2.x - u1.x) * (q.y - u2.y)) / den
					var b1 := ((u2.y - u0.y) * (q.x - u2.x) + (u0.x - u2.x) * (q.y - u2.y)) / den
					var b2 := 1.0 - b0 - b1
					if b0 < -0.01 or b1 < -0.01 or b2 < -0.01:
						continue
					var p := p0 * b0 + p1 * b1 + p2 * b2
					var c := img.get_pixel(px, py)
					if rear and p.z > rear_z - 0.32 and p.y > 0.62 and p.y < height * 0.8 and absf(p.x) > 0.3 \
							and _is_red(c) and (not red_paint or (c.b < c.g * 1.15 + 0.015 and c.g < 0.1)):
						cand[py * W + px] = ["tail", p, n]
					elif front and p.z < front_z + 0.38 and p.y > 0.5 and p.y < height * 0.72 and absf(p.x) > 0.34 and absf(p.x) < width * 0.5 - 0.02 \
							and _is_lens(img, px, py, W, H):
						cand[py * W + px] = ["head", p, n]
	# Lenses are solid patches: drop specks (texels with few candidate neighbours), then keep only
	# texels near each lamp's centre (stray hits on paint or grille chrome are scattered).
	var solid := {}
	for key in cand:
		var kx: int = key % W
		var ky: int = key / W
		var nb := 0
		for oy in [-1, 0, 1]:
			for ox in [-1, 0, 1]:
				if (ox != 0 or oy != 0) and cand.has((ky + oy) * W + kx + ox) and cand[(ky + oy) * W + kx + ox][0] == cand[key][0]:
					nb += 1
		if nb >= 5:
			solid[key] = cand[key]
	for kind in ["tail", "head"]:
		for side in [-1, 1]:
			var pts := []
			for key in solid:
				var e: Array = solid[key]
				if e[0] == kind and signf((e[1] as Vector3).x) == side:
					pts.append(key)
			if pts.is_empty():
				continue
			var xs := []
			var ys := []
			var zs := []
			for key in pts:
				var q: Vector3 = solid[key][1]
				xs.append(q.x)
				ys.append(q.y)
				zs.append(q.z)
			xs.sort()
			ys.sort()
			zs.sort()
			var med := Vector3(xs[xs.size() / 2], ys[ys.size() / 2], zs[zs.size() / 2])
			for key in pts:
				var p: Vector3 = solid[key][1]
				var dq := p - med
				if Vector2(dq.x, dq.y).length() > 0.36 or absf(dq.z) > 0.4:
					continue
				var mpx: int = key % W
				var mpy: int = key / W
				var m := mask.get_pixel(mpx, mpy)
				if kind == "tail":
					m.r = 1.0
				else:
					m.g = 1.0
				mask.set_pixel(mpx, mpy, m)
				var s: Dictionary = acc[kind][side]
				s["p"] += p
				s["n"] += solid[key][2]
				s["c"] += 1
				s["min"] = (s["min"] as Vector3).min(p)
				s["max"] = (s["max"] as Vector3).max(p)
	# Grow the mask a texel so lamp edges glow too.
	var grown: Image = mask.duplicate()
	for py in H:
		for px in W:
			var m := mask.get_pixel(px, py)
			if m.r > 0.0 or m.g > 0.0:
				for o in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					var qx: int = clampi(px + o.x, 0, W - 1)
					var qy: int = clampi(py + o.y, 0, H - 1)
					var g: Color = grown.get_pixel(qx, qy)
					grown.set_pixel(qx, qy, Color(maxf(g.r, m.r), maxf(g.g, m.g), 0, 1))
	grown.save_png("res://assets/traffic/car_%d_lamps.png" % (k + 1))
	var res := {}
	for kind in acc:
		var list := []
		for side in [-1, 1]:
			var s: Dictionary = acc[kind][side]
			if int(s["c"]) < 6:
				list.append(null)
				continue
			var cnt := float(s["c"])
			var p: Vector3 = s["p"] / cnt
			var n: Vector3 = (s["n"] as Vector3).normalized()
			var sz: Vector3 = (s["max"] as Vector3) - (s["min"] as Vector3)
			list.append({"pos": [p.x, p.y, p.z], "normal": [n.x, n.y, n.z], "size": [sz.x, sz.y, sz.z],
				"outer": [(s["max"] as Vector3).x if side > 0 else (s["min"] as Vector3).x]})
		res[kind] = list
	print("[lampbake] car %d tail=%s head=%s" % [k + 1, str(res["tail"].map(func(e): return e != null)), str(res["head"].map(func(e): return e != null))])
	return res

## True when the car's paint is itself red: then only texels redder than the paint (lamp lenses
## have no blue tint) count as tail lamps.
static func _red_paint(img: Image) -> bool:
	var red := 0
	var lit := 0
	for y in range(0, img.get_height(), 8):
		for x in range(0, img.get_width(), 8):
			var c := img.get_pixel(x, y)
			if c.r + c.g + c.b > 0.3:
				lit += 1
				if _is_red(c):
					red += 1
	return lit > 0 and float(red) / lit > 0.25

static func _is_red(c: Color) -> bool:
	return c.r > 0.35 and c.r > c.g * 1.8 and c.r > c.b * 1.6

## Headlight lens: bright, low saturation, with strong local contrast (reflectors, LED strips),
## which tells it apart from smooth white paint.
static func _is_lens(img: Image, x: int, y: int, W: int, H: int) -> bool:
	var c := img.get_pixel(x, y)
	var lum := (c.r + c.g + c.b) / 3.0
	if lum < 0.5:
		return false
	var mx := maxf(c.r, maxf(c.g, c.b))
	var mn := minf(c.r, minf(c.g, c.b))
	if mx - mn > 0.25:
		return false
	var s := 0.0
	var s2 := 0.0
	var n := 0.0
	for o in [Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, 2), Vector2i(0, -2), Vector2i(2, 2), Vector2i(-2, -2)]:
		var q := img.get_pixel(clampi(x + o.x, 0, W - 1), clampi(y + o.y, 0, H - 1))
		var l := (q.r + q.g + q.b) / 3.0
		if l < 0.07:
			return false
		s += l
		s2 += l * l
		n += 1.0
	var var_ := s2 / n - (s / n) * (s / n)
	return var_ > 0.012
