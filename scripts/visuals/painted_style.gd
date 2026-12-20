extends Node
class_name PaintedStyle
## PAINTED VELOCITY - the Painted art style as a removable visual layer.
##
## Added to the run's world only when Game.art_style == 1. It never edits the game's original
## shaders or assets; instead it
##   - swaps lit ShaderMaterials to their generated Painted copies (visuals/shaders/painted/,
##     made by tools/gen_painted_shaders.py: the original source + the painted light model),
##   - replaces StandardMaterial3D surfaces with painted_std stand-ins on the instance only
##     (materials scripts animate - emissive ones - are left alone),
##   - sets the painted light globals and a colour grade for the time of day.
## Shared materials changed in place are recorded and put back by restore_all(), which the
## world calls at the start of every Original-style run, so switching styles is clean.
## Debug: --style=painted|original, --pv_off (load Painted skies/grade but keep standard
## shading), --pvdump (print what was converted / skipped and why).

const PAINTED_DIR := "res://visuals/shaders/painted/"

static var _swapped := {}        # ShaderMaterial -> original Shader (changed in place)
static var _mesh_swaps := []     # [Mesh, surface, original Material] (MultiMesh meshes)
static var _shader_map := {}     # original Shader -> painted Shader (or null = keep)

var _queue: Array = []
var _std_cache := {}             # BaseMaterial3D -> painted ShaderMaterial (or null)
var _skip_reasons := {}
var converted := 0
var _shading := true
var _dump := false

## Put every shared material this layer changed back to its original shader.
static func restore_all() -> void:
	for m in _swapped:
		if is_instance_valid(m):
			(m as ShaderMaterial).shader = _swapped[m]
	_swapped.clear()
	for e in _mesh_swaps:
		var mesh: Mesh = e[0]
		if is_instance_valid(mesh) and mesh.get_surface_count() > int(e[1]):
			mesh.surface_set_material(int(e[1]), e[2])
	_mesh_swaps.clear()

func _ready() -> void:
	name = "PaintedStyle"
	_shading = not Game.has_flag("pv_off")
	_dump = Game.has_flag("pvdump")
	restore_all()
	if _shading:
		get_tree().node_added.connect(_on_node_added)
		_scan(get_tree().current_scene if get_tree().current_scene else get_parent())
	if _dump:
		get_tree().create_timer(4.0).timeout.connect(func(): print(report()))

func _exit_tree() -> void:
	if get_tree().node_added.is_connected(_on_node_added):
		get_tree().node_added.disconnect(_on_node_added)

func _on_node_added(n: Node) -> void:
	if n is GeometryInstance3D:
		_queue.append(n)

## Nodes are converted the frame after they enter the tree, once their owner scripts have
## finished setting materials up.
func _process(_dt: float) -> void:
	if _queue.is_empty():
		return
	var q := _queue
	_queue = []
	for n in q:
		if is_instance_valid(n) and n.is_inside_tree():
			_convert_node(n)

func _scan(root: Node) -> void:
	if root == null:
		return
	if root is GeometryInstance3D:
		_convert_node(root)
	for c in root.get_children():
		_scan(c)

func _convert_node(n: GeometryInstance3D) -> void:
	if n.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
		return
	if n.material_override != null:
		var c := _conv(n.material_override)
		if c != n.material_override:
			n.material_override = c
		return
	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			return
		for i in mi.mesh.get_surface_count():
			var src := mi.get_surface_override_material(i)
			if src == null:
				src = mi.mesh.surface_get_material(i)
			if src == null:
				continue
			var c := _conv(src)
			if c != src:
				mi.set_surface_override_material(i, c)
	elif n is MultiMeshInstance3D:
		var mm := (n as MultiMeshInstance3D).multimesh
		if mm == null or mm.mesh == null:
			return
		for i in mm.mesh.get_surface_count():
			var src := mm.mesh.surface_get_material(i)
			if src == null:
				continue
			var c := _conv(src)
			if c != src:
				_mesh_swaps.append([mm.mesh, i, src])
				mm.mesh.surface_set_material(i, c)

func _conv(m: Material) -> Material:
	if m is ShaderMaterial:
		var sm := m as ShaderMaterial
		var ps := _painted_shader(sm.shader)
		if ps != null:
			_swapped[sm] = sm.shader
			sm.shader = ps
			converted += 1
		if sm.next_pass != null:
			_conv(sm.next_pass)
		return sm
	if m is BaseMaterial3D:
		if not _std_cache.has(m):
			var why := _std_unsupported(m)
			_std_cache[m] = _make_std(m) if why == "" else null
			if _dump and why == "":
				var bm := m as BaseMaterial3D
				print("[painted] std %s tex=%s vcol=%s scissor=%s cull=%d tex_ch=%s" % [bm.resource_name,
					bm.albedo_texture.resource_path.get_file() if bm.albedo_texture else "-", bm.vertex_color_use_as_albedo,
					bm.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR, bm.cull_mode, str(bm.albedo_color)])
			if why != "":
				_skip_reasons[why] = int(_skip_reasons.get(why, 0)) + 1
		var out = _std_cache[m]
		if out != null:
			converted += 1
			return out
	return m

