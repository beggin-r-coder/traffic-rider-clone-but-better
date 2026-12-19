extends Node3D
## Dev tool: traffic cars at dusk with lamps lit (lights on, one braking, one indicating),
## seen from behind and from the front. Run with a renderer; saves to argv path prefix.
func _ready():
	var out := "/tmp/claude-0/sp/carlamps"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	var day := "--day" in OS.get_cmdline_user_args()
	var root := Node3D.new(); add_child(root)
	var we := WorldEnvironment.new(); var env := Environment.new()
	env.background_mode = Environment.BG_COLOR; env.background_color = Color(0.05, 0.06, 0.09)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR; env.ambient_light_color = Color(0.5, 0.55, 0.7); env.ambient_light_energy = 0.25
	env.glow_enabled = not day
	if day:
		env.background_color = Color(0.6, 0.65, 0.7); env.ambient_light_energy = 0.9
		var sun := DirectionalLight3D.new(); sun.rotation_degrees = Vector3(-45, 25, 0); root.add_child(sun)
	we.environment = env; root.add_child(we)
	var fl := MeshInstance3D.new(); var pm := PlaneMesh.new(); pm.size = Vector2(80, 80); fl.mesh = pm; root.add_child(fl)
	for i in 5:
		var c: Node3D = CarPack.instance(i)
		root.add_child(c)
		c.position = Vector3(-7.0 + i * 3.5, 0, 0)
		var b: MeshInstance3D = c.get_node("Body")
		if day:
			continue
		b.set_instance_shader_parameter("tail_level", 1.0 if i == 1 or i == 3 else 0.3)
		b.set_instance_shader_parameter("head_level", 1.0)
		b.set_instance_shader_parameter("blink", 1.0 if i == 2 else (-1.0 if i == 4 else 0.0))
	var cam := Camera3D.new(); root.add_child(cam)
	await get_tree().process_frame
	var n := 0
	for v in [[Vector3(0, 2.2, 11), Vector3(0, 0.7, 0)], [Vector3(0, 2.2, -11), Vector3(0, 0.7, 0)], [Vector3(-4.5, 1.4, 5.0), Vector3(-3.5, 0.8, 1.8)], [Vector3(-1.0, 1.4, -5.5), Vector3(-1.0, 0.7, -1.8)], [Vector3(6.5, 1.4, 5.5), Vector3(6.5, 0.7, 1.8)]]:
		cam.look_at_from_position(v[0], v[1], Vector3.UP); cam.fov = 60
		for k in 4: await get_tree().process_frame
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png("%s_%d.png" % [out, n])
		n += 1
	get_tree().quit()
