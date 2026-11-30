extends Node3D
## Dev tool: renders every city kit building (--src=cy|hk) one by one with the kit shader, front
## and back views, for checking (night look: --night).
func _ready() -> void:
	_run.call_deferred()

func _run() -> void:
	RouteKit.ensure_materials(Game.has_flag("night"), false)
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.05, 0.05, 0.08) if Game.has_flag("night") else Color(0.6, 0.7, 0.85)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.7, 0.7, 0.75)
	env.ambient_light_energy = 0.15 if Game.has_flag("night") else 0.8
	env.glow_enabled = true
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40, 30, 0)
	sun.light_energy = 0.1 if Game.has_flag("night") else 1.2
	add_child(sun)
	var cam := Camera3D.new()
	add_child(cam)
	cam.fov = 40
	var src := String(Game.flag("src", "cy"))
	for e in RouteKit._kit:
		if e["src"] != src:
			continue
		var mi := MeshInstance3D.new()
		mi.mesh = e["mesh"]
		mi.material_override = RouteKit.kit_mat
		add_child(mi)
		var size: float = maxf(float(e["h"]), maxf(float(e["w"]), float(e["d"])))
		for v in [0, 1]:
			var dir := Vector3(0.6, 0.35, 1.0) if v == 0 else Vector3(-0.7, 0.35, -1.0)
			cam.look_at_from_position(Vector3(0, float(e["h"]) * 0.45, 0) + dir.normalized() * size * 1.5, Vector3(0, float(e["h"]) * 0.4, 0), Vector3.UP)
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
			var name := String(e["path"]).get_file().get_basename()
			get_viewport().get_texture().get_image().save_png("/tmp/claude-0/sp/gal/%s_%d.png" % [name, v])
		mi.queue_free()
	get_tree().quit()
