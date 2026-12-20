extends Node3D
class_name BikeVisual
## Loads the supplied motorcycle model, splits its wheels out so they can spin,
## and exposes lean / wheel spin / brake light controls.
##
## Local space: origin on the ground halfway between the tyre contact patches,
## -Z is forward, +Y is up.

const MODEL := preload("res://assets/bike/scene.gltf")

## Paint schemes selectable in the garage: [name, target hue (-1 = keep), saturation x, value x, swatch].
## Index 0 is the bike's factory livery.
const PAINTS := [
	["Factory", -1.0, 1.0, 1.0, Color(0, 0, 0, 0)],
	["Racing Blue", 0.66, 1.0, 1.0, Color(0.1, 0.2, 0.75)],
	["Rosso", 0.98, 1.1, 1.25, Color(0.85, 0.08, 0.08)],
	["Midnight", -1.0, 0.15, 0.35, Color(0.12, 0.12, 0.14)],
	["Acid Green", 0.29, 1.0, 1.5, Color(0.35, 0.85, 0.1)],
	["Sunburst", 0.08, 1.1, 1.8, Color(1.0, 0.55, 0.05)],
	["Pearl", -1.0, 0.05, 2.6, Color(0.9, 0.9, 0.92)],
]

## Factory swatch colour of a bike (for the garage paint chips).
static func factory_swatch(d: Dictionary) -> Color:
	match String(d.get("id", "r1")):
		"r1": return Color(0.1, 0.2, 0.75)
		"zx6r": return Color(0.2, 0.75, 0.1)
	return d.get("factory_color", Color(0.1, 0.1, 0.1))

var def: Dictionary = {}       # BikeDefs entry; defaults to the selected bike

var lean_node: Node3D
var dash: DashDisplay
var front_wheel: Node3D
var rear_wheel: Node3D
var wheel_radius := 0.3
var wheelbase := 1.4
var front_hub := Vector3.ZERO
var rear_hub := Vector3.ZERO
var _wheel_angle := 0.0
var _taillight_mats: Array[StandardMaterial3D] = []
var _paint_mats: Array[ShaderMaterial] = []
var _paint_cache := {}

func _ready() -> void:
	if def.is_empty():
		def = BikeDefs.current()
	lean_node = Node3D.new()
	lean_node.name = "Lean"
	add_child(lean_node)
	if def.has("model"):
		var holder := Node3D.new()
		holder.name = "Model"
		lean_node.add_child(holder)
		# Normalise: rotate + scale into bike space, then shift so the origin is on the ground
		# midway between the contact patches (offset measured on the mesh, see BikeDefs).
		holder.transform = Transform3D(Basis(Vector3.UP, deg_to_rad(def["rot_y"])).scaled(Vector3.ONE * float(def["scale"])), -def["offset"])
		var m: Node3D = load(def["model"]).instantiate()
		holder.add_child(m)
		_setup_generic(holder)
	else:
		var model: Node3D = MODEL.instantiate()
		lean_node.add_child(model)
		_setup_model(model)
	_find_race_parts()
	_rig_parts()
	_trim_shadows()
	_merge_shadow_casters()

## Parts whose shadow is always inside a bigger part's shadow (lamps, lenses, reflectors, decals,
## bolts, small brackets) stop casting one: a third fewer draw calls in the shadow pass and the
## shadow on the road is pixel-for-pixel the same.
const NO_SHADOW_RX := "(?i)light|lamp|indicator|reflector|glass|display|decal|bolt|drl|plate|lens|emblem|logo|badge"

func _trim_shadows() -> void:
	var rx := RegEx.new()
	rx.compile(NO_SHADOW_RX)
	var all: Array[MeshInstance3D] = []
	_collect(lean_node, all)
	var n := 0
	for mi in all:
		if mi.mesh == null or mi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			continue
		var small := (_rel_xform(mi) * mi.mesh.get_aabb()).size
		var tiny := maxf(small.x, maxf(small.y, small.z)) < 0.1
		var named := false
		for si in mi.mesh.get_surface_count():
			var m := mi.get_active_material(si)
			var nm := (m.resource_name if m else "") + " " + String(mi.name)
			if rx.search(nm) and not nm.to_lower().contains("windshield"):
				named = true
		if tiny or named:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			n += 1
	if Game.has_flag("bikedump"):
		print("[bike] shadow casting trimmed on %d parts" % n)

## Shadow proxies: every rigid group of parts (frame, steering head, fork slider, each wheel,
## swingarm) casts its shadow as ONE merged shadow-only mesh instead of part by part. The parts
## themselves keep rendering exactly as before (they just stop casting), so the picture is
## identical while each shadow cascade costs a handful of draw calls instead of ~35.
func _merge_shadow_casters() -> void:
	if Game.has_flag("noshadowproxy"):
		return
	var all: Array[MeshInstance3D] = []
	_collect(lean_node, all)
	var groups := {}   # group root -> Array[MeshInstance3D]
	for mi in all:
		if mi.mesh == null or mi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_ON or not mi.visible:
			continue
		if mi.skin != null or not (mi.mesh is ArrayMesh) or (mi.mesh as ArrayMesh).get_blend_shape_count() > 0:
			continue
		if not _shadow_mergeable(mi):
			continue
		# Group under the nearest ancestor made at runtime (a rig pivot, or a model's root):
		# imported nodes below it never move relative to it.
		var root: Node = mi.get_parent()
		var skip := false
		while root != null and root != lean_node and root.owner != null:
			root = root.get_parent()
		var cur: Node = mi
		while cur != null and cur != lean_node:
			if cur.name == "RiderModel" or (cur is Node3D and not (cur as Node3D).visible):
				skip = true
			cur = cur.get_parent()
		if skip or root == null:
			continue
		if not groups.has(root):
			groups[root] = []
		groups[root].append(mi)
	var merged := 0
	for root: Node3D in groups:
		var list: Array = groups[root]
		if list.size() < 2:
			continue
		var by_cull := {}   # double-sided parts keep double-sided shadows
		for mi: MeshInstance3D in list:
			var xf := _rel_xform_to(mi, root)
			var nb := xf.basis.inverse().transposed()
			for si in mi.mesh.get_surface_count():
				var arr := mi.mesh.surface_get_arrays(si)
				var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				var nrm = arr[Mesh.ARRAY_NORMAL]
				var idx = arr[Mesh.ARRAY_INDEX]
				var two := _double_sided(mi.get_active_material(si))
				if not by_cull.has(two):
					by_cull[two] = [PackedVector3Array(), PackedVector3Array(), PackedInt32Array()]
				var acc: Array = by_cull[two]
				var base: int = (acc[0] as PackedVector3Array).size()
				for i in v.size():
					acc[0].append(xf * v[i])
					acc[1].append((nb * nrm[i]).normalized() if nrm != null and i < nrm.size() else Vector3.UP)
				if idx != null and idx.size() > 0:
					for i in idx.size():
						acc[2].append(base + idx[i])
				else:
					for i in v.size():
						acc[2].append(base + i)
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			merged += 1
		var am := ArrayMesh.new()
		for two in by_cull:
			var acc: Array = by_cull[two]
			var arrs := []
			arrs.resize(Mesh.ARRAY_MAX)
			arrs[Mesh.ARRAY_VERTEX] = acc[0]
			arrs[Mesh.ARRAY_NORMAL] = acc[1]
			arrs[Mesh.ARRAY_INDEX] = acc[2]
			am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrs)
			var m := StandardMaterial3D.new()
			m.cull_mode = BaseMaterial3D.CULL_DISABLED if two else BaseMaterial3D.CULL_BACK
			am.surface_set_material(am.get_surface_count() - 1, m)
		var proxy := MeshInstance3D.new()
		proxy.name = "ShadowProxy"
		proxy.mesh = am
		proxy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		proxy.layers = BIKE_LAYER
		root.add_child(proxy)
	if Game.has_flag("bikedump"):
		print("[bike] shadow proxies: %d parts merged into %d groups" % [merged, groups.size()])

## Parts whose shadow can come from a plain merged mesh: opaque, no vertex animation in the shader.
func _shadow_mergeable(mi: MeshInstance3D) -> bool:
	for si in mi.mesh.get_surface_count():
		var m := mi.get_active_material(si)
		if m is BaseMaterial3D:
			var bm := m as BaseMaterial3D
			if bm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED or bm.grow or bm.billboard_mode != BaseMaterial3D.BILLBOARD_DISABLED:
				return false
		elif m is ShaderMaterial:
			var sh := (m as ShaderMaterial).shader
			if sh == null:
				return false
			var code := sh.code
			if code.contains("VERTEX +=") or code.contains("VERTEX =") or code.contains("VERTEX -=") or code.contains("ALPHA") or code.contains("discard"):
				return false
		elif m != null:
			return false
	return true

