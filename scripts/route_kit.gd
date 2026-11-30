extends RefCounted
class_name RouteKit
## Scenery for the non-forest routes, built per road chunk (Road._build_chunk):
##  - City:   rows of buildings (procedural boxes, facade/window shader, lit windows at night) and a
##            taller skyline row behind.
##  - Coast:  the sea on the right (animated water shader with shore foam) below a rocky embankment
##            and beach; rocky slopes with sparse trees on the left.
##  - Desert: dunes, rocks and boulders, dead quiver trees, dry brush, and big sandstone mesas
##            on the horizon.
## Rocks / plants are Poly Haven models reduced for mobile (scripts/tools/env_bake.gd).

const SEA_Y := -4.6                 # absolute sea level on the coast route (road heights are kept above)
const PROPS := {
	"rock_face": "res://assets/env/rock_face_01/rock_face_01.res",
	"boulder": "res://assets/env/namaqualand_boulder_04/namaqualand_boulder_04.res",
	"rock": "res://assets/env/rock_07/rock_07.res",
	"pebble": "res://assets/env/rock_09/rock_09.res",
	"quiver": "res://assets/env/dead_quiver_trunk/dead_quiver_trunk.res",
	"branches": "res://assets/env/dry_branches_medium_01/dry_branches_medium_01.res",
}
static var _meshes := {}
static var building_mat: ShaderMaterial
static var sea_mat: ShaderMaterial
static var mesa_mat: StandardMaterial3D

static func _mesh(key: String) -> Mesh:
	if not _meshes.has(key):
		_meshes[key] = load(PROPS[key])
	return _meshes[key]

static func ensure_materials(night: bool, wet: bool) -> void:
	if building_mat == null:
		building_mat = ShaderMaterial.new()
		building_mat.shader = preload("res://shaders/building.gdshader")
		sea_mat = ShaderMaterial.new()
		sea_mat.shader = preload("res://shaders/sea.gdshader")
		mesa_mat = StandardMaterial3D.new()
		mesa_mat.vertex_color_use_as_albedo = true
		mesa_mat.roughness = 0.95
	building_mat.set_shader_parameter("night", 1.0 if night else 0.0)
	building_mat.set_shader_parameter("wet", 1.0 if wet else 0.0)

## Coast / desert keep the road closer to level (the sea sits at a fixed height).
static func height_scale(route: int) -> float:
	return [1.0, 0.25, 0.3, 0.75][route]

## Terrain height relative to the road surface for the non-forest routes.
static func terrain_offset(road: Road, route: int, s: float, d: float) -> float:
	var e := absf(d) - (Road.RAIL_D + 1.0)
	if e <= 0.0:
		return -0.05
	match route:
		Game.Route.CITY:
			# Kerb + sidewalk, then level ground for the buildings.
			return 0.16 if e > 0.6 else 0.16 * e / 0.6
		Game.Route.COAST:
			if d > 0.0:
				# Sea side: short verge, rocky embankment down to the beach, then the sea floor.
				var road_y := road.height_at(s)
				var beach := SEA_Y + 0.6 - 0.04 * maxf(e - 16.0, 0.0)
				var floor_y := maxf(beach, SEA_Y - 6.0)
				var t := smoothstep(3.0, 14.0, e)
				var rough := road.noise.get_noise_2d(s * 0.7, e) * 0.8 * t * (1.0 - smoothstep(14.0, 20.0, e))
				return lerpf(-0.3, floor_y - road_y, t) + rough
			# Land side: rocky slope rising into hills.
			var a := clampf((e - 2.0) / 40.0, 0.0, 1.0)
			return -0.4 * clampf(e / 2.0, 0.0, 1.0) + a * a * 26.0 + road.noise.get_noise_2d(s, d * 1.3) * 10.0 * a
		Game.Route.DESERT:
			# Soft dunes rolling away from the road.
			var a := clampf((e - 3.0) / 50.0, 0.0, 1.0)
			var dune := road.noise.get_noise_2d(s * 0.6, d * 0.9) * 7.0 + road.noise.get_noise_2d(s * 2.1 + 50.0, d * 2.3) * 1.6
			return -0.25 * clampf(e / 2.0, 0.0, 1.0) + a * (dune + 2.0)
	return 0.0

