extends Node3D
## Dev tool: loads a city GLB (--glb=path), groups its meshes into objects (cyberpunk: top-level
## children of RootNode; HK street: "unit_NNN" / "backdrop_grp_NNN" prefixes), prints each group's
## size / triangles and renders a top view of the whole scene with group labels.

func _ready() -> void:
	_run.call_deferred()

func _run() -> void:
	var path := String(Game.flag("glb", ""))
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	if doc.append_from_file(path, st) != OK:
		print("load failed")
		get_tree().quit()
		return
	var scene := doc.generate_scene(st)
	add_child(scene)
	var groups := {}
	for mi in scene.find_children("*", "MeshInstance3D", true, false):
		var key := _group_of(mi)
		if not groups.has(key):
			groups[key] = [AABB(), 0, 0]
		var ab: AABB = (mi as MeshInstance3D).global_transform * (mi as MeshInstance3D).mesh.get_aabb()
		var g: Array = groups[key]
		g[0] = ab if g[2] == 0 else (g[0] as AABB).merge(ab)
		var tris := 0
		for si in (mi as MeshInstance3D).mesh.get_surface_count():
			var arr := (mi as MeshInstance3D).mesh.surface_get_arrays(si)
			tris += ((arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size() if arr[Mesh.ARRAY_INDEX] != null else (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()) / 3
		g[1] += tris
		g[2] += 1
	var keys := groups.keys()
	keys.sort()
	var all := AABB()
	var first := true
	for k in keys:
		var g: Array = groups[k]
		var ab: AABB = g[0]
		print("[inv] %s tris=%d meshes=%d pos=%s size=%s" % [k, g[1], g[2], ab.position.snapped(Vector3.ONE * 0.1), ab.size.snapped(Vector3.ONE * 0.1)])
		all = ab if first else all.merge(ab)
		first = false
	print("[inv] scene aabb ", all)
	var cam := Camera3D.new()
	add_child(cam)
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = maxf(all.size.x, all.size.z) * 1.05
	var c := all.get_center()
	cam.look_at_from_position(c + Vector3(0, all.size.y + 50, 0.01), c, Vector3.FORWARD)
	cam.far = all.size.y + 500
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-60, 30, 0)
	add_child(sun)
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.8, 0.8, 0.8)
	we.environment = env
	add_child(we)
	for k in keys:
		var g: Array = groups[k]
		var l := Label3D.new()
		l.text = k.replace("unit_", "u").replace("backdrop_grp_", "b").replace("Object", "O")
		l.font_size = 48
		l.pixel_size = cam.size / 1800.0
		l.no_depth_test = true
		l.modulate = Color(1, 1, 0)
		l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		l.position = (g[0] as AABB).get_center() + Vector3.UP * (g[0] as AABB).size.y
		add_child(l)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(String(Game.flag("out", "/tmp/claude-0/sp/inv.png")))
	# perspective overview
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	cam.fov = 50
	cam.look_at_from_position(c + Vector3(all.size.x * 0.6, all.size.y * 0.9, all.size.z * 0.6), c, Vector3.UP)
	for l in find_children("*", "Label3D", false, false):
		l.visible = false
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(String(Game.flag("out", "/tmp/claude-0/sp/inv.png")).replace(".png", "_persp.png"))
	get_tree().quit()

func _group_of(mi: Node) -> String:
	var n := String(mi.name)
	var cur: Node = mi
	while cur:
		var nm := String(cur.name)
		if nm.begins_with("Object") or nm.begins_with("skyscraper") or nm.ends_with("neon01") or nm.begins_with("street_level") or nm.begins_with("advertising") or nm.begins_with("glass") or nm.begins_with("chrom") or nm.begins_with("metal_") or nm.begins_with("landscape") or nm.begins_with("interior"):
			return nm
		cur = cur.get_parent()
	var parts := n.split("_")
	if n.begins_with("unit_") and parts.size() > 1:
		return "unit_" + parts[1]
	if n.begins_with("backdrop_grp_") and parts.size() > 2:
		return "backdrop_grp_" + parts[2]
	return n.substr(0, 12)