func _double_sided(m: Material) -> bool:
	if m is BaseMaterial3D:
		return (m as BaseMaterial3D).cull_mode == BaseMaterial3D.CULL_DISABLED
	if m is ShaderMaterial and (m as ShaderMaterial).shader:
		return (m as ShaderMaterial).shader.code.contains("cull_disabled")
	return false

func _setup_model(model: Node3D) -> void:
	var meshes: Array[MeshInstance3D] = []
	_collect(model, meshes)
	# Wheel geometry: whole meshes that belong to one wheel, and shared meshes to split.
	var front_parts: Array = []
	var rear_parts: Array = []
	var split_parts: Array = []
	var tyre_f_aabb := AABB()
	var tyre_r_aabb := AABB()
	for mi in meshes:
		var mname := _mat_name(mi)
		match mname:
			"Front_Tire":
				front_parts.append(mi)
				tyre_f_aabb = mi.mesh.get_aabb()
			"Rear_Tire":
				rear_parts.append(mi)
				tyre_r_aabb = mi.mesh.get_aabb()
			"Rims", "Brake_Discs":
				split_parts.append(mi)
			"Sprocket":
				rear_parts.append(mi)
			"Taillight", "Taillight_Glass":
				var m := _dup_mat(mi)
				if m:
					_taillight_mats.append(m)
			"Main_Decals", "Main_Decals_-_Plastics", "Front_End", "Front_End_-_Plastics":
				if mname == "Main_Decals":
					_strip_ground_quad(mi)
				_make_paintable(mi)
			"Glass", "Windshield":
				var g := _dup_mat(mi)
				if g:
					g.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
					g.albedo_texture = null
					g.albedo_color = Color(0.08, 0.1, 0.13, 0.2)
					g.roughness = 0.05
					g.metallic_specular = 0.25
					g.cull_mode = BaseMaterial3D.CULL_DISABLED
			"Display":
				var dm := _dup_mat(mi)
				if dm:
					dash = DashDisplay.new()
					dash.name = "Dash"
					add_child(dash)
					dash.setup(dm.albedo_texture)
					var vt := dash.get_texture()
					dm.albedo_texture = vt
					dm.emission_enabled = true
					dm.emission_texture = vt
					dm.emission = Color(1, 1, 1)
					dm.emission_energy_multiplier = 0.9
					dm.roughness = 0.15
			"Headlights", "DRLs":
				var h := _dup_mat(mi)
				if h:
					h.emission_enabled = true
					h.emission = Color(1.0, 0.97, 0.9)
					h.emission_energy_multiplier = 3.0
	# Mesh-local hub centres (model space before the importer's root transform).
	var f_center := tyre_f_aabb.get_center()
	var r_center := tyre_r_aabb.get_center()
	wheel_radius = maxf(tyre_f_aabb.size.y, tyre_r_aabb.size.y) * 0.5
	# Convert to our local space through the mesh instance's global transform relative to us.
	var xf: Transform3D = _rel_xform(front_parts[0])
	front_hub = xf * f_center
	rear_hub = xf * r_center
	wheelbase = absf(front_hub.z - rear_hub.z)
	# Re-centre the whole model so origin is midway between contact patches on the ground.
	var ground_y := minf(front_hub.y, rear_hub.y) - wheel_radius
	var mid_z := (front_hub.z + rear_hub.z) * 0.5
	model.position -= Vector3(0, ground_y, mid_z)
	front_hub -= Vector3(0, ground_y, mid_z)
	rear_hub -= Vector3(0, ground_y, mid_z)
	front_hub.x = 0.0
	rear_hub.x = 0.0

	front_wheel = Node3D.new()
	front_wheel.name = "FrontWheel"
	front_wheel.position = front_hub
	lean_node.add_child(front_wheel)
	rear_wheel = Node3D.new()
	rear_wheel.name = "RearWheel"
	rear_wheel.position = rear_hub
	lean_node.add_child(rear_wheel)

	var split_z := (f_center.z + r_center.z) * 0.5
	for mi in front_parts:
		_move_to_wheel(mi, front_wheel)
	for mi in rear_parts:
		_move_to_wheel(mi, rear_wheel)
	for mi in split_parts:
		var halves := _split_mesh(mi.mesh, split_z, f_center.z > r_center.z)
		for i in 2:
			if halves[i] == null:
				continue
			var n := MeshInstance3D.new()
			n.mesh = halves[i]
			n.name = mi.name + ("_F" if i == 0 else "_R")
			var target := front_wheel if i == 0 else rear_wheel
			target.add_child(n)
			n.transform = _wheel_rel(mi, target)
		mi.queue_free()
	_split_levers(model)
	_apply_finishes()

## Render layer for the bike itself, so the reflection probe can leave it out of its capture.
const BIKE_LAYER := 2

## Surface finishes: [metallic, roughness, clearcoat]. Makes the bike read as polished and shiny.
const FINISHES := {
	"Mechanicals-Aluminum": [1.0, 0.24, 0.0],
	"Front_End_-_Aluminum": [1.0, 0.18, 0.0],
	"Main_Decals_-_Aluminum": [1.0, 0.2, 0.0],
	"Exhaust-Aluminum": [1.0, 0.16, 0.0],
	"Muffler-Aluminum": [1.0, 0.2, 0.0],
	"Muffler": [0.9, 0.26, 0.0],
	"Exhaust": [0.9, 0.3, 0.0],
	"Forks": [1.0, 0.06, 0.0],
	"Bolts": [1.0, 0.22, 0.0],
	"Brake_Discs": [1.0, 0.28, 0.0],
	"Sprocket": [0.9, 0.32, 0.0],
	"Chain": [0.8, 0.38, 0.0],
	"Mirrors": [1.0, 0.02, 0.0],
	"Rims": [0.25, 0.12, 1.0],
	"Lights_-_Plastic": [0.2, 0.12, 1.0],
	"Mechanicals": [0.35, 0.45, 0.0],
	"Seats": [0.0, 0.55, 0.0],
	"Display": [0.0, 0.08, 1.0],
}

func _apply_finishes() -> void:
	var all: Array[MeshInstance3D] = []
	_collect(self, all)
	var cache := {}
	for mi in all:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		mi.layers = BIKE_LAYER
		for si in mi.mesh.get_surface_count():
			if mi.get_surface_override_material(si) != null:
				continue   # paint / glass / lights already customised
			var m := mi.mesh.surface_get_material(si) as BaseMaterial3D
			if m == null or not FINISHES.has(m.resource_name):
				continue
			var d: BaseMaterial3D = cache.get(m)
			if d == null:
				d = m.duplicate()
				var f: Array = FINISHES[m.resource_name]
				d.metallic = f[0]
				d.roughness = f[1]
				d.metallic_specular = 0.6
				d.roughness_texture = null
				d.metallic_texture = null
				if f[2] > 0.0:
					d.clearcoat_enabled = true
					d.clearcoat = f[2]
					d.clearcoat_roughness = 0.05
				if m.resource_name == "Mirrors":
					d.albedo_color = Color(0.92, 0.93, 0.95)
				cache[m] = d
			mi.set_surface_override_material(si, d)

func _wheel_rel(mi: MeshInstance3D, target: Node3D) -> Transform3D:
	return _rel_xform_node(target).affine_inverse() * _rel_xform(mi)

func _move_to_wheel(mi: MeshInstance3D, target: Node3D) -> void:
	var t := _wheel_rel(mi, target)
	mi.get_parent().remove_child(mi)
	target.add_child(mi)
	mi.transform = t

## Transform of a node relative to this BikeVisual (works before entering the tree).
func _rel_xform(n: Node3D) -> Transform3D:
	return _rel_xform_node(n)

func _rel_xform_node(n: Node3D) -> Transform3D:
	var t := Transform3D.IDENTITY
	var cur: Node = n
	while cur != null and cur != self:
		if cur is Node3D:
			t = (cur as Node3D).transform * t
		cur = cur.get_parent()
	return t

func _collect(n: Node, out: Array[MeshInstance3D]) -> void:
	if n is MeshInstance3D:
		out.append(n)
	for c in n.get_children():
		_collect(c, out)

func _mat_name(mi: MeshInstance3D) -> String:
	if mi.mesh == null or mi.mesh.get_surface_count() == 0:
		return ""
	var m := mi.mesh.surface_get_material(0)
	return m.resource_name if m else ""

