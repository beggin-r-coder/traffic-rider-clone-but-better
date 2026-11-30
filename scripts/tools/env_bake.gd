extends Node
## Dev tool: loads Poly Haven glTF models (downloaded to --src, default /tmp/claude-0/sp/ph),
## merges each model's parts, decimates them with Godot's LOD generator to a mobile-friendly
## triangle count and saves res://assets/env/<name>/<name>.res (ArrayMesh with materials using
## the textures copied next to it). Run: godot --headless --path . res://scenes/env_bake.tscn

const ASSETS := {
	"rock_face_01": 1600, "namaqualand_boulder_04": 1800,
	"dead_quiver_trunk": 2200, "dry_branches_medium_01": 1600,
	"namaqualand_boulder_02": 1800, "namaqualand_boulder_05": 1800, "namaqualand_rocks_01": 2400,
	"namaqualand_stones_01": 1600, "namaqualand_cliff_01": 2600,
	"coast_rocks_01": 2600, "coast_rocks_03": 2600, "coastal_cliff_01": 3200,
}

func _ready() -> void:
	var src := String(Game.flag("src", "/tmp/claude-0/sp/ph"))
	var only := String(Game.flag("only", ""))
	for name in ASSETS:
		if only == "" or name in only.split(","):
			_bake(src, name, ASSETS[name])
	get_tree().quit()

func _bake(src: String, name: String, target: int) -> void:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file("%s/%s/%s_1k.gltf" % [src, name, name], state, 0, "%s/%s/" % [src, name]) != OK:
		push_error("load failed " + name)
		return
	var root := doc.generate_scene(state)
	# Merge all mesh instances: one SurfaceTool per material name.
	var groups := {}
	var mats := {}
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var xf := _xf(mi as MeshInstance3D, root)
		var mesh: Mesh = (mi as MeshInstance3D).mesh
		for si in mesh.get_surface_count():
			var m: Material = mesh.surface_get_material(si)
			var key := m.resource_name if m else "default"
			if not groups.has(key):
				var st := SurfaceTool.new()
				st.begin(Mesh.PRIMITIVE_TRIANGLES)
				groups[key] = st
				mats[key] = m
			(groups[key] as SurfaceTool).append_from(mesh, si, xf)
	var total := 0
	var parts := {}
	for key in groups:
		var arr := (groups[key] as SurfaceTool).commit_to_arrays()
		parts[key] = arr
		total += (arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	var out := ArrayMesh.new()
	var kept := 0
	for key in parts:
		var arr: Array = parts[key]
		var tris := (arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
		var want := maxi(60, int(float(target) * tris / maxf(total, 1)))
		var im := ImporterMesh.new()
		im.add_surface(Mesh.PRIMITIVE_TRIANGLES, arr)
		im.generate_lods(60.0, 0.0, [])
		var best: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		for l in im.get_surface_lod_count(0):
			var idx := im.get_surface_lod_indices(0, l)
			if idx.size() / 3 >= want:
				best = idx
		var a2 := _compact(arr, best)
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a2)
		out.surface_set_material(out.get_surface_count() - 1, _material(name, mats[key]))
		kept += best.size() / 3
	var path := "res://assets/env/%s/%s.res" % [name, name]
	ResourceSaver.save(out, path)
	print("[envbake] %s: %d -> %d tris, aabb %s" % [name, total, kept, out.get_aabb()])
	root.queue_free()

## Keep only the vertices the (reduced) triangle list uses, re-indexed. Without this the saved mesh
## still carries every vertex of the full-resolution scan.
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
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var nv := verts.size()
	for t in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2, Mesh.ARRAY_COLOR]:
		var a = arr[t]
		if a == null or a.size() != nv:
			continue
		var b = a.duplicate()
		b.resize(order.size())
		for k in order.size():
			b[k] = a[order[k]]
		out[t] = b
	out[Mesh.ARRAY_INDEX] = new_idx
	return out

func _material(name: String, src: Material) -> StandardMaterial3D:
	var d := "res://assets/env/%s/%s" % [name, name]
	var m := StandardMaterial3D.new()
	m.albedo_texture = load(d + "_diff_1k.jpg")
	m.normal_enabled = true
	m.normal_texture = load(d + "_nor_gl_1k.jpg")
	m.roughness_texture = load(d + "_arm_1k.jpg")
	m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	m.ao_enabled = true
	m.ao_texture = load(d + "_arm_1k.jpg")
	m.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	if src is BaseMaterial3D and (src as BaseMaterial3D).transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		m.alpha_scissor_threshold = 0.45
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m

func _xf(n: Node3D, root: Node) -> Transform3D:
	var t := Transform3D.IDENTITY
	var cur: Node = n
	while cur and cur != root:
		if cur is Node3D:
			t = (cur as Node3D).transform * t
		cur = cur.get_parent()
	return t
