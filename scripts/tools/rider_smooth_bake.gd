extends Node
## Dev tool: bakes a Loop-subdivided copy of each rider mesh (MeshSubdiv) to
## res://assets/rider2/smooth_<mesh>.res. RiderModel uses them when present (--nosmooth: off).
## Run: godot --headless --path . res://scenes/rider_smooth_bake.tscn

func _ready() -> void:
	var avatar: Node3D = load("res://assets/rider2/Biker.glb").instantiate()
	add_child(avatar)
	for m in avatar.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		var src := mi.mesh
		var out := ArrayMesh.new()
		var t0 := Time.get_ticks_msec()
		for si in src.get_surface_count():
			var arr := src.surface_get_arrays(si)
			var sub := MeshSubdiv.subdivide(arr)
			sub[Mesh.ARRAY_COLOR] = _part_mask(mi, sub)
			var flags := 0
			if (sub[Mesh.ARRAY_WEIGHTS] as PackedFloat32Array).size() == (sub[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() * 8:
				flags = Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
			out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, sub, [], {}, flags)
			out.surface_set_material(si, src.surface_get_material(si))
			print("[smooth] %s surface %d: %d -> %d tris" % [mi.name, si, (arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3, (sub[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3])
		var path := "res://assets/rider2/smooth_%s.res" % String(mi.name).validate_filename()
		ResourceSaver.save(out, path)
		print("[smooth] saved %s (%d ms)" % [path, Time.get_ticks_msec() - t0])
	get_tree().quit()

## Per-vertex part mask from the skin weights: R = helmet (head), G = gloves (hands),
## B = boots (feet); the suit is the rest. Used by shaders/rider_suit.gdshader for the finishes.
func _part_mask(mi: MeshInstance3D, sub: Array) -> PackedColorArray:
	var skel := mi.get_node(mi.skeleton) as Skeleton3D
	var cat := {}
	for k in mi.skin.get_bind_count():
		var bn := String(mi.skin.get_bind_name(k))
		if bn == "" and skel:
			bn = skel.get_bone_name(mi.skin.get_bind_bone(k))
		var c := -1
		if bn in ["Head", "Leye", "Reye"] or bn.begins_with("Head"):
			c = 0
		elif bn.find("wrist") >= 0 or bn.find("mitt") >= 0 or bn.find("thumb") >= 0:
			c = 1
		elif bn.find("ankle") >= 0 or bn.find("toe") >= 0:
			c = 2
		cat[k] = c
	var V: PackedVector3Array = sub[Mesh.ARRAY_VERTEX]
	var BI: PackedInt32Array = sub[Mesh.ARRAY_BONES]
	var BW: PackedFloat32Array = sub[Mesh.ARRAY_WEIGHTS]
	var per := BI.size() / V.size()
	var out := PackedColorArray()
	out.resize(V.size())
	for i in V.size():
		var m := [0.0, 0.0, 0.0]
		for k in per:
			var c: int = cat.get(BI[i * per + k], -1)
			if c >= 0:
				m[c] += BW[i * per + k]
		out[i] = Color(m[0], m[1], m[2], 1.0)
	return out
