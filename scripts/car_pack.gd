class_name CarPack
## The supplied "Traffic Car Pack": five photo-textured cars (saloon + hatchbacks) in one FBX.
## Each car is extracted once into a template (body + front/rear wheel pivots), normalised to
## game space (-Z forward, origin on the ground midway between the axles, real-world scale) and
## textured (the FBX's own texture paths don't resolve). Traffic instantiates copies.

const MODEL := "res://assets/traffic/traffic_cars.fbx"
const SCALE := 6.8                 # model units -> metres (saloon ~4.7 m, hatchbacks ~4.3 m)
const COUNT := 5
const BODY_SHADER := preload("res://shaders/car_body.gdshader")

static var _templates: Array = []
static var _body_mats: Array[ShaderMaterial] = []
static var _lamps := {}
static var _wheel_mat: StandardMaterial3D

## Template i: {"node": Node3D (body + "WheelF"/"WheelR" pivots), "length", "width", "height",
## "wheel_r", "wheelbase"}.
static func template(i: int) -> Dictionary:
	if _templates.is_empty():
		_build()
	return _templates[posmod(i, _templates.size())]

static func count() -> int:
	return COUNT

static func _build() -> void:
	var scene: Node3D = load(MODEL).instantiate()
	_wheel_mat = StandardMaterial3D.new()
	_wheel_mat.albedo_texture = load("res://assets/traffic/wheel.png")
	_wheel_mat.roughness = 0.55
	_wheel_mat.metallic = 0.3
	for k in COUNT:
		var suffix := "" if k == 0 else "_%d" % k
		var body: MeshInstance3D = scene.find_child("Car_%d" % (k + 1), true, false)
		var rear: MeshInstance3D = scene.find_child("arka_teker" + suffix, true, false)
		var front: MeshInstance3D = scene.find_child("on_teker" + suffix, true, false)
		var bm := ShaderMaterial.new()
		bm.shader = BODY_SHADER
		bm.set_shader_parameter("albedo_tex", load("res://assets/traffic/car_%d.png" % (k + 1)))
		var mask_path := "res://assets/traffic/car_%d_lamps.png" % (k + 1)
		if ResourceLoader.exists(mask_path):
			bm.set_shader_parameter("lamp_mask", load(mask_path))
		_body_mats.append(bm)
		# Model space: front at -X, wheels on the ground. Axle midpoint becomes the origin.
		var fx: float = _center(front).x
		var rx: float = _center(rear).x
		var cz: float = _center(body).z
		var wr: float = (_xf(front) * front.mesh.get_aabb()).size.y * 0.5
		var ground: float = _center(front).y - wr
		var mid := Vector3((fx + rx) * 0.5, ground, cz)
		# Rotate -X (front) onto -Z and scale to metres.
		var to_game := Transform3D(Basis(Vector3.UP, deg_to_rad(-90.0)).scaled(Vector3.ONE * SCALE), Vector3.ZERO) * Transform3D(Basis(), -mid)
		var root := Node3D.new()
		root.name = "Car%d" % (k + 1)
		var b := MeshInstance3D.new()
		b.mesh = body.mesh
		b.transform = to_game * _xf(body)
		b.material_override = bm
		b.name = "Body"
		bm.set_shader_parameter("to_car", Projection(b.transform))
		var lt = lamps(k).get("tail", [])
		if lt.size() == 2 and lt[1] != null:
			bm.set_shader_parameter("blink_x", absf(float(lt[1]["pos"][0])) - 0.02)
		root.add_child(b)
		for w in [[front, "WheelF"], [rear, "WheelR"]]:
			var wm: MeshInstance3D = w[0]
			var hub: Vector3 = to_game * _center(wm)
			var pivot := Node3D.new()
			pivot.name = w[1]
			pivot.position = hub
			root.add_child(pivot)
			var m := MeshInstance3D.new()
			m.mesh = wm.mesh
			m.transform = Transform3D(Basis(), -hub) * to_game * _xf(wm)
			m.material_override = _wheel_mat
			pivot.add_child(m)
		# Shadow proxy: body + both wheels as one shadow-only mesh (a wheel's shadow doesn't change
		# as it spins), so each car costs one draw call per shadow cascade instead of three.
		var parts := [[body.mesh, b.transform]]
		for w in [[front, "WheelF"], [rear, "WheelR"]]:
			var piv: Node3D = root.get_node(w[1])
			var wmi: MeshInstance3D = piv.get_child(0)
			parts.append([wmi.mesh, piv.transform * wmi.transform])
			wmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		b.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var sp := MeshInstance3D.new()
		sp.name = "ShadowProxy"
		sp.mesh = _merge_for_shadow(parts)
		sp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		root.add_child(sp)
		var ab: AABB = to_game * _xf(body) * body.mesh.get_aabb()
		_templates.append({
			"node": root,
			"length": ab.size.z,
			"width": ab.size.x,
			"height": ab.size.y + ab.position.y,
			"wheel_r": wr * SCALE,
			"wheelbase": absf(fx - rx) * SCALE,
			"rear_z": ab.end.z,
			"front_z": ab.position.z,
		})
	scene.free()

