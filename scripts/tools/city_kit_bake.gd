extends Node
## Dev tool: builds the city building kit from two Sketchfab city scenes (CC-BY, see
## assets/city/LICENSE.txt). Pass 1 (--dump): writes every material's albedo texture to
## /tmp/claude-0/sp/citytex/<src>__<material>.png plus a list. Pass 2 (default): splits each
## scene into buildings (connected triangle islands, welded; flat ground pieces dropped;
## islands whose ground footprints overlap merged), scales them to metres, reduces each to a
## mobile triangle budget and saves res://assets/city/bld_<src>_<n>.res. Surfaces are named
## after their source material; the game assigns materials from assets/city/materials.json.

const SOURCES := {
	"cy": {"path": "/tmp/claude-0/sp/cyber/source/scene.glb", "scale": 16.0,
		"skip": ["landscape", "sphere_sky", "trees01", "red_neon", "white_neon", "yellow_neon", "interior_01"]},
	"hk": {"path": "/tmp/claude-0/sp/city_up/source/Untitled.glb", "scale": 42.0,
		"skip": ["backdrop_grp", "prop_", "chevron"]},
}

func _ready() -> void:
	_run.call_deferred()

func _run() -> void:
	if Game.has_flag("merge"):
		_merge_all()
		get_tree().quit()
		return
	var only := String(Game.flag("src", ""))
	for key in SOURCES:
		if only != "" and key != only:
			continue
		var doc := GLTFDocument.new()
		var st := GLTFState.new()
		if doc.append_from_file(SOURCES[key]["path"], st) != OK:
			push_error("load " + key)
			continue
		var scene := doc.generate_scene(st)
		add_child(scene)
		if Game.has_flag("dump"):
			_dump(key, scene)
		elif Game.has_flag("merge"):
			pass
		else:
			_bake(key, scene)
		scene.queue_free()
	get_tree().quit()

func _mat_key(m: Material, mi: MeshInstance3D, si: int) -> String:
	var n := m.resource_name if m and m.resource_name != "" else "nomat_%s_%d" % [mi.name, si]
	return n.validate_filename().replace(" ", "_")

func _dump(key: String, scene: Node) -> void:
	var seen := {}
	var lines := PackedStringArray()
	for mi in scene.find_children("*", "MeshInstance3D", true, false):
		for si in (mi as MeshInstance3D).mesh.get_surface_count():
			var m := (mi as MeshInstance3D).mesh.surface_get_material(si)
			var mk := _mat_key(m, mi, si)
			if seen.has(mk):
				continue
			seen[mk] = true
			var info := "%s__%s" % [key, mk]
			if m is BaseMaterial3D:
				var bm := m as BaseMaterial3D
				info += " color=%s transp=%d emis=%s" % [bm.albedo_color, bm.transparency, bm.emission_enabled]
				if bm.albedo_texture:
					var img := bm.albedo_texture.get_image()
					if img.is_compressed():
						img.decompress()
					var w := img.get_width()
					info += " tex=%dx%d" % [w, img.get_height()]
					if w > 2048:
						img.resize(2048, int(2048.0 * img.get_height() / w), Image.INTERPOLATE_LANCZOS)
					img.save_png("/tmp/claude-0/sp/citytex/%s__%s.png" % [key, mk])
			lines.append(info)
	var f := FileAccess.open("/tmp/claude-0/sp/citytex/%s_list.txt" % key, FileAccess.WRITE)
	f.store_string("\n".join(lines))
	print("[citybake] dumped %d materials for %s" % [seen.size(), key])

func _skip(n: Node, list: Array) -> bool:
	var cur := n
	while cur:
		for s in list:
			if String(cur.name).begins_with(s):
				return true
		cur = cur.get_parent()
	return false

