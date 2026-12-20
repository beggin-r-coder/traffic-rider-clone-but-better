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
	"nama_b2": "res://assets/env/namaqualand_boulder_02/namaqualand_boulder_02.res",
	"nama_b5": "res://assets/env/namaqualand_boulder_05/namaqualand_boulder_05.res",
	"nama_rocks": "res://assets/env/namaqualand_rocks_01/namaqualand_rocks_01.res",
	"nama_stones": "res://assets/env/namaqualand_stones_01/namaqualand_stones_01.res",
	"nama_cliff": "res://assets/env/namaqualand_cliff_01/namaqualand_cliff_01.res",
	"coast_reef": "res://assets/env/coast_rocks_01/coast_rocks_01.res",
	"coast_stack": "res://assets/env/coast_rocks_03/coast_rocks_03.res",
	"coast_cliff": "res://assets/env/coastal_cliff_01/coastal_cliff_01.res",
	"rock_face": "res://assets/env/rock_face_01/rock_face_01.res",
	"boulder": "res://assets/env/namaqualand_boulder_04/namaqualand_boulder_04.res",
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

static var kit_mat: ShaderMaterial
static var _kit: Array = []          # catalogue entries {path, w, d, h, src} + "mesh"
static var _kit_seq := {}            # side -> {"s": next free s, "items": [[s_centre, idx, rot, e]]}
static var _neon_mats: Array = []

static func _load_kit() -> void:
	if not _kit.is_empty() or not FileAccess.file_exists("res://assets/city/catalogue_cy.json"):
		return
	for src in ["cy", "hk"]:
		var arr = JSON.parse_string(FileAccess.get_file_as_string("res://assets/city/catalogue_%s.json" % src))
		for e in arr:
			if ResourceLoader.exists(e["path"]):
				e["mesh"] = load(e["path"])
				_kit.append(e)
	kit_mat = ShaderMaterial.new()
	kit_mat.shader = preload("res://shaders/city_kit.gdshader")
	kit_mat.set_shader_parameter("hk_tex", load("res://assets/city/hk_array.png"))
	kit_mat.set_shader_parameter("cy_tex", load("res://assets/city/cy_array.png"))
	for c in NEON_COLS:
		var m := StandardMaterial3D.new()
		m.albedo_color = c * 0.3
		m.emission_enabled = true
		m.emission = c
		m.emission_energy_multiplier = 2.5
		_neon_mats.append(m)

static func ensure_materials(night: bool, wet: bool) -> void:
	_load_kit()
	if kit_mat:
		kit_mat.set_shader_parameter("neon", 1.9 if (night or wet) else 0.45)
		kit_mat.set_shader_parameter("windows", 1.3 if night else (0.25 if wet else 0.0))
		kit_mat.set_shader_parameter("wet", 1.0 if wet else 0.0)
		for m in _neon_mats:
			(m as StandardMaterial3D).emission_energy_multiplier = 3.8 if (night or wet) else 1.2
	if building_mat == null:
		building_mat = ShaderMaterial.new()
		building_mat.shader = preload("res://shaders/building.gdshader")
		for k in 3:
			var nm: String = ["brick_wall_02", "concrete_tile_facade", "concrete_wall_007"][k]
			building_mat.set_shader_parameter("fac%d" % k, load(TEX + nm + "_diff.jpg"))
			building_mat.set_shader_parameter("mean%d" % k, MEANS[nm])
		sea_mat = ShaderMaterial.new()
		sea_mat.shader = preload("res://shaders/sea.gdshader")
		mesa_mat = StandardMaterial3D.new()
		mesa_mat.vertex_color_use_as_albedo = true
		mesa_mat.roughness = 0.95
	building_mat.set_shader_parameter("night", 1.0 if night else 0.0)
	building_mat.set_shader_parameter("wet", 1.0 if wet else 0.0)

static var _snow_meshes := {}

## A copy of a prop mesh whose materials settle snow on upward-facing surfaces.
static func _snow_mesh(key: String) -> Mesh:
	if _snow_meshes.has(key):
		return _snow_meshes[key]
	var src := _mesh(key)
	var out := (src as ArrayMesh).duplicate() as ArrayMesh
	for si in out.get_surface_count():
		var m := src.surface_get_material(si) as StandardMaterial3D
		var sm := ShaderMaterial.new()
		sm.shader = preload("res://shaders/rock_snow.gdshader")
		if m:
			sm.set_shader_parameter("albedo_tex", m.albedo_texture)
			sm.set_shader_parameter("normal_tex", m.normal_texture)
		out.surface_set_material(si, sm)
	_snow_meshes[key] = out
	return out