func _dup_mat(mi: MeshInstance3D) -> BaseMaterial3D:
	var m := mi.mesh.surface_get_material(0)
	if not (m is BaseMaterial3D):
		return null
	var d: BaseMaterial3D = m.duplicate()
	mi.set_surface_override_material(0, d)
	return d

## Splits a mesh's triangles into [front, rear] halves by triangle centroid z.
func _split_mesh(mesh: Mesh, split_z: float, front_is_positive: bool) -> Array:
	var out := [null, null]
	var sts := [SurfaceTool.new(), SurfaceTool.new()]
	var counts := [0, 0]
	for si in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(si)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var uvs = arrays[Mesh.ARRAY_TEX_UV]
		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var has_uv: bool = uvs != null and uvs.size() == verts.size()
		for st in sts:
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			st.set_material(mesh.surface_get_material(si))
		var tri_count := idx.size() / 3
		for t in tri_count:
			var a := idx[t * 3]
			var b := idx[t * 3 + 1]
			var c := idx[t * 3 + 2]
			var cz := (verts[a].z + verts[b].z + verts[c].z) / 3.0
			var is_front := (cz > split_z) == front_is_positive
			var k := 0 if is_front else 1
			var st: SurfaceTool = sts[k]
			for v in [a, b, c]:
				st.set_normal(norms[v])
				if has_uv:
					st.set_uv(uvs[v])
				st.add_vertex(verts[v])
			counts[k] += 1
	for k in 2:
		if counts[k] > 0:
			out[k] = sts[k].commit()
	return out

## Fork travel (metres): the chassis dives but the front wheel stays on the road.
func set_front_compression(m: float) -> void:
	m = clampf(m, -0.02, 0.08)
	if fork_slider:
		# Fork lowers, axle and wheel slide up the fork axis (the stanchions stay in the yokes).
		fork_slider.position = _axis_d * (m / maxf(_axis_d.y, 0.5))
	elif front_wheel:
		front_wheel.position = front_hub + Vector3(0, m, 0)

## Rear suspension travel (m): the chassis lowers onto the shock, the rear wheel stays on the road.
func set_rear_compression(m: float) -> void:
	m = clampf(m, -0.03, 0.07)
	if swingarm:
		# The swingarm rotates about its pivot so the rear axle rises by m.
		var arm := rear_hub - _swing_pivot
		var len_a := Vector2(arm.z, arm.y).length()
		swingarm.basis = Basis(Vector3.RIGHT, -asin(clampf(m / maxf(len_a, 0.2), -0.5, 0.5)))
	elif rear_wheel:
		rear_wheel.position = rear_hub + Vector3(0, m, 0)

# --- separated mechanical parts (baked by scripts/tools/part_islands.gd, see BikeParts) ---
var steer_pivot: Node3D       # turns about the steering axis
var fork_slider: Node3D       # child of steer_pivot: slides along the fork axis
var swingarm: Node3D          # rotates about the swingarm pivot
var steer_angle := 0.0
var _axis_o := Vector3.ZERO
var _axis_d := Vector3.UP
var _swing_pivot := Vector3.ZERO

func _rig_parts() -> void:
	var path := "res://assets/bikes/parts_%s.res" % String(def.get("id", "r1"))
	if not ResourceLoader.exists(path) or Game.has_flag("nopartsrig"):
		return
	var res: Resource = load(path)
	var entries: Array = res.get_meta("entries")
	_axis_o = res.get_meta("axis_o")
	_axis_d = res.get_meta("axis_d")
	_swing_pivot = res.get_meta("swing_pivot")
	steer_pivot = Node3D.new()
	steer_pivot.name = "SteerPivot"
	steer_pivot.position = _axis_o
	lean_node.add_child(steer_pivot)
	fork_slider = Node3D.new()
	fork_slider.name = "ForkSlider"
	steer_pivot.add_child(fork_slider)
	swingarm = Node3D.new()
	swingarm.name = "Swingarm"
	swingarm.position = _swing_pivot
	lean_node.add_child(swingarm)
	# Group the triangle lists per source surface, cut them out, and rebuild the sources.
	var by_src := {}      # [path, surface] -> {group: PackedInt32Array}
	for e in entries:
		var key: String = "%s|%d" % [e["path"], e["surface"]]
		if not by_src.has(key):
			by_src[key] = {}
		var g: String = e["group"]
		var cur: PackedInt32Array = by_src[key].get(g, PackedInt32Array())
		cur.append_array(e["idx"])
		by_src[key][g] = cur
	var parents := {"upper": steer_pivot, "lower": fork_slider, "swing": swingarm}
	var origins := {"upper": _axis_o, "lower": _axis_o, "swing": _swing_pivot}
	var cut := {}         # MeshInstance3D -> {surface: {tri_start: true}}
	for key in by_src:
		var parts: PackedStringArray = String(key).split("|")
		var mi := lean_node.get_node_or_null(NodePath(parts[0])) as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var si := int(parts[1])
		if si >= mi.mesh.get_surface_count():
			continue
		var arrays := mi.mesh.surface_get_arrays(si)
		var mat := mi.get_active_material(si)
		var xf := _rel_xform_to(mi, lean_node)
		for g in by_src[key]:
			var idx: PackedInt32Array = by_src[key][g]
			var a2 := arrays.duplicate()
			a2[Mesh.ARRAY_INDEX] = idx
			var am := ArrayMesh.new()
			am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a2)
			var piece := MeshInstance3D.new()
			piece.name = "%s_%s" % [mi.name, g]
			piece.mesh = am
			piece.set_surface_override_material(0, mat)
			piece.layers = mi.layers
			piece.cast_shadow = mi.cast_shadow
			(parents[g] as Node3D).add_child(piece)
			piece.transform = Transform3D(Basis(), -(origins[g] as Vector3)) * xf
			if not cut.has(mi):
				cut[mi] = {}
			if not cut[mi].has(si):
				cut[mi][si] = {}
			var tri_set: Dictionary = cut[mi][si]
			for t in range(0, idx.size(), 3):
				tri_set[Vector3i(idx[t], idx[t + 1], idx[t + 2])] = true
	for mi in cut:
		var src: Mesh = mi.mesh
		var out := ArrayMesh.new()
		var mats: Array = []       # active material of each surface kept in the new mesh
		for si in src.get_surface_count():
			var arrays := src.surface_get_arrays(si)
			if cut[mi].has(si):
				var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
				var keep := PackedInt32Array()
				var tri_set: Dictionary = cut[mi][si]
				for t in range(0, idx.size(), 3):
					if not tri_set.has(Vector3i(idx[t], idx[t + 1], idx[t + 2])):
						keep.append_array([idx[t], idx[t + 1], idx[t + 2]])
				if keep.is_empty():
					continue           # the whole surface moved to a part
				arrays[Mesh.ARRAY_INDEX] = keep
			mats.append(mi.get_active_material(si))
			out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			out.surface_set_material(out.get_surface_count() - 1, src.surface_get_material(si))
		if out.get_surface_count() == 0:
			mi.visible = false
			continue
		mi.mesh = out
		for si in mats.size():
			mi.set_surface_override_material(si, mats[si] if mats[si] != out.surface_get_material(si) else null)
	# The front wheel rides on the fork lowers; the levers on the handlebars; the rear wheel on
	# the swingarm.
	for n in [front_wheel]:
		if n:
			var g: Transform3D = n.transform
			n.get_parent().remove_child(n)
			fork_slider.add_child(n)
			n.transform = Transform3D(Basis(), -_axis_o) * g
	for n in [brake_lever, clutch_lever]:
		if n:
			var g2: Transform3D = n.transform
			n.get_parent().remove_child(n)
			steer_pivot.add_child(n)
			n.transform = Transform3D(Basis(), -_axis_o) * g2
	if rear_wheel:
		var g3 := rear_wheel.transform
		rear_wheel.get_parent().remove_child(rear_wheel)
		swingarm.add_child(rear_wheel)
		rear_wheel.transform = Transform3D(Basis(), -_swing_pivot) * g3
	_front_wheel_rest = front_wheel.position if front_wheel else Vector3.ZERO

var _front_wheel_rest := Vector3.ZERO

## Steering angle (rad, + = bars turned right / front wheel pointing right) about the steering axis.
func set_steer(a: float) -> void:
	steer_angle = a
	if steer_pivot:
		steer_pivot.basis = Basis(_axis_d, -a)

## Transform (bike leaning frame) that the handlebars currently have relative to straight ahead:
## the rider's hands follow it.
func steer_xform() -> Transform3D:
	if steer_pivot == null:
		return Transform3D.IDENTITY
	var r := Basis(_axis_d, -steer_angle)
	return Transform3D(r, _axis_o - r * _axis_o)

