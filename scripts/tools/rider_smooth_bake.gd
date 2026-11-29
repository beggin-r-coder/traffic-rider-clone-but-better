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
			for pair in [["Lhip", "Lknee"], ["Rhip", "Rknee"], ["Lshoulder", "Lelbow"], ["Rshoulder", "Relbow"]]:
				_smooth_joint(mi, sub, pair[0], pair[1], 0.15 if pair[1].ends_with("knee") else 0.09, 22)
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

## Widen a joint's blend between its parent bone `a` and child bone `b`: within `radius` of the
## joint (bind pose), diffuse the b / (a + b) weight share over the welded mesh neighbours
## (Laplacian smoothing, falloff towards the edge of the zone). With linear-blend skinning a narrow
## blend folds a deep bend into a sharp corner (the "pointy knee"); a wider blend bends round.
func _smooth_joint(mi: MeshInstance3D, sub: Array, a_name: String, b_name: String, radius: float, iters: int) -> void:
	var skin := mi.skin
	var ia := -1
	var ib := -1
	var skel := mi.get_node(mi.skeleton) as Skeleton3D
	for k in skin.get_bind_count():
		var bn := String(skin.get_bind_name(k))
		if bn == "" and skel:
			bn = skel.get_bone_name(skin.get_bind_bone(k))
		if bn == a_name:
			ia = k
		elif bn == b_name:
			ib = k
	if ia < 0 or ib < 0:
		print("[smooth] joint %s/%s not found" % [a_name, b_name])
		return
	var joint := skin.get_bind_pose(ib).affine_inverse().origin
	var V: PackedVector3Array = sub[Mesh.ARRAY_VERTEX]
	var I: PackedInt32Array = sub[Mesh.ARRAY_INDEX]
	var BI: PackedInt32Array = sub[Mesh.ARRAY_BONES]
	var BW: PackedFloat32Array = sub[Mesh.ARRAY_WEIGHTS]
	var per := BI.size() / V.size()
	# welded ids + neighbours
	var keymap := {}
	var wid := PackedInt32Array()
	wid.resize(V.size())
	for i in V.size():
		var q := V[i] * 20000.0
		var key := Vector3i(roundi(q.x), roundi(q.y), roundi(q.z))
		if not keymap.has(key):
			keymap[key] = keymap.size()
		wid[i] = keymap[key]
	var nw := keymap.size()
	var nb: Array = []
	nb.resize(nw)
	for w in nw:
		nb[w] = {}
	for t in I.size() / 3:
		for e in 3:
			var x := wid[I[t * 3 + e]]
			var y := wid[I[t * 3 + (e + 1) % 3]]
			nb[x][y] = true
			nb[y][x] = true
	# per welded vertex: total (a + b) and the b share; zone weight
	var tot := PackedFloat32Array()
	var share := PackedFloat32Array()
	var zone := PackedFloat32Array()
	var pos := PackedVector3Array()
	tot.resize(nw); share.resize(nw); zone.resize(nw); pos.resize(nw)
	for i in V.size():
		var w := wid[i]
		pos[w] = V[i]
		var wa := 0.0
		var wb := 0.0
		for k in per:
			if BI[i * per + k] == ia:
				wa += BW[i * per + k]
			elif BI[i * per + k] == ib:
				wb += BW[i * per + k]
		tot[w] = wa + wb
		share[w] = wb / (wa + wb) if wa + wb > 1e-4 else 0.0
	for w in nw:
		var dist := pos[w].distance_to(joint)
		zone[w] = smoothstep(radius, radius * 0.4, dist) if tot[w] > 0.5 else 0.0
	for it in iters:
		var nxt := share.duplicate()
		for w in nw:
			if zone[w] <= 0.0:
				continue
			var sacc := 0.0
			var cnt := 0
			for j in nb[w]:
				if tot[j] > 0.5:
					sacc += share[j]
					cnt += 1
			if cnt > 0:
				nxt[w] = lerpf(share[w], sacc / cnt, 0.6 * zone[w])
		share = nxt
	# write back: keep the vertex's (a + b) total, re-split it; make room for a missing bone
	var changed := 0
	for i in V.size():
		var w := wid[i]
		if zone[w] <= 0.0:
			continue
		var sa := -1
		var sb := -1
		for k in per:
			if BI[i * per + k] == ia:
				sa = k
			elif BI[i * per + k] == ib:
				sb = k
		var want_b := tot[w] * share[w]
		var want_a := tot[w] - want_b
		for need in [[sa, ia], [sb, ib]]:
			if need[0] >= 0:
				continue
			var lo := 0
			for k in per:
				if BW[i * per + k] < BW[i * per + lo] or (BI[i * per + k] != ia and BI[i * per + k] != ib and BW[i * per + k] == 0.0):
					lo = k
			if BI[i * per + lo] == ia or BI[i * per + lo] == ib:
				continue
			# fold the evicted influence into the joint total
			want_a += BW[i * per + lo] * (1.0 - share[w])
			want_b += BW[i * per + lo] * share[w]
			BI[i * per + lo] = need[1]
			BW[i * per + lo] = 0.0
			if need[1] == ia:
				sa = lo
			else:
				sb = lo
		if sa >= 0:
			BW[i * per + sa] = want_a
		if sb >= 0:
			BW[i * per + sb] = want_b
		changed += 1
	sub[Mesh.ARRAY_BONES] = BI
	sub[Mesh.ARRAY_WEIGHTS] = BW
	print("[smooth] %s/%s: %d vertices re-weighted" % [a_name, b_name, changed])