## Grass colour per route: green (forest), sun-bleached (coast), dry golden (desert).
static func apply_tints(route: int) -> void:
	Vegetation.ensure_loaded()
	var g: Color = [Color(1, 1, 1), Color(1.0, 1.0, 1.0), Color(1.08, 1.0, 0.72), Color(1.45, 1.05, 0.5), Color(1, 1, 1)][route]
	Vegetation.grass_material.set_shader_parameter("tint", g)
	if route == Game.Route.SNOW:
		Vegetation.set_tint(Color(0.55, 0.66, 0.68))    # dark, cold winter firs

## Coast / desert keep the road closer to level (the sea sits at a fixed height).
static func height_scale(route: int) -> float:
	return [1.0, 0.25, 0.3, 0.75, 0.9][route]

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
		Game.Route.SNOW:
			# Ploughed snowbank along the rail, then mountain slopes on both sides.
			var bank := 0.55 * smoothstep(0.3, 1.6, e) * (1.0 - smoothstep(2.5, 5.0, e))
			var a := clampf((e - 4.0) / 60.0, 0.0, 1.0)
			return bank - 0.2 * clampf(e / 1.5, 0.0, 1.0) + a * a * 34.0 + road.noise.get_noise_2d(s * 0.8, d * 1.2) * 12.0 * a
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
				var sw := Color(0.33, 0.33, 0.32).lerp(Color(0.39, 0.38, 0.36), 0.5 + 0.5 * nv)
				sw.a = 0.0
				return sw
			var pl := Color(0.3, 0.31, 0.32).lerp(Color(0.36, 0.36, 0.35), 0.5 + 0.5 * nv)
			pl.a = 1.0
			return pl
		Game.Route.COAST:
			if d > 0.0:
				var rock := Color(0.3, 0.28, 0.25).lerp(Color(0.4, 0.37, 0.32), 0.5 + 0.5 * nv)
				var sand := Color(0.62, 0.55, 0.42).lerp(Color(0.7, 0.63, 0.49), 0.5 + 0.5 * nv)
				var wet_sand := Color(0.5, 0.45, 0.36)
				if e < 3.0:
					return Color(0.42, 0.40, 0.33, 0.0)
				var c := rock.lerp(sand, smoothstep(13.0, 18.0, e))
				c = c.lerp(wet_sand, smoothstep(24.0, 30.0, e))
				c.a = smoothstep(12.0, 16.0, e)          # beach sand texture
				return c
			var grass := Color(0.2, 0.28, 0.11).lerp(Color(0.33, 0.35, 0.17), 0.5 + 0.5 * nv)
			var cliff := Color(0.33, 0.3, 0.26).lerp(Color(0.42, 0.38, 0.32), 0.5 + 0.5 * nv)
			if e < 2.0:
				return Color(0.42, 0.40, 0.33, 0.0)
			var g := grass.lerp(cliff, clampf(steep * 1.6, 0.0, 1.0))
			g.a = 0.0
			return g
		Game.Route.DESERT:
			if e < 2.0:
				return Color(0.55, 0.47, 0.37, 1.0)       # gravel shoulder (tex_b)
			var sand := Color(0.62, 0.45, 0.29).lerp(Color(0.7, 0.53, 0.35), 0.5 + 0.5 * nv)
			var ds := sand.lerp(Color(0.52, 0.36, 0.23), clampf(steep * 1.4, 0.0, 1.0))
			ds.a = 0.0
			return ds
		Game.Route.SNOW:
			if e < 1.4:
				return Color(0.5, 0.5, 0.52, 1.0)          # grey slush by the rail
			var snow := Color(0.84, 0.87, 0.92).lerp(Color(0.9, 0.92, 0.96), 0.5 + 0.5 * nv)
			var sn := snow.lerp(Color(0.32, 0.32, 0.34), clampf((steep - 0.45) * 2.5, 0.0, 1.0))
			sn.a = 0.0
			return sn
	return Color(0.4, 0.4, 0.4)

const TEX := "res://assets/env/tex/"
const MEANS := {
	"aerial_grass_rock": Vector3(0.1726, 0.1224, 0.0242), "aerial_rocks_02": Vector3(0.1740, 0.1221, 0.0496),
	"aerial_sand": Vector3(0.3588, 0.2670, 0.2275), "brick_wall_02": Vector3(0.3953, 0.3101, 0.2107),
	"cliff_side": Vector3(0.2155, 0.0901, 0.0304), "coast_sand_01": Vector3(0.2313, 0.1758, 0.1092),
	"concrete_pavers": Vector3(0.1409, 0.1144, 0.0878), "concrete_tile_facade": Vector3(0.0344, 0.0357, 0.0428),
	"concrete_wall_007": Vector3(0.2626, 0.2284, 0.1587),
}