static func _painted_shader(sh: Shader) -> Shader:
	if sh == null:
		return null
	if _shader_map.has(sh):
		return _shader_map[sh]
	var res: Shader = null
	var p := sh.resource_path
	if p.begins_with("res://shaders/"):
		var q := PAINTED_DIR + p.get_file()
		if ResourceLoader.exists(q):
			res = load(q)
	_shader_map[sh] = res
	return res

## "" when painted_std reproduces every feature the material uses, else the first reason not to.
func _std_unsupported(m: BaseMaterial3D) -> String:
	if m.shading_mode != BaseMaterial3D.SHADING_MODE_PER_PIXEL:
		return "unshaded/per-vertex"
	if m.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED and m.transparency != BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
		return "transparent"
	if m.emission_enabled:
		return "emissive (animated by scripts)"
	if m.blend_mode != BaseMaterial3D.BLEND_MODE_MIX:
		return "blend mode"
	if m.billboard_mode != BaseMaterial3D.BILLBOARD_DISABLED:
		return "billboard"
	if m.uv1_triplanar or m.uv2_triplanar:
		return "triplanar"
	if m.detail_enabled or m.heightmap_enabled or m.refraction_enabled or m.subsurf_scatter_enabled \
			or m.backlight_enabled or m.rim_enabled or m.clearcoat_enabled or m.anisotropy_enabled:
		return "advanced feature"
	if m.no_depth_test or m.use_point_size or m.grow or m.fixed_size or m.disable_ambient_light \
			or m.shadow_to_opacity or m.next_pass != null:
		return "special flag"
	if m.depth_draw_mode != BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY:
		return "depth draw"
	return ""

const _CH := [Vector4(1, 0, 0, 0), Vector4(0, 1, 0, 0), Vector4(0, 0, 1, 0), Vector4(0, 0, 0, 1),
	Vector4(0.3333, 0.3333, 0.3333, 0)]

func _make_std(m: BaseMaterial3D) -> ShaderMaterial:
	var cull: String = ["back", "front", "disabled"][m.cull_mode]
	var sc := m.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	var nm := m.normal_enabled and m.normal_texture != null
	var s := ShaderMaterial.new()
	s.shader = load(PAINTED_DIR + "painted_std_%s%s%s.gdshader" % [cull, "_scissor" if sc else "", "_nmap" if nm else ""])
	s.render_priority = m.render_priority
	s.resource_name = m.resource_name + " (painted)"
	s.set_shader_parameter("albedo", m.albedo_color)
	if m.albedo_texture != null:
		s.set_shader_parameter("texture_albedo", m.albedo_texture)
		s.set_shader_parameter("use_albedo_tex", true)
	s.set_shader_parameter("use_vertex_color", m.vertex_color_use_as_albedo)
	s.set_shader_parameter("roughness", m.roughness)
	s.set_shader_parameter("metallic", m.metallic)
	s.set_shader_parameter("specular", m.metallic_specular)
	s.set_shader_parameter("uv1_scale", m.uv1_scale)
	s.set_shader_parameter("uv1_offset", m.uv1_offset)
	s.set_shader_parameter("alpha_scissor_threshold", m.alpha_scissor_threshold)
	if m is ORMMaterial3D:
		var orm: Texture2D = (m as ORMMaterial3D).orm_texture
		if orm != null:
			for k in [["texture_roughness", "use_roughness_tex", "roughness_channel", 1],
					["texture_metallic", "use_metallic_tex", "metallic_channel", 2],
					["texture_ao", "use_ao_tex", "ao_channel", 0]]:
				s.set_shader_parameter(k[0], orm)
				s.set_shader_parameter(k[1], true)
				s.set_shader_parameter(k[2], _CH[k[3]])
	else:
		if m.roughness_texture != null:
			s.set_shader_parameter("texture_roughness", m.roughness_texture)
			s.set_shader_parameter("use_roughness_tex", true)
			s.set_shader_parameter("roughness_channel", _CH[m.roughness_texture_channel])
		if m.metallic_texture != null:
			s.set_shader_parameter("texture_metallic", m.metallic_texture)
			s.set_shader_parameter("use_metallic_tex", true)
			s.set_shader_parameter("metallic_channel", _CH[m.metallic_texture_channel])
		if m.ao_enabled and m.ao_texture != null:
			s.set_shader_parameter("texture_ao", m.ao_texture)
			s.set_shader_parameter("use_ao_tex", true)
			s.set_shader_parameter("ao_channel", _CH[m.ao_texture_channel])
	if m is ORMMaterial3D and m.ao_enabled:
		s.set_shader_parameter("ao_light_affect", m.ao_light_affect)
	elif m.ao_enabled:
		s.set_shader_parameter("ao_light_affect", m.ao_light_affect)
	if nm:
		s.set_shader_parameter("texture_normal", m.normal_texture)
		s.set_shader_parameter("normal_scale", m.normal_scale)
	return s