## Lean (roll) in radians, positive = lean right.
func set_lean(angle: float) -> void:
	lean_node.rotation.z = -angle

## Advance wheel spin by the distance travelled.
func roll(distance: float) -> void:
	_wheel_angle = fmod(_wheel_angle - distance / maxf(wheel_radius, 0.05), TAU)
	front_wheel.rotation.x = _wheel_angle
	rear_wheel.rotation.x = _wheel_angle

# --- brake (right) and clutch (left) levers, cut out of the merged mesh so they can pivot ---
const LEVER_MAX_ANGLE := deg_to_rad(18.0)
var brake_lever: Node3D
var clutch_lever: Node3D

## Axis the lever swings about (perpendicular to the bar, roughly "up"); for side +1 / -1.
static func lever_axis(d: Dictionary, side: float) -> Vector3:
	var gi: Vector3 = d["grip_in"] * Vector3(side, 1, 1)
	var go: Vector3 = d["grip_out"] * Vector3(side, 1, 1)
	var a := (go - gi).normalized()
	return (Vector3.UP - a * Vector3.UP.dot(a)).normalized()

## Rotation of a lever for pull 0..1 (moves the lever end back towards the grip).
static func lever_basis(d: Dictionary, side: float, pull: float) -> Basis:
	return Basis(lever_axis(d, side), -side * LEVER_MAX_ANGLE * clampf(pull, 0.0, 1.0))

static func lever_pivot(d: Dictionary, side: float) -> Vector3:
	var p: Vector3 = d["lever_pivot"]
	return Vector3(p.x * side, p.y, p.z)

func _split_levers(model: Node3D) -> void:
	var all: Array[MeshInstance3D] = []
	_collect(model, all)
	var box_min: Vector3 = def.get("lever_box_min", Vector3(0.236, 0.885, -0.53))
	var box_max: Vector3 = def.get("lever_box_max", Vector3(0.385, 0.97, -0.44))
	var whole_tri: bool = def.has("model")     # generic bikes: only triangles entirely inside the box
	var only: Array = def.get("lever_meshes", [])
	var parts := {1.0: SurfaceTool.new(), -1.0: SurfaceTool.new()}
	var counts := {1.0: 0, -1.0: 0}
	var lever_mat: Material = null
	for mi in all:
		if not def.has("model") and _mat_name(mi) != "Front_End_-_Aluminum":
			continue
		if not only.is_empty() and not String(mi.name) in only:
			continue
		if def.has("model"):
			var ab: AABB = _rel_xform(mi) * mi.mesh.get_aabb()
			var bb := AABB(box_min, box_max - box_min)
			var bm := AABB(Vector3(-box_max.x, box_min.y, box_min.z), box_max - box_min)
			if not (ab.intersects(bb) or ab.intersects(bm)):
				continue
		var xf := _rel_xform(mi)
		var src := mi.mesh
		var out := ArrayMesh.new()
		for si in src.get_surface_count():
			var arrays := src.surface_get_arrays(si)
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
			var uvs = arrays[Mesh.ARRAY_TEX_UV]
			var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			lever_mat = src.surface_get_material(si)
			var keep := PackedInt32Array()
			for side in [1.0, -1.0]:
				if counts[side] == 0:
					parts[side].begin(Mesh.PRIMITIVE_TRIANGLES)
					parts[side].set_material(lever_mat)
			for t in idx.size() / 3:
				var tri := [idx[t * 3], idx[t * 3 + 1], idx[t * 3 + 2]]
				var cen := (xf * verts[tri[0]] + xf * verts[tri[1]] + xf * verts[tri[2]]) / 3.0
				var side := signf(cen.x)
				var inside := _in_box(cen, box_min, box_max)
				if inside and whole_tri:
					for v in tri:
						if not _in_box(xf * verts[v], box_min, box_max):
							inside = false
				if inside:
					var piv := lever_pivot(def, side)
					for v in tri:
						parts[side].set_normal(xf.basis * norms[v])
						if uvs != null and uvs.size() == verts.size():
							parts[side].set_uv(uvs[v])
						parts[side].add_vertex(xf * verts[v] - piv)
					counts[side] += 1
				else:
					keep.append_array(tri)
			arrays[Mesh.ARRAY_INDEX] = keep
			out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			out.surface_set_material(si, lever_mat)
		mi.mesh = out
	for side in [1.0, -1.0]:
		if counts[side] == 0:
			continue
		var pivot := Node3D.new()
		pivot.name = "BrakeLever" if side > 0 else "ClutchLever"
		pivot.position = lever_pivot(def, side)
		lean_node.add_child(pivot)
		var lm := MeshInstance3D.new()
		lm.mesh = parts[side].commit()
		pivot.add_child(lm)
		if side > 0:
			brake_lever = pivot
		else:
			clutch_lever = pivot

static func _in_box(p: Vector3, lo: Vector3, hi: Vector3) -> bool:
	var q := Vector3(absf(p.x), p.y, p.z)
	return q.x > lo.x and q.x < hi.x and q.y > lo.y and q.y < hi.y and q.z > lo.z and q.z < hi.z

func set_levers(brake: float, clutch: float) -> void:
	if brake_lever:
		brake_lever.basis = lever_basis(def, 1.0, brake)
	if clutch_lever:
		clutch_lever.basis = lever_basis(def, -1.0, clutch)

# --- working rear-view mirrors ---
var mirror_viewport: SubViewport
var mirror_camera: Camera3D
var _mirror_mats: Array[ShaderMaterial] = []
var _mirror_glass: Array[MeshInstance3D] = []
var _mirror_frame := 0
var mirror_half_rate := false
var mirror_far_view := false     # set by Rider in the chase view