## Textured terrain material for a route: [flat A, flat B, steep] textures with scales (m).
static func terrain_material(route: int) -> ShaderMaterial:
	var cfg: Array = {
		Game.Route.CITY: [["concrete_pavers", 2.4], ["concrete_pavers", 5.0], ["concrete_wall_007", 4.0]],
		Game.Route.COAST: [["coast_land_rocks_01", 9.0], ["coast_sand_01", 5.0], ["coast_sand_rocks_02", 8.0]],
		Game.Route.DESERT: [["gravelly_sand", 6.0], ["dry_ground_rocks", 4.0], ["rock_face", 11.0]],
		Game.Route.SNOW: [["snow_field_aerial", 11.0], ["snow_02", 3.5], ["rock_face_03", 10.0]],
	}[route]
	var m := ShaderMaterial.new()
	m.shader = preload("res://shaders/terrain_tex.gdshader")
	for k in 3:
		var nm: String = cfg[k][0]
		var slot: String = ["a", "b", "s"][k]
		m.set_shader_parameter("tex_" + slot, load(TEX + nm + "_diff.jpg"))
		m.set_shader_parameter("nor_" + slot, load(TEX + nm + "_nor.jpg"))
		m.set_shader_parameter("mean_" + slot, MEANS.get(nm, Vector3(0.3, 0.3, 0.3)))   # unused: the shader reads the 1x1 mip
		m.set_shader_parameter("scale_" + slot, cfg[k][1])
	return m

## Terrain columns (metres beyond the rail) for the open routes: out to the horizon.
static func terrain_columns(route: int) -> Array:
	var base := [Road.RAIL_D + 0.4, Road.RAIL_D + 2.0, Road.RAIL_D + 4.5, Road.RAIL_D + 9.0, Road.RAIL_D + 16.0, Road.RAIL_D + 24.0, Road.RAIL_D + 33.0, Road.RAIL_D + 45.0]
	if route == Game.Route.CITY:
		return base + [Road.RAIL_D + 70.0, Road.RAIL_D + 130.0, Road.RAIL_D + 220.0]
	return base + [Road.RAIL_D + 70.0, Road.RAIL_D + 110.0, Road.RAIL_D + 170.0, Road.RAIL_D + 260.0]