func _bake(key: String, scene: Node) -> void:
	var cfg: Dictionary = SOURCES[key]
	var k: float = cfg["scale"]
	# --- islands (scene space) ---
	var islands: Array = []      # {mk, verts(world), nrm, uv, idx(local tris into arrays), aabb}
	var surf_data: Array = []    # per surface: [mk, arrays(world space)]
	for mi in scene.find_children("*", "MeshInstance3D", true, false):
		if _skip(mi, cfg["skip"]):
			continue
		var m3 := mi as MeshInstance3D
		var xf := m3.global_transform
		var nb := xf.basis.inverse().transposed()
		for si in m3.mesh.get_surface_count():
			var arr := m3.mesh.surface_get_arrays(si)
			var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			if v.is_empty():
				continue
			var n: PackedVector3Array = arr[Mesh.ARRAY_NORMAL] if arr[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
			for i in v.size():
				v[i] = xf * v[i]
			for i in n.size():
				n[i] = (nb * n[i]).normalized()
			arr[Mesh.ARRAY_VERTEX] = v
			if not n.is_empty():
				arr[Mesh.ARRAY_NORMAL] = n
			arr[Mesh.ARRAY_TANGENT] = null
			var idx = arr[Mesh.ARRAY_INDEX]
			if idx == null:
				idx = PackedInt32Array(range(v.size()))
				arr[Mesh.ARRAY_INDEX] = idx
			var sidx := surf_data.size()
			surf_data.append([_mat_key(m3.mesh.surface_get_material(si), m3, si), arr])
			for isl in BikeParts.islands_of(v, idx):
				var tri: PackedInt32Array = isl
				var ab := AABB(v[tri[0]], Vector3.ZERO)
				for t in tri:
					ab = ab.expand(v[t])
				islands.append([sidx, tri, ab])
	print("[citybake] %s: %d surfaces, %d islands" % [key, surf_data.size(), islands.size()])
	# --- drop flat ground pieces ---
	var keep: Array = []
	for isl in islands:
		var ab: AABB = isl[2]
		var flat := ab.size.y < 0.012 * 42.0 / k * 1.0 and maxf(ab.size.x, ab.size.z) > ab.size.y * 6.0
		if flat and ab.position.y < 0.08 * 42.0 / k:
			continue
		keep.append(isl)
	# --- merge islands whose ground footprints overlap (union-find on a grid) ---
	var parent := PackedInt32Array()
	parent.resize(keep.size())
	for i in parent.size():
		parent[i] = i
	var cell := 0.08 * 42.0 / k
	var grid := {}
	var tall_h := 9.0 / k           # pieces at least ~9 m tall define buildings
	var shrink: float = float(Game.flag("shrink", "0.12"))
	var order: Array = []
	for i in keep.size():
		order.append(i)
	# Tall pieces first: they claim grid cells and merge when their (shrunk) footprints overlap.
	order.sort_custom(func(a, b): return (keep[a][2] as AABB).size.y > (keep[b][2] as AABB).size.y)
	var low: Array = []
	for i in order:
		var ab: AABB = keep[i][2]
		if ab.size.y < tall_h:
			low.append(i)
			continue
		var sx := ab.size.x * shrink * 0.5
		var sz := ab.size.z * shrink * 0.5
		var x0 := int(floor((ab.position.x + sx) / cell)); var x1 := int(floor((ab.end.x - sx) / cell))
		var z0 := int(floor((ab.position.z + sz) / cell)); var z1 := int(floor((ab.end.z - sz) / cell))
		for gx in range(x0, x1 + 1):
			for gz in range(z0, z1 + 1):
				var gk := Vector2i(gx, gz)
				if grid.has(gk):
					_union(parent, i, grid[gk])
				else:
					grid[gk] = i
	# Low pieces (canopies, signs, kiosks, sidewalk dressing) attach to the building under their
	# centre, never bridging two buildings; the rest are dropped.
	var orphan := {}
	for i in low:
		var c := (keep[i][2] as AABB).get_center()
		var gk := Vector2i(int(floor(c.x / cell)), int(floor(c.z / cell)))
		if grid.has(gk):
			_union(parent, i, grid[gk])
		else:
			orphan[i] = true
	var clusters := {}
	for i in keep.size():
		if orphan.has(i):
			continue
		var r := _find(parent, i)
		if not clusters.has(r):
			clusters[r] = []
		clusters[r].append(i)
	print("[citybake] %s: %d kept islands -> %d clusters" % [key, keep.size(), clusters.size()])
	# --- build buildings ---
	var catalogue: Array = []
	var n_out := 0
	var budget := int(Game.flag("budget", "14000"))
	for r in clusters:
		var members: Array = clusters[r]
		var ab: AABB = keep[members[0]][2]
		var tris := 0
		for i in members:
			ab = ab.merge(keep[i][2])
			tris += (keep[i][1] as PackedInt32Array).size() / 3
		var h := ab.size.y * k
		var w := ab.size.x * k
		var d := ab.size.z * k
		if h < 6.0 or w < 5.0 or d < 5.0 or tris < 60:
			continue           # street clutter, fragments
		if w > 140.0 or d > 140.0:
			print("[citybake] skip oversize cluster %.0fx%.0f h%.0f" % [w, d, h])
			continue
		# Stand the building on the foot of its walls (tall pieces), not on the lowest piece: on the
		# sloping source streets a step or kerb running downhill would lift the whole building.
		var foot := INF
		for i in members:
			var mab: AABB = keep[i][2]
			if mab.size.y >= tall_h:
				foot = minf(foot, mab.position.y)
		if foot == INF:
			foot = ab.position.y
		var base := Vector3(ab.get_center().x, foot, ab.get_center().z)
		# Finished facade area per side (+X, -X, +Z, -Z): cut-out buildings have open backs.
		var faces := [0.0, 0.0, 0.0, 0.0]
		# group member triangles by material
		var by_mat := {}
		for i in members:
			var sidx: int = keep[i][0]
			var mk: String = surf_data[sidx][0]
			if not by_mat.has(mk):
				by_mat[mk] = []
			by_mat[mk].append(i)
		var mesh := ArrayMesh.new()
		var out_tris := 0
		for mk in by_mat:
			var stool := SurfaceTool.new()
			stool.begin(Mesh.PRIMITIVE_TRIANGLES)
			var mtris := 0
			for i in by_mat[mk]:
				var sidx: int = keep[i][0]
				var arr: Array = surf_data[sidx][1]
				var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				var nn = arr[Mesh.ARRAY_NORMAL]
				var uv = arr[Mesh.ARRAY_TEX_UV]
				var tri: PackedInt32Array = keep[i][1]
				for q in range(0, tri.size(), 3):
					var a := v[tri[q]]
					var b := v[tri[q + 1]]
					var c := v[tri[q + 2]]
					var cr := (b - a).cross(c - a)
					var area := cr.length() * 0.5 * k * k
					if area <= 0.0 or abs(cr.normalized().y) > 0.5:
						continue
					# Outward from the building centre (winding is unreliable in these packs).
					var ctr := (a + b + c) / 3.0 - ab.get_center()
					if absf(ctr.x) * ab.size.z > absf(ctr.z) * ab.size.x:
						faces[0 if ctr.x > 0.0 else 1] += area
					else:
						faces[2 if ctr.z > 0.0 else 3] += area
				for t in tri:
					if nn != null:
						stool.set_normal(nn[t])
					if uv != null:
						stool.set_uv(uv[t])
					stool.add_vertex((v[t] - base) * k)
				mtris += (keep[i][1] as PackedInt32Array).size() / 3
			stool.index()
			var sarr := stool.commit_to_arrays()
			var want := maxi(40, int(float(budget) * mtris / maxf(tris, 1)))
			if mtris > want:
				var im := ImporterMesh.new()
				im.add_surface(Mesh.PRIMITIVE_TRIANGLES, sarr)
				im.generate_lods(float(Game.flag("angle", "25")), 0.0, [])
				var best: PackedInt32Array = sarr[Mesh.ARRAY_INDEX]
				for l in im.get_surface_lod_count(0):
					var li := im.get_surface_lod_indices(0, l)
					if li.size() / 3 >= want:
						best = li
				sarr = _compact(sarr, best)
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, sarr)
			mesh.surface_set_name(mesh.get_surface_count() - 1, "%s__%s" % [key, mk])
			out_tris += (sarr[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
		var path := "res://assets/city/bld_%s_%02d.res" % [key, n_out]
		ResourceSaver.save(mesh, path)
		catalogue.append({"path": path, "w": w, "d": d, "h": h, "src": key, "tris": out_tris, "src_tris": tris, "faces": faces,
			"pos": [base.x * k, base.z * k]})
		print("[citybake] %s %.0fx%.0f h%.0f tris %d -> %d, %d mats" % [path, w, d, h, tris, out_tris, by_mat.size()])
		n_out += 1
	var f := FileAccess.open("res://assets/city/catalogue_%s.json" % key, FileAccess.WRITE)
	f.store_string(JSON.stringify(catalogue, "  "))

func _find(p: PackedInt32Array, i: int) -> int:
	while p[i] != i:
		p[i] = p[p[i]]
		i = p[i]
	return i

func _union(p: PackedInt32Array, a: int, b: int) -> void:
	var ra := _find(p, a)
	var rb := _find(p, b)
	if ra != rb:
		p[ra] = rb

func _compact(arr: Array, idx: PackedInt32Array) -> Array:
	var remap := {}
	var order := PackedInt32Array()
	var new_idx := PackedInt32Array()
	new_idx.resize(idx.size())
	for i in idx.size():
		var v := idx[i]
		if not remap.has(v):
			remap[v] = order.size()
			order.append(v)
		new_idx[i] = remap[v]
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	var nv := (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	for t in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_TEX_UV]:
		var a = arr[t]
		if a == null or a.size() != nv:
			continue
		var b = a.duplicate()
		b.resize(order.size())
		for j in order.size():
			b[j] = a[order[j]]
		out[t] = b
	out[Mesh.ARRAY_INDEX] = new_idx
	return out

## Pass 3 (--merge): fold every building's surfaces into one surface: COLOR = (tint rgb,
## layer / 255), UV2 = (emission, 0). One draw call per building with shaders/city_kit.gdshader.
func _merge_all() -> void:
	var mats: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/city/materials.json"))
	for f in DirAccess.get_files_at("res://assets/city"):
		if not (f.begins_with("bld_") and f.ends_with(".res")):
			continue
		var path := "res://assets/city/" + f
		var src: ArrayMesh = load(path)
		var marr: Array
		if src.get_surface_count() == 1 and src.surface_get_name(0) == "kit":
			marr = src.surface_get_arrays(0)
		else:
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			for si in src.get_surface_count():
				var nm := src.surface_get_name(si)
				var m: Dictionary = mats.get(nm, {"layer": 255, "tint": [0.4, 0.4, 0.42], "emit": 0.0})
				var t: Array = m["tint"]
				var col := Color(t[0], t[1], t[2], float(m["layer"]) / 255.0)
				var arr := src.surface_get_arrays(si)
				var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				var n = arr[Mesh.ARRAY_NORMAL]
				var uv = arr[Mesh.ARRAY_TEX_UV]
				for i in (arr[Mesh.ARRAY_INDEX] as PackedInt32Array):
					st.set_color(col)
					st.set_uv2(Vector2(float(m["emit"]), 0.0))
					if n != null:
						st.set_normal(n[i])
					st.set_uv(uv[i] if uv != null else Vector2.ZERO)
					st.add_vertex(v[i])
			st.index()
			marr = st.commit_to_arrays()
		# Automatic LODs (the renderer switches by screen size).
		var im := ImporterMesh.new()
		marr[Mesh.ARRAY_TANGENT] = null
		im.add_surface(Mesh.PRIMITIVE_TRIANGLES, marr, [], {}, null, "kit")
		im.generate_lods(60.0, 0.0, [])
		var out := im.get_mesh()
		out.surface_set_name(0, "kit")
		ResourceSaver.save(out, path)
		print("[citybake] lods ", f, " ", im.get_surface_lod_count(0))
		print("[citybake] merged ", f, " surfaces ", src.get_surface_count())