## Ground colour for the non-forest routes.
static func ground_color(route: int, d: float, h: float, nv: float, steep: float) -> Color:
	var e := absf(d) - Road.RAIL_D
	match route:
		Game.Route.CITY:
			if e < 7.5:
				return Color(0.46, 0.46, 0.45).lerp(Color(0.52, 0.51, 0.49), 0.5 + 0.5 * nv)
			return Color(0.3, 0.31, 0.32).lerp(Color(0.36, 0.36, 0.35), 0.5 + 0.5 * nv)
		Game.Route.COAST:
			if d > 0.0:
				var rock := Color(0.3, 0.28, 0.25).lerp(Color(0.4, 0.37, 0.32), 0.5 + 0.5 * nv)
				var sand := Color(0.62, 0.55, 0.42).lerp(Color(0.7, 0.63, 0.49), 0.5 + 0.5 * nv)
				var wet_sand := Color(0.5, 0.45, 0.36)
				if e < 3.0:
					return Color(0.42, 0.40, 0.33)
				var c := rock.lerp(sand, smoothstep(13.0, 18.0, e))
				return c.lerp(wet_sand, smoothstep(24.0, 30.0, e))
			var grass := Color(0.2, 0.28, 0.11).lerp(Color(0.33, 0.35, 0.17), 0.5 + 0.5 * nv)
			var cliff := Color(0.33, 0.3, 0.26).lerp(Color(0.42, 0.38, 0.32), 0.5 + 0.5 * nv)
			if e < 2.0:
				return Color(0.42, 0.40, 0.33)
			return grass.lerp(cliff, clampf(steep * 1.6, 0.0, 1.0))
		Game.Route.DESERT:
			if e < 2.0:
				return Color(0.55, 0.47, 0.37)
			var sand := Color(0.62, 0.45, 0.29).lerp(Color(0.7, 0.53, 0.35), 0.5 + 0.5 * nv)
			return sand.lerp(Color(0.52, 0.36, 0.23), clampf(steep * 1.4, 0.0, 1.0))
	return Color(0.4, 0.4, 0.4)

## Terrain columns (metres beyond the rail) for the open routes: out to the horizon.
static func terrain_columns(route: int) -> Array:
	var base := [Road.RAIL_D + 0.4, Road.RAIL_D + 2.0, Road.RAIL_D + 4.5, Road.RAIL_D + 9.0, Road.RAIL_D + 16.0, Road.RAIL_D + 24.0, Road.RAIL_D + 33.0, Road.RAIL_D + 45.0]
	if route == Game.Route.CITY:
		return base + [Road.RAIL_D + 70.0]
	return base + [Road.RAIL_D + 70.0, Road.RAIL_D + 110.0, Road.RAIL_D + 170.0, Road.RAIL_D + 260.0]