## Everything beside the road for one chunk.
static func build_chunk(road: Road, route: int, s0: float, s1: float, rng: RandomNumberGenerator, quality: int) -> Node3D:
	var root := Node3D.new()
	match route:
		Game.Route.CITY:
			if _kit.is_empty():
				root.add_child(_city(road, s0, s1, rng))
			else:
				root.add_child(_city_kit(road, s0, s1))
			# Street trees along the sidewalks.
			root.add_child(Vegetation.build_chunk(road, s0, s1, rng, 1.0, quality > 0,
					{"rows": [[3.4, 4.6, 13.0, [["tree_small_02_LOD0", 1.0, 1.25], ["searsia_lucida_a_LOD0", 1.1, 1.4]]]],
					"undergrowth": false, "grass": false, "wall": false}))
		Game.Route.COAST:
			root.add_child(_sea(road, s0, s1))
			_scatter(root, road, s0, s1, rng, [
				["rock_face", -1.0, 4.0, 30.0, 26.0, 0.6, 1.4],
				["boulder", -1.0, 3.0, 14.0, 16.0, 0.4, 1.0],
				["coast_stack", 1.0, 7.0, 14.0, 40.0, 0.12, 0.22],
				["nama_b2", 1.0, 6.0, 15.0, 16.0, 0.6, 1.3],
				["nama_stones", 1.0, 14.0, 28.0, 6.0, 1.5, 3.0],
			], quality)
			var rows := [
				[3.0, 10.0, 4.0, [["island_tree_02_LOD0", 0.9, 1.4], ["searsia_lucida_a_LOD0", 1.0, 1.6], ["tree_small_02_LOD0", 1.1, 1.6], ["pine_sapling_small_a", 2.5, 4.0]]],
				[10.0, 30.0, 4.5, [["island_tree_02_LOD0", 1.1, 1.7], ["tree_small_02_LOD0", 1.3, 1.9], ["searsia_lucida_a_LOD0", 1.3, 1.8]]],
				[30.0, 60.0, 6.0, [["island_tree_02_LOD0", 1.3, 1.9], ["tree_small_02_LOD0", 1.5, 2.1]]],
				# Shrubs scattered over the hillside so it never reads as bare ground.
				[6.0, 55.0, 3.2, [["searsia_lucida_a_LOD0", 0.6, 1.0], ["searsia_lucida_a_LOD0", 0.8, 1.3]]],
			]
			root.add_child(Vegetation.build_chunk(road, s0, s1, rng, [0.55, 0.85, 1.0][quality], quality > 0,
					{"rows": rows, "sides": [-1.0], "undergrowth": true, "grass": true, "wall": false}))
			# Beach grass on the embankment and rocks standing in the surf.
			root.add_child(Vegetation.build_chunk(road, s0, s1, rng, [0.55, 0.85, 1.0][quality], false,
					{"rows": [], "sides": [1.0], "undergrowth": false, "grass": true, "wall": false}))
			# Smugglers' Cove scans: rock stacks and reefs in the surf, a sea cliff headland now and then.
			_scatter(root, road, s0, s1, rng, [["coast_stack", 1.0, 30.0, 80.0, 38.0, 0.25, 0.6]], quality, RouteKit.SEA_Y - 0.8)
			_scatter(root, road, s0, s1, rng, [["coast_reef", 1.0, 40.0, 110.0, 70.0, 0.18, 0.35]], quality, RouteKit.SEA_Y - 0.5)
			if rng.randf() < 0.3:
				_scatter(root, road, s0, s1, rng, [["coast_cliff", 1.0, 120.0, 260.0, 999.0, 0.6, 1.2]], quality, RouteKit.SEA_Y - 1.0)
		Game.Route.DESERT:
			# Namaqualand (South African desert) scans: boulders, rock piles, stones, cliffs.
			_scatter(root, road, s0, s1, rng, [
				["boulder", 0.0, 6.0, 60.0, 22.0, 0.5, 1.8],
				["nama_b2", 0.0, 4.0, 50.0, 16.0, 0.6, 1.8],
				["nama_b5", 0.0, 2.5, 35.0, 12.0, 0.7, 2.2],
				["nama_cliff", 0.0, 22.0, 120.0, 34.0, 0.8, 2.4],
				["nama_rocks", 0.0, 1.5, 25.0, 6.0, 1.5, 3.5],
				["nama_stones", 0.0, 1.0, 14.0, 3.0, 1.2, 2.8],
				["quiver", 0.0, 6.0, 60.0, 14.0, 1.4, 2.8],
				["branches", 0.0, 1.5, 22.0, 4.0, 0.7, 1.5],
			], quality)
			root.add_child(_mesas(road, s0, s1, rng))
			# Dry grass tufts on the verges.
			root.add_child(Vegetation.build_chunk(road, s0, s1, rng, [0.45, 0.7, 0.85][quality], false,
					{"rows": [], "undergrowth": false, "grass": true, "wall": false}))
			root.add_child(_poles(road, s0, s1))
		Game.Route.SNOW:
			# Snowy fir forest on the slopes, snow-capped rock outcrops.
			var rows := [
				[3.5, 9.0, 3.2, [["fir_sapling_a", 2.6, 4.6], ["pine_sapling_small_a", 2.5, 4.2], ["fir_tree_01_a_LOD0", 0.6, 0.9]]],
				[9.0, 22.0, 3.4, [["fir_tree_01_a_LOD0", 0.75, 1.05], ["fir_tree_01_b_LOD0", 0.8, 1.15], ["fir_tree_01_c_LOD0", 0.8, 1.1]]],
				[22.0, 60.0, 4.2, [["fir_tree_01_a_LOD0", 0.9, 1.3], ["fir_tree_01_b_LOD0", 1.0, 1.35], ["fir_tree_01_c_LOD0", 0.95, 1.3]]],
			]
			root.add_child(Vegetation.build_chunk(road, s0, s1, rng, [0.55, 0.85, 1.0][quality], quality > 0,
					{"rows": rows, "undergrowth": false, "grass": false, "wall": false}))
			_scatter(root, road, s0, s1, rng, [
				["rock_face", 0.0, 8.0, 60.0, 30.0, 0.7, 1.8],
				["nama_b2", 0.0, 4.0, 30.0, 18.0, 0.6, 1.6],
				["boulder", 0.0, 5.0, 40.0, 22.0, 0.5, 1.4],
			], quality, INF, true)
	return root

# ------------------------------------------------------------------ scattering

## Scans with an open back: key -> extra yaw (radians) that turns the photographed face to +Z.
static var FACING_SCANS := {"nama_cliff": 0.0}