## Prints a summary (with --pvdump).
func report() -> String:
	return "[painted] converted=%d shaders_swapped=%d std_materials=%d skipped=%s" % [
		converted, _swapped.size(), _std_cache.size(), str(_skip_reasons)]

# --- palettes and grade -------------------------------------------------------------------

## Painted light settings per time of day: light tint, shadow fill (rgb + strength), rim,
## highlight strength. Shadows lean violet/blue, lights lean warm - the coastal-sunset palette.
const PALETTES := {
	0: {"light": Color(1.0, 0.97, 0.9), "shadow": Color(0.42, 0.48, 0.85, 0.1), "rim": 0.2, "spec": 1.0, "soft": 0.06,
		"ambient": Color(0.34, 0.42, 0.7), "amb_e": 0.75},
	1: {"light": Color(1.0, 0.88, 0.72), "shadow": Color(0.5, 0.36, 0.78, 0.12), "rim": 0.25, "spec": 1.1, "soft": 0.06,
		"ambient": Color(0.38, 0.3, 0.6), "amb_e": 0.7},
	2: {"light": Color(0.8, 0.86, 1.0), "shadow": Color(0.3, 0.28, 0.6, 0.08), "rim": 0.15, "spec": 1.0, "soft": 0.32,
		"ambient": Color(0.16, 0.16, 0.36), "amb_e": 0.8},
	3: {"light": Color(0.96, 0.97, 1.0), "shadow": Color(0.45, 0.5, 0.7, 0.1), "rim": 0.12, "spec": 0.7, "soft": 0.14,
		"ambient": Color(0.48, 0.52, 0.66), "amb_e": 0.85},
}

static func palette(tod: int, rain: bool) -> Dictionary:
	return PALETTES.get(3 if rain and tod != 2 else tod, PALETTES[0])

static func apply_globals(tod: int, rain: bool) -> void:
	var p := palette(tod, rain)
	RenderingServer.global_shader_parameter_set("pv_light_tint", p["light"])
	RenderingServer.global_shader_parameter_set("pv_shadow_tint", p["shadow"])
	RenderingServer.global_shader_parameter_set("pv_rim", p["rim"])
	RenderingServer.global_shader_parameter_set("pv_spec", p["spec"])
	RenderingServer.global_shader_parameter_set("pv_band_soft", p["soft"])
	# Dev overrides for tuning: --pv_rim=X --pv_spec=X --pv_brush=X --pv_soft=X --pv_fill=X
	var g = Engine.get_main_loop().root.get_node_or_null("/root/Game")
	if g:
		for k in ["rim", "spec", "brush"]:
			if g.has_flag("pv_" + k):
				RenderingServer.global_shader_parameter_set("pv_" + k, float(g.flag("pv_" + k, "0")))
		if g.has_flag("pv_debug"):
			RenderingServer.global_shader_parameter_set("pv_debug", int(g.flag("pv_debug", "0")))
		if g.has_flag("pv_soft"):
			RenderingServer.global_shader_parameter_set("pv_band_soft", float(g.flag("pv_soft", "0")))
		if g.has_flag("pv_fill"):
			var c: Color = p["shadow"]
			c.a = float(g.flag("pv_fill", "0"))
			RenderingServer.global_shader_parameter_set("pv_shadow_tint", c)

