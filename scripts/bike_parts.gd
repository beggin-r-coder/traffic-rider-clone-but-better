class_name BikeParts
## "Separate by loose parts" at load time: splits a bike's merged meshes into connected triangle
## islands (vertices welded by position, so UV seams don't split a part), so mechanical parts
## (handlebars, top yoke, fork tubes, swingarm...) can be pulled out and given their own pivots,
## without editing the source model files.

## Returns an array of islands: {mesh_instance, mesh_name, surface, tris (count), idx
## (PackedInt32Array of triangle indices into the surface), aabb (bike space)}.
static func find_islands(bike: BikeVisual, _unused: Rect2 = Rect2(), skip_wheels: bool = true) -> Array:
	var out: Array = []
	var all: Array[MeshInstance3D] = []
	for m in bike.lean_node.find_children("*", "MeshInstance3D", true, false):
		all.append(m)
	for mi in all:
		if mi.mesh == null or not mi.visible:
			continue
		if skip_wheels and _under(mi, [bike.front_wheel, bike.rear_wheel, bike.brake_lever, bike.clutch_lever]):
			continue
		var xf := _rel(mi, bike.lean_node)
		for si in mi.mesh.get_surface_count():
			var arr := mi.mesh.surface_get_arrays(si)
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var idx = arr[Mesh.ARRAY_INDEX]
			if idx == null or (idx as PackedInt32Array).is_empty():
				idx = PackedInt32Array(range(verts.size()))
			for isl in islands_of(verts, idx):
				var tri_idx: PackedInt32Array = isl
				var ab := AABB(xf * verts[tri_idx[0]], Vector3.ZERO)
				for i in tri_idx:
					ab = ab.expand(xf * verts[i])
				# A sample of the real vertices (bounding-box corners misjudge slanted parts).
				var pts := PackedVector3Array()
				var stride := maxi(1, tri_idx.size() / 48)
				for k in range(0, tri_idx.size(), stride):
					pts.append(xf * verts[tri_idx[k]])
				out.append({"mesh_instance": mi, "mesh_name": String(mi.name), "surface": si, "tris": tri_idx.size() / 3, "idx": tri_idx, "aabb": ab, "pts": pts})
	return out

## Connected components of a triangle list; returns an Array of PackedInt32Array (triangle
## corner indices, 3 per triangle).
static func islands_of(verts: PackedVector3Array, idx: PackedInt32Array) -> Array:
	# Weld vertices by position (0.1 mm grid).
	var weld := PackedInt32Array()
	weld.resize(verts.size())
	var keymap := {}
	for i in verts.size():
		var p := verts[i] * 10000.0
		var key := Vector3i(roundi(p.x), roundi(p.y), roundi(p.z))
		if not keymap.has(key):
			keymap[key] = keymap.size()
		weld[i] = keymap[key]
	# Union-find over welded vertices.
	var parent := PackedInt32Array()
	parent.resize(keymap.size())
	for i in parent.size():
		parent[i] = i
	var n_tri := idx.size() / 3
	for t in n_tri:
		var a := _find(parent, weld[idx[t * 3]])
		var b := _find(parent, weld[idx[t * 3 + 1]])
		var c := _find(parent, weld[idx[t * 3 + 2]])
		if a != b:
			parent[b] = a
		var a2 := _find(parent, a)
		if a2 != c:
			parent[c] = a2
	var groups := {}
	for t in n_tri:
		var r := _find(parent, weld[idx[t * 3]])
		if not groups.has(r):
			groups[r] = PackedInt32Array()
		var g: PackedInt32Array = groups[r]
		g.append(idx[t * 3])
		g.append(idx[t * 3 + 1])
		g.append(idx[t * 3 + 2])
		groups[r] = g
	return groups.values()

static func _find(parent: PackedInt32Array, i: int) -> int:
	var r := i
	while parent[r] != r:
		r = parent[r]
	var j := i
	while parent[j] != r:
		var nx := parent[j]
		parent[j] = r
		j = nx
	return r

static func _under(n: Node, roots: Array) -> bool:
	var cur := n
	while cur:
		if cur in roots:
			return true
		cur = cur.get_parent()
	return false

static func _rel(n: Node3D, root: Node3D) -> Transform3D:
	var t := Transform3D.IDENTITY
	var cur: Node = n
	while cur and cur != root:
		if cur is Node3D:
			t = (cur as Node3D).transform * t
		cur = cur.get_parent()
	return t