## rows: [prop, side (0 = both), e_min, e_max, spacing, scale_min, scale_max]
static func _scatter(root: Node3D, road: Road, s0: float, s1: float, rng: RandomNumberGenerator, rows: Array, quality: int, abs_y: float = INF, snowy: bool = false) -> void:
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
				if abs_y != INF:
					p.y = abs_y
				var yaw := rng.randf() * TAU
				if Game.has_flag("cliffyaw"):
					FACING_SCANS["nama_cliff"] = float(Game.flag("cliffyaw", "0"))
				if r[0] in FACING_SCANS:
					# One-sided scans (only photographed from the front): turn the front towards the
					# road, +-35 degrees, or their open backs read as floating shards.
					var to_road := Vector3(-side, 0.0, 0.0)
					to_road = road.basis_at(s) * to_road
					yaw = atan2(to_road.x, to_road.z) + float(FACING_SCANS[r[0]]) + rng.randf_range(-0.6, 0.6)
				var b := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, rng.randf_range(-0.12, 0.12)) * Basis.from_scale(Vector3(sc, sc * rng.randf_range(0.8, 1.2), sc))
				if not per.has(r[0]):
					per[r[0]] = []
				per[r[0]].append(Transform3D(b, p))
				s += spacing * rng.randf_range(0.6, 1.4)
	for key in per:
		var xf: Array = per[key]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _snow_mesh(key) if snowy else _mesh(key)
		mm.instance_count = xf.size()
		for i in xf.size():
			mm.set_instance_transform(i, xf[i])
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		var small: bool = key in ["pebble", "branches", "rock", "nama_stones", "nama_rocks"]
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
	# Rooftop clutter: AC units / lift housings / water tanks (roof-coloured boxes).
	var r := RandomNumberGenerator.new()
	r.seed = hash(Vector2(s_a, side))
	for k in r.randi_range(1, 4):
		var u0 := r.randf_range(0.15, 0.75)
		var v0 := r.randf_range(0.15, 0.75)
		var bw := r.randf_range(1.5, 5.0)
		var bd := r.randf_range(1.5, 4.0)
		var bh := r.randf_range(1.0, 3.5)
		var o: Vector3 = c[0].lerp(c[1], u0).lerp(c[3].lerp(c[2], u0), v0) + up
		var ax: Vector3 = (c[1] - c[0]).normalized()
		var az: Vector3 = (c[3] - c[0]).normalized()
		_roof_box(st, o, ax * bw, az * bd, bh)

static func _roof_box(st: SurfaceTool, o: Vector3, ax: Vector3, az: Vector3, h: float) -> void:
	var p := [o, o + ax, o + ax + az, o + az]
	var up := Vector3.UP * h
	var centre: Vector3 = o + (ax + az) * 0.5
	for i in 4:
		var a: Vector3 = p[i]
		var b: Vector3 = p[(i + 1) % 4]
		var mid := (a + b) * 0.5 - centre
		var n := Vector3(mid.x, 0.0, mid.z).normalized()
		for v in [a, b + up, b, a, a + up, b + up]:
			st.set_normal(n)
			st.set_uv(Vector2(0.0, -1.0))
			st.add_vertex(v)
	for k in [0, 1, 2, 0, 2, 3]:
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.0, -1.0))
		st.add_vertex(p[k] + up)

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

# ------------------------------------------------------------------ desert power line

const POLE_STEP := 48.0
static var _pole_mesh: Mesh
static var _pole_mat: StandardMaterial3D
static var _wire_mat: StandardMaterial3D

## Wooden telephone / power poles along the left verge with sagging wires between them. Pole k
## stands at s = k * POLE_STEP; each chunk draws its poles and the spans that start in it.
static func _poles(road: Road, s0: float, s1: float) -> Node3D:
	var root := Node3D.new()
	if _pole_mesh == null:
		var b := Props.Builder.new()
		_pole_mat = StandardMaterial3D.new()
		_pole_mat.albedo_color = Color(0.33, 0.25, 0.18)
		_pole_mat.roughness = 0.9
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.11
		cyl.bottom_radius = 0.15
		cyl.height = 9.0
		cyl.radial_segments = 8
		b.add(cyl, Transform3D(Basis(), Vector3(0, 4.5, 0)), _pole_mat)
		var arm := BoxMesh.new()
		arm.size = Vector3(2.2, 0.12, 0.12)
		b.add(arm, Transform3D(Basis(), Vector3(0, 8.4, 0)), _pole_mat)
		var ins := CylinderMesh.new()
		ins.top_radius = 0.04
		ins.bottom_radius = 0.05
		ins.height = 0.18
		var ins_mat := StandardMaterial3D.new()
		ins_mat.albedo_color = Color(0.55, 0.6, 0.55)
		for x in [-0.95, -0.35, 0.35, 0.95]:
			b.add(ins, Transform3D(Basis(), Vector3(x, 8.55, 0)), ins_mat)
		_pole_mesh = b.commit() if b.has_method("commit") else null
		_wire_mat = StandardMaterial3D.new()
		_wire_mat.albedo_color = Color(0.08, 0.08, 0.08)
		_wire_mat.roughness = 0.6
	var d := -(Road.RAIL_D + 6.0)
	var k0 := int(ceil(s0 / POLE_STEP))
	var k1 := int(floor((s1 - 0.001) / POLE_STEP))
	var xfs: Array[Transform3D] = []
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in range(k0, k1 + 1):
		var s := k * POLE_STEP
		var p := road.point(s, d, road.terrain_offset(s, d) - 0.3)
		var basis := Basis(Vector3.UP, road.yaw_at(s))
		xfs.append(Transform3D(basis, p))
		# Wires to the next pole (catenary-ish sag), 4 conductors.
		var s2 := s + POLE_STEP
		var p2 := road.point(s2, d, road.terrain_offset(s2, d) - 0.3)
		var basis2 := Basis(Vector3.UP, road.yaw_at(s2))
		for x in [-0.95, -0.35, 0.35, 0.95]:
			var a := p + basis * Vector3(x, 8.62, 0)
			var bb := p2 + basis2 * Vector3(x, 8.62, 0)
			_wire(st, a, bb, 0.9, 0.012)
	if not xfs.is_empty() and _pole_mesh:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _pole_mesh
		mm.instance_count = xfs.size()
		for i in xfs.size():
			mm.set_instance_transform(i, xfs[i])
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		root.add_child(mmi)
	var wmi := MeshInstance3D.new()
	wmi.mesh = st.commit()
	wmi.material_override = _wire_mat
	wmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(wmi)
	return root

