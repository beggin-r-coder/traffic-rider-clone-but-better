extends RefCounted
class_name TreeGen
## Mobile-weight 3D roadside trees, generated once at load (a few ms).
## Trunk and branch cylinders + foliage cards in one surface, textured from the
## foliage atlas (bark tiles in its own cell) made by tools/paint_foliage.py out of Poly Haven (CC0) leaves and twigs.
## Foliage normals point out of the canopy volume (cone for firs, ellipsoid for broadleaves),
## so a tree shades as one soft mass instead of flat cards.
## Per vertex (packed into UV2 at commit): height in the tree (wind sway), ambient occlusion, random (flutter).
## Bark vertices have negative UVs (tiled in the atlas' bark cell by the shader).
## 200-700 triangles per tree. Each impostor species of Vegetation has a 3D stand-in here.

const ATLAS := 2048.0
## Foliage atlas cells in pixels (x, y, w, h); keep in sync with tools/paint_foliage.py.
const CELLS := {
	"fir0": Rect2(0, 0, 1024, 512), "fir1": Rect2(0, 512, 1024, 512),
	"broad0": Rect2(1024, 0, 512, 512), "broad1": Rect2(1536, 0, 512, 512),
	"frond0": Rect2(1024, 512, 512, 512), "frond1": Rect2(1536, 512, 512, 512),
	"firtop": Rect2(0, 1024, 512, 1024), "bush": Rect2(512, 1024, 512, 512),
}
const VARIANTS := 2

## Generators: base height and crown radius (m) of the mesh at scale 1.
const GENS := {"fir": [16.0, 3.55], "fir_young": [1.85, 0.52], "broad": [4.6, 2.3], "coastal": [3.6, 2.4], "bushtree": [2.4, 1.15]}
## Impostor species -> [generator, scale relative to the generator's base size].
## Species of one generator share meshes (fewer draw calls); the scale keeps their sizes.
const SPECIES := {
	"fir_tree_01_a_LOD0": ["fir", 1.18],
	"fir_tree_01_b_LOD0": ["fir", 0.88],
	"fir_tree_01_c_LOD0": ["fir", 0.91],
	"fir_sapling_a": ["fir_young", 1.03],
	"pine_sapling_small_a": ["fir_young", 0.97],
	"tree_small_02_LOD0": ["broad", 1.0],
	"island_tree_02_LOD0": ["coastal", 1.0],
	"searsia_lucida_a_LOD0": ["bushtree", 1.0],
}

static var material: ShaderMaterial
static var _meshes := {}            # "generator:variant" -> ArrayMesh

static func ensure_loaded() -> void:
	if material != null:
		return
	material = ShaderMaterial.new()
	material.shader = preload("res://shaders/tree.gdshader")
	material.set_shader_parameter("tex", preload("res://assets/vegetation/trees/foliage.png"))

static func has_species(name: String) -> bool:
	return SPECIES.has(name)

static func generator(species: String) -> String:
	return SPECIES[species][0]

static func scale_of(species: String) -> float:
	return SPECIES[species][1]

static func set_tint(c: Color) -> void:
	ensure_loaded()
	material.set_shader_parameter("tint", c)

## The mesh for one variant of a generator (built on first use). One surface, one material.
static func mesh(gen: String, variant: int) -> ArrayMesh:
	ensure_loaded()
	var key := "%s:%d" % [gen, variant]
	if _meshes.has(key):
		return _meshes[key]
	var g: Array = GENS[gen]
	var h: float = g[0]
	var r: float = g[1]
	var b := _Builder.new()
	var seed := hash(key)
	match gen:
		"fir":
			_fir(b, h, r, seed, 26, 6)
		"fir_young":
			_fir(b, h, r, seed, 15, 6)
		"broad":
			_broad(b, h, r, seed, {"trunk": 0.42, "cy": 0.64, "ry": 0.34, "cards": 120, "card": 0.62, "cells": ["broad0", "broad1"], "lobes": 3})
		"coastal":
			_broad(b, h, r, seed, {"trunk": 0.42, "cy": 0.72, "ry": 0.2, "cards": 110, "card": 0.62, "cells": ["frond0", "frond1", "broad1"], "lobes": 5, "lean": 0.16, "spread": 0.75, "lift": 0.45})
		"bushtree":
			_broad(b, h, r, seed, {"trunk": 0.25, "cy": 0.58, "ry": 0.4, "cards": 70, "card": 0.7, "cells": ["bush", "broad0"], "lobes": 2})
	var m := b.commit(material)
	_meshes[key] = m
	return m

