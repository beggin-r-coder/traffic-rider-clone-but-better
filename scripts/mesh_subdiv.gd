class_name MeshSubdiv
## Loop subdivision for skinned triangle meshes (the in-engine equivalent of Blender's
## Subdivision Surface modifier on a triangulated mesh).
##  - Topology uses vertices welded by position, so UV seams and normal splits don't open cracks
##    or stop the smoothing; open borders (sleeve ends, neck) use the boundary rules.
##  - UVs, bone indices and weights are interpolated per triangle corner, so UV seams stay sharp
##    in texture space and the mesh still deforms with the same skeleton (merged weights are cut
##    back to the 4 largest and renormalised).
##  - Normals are recomputed, smoothed across seams, but only between faces less than ~60 deg
##    apart (hard creases and back-to-back double layers keep their own normals).

static func subdivide(arr: Array) -> Array:
	var V: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var N: PackedVector3Array = arr[Mesh.ARRAY_NORMAL] if arr[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
	var UV: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV] if arr[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
	var BI: PackedInt32Array = arr[Mesh.ARRAY_BONES] if arr[Mesh.ARRAY_BONES] != null else PackedInt32Array()
	var BW: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS] if arr[Mesh.ARRAY_WEIGHTS] != null else PackedFloat32Array()
	var I: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var nv := V.size()
	var per := BI.size() / nv if nv > 0 and not BI.is_empty() else 0
	if N.size() != nv:
		N = PackedVector3Array()
		N.resize(nv)
	# --- weld by position ---
	var wid := PackedInt32Array()
	wid.resize(nv)
	var keymap := {}
	var P := PackedVector3Array()
	for i in nv:
		var q := V[i] * 20000.0
		var key := Vector3i(roundi(q.x), roundi(q.y), roundi(q.z))
		if not keymap.has(key):
			keymap[key] = P.size()
			P.append(V[i])
		wid[i] = keymap[key]
	var nw := P.size()
	# --- welded edges: key -> [count, opposite vertices...] ---
	var edges := {}
	var nbr: Array = []
	nbr.resize(nw)
	for w in nw:
		nbr[w] = {}
	var nt := I.size() / 3
	for t in nt:
		for e in 3:
			var a := wid[I[t * 3 + e]]
			var b := wid[I[t * 3 + (e + 1) % 3]]
			var c := wid[I[t * 3 + (e + 2) % 3]]
			if a == b:
				continue
			var k := Vector2i(mini(a, b), maxi(a, b))
			if not edges.has(k):
				edges[k] = []
			(edges[k] as Array).append(c)
			nbr[a][b] = true
			nbr[b][a] = true
	# Boundary neighbours (edges used by exactly one triangle).
	var bnd: Array = []
	bnd.resize(nw)
	for w in nw:
		bnd[w] = []
	for k: Vector2i in edges:
		if (edges[k] as Array).size() == 1:
			(bnd[k.x] as Array).append(k.y)
			(bnd[k.y] as Array).append(k.x)
	# --- even (old) vertices ---
	var even := PackedVector3Array()
	even.resize(nw)
	for w in nw:
		var b: Array = bnd[w]
		if not b.is_empty():
			even[w] = P[w] * 0.75 + (P[b[0]] + P[b[1]]) * 0.125 if b.size() == 2 else P[w]
			continue
		var ns: Array = (nbr[w] as Dictionary).keys()
		var n := ns.size()
		if n < 3:
			even[w] = P[w]
			continue
		var beta := 3.0 / (8.0 * n) if n > 3 else 3.0 / 16.0
		var s := Vector3.ZERO
		for j in ns:
			s += P[j]
		even[w] = P[w] * (1.0 - n * beta) + s * beta
	# --- odd (edge) vertices, per welded edge ---
	var odd := {}
	for k: Vector2i in edges:
		var opp: Array = edges[k]
		if opp.size() == 2:
			odd[k] = (P[k.x] + P[k.y]) * 0.375 + (P[opp[0]] + P[opp[1]]) * 0.125
		else:
			odd[k] = (P[k.x] + P[k.y]) * 0.5
	# --- output vertices: the old corners, then one new vertex per (unwelded) corner pair ---
	var oV := PackedVector3Array()
	var oN := PackedVector3Array()
	var oUV := PackedVector2Array()
	var oBI := PackedInt32Array()
	var oBW := PackedFloat32Array()
	var oW := PackedInt32Array()      # welded id for normal smoothing (-1 = edge vertex, see oE)
	for i in nv:
		oV.append(even[wid[i]])
		oN.append(N[i])
		if not UV.is_empty():
			oUV.append(UV[i])
		for k in per:
			oBI.append(BI[i * per + k])
			oBW.append(BW[i * per + k])
	var mid := {}
	var oI := PackedInt32Array()
	for t in nt:
		var c := [I[t * 3], I[t * 3 + 1], I[t * 3 + 2]]
		var m := [0, 0, 0]
		for e in 3:
			var i0: int = c[e]
			var i1: int = c[(e + 1) % 3]
			var key := Vector2i(mini(i0, i1), maxi(i0, i1))
			if mid.has(key):
				m[e] = mid[key]
				continue
			var wa := wid[i0]
			var wb := wid[i1]
			var wk := Vector2i(mini(wa, wb), maxi(wa, wb))
			var idx := oV.size()
			oV.append(odd[wk] if odd.has(wk) else (V[i0] + V[i1]) * 0.5)
			oN.append((N[i0] + N[i1]).normalized())
			if not UV.is_empty():
				oUV.append((UV[i0] + UV[i1]) * 0.5)
			if per > 0:
				_merge_weights(BI, BW, i0, i1, per, oBI, oBW)
			mid[key] = idx
			m[e] = idx
		oI.append_array([c[0], m[0], m[2]])
		oI.append_array([m[0], c[1], m[1]])
		oI.append_array([m[2], m[1], c[2]])
		oI.append_array([m[0], m[1], m[2]])
	_smooth_normals(oV, oN, oI)
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = oV
	out[Mesh.ARRAY_NORMAL] = oN
	if not oUV.is_empty():
		out[Mesh.ARRAY_TEX_UV] = oUV
	if per > 0:
		out[Mesh.ARRAY_BONES] = oBI
		out[Mesh.ARRAY_WEIGHTS] = oBW
	out[Mesh.ARRAY_INDEX] = oI
	return out