## A thin wire from a to b sagging by `sag` metres in the middle (flat ribbon facing up/side).
static func _wire(st: SurfaceTool, a: Vector3, b: Vector3, sag: float, r: float) -> void:
	var n := 8
	var prev := a
	for i in range(1, n + 1):
		var t := float(i) / n
		var p := a.lerp(b, t) + Vector3.DOWN * sag * 4.0 * t * (1.0 - t)
		var dir := (p - prev).normalized()
		var side := dir.cross(Vector3.UP).normalized() * r
		var up := Vector3.UP * r
		for off in [side, up]:
			for v in [prev - off, p + off, prev + off, prev - off, p - off, p + off]:
				st.set_normal(Vector3.UP)
				st.add_vertex(v)
		prev = p

# ------------------------------------------------------------------ sign gantries (all routes)

const GANTRY_STEP := 900.0
const PLACES := [
	["Pine Hollow", "Ridgeway", "North Lakes"],
	["Downtown", "Harbor District", "Airport"],
	["Bay Point", "Lighthouse Rd", "Marina"],
	["Red Mesa", "Dry Springs", "Canyon Jct"],
	["Frost Pass", "Alder Ridge", "Summit Lodge"],
]
static var _gantry_mat: StandardMaterial3D
static var _sign_mat: StandardMaterial3D

## Overhead steel gantry with green direction signs, every GANTRY_STEP metres.
static func gantry(road: Road, route: int, s0: float, s1: float) -> Node3D:
	var k := int(ceil((s0 - GANTRY_STEP * 0.5) / GANTRY_STEP))
	var s := (k + 0.5) * GANTRY_STEP
	if s < s0 or s >= s1 or s < 400.0:
		return null
	if _gantry_mat == null:
		_gantry_mat = StandardMaterial3D.new()
		_gantry_mat.albedo_color = Color(0.6, 0.62, 0.64)
		_gantry_mat.metallic = 0.6
		_gantry_mat.roughness = 0.45
		_sign_mat = StandardMaterial3D.new()
		_sign_mat.albedo_color = Color(0.02, 0.33, 0.16)
		_sign_mat.roughness = 0.5
	var root := Node3D.new()
	var t := road.xform(s, 0.0)
	root.transform = t
	var span := (Road.RAIL_D + 0.8) * 2.0
	var b := Props.Builder.new()
	for side in [-1.0, 1.0]:
		var post := BoxMesh.new()
		post.size = Vector3(0.35, 7.2, 0.35)
		b.add(post, Transform3D(Basis(), Vector3(side * span * 0.5, 3.6, 0)), _gantry_mat)
	for y in [6.4, 7.1]:
		var beam := BoxMesh.new()
		beam.size = Vector3(span, 0.18, 0.18)
		b.add(beam, Transform3D(Basis(), Vector3(0, y, 0)), _gantry_mat)
	var names: Array = PLACES[route]
	var lanes := [-5.4, 0.0, 5.4]
	for i in 3:
		var panel := BoxMesh.new()
		panel.size = Vector3(4.6, 1.9, 0.12)
		b.add(panel, Transform3D(Basis(), Vector3(lanes[i], 5.6, 0.2)), _sign_mat)
	var mi := MeshInstance3D.new()
	mi.mesh = b.commit()
	root.add_child(mi)
	for i in 3:
		var lbl := Label3D.new()
		lbl.text = "%s\n%s" % [String(names[i]).to_upper(), ["↖  EXIT %d" % (k % 40 + 10), "↑  %d km" % (k * 3 % 60 + 12), "%d km  ↗" % (k * 7 % 80 + 20)][i]]
		lbl.font = preload("res://assets/fonts/Inter-SemiBold.otf")
		lbl.font_size = 64
		lbl.pixel_size = 0.0075
		lbl.outline_size = 0
		lbl.modulate = Color(0.95, 0.97, 0.95)
		lbl.position = Vector3(lanes[i], 5.6, 0.27)
		# Label3D faces local +Z = back down the road, towards the approaching rider.
		lbl.double_sided = false
		root.add_child(lbl)
	return root