## Everything beside the road for one chunk.
static func build_chunk(road: Road, route: int, s0: float, s1: float, rng: RandomNumberGenerator, quality: int) -> Node3D:
	var root := Node3D.new()
	match route:
		Game.Route.CITY:
			root.add_child(_city(road, s0, s1, rng))
		Game.Route.COAST:
			root.add_child(_sea(road, s0, s1))
			_scatter(root, road, s0, s1, rng, [
				["rock_face", -1.0, 4.0, 30.0, 26.0, 0.6, 1.4],
				["boulder", -1.0, 3.0, 14.0, 16.0, 0.4, 1.0],
				["boulder", 1.0, 6.0, 15.0, 14.0, 0.5, 1.2],
				["rock_face", 1.0, 7.0, 13.0, 30.0, 0.5, 0.9],
				["rock", 1.0, 14.0, 26.0, 8.0, 3.0, 7.0],
			], quality)
			var rows := [
				[4.0, 14.0, 7.0, [["island_tree_02_LOD0", 0.9, 1.4], ["searsia_lucida_a_LOD0", 1.0, 1.6], ["tree_small_02_LOD0", 1.1, 1.6]]],
				[14.0, 40.0, 9.0, [["island_tree_02_LOD0", 1.1, 1.6], ["tree_small_02_LOD0", 1.3, 1.9]]],
			]
			root.add_child(Vegetation.build_chunk(road, s0, s1, rng, [0.55, 0.85, 1.0][quality], quality > 0,
					{"rows": rows, "sides": [-1.0], "undergrowth": false, "grass": true, "wall": false}))
		Game.Route.DESERT:
			_scatter(root, road, s0, s1, rng, [
				["boulder", 0.0, 6.0, 40.0, 24.0, 0.6, 1.8],
				["rock_face", 0.0, 20.0, 90.0, 55.0, 1.0, 2.6],
				["rock", 0.0, 2.0, 25.0, 10.0, 4.0, 10.0],
				["pebble", 0.0, 1.0, 8.0, 3.5, 6.0, 14.0],
				["quiver", 0.0, 6.0, 45.0, 26.0, 1.4, 2.6],
				["branches", 0.0, 1.5, 18.0, 6.0, 0.7, 1.4],
			], quality)
			root.add_child(_mesas(road, s0, s1, rng))
	return root

# ------------------------------------------------------------------ scattering

## rows: [prop, side (0 = both), e_min, e_max, spacing, scale_min, scale_max]
static func _scatter(root: Node3D, road: Road, s0: float, s1: float, rng: RandomNumberGenerator, rows: Array, quality: int) -> void:
	var dens: float = [0.5, 0.8, 1.0][quality]
	var per := {}
	for r in rows:
		var sides: Array = [-1.0, 1.0] if float(r[1]) == 0.0 else [float(r[1])]
		for side: float in sides:
			var spacing: float = float(r[4]) / dens
			var s := s0 + rng.randf() * spacing
			while s < s1:
				var e: float = rng.randf_range(r[2], r[3])
				var d: float = side * (Road.RAIL_D + e)
				var sc: float = rng.randf_range(r[5], r[6])
				var p := road.point(s, d, road.terrain_offset(s, d) - 0.12 * sc)
				var b := Basis(Vector3.UP, rng.randf() * TAU) * Basis(Vector3.RIGHT, rng.randf_range(-0.12, 0.12)) * Basis.from_scale(Vector3(sc, sc * rng.randf_range(0.8, 1.2), sc))
				if not per.has(r[0]):
					per[r[0]] = []
				per[r[0]].append(Transform3D(b, p))
				s += spacing * rng.randf_range(0.6, 1.4)
	for key in per:
		var xf: Array = per[key]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _mesh(key)
		mm.instance_count = xf.size()
		for i in xf.size():
			mm.set_instance_transform(i, xf[i])
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		var small: bool = key in ["pebble", "branches", "rock"]
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if small or quality == 0 else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		mmi.visibility_range_end = (90.0 if small else 600.0) * (0.7 if quality == 0 else 1.0)
		root.add_child(mmi)

# ------------------------------------------------------------------ city