## Rebuilds the mirror glass with planar UVs and a material that shows the rear camera image.
## `live` = render a real rear view (costs one extra low-res render per frame).
func enable_mirrors(live: bool) -> void:
	var all: Array[MeshInstance3D] = []
	_collect(self, all)
	if live:
		mirror_viewport = SubViewport.new()
		mirror_viewport.size = Vector2i(512, 160)
		mirror_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		mirror_viewport.msaa_3d = Viewport.MSAA_DISABLED
		mirror_viewport.positional_shadow_atlas_size = 0
		add_child(mirror_viewport)
		mirror_camera = Camera3D.new()
		mirror_camera.fov = 26.0
		mirror_camera.near = 0.3
		mirror_camera.far = 400.0
		mirror_camera.cull_mask = 0xFFFFF & ~BIKE_LAYER & ~ComicPost.LAYER
		mirror_viewport.add_child(mirror_camera)
		mirror_camera.current = true
	var generic: bool = def.has("model")
	for mi in all:
		if generic:
			if not String(mi.name) in def.get("mirror_meshes", []):
				continue
		elif _mat_name(mi) != "Mirrors":
			continue
		var xf := _rel_xform(mi)
		# Generic models: the glass is the set of rear-facing triangles out on the mirror heads; the
		# housing stays. (The R1 has a separate glass material.)
		var side_pts := {-1.0: [], 1.0: []}
		var rebuilt := ArrayMesh.new()
		for si in mi.mesh.get_surface_count():
			var arrays := mi.mesh.surface_get_arrays(si)
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL] if arrays[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
			var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			var keep := PackedInt32Array()
			for t in idx.size() / 3:
				var tri := [xf * verts[idx[t * 3]], xf * verts[idx[t * 3 + 1]], xf * verts[idx[t * 3 + 2]]]
				var cx: float = (tri[0].x + tri[1].x + tri[2].x) / 3.0
				var is_glass := true
				if generic:
					# Facing from the model's own vertex normals (winding differs between models:
					# the ZX-6R's is reversed, which made the glass look forward-facing).
					var fn: Vector3 = (tri[1] - tri[0]).cross(tri[2] - tri[0])
					if norms.size() == verts.size():
						var vn := xf.basis * (norms[idx[t * 3]] + norms[idx[t * 3 + 1]] + norms[idx[t * 3 + 2]])
						if vn.length() > 1e-6 and fn.length() > 1e-9:
							fn = fn * signf(fn.dot(vn))
					is_glass = fn.length() > 1e-9 and fn.normalized().z > 0.6 and absf(cx) > 0.22
				if is_glass:
					side_pts[signf(cx)].append_array(tri)
				else:
					keep.append_array([idx[t * 3], idx[t * 3 + 1], idx[t * 3 + 2]])
			if generic:
				arrays[Mesh.ARRAY_INDEX] = keep
				if not keep.is_empty():
					rebuilt.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
					rebuilt.surface_set_material(rebuilt.get_surface_count() - 1, mi.get_active_material(si))
			if not generic:
				break
		for side: float in [-1.0, 1.0]:
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			var pts: Array = side_pts[side]
			if pts.is_empty():
				continue
			var lo: Vector3 = pts[0]
			var hi: Vector3 = pts[0]
			for p: Vector3 in pts:
				lo = lo.min(p)
				hi = hi.max(p)
			for p: Vector3 in pts:
				# u: 0 at the inner edge .. 1 at the outer edge; v: 0 top .. 1 bottom.
				var u := (absf(p.x) - minf(absf(lo.x), absf(hi.x))) / maxf(absf(hi.x - lo.x), 0.001)
				var v := 1.0 - (p.y - lo.y) / maxf(hi.y - lo.y, 0.001)
				st.set_uv(Vector2(u, v))
				st.set_normal(Vector3.BACK)
				st.add_vertex(p)
			var glass := MeshInstance3D.new()
			glass.mesh = st.commit()
			glass.layers = BIKE_LAYER
			glass.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			var m := ShaderMaterial.new()
			m.shader = preload("res://shaders/mirror.gdshader")
			m.set_shader_parameter("live", live)
			if live:
				m.set_shader_parameter("rear_view", mirror_viewport.get_texture())
			# The rear camera looks backwards, so world-left is on the image's right. The left mirror
			# shows the right half (outer edge = far right of the image), the right mirror the left half.
			if side < 0:
				m.set_shader_parameter("u_start", 0.5)
				m.set_shader_parameter("u_dir", 1.0)
			else:
				m.set_shader_parameter("u_start", 0.5)
				m.set_shader_parameter("u_dir", -1.0)
			glass.material_override = m
			lean_node.add_child(glass)
			glass.position = Vector3.ZERO
			# Nudge the glass a hair towards the rider so it sits on top of the original face.
			glass.position.z += 0.0015
			_mirror_mats.append(m)
			_mirror_glass.append(glass)
		if generic:
			mi.mesh = rebuilt
			for si in rebuilt.get_surface_count():
				mi.set_surface_override_material(si, null)
		else:
			mi.visible = false

## Keep the rear camera behind the rider, looking backwards (call every frame).
func update_mirrors() -> void:
	if mirror_camera == null:
		return
	var lt := lean_node.global_transform
	var o := lt * (def["mirror_cam"] as Vector3)
	mirror_camera.global_transform = Transform3D(Basis(), o).looking_at(o + lt.basis.z * 10.0 - lt.basis.y * 0.6, lt.basis.y)
	# Medium graphics: refresh the mirrors every other frame to halve their cost.
	# Chase view: the mirrors are a few pixels tall, every 4th frame is indistinguishable.
	var every := 1
	if Game.mirror_quality <= 1 or mirror_half_rate:
		every = 2
	if mirror_far_view:
		every = 4
	if every > 1:
		_mirror_frame += 1
		mirror_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE if _mirror_frame % every == 0 else SubViewport.UPDATE_DISABLED
	else:
		mirror_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS

# --- rain: wetter, glossier surfaces + droplet overlay pass on everything ---
var wet_material: ShaderMaterial

func set_wet(on: bool) -> void:
	if not on:
		return
	wet_material = ShaderMaterial.new()
	wet_material.shader = preload("res://shaders/wet_drops.gdshader")
	_build_body_sims()
	wet_material.render_priority = 1
	var all: Array[MeshInstance3D] = []
	_collect(self, all)
	var done := {}
	for mi in all:
		if mi.mesh == null or mi in _mirror_glass:
			continue
		for si in mi.mesh.get_surface_count():
			var m := mi.get_active_material(si)
			if m == null:
				continue
			if done.has(m):
				mi.set_surface_override_material(si, done[m])
				continue
			if m is BaseMaterial3D:
				var b := m as BaseMaterial3D
				if b.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED or b.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED:
					continue
				var w: BaseMaterial3D = b.duplicate()
				w.roughness = clampf(b.roughness * 0.5, 0.05, 0.4)
				w.metallic_specular = maxf(b.metallic_specular, 0.7)
				w.clearcoat_enabled = true
				w.clearcoat = 1.0
				w.clearcoat_roughness = 0.02
				w.next_pass = wet_material
				done[m] = w
				mi.set_surface_override_material(si, w)
			elif m is ShaderMaterial and (m as ShaderMaterial).shader == preload("res://shaders/bike_paint.gdshader"):
				var sm: ShaderMaterial = (m as ShaderMaterial).duplicate()
				sm.set_shader_parameter("roughness", 0.03)
				sm.next_pass = wet_material
				done[m] = sm
				mi.set_surface_override_material(si, sm)
				var i := _paint_mats.find(m)
				if i >= 0:
					_paint_mats[i] = sm

# Simulated drops on the bodywork: one sim for the sides (bike z/y plane), one for the top
# surfaces (x/z plane). 1 px ~ 2.3 mm.
const SIDE_DOMAIN := Rect2(-1.2, 0.0, 2.4, 1.6)     # z range, y range (metres)
const TOP_DOMAIN := Rect2(-0.6, -1.2, 1.2, 2.4)     # x range, z range
var side_sim: DropSim
var top_sim: DropSim
var _body_frame := 0

func _build_body_sims() -> void:
	if Game.effects_quality <= 0:
		return
	var a: Array = DropSim.create(Vector2i(1024, 680))
	add_child(a[0])
	side_sim = a[1]
	var b: Array = DropSim.create(Vector2i(512, 1024))
	add_child(b[0])
	top_sim = b[1]
	for sim: DropSim in [side_sim, top_sim]:
		sim.r_min = 0.9
		sim.r_max = 3.2
		sim.run_radius = 4.2
		sim.trail_spacing = 5.0
	side_sim.max_drops = 1000 if Game.effects_quality >= 2 else 600
	side_sim.spawn_rate = 360.0
	top_sim.max_drops = 600 if Game.effects_quality >= 2 else 380
	top_sim.spawn_rate = 240.0
	wet_material.set_shader_parameter("side_map", a[0].get_texture())
	wet_material.set_shader_parameter("top_map", b[0].get_texture())
	wet_material.set_shader_parameter("side_domain", Vector4(SIDE_DOMAIN.position.x, SIDE_DOMAIN.position.y, SIDE_DOMAIN.size.x, SIDE_DOMAIN.size.y))
	wet_material.set_shader_parameter("top_domain", Vector4(TOP_DOMAIN.position.x, TOP_DOMAIN.position.y, TOP_DOMAIN.size.x, TOP_DOMAIN.size.y))
	wet_material.set_shader_parameter("use_sim", true)
	# Pre-warm: the bike has been out in the rain for a while already.
	side_sim.flow = Vector2(0, 90)
	top_sim.flow = Vector2.ZERO
	top_sim.run_radius = 99.0
	for k in 150:
		side_sim.step(1.0 / 30.0)
		top_sim.step(1.0 / 30.0)

func set_wet_speed(v01: float) -> void:
	if wet_material == null:
		return
	wet_material.set_shader_parameter("speed", v01)
	wet_material.set_shader_parameter("world_to_bike", lean_node.global_transform.affine_inverse())
	if side_sim:
		# The two bodywork sims update on alternate frames (each with a double time step).
		_body_frame += 1
		var dt := get_process_delta_time() * 2.0
		# Map y is down (= world down). Airflow pushes drops backwards (+z = +x in the side map).
		side_sim.flow = Vector2(lerpf(0.0, 2600.0, v01 * v01), 90.0)
		side_sim.run_radius = lerpf(4.2, 1.6, v01)
		side_sim.max_speed = lerpf(120.0, 2400.0, v01)
		if _body_frame % 2 == 0:
			side_sim.step(dt)
		# Top surfaces: no gravity run, wind sweeps drops backwards (+z = +y in the top map).
		top_sim.flow = Vector2(0.0, lerpf(0.0, 2600.0, v01 * v01))
		top_sim.run_radius = lerpf(99.0, 1.4, clampf(v01 * 3.0, 0.0, 1.0))
		top_sim.max_speed = lerpf(10.0, 2400.0, v01)
		if _body_frame % 2 == 1:
			top_sim.step(dt)

# --- race effects: glowing brake disc, exhaust flames ---
var _flame_light: OmniLight3D
var _flame_dur := 0.1
var _flame_str := 0.0
var exhaust_tip := Vector3(0.2, 0.45, 0.85)   # bike space (leaning frame)
var _disc_mats: Array[StandardMaterial3D] = []
var _disc_heat := 0.0
var _flame: MeshInstance3D
var _flame_mat: ShaderMaterial
var _flame_t := 0.0

func _find_race_parts() -> void:
	var all: Array[MeshInstance3D] = []
	_collect(lean_node, all)
	var ex_m: Array = def.get("exhaust_mats", [])
	var ex_n: Array = def.get("exhaust_meshes", [])
	var dc_m: Array = def.get("disc_mats", [])
	var dc_n: Array = def.get("disc_meshes", [])
	var ex_box := AABB()
	var have_ex := false
	var ex_pts := PackedVector3Array()
	var done := {}
	for mi in all:
		if mi.mesh == null:
			continue
		var mname := _mat_name(mi)
		var xf := _rel_xform_to(mi, lean_node)
		if String(mi.name) in ex_n or mname in ex_m:
			var ab: AABB = xf * mi.mesh.get_aabb()
			if ab.get_center().x > 0.0 or not have_ex:     # the right-hand silencer
				ex_box = ab if not have_ex else ex_box.merge(ab)
				have_ex = true
				for si in mi.mesh.get_surface_count():
					for vtx: Vector3 in mi.mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX]:
						ex_pts.append(xf * vtx)
		var is_disc := String(mi.name) in dc_n or mname in dc_m
		# Front disc only (the one that does the work): R1 discs are split into _F/_R halves.
		if is_disc and (mi.get_parent() == front_wheel or not mname in dc_m):
			for si in mi.mesh.get_surface_count():
				var src := mi.get_active_material(si) as BaseMaterial3D
				if src == null:
					continue
				var m: StandardMaterial3D = done.get(src)
				if m == null:
					m = (src as BaseMaterial3D).duplicate() if src is StandardMaterial3D else StandardMaterial3D.new()
					m.emission_enabled = true
					m.emission = Color(1.0, 0.32, 0.05)
					m.emission_energy_multiplier = 0.0
					done[src] = m
					_disc_mats.append(m)
				mi.set_surface_override_material(si, m)
	if have_ex:
		exhaust_tip = Vector3(ex_box.get_center().x, ex_box.position.y + ex_box.size.y * 0.62, ex_box.end.z)
		_fit_outlet(ex_pts)
	# Flame: a ray-marched volume (turbulent 3D noise in a cone) anchored in the silencer outlet and
	# aligned with it, a hot glow at the lip, and a brief orange light for the bigger pops.
	_flame = MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(FLAME_W * 2.0, FLAME_W * 2.0, FLAME_L)
	_flame.mesh = bm
	_flame_mat = ShaderMaterial.new()
	_flame_mat.shader = preload("res://shaders/exhaust_flame.gdshader")
	_flame_mat.set_shader_parameter("half_w", FLAME_W)
	_flame_mat.set_shader_parameter("length", FLAME_L)
	_flame_mat.set_shader_parameter("radius0", exhaust_radius)
	_flame.material_override = _flame_mat
	_flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_flame_pivot = Node3D.new()
	lean_node.add_child(_flame_pivot)
	_flame_pivot.position = exhaust_tip - exhaust_dir * 0.015      # starts just inside the lip
	var up_ref := Vector3.UP if absf(exhaust_dir.y) < 0.9 else Vector3.RIGHT
	_flame_pivot.basis = Basis.looking_at(-exhaust_dir, up_ref)   # local +Z = out of the pipe
	_flame_pivot.add_child(_flame)
	_flame.position = Vector3(0, 0, FLAME_L * 0.5)
	_flame_pivot.visible = false
	if Game.effects_quality >= 1:
		_flame_light = OmniLight3D.new()
		_flame_light.light_color = Color(1.0, 0.5, 0.15)
		_flame_light.omni_range = 1.5
		_flame_light.light_energy = 0.0
		_flame_light.shadow_enabled = false
		_flame_light.visible = false
		lean_node.add_child(_flame_light)
		_flame_light.position = exhaust_tip + exhaust_dir * 0.2