## Colour grade for the Painted style: a split-tone 3D LUT (violet shadows, warm highlights,
## gently lifted blacks, richer mid saturation) through Environment's own colour correction
## (applied in the tonemap pass that already runs: no extra screen pass).
static func grade_environment(env: Environment, tod: int, rain: bool) -> void:
	env.adjustment_enabled = true
	var warm := Color(1.0, 0.86, 0.66)
	var cool := Color(0.42, 0.42, 0.8)
	var sat := 1.12
	var lift := 0.035
	match tod:
		1:
			warm = Color(1.0, 0.78, 0.55)
			cool = Color(0.45, 0.32, 0.72)
			sat = 1.15
		2:
			warm = Color(1.0, 0.8, 0.6)
			cool = Color(0.25, 0.3, 0.75)
			sat = 1.1
			lift = 0.025
		3:
			warm = Color(0.95, 0.92, 0.86)
			cool = Color(0.45, 0.5, 0.7)
			sat = 1.0
	if rain:
		sat *= 0.92
	var g0 = Engine.get_main_loop().root.get_node_or_null("/root/Game")
	if g0 and int(g0.art_style) == 2:
		# Comic: near-neutral darks so asphalt stays charcoal, not violet-blue, under the ink.
		cool = cool.lerp(Color(0.5, 0.5, 0.53), 0.7)
	env.adjustment_color_correction = _make_lut(warm, cool, sat, lift)
	# Painted fill light: the shadow side takes a chosen palette colour (mostly), not the raw
	# radiance of the bright illustrated sky, so shadows stay deep and coloured.
	var p := palette(tod, rain)
	env.ambient_light_color = p["ambient"]
	if g0 and int(g0.art_style) == 2:
		env.ambient_light_color = (p["ambient"] as Color).lerp(Color(0.5, 0.52, 0.5), 0.55)
	env.ambient_light_sky_contribution = 0.3
	env.ambient_light_energy *= float(p["amb_e"])
	# Tonemapping: ACES shifts the hues of the painted palette; AgX / linear keep them.
	var g = Engine.get_main_loop().root.get_node_or_null("/root/Game")
	var tm := String(g.flag("pv_tm", "agx")) if g else "agx"
	match tm:
		"linear":
			env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
		"filmic":
			env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
		"aces":
			env.tonemap_mode = Environment.TONE_MAPPER_ACES
		_:
			env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.adjustment_saturation = 1.0
	env.adjustment_contrast = 1.04
	# Comic: brighter, punchier print (flat colour reads better a step lighter under the ink).
	if g and int(g.art_style) == 2:
		env.tonemap_exposure *= 1.25
		env.adjustment_contrast = 1.1
	# Manga is black ink on paper: no colour grade after the ink pass (it would tint the paper).
	if g and int(g.art_style) == 3:
		env.adjustment_color_correction = null
		env.adjustment_contrast = 1.0
	if g and g.has_flag("pv_exp"):
		env.tonemap_exposure = float(g.flag("pv_exp", "1"))

static func _make_lut(warm: Color, cool: Color, sat: float, lift: float) -> ImageTexture3D:
	const N := 16
	var imgs: Array[Image] = []
	for b in N:
		var img := Image.create(N, N, false, Image.FORMAT_RGB8)
		for g in N:
			for r in N:
				var c := Vector3(r, g, b) / float(N - 1)
				var l := c.dot(Vector3(0.2126, 0.7152, 0.0722))
				# saturation around luma, strongest in the mids
				var mids := 1.0 - absf(l * 2.0 - 1.0)
				c = Vector3(l, l, l).lerp(c, lerpf(1.0, sat, 0.5 + 0.5 * mids))
				# split tone: shadows towards cool, highlights towards warm (soft-light blend)
				var sh := clampf(1.0 - l * 2.2, 0.0, 1.0) * 0.22
				var hi := clampf(l * 1.8 - 0.8, 0.0, 1.0) * 0.18
				var cv := Vector3(cool.r, cool.g, cool.b)
				var wv := Vector3(warm.r, warm.g, warm.b)
				c = c.lerp(c * cv * 2.0, sh * 0.5).lerp(c * (wv / maxf(maxf(wv.x, wv.y), wv.z)), hi)
				# lifted, coloured blacks (printed / painted feel, never crushed)
				c = c * (1.0 - lift) + cv * lift
				img.set_pixel(r, g, Color(clampf(c.x, 0, 1), clampf(c.y, 0, 1), clampf(c.z, 0, 1)))
		imgs.append(img)
	var t := ImageTexture3D.new()
	t.create(Image.FORMAT_RGB8, N, N, N, false, imgs)
	return t

## The illustrated skies already carry their painted sun glow: no extra HDR boost on white
## clouds, and dimmer reflections of the bright pastel sky on glossy paint and leathers.
static func tune_sky(sky_mat: ShaderMaterial, tod: int) -> void:
	sky_mat.set_shader_parameter("sun_boost", 0.12)
	sky_mat.set_shader_parameter("radiance_scale", 0.55 if tod != 2 else 0.8)

## Distant ranges in layered, saturated blues (painted aerial perspective) instead of grey-green.
static func tune_backdrop(bm: ShaderMaterial, hz: Color, tod: int) -> void:
	var far := hz.lerp(Color(0.5, 0.6, 0.9), 0.35)
	var near := hz.lerp(Color(0.22, 0.3, 0.55), 0.55)
	match tod:
		1:
			far = hz.lerp(Color(0.85, 0.55, 0.7), 0.35)
			near = hz.lerp(Color(0.35, 0.25, 0.5), 0.6)
		2:
			far = hz.lerp(Color(0.2, 0.2, 0.42), 0.4)
			near = hz.lerp(Color(0.06, 0.07, 0.16), 0.7)
	bm.set_shader_parameter("far_color", far)
	bm.set_shader_parameter("near_color", near)