## Classify islands into the steering assembly and the swingarm.
## Returns {steer: [islands], swing: [islands], axis_o: Vector3 (front hub), axis_d: Vector3 (up the
## steering axis), swing_pivot: Vector3}. Per-bike overrides: BikeDefs "parts" {steer_r_top,
## steer_r_low, swing_pivot}.
static func classify(bike: BikeVisual, islands: Array) -> Dictionary:
	var d: Dictionary = bike.def
	var ov: Dictionary = d.get("parts", {})
	var g: Vector3 = (d["grip_in"] as Vector3).lerp(d["grip_out"], 0.5)
	var hub := bike.front_hub
	# Top of the steering axis: between the grips, a little below and in front of them (top yoke).
	var top := Vector3(0.0, g.y - 0.03, g.z - 0.06)
	var axis_d := (top - hub).normalized()
	var len_ax := (top - hub).length()
	var r_top: float = ov.get("steer_r_top", absf(g.x) + 0.1)
	var r_low: float = ov.get("steer_r_low", 0.22)
	var steer: Array = []
	var swing: Array = []
	var rh := bike.rear_hub
	var piv: Vector3 = ov.get("swing_pivot", Vector3(0.0, rh.y + 0.17, rh.z - 0.58))
	# Forward direction perpendicular to the steering axis (in the bike's y/z plane).
	var fwd_p := (Vector3(0, 0, -1) - axis_d * Vector3(0, 0, -1).dot(axis_d)).normalized()
	var rest: Array = []
	var steer_names: Array = ov.get("steer_meshes", [])
	var swing_names: Array = ov.get("swing_meshes", [])
	for isl in islands:
		var ab: AABB = isl["aabb"]
		var size := ab.size
		var big := maxf(size.x, maxf(size.y, size.z))
		# Models with named parts: take them by name.
		if not steer_names.is_empty() or not swing_names.is_empty():
			if isl["mesh_name"] in steer_names:
				steer.append(isl)
			elif isl["mesh_name"] in swing_names:
				swing.append(isl)
			continue
		var ok := big < 0.8
		for p: Vector3 in isl["pts"]:
			if not ok:
				break
			var t := (p - hub).dot(axis_d)
			if t < -0.15 or t > len_ax + 0.22:
				ok = false
				break
			var rel := p - hub - axis_d * t
			var frac := clampf(t / len_ax, 0.0, 1.0)
			# Near the top the bars reach out to the grips; lower down only the forks / fender.
			var r := r_low if frac < 0.78 else lerpf(r_low, r_top, smoothstep(0.78, 0.92, frac))
			# Above the fender, nothing well in front of the steering head (dash, headlight and
			# fairing stays are frame-mounted on sport bikes).
			var fwd_max := 0.3 if frac < 0.45 else float(ov.get("steer_fwd_max", 0.14))
			if rel.length() > r or rel.dot(fwd_p) > fwd_max or (frac > 0.3 and rel.dot(fwd_p) < -float(ov.get("steer_back_max", 0.16))):
				ok = false
				break
		if ok:
			steer.append(isl)
			continue
		rest.append(isl)
	# Swingarm (unnamed models): the long main part(s) running from the pivot area to the rear
	# axle, plus the small hardware sitting inside them (bolts, adjusters, brackets).
	if swing_names.is_empty():
		var mains: Array = []
		for isl in rest:
			var ab: AABB = isl["aabb"]
			var cx := ab.get_center().x
			if ab.size.z > 0.4 and ab.size.z < 0.9 and absf(ab.end.z - rh.z) < 0.18 and ab.position.z < rh.z - 0.35 and ab.get_center().y < rh.y + 0.32 and ab.position.y > rh.y - 0.2 and cx > float(ov.get("swing_x_min", -0.2)) and cx < float(ov.get("swing_x_max", 0.2)) and ab.size.x < 0.45:
				mains.append(isl)
		if not mains.is_empty():
			var box: AABB = mains[0]["aabb"]
			for m in mains:
				box = box.merge(m["aabb"])
			swing.append_array(mains)
			var grown := box.grow(0.015)
			for isl in rest:
				if isl in mains:
					continue
				var ab: AABB = isl["aabb"]
				if maxf(ab.size.x, maxf(ab.size.y, ab.size.z)) < 0.18 and grown.encloses(ab):
					swing.append(isl)
			# Pivot: middle of the front end of the swingarm.
			var front_pts := PackedVector3Array()
			for m in mains:
				for p: Vector3 in m["pts"]:
					if p.z < box.position.z + 0.06:
						front_pts.append(p)
			if not front_pts.is_empty() and not ov.has("swing_pivot"):
				var c := Vector3.ZERO
				for p in front_pts:
					c += p
				piv = Vector3(0.0, c.y / front_pts.size(), box.position.z + 0.03)
	return {"steer": steer, "swing": swing, "axis_o": hub, "axis_d": axis_d, "swing_pivot": piv}

## Bake the classification to res://assets/bikes/parts_<id>.res (run once per bike by the
## part_islands tool). Groups: "upper" (handlebars, top yoke, fork stanchions: turn with the
## steering), "lower" (fork lowers, calipers, fender, axle: also slide along the fork),
## "swing" (swingarm and its hardware: pivots with the rear suspension).
static func bake(bike: BikeVisual, cls: Dictionary, path: String) -> void:
	var hub: Vector3 = cls["axis_o"]
	var ad: Vector3 = cls["axis_d"]
	var named: bool = not (bike.def.get("parts", {}) as Dictionary).get("steer_meshes", []).is_empty()
	var entries: Array = []
	for grp in ["steer", "swing"]:
		for isl in cls[grp]:
			var g: String = grp
			if grp == "steer":
				var ab: AABB = isl["aabb"]
				var t := (ab.get_center() - hub).dot(ad)
				var top_t := (Vector3(0, (bike.def["grip_in"] as Vector3).y, 0) - hub).dot(ad)
				g = "lower" if (t < top_t * 0.45 or (named and String(isl["mesh_name"]) != "Steering Wheel" and String(isl["mesh_name"]).find("Holder") < 0 and String(isl["mesh_name"]).find("Plate") < 0 and String(isl["mesh_name"]).find("Main Cyl") < 0 and String(isl["mesh_name"]) != "Cup?" and String(isl["mesh_name"]) != "Key Hole" and String(isl["mesh_name"]) != "Cube")) else "upper"
			var mi: MeshInstance3D = isl["mesh_instance"]
			entries.append({"path": String(bike.lean_node.get_path_to(mi)), "surface": isl["surface"], "group": g, "idx": isl["idx"]})
	var res := Resource.new()
	res.set_meta("entries", entries)
	res.set_meta("axis_o", hub)
	res.set_meta("axis_d", ad)
	res.set_meta("swing_pivot", cls["swing_pivot"])
	ResourceSaver.save(res, path)
