extends Node3D
## Dev tool: the traffic cars lined up next to the R1 (scale / orientation / texture check).
func _ready():
	var root := Node3D.new(); add_child(root)
	var we := WorldEnvironment.new(); var env := Environment.new()
	env.background_mode = Environment.BG_COLOR; env.background_color = Color(0.6,0.65,0.7)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR; env.ambient_light_color = Color(0.9,0.9,0.95); env.ambient_light_energy = 0.8
	we.environment = env; root.add_child(we)
	var sun := DirectionalLight3D.new(); sun.rotation_degrees = Vector3(-50, 30, 0); root.add_child(sun)
	var fl := MeshInstance3D.new(); var pm := PlaneMesh.new(); pm.size = Vector2(60, 60); fl.mesh = pm; root.add_child(fl)
	for i in 5:
		var c: Node3D = CarPack.instance(i)
		root.add_child(c)
		c.position = Vector3(-6.0 + i * 3.0, 0, 0)
		var t: Dictionary = CarPack.template(i)
		print("car %d length=%.2f width=%.2f height=%.2f wheel_r=%.2f wb=%.2f" % [i + 1, t["length"], t["width"], t["height"], t["wheel_r"], t["wheelbase"]])
	var bike := BikeVisual.new(); bike.def = BikeDefs.get_def(0); root.add_child(bike); bike.position = Vector3(9.0, 0, 0)
	var cam := Camera3D.new(); root.add_child(cam)
	await get_tree().process_frame
	for v in [[Vector3(-12, 3.5, -9), Vector3(1.5, 0.6, 0)], [Vector3(10, 2.5, 9), Vector3(1.5, 0.6, 0)]]:
		cam.look_at_from_position(v[0], v[1], Vector3.UP); cam.fov = 45
		for k in 3: await get_tree().process_frame
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png("/tmp/claude-0/sp/cars_%d.png" % (1 if v[0].z < 0 else 2))
	get_tree().quit()