const FLAME_L := 0.5
const FLAME_W := 0.11
var exhaust_dir := Vector3(0, 0.15, 1).normalized()
var exhaust_radius := 0.035
var _flame_pivot: Node3D

## Outlet of the silencer from its vertices: principal axis of the rearmost part, the outlet at the
## rear end of that axis, the pipe radius from the spread of the end ring.
func _fit_outlet(pts: PackedVector3Array) -> void:
	if pts.size() < 12:
		return
	var zmax := -1e9
	for q in pts:
		zmax = maxf(zmax, q.z)
	var tail := PackedVector3Array()
	for q in pts:
		if q.z > zmax - 0.32:
			tail.append(q)
	var c := Vector3.ZERO
	for q in tail:
		c += q
	c /= tail.size()
	# Covariance -> principal axis by power iteration.
	var cov := [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
	for q in tail:
		var d := q - c
		cov[0] += d * d.x
		cov[1] += d * d.y
		cov[2] += d * d.z
	var ax := Vector3(0, 0.2, 1).normalized()
	for it in 24:
		ax = Vector3(cov[0].dot(ax), cov[1].dot(ax), cov[2].dot(ax)).normalized()
	if ax.z < 0.0:
		ax = -ax
	# Exhausts point backwards and a little up; reject a nonsense fit.
	var bulk_ok := ax.z >= 0.5 and ax.y >= -0.2
	if not bulk_ok:
		ax = Vector3(0, 0.3, 1).normalized()
	# Refine with the outlet ring itself: the end ring of a pipe lies in a plane whose normal is the
	# pipe axis (robust for short, wide canisters where the bulk axis is ambiguous).
	var ring := PackedVector3Array()
	var rc := Vector3.ZERO
	for it in 4:
		var tmax := -1e9
		for q in tail:
			tmax = maxf(tmax, (q - c).dot(ax))
		ring = PackedVector3Array()
		for q in tail:
			if (q - c).dot(ax) > tmax - 0.03:
				ring.append(q)
		rc = Vector3.ZERO
		for q in ring:
			rc += q
		rc /= ring.size()
		var rcv := [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
		for q in ring:
			var d := q - rc
			rcv[0] += d * d.x
			rcv[1] += d * d.y
			rcv[2] += d * d.z
		var tr: float = rcv[0].x + rcv[1].y + rcv[2].z
		# Smallest eigenvector = largest of (tr*I - C).
		var nrm := ax
		for k in 30:
			nrm = Vector3(tr * nrm.x - rcv[0].dot(nrm), tr * nrm.y - rcv[1].dot(nrm), tr * nrm.z - rcv[2].dot(nrm)).normalized()
		if nrm.z < 0.0:
			nrm = -nrm
		if not bulk_ok and nrm.z > 0.45 and nrm.y > -0.2:
			ax = nrm
	var rad := 0.0
	for q in ring:
		var d := q - rc
		rad += (d - ax * d.dot(ax)).length()
	rad /= ring.size()
	exhaust_tip = rc
	exhaust_dir = ax
	exhaust_radius = clampf(rad * 0.75, 0.018, 0.05)
	if Game.has_flag("exlog"):
		print("[exhaust] %s tip=%s dir=%s r=%.3f tail=%d ring=%d" % [def.get("id"), exhaust_tip, exhaust_dir, exhaust_radius, tail.size(), ring.size()])

func _rel_xform_to(n: Node3D, root: Node3D) -> Transform3D:
	var t := Transform3D.IDENTITY
	var cur: Node = n
	while cur != null and cur != root:
		if cur is Node3D:
			t = (cur as Node3D).transform * t
		cur = cur.get_parent()
	return t

## Exhaust pop: a flame out of the silencer (after `delay` seconds).
func flame(delay: float = 0.0, strength: float = 1.0) -> void:
	if _flame == null:
		return
	if delay > 0.0:
		get_tree().create_timer(delay).timeout.connect(func(): flame(0.0, strength))
		return
	_flame_dur = 0.09 + 0.12 * strength
	_flame_t = _flame_dur
	_flame_str = maxf(strength, _flame_str if _flame_t > 0.0 else 0.0)
	_flame_mat.set_shader_parameter("seed", randf() * 50.0)

## Brake heat 0..1 from braking hard at speed; the front disc glows past ~half.
func update_race_fx(dt: float, brake: float, speed: float) -> void:
	var heat_in := brake * brake * clampf(speed / 60.0, 0.0, 1.0)
	_disc_heat = clampf(_disc_heat + (heat_in * 0.9 - 0.18 * _disc_heat - 0.02) * dt, 0.0, 1.0)
	var glow := smoothstep(0.35, 1.0, _disc_heat)
	for m in _disc_mats:
		m.emission_energy_multiplier = glow * 2.5
		m.emission = Color(1.0, 0.25 + 0.25 * glow, 0.04)
	if _flame:
		_flame_t -= dt
		var on := _flame_t > 0.0
		_flame_pivot.visible = on
		if on:
			# Burst: shoots out fast, flickers, then sucks back into the pipe.
			var u := 1.0 - _flame_t / _flame_dur
			var env := smoothstep(0.0, 0.1, u) * (1.0 - smoothstep(0.5, 1.0, u))
			var flick := 0.8 + 0.2 * sin(Time.get_ticks_msec() * 0.11) * sin(Time.get_ticks_msec() * 0.037)
			_flame_mat.set_shader_parameter("intensity", env * flick * (0.6 + 0.4 * _flame_str))
			_flame_mat.set_shader_parameter("reach", (0.4 + 0.6 * _flame_str) * (0.35 + 0.65 * smoothstep(0.0, 0.25, u)) * (1.0 - 0.5 * smoothstep(0.6, 1.0, u)))
		if _flame_light:
			var le := 0.0
			if on and _flame_str > 0.5:
				le = clampf(_flame_t / _flame_dur, 0.0, 1.0) * 0.7 * _flame_str
			_flame_light.light_energy = le
			_flame_light.visible = le > 0.01

func set_brake_light(on: bool) -> void:
	for m in _taillight_mats:
		m.emission_enabled = true
		m.emission = Color(1, 0.05, 0.02)
		m.emission_energy_multiplier = 6.0 if on else 1.2

## The source model has a stray 25 cm textured square lying on the ground under the bike
## (inside the decal mesh). Rebuild that mesh without triangles that sit flat at ground level.
func _strip_ground_quad(mi: MeshInstance3D) -> void:
	var src := mi.mesh
	var out := ArrayMesh.new()
	for si in src.get_surface_count():
		var arrays := src.surface_get_arrays(si)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var keep := PackedInt32Array()
		for t in idx.size() / 3:
			var a := verts[idx[t * 3]]
			var b := verts[idx[t * 3 + 1]]
			var c := verts[idx[t * 3 + 2]]
			if absf(a.y) < 0.004 and absf(b.y) < 0.004 and absf(c.y) < 0.004:
				continue
			keep.append(idx[t * 3])
			keep.append(idx[t * 3 + 1])
			keep.append(idx[t * 3 + 2])
		arrays[Mesh.ARRAY_INDEX] = keep
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		out.surface_set_material(si, src.surface_get_material(si))
	mi.mesh = out

func _make_paintable(mi: MeshInstance3D) -> void:
	for si in mi.mesh.get_surface_count():
		var m := mi.mesh.surface_get_material(si) as BaseMaterial3D
		if m == null or m.albedo_texture == null:
			continue
		var sm: ShaderMaterial = _paint_cache.get(m)
		if sm == null:
			sm = ShaderMaterial.new()
			sm.shader = preload("res://shaders/bike_paint.gdshader")
			sm.set_shader_parameter("albedo_tex", m.albedo_texture)
			sm.set_shader_parameter("roughness", clampf(m.roughness * 0.5, 0.06, 0.16))
			sm.set_shader_parameter("metallic", m.metallic)
			_paint_cache[m] = sm
			_paint_mats.append(sm)
		mi.set_surface_override_material(si, sm)

func set_paint(i: int) -> void:
	var p: Array = PAINTS[clampi(i, 0, PAINTS.size() - 1)]
	var base_hue: float = def.get("paint_hue", 0.66)
	var solid := String(def.get("paint_mode", "hue")) == "solid"
	for sm in _paint_mats:
		if solid:
			sm.set_shader_parameter("solid_color", def.get("factory_color", Color(0.1, 0.1, 0.1)) if i == 0 else p[4])
			continue
		sm.set_shader_parameter("hue_shift", 0.0 if p[1] < 0.0 else p[1] - base_hue)
		sm.set_shader_parameter("sat_mul", p[2])
		sm.set_shader_parameter("val_mul", p[3])

# ------------------------------------------------------------------ generic (BikeDefs) models

func _setup_generic(holder: Node3D) -> void:
	var meshes: Array[MeshInstance3D] = []
	_collect(holder, meshes)
	var by_name := {}
	for mi in meshes:
		by_name[String(mi.name)] = mi
		if String(mi.name) in def.get("hide", []):
			mi.visible = false
	# --- wheels: hub = centre of the tyre's bounding box (bike space) ---
	var fl: Array = def["front_wheel"]
	var rl: Array = def["rear_wheel"]
	var ft: MeshInstance3D = by_name[fl[0]]
	var rt: MeshInstance3D = by_name[rl[0]]
	var fab: AABB = _rel_xform(ft) * ft.mesh.get_aabb()
	var rab: AABB = _rel_xform(rt) * rt.mesh.get_aabb()
	front_hub = fab.get_center()
	rear_hub = rab.get_center()
	wheel_radius = (fab.size.y + rab.size.y) * 0.25
	wheelbase = absf(front_hub.z - rear_hub.z)
	front_wheel = Node3D.new()
	front_wheel.name = "FrontWheel"
	front_wheel.position = front_hub
	lean_node.add_child(front_wheel)
	rear_wheel = Node3D.new()
	rear_wheel.name = "RearWheel"
	rear_wheel.position = rear_hub
	lean_node.add_child(rear_wheel)
	for n in fl:
		if by_name.has(n):
			_move_to_wheel(by_name[n], front_wheel)
	for n in rl:
		if by_name.has(n):
			_move_to_wheel(by_name[n], rear_wheel)
	_split_levers(holder)
	_generic_materials()
	_generic_dash(by_name)

func _generic_materials() -> void:
	var all: Array[MeshInstance3D] = []
	_collect(lean_node, all)
	var tex_dir: String = def.get("textures", "")
	var built := {}        # source material -> replacement
	var finishes: Dictionary = def.get("finishes", {})
	var paint_mats: Array = def.get("paint_mats", [])
	var glass_mats: Array = def.get("glass_mats", [])
	var glass_meshes: Array = def.get("glass_meshes", [])
	var tail_meshes: Array = def.get("taillight_meshes", [])
	var head_meshes: Array = def.get("headlight_meshes", [])
	for mi in all:
		if mi.mesh == null:
			continue
		mi.layers = BIKE_LAYER
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		var mname := String(mi.name)
		for si in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(si)
			var rn: String = src.resource_name if src else ""
			var m: Material = built.get(src)
			if m == null:
				if rn in paint_mats:
					m = _generic_paint(src as BaseMaterial3D, tex_dir, rn)
				elif rn in glass_mats:
					m = _glass_material()
				elif tex_dir != "" and ResourceLoader.exists(tex_dir + rn + "_albedo.png"):
					m = _tex_material(tex_dir, rn)
				elif src is BaseMaterial3D:
					var d: BaseMaterial3D = (src as BaseMaterial3D).duplicate()
					var f: Array = finishes.get(rn, [0.2, 0.5, 0.0])
					d.metallic = f[0]
					d.roughness = f[1]
					d.metallic_specular = 0.6
					if f[2] > 0.0:
						d.clearcoat_enabled = true
						d.clearcoat = f[2]
						d.clearcoat_roughness = 0.05
					if f.size() > 3:
						d.albedo_color = f[3]
					m = d
				built[src] = m
			# Per-mesh variants of a shared (atlas) material.
			if mname in glass_meshes:
				var g: BaseMaterial3D = (m as BaseMaterial3D).duplicate() if m is BaseMaterial3D else _glass_material()
				g.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				g.cull_mode = BaseMaterial3D.CULL_DISABLED
				g.roughness = 0.04
				# Clear covers: the atlas has no alpha, so the tint sets the transparency.
				g.albedo_color = Color(0.5, 0.55, 0.6, 0.35) if mname == "Windshield" else Color(1, 1, 1, 0.25)
				m = g
			elif mname in tail_meshes or mname in head_meshes:
				var e: BaseMaterial3D = (m as BaseMaterial3D).duplicate()
				e.emission_enabled = true
				e.emission_texture = e.albedo_texture
				if mname in tail_meshes:
					e.emission = Color(1, 0.08, 0.04)
					_taillight_mats.append(e)
				else:
					e.emission = Color(1.0, 0.97, 0.9)
					e.emission_energy_multiplier = 2.5
				m = e
			elif m is BaseMaterial3D and (m as BaseMaterial3D).transparency != BaseMaterial3D.TRANSPARENCY_DISABLED and not rn in glass_mats and rn != "Decal":
				# Atlas alpha only matters on the glass meshes; everything else is opaque.
				var o: BaseMaterial3D = built.get([src, "opaque"])
				if o == null:
					o = (m as BaseMaterial3D).duplicate()
					o.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
					built[[src, "opaque"]] = o
				m = o
			mi.set_surface_override_material(si, m)

func _glass_material() -> StandardMaterial3D:
	var g := StandardMaterial3D.new()
	g.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	g.albedo_color = Color(0.08, 0.1, 0.13, 0.25)
	g.roughness = 0.04
	g.metallic_specular = 0.8
	g.cull_mode = BaseMaterial3D.CULL_DISABLED
	return g

func _tex_material(dir: String, rn: String) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.resource_name = rn
	m.albedo_texture = load(dir + rn + "_albedo.png")
	if ResourceLoader.exists(dir + rn + "_orm.png"):
		var orm: Texture2D = load(dir + rn + "_orm.png")
		m.roughness_texture = orm
		m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
		m.metallic_texture = orm
		m.metallic_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_BLUE
		m.metallic = 1.0
		m.roughness = 1.0
	if ResourceLoader.exists(dir + rn + "_normal.png"):
		m.normal_enabled = true
		m.normal_texture = load(dir + rn + "_normal.png")
	m.metallic_specular = 0.6
	if rn == "Decal":
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.clearcoat_enabled = true
		m.clearcoat = 1.0
		m.clearcoat_roughness = 0.04
	return m

func _generic_paint(src: BaseMaterial3D, tex_dir: String, rn: String) -> ShaderMaterial:
	var sm := ShaderMaterial.new()
	sm.shader = preload("res://shaders/bike_paint.gdshader")
	if String(def.get("paint_mode", "hue")) == "solid":
		sm.set_shader_parameter("solid", true)
		sm.set_shader_parameter("solid_color", def.get("factory_color", Color(0.1, 0.1, 0.1)))
		sm.set_shader_parameter("roughness", 0.1)
		sm.set_shader_parameter("metallic", 0.55)
	else:
		sm.set_shader_parameter("albedo_tex", load(tex_dir + rn + "_albedo.png"))
		sm.set_shader_parameter("mask_hue", def.get("paint_hue", 0.66))
		sm.set_shader_parameter("roughness", 0.12)
		if ResourceLoader.exists(tex_dir + rn + "_normal.png"):
			sm.set_shader_parameter("use_normal", true)
			sm.set_shader_parameter("normal_tex", load(tex_dir + rn + "_normal.png"))
		if ResourceLoader.exists(tex_dir + rn + "_orm.png"):
			sm.set_shader_parameter("use_orm", true)
			sm.set_shader_parameter("orm_tex", load(tex_dir + rn + "_orm.png"))
	_paint_mats.append(sm)
	return sm

## Full instrument cluster: the model's printed dash faces (warning panel, dial, LCD) get new UVs
## from a flat projection onto the dash plane and show the live cluster texture, so the drawn
## cluster fills exactly the slots of the model.
func _cluster_on_decal(mi: MeshInstance3D, dash_style: String) -> void:
	var xf := _rel_xform(mi)
	var lo := Vector3(1e9, 1e9, 1e9)
	var hi := -lo
	for si in mi.mesh.get_surface_count():
		for v in (mi.mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX] as PackedVector3Array):
			var p := xf * v
			lo = lo.min(p)
			hi = hi.max(p)
	# Plane "up": rises in y while moving forward (-z), as the dash is tilted back at the rider.
	var ud := Vector3(0, hi.y - lo.y, -(hi.z - lo.z)).normalized()
	var a_min := 1e9
	var a_max := -1e9
	for p in [lo, hi, Vector3(lo.x, lo.y, hi.z), Vector3(lo.x, hi.y, lo.z)]:
		a_min = minf(a_min, p.dot(ud))
		a_max = maxf(a_max, p.dot(ud))
	var out := ArrayMesh.new()
	for si in mi.mesh.get_surface_count():
		var arrays := mi.mesh.surface_get_arrays(si)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var uvs := PackedVector2Array()
		uvs.resize(verts.size())
		for i in verts.size():
			var p := xf * verts[i]
			uvs[i] = Vector2((p.x - lo.x) / maxf(hi.x - lo.x, 1e-4), (a_max - p.dot(ud)) / maxf(a_max - a_min, 1e-4))
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		arrays[Mesh.ARRAY_TANGENT] = null
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mi.mesh = out
	dash = DashDisplay.new()
	dash.name = "Dash"
	dash.redline = float(def["redline"])
	add_child(dash)
	dash.setup(null, dash_style)
	var dm := StandardMaterial3D.new()
	var vt := dash.get_texture()
	dm.albedo_texture = vt
	dm.emission_enabled = true
	dm.emission_texture = vt
	dm.emission_energy_multiplier = 0.75
	dm.roughness = 0.12
	dm.metallic_specular = 0.7
	dm.cull_mode = BaseMaterial3D.CULL_DISABLED
	for si in out.get_surface_count():
		mi.set_surface_override_material(si, dm)
	mi.layers = BIKE_LAYER

## Live dash: a quad on the instrument face showing the DashDisplay screen.
func _generic_dash(by_name: Dictionary) -> void:
	var dd: Dictionary = def.get("dash", {})
	if dd.is_empty():
		return
	if dd.get("style", "") != "" and dd.has("decal_mesh") and by_name.has(dd["decal_mesh"]):
		_cluster_on_decal(by_name[dd["decal_mesh"]], dd["style"])
		return
	var center: Vector3
	var nrm: Vector3
	var w: float
	if dd.has("decal_mesh") and by_name.has(dd["decal_mesh"]):
		# Fit a plane to the printed dash decal.
		var mi: MeshInstance3D = by_name[dd["decal_mesh"]]
		var xf := _rel_xform(mi)
		var pts := PackedVector3Array()
		for si in mi.mesh.get_surface_count():
			for v in (mi.mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX] as PackedVector3Array):
				pts.append(xf * v)
		center = Vector3.ZERO
		for p in pts:
			center += p
		center /= pts.size()
		var lo := pts[0]
		var hi := pts[0]
		for p in pts:
			lo = lo.min(p)
			hi = hi.max(p)
		# Normal: the plane through the extents (x width, y-z slope), facing up/back to the rider.
		var dz := hi.z - lo.z
		var dy := hi.y - lo.y
		nrm = Vector3(0, dz, dy).normalized()
		w = (hi.x - lo.x) * 0.95
	else:
		center = dd["center"]
		var t := deg_to_rad(float(dd["tilt"]))
		nrm = Vector3(0, sin(t), cos(t))
		w = (dd["size"] as Vector2).x
	dash = DashDisplay.new()
	dash.name = "Dash"
	dash.redline = float(def["redline"])
	add_child(dash)
	dash.setup(null)
	var h := w / (DashDisplay.SCREEN_SIZE.x / DashDisplay.SCREEN_SIZE.y)
	var right := Vector3.RIGHT
	var up := nrm.cross(right).normalized() * -1.0
	if up.y < 0.0:
		up = -up
	var tex_size := Vector2(1024, 512)
	var c := DashDisplay.SCREEN_CENTER
	var hs := DashDisplay.SCREEN_SIZE * 0.5
	var u0 := (c.x - hs.x) / tex_size.x
	var u1 := (c.x + hs.x) / tex_size.x
	# The overlay is drawn flipped vertically about the screen centre.
	var v_top := (c.y + hs.y) / tex_size.y
	var v_bot := (c.y - hs.y) / tex_size.y
	var o := center + nrm * 0.003
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var corners := [
		[o - right * w * 0.5 + up * h * 0.5, Vector2(u0, v_top)],
		[o + right * w * 0.5 + up * h * 0.5, Vector2(u1, v_top)],
		[o + right * w * 0.5 - up * h * 0.5, Vector2(u1, v_bot)],
		[o - right * w * 0.5 - up * h * 0.5, Vector2(u0, v_bot)],
	]
	for k in [0, 1, 2, 0, 2, 3]:
		st.set_normal(nrm)
		st.set_uv(corners[k][1])
		st.add_vertex(corners[k][0])
	var q := MeshInstance3D.new()
	q.name = "DashScreen"
	q.mesh = st.commit()
	q.layers = BIKE_LAYER
	q.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var dm := StandardMaterial3D.new()
	var vt := dash.get_texture()
	dm.albedo_texture = vt
	dm.emission_enabled = true
	dm.emission_texture = vt
	dm.emission_energy_multiplier = 0.9
	dm.roughness = 0.15
	dm.cull_mode = BaseMaterial3D.CULL_DISABLED
	q.material_override = dm
	lean_node.add_child(q)