## Average the bone influences of two vertices; keep the `per` largest, renormalised.
static func _merge_weights(BI: PackedInt32Array, BW: PackedFloat32Array, a: int, b: int, per: int, oBI: PackedInt32Array, oBW: PackedFloat32Array) -> void:
	var acc := {}
	for v in [a, b]:
		for k in per:
			var w := BW[v * per + k] * 0.5
			if w > 0.0:
				var bone := BI[v * per + k]
				acc[bone] = float(acc.get(bone, 0.0)) + w
	var items: Array = []
	for bone in acc:
		items.append([acc[bone], bone])
	items.sort_custom(func(x, y): return x[0] > y[0])
	var total := 0.0
	for k in mini(per, items.size()):
		total += float(items[k][0])
	for k in per:
		if k < items.size() and total > 0.0:
			oBI.append(int(items[k][1]))
			oBW.append(float(items[k][0]) / total)
		else:
			oBI.append(0)
			oBW.append(0.0)

## Angle-weighted smooth normals over vertices sharing a position, limited to faces within ~60 deg
## of the vertex's own (interpolated) normal: seams vanish, creases and double layers stay.
static func _smooth_normals(V: PackedVector3Array, N: PackedVector3Array, I: PackedInt32Array) -> void:
	var keymap := {}
	var wid := PackedInt32Array()
	wid.resize(V.size())
	for i in V.size():
		var q := V[i] * 20000.0
		var key := Vector3i(roundi(q.x), roundi(q.y), roundi(q.z))
		if not keymap.has(key):
			keymap[key] = keymap.size()
		wid[i] = keymap[key]
	var faces: Array = []          # per welded position: list of angle-weighted face normals
	faces.resize(keymap.size())
	for w in faces.size():
		faces[w] = PackedVector3Array()
	for t in I.size() / 3:
		var a := V[I[t * 3]]
		var b := V[I[t * 3 + 1]]
		var c := V[I[t * 3 + 2]]
		var fn := (b - a).cross(c - a)
		if fn.length_squared() < 1e-20:
			continue
		fn = fn.normalized()
		var pts := [a, b, c]
		for e in 3:
			var p: Vector3 = pts[e]
			var ang: float = (pts[(e + 1) % 3] - p).angle_to(pts[(e + 2) % 3] - p)
			var arr: PackedVector3Array = faces[wid[I[t * 3 + e]]]
			arr.append(fn * ang)
			faces[wid[I[t * 3 + e]]] = arr
	# Godot's front faces wind clockwise: face normals from (b-a)x(c-a) point inwards. Detect the
	# convention from the data (most vertex normals agree with one sign).
	var agree := 0
	for i in mini(V.size(), 4000):
		var fl: PackedVector3Array = faces[wid[i]]
		if not fl.is_empty() and N[i].length_squared() > 0.0:
			agree += 1 if fl[0].dot(N[i]) > 0.0 else -1
	var sgn := 1.0 if agree >= 0 else -1.0
	for i in V.size():
		var own := N[i]
		var s := Vector3.ZERO
		for fnw: Vector3 in faces[wid[i]]:
			var f := fnw * sgn
			if own.length_squared() < 1e-8 or f.normalized().dot(own) > 0.5:
				s += f
		if s.length_squared() > 1e-12:
			N[i] = s.normalized()
