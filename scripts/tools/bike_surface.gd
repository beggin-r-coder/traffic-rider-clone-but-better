extends Node3D
## Dev tool (--bake-surface): for every bike, rasterises the bike's bodywork (no wheels, mirror
## glass, levers or dash screen) into two small fields in bike space, saved to
## res://assets/bikes/surface_<id>.res:
##   top:  highest bodywork point (y) per (x, z) cell  -> torso / arms must stay above it
##   side: widest bodywork point (|x|) per (y, z) cell -> knees / thighs must stay outside it
## RiderModel uses them to keep the rider's body out of the tank, seat and fairing.

const X0 := -0.45
const Z0 := -1.0
const Y0 := 0.2
const STEP := 0.02
const NX := 46          # x: -0.45 .. 0.45
const NZ := 101         # z: -1.0 .. 1.0
const NY := 56          # y: 0.2 .. 1.3

func _ready() -> void:
	_run.call_deferred()

func _run() -> void:
	for i in BikeDefs.count():
		var d := BikeDefs.get_def(i)
		var bike := BikeVisual.new()
		bike.def = d
		add_child(bike)
		await get_tree().process_frame
		var top := PackedFloat32Array()
		top.resize(NX * NZ)
		top.fill(-1.0)
		var side := PackedFloat32Array()
		side.resize(NY * NZ)
		side.fill(0.0)
		var skip := {}
		for n in [bike.front_wheel, bike.rear_wheel, bike.brake_lever, bike.clutch_lever]:
			if n:
				skip[n] = true
		var tris := 0
		for mi in bike.lean_node.find_children("*", "MeshInstance3D", true, false):
			var m := mi as MeshInstance3D
			if m.mesh == null or not m.visible or _under(m, skip) or m in bike._mirror_glass or m.name == "DashScreen":
				continue
			var xf := _rel(m, bike.lean_node)
			for si in m.mesh.get_surface_count():
				var arr := m.mesh.surface_get_arrays(si)
				var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				var idx = arr[Mesh.ARRAY_INDEX]
				var n_tri: int = (idx.size() if idx != null and idx.size() > 0 else v.size()) / 3
				for t in n_tri:
					var a: Vector3
					var b: Vector3
					var c: Vector3
					if idx != null and idx.size() > 0:
						a = xf * v[idx[t * 3]]
						b = xf * v[idx[t * 3 + 1]]
						c = xf * v[idx[t * 3 + 2]]
					else:
						a = xf * v[t * 3]
						b = xf * v[t * 3 + 1]
						c = xf * v[t * 3 + 2]
					_raster(a, b, c, top, side)
					tris += 1
		var res := Resource.new()
		res.set_meta("top", top)
		res.set_meta("side", side)
		res.set_meta("grid", [X0, Z0, Y0, STEP, NX, NZ, NY])
		var path := "res://assets/bikes/surface_%s.res" % d["id"]
		ResourceSaver.save(res, path)
		print("[surface] %s tris=%d -> %s" % [d["id"], tris, path])
		bike.queue_free()
		await get_tree().process_frame
	get_tree().quit()

func _under(n: Node, skip: Dictionary) -> bool:
	var cur := n
	while cur:
		if skip.has(cur):
			return true
		cur = cur.get_parent()
	return false

func _rel(n: Node3D, root: Node3D) -> Transform3D:
	var t := Transform3D.IDENTITY
	var cur: Node = n
	while cur and cur != root:
		if cur is Node3D:
			t = (cur as Node3D).transform * t
		cur = cur.get_parent()
	return t

## Sample the triangle densely enough that no 2 cm cell is skipped.
func _raster(a: Vector3, b: Vector3, c: Vector3, top: PackedFloat32Array, side: PackedFloat32Array) -> void:
	var ext := maxf(maxf(a.distance_to(b), b.distance_to(c)), c.distance_to(a))
	var n := clampi(int(ceil(ext / (STEP * 0.7))), 1, 60)
	for i in n + 1:
		for j in n + 1 - i:
			var u := float(i) / n
			var w := float(j) / n
			var p := a + (b - a) * u + (c - a) * w
			var ix := int(floor((p.x - X0) / STEP))
			var iz := int(floor((p.z - Z0) / STEP))
			if iz < 0 or iz >= NZ:
				continue
			if ix >= 0 and ix < NX:
				var k := iz * NX + ix
				if p.y > top[k]:
					top[k] = p.y
			var iy := int(floor((p.y - Y0) / STEP))
			if iy >= 0 and iy < NY:
				var k2 := iz * NY + iy
				var ax := absf(p.x)
				if ax > side[k2]:
					side[k2] = ax