# ------------------------------------------------------------------ city kit placement

const NEON_COLS := [Color(1.0, 0.15, 0.55), Color(0.1, 0.85, 1.0), Color(1.0, 0.75, 0.1), Color(0.6, 0.3, 1.0), Color(0.2, 1.0, 0.5)]
const SIGN_WORDS := ["KAIJU COLA", "NEON NOODLE", "VOLTEX", "HOTEL LUNA", "RAMEN 24H", "PIXEL CAFE", "ARCADE", "SYNTHWAVE",
	"NOVA TECH", "KITSUNE", "ORBITAL", "SKYLINE", "LUMEN", "BAR", "OPEN", "SUSHI", "HOTEL", "NOODLES", "KARAOKE", "24/7"]

## Buildings along both sides, placed one after another along the road (deterministic: the same
## road gives the same street). Front row faces the sidewalk; a row of towers behind.
static func _kit_items(road: Road, side: float, row: int, up_to: float) -> Array:
	var key := side * 10.0 + row
	if not _kit_seq.has(key):
		_kit_seq[key] = {"s": -30.0 + row * 17.0, "items": [], "rng": RandomNumberGenerator.new()}
		(_kit_seq[key]["rng"] as RandomNumberGenerator).seed = hash(Vector3(road.rng.seed, side, row))
	var q: Dictionary = _kit_seq[key]
	var r: RandomNumberGenerator = q["rng"]
	while float(q["s"]) < up_to:
		var idx := r.randi() % _kit.size()
		var e: Dictionary = _kit[idx]
		if row == 1 and float(e["h"]) < 70.0:
			idx = r.randi() % _kit.size()
			e = _kit[idx]
		var w: float = e["w"]
		var d: float = e["d"]
		# Placement frame: local X = across the road (+X = right of the road), local Z = along it.
		# Turn the building so its most complete facade faces the road (buildings cut out of a block
		# have open backs); among near-equal faces prefer the shallower depth.
		var faces: Array = e.get("faces", [1.0, 1.0, 1.0, 1.0])
		var dirs := [Vector3.RIGHT, Vector3.LEFT, Vector3.BACK, Vector3.FORWARD]
		var to_road := Vector3(-side, 0, 0)
		var best := -1.0
		var rot := 0
		for qt in 4:
			var rb := Basis(Vector3.UP, PI * 0.5 * qt)
			var score := 0.0
			for k in 4:
				if (rb * (dirs[k] as Vector3)).dot(to_road) > 0.9:
					score = float(faces[k])
			var dep := w if qt % 2 == 0 else d
			score *= 1.0 - 0.15 * clampf(dep / 80.0, 0.0, 1.0)
			if score > best:
				best = score
				rot = qt
		var along := d if rot % 2 == 0 else w
		var depth := w if rot % 2 == 0 else d
		if row == 0 and depth > 75.0:
			q["s"] = float(q["s"]) + 4.0
			continue
		var e_off := Road.RAIL_D + 7.0 + depth * 0.5
		if row == 1:
			e_off = Road.RAIL_D + 7.0 + 80.0 + depth * 0.5 + r.randf_range(0.0, 40.0)
		var sc := float(q["s"]) + along * 0.5
		(q["items"] as Array).append([sc, idx, rot, e_off, along, depth, r.randi()])
		q["s"] = float(q["s"]) + along + r.randf_range(0.3, 2.0)   # near-continuous street wall
	return q["items"]

static func _city_kit(road: Road, s0: float, s1: float) -> Node3D:
	var root := Node3D.new()
	var panels := SurfaceTool.new()
	panels.begin(Mesh.PRIMITIVE_TRIANGLES)
	for side: float in [-1.0, 1.0]:
		for row in [0, 1]:
			for it in _kit_items(road, side, row, s1 + 200.0):
				var sc: float = it[0]
				if sc < s0 or sc >= s1:
					continue
				var e: Dictionary = _kit[it[1]]
				var d: float = side * float(it[3])
				# Lowest road height under the building's length, minus a margin: never floats on a slope.
				var half: float = float(it[4]) * 0.5
				var hmin := minf(road.height_at(sc - half), minf(road.height_at(sc), road.height_at(sc + half)))
				var p := road.point(sc, d, 0.0)
				p.y = hmin - 0.8
				var yaw := road.yaw_at(sc)
				var basis := Basis(Vector3.UP, -yaw) * Basis(Vector3.UP, PI * 0.5 * int(it[2]))
				var mi := MeshInstance3D.new()
				mi.mesh = e["mesh"]
				mi.material_override = kit_mat
				mi.transform = Transform3D(basis, p)
				mi.visibility_range_end = 700.0 if row == 0 else 1100.0
				root.add_child(mi)
				_close_open_sides(panels, e, mi.transform)
				if row == 0:
					_neon_dress(root, road, sc, side, float(it[3]) - float(it[5]) * 0.5, float(it[4]), int(it[6]))
	var pm := MeshInstance3D.new()
	pm.mesh = panels.commit()
	pm.material_override = building_mat
	root.add_child(pm)
	return root

