extends RefCounted
class_name SkyLibrary
## Sky panoramas grouped by time of day, plus image analysis so the sun light, fog and ambient
## colours match the picture.

## Sky catalogue: Poly Haven "pure sky" panoramas (CC0), converted by tools/sky_convert.py to
## LDR upper-hemisphere images (polar angle 0..v_range*180 deg). Each entry: id, tod
## (day / sunset / night / cloudy), sun_u / sun_v (sun position measured on the HDR, in
## full-panorama uv), has_sun, v_range.
const DIR := "res://assets/skies/polyhaven/"
## Painted art style: original illustrated panoramas made by tools/paint_sky.py (same layout).
const PAINTED_DIR := "res://assets/skies/painted/"
const TOD_NAMES := ["day", "sunset", "night", "cloudy"]
static var _catalogs := {}

## Folder of the catalogue in use (follows Game.art_style).
static func dir() -> String:
	var g = Engine.get_main_loop().root.get_node_or_null("/root/Game") if Engine.get_main_loop() else null
	return PAINTED_DIR if g != null and int(g.art_style) >= 1 else DIR

static func catalog() -> Array:
	var d := dir()
	if not _catalogs.has(d):
		var f := FileAccess.open(d + "skies.json", FileAccess.READ)
		_catalogs[d] = JSON.parse_string(f.get_as_text())
	return _catalogs[d]

## Index (into the catalogue) of a sky for a time of day.
static func pick(tod: int, rng_seed: int) -> int:
	var want: String = TOD_NAMES[clampi(tod, 0, 3)]
	var list: Array = []
	for i in catalog().size():
		if catalog()[i]["tod"] == want:
			list.append(i)
	return int(list[absi(rng_seed) % list.size()])

static func entry(i: int) -> Dictionary:
	return catalog()[clampi(i, 0, catalog().size() - 1)]

static func path(i: int) -> String:
	return dir() + String(entry(i)["id"]) + ".png"

## Direction (world, -Z forward) of panorama pixel (u, v) for a given rotation.
static func uv_to_dir(u: float, v: float, rotation: float) -> Vector3:
	var az := (u - 0.5) * TAU + rotation
	var r := sin(v * PI)
	return Vector3(sin(az) * r, cos(v * PI), -cos(az) * r).normalized()

## Returns {sun_u, sun_v, sun_color, horizon, zenith, brightness}.
static func analyze(tex: Texture2D, v_range: float = 1.0) -> Dictionary:
	var img := tex.get_image()
	if img.is_compressed():
		img.decompress()
	img = img.duplicate()
	# Rows map to full-panorama v (128 rows = 0..1); cropped skies only hold the top v_range.
	img.resize(256, maxi(int(round(128.0 * v_range)), 64), Image.INTERPOLATE_BILINEAR)
	var best := -1.0
	var bx := 0
	var by := 0
	for y in range(1, 63):            # upper hemisphere only
		for x in 256:
			var c := img.get_pixel(x, y)
			var l := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
			if l > best:
				best = l
				bx = x
				by = y
	# Centroid of the clipped sun disc around the maximum (wrapping horizontally).
	var sx := 0.0
	var sy := 0.0
	var sw := 0.0
	var glow := Color(0, 0, 0)
	var gw := 0.0
	for dy in range(-10, 11):
		for dx in range(-14, 15):
			var y := clampi(by + dy, 0, 127)
			var x := posmod(bx + dx, 256)
			var c := img.get_pixel(x, y)
			var l := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
			if l >= best - 0.03:
				sx += bx + dx
				sy += y
				sw += 1.0
			elif l > best * 0.55:
				glow += c
				gw += 1.0
	var horizon := Color(0, 0, 0)
	var zenith := Color(0, 0, 0)
	var avg := 0.0
	for x in 256:
		horizon += img.get_pixel(x, 61)
		zenith += img.get_pixel(x, 12)
	horizon /= 256.0
	zenith /= 256.0
	for y in range(0, 64, 4):
		for x in range(0, 256, 4):
			var c := img.get_pixel(x, y)
			avg += c.r * 0.299 + c.g * 0.587 + c.b * 0.114
	avg /= 64.0 * 16.0
	var sun_col := glow / maxf(gw, 1.0) if gw > 0.0 else Color(1, 1, 1)
	return {
		"sun_u": (sx / maxf(sw, 1.0)) / 256.0,
		"sun_v": (sy / maxf(sw, 1.0) + 0.5) / 128.0,
		"sun_color": sun_col,
		"horizon": horizon,
		"zenith": zenith,
		"brightness": avg,
	}
