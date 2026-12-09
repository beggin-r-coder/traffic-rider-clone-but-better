extends SceneTree
## One-off: adds LOD levels to the baked environment scans (assets/env/*/*.res) in place.
## Materials, names and vertex data are kept; only LOD index lists are added.
func _init():
	var d := DirAccess.open("res://assets/env")
	for sub in d.get_directories():
		var path := "res://assets/env/%s/%s.res" % [sub, sub]
		if not ResourceLoader.exists(path):
			continue
		var m := load(path) as ArrayMesh
		if m == null:
			continue
		var im := ImporterMesh.new()
		for si in m.get_surface_count():
			var arr := m.surface_get_arrays(si)
			im.add_surface(m.surface_get_primitive_type(si), arr, [], {}, m.surface_get_material(si), m.surface_get_name(si))
		im.generate_lods(60.0, 0.0, [])
		var out := im.get_mesh()
		var lods := 0
		for si in im.get_surface_count():
			lods += im.get_surface_lod_count(si)
		out.resource_name = m.resource_name
		var err := ResourceSaver.save(out, path)
		print("[lods] %s surfaces=%d lod_levels=%d err=%d" % [sub, out.get_surface_count(), lods, err])
	quit()