static func _merge_for_shadow(parts: Array) -> ArrayMesh:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var ix := PackedInt32Array()
	for part in parts:
		var mesh: Mesh = part[0]
		var xf: Transform3D = part[1]
		var nb := xf.basis.inverse().transposed()
		for si in mesh.get_surface_count():
			var arr := mesh.surface_get_arrays(si)
			var sv: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var sn = arr[Mesh.ARRAY_NORMAL]
			var si_idx = arr[Mesh.ARRAY_INDEX]
			var base := v.size()
			for i in sv.size():
				v.append(xf * sv[i])
				n.append((nb * sn[i]).normalized() if sn != null and i < sn.size() else Vector3.UP)
			if si_idx != null and si_idx.size() > 0:
				for i in si_idx.size():
					ix.append(base + si_idx[i])
			else:
				for i in sv.size():
					ix.append(base + i)
	var arrs := []
	arrs.resize(Mesh.ARRAY_MAX)
	arrs[Mesh.ARRAY_VERTEX] = v
	arrs[Mesh.ARRAY_NORMAL] = n
	arrs[Mesh.ARRAY_INDEX] = ix
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrs)
	return am

## Transform of a node relative to the scene root (works outside the tree).
static func _xf(n: Node3D) -> Transform3D:
	var t := Transform3D.IDENTITY
	var cur: Node = n
	while cur != null and cur is Node3D:
		t = (cur as Node3D).transform * t
		cur = cur.get_parent()
	return t

static func _center(mi: MeshInstance3D) -> Vector3:
	return _xf(mi) * mi.mesh.get_aabb().get_center()

## Baked lamp data for car i (see scripts/tools/car_lamp_bake.gd): {"tail": [L, R], "head": [L, R]},
## each {"pos": [x,y,z], "normal": [x,y,z], "size": [..]} in car space, or null.
static func lamps(i: int) -> Dictionary:
	if _lamps.is_empty() and FileAccess.file_exists("res://assets/traffic/car_lamps.json"):
		var d = JSON.parse_string(FileAccess.get_file_as_string("res://assets/traffic/car_lamps.json"))
		if d is Dictionary:
			_lamps = d
	return _lamps.get(str(i), {})

## New instance of car i (independent node tree).
static func instance(i: int) -> Node3D:
	return (template(i)["node"] as Node3D).duplicate()

static func set_wet(on: bool) -> void:
	if _templates.is_empty():
		_build()
	if not on:
		return
	for m in _body_mats:
		m.set_shader_parameter("rough", 0.1)
		m.set_shader_parameter("coat", 1.0)
		m.set_shader_parameter("coat_rough", 0.02)