## Buildings cut out of a packed block have open (never modelled) sides. Close every side whose
## finished facade covers less than ~45% of it with a wall panel (procedural facade: floors,
## windows, lit at night), set just inside the footprint so real facade detail stays in front.
static func _close_open_sides(st: SurfaceTool, e: Dictionary, xf: Transform3D) -> void:
	var w: float = e["w"]
	var d: float = e["d"]
	var h: float = e["h"]
	var faces: Array = e.get("faces", [1.0, 1.0, 1.0, 1.0])
	var hw := w * 0.5 - 0.35
	var hd := d * 0.5 - 0.35
	var tint := Color(0.42, 0.42, 0.44, fmod(absf(w * 7.31 + d * 3.17), 0.9))
	for k in 4:
		var side_len := d if k < 2 else w
		var cov := float(faces[k]) / maxf(side_len * h, 1.0)
		if cov >= 0.45:
			continue
		var top := h * (0.97 if cov < 0.15 else 0.85)
		var a: Vector3
		var b: Vector3
		match k:
			0:
				a = Vector3(hw, 0, -hd); b = Vector3(hw, 0, hd)
			1:
				a = Vector3(-hw, 0, hd); b = Vector3(-hw, 0, -hd)
			2:
				a = Vector3(hw, 0, hd); b = Vector3(-hw, 0, hd)
			_:
				a = Vector3(-hw, 0, -hd); b = Vector3(hw, 0, -hd)
		var n := xf.basis * (b - a).cross(Vector3.UP).normalized()
		var len := a.distance_to(b)
		var quad := [[a, Vector2(0, 0)], [b, Vector2(len, 0)], [b + Vector3.UP * top, Vector2(len, top)], [a + Vector3.UP * top, Vector2(0, top)]]
		st.set_color(tint)
		for i in [0, 2, 1, 0, 3, 2]:
			st.set_normal(n)
			st.set_uv(quad[i][1])
			st.add_vertex(xf * (quad[i][0] as Vector3))

## Neon at street level on the road-facing front: a fascia strip, sometimes a vertical blade sign.
static func _neon_dress(root: Node3D, road: Road, sc: float, side: float, e_front: float, along: float, seed: int) -> void:
	var r := RandomNumberGenerator.new()
	r.seed = seed
	var yaw := road.yaw_at(sc)
	var basis := Basis(Vector3.UP, -yaw)
	var mat: Material = _neon_mats[r.randi() % _neon_mats.size()]
	var strip := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.12, 0.16, along * r.randf_range(0.5, 0.85))
	strip.mesh = bm
	strip.material_override = mat
	strip.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var y := r.randf_range(3.6, 5.2)
	strip.transform = Transform3D(basis, road.point(sc, side * (e_front - 0.3), y))
	root.add_child(strip)
	if r.randf() < 0.65:
		var s2 := sc + r.randf_range(-along * 0.35, along * 0.35)
		var col: Color = NEON_COLS[r.randi() % NEON_COLS.size()]
		var blade := MeshInstance3D.new()
		var bb := BoxMesh.new()
		var bh := r.randf_range(4.0, 8.0)
		bb.size = Vector3(1.3, bh, 0.25)
		blade.mesh = bb
		var bmat := StandardMaterial3D.new()
		bmat.albedo_color = Color(0.03, 0.03, 0.05)
		bmat.emission_enabled = true
		bmat.emission = col * 0.25
		blade.material_override = bmat
		var pos := road.point(s2, side * (e_front - 0.9), 4.5 + bh * 0.5)
		# Sticks out from the facade (wide across the road), lettering faces up and down the road.
		blade.transform = Transform3D(basis, pos)
		root.add_child(blade)
		var word: String = SIGN_WORDS[r.randi() % SIGN_WORDS.size()]
		for face in [1.0, -1.0]:
			var lbl := Label3D.new()
			lbl.text = "\n".join(word.split("")) if word.length() <= 7 else word
			lbl.font = preload("res://assets/fonts/InterDisplay-BlackItalic.otf")
			lbl.font_size = 72
			lbl.pixel_size = 0.012 if word.length() <= 7 else 0.006
			lbl.modulate = Color(col.r * 2.2, col.g * 2.2, col.b * 2.2)
			lbl.outline_size = 0
			lbl.double_sided = false
			lbl.position = Vector3(0, 0, 0.14 * face)
			lbl.rotation.y = 0.0 if face > 0 else PI
			if word.length() > 7:
				lbl.rotation.z = PI * 0.5
			blade.add_child(lbl)