## Rows of buildings: a street-front row (setback, varied widths and heights) and a taller row
## behind it for the skyline. One mesh per chunk; the facade shader draws floors and windows.
static func _city(road: Road, s0: float, s1: float, rng: RandomNumberGenerator) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for side: float in [-1.0, 1.0]:
		for row in [[9.0, 13.0, 12.0, 46.0, 14.0, 26.0], [34.0, 44.0, 30.0, 120.0, 18.0, 30.0]]:
			var s := s0 + rng.randf_range(0.0, 6.0)
			while s < s1:
				var w: float = rng.randf_range(row[4], row[5])
				var s_end := minf(s + w, s1 + 0.0)
				if s_end - s < 6.0:
					break
				var e: float = rng.randf_range(row[0], row[1])
				var depth := rng.randf_range(12.0, 24.0)
				var h := rng.randf_range(row[2], row[3])
				if rng.randf() < 0.12:
					h *= 1.6         # the odd tower
				var tint := Color.from_hsv(rng.randf_range(0.03, 0.12), rng.randf_range(0.05, 0.3), rng.randf_range(0.35, 0.8))
				if rng.randf() < 0.3:
					tint = Color.from_hsv(rng.randf_range(0.5, 0.62), rng.randf_range(0.1, 0.35), rng.randf_range(0.3, 0.55))   # glass tower
					tint.a = 0.99
				else:
					tint.a = rng.randf_range(0.0, 0.9)
				_box_along(st, road, s, s_end, side, Road.RAIL_D + e, Road.RAIL_D + e + depth, h, tint)
				s = s_end + rng.randf_range(2.0, 7.0)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = building_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	return mi

## A building following the road between s_a and s_b, from e_near to e_far, height h. Faces carry
## UVs in metres (x along the facade, y up) and the building's tint / seed in COLOR.
static func _box_along(st: SurfaceTool, road: Road, s_a: float, s_b: float, side: float, e_near: float, e_far: float, h: float, tint: Color) -> void:
	var base_y := road.terrain_offset((s_a + s_b) * 0.5, side * e_near) - 0.5
	var c := [road.point(s_a, side * e_near, base_y), road.point(s_b, side * e_near, base_y),
		road.point(s_b, side * e_far, base_y), road.point(s_a, side * e_far, base_y)]
	# Use one base height so the box is level.
	var y0 := minf(minf(c[0].y, c[1].y), minf(c[2].y, c[3].y))
	for i in 4:
		c[i].y = y0
	var up := Vector3.UP * (h + 0.5)
	var centre: Vector3 = (c[0] + c[1] + c[2] + c[3]) * 0.25
	st.set_color(tint)
	var u := 0.0
	for i in 4:
		var a: Vector3 = c[i]
		var b: Vector3 = c[(i + 1) % 4]
		var w := a.distance_to(b)
		var mid := (a + b) * 0.5 - centre
		var n := Vector3(mid.x, 0.0, mid.z).normalized()
		var quad := [[a, Vector2(u, 0)], [b, Vector2(u + w, 0)], [b + up, Vector2(u + w, h + 0.5)], [a + up, Vector2(u, h + 0.5)]]
		for k in [0, 2, 1, 0, 3, 2]:
			st.set_normal(n)
			st.set_uv(quad[k][1])
			st.add_vertex(quad[k][0])
		u += w
	# Roof (UV.y < 0 marks it for the shader).
	for k in [0, 1, 2, 0, 2, 3]:
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.0, -1.0))
		st.add_vertex(c[k] + up)

# ------------------------------------------------------------------ coast

static func _sea(road: Road, s0: float, s1: float) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cols := [Road.RAIL_D + 12.0, Road.RAIL_D + 40.0, Road.RAIL_D + 120.0, Road.RAIL_D + 350.0, Road.RAIL_D + 900.0]
	var steps := 5
	for i in steps:
		var sa := s0 + (s1 - s0) * i / steps
		var sb := s0 + (s1 - s0) * (i + 1) / steps
		for j in cols.size() - 1:
			var pa0 := road.point(sa, cols[j], 0.0)
			var pa1 := road.point(sa, cols[j + 1], 0.0)
			var pb0 := road.point(sb, cols[j], 0.0)
			var pb1 := road.point(sb, cols[j + 1], 0.0)
			for v in [[pa0, cols[j]], [pb1, cols[j + 1]], [pa1, cols[j + 1]], [pa0, cols[j]], [pb0, cols[j]], [pb1, cols[j + 1]]]:
				var p: Vector3 = v[0]
				p.y = SEA_Y
				st.set_normal(Vector3.UP)
				st.set_uv(Vector2(float(v[1]) - Road.RAIL_D, 0.0))
				st.add_vertex(p)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = sea_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi

# ------------------------------------------------------------------ desert

## Sandstone mesas / buttes far from the road (layered colour bands, flat tops, steep sides).
static func _mesas(road: Road, s0: float, s1: float, rng: RandomNumberGenerator) -> Node3D:
	var root := Node3D.new()
	if rng.randf() > 0.45:
		return root
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var side := -1.0 if rng.randf() < 0.5 else 1.0
	var s := rng.randf_range(s0, s1)
	var e := rng.randf_range(150.0, 260.0)
	var centre := road.point(s, side * (Road.RAIL_D + e), road.terrain_offset(s, side * (Road.RAIL_D + e)) - 2.0)
	var radius := rng.randf_range(25.0, 70.0)
	var height := rng.randf_range(22.0, 60.0)
	var n := 40
	var ring := []
	var ph := rng.randf() * 100.0
	var elong := rng.randf_range(1.3, 2.6)       # buttes are rarely round
	for k in n:
		var a := TAU * k / n
		var q := Vector2(cos(a), sin(a))
		var r := radius * (0.62 + 0.55 * road.noise.get_noise_2d(q.x * 25.0 + ph, q.y * 25.0) + 0.18 * road.noise.get_noise_2d(q.x * 90.0 + ph, q.y * 90.0) + 0.06 * road.noise.get_noise_2d(q.x * 300.0 + ph, q.y * 300.0))
		ring.append(Vector2(q.x * elong, q.y) * maxf(r, radius * 0.25))
	# Strata: each layer a slightly different colour and set back a little (ledges), the cap
	# rock harder (lighter) on top, a talus skirt at the foot.
	var bands := [Color(0.5, 0.29, 0.18), Color(0.6, 0.38, 0.24), Color(0.47, 0.27, 0.17), Color(0.58, 0.37, 0.24), Color(0.52, 0.32, 0.2), Color(0.66, 0.46, 0.31)]
	# Talus apron (wide, low slope) up to the cliff foot, then near-vertical strata to the cap rock.
	var levels := [-0.06, 0.08, 0.22, 0.34, 0.5, 0.66, 0.82, 0.95, 1.0]
	var setback := [1.75, 1.42, 1.12, 1.0, 0.98, 0.96, 0.95, 0.93, 0.9]
	for k in n:
		var a2: Vector2 = ring[k]
		var b2: Vector2 = ring[(k + 1) % n]
		for l in levels.size() - 1:
			var y_a: float = levels[l] * height
			var y_b: float = levels[l + 1] * height
			var ja: float = setback[l] * (1.0 + 0.04 * road.noise.get_noise_2d(k * 7.0 + l * 31.0, ph))
			var jb: float = setback[l + 1] * (1.0 + 0.04 * road.noise.get_noise_2d((k + 1) * 7.0 + (l + 1) * 31.0, ph))
			var p0 := centre + Vector3(a2.x * ja, y_a, a2.y * ja)
			var p1 := centre + Vector3(b2.x * ja, y_a, b2.y * ja)
			var p2 := centre + Vector3(b2.x * jb, y_b, b2.y * jb)
			var p3 := centre + Vector3(a2.x * jb, y_b, a2.y * jb)
			st.set_color(bands[l % bands.size()] if l > 0 else Color(0.6, 0.44, 0.3))
			for v in [p0, p2, p1, p0, p3, p2]:
				st.add_vertex(v)
		st.set_color(Color(0.62, 0.45, 0.3))
		var top := centre + Vector3(0, height * 1.01, 0)
		var jt: float = setback[setback.size() - 1]
		for v in [top, centre + Vector3(b2.x * jt, height, b2.y * jt), centre + Vector3(a2.x * jt, height, a2.y * jt)]:
			st.add_vertex(v)
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = road._mat_terrain
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mi)
	return root