# --- conifer: tapered trunk, whorls of drooping branch sprays, a crossed crown ---
static func _fir(b: _Builder, h: float, r: float, seed: int, whorls: int, per: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	b.cylinder(Vector3(0, -0.3, 0), Vector3(0, h * 0.8, 0), h * 0.018 + 0.03, 0.015, 6, 4, h)
	var ang := rng.randf() * TAU
	var y0 := h * (0.14 if whorls > 15 else 0.08)
	for i in whorls:
		var t := float(i) / float(whorls - 1)
		var y := lerpf(y0, h * 0.86, t) + rng.randf_range(-0.2, 0.2) * h / whorls
		var hf := y / h
		var reach := r * pow(1.0 - hf, 0.85) * rng.randf_range(0.85, 1.1) + 0.12 * r
		var n := per if hf < 0.75 else per - 1
		for j in n:
			ang += TAU * 0.381966 + rng.randf_range(-0.25, 0.25)    # golden angle
			var droop := rng.randf_range(0.15, 0.45) * (1.2 - hf * 0.6)
			var dir := Vector3(cos(ang), -droop, sin(ang)).normalized()
			var side := dir.cross(Vector3.UP).normalized()
			var roll := rng.randf_range(-0.35, 0.35)
			var across := side.rotated(dir, roll)
			var start := Vector3(0, y, 0) + dir * h * 0.01
			var cell: String = "fir0" if rng.randf() < 0.5 else "fir1"
			var w := reach * 0.5
			# The flat spray, and a narrower upright copy along the same branch for volume.
			b.branch_card(start, dir, across, reach, w, cell, h, rng.randf())
			b.branch_card(start + Vector3.UP * w * 0.05, dir, dir.cross(across).normalized(), reach * 0.92, w * 0.62, cell, h, rng.randf())
	# Crown: two crossed young-fir cards.
	var top_h := h * 0.24
	for k in 2:
		var a := ang + k * PI * 0.5
		var ax := Vector3(cos(a), 0, sin(a))
		b.upright_card(Vector3(0, h - top_h * 0.92, 0), ax, top_h, top_h * 0.5, "firtop", h)

# --- broadleaf: trunk + limbs into an ellipsoid canopy of foliage clumps ---
static func _broad(b: _Builder, h: float, r: float, seed: int, o: Dictionary) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var lean: float = o.get("lean", 0.06)
	var lean_dir := Vector3(cos(rng.randf() * TAU), 0, sin(rng.randf() * TAU))
	var cy: float = o["cy"] * h
	var center := Vector3(0, cy, 0) + lean_dir * lean * h
	var radii := Vector3(r * 0.92, o["ry"] * h, r * 0.92)
	var trunk_top: Vector3 = Vector3(0, o["trunk"] * h, 0) + lean_dir * lean * h * o["trunk"] / o["cy"]
	var trunk_r := 0.045 * h + 0.04
	b.cylinder(Vector3(0, -0.3, 0), trunk_top, trunk_r, trunk_r * 0.7, 7, 4, h)
	# Canopy lobes: a few overlapping ellipsoids for an irregular crown.
	var lobes := []
	for i in int(o["lobes"]):
		var sp: float = o.get("spread", 0.4)
		var lf: float = o.get("lift", 0.25)
		var off := Vector3(rng.randf_range(-sp, sp) * radii.x, rng.randf_range(-lf, lf) * radii.y * 2.0, rng.randf_range(-sp, sp) * radii.z)
		lobes.append([center + off, radii * rng.randf_range(0.6, 0.85)])
	# Limbs from the trunk top toward each lobe, with a fork each.
	for l in lobes:
		var tip: Vector3 = l[0] + Vector3(0, -0.15 * radii.y, 0)
		b.cylinder(trunk_top - Vector3(0, 0.05 * h, 0), tip, trunk_r * 0.55, trunk_r * 0.22, 5, 1, h)
		var fork: Vector3 = tip + Vector3(rng.randf_range(-1, 1) * radii.x * 0.5, radii.y * 0.4, rng.randf_range(-1, 1) * radii.z * 0.5)
		b.cylinder(tip, fork, trunk_r * 0.22, trunk_r * 0.1, 4, 1, h)
	var cells: Array = o["cells"]
	var n: int = o["cards"]
	for i in n:
		var l: Array = lobes[i % lobes.size()]
		var lc: Vector3 = l[0]
		var lr: Vector3 = l[1]
		var d := Vector3(rng.randfn(), rng.randfn() * 0.8 + 0.25, rng.randfn()).normalized()
		var u := pow(rng.randf(), 0.45)        # mostly near the surface, some inside
		var p := lc + d * lr * u
		var size := r * float(o["card"]) * rng.randf_range(0.75, 1.2) * (0.75 + 0.25 * u)
		# Face outward, with some random tilt so the crown reads from every side.
		var nrm := (d + Vector3(rng.randfn(), rng.randfn(), rng.randfn()) * 0.45).normalized()
		var a := nrm.cross(Vector3.UP if absf(nrm.y) < 0.95 else Vector3.RIGHT).normalized().rotated(nrm, rng.randf() * TAU)
		var c := nrm.cross(a)
		b.clump_card(p, a, c, size, cells[rng.randi() % cells.size()], center, radii * 1.15, h, u)

class _Builder:
	var bv := PackedVector3Array(); var bn := PackedVector3Array(); var bu := PackedVector2Array(); var bc := PackedColorArray(); var bi := PackedInt32Array()
	var lv := PackedVector3Array(); var ln := PackedVector3Array(); var lu := PackedVector2Array(); var lc := PackedColorArray(); var li := PackedInt32Array()

	func cylinder(a: Vector3, b: Vector3, r0: float, r1: float, sides: int, segs: int, h: float) -> void:
		var axis := (b - a)
		var len := axis.length()
		var z := axis / len
		var x := z.cross(Vector3.FORWARD if absf(z.z) < 0.9 else Vector3.RIGHT).normalized()
		var y := z.cross(x)
		var base := bv.size()
		for s in segs + 1:
			var t := float(s) / segs
			var c := a + axis * t
			var rr := lerpf(r0, r1, t)
			for k in sides + 1:
				var ang := TAU * k / sides
				var n := (x * cos(ang) + y * sin(ang))
				bv.append(c + n * rr)
				bn.append(n)
				bu.append(-Vector2(1.0 + float(k) / sides * maxf(1.0, round(r0 * 12.0)), 1.0 + len * t / 1.6))   # negative = bark
				bc.append(Color(clampf(c.y / h, 0, 1), 0.75 + 0.25 * t, 0.5))
		for s in segs:
			for k in sides:
				var i0 := base + s * (sides + 1) + k
				var i1 := i0 + sides + 1
				bi.append_array([i0, i1, i0 + 1, i0 + 1, i1, i1 + 1])

	func _quad(p: Array, n: Array, uv: Array, col: Array) -> void:
		var base := lv.size()
		for k in 4:
			lv.append(p[k]); ln.append(n[k]); lu.append(uv[k]); lc.append(col[k])
		li.append_array([base, base + 1, base + 2, base, base + 2, base + 3])

	static func _uv(cell: String, u: float, v: float) -> Vector2:
		var r: Rect2 = TreeGen.CELLS[cell]
		return Vector2((r.position.x + u * r.size.x) / TreeGen.ATLAS, (r.position.y + v * r.size.y) / TreeGen.ATLAS)

	## A branch spray: the card's u axis runs from the trunk (u = 0) to the tip along `dir`.
	func branch_card(start: Vector3, dir: Vector3, across: Vector3, length: float, width: float, cell: String, h: float, rnd: float) -> void:
		var tip := start + dir * length
		var p := [start - across * width * 0.5, tip - across * width * 0.5, tip + across * width * 0.5, start + across * width * 0.5]
		var uv := [_uv(cell, 0.0, 1.0), _uv(cell, 1.0, 1.0), _uv(cell, 1.0, 0.0), _uv(cell, 0.0, 0.0)]
		var n := []
		var col := []
		for k in 4:
			var q: Vector3 = p[k]
			var radial := Vector3(q.x, 0, q.z)
			var rl := radial.length()
			# Cone normal: out from the trunk and a little up.
			n.append((radial.normalized() * 1.0 + Vector3.UP * 0.45).normalized() if rl > 0.01 else Vector3.UP)
			var inner := 1.0 if k == 0 or k == 3 else 0.0
			col.append(Color(clampf(q.y / h, 0, 1), lerpf(1.0, 0.5, inner) * lerpf(0.8, 1.0, q.y / h), rnd))
		_quad(p, n, uv, col)

	## An upright card standing on `base`, facing sideways along `ax`.
	func upright_card(base: Vector3, ax: Vector3, height: float, width: float, cell: String, h: float) -> void:
		var p := [base - ax * width * 0.5, base + ax * width * 0.5, base + ax * width * 0.5 + Vector3.UP * height, base - ax * width * 0.5 + Vector3.UP * height]
		var uv := [_uv(cell, 0, 1), _uv(cell, 1, 1), _uv(cell, 1, 0), _uv(cell, 0, 0)]
		var n := []
		var col := []
		for k in 4:
			var q: Vector3 = p[k]
			n.append((Vector3(q.x, 0, q.z).normalized() + Vector3.UP * 0.5).normalized() if Vector2(q.x, q.z).length() > 0.01 else Vector3.UP)
			col.append(Color(clampf(q.y / h, 0, 1), 1.0, 0.3))
		_quad(p, n, uv, col)

	## A square foliage clump centred on `p`, spanning axes a and c; normals from the canopy ellipsoid.
	func clump_card(p: Vector3, a: Vector3, c: Vector3, size: float, cell: String, center: Vector3, radii: Vector3, h: float, depth: float) -> void:
		var hs := size * 0.5
		var q := [p - a * hs - c * hs, p + a * hs - c * hs, p + a * hs + c * hs, p - a * hs + c * hs]
		var uv := [_uv(cell, 0, 1), _uv(cell, 1, 1), _uv(cell, 1, 0), _uv(cell, 0, 0)]
		var n := []
		var col := []
		for k in 4:
			var e: Vector3 = (q[k] - center) / radii
			var en := Vector3(e.x / radii.x, e.y / radii.y, e.z / radii.z).normalized()
			n.append(en)
			# AO: inside and underneath the crown is darker.
			var ao := clampf(0.5 + 0.4 * depth + 0.15 * en.y, 0.4, 1.0)
			col.append(Color(clampf(q[k].y / h, 0, 1), ao, fmod(depth * 7.13, 1.0)))
		_quad(q, n, uv, col)

	func commit(mat: Material) -> ArrayMesh:
		# Bark and leaves in one surface (bark UVs are negative).
		var off := bv.size()
		for i in li:
			bi.append(i + off)
		bv.append_array(lv); bn.append_array(ln); bu.append_array(lu); bc.append_array(lc)
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = bv
		arr[Mesh.ARRAY_NORMAL] = bn
		arr[Mesh.ARRAY_TEX_UV] = bu
		# Per-vertex data goes in UV2, not COLOR (vertex colours don't reach MultiMesh instances
		# reliably on the Compatibility renderer): x = height, y = floor(random * 16) + AO.
		var uv2 := PackedVector2Array()
		uv2.resize(bc.size())
		for i in bc.size():
			var c := bc[i]
			uv2[i] = Vector2(c.r, floorf(clampf(c.b, 0.0, 0.999) * 16.0) + clampf(c.g, 0.0, 0.999))
		arr[Mesh.ARRAY_TEX_UV2] = uv2
		arr[Mesh.ARRAY_INDEX] = bi
		var m := ArrayMesh.new()
		m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		m.surface_set_material(0, mat)
		return m
