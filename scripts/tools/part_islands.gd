extends Node3D
## Dev tool (--islands=ID): splits every bodywork mesh of a bike into loose parts (connected
## triangle islands, vertices welded by position like Blender's "Separate by Loose Parts"),
## prints each island's bounding box in bike space, and renders them in distinct colours.

func _ready() -> void:
	_run.call_deferred()

func _run() -> void:
	var id := String(Game.flag("islands", "r1"))
	var bike := BikeVisual.new()
	bike.def = BikeDefs.get_def(maxi(0, ["r1", "h2", "zx6r"].find(id)))
	add_child(bike)
	await get_tree().process_frame
	var t0 := Time.get_ticks_msec()
	var islands := BikeParts.find_islands(bike, Rect2(), true)
	var t1 := Time.get_ticks_msec()
	var cls := BikeParts.classify(bike, islands)
	if Game.has_flag("bake"):
		var path := "res://assets/bikes/parts_%s.res" % id
		BikeParts.bake(bike, cls, path)
		print("[isl] baked %s" % path)
		get_tree().quit()
		return
	print("[isl] timing: islands %d ms, classify %d ms" % [t1 - t0, Time.get_ticks_msec() - t1])
	if Game.has_flag("probe"):
		for isl in islands:
			var ab: AABB = isl["aabb"]
			if ab.size.y > 0.2 and ab.get_center().z < -0.3 and ab.get_center().z > -0.8 and absf(ab.get_center().x) < 0.25:
				print("[probe] %s tris=%d c=%s s=%s steer=%s mat=%s" % [isl["mesh_name"], isl["tris"], ab.get_center().snapped(Vector3.ONE*0.01), ab.size.snapped(Vector3.ONE*0.01), str(isl in cls["steer"]), (isl["mesh_instance"] as MeshInstance3D).mesh.surface_get_material(isl["surface"]).resource_name])
	print("[isl] hub %s rear %s axis %s pivot %s" % [bike.front_hub, bike.rear_hub, cls["axis_d"], cls["swing_pivot"]])
	print("[isl] %s: %d islands, steering %d, swingarm %d" % [id, islands.size(), cls["steer"].size(), cls["swing"].size()])
	# Colour the classified parts: steering red, swingarm green, rest grey (overlay meshes).
	for set_name in ["steer", "swing"]:
		var col := Color(1, 0.1, 0.1) if set_name == "steer" else Color(0.1, 1, 0.2)
		var m := StandardMaterial3D.new()
		m.albedo_color = col
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.no_depth_test = true
		m.render_priority = 10
		for isl in cls[set_name]:
			var mi: MeshInstance3D = isl["mesh_instance"]
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			var verts: PackedVector3Array = mi.mesh.surface_get_arrays(isl["surface"])[Mesh.ARRAY_VERTEX]
			for i in (isl["idx"] as PackedInt32Array):
				st.add_vertex(verts[i])
			var o := MeshInstance3D.new()
			o.mesh = st.commit()
			o.material_override = m
			mi.add_child(o)
	var grey := StandardMaterial3D.new()
	grey.albedo_color = Color(0.55, 0.55, 0.58)
	for mi in bike.lean_node.find_children("*", "MeshInstance3D", true, false):
		if (mi as MeshInstance3D).material_override == null:
			(mi as MeshInstance3D).material_override = grey
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.9, 0.9, 0.92)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(1, 1, 1)
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 40, 0)
	add_child(sun)
	var cam := Camera3D.new()
	add_child(cam)
	cam.current = true
	cam.fov = 32.0
	for v in [["side", Vector3(3.2, 0.8, 0.0)], ["front34", Vector3(1.8, 1.5, -2.2)]]:
		cam.look_at_from_position(v[1], Vector3(0, 0.62, -0.05), Vector3.UP)
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png("/tmp/claude-0/sp/parts_%s_%s.png" % [id, v[0]])
	get_tree().quit()
