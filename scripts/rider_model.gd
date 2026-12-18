extends Node3D
class_name RiderModel
## The rider, posed procedurally on the selected bike every frame:
## seated tuck (torso pitch solved so the arms reach the bars of each bike), head up, two-bone IK
## arms with the hands locked onto the grips and the fingers wrapped around the bar, IK legs with
## the balls of the feet on the footpegs, hang-off in corners.
## Throttle rolls the right wrist back around the grip; braking moves the right fingers onto the
## brake lever and pulls it; gear shifts blip the left fingers on the clutch.
##
## Works with two rigs through a bone-name profile: the leather-suited Biker (default; mitten glove
## fingers, no toe bones: finger tips and toes are found from the skin weights) and the older Ready
## Player Me avatar (--rider=rpm).
##
## Lives in the bike's leaning frame (bike space: -Z forward, +X right, origin on the ground).
## All solving happens in skeleton space (avatar faces +Z, left = +X); bike points are mapped
## with (x, y, z) -> (-x, y, -z).

const PROFILES := {
	"biker": {
		"model": "res://assets/rider2/Biker.glb",
		"hips": "Origin", "spine": ["Spine1", "Spine2", "Spine3"], "neck": "Neck", "head": "Head",
		"eyes": ["Leye", "Reye"],
		"L": {"clav": "Lclavicle", "arm": "Lshoulder", "fore": "Lelbow", "hand": "Lwrist",
			"fingers": [["Lmitt01", "Lmitt02"]], "thumb": ["Lthumb01", "Lthumb01|Rthumb02"],
			"upleg": "Lhip", "leg": "Lknee", "foot": "Lankle"},
		"R": {"clav": "Rclavicle", "arm": "Rshoulder", "fore": "Relbow", "hand": "Rwrist",
			"fingers": [["Rmitt01", "Rmitt02"]], "thumb": ["Rthumb01", "Rthumb01|Rthumb02"],
			"upleg": "Rhip", "leg": "Rknee", "foot": "Rankle"},
		"head_meshes": [],
		"seat_lift": 0.10,
		"head_comp": 0.47,
	},
	"rpm": {
		"model": "res://assets/rider/rider.glb",
		"hips": "Hips", "spine": ["Spine", "Spine1", "Spine2"], "neck": "Neck", "head": "Head",
		"eyes": ["LeftEye", "RightEye"],
		"L": {"clav": "LeftShoulder", "arm": "LeftArm", "fore": "LeftForeArm", "hand": "LeftHand",
			"fingers": [["LeftHandIndex1", "LeftHandIndex2", "LeftHandIndex3", "LeftHandIndex4"],
				["LeftHandMiddle1", "LeftHandMiddle2", "LeftHandMiddle3", "LeftHandMiddle4"],
				["LeftHandRing1", "LeftHandRing2", "LeftHandRing3", "LeftHandRing4"],
				["LeftHandPinky1", "LeftHandPinky2", "LeftHandPinky3", "LeftHandPinky4"]],
			"thumb": ["LeftHandThumb1", "LeftHandThumb2", "LeftHandThumb3", "LeftHandThumb4"],
			"upleg": "LeftUpLeg", "leg": "LeftLeg", "foot": "LeftFoot", "toe": "LeftToeBase", "toe_end": "LeftToe_End"},
		"R": {"clav": "RightShoulder", "arm": "RightArm", "fore": "RightForeArm", "hand": "RightHand",
			"fingers": [["RightHandIndex1", "RightHandIndex2", "RightHandIndex3", "RightHandIndex4"],
				["RightHandMiddle1", "RightHandMiddle2", "RightHandMiddle3", "RightHandMiddle4"],
				["RightHandRing1", "RightHandRing2", "RightHandRing3", "RightHandRing4"],
				["RightHandPinky1", "RightHandPinky2", "RightHandPinky3", "RightHandPinky4"]],
			"thumb": ["RightHandThumb1", "RightHandThumb2", "RightHandThumb3", "RightHandThumb4"],
			"upleg": "RightUpLeg", "leg": "RightLeg", "foot": "RightFoot", "toe": "RightToeBase", "toe_end": "RightToe_End"},
		"head_meshes": ["Wolf3D_Head", "Wolf3D_Teeth", "EyeLeft", "EyeRight", "Wolf3D_Headwear"],
		"seat_lift": 0.105,
	},
}

const SUIT_SHADER := preload("res://shaders/rider_suit.gdshader")
const SUIT_FP_SHADER := preload("res://shaders/rider_suit_fp.gdshader")
const GRIP_RADIUS := 0.02                          # grip rubber + glove

var def: Dictionary = {}       # BikeDefs entry (contact points); defaults to the selected bike
var prof: Dictionary
var GRIP_IN: Vector3
var GRIP_OUT: Vector3
var LEVER_IN: Vector3
var LEVER_OUT: Vector3
var PEG: Vector3
var SEAT: Vector3

var skel: Skeleton3D
var meshes: Array[MeshInstance3D] = []
var head_meshes: Array[MeshInstance3D] = []
var _rest_local: Array[Transform3D] = []
var _g: Array[Transform3D] = []         # working global (skeleton-space) transforms
var _children := {}                     # bone -> [descendant bones incl. itself]
var _b := {}                            # name -> index
var _side := {}                         # 1.0 / -1.0 -> resolved bone indices for that side
var _tip := {}                          # last bone of a chain -> tip offset in its rest-local frame
var _knee_front_local := {}            # thigh / shin bone -> kneecap direction in its local frame
var _hand_side_local := {}              # hand bone -> index->pinky direction in its local frame

# inputs (smoothed)
var throttle := 0.0
var brake := 0.0
var lean := 0.0
var steer := 0.0
var speed := 0.0
var clutch := 0.0
var _thr_s := 0.0
var _brk_cover := 0.0
var _brk_pull := 0.0
var _hang := 0.0
var _tuck := 0.0
var _pitch_extra := 0.0
# Race-style body states (smoothed 0..1 unless noted):
var has_intent := false    # set by Rider (tools that only set `lean` leave it off)
var lean_intent := 0.0     # input: where the bike is about to lean (rad); the body moves there first
var _drive := 0.0          # lean the body is working towards (leads the bike)
var _antic_gain := 1.0
var _antic := 0.0          # anticipation: bike still behind the rider's weight shift (-1..1)
var turn_ahead := 0.0      # input: upcoming bend, -1 left .. +1 right (set by Rider)
var accel := 0.0           # input: longitudinal acceleration (m/s^2)
var _situp := 0.0          # braking: out of the tuck, arms braced
var _leg_out := 0.0        # signed: inside leg off the peg while braking into a bend (+ right)
var _look := 0.0           # head yaw towards the corner exit (-1..1)
var _surge := 0.0          # smoothed accel for body sway
var _lean_slow := 0.0      # sustained lean (rad)
var _hang_v := 0.0
var _upper_v := 0.0
var _crouch := 0.0         # forward lean into the wind, grows with speed
var _crouch_v := 0.0
var _t := 0.0
var _look_v := 0.0
var wheelie01 := 0.0       # input: front wheel up 0..1
var _glance := 0.0         # shoulder check (-1 left .. +1 right)
var _glance_v := 0.0
var _glance_t := 0.0       # remaining time of the current glance
var _glance_cd := 0.0
var _glance_dir := 0.0
var _foot := 0.0           # left foot down on the road when stopped (0..1)
var _foot_v := 0.0
var _surge_v := 0.0
var _upper := 0.0          # upper-body lean-in (-1..1), follows the lean quickly
var _tucked := false
var _tuck_hold := 0.0
var _brake_hold := 0.0
var knee_drag := {1.0: false, -1.0: false}   # knee slider on the asphalt (set by Rider)
var _head_rest := Vector3.ZERO     # head position in the neutral seated pose
var frozen := false
var lever_pull := 0.0      # current brake lever pull (for the bike's lever mesh)
var clutch_pull := 0.0

func _ready() -> void:
	if def.is_empty():
		def = BikeDefs.current()
	GRIP_IN = def["grip_in"]
	GRIP_OUT = def["grip_out"]
	LEVER_IN = def["lever_in"]
	LEVER_OUT = def["lever_out"]
	PEG = def["peg"]
	SEAT = def["seat"]
	life_enabled = not Game.has_flag("nolife")
	prof = PROFILES["rpm" if String(Game.flag("rider", "biker")) == "rpm" else "biker"]
	var avatar: Node3D = load(prof["model"]).instantiate()
	avatar.rotation.y = PI               # avatar faces +Z; the bike faces -Z
	add_child(avatar)
	skel = avatar.find_children("*", "Skeleton3D", true, false)[0]
	for m in avatar.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		_smooth_mesh(mi)
		meshes.append(mi)
		mi.layers = BikeVisual.BIKE_LAYER
		if mi.name in prof["head_meshes"]:
			head_meshes.append(mi)
	apply_suit(Game.suit_color)
	var n := skel.get_bone_count()
	_rest_local.resize(n)
	_g.resize(n)
	for i in n:
		_rest_local[i] = skel.get_bone_rest(i)
		_b[skel.get_bone_name(i)] = i
		_children[i] = [i]
	for i in n:
		var p := skel.get_bone_parent(i)
		while p >= 0:
			_children[p].append(i)
			p = skel.get_bone_parent(p)
	for side: float in [1.0, -1.0]:
		var src: Dictionary = prof["R" if side > 0 else "L"]
		var d := {}
		for k in ["clav", "arm", "fore", "hand", "upleg", "leg", "foot"]:
			d[k] = _b[src[k]]
		d["fingers"] = []
		for chain: Array in src["fingers"]:
			d["fingers"].append(chain.map(func(b): return _b[b]))
		d["thumb"] = (src["thumb"] as Array).map(func(b): return _b[b])
		d["toe"] = _b.get(src.get("toe", ""), -1)
		d["toe_end"] = _b.get(src.get("toe_end", ""), -1)
		_side[side] = d
	_measure_rig()
	_load_surface()
	update_pose(1.0)
	_head_rest = head_position()

## Swap in the baked subdivided mesh (scripts/tools/rider_smooth_bake.gd: one level of Loop
## subdivision, ~4x the triangles, smooth normals across seams) and a richer suit material:
## soft leather sheen, a little rim light, filtered texture. --nosmooth keeps the original.
func _smooth_mesh(mi: MeshInstance3D) -> void:
	if Game.has_flag("nosmooth"):
		return
	var path := "res://assets/rider2/smooth_%s.res" % String(mi.name).validate_filename()
	if prof["model"] == "res://assets/rider2/Biker.glb" and ResourceLoader.exists(path):
		mi.mesh = load(path)
	var smoothed: bool = (mi.mesh.surface_get_format(0) & Mesh.ARRAY_FORMAT_COLOR) != 0
	for si in mi.mesh.get_surface_count():
		var src := mi.mesh.surface_get_material(si) as BaseMaterial3D
		if src == null:
			continue
		if smoothed:
			var sm := ShaderMaterial.new()
			sm.shader = SUIT_SHADER
			sm.set_shader_parameter("albedo_tex", src.albedo_texture)
			_suit_mats.append(sm)
			mi.set_surface_override_material(si, sm)
			continue
		var m := StandardMaterial3D.new()
		m.albedo_texture = src.albedo_texture
		m.albedo_color = src.albedo_color
		m.cull_mode = src.cull_mode
		m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		m.roughness = 0.42
		m.metallic_specular = 0.55
		m.rim_enabled = true
		m.rim = 0.25
		m.rim_tint = 0.6
		mi.set_surface_override_material(si, m)

## Rig facts that are not in the bone list: finger/thumb tips (rigs without tip bones), the toe
## (rigs without toe bones) and the across-the-knuckles direction of each hand.
func _measure_rig() -> void:
	var rest_g: Array[Transform3D] = []
	rest_g.resize(skel.get_bone_count())
	for i in rest_g.size():
		rest_g[i] = skel.get_bone_global_rest(i)
	for side: float in [1.0, -1.0]:
		var d: Dictionary = _side[side]
		var chains: Array = d["fingers"].duplicate()
		chains.append(d["thumb"])
		for chain: Array in chains:
			if chain.size() >= 4:
				continue          # last bone is already a tip marker
			var last: int = chain[-1]
			var prev: int = chain[-2] if chain.size() > 1 else d["hand"]
			var dir := (rest_g[last].origin - rest_g[prev].origin).normalized()
			var reach := _vertex_reach(last, rest_g[last].origin, dir)
			var tip := rest_g[last].origin + dir * maxf(reach - 0.006, 0.02)
			_tip[last] = rest_g[last].affine_inverse() * tip
		# Kneecap direction (rest pose faces +Z) in the thigh's and shin's local frames.
		for lb in [d["upleg"], d["leg"]]:
			_knee_front_local[lb] = rest_g[lb].basis.inverse() * Vector3(0, 0, 1)
		# Index -> pinky across the knuckles. In the rest pose both hands' index side faces +Z.
		var hb: int = d["hand"]
		_hand_side_local[hb] = rest_g[hb].basis.inverse() * Vector3(0, 0, -1)
		if d["toe"] < 0:
			var f: int = d["foot"]
			var reach := _vertex_reach(f, rest_g[f].origin, Vector3(0, 0, 1))
			var toe := rest_g[f].origin + Vector3(0, 0, reach)
			toe.y = rest_g[f].origin.y - 0.045
			_tip[f] = rest_g[f].affine_inverse() * toe

## Farthest extent along `dir` of the skin vertices mostly weighted to `bone`, from `origin`.
func _vertex_reach(bone: int, origin: Vector3, dir: Vector3) -> float:
	var best := 0.0
	for mi in meshes:
		if mi.mesh == null:
			continue
		for si in mi.mesh.get_surface_count():
			var arr := mi.mesh.surface_get_arrays(si)
			var bones = arr[Mesh.ARRAY_BONES]
			var weights = arr[Mesh.ARRAY_WEIGHTS]
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			if bones == null or weights == null or verts.is_empty():
				continue
			var per := int(bones.size() / verts.size())
			for v in verts.size():
				var w := 0.0
				for k in per:
					if int(bones[v * per + k]) == bone:
						w += float(weights[v * per + k])
				if w > 0.5:
					best = maxf(best, (verts[v] - origin).dot(dir))
	return best

## Position of joint k of a chain (k == size -> the measured tip of the last bone).
func _chain_pt(chain: Array, k: int) -> Vector3:
	if k < chain.size():
		return _g[chain[k]].origin
	var last: int = chain[-1]
	return _g[last] * (_tip[last] as Vector3)

func _chain_len(chain: Array) -> int:
	return chain.size() + (1 if _tip.has(chain[-1]) else 0)

func _toe_pt(d: Dictionary) -> Vector3:
	if d["toe"] >= 0:
		return _g[d["toe"]].origin
	return _g[d["foot"]] * (_tip[d["foot"]] as Vector3)

var _fp_arms: Array[MeshInstance3D] = []   # forearm+glove-only copies, shown in first person

## First person: show only the forearms and gloves (separate meshes built from the suit by bone
## weights), hide everything else: head, torso, shoulders, upper arms, legs. No fading, no seams.
var first_person := false
var bars_xf := Transform3D.IDENTITY    # handlebar steering transform (bike leaning frame)
## Cockpit camera position (bike leaning frame), set by Rider each frame.
var fp_cam_local := Vector3(0, 1.3, 0.35)

var _suit_mats: Array[ShaderMaterial] = []

## Apply the player's suit colours (Game.SUIT_COLORS) to every rider material.
func apply_suit(idx: int) -> void:
	var sc: Array = Game.SUIT_COLORS[clampi(idx, 0, Game.SUIT_COLORS.size() - 1)]
	for sm in _suit_mats:
		sm.set_shader_parameter("suit_main", sc[1])
		sm.set_shader_parameter("suit_accent", sc[2])
		sm.set_shader_parameter("glove_main", sc[3])
		sm.set_shader_parameter("glove_accent", sc[4])

## First person: rider geometry closer than this to the camera is dithered away (m).
const FP_NEAR_FADE := 0.36

func set_first_person(fp: bool) -> void:
	first_person = fp
	if fp and _fp_arms.is_empty():
		_build_fp_arms()
		apply_suit(Game.suit_color)
	for mi in meshes:
		mi.visible = not fp
	for a in _fp_arms:
		a.visible = fp

func _build_fp_arms() -> void:
	# Per side: bones that make up the arm, and the rest-pose rotation that swings the upper arm
	# into a straight continuation of the forearm (so in first person the sleeve runs on past the
	# elbow and out of frame instead of ending in view).
	var arm_info := {}
	for side: float in [1.0, -1.0]:
		var sd: Dictionary = _side[side]
		var ua: int = sd["arm"]
		var fa: int = sd["fore"]
		var hb: int = sd["hand"]
		var sh_p := skel.get_bone_global_rest(ua).origin
		var el_p := skel.get_bone_global_rest(fa).origin
		var wr_p := skel.get_bone_global_rest(hb).origin
		var u := (sh_p - el_p).normalized()
		var f := (el_p - wr_p).normalized()      # continuing back past the elbow
		var ax := u.cross(f)
		var rot := Basis() if ax.length() < 1e-5 else Basis(ax.normalized(), u.angle_to(f))
		var hand_bones := {}
		for bi in _children[hb]:
			hand_bones[bi] = true
		arm_info[side] = {"ua": ua, "fa": fa, "elbow": el_p, "rot": rot, "hand": hand_bones, "fdir": f}
	for mi in meshes:
		if mi in head_meshes or mi.mesh == null:
			continue
		var out := ArrayMesh.new()
		for si in mi.mesh.get_surface_count():
			var arrays := mi.mesh.surface_get_arrays(si)
			var bones = arrays[Mesh.ARRAY_BONES]
			var weights = arrays[Mesh.ARRAY_WEIGHTS]
			var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
			if bones == null or weights == null or idx.is_empty():
				continue
			var per := int(bones.size() / verts.size())
			var keepv := PackedByteArray()
			keepv.resize(verts.size())
			for v in verts.size():
				for side in arm_info:
					var info: Dictionary = arm_info[side]
					var w_hand := 0.0
					var w_arm := 0.0
					for k in per:
						var bi := int(bones[v * per + k])
						var w := float(weights[v * per + k])
						if info["hand"].has(bi):
							w_hand += w
						elif bi == info["fa"] or bi == info["ua"]:
							w_arm += w
					if w_hand + w_arm < 0.6:
						continue
					keepv[v] = 1
					if w_hand < 0.5:
						# Sleeve: rigidly on the forearm; upper-arm part swung onto the forearm line.
						var w_ua := 0.0
						for k in per:
							if int(bones[v * per + k]) == info["ua"]:
								w_ua += float(weights[v * per + k])
						if w_ua > 0.0:
							var el: Vector3 = info["elbow"]
							var r: Basis = info["rot"]
							var t := clampf(w_ua * 2.0, 0.0, 1.0)
							var moved := el + r * (verts[v] - el)
							# Stretch it ~3x further back along the forearm line: the open end of the
							# copy then stays well out of frame in every lean.
							var fdir: Vector3 = info["fdir"]
							moved += fdir * maxf((moved - el).dot(fdir), 0.0) * 2.2
							verts[v] = verts[v].lerp(moved, t)
							norms[v] = norms[v].lerp(r * norms[v], t).normalized()
						for k in per:
							bones[v * per + k] = info["fa"] if k == 0 else 0
							weights[v * per + k] = 1.0 if k == 0 else 0.0
					break
			var keep := PackedInt32Array()
			for t in idx.size() / 3:
				if keepv[idx[t * 3]] and keepv[idx[t * 3 + 1]] and keepv[idx[t * 3 + 2]]:
					keep.append(idx[t * 3])
					keep.append(idx[t * 3 + 1])
					keep.append(idx[t * 3 + 2])
			if keep.is_empty():
				continue
			arrays[Mesh.ARRAY_INDEX] = keep
			arrays[Mesh.ARRAY_VERTEX] = verts
			arrays[Mesh.ARRAY_NORMAL] = norms
			arrays[Mesh.ARRAY_BONES] = bones
			arrays[Mesh.ARRAY_WEIGHTS] = weights
			arrays[Mesh.ARRAY_TANGENT] = null
			var fmt: int = mi.mesh.surface_get_format(si) & ~Mesh.ARRAY_FORMAT_TANGENT
			out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, fmt)
			var m: Material = mi.mesh.surface_get_material(si)
			if m is BaseMaterial3D:
				# Same suit finish as the body, plus a near-camera fade: the stretched sleeve behind
				# the elbow must never sweep across the lens when the arms move in a lean (it showed
				# as a big red/grey shape in the corner of the screen).
				var sm := ShaderMaterial.new()
				sm.shader = SUIT_FP_SHADER
				sm.set_shader_parameter("albedo_tex", (m as BaseMaterial3D).albedo_texture)
				sm.set_shader_parameter("near_fade", FP_NEAR_FADE)
				_suit_mats.append(sm)
				m = sm
			out.surface_set_material(out.get_surface_count() - 1, m)
		if out.get_surface_count() == 0:
			continue
		var c := MeshInstance3D.new()
		c.mesh = out
		c.skin = mi.skin
		c.layers = mi.layers
		c.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.get_parent().add_child(c)
		c.transform = mi.transform
		c.skeleton = c.get_path_to(skel)
		c.visible = false
		_fp_arms.append(c)

## Midpoint between the shoulder joints (bike-leaning-frame space).
func shoulder_mid() -> Vector3:
	var m := (_g[_side[-1.0]["arm"]].origin + _g[_side[1.0]["arm"]].origin) * 0.5
	return Vector3(-m.x, m.y, -m.z)

## First-person camera mount: above and behind the rider's shoulders, placed relative to the bike's
## bars (same view on every bike and rider: ~0.46 m above and 0.74 m behind the grips), dipping a
## little as the rider tucks in at speed.
func fp_camera_position() -> Vector3:
	var g := GRIP_IN.lerp(GRIP_OUT, 0.5)
	return Vector3(0.0, g.y + 0.46 - 0.015 * _tuck, g.z + 0.74 + 0.01 * _tuck)

## Eye position (bike-leaning-frame space).
func eye_position() -> Vector3:
	var e := (_g[_b[prof["eyes"][0]]].origin + _g[_b[prof["eyes"][1]]].origin) * 0.5
	return Vector3(-e.x, e.y, -e.z)

## First-person camera mount: a chin cam just below and in front of the eyes (classic onboard view).
func chin_cam_position() -> Vector3:
	var head := _g[_b[prof["head"]]]
	var e := (_g[_b[prof["eyes"][0]]].origin + _g[_b[prof["eyes"][1]]].origin) * 0.5
	var p := e + head.basis.y.normalized() * -0.07 + head.basis.z.normalized() * 0.06
	return Vector3(-p.x, p.y, -p.z)

# ------------------------------------------------------------------ helpers

static func _sk(v: Vector3) -> Vector3:
	return Vector3(-v.x, v.y, -v.z)

func _bi(n: String) -> int:
	return _b[n]

func _fk_all() -> void:
	for i in _g.size():
		var p := skel.get_bone_parent(i)
		_g[i] = _rest_local[i] if p < 0 else _g[p] * _rest_local[i]

## Rotate a bone and everything below it about a pivot (global rotation).
func _rot(bone: int, axis: Vector3, angle: float, pivot: Vector3) -> void:
	if absf(angle) < 1e-6 or axis.length_squared() < 1e-10:
		return
	var r := Basis(axis.normalized(), angle)
	for j in _children[bone]:
		var t: Transform3D = _g[j]
		_g[j] = Transform3D(r * t.basis, pivot + r * (t.origin - pivot))

## Rotate a bone subtree with an arbitrary basis about a pivot.
func _rot_basis(bone: int, r: Basis, pivot: Vector3) -> void:
	for j in _children[bone]:
		var t: Transform3D = _g[j]
		_g[j] = Transform3D(r * t.basis, pivot + r * (t.origin - pivot))

func _move(bone: int, delta: Vector3) -> void:
	for j in _children[bone]:
		_g[j].origin += delta

## Shortest-arc rotation of a bone subtree so the direction from `bone` to point `tip` points at `target`.
func _aim_pt(bone: int, tip: Vector3, target: Vector3) -> void:
	var o := _g[bone].origin
	var a := (tip - o).normalized()
	var b := (target - o).normalized()
	var axis := a.cross(b)
	if axis.length() < 1e-6:
		return
	_rot(bone, axis, a.angle_to(b), o)

func _aim(bone: int, tip_bone: int, target: Vector3) -> void:
	_aim_pt(bone, _g[tip_bone].origin, target)

## Two-bone IK: root -> mid -> end reaches `target`, bending towards `pole` (a direction).
func _two_bone(root: int, mid: int, end: int, target: Vector3, pole: Vector3) -> void:
	var s := _g[root].origin
	var l1 := (_g[mid].origin - s).length()
	var l2 := (_g[end].origin - _g[mid].origin).length()
	var to_t := target - s
	var d := clampf(to_t.length(), 0.05, l1 + l2 - 0.002)
	var dir := to_t.normalized()
	var a := (l1 * l1 - l2 * l2 + d * d) / (2.0 * d)
	var h := sqrt(maxf(l1 * l1 - a * a, 0.0))
	var pp := (pole - dir * pole.dot(dir))
	pp = pp.normalized() if pp.length() > 1e-5 else Vector3.UP
	var elbow := s + dir * a + pp * h
	_aim(root, mid, elbow)
	_aim(mid, end, s + dir * d)

## Orient a bone subtree so (forward_from, side_from) -> (forward_to, side_to).
func _orient(bone: int, f_from: Vector3, s_from: Vector3, f_to: Vector3, s_to: Vector3) -> void:
	var b_from := _frame(f_from, s_from)
	var b_to := _frame(f_to, s_to)
	_rot_basis(bone, b_to * b_from.inverse(), _g[bone].origin)

static func _frame(f: Vector3, s: Vector3) -> Basis:
	var x := f.normalized()
	var z := x.cross(s).normalized()
	var y := z.cross(x).normalized()
	return Basis(x, y, z)

## Current index->pinky direction of a hand.
func _hand_across(d: Dictionary) -> Vector3:
	var hb: int = d["hand"]
	var f: Array = d["fingers"]
	if f.size() >= 4:
		return _g[f[3][0]].origin - _g[f[0][0]].origin
	return _g[hb].basis * (_hand_side_local[hb] as Vector3)

## Knuckle (base of the middle finger) of a hand.
func _knuckle(d: Dictionary) -> Vector3:
	var f: Array = d["fingers"]
	return _g[f[1][0] if f.size() >= 4 else f[0][0]].origin

# ------------------------------------------------------------------ posing

# ------------------------------------------------------------------ natural "life" layer
# Riders are never still: small continuous drifts (head, elbows, knees, seat) plus occasional
# little actions (mirror check, glance at the dash, relaxing an elbow, re-placing a foot, a seat
# shuffle, a neck stretch). Everything is smooth (sums of slow sines, eased envelopes) and fades
# out when the rider is busy (hard braking, deep hang-off, crash).
enum Act { NONE, MIRROR, DASH, ELBOW, FOOT, SHUFFLE, STRETCH, KNEE }
var life_enabled := true
var _rng := RandomNumberGenerator.new()
var _ph := PackedFloat32Array()
var _act := Act.NONE
var _act_t := 0.0
var _act_dur := 1.0
var _act_side := 1.0
var _act_cd := 2.5
var _calm := 1.0
var _seat := 0.0           # seat weight shift (buttocks) toward the inside, a little bouncy
var _seat_v := 0.0
var _lean_rate := 0.0
var _lean_prev := 0.0
var _life_head := Vector3.ZERO     # (pitch, yaw, roll) degrees
var _life_elbow := {1.0: Vector2.ZERO, -1.0: Vector2.ZERO}   # (out, down) pole offsets
var _life_knee := {1.0: 0.0, -1.0: 0.0}                      # knee opening offset
var _life_foot := {1.0: Vector3.ZERO, -1.0: Vector3.ZERO}    # ankle offset (skeleton space)
var _life_hip := Vector3.ZERO

## Smooth pseudo-noise in about [-1, 1] for channel ch at base frequency f (Hz-ish).
func _n(ch: int, f: float) -> float:
	if _ph.is_empty():
		_rng.randomize()
		for i in 32:
			_ph.append(_rng.randf() * TAU)
	var p := _ph[ch % 32]
	var w := _t * f * TAU
	return sin(w + p) * 0.5 + sin(w * 1.73 + p * 2.1) * 0.3 + sin(w * 2.91 + p * 3.7) * 0.2

## Eased envelope of the current action (0 -> 1 -> 0 over its duration).
func _act_w() -> float:
	if _act == Act.NONE:
		return 0.0
	var u := clampf(_act_t / _act_dur, 0.0, 1.0)
	return smoothstep(0.0, 0.25, u) * (1.0 - smoothstep(0.65, 1.0, u))

func _update_life(dt: float) -> void:
	var busy := maxf(maxf(_situp, absf(_leg_out)), smoothstep(0.35, 0.8, absf(_hang)))
	_calm = lerpf(_calm, 0.0 if busy > 0.3 or not life_enabled else 1.0, 1.0 - exp(-3.0 * dt))
	# Seat weight shift: the buttocks slide/roll toward the inside as soon as the bike starts to
	# tip, overshoot a touch and settle (under-damped). A quick roll-rate kick makes it lead.
	_lean_rate = lerpf(_lean_rate, (lean - _lean_prev) / maxf(dt, 1e-4), 1.0 - exp(-8.0 * dt))
	_lean_prev = lean
	var seat_t := clampf(_drive / 0.4 + _antic * 0.35, -1.0, 1.0) + clampf(_lean_rate * 0.05, -0.12, 0.12)
	var ss := _spring(_seat, _seat_v, seat_t, 3.2, 0.72, dt)
	_seat = clampf(ss.x, -1.4, 1.4)
	_seat_v = ss.y
	# Pick a new little action now and then.
	if _act != Act.NONE:
		_act_t += dt
		if _act_t >= _act_dur:
			_act = Act.NONE
			_act_cd = _rng.randf_range(2.0, 5.5)
	else:
		_act_cd -= dt
		if _act_cd <= 0.0 and _calm > 0.7 and life_enabled:
			var pool := [Act.MIRROR, Act.DASH, Act.STRETCH]
			if speed > 4.0:
				pool += [Act.ELBOW, Act.ELBOW, Act.FOOT, Act.SHUFFLE, Act.KNEE]
			if _tuck > 0.5:
				pool = [Act.MIRROR, Act.ELBOW, Act.FOOT, Act.KNEE]
			_act = pool[_rng.randi() % pool.size()]
			_act_side = 1.0 if _rng.randf() < 0.5 else -1.0
			_act_t = 0.0
			_act_dur = {Act.MIRROR: 0.9, Act.DASH: 0.75, Act.ELBOW: 1.5, Act.FOOT: 0.85,
				Act.SHUFFLE: 1.0, Act.STRETCH: 1.4, Act.KNEE: 1.6}[_act] * _rng.randf_range(0.85, 1.2)
			if _act == Act.FOOT and speed < 1.5:
				_act_side = 1.0   # left foot is on the road at a stop
	var aw := _act_w() * _calm
	var c := _calm
	var wind := smoothstep(20.0, 55.0, speed)
	# Head: slow wandering gaze + wind buffet at speed + actions.
	var hp := _n(0, 0.23) * 2.0 * c + _n(1, 5.5) * 0.6 * wind
	var hy := _n(2, 0.17) * 4.0 * c + _n(3, 4.7) * 0.5 * wind
	var hr := _n(4, 0.21) * 1.5 * c + _n(5, 6.1) * 0.6 * wind
	if _act == Act.MIRROR:
		hy += 15.0 * _act_side * aw
		hr += 4.0 * _act_side * aw
		hp += 4.0 * aw
	elif _act == Act.DASH:
		hp += 11.0 * aw
	elif _act == Act.STRETCH:
		hr += 11.0 * _act_side * aw
		hy += 4.0 * _act_side * aw
	_life_head = Vector3(hp, hy, hr)
	# Elbows: drift in/out independently, flutter in the wind at speed.
	for side: float in [1.0, -1.0]:
		var ch := 6 if side > 0.0 else 9
		var eo := _n(ch, 0.19) * 0.12 * c + _n(ch + 1, 6.5) * 0.05 * wind
		var ed := _n(ch + 2, 0.15) * 0.08 * c
		if _act == Act.ELBOW and side == _act_side:
			eo += 0.35 * aw
			ed += 0.25 * aw
		if _act == Act.STRETCH and side == _act_side:
			ed -= 0.15 * aw
		_life_elbow[side] = Vector2(eo, ed)
		# Knees: drift open/closed against the tank; the wind pulls a loose knee at speed.
		var kc := 12 if side > 0.0 else 14
		var ko := _n(kc, 0.13) * 0.12 * c + _n(kc + 1, 4.0) * 0.04 * wind
		if _act == Act.KNEE and side == _act_side:
			ko += 0.45 * aw
		_life_knee[side] = ko
		# Foot: lifted off the peg, slid back and set down again.
		var fo := Vector3.ZERO
		if _act == Act.FOOT and side == _act_side:
			var u := clampf(_act_t / _act_dur, 0.0, 1.0)
			fo = Vector3(0, 0.035 * sin(u * PI), -0.02 * sin(u * PI)) * c
		_life_foot[side] = fo
	# Hips: settle side to side a little; seat shuffle lifts and slides back.
	var hip := Vector3(_n(16, 0.11) * 0.006 * c, 0, _n(17, 0.09) * 0.005 * c)
	if _act == Act.SHUFFLE:
		var u := clampf(_act_t / _act_dur, 0.0, 1.0)
		hip += Vector3(0.008 * _act_side * sin(u * PI), 0.018 * sin(u * PI), -0.018 * smoothstep(0.2, 0.6, u) * (1.0 - smoothstep(0.7, 1.0, u)))
	_life_hip = hip

static var cpu_prof: Dictionary = {}     # dev (--cpuprof): section -> [total_us, max_us]
static func _pt(name: String, t0: int) -> int:
	var now := Time.get_ticks_usec()
	var e: Array = cpu_prof.get(name, [0, 0])
	e[0] += now - t0
	e[1] = maxi(e[1], now - t0)
	cpu_prof[name] = e
	return now

func update_pose(dt: float) -> void:
	if frozen or skel == null:
		return
	var _p := Game.has_flag("cpuprof")
	var _t0 := Time.get_ticks_usec()
	_frame_dt = clampf(dt, 1.0 / 240.0, 0.1)
	var k := 1.0 - exp(-14.0 * dt)
	_thr_s = lerpf(_thr_s, throttle, k)
	_brk_cover = move_toward(_brk_cover, 1.0 if brake > 0.04 else 0.0, dt * 6.0)
	_brk_pull = lerpf(_brk_pull, brake, k)
	# Body motion is driven by damped springs (slightly under-damped), so it has weight: it lags a
	# quick input, catches up and settles with a little overshoot instead of snapping to a pose.
	_t += dt
	_lean_slow = lerpf(_lean_slow, lean, 1.0 - exp(-1.6 * dt))
	# Lean-in follows the steering continuously: from a few degrees the body tilts to that side and
	# the inside knee starts reaching out; past ~35 deg it's a full hang-off. A real bend ahead gets
	# the body moving early (set up before turn-in).
	# The rider moves first, the bike follows (MotoGP / RIDE style): the body works towards the lean
	# the bike is ABOUT to have (the lean target), not the current lean, and while the bike is still
	# catching up the weight shift is exaggerated (anticipation): butt, hips, shoulders and head go to
	# the inside, then the bike rolls in under them.
	var li := clampf(lean_intent, -1.0, 1.0) if has_intent else lean
	_drive = lerpf(_drive, li if absf(li) >= absf(lean) or signf(li) != signf(lean) else lerpf(lean, li, 0.6), 1.0 - exp(-9.0 * dt))
	# Strong on turn-in and on a flick to the other side; gentle when picking the bike up (the rider
	# comes back to the middle first, without throwing the body over to the other side).
	var entering := absf(li) > absf(lean) + 0.02 or (signf(li) != signf(lean) and absf(li) > 0.05)
	_antic_gain = lerpf(_antic_gain, 1.0 if entering else 0.25, 1.0 - exp(-6.0 * dt))
	_antic = lerpf(_antic, clampf((_drive - lean) / 0.3, -1.0, 1.0) * _antic_gain, 1.0 - exp(-10.0 * dt))
	var mag := absf(_drive)
	var hang_t := signf(_drive) * smoothstep(0.04, 0.6, mag) + _antic * 0.3
	if absf(turn_ahead) > 0.4 and absf(hang_t) < 0.45 and signf(turn_ahead) != -signf(_drive):
		hang_t = signf(turn_ahead) * 0.45 * smoothstep(0.4, 0.8, absf(turn_ahead))
	hang_t = clampf(hang_t, -1.1, 1.1)
	var sh := _spring(_hang, _hang_v, hang_t, 5.2, 0.82, dt)
	_hang = clampf(sh.x, -1.1, 1.1)
	_hang_v = sh.y
	# The upper body leads: it starts moving with the steering input, before the bike has rolled.
	var su := _spring(_upper, _upper_v, clampf(_drive / 0.42 + _antic * 0.45 + steer * 0.15, -1.0, 1.0), 6.5, 0.8, dt)
	_upper = clampf(su.x, -1.2, 1.2)
	_upper_v = su.y
	# Crouch: the faster you go the further forward the rider leans into the wind (on top of the
	# full tuck on fast straights).
	var sc := _spring(_crouch, _crouch_v, smoothstep(6.0, 55.0, speed), 2.4, 0.9, dt)
	_crouch = sc.x
	_crouch_v = sc.y
	# Tuck with hysteresis: settle into it on a fast straight with the throttle held, stay there
	# through brief throttle lifts, come up for real braking or real lean.
	if not _tucked and speed > 34.0 and absf(lean) < 0.28 and throttle > 0.5 and brake < 0.1:
		_tuck_hold += dt
		if _tuck_hold > 0.45:
			_tucked = true
	elif _tucked and (brake > 0.35 or absf(lean) > 0.45 or speed < 28.0):
		_tucked = false
		_tuck_hold = 0.0
	elif not _tucked:
		_tuck_hold = maxf(_tuck_hold - dt, 0.0)
	var tuck_t := clampf((speed - 28.0) / 20.0, 0.0, 1.0) if _tucked else 0.0
	_tuck = lerpf(_tuck, tuck_t, 1.0 - exp(-(2.0 if tuck_t < _tuck else 1.1) * dt))
	# Sitting up: only for real braking (not throttle blips).
	_brake_hold = _brake_hold + dt if brake > 0.4 else 0.0
	var situp_t := clampf((brake - 0.3) / 0.5, 0.0, 1.0) * clampf(speed / 15.0, 0.0, 1.0) if _brake_hold > 0.15 else 0.0
	_situp = lerpf(_situp, situp_t, 1.0 - exp(-3.4 * dt))
	_update_leg_dangle(dt)
	_update_life(dt)
	# Shoulder check: a quick glance to the side when starting a lane change on a straight.
	_glance_cd = maxf(_glance_cd - dt, 0.0)
	if _glance_t <= 0.0 and _glance_cd <= 0.0 and speed > 12.0 and absf(steer) > 0.45 and absf(turn_ahead) < 0.2 and absf(lean) < 0.2:
		_glance_t = 0.55
		_glance_cd = 5.0
		_glance_dir = signf(steer)
	_glance_t = maxf(_glance_t - dt, 0.0)
	var sgl := _spring(_glance, _glance_v, _glance_dir if _glance_t > 0.0 else 0.0, 7.0, 0.85, dt)
	_glance = sgl.x
	_glance_v = sgl.y
	# Foot down at a standstill (lifted as soon as the bike rolls).
	var sf := _spring(_foot, _foot_v, 1.0 if speed < 1.0 else 0.0, 7.0 if speed < 1.0 else 9.0, 0.8, dt)
	_foot = clampf(sf.x, 0.0, 1.0)
	_foot_v = sf.y
	# Head on its own spring: leads into the corner, settles smoothly.
	var sl := _spring(_look, _look_v, clampf(turn_ahead * 1.0 + _drive * 0.8 + _antic * 0.3, -1.0, 1.0), 4.6, 0.88, dt)
	_look = sl.x
	_look_v = sl.y
	var sg := _spring(_surge, _surge_v, clampf(accel, -12.0, 9.0), 4.5, 0.82, dt)
	_surge = sg.x
	_surge_v = sg.y
	if _p:
		_t0 = _pt("springs/life", _t0)
	_fk_all()
	if _p:
		_t0 = _pt("fk_all", _t0)
	var up := Vector3.UP
	var fwd := Vector3(0, 0, 1)          # skeleton space forward
	var hips := _bi(prof["hips"])
	var spine: Array = (prof["spine"] as Array).map(func(b): return _b[b])

	# --- pelvis on the seat, tilted forward; hang off the inside in corners ---
	# Off the inside of the seat when hanging off; slid back for the tuck; shoved forward against the
	# tank by braking, pressed back by acceleration.
	var hip_target := _sk(SEAT) + up * float(prof["seat_lift"]) + Vector3(-_hang * 0.27, -absf(_hang) * 0.03, 0)
	hip_target += Vector3(0, -0.01 * _tuck, -0.05 * _tuck)
	hip_target += Vector3(0, 0, 0.004 * maxf(-_surge, 0.0) - 0.002 * maxf(_surge, 0.0))
	# Road texture through the seat: a small, irregular bob growing with speed.
	var sp01 := clampf(speed / 50.0, 0.0, 1.0)
	hip_target.y += (sin(_t * 5.1) * 0.6 + sin(_t * 8.3 + 1.1) * 0.4) * 0.002 * sp01
	# Buttocks slide onto the inside cheek as the bike tips (bouncy seat spring) + life drift.
	hip_target += Vector3(-_seat * 0.012, -absf(_seat) * 0.006, 0) + _life_hip
	_move(hips, hip_target - _g[hips].origin)
	var base_pitch := deg_to_rad(42.0 + _post("crouch") + 5.0 * _crouch + 8.0 * _tuck + 10.0 * wheelie01)
	_rot(hips, Vector3.RIGHT, base_pitch, _g[hips].origin)

	# --- spine curve: more tuck at speed ---
	var curve := [[5.0, 3.0], [7.0, 3.0], [6.0, 3.0]]
	for i in 3:
		var bi: int = spine[i]
		_rot(bi, Vector3.RIGHT, deg_to_rad(curve[i][0] + 2.0 * _crouch + curve[i][1] * _tuck), _g[bi].origin)

	# --- torso pitch solved per bike: shoulders at a natural reach (elbows bent) from the grips ---
	var want := _target_pitch_extra(hips)
	_pitch_extra = want if dt >= 0.5 else lerpf(_pitch_extra, want, 1.0 - exp(-5.0 * dt))
	_rot(hips, Vector3.RIGHT, _pitch_extra, _g[hips].origin)
	# Pelvis tilts with the hang-off (square to the bike: no pivoting round the tank); the upper body
	# leans in with every lean, so head and shoulders go to the inside even with the seat centred.
	_rot(hips, fwd, deg_to_rad(_hang * 12.0 + _seat * 3.5), _g[hips].origin)
	# Pelvis turns a little toward the inside (inside knee opens), shoulders stay square to the bars.
	_rot(hips, up, deg_to_rad(-_seat * 3.5), _g[hips].origin)
	_rot(spine[1], up, deg_to_rad(_seat * 3.5 + _n(18, 0.12) * 1.5 * _calm), _g[spine[1]].origin)
	_rot(spine[0], fwd, deg_to_rad(_upper * 4.0), _g[spine[0]].origin)
	_rot(spine[1], fwd, deg_to_rad(_upper * 11.0 + _hang * 10.0), _g[spine[1]].origin)
	_rot(spine[2], fwd, deg_to_rad(_upper * 7.0 + _hang * 5.0), _g[spine[2]].origin)
	# Chest turns slightly to face the corner: inside shoulder back and down, outside shoulder forward
	# over the tank.
	_rot(spine[2], up, deg_to_rad(-_upper * 6.0), _g[spine[2]].origin)
	if _p:
		_t0 = _pt("pelvis+spine", _t0)
	_keep_torso_clear(spine)
	if _p:
		_t0 = _pt("torso clearance", _t0)

	# --- head up, eyes level, looking a touch into the turn ---
	var torso_pitch := 42.0 + 5.0 * _crouch + 8.0 * _tuck + 18.0 + 6.0 * _crouch + 9.0 * _tuck + rad_to_deg(_pitch_extra)
	var neck := _bi(prof["neck"])
	var head := _bi(prof["head"])
	_rot(neck, Vector3.RIGHT, deg_to_rad(-torso_pitch * 0.55), _g[neck].origin)
	_rot(head, Vector3.RIGHT, deg_to_rad(-torso_pitch * float(prof.get("head_comp", 0.38)) + _post("head")), _g[head].origin)
	# Look through the corner, eyes levelled against the lean.
	_rot(head, up, deg_to_rad(-_look * 18.0 - _glance * 38.0), _g[head].origin)
	# Breathing: a slow rise and fall of the chest.
	_rot(spine[2], Vector3.RIGHT, deg_to_rad(sin(_t * 1.7) * 0.8), _g[spine[2]].origin)
	_rot(head, fwd, deg_to_rad(-_upper * 8.0 - _hang * 10.0), _g[head].origin)
	# Tucked: chin down to the tank, eyes lifted to see over the screen.
	_rot(head, Vector3.RIGHT, deg_to_rad(-10.0 * _tuck), _g[head].origin)
	# Life: wandering gaze, mirror / dash glances, neck stretch, wind buffet (neck takes a share).
	_rot(neck, up, deg_to_rad(_life_head.y * 0.35), _g[neck].origin)
	_rot(head, up, deg_to_rad(_life_head.y * 0.65), _g[head].origin)
	_rot(head, Vector3.RIGHT, deg_to_rad(_life_head.x), _g[head].origin)
	_rot(head, fwd, deg_to_rad(-_life_head.z), _g[head].origin)

	if _p:
		_t0 = _pt("head", _t0)
	# --- arms + hands ---
	for side: float in [1.0, -1.0]:
		_pose_arm(side)
		if first_person:
			_fp_forearm(side)
	if _p:
		_t0 = _pt("arms+hands", _t0)

	# --- legs on the pegs ---
	for side: float in [1.0, -1.0]:
		_pose_leg(side)
	if _p:
		_t0 = _pt("legs", _t0)

	_apply(dt)
	if _p:
		_t0 = _pt("apply to skeleton", _t0)

## First person: only the forearms and gloves are drawn, and their sleeves run on past the elbow
## along the forearm. Aim each forearm from the (fixed) wrist back towards a point just outside the
## bottom corner of the camera view, so the sleeve always leaves the frame instead of its open end
## swinging into view when the body hangs off or tucks. The hand keeps its grip orientation.
var _fp_aim := {}

func _fp_forearm(side: float) -> void:
	var sd: Dictionary = _side[side]
	var fore: int = sd["fore"]
	var hand: int = sd["hand"]
	var wrist := _g[hand].origin
	var cam := _sk(fp_cam_local)
	# Bike frame offsets: outward, down and a bit back from the camera (skeleton x is mirrored).
	var target := cam + _sk(Vector3(side * 0.34, -0.42, 0.12))
	var aim: Vector3 = _fp_aim.get(side, target)
	aim = aim.lerp(target, 1.0 - exp(-10.0 * _frame_dt))
	_fp_aim[side] = aim
	var cur := _g[fore].origin - wrist
	var want := (aim - wrist).normalized() * cur.length()
	var ax := cur.cross(want)
	if ax.length() < 1e-6:
		return
	# Only a gentle nudge: re-aiming the whole way bent the wrist into an unnatural hook (the
	# sleeve's inside is drawn now, so its open end no longer reads as hollow).
	var r := Basis(ax.normalized(), minf(cur.angle_to(want) * 0.35, deg_to_rad(20.0)))
	var hand_b := _g[hand].basis
	_rot_basis(fore, r, wrist)
	# Undo the rotation on the hand and fingers (grip unchanged).
	_rot_basis(hand, r.inverse(), wrist)
	_g[hand].basis = hand_b

# ------------------------------------------------------------------ leg dangle phase machine
# Heavy braking into a real bend: the inside foot leaves the peg, the leg swings down/out and
# forward, holds while braking, then retracts and finds the peg as the lean builds, handing over
# to the knee-out of the hang-off. Triggered on *measured* deceleration (not just the brake
# button), with hysteresis, a cooldown and a rider-style frequency; cancelled when the brake is
# released, the corner direction flips, or the bike gets deep into the lean.
enum Leg { INACTIVE, PREPARE, RELEASE, EXTEND, HOLD, RETRACT, REACQUIRE }
const LEG_NAMES := ["inactive", "preparing", "foot release", "extension", "hold", "retraction", "peg reacquire"]
var force_dangle := 0.0     # tools: hold a leg dangle (+1 right, -1 left)
var leg_phase := Leg.INACTIVE
var _leg_t := 0.0
var _leg_side := 0.0
var _leg_cd := 0.0
var _leg_w := 0.0            # 0..1 dangle weight
var _leg_wv := 0.0

func leg_phase_name() -> String:
	return LEG_NAMES[leg_phase]

func _update_leg_dangle(dt: float) -> void:
	var cfg := RidingConfig.get_config()
	_leg_cd = maxf(_leg_cd - dt, 0.0)
	_leg_t += dt
	var decel := -accel
	var corner := signf(turn_ahead) if absf(turn_ahead) > 0.45 else 0.0
	var cancel := brake < 0.25 or (corner != 0.0 and corner != _leg_side) or absf(lean) > 0.45
	var target := 0.0
	match leg_phase:
		Leg.INACTIVE:
			if _leg_cd <= 0.0 and speed > cfg.leg_dangle_min_speed and decel > cfg.leg_dangle_min_decel and brake > 0.55 and corner != 0.0 and absf(lean) < 0.22:
				if randf() < cfg.leg_dangle_frequency:
					leg_phase = Leg.PREPARE
					_leg_side = corner
					_leg_t = 0.0
				else:
					_leg_cd = cfg.leg_dangle_cooldown * 0.5
		Leg.PREPARE:                 # body starts moving inside (hang-off anticipation)
			target = 0.08
			if cancel:
				leg_phase = Leg.RETRACT
				_leg_t = 0.0
			elif _leg_t > 0.12:
				leg_phase = Leg.RELEASE
				_leg_t = 0.0
		Leg.RELEASE:                 # foot comes off the peg
			target = 0.3
			if _leg_t > 0.1:
				leg_phase = Leg.EXTEND
				_leg_t = 0.0
		Leg.EXTEND:
			target = 1.0
			if cancel:
				leg_phase = Leg.RETRACT
				_leg_t = 0.0
			elif _leg_t > 0.35:
				leg_phase = Leg.HOLD
				_leg_t = 0.0
		Leg.HOLD:
			target = 1.0
			if cancel or _leg_t > 2.5:
				leg_phase = Leg.RETRACT
				_leg_t = 0.0
		Leg.RETRACT:
			target = 0.15
			if _leg_t > 0.28:
				leg_phase = Leg.REACQUIRE
				_leg_t = 0.0
		Leg.REACQUIRE:               # ball of the foot back on the peg
			target = 0.0
			if _leg_t > 0.15 and _leg_w < 0.03:
				leg_phase = Leg.INACTIVE
				_leg_cd = cfg.leg_dangle_cooldown
	# Extension ~0.3 s, retraction ~0.25 s (critically damped).
	var wn := 9.0 if target > _leg_w else 12.0
	var sp := _spring(_leg_w, _leg_wv, target, wn, 1.0, dt)
	_leg_w = clampf(sp.x, 0.0, 1.0)
	_leg_wv = sp.y
	_leg_out = _leg_side * _leg_w
	if force_dangle != 0.0:
		_leg_out = force_dangle

## One step of a damped spring towards `target`: returns (position, velocity).
static func _spring(x: float, v: float, target: float, w: float, zeta: float, dt: float) -> Vector2:
	var steps := maxi(1, ceili(dt / 0.02))
	var h := dt / steps
	for i in steps:
		var a := w * w * (target - x) - 2.0 * zeta * w * v
		v += a * h
		x += v * h
	return Vector2(x, v)

## Extra forward pitch of the torso (about the hips) that puts the shoulders at ~86% of the full
## arm reach from the grips: bikes with lower / further bars get a deeper crouch.
func _target_pitch_extra(hips: int) -> float:
	var d: Dictionary = _side[1.0]
	var l_arm := (_g[d["fore"]].origin - _g[d["arm"]].origin).length() + (_g[d["hand"]].origin - _g[d["fore"]].origin).length()
	var grip := _sk(GRIP_IN.lerp(GRIP_OUT, 0.48))
	# Tucked: shoulders down near the bars (elbows bent in); braking: arms near straight, braced.
	var want := l_arm * (0.8 + _post("reach") - 0.11 * _crouch - 0.13 * _tuck + 0.07 * _situp - 0.08 * wheelie01) + 0.035   # wrist a few cm behind the grip centre
	var hp := _g[hips].origin
	var sh := _g[d["arm"]].origin
	# Chest, upper chest and neck: they must stay a body-thickness above the tank / seat, so the
	# deepest lean the bike allows is part of the search (the tuck lies on the tank, never in it).
	var spine: Array = prof["spine"]
	var probes: Array = [[_g[_b[spine[1]]].origin, 0.13], [_g[_b[spine[2]]].origin, 0.12], [_g[_b[prof["neck"]]].origin, 0.1]]
	# Shoulder moves on a circle about the hip joint (pitch axis = X). Search the pitch numerically.
	var best := 0.0
	var best_err := 1e9
	for i in 61:
		var a := deg_to_rad(-16.0 + i * 0.7)
		var r := Basis(Vector3.RIGHT, a)
		var p := hp + r * (sh - hp)
		var err := absf(p.distance_to(grip) - want)
		if not _grid.is_empty():
			for pr in probes:
				var g := _gap(hp + r * ((pr[0] as Vector3) - hp), pr[1], 0.1)
				if g < 0.0:
					err += -g * 4.0 + 0.05
		if err < best_err:
			best_err = err
			best = a
	return best

func _pose_arm(side: float) -> void:
	var sd: Dictionary = _side[side]
	var shoulder: int = sd["clav"]
	var arm: int = sd["arm"]
	var fore: int = sd["fore"]
	var hand: int = sd["hand"]
	# Grips follow the handlebars as they steer (bars_xf from BikeVisual.steer_xform()).
	var gi := _sk(bars_xf * Vector3(GRIP_IN.x * side, GRIP_IN.y, GRIP_IN.z))
	var go := _sk(bars_xf * Vector3(GRIP_OUT.x * side, GRIP_OUT.y, GRIP_OUT.z))
	var axis := (go - gi).normalized()            # along the grip, pointing outwards
	var center := gi.lerp(go, 0.48)
	var up := Vector3.UP
	var fwd := Vector3(0, 0, 1)
	# Grip-local frame: "top" of the bar (perpendicular to the axis) and forward.
	var top := (up - axis * up.dot(axis)).normalized()
	var front := top.cross(axis) * (1.0 if axis.x < 0.0 else -1.0)
	if front.dot(fwd) < 0.0:
		front = -front
	# Throttle (right hand only) rolls the whole hand back around the grip axis.
	var roll := 0.0
	if side > 0:
		roll = _thr_s * deg_to_rad(30.0)
	var spin := Basis(axis, roll * (1.0 if axis.dot(Vector3(-1, 0, 0)) > 0.0 else -1.0))
	var top_r := spin * top
	var front_r := spin * front
	# Hand pose: knuckles on the top-front of the grip, back of the hand sloping up to the wrist.
	var finger_dir := (front_r * cos(deg_to_rad(32.0)) - top_r * sin(deg_to_rad(32.0))).normalized()
	var knuckle_line := axis                       # index (inside) -> pinky (outside)
	var kr := GRIP_RADIUS + 0.016
	var knuckles := center + front_r * (kr * cos(deg_to_rad(72.0))) + top_r * (kr * sin(deg_to_rad(72.0)))
	var hand_len := (_knuckle(sd) - _g[hand].origin).length()
	var wrist_target := knuckles - finger_dir * hand_len

	# Clavicle reaches a little forward/down toward the bars.
	var sh_o := _g[shoulder].origin
	var to_grip := (center - sh_o).normalized()
	var arm_dir := (_g[arm].origin - sh_o).normalized()
	var ax := arm_dir.cross(to_grip)
	# Weight-shift side of this arm: inside (body moving towards it) or outside.
	var w_in := clampf(maxf(_upper * side, 0.0) * 0.6 + maxf(_hang * side, 0.0) * 0.7, 0.0, 1.0)
	var w_out := clampf(maxf(-_upper * side, 0.0) * 0.6 + maxf(-_hang * side, 0.0) * 0.7, 0.0, 1.0)
	if ax.length() > 1e-5:
		# Outside shoulder stays back so that arm stretches out across the tank.
		_rot(shoulder, ax, arm_dir.angle_to(to_grip) * 0.22 * (1.0 - 0.7 * w_out), sh_o)
	# Out of reach (outside arm across the tank in a deep hang-off): the shoulder protracts towards
	# the grip so the arm is never asked to stretch past its length.
	var l_up := (_g[fore].origin - _g[arm].origin).length()
	var l_lo := (_g[hand].origin - _g[fore].origin).length()
	var reach := (l_up + l_lo) * 0.97
	var to_w := wrist_target - _g[arm].origin
	if to_w.length() > reach:
		var push := minf(to_w.length() - reach, 0.12)
		_move(shoulder, to_w.normalized() * push)
	# Elbows bent outwards and down.
	var out := Vector3(-side, 0, 0)               # rider's right side = -X in skeleton space
	# Elbows: low and out; in a lean the inside elbow drops and opens, the outside arm reaches over
	# the tank (its elbow tucks in).
	var hg_a := clampf(absf(_hang), 0.0, 1.0)
	var in_arm := 1.0 if signf(_hang) == side else -1.0
	# Elbows out beside the tank (not down onto it), a little lower when tucked; in a lean the inside
	# elbow drops and opens, the outside arm reaches across a little (elbow slightly in).
	var pole := (out * (0.95 + _post("elbow_out") + 0.3 * maxf(in_arm, 0.0) * hg_a - 0.12 * maxf(-in_arm, 0.0) * hg_a) + Vector3.DOWN * (0.5 + 0.15 * _tuck + 0.2 * maxf(in_arm, 0.0) * hg_a) + Vector3(0, 0, -0.3)).normalized()
	# Weight shift: the outside arm extends over the tank (elbow in and up, near straight), the inside
	# elbow bends, drops and opens towards the corner.
	pole = (pole - out * 0.2 * w_out + Vector3.UP * 0.35 * w_out + out * 0.35 * w_in + Vector3.DOWN * 0.3 * w_in).normalized()
	var le: Vector2 = _life_elbow[side]
	pole = (pole + out * le.x + Vector3.DOWN * le.y).normalized()
	_two_bone(arm, fore, hand, wrist_target, pole)
	# Straighten the wrist: real riders keep the hand roughly in line with the forearm. Blend the
	# hand direction towards the forearm's line (while still reaching over the grip) and re-solve.
	var fore_dir := (_g[hand].origin - _g[fore].origin).normalized()
	var hand_dir := finger_dir.lerp(fore_dir, 0.6).normalized()
	# ...but never more than ~20 deg off the grip's own hand angle: with the inside elbow dropped in
	# a lean the forearm comes up from below, and following it fully pitched the hand up so the
	# fingers stuck out over the bar and the grip ran through the palm.
	var dev := finger_dir.angle_to(hand_dir)
	var lim := deg_to_rad(20.0)
	if dev > lim:
		hand_dir = finger_dir.slerp(hand_dir, lim / dev).normalized()
	if hand_dir.dot(front_r) < 0.25:
		hand_dir = (hand_dir + front_r * (0.25 - hand_dir.dot(front_r))).normalized()
	wrist_target = knuckles - hand_dir * hand_len
	_two_bone(arm, fore, hand, wrist_target, pole)
	# Keep the elbow and forearm out of the tank, continuously: find (by bisection) how far the
	# elbow must swing out to clear the bodywork, ease a per-arm spring towards that amount, and
	# solve once with the eased value. (A fixed set of retries flipped between solutions from
	# frame to frame: the elbow snapped by 5-7 cm.)
	var need := 0.0
	if not _grid.is_empty():
		var c0 := _arm_clearance(arm, fore, hand)
		if c0 < 0.0:
			_two_bone(arm, fore, hand, wrist_target, _elbow_pole(pole, out, 1.6))
			if _arm_clearance(arm, fore, hand) >= 0.004:
				var lo := 0.0
				var hi := 1.6
				for it in 7:
					var mid_v := (lo + hi) * 0.5
					_two_bone(arm, fore, hand, wrist_target, _elbow_pole(pole, out, mid_v))
					if _arm_clearance(arm, fore, hand) < 0.004:
						lo = mid_v
					else:
						hi = mid_v
				need = hi
			else:
				# No swing clears it (outside arm stretched across the tank in a deep lean): don't
				# fling the elbow to the limit for nothing, take whichever amount clips least.
				var bc := c0
				for v_try: float in [0.4, 0.8, 1.2, 1.6]:
					_two_bone(arm, fore, hand, wrist_target, _elbow_pole(pole, out, v_try))
					var c := _arm_clearance(arm, fore, hand)
					if c > bc + 0.004:
						bc = c
						need = v_try
	var eo: Vector2 = _elbow_out.get(side, Vector2.ZERO)
	# Quick to push out (stay clear), slower to come back in (no flutter).
	var w_e := 9.0 if need > eo.x else 5.0
	eo = _spring(eo.x, eo.y, need, w_e, 1.0, _frame_dt)
	_elbow_out[side] = eo
	_two_bone(arm, fore, hand, wrist_target, _elbow_pole(pole, out, maxf(eo.x, 0.0)))
	_smooth_elbow(side, arm, fore, hand, wrist_target)
	# Snap the wrist onto the target only by the solver's tiny residual: moving the hand any further
	# would pull it off the end of the forearm and stretch the skin between them.
	var resid := wrist_target - _g[hand].origin
	_move(hand, resid.limit_length(0.01))
	var cur_f := _knuckle(sd) - _g[hand].origin
	var cur_s := _hand_across(sd)
	_orient(hand, cur_f, cur_s, hand_dir, knuckle_line)
	# Forearm roll: a real forearm pronates with the hand, so pass most of the hand's twist (relative
	# to its rest pose) into the forearm. Without this the skin twists like a wrung towel at the wrist.
	var fa := (_g[hand].origin - _g[fore].origin).normalized()
	var side_local := _g[hand].basis.orthonormalized().inverse() * knuckle_line
	var predicted := (_g[fore].basis.orthonormalized() * _rest_local[hand].basis.orthonormalized()) * side_local
	var p1 := (predicted - fa * predicted.dot(fa)).normalized()
	var p2 := (knuckle_line - fa * knuckle_line.dot(fa)).normalized()
	var twist := atan2(p1.cross(p2).dot(fa), p1.dot(p2))
	last_twist[side] = twist
	# Spread the pronation along the arm instead of piling it on one joint: the forearm takes about
	# half (rolled about its own axis), the wrist keeps the rest, and the upper-arm bone alone (its
	# children stay put) rolls a quarter so the elbow skin isn't wrung either.
	_rot(fore, fa, twist * 0.55, _g[fore].origin)
	_rot(hand, fa, -twist * 0.55, _g[hand].origin)
	var ua := (_g[fore].origin - _g[arm].origin).normalized()
	if Game.has_flag("elbowlog"):
		var ax_l := (_g[hand].origin - _g[arm].origin).normalized()
		var ev: Vector3 = _g[fore].origin - _g[arm].origin
		ev = (ev - ax_l * ev.dot(ax_l)).normalized()
		var ref := (Vector3.DOWN - ax_l * Vector3.DOWN.dot(ax_l)).normalized()
		var ang := rad_to_deg(atan2(ref.cross(ev).dot(ax_l), ref.dot(ev)))
		var prev: float = _elog.get(side, ang)
		_elog[side] = ang
		var sh: Vector3 = _g[arm].origin
		var psh: Vector3 = _elog.get(side * 10.0, sh)
		_elog[side * 10.0] = sh
		if absf(angle_difference(deg_to_rad(ang), deg_to_rad(prev))) > deg_to_rad(float(Game.flag("elbowlog", "6"))):
			print("[elbow] side=%d swing=%.1f deg (%.0f -> %.0f) shoulder_move=%.3f hang=%.2f upper=%.2f wout=%.2f need=%.2f eo=%.2f fb=%d" % [int(side), rad_to_deg(angle_difference(deg_to_rad(prev), deg_to_rad(ang))), prev, ang, (sh - psh).length(), _hang, _upper, w_out, need, eo.x, _elog_fb])


	# --- fingers: each joint is aimed so the next one lands on a circle hugging the grip ---
	var wrap_r := GRIP_RADIUS + 0.0095
	var on_lever := 0.0
	var pull := 0.0
	if side > 0:
		on_lever = _brk_cover
		pull = _brk_pull
	elif clutch > 0.0:
		on_lever = clutch
		pull = clutch
	# Lever contact point, swung back exactly like the bike's pivoting lever mesh.
	var lv_b := Vector3(LEVER_IN.x * side, LEVER_IN.y, LEVER_IN.z).lerp(Vector3(LEVER_OUT.x * side, LEVER_OUT.y, LEVER_OUT.z), 0.42)
	var piv := BikeVisual.lever_pivot(def, side)
	lv_b = piv + BikeVisual.lever_basis(def, side, pull) * (lv_b - piv)
	var lever_c := _sk(bars_xf * lv_b)
	if side > 0:
		lever_pull = pull
	else:
		clutch_pull = pull
	var fingers: Array = sd["fingers"]
	for fi in fingers.size():
		var chain: Array = fingers[fi]
		# Four-finger rigs: index + middle go to the lever. Mitten rigs: the whole mitten does.
		var lever_finger: bool = fingers.size() == 1 or fi <= 1
		# Fingers move smoothly from the grip to the lever: the circle they curl around slides
		# from the grip to the lever (no one-frame jump between two different wraps).
		var e := smoothstep(0.0, 1.0, on_lever) if lever_finger else 0.0
		var wc := center.lerp(lever_c, e)
		var wrr := lerpf(wrap_r + (0.002 if fi == 3 else 0.0), 0.016, e)
		_wrap_chain(chain, wc, wrr, axis, front_r, top_r)
	# Thumb wraps under the inner side of the grip, coming from behind.
	var inner := -axis
	var tb: Array = sd["thumb"]
	var tpts := [center + inner * 0.03 - front_r * 0.03 + top_r * 0.0,
			center + inner * 0.02 - front_r * 0.012 - top_r * 0.026,
			center + inner * 0.008 + front_r * 0.008 - top_r * 0.028]
	var nseg := _chain_len(tb) - 1
	for j in nseg:
		_aim_pt(tb[j], _chain_pt(tb, j + 1), tpts[3 - nseg + j])

## Wrap a finger chain around a circle (center, radius) in the plane perpendicular to `axis`,
## travelling from the top-front, forward, down and under (the way a hand closes on a bar).
func _wrap_chain(bones: Array, c: Vector3, r: float, axis: Vector3, e1: Vector3, e2: Vector3) -> void:
	var hand_sign := signf(e1.cross(e2).dot(axis))
	for j in _chain_len(bones) - 1:
		var p: Vector3 = _chain_pt(bones, j)
		var q: Vector3 = _chain_pt(bones, j + 1)
		var seg := q - p
		var seg2 := Vector2(seg.dot(e1), seg.dot(e2))
		var l := seg2.length()
		if l < 1e-4:
			continue
		var p2 := Vector2((p - c).dot(e1), (p - c).dot(e2))
		var target2: Vector2
		var d := maxf(p2.length(), 1e-5)
		var toward := -p2 / d
		if d >= r + l:
			target2 = p2 + toward * l                    # too far: reach straight in
		elif l >= r + d:
			target2 = p2 + toward * l                    # segment longer than the ring: through the centre
		elif r >= l + d:
			target2 = p2 - toward * l                    # deep inside a big ring: straight out
		else:
			# Circle-circle intersection. Pick the solution that advances clockwise, but keep the
			# one chosen last frame when both are close (no flipping between sides).
			var a := (d * d + l * l - r * r) / (2.0 * d)
			var h := sqrt(maxf(l * l - a * a, 0.0))
			var mid := p2 + toward * a
			var perp := Vector2(-toward.y, toward.x)
			var c1 := mid + perp * h
			var c2 := mid - perp * h
			var ap := atan2(p2.y, p2.x)
			var d1 := fposmod(ap - atan2(c1.y, c1.x), TAU)
			var d2 := fposmod(ap - atan2(c2.y, c2.x), TAU)
			target2 = c1 if d1 < d2 else c2
			var key: int = bones[j]
			if _wrap_prev.has(key):
				var prev_t: Vector2 = _wrap_prev[key]
				var alt := c2 if target2 == c1 else c1
				if alt.distance_to(prev_t) + 0.002 < target2.distance_to(prev_t):
					target2 = alt
			_wrap_prev[key] = target2
		var cur_ang := atan2(seg2.y, seg2.x)
		var want_ang := atan2(target2.y - p2.y, target2.x - p2.x)
		var delta := wrapf(want_ang - cur_ang, -PI, PI)
		_rot(bones[j], axis, delta * hand_sign, p)

func _pose_leg(side: float) -> void:
	var sd: Dictionary = _side[side]
	var up_leg: int = sd["upleg"]
	var leg: int = sd["leg"]
	var foot: int = sd["foot"]
	var peg := _sk(Vector3(PEG.x * side, PEG.y, PEG.z))
	var inside := 1.0 if signf(_hang) == side else 0.0
	# Ball of the foot on the peg, foot pointing forward (slightly down and out), heel up and
	# clear of the heel guard. The ankle is placed back from the ball by the real foot length.
	var out := Vector3(-side, 0, 0)
	var want_f := (Vector3(0, 0, 1) * 0.95 + Vector3.DOWN * 0.27 + out * 0.1).normalized()
	var toe_len := (_toe_pt(sd) - _g[foot].origin).length()
	# Rigs with a toe bone: that joint is the ball of the foot. Otherwise the ball is ~72% of the
	# way from the ankle to the toe tip.
	var ball_len := toe_len if sd["toe"] >= 0 else toe_len * 0.72
	# Upshift: the left toe flicks up under the gear lever.
	if side < 0.0 and clutch > 0.0:
		want_f = (want_f + Vector3.UP * 0.35 * clutch).normalized()
	var ball := peg + out * 0.02 + Vector3.UP * 0.035
	var ankle := ball - want_f * ball_len + Vector3.UP * 0.02
	# Inside knee opens out towards the asphalt when hanging off.
	var hg := clampf(absf(_hang), 0.0, 1.0)
	var knee_out := -0.08 + float(_life_knee[side]) * (1.0 - hg) + inside * (hg * 0.62 + smoothstep(0.5, 1.0, hg) * 0.45) - (1.0 - inside) * hg * 0.05
	# Inside foot pivots out on the peg as the knee opens.
	if inside > 0.0:
		want_f = (want_f + out * 0.35 * hg).normalized()
		ankle += out * 0.03 * hg
	ankle += _life_foot[side]
	if (_life_foot[side] as Vector3).y > 0.0:
		want_f = (want_f + Vector3.UP * 4.0 * (_life_foot[side] as Vector3).y).normalized()
	var pole := (Vector3(0, 0, 1) * 0.95 + out * knee_out + Vector3.UP * 0.25 - Vector3.UP * inside * absf(_hang) * 0.4).normalized()
	# Braking into a bend: inside foot off the peg, leg swung out and forward, toe pointing down.
	var dangle := maxf(_leg_out * side, 0.0)
	if dangle > 0.0:
		var e := dangle * dangle * (3.0 - 2.0 * dangle)
		var free_f := (Vector3(0, 0, 1) * 0.6 + Vector3.DOWN * 0.55 + out * 0.45).normalized()
		want_f = want_f.lerp(free_f, e).normalized()
		var ankle_free := peg + out * 0.4 + Vector3(0, 0, 1) * 0.17 - Vector3.UP * 0.03
		ankle = ankle.lerp(ankle_free, e)
		pole = pole.lerp((out * 1.0 + Vector3(0, 0, 1) * 0.6 + Vector3.UP * 0.3).normalized(), e).normalized()
	# Standstill: the left foot comes off the peg onto the road, slightly forward.
	if side < 0.0 and _foot > 0.001:
		var e := _foot * _foot * (3.0 - 2.0 * _foot)
		var ground_ankle := _sk(Vector3(-0.36, 0.09, PEG.z - 0.28))
		ankle = ankle.lerp(ground_ankle, e)
		want_f = want_f.lerp((Vector3(0, 0, 1) * 0.9 + Vector3.DOWN * 0.15 + out * 0.2).normalized(), e).normalized()
		pole = pole.lerp((Vector3(0, 0, 1) + out * 0.5).normalized(), e).normalized()
	_two_bone(up_leg, leg, foot, ankle, pole)
	# Knee and thigh stay outside the tank / fairing sides (same continuous scheme as the elbows).
	var need_k := 0.0
	if not _grid.is_empty() and _leg_clearance(up_leg, leg) < 0.0:
		var lo_k := 0.0
		var hi_k := 3.0
		for it in 7:
			var mk := (lo_k + hi_k) * 0.5
			_two_bone(up_leg, leg, foot, ankle, (pole + out * 0.4 * mk).normalized())
			if _leg_clearance(up_leg, leg) < 0.004:
				lo_k = mk
			else:
				hi_k = mk
		need_k = hi_k
	var ko: Vector2 = _knee_out.get(side, Vector2.ZERO)
	var w_k := 18.0 if need_k > ko.x else 6.0
	var spk := _spring(ko.x, ko.y, need_k, w_k, 1.0, _frame_dt)
	_knee_out[side] = spk
	_two_bone(up_leg, leg, foot, ankle, (pole + out * 0.4 * maxf(spk.x, 0.0)).normalized())
	_knee_hinge(up_leg, leg, foot)
	_move(foot, ankle - _g[foot].origin)
	var cur_f := _toe_pt(sd) - _g[foot].origin
	_orient(foot, cur_f, Vector3(-1, 0, 0), want_f, Vector3(-1, 0, 0))
	# Toes flat-ish on the peg rather than pointing down.
	if sd["toe"] >= 0 and sd["toe_end"] >= 0:
		_aim(sd["toe"], sd["toe_end"], _g[sd["toe"]].origin + (Vector3(0, 0, 1) + out * 0.1).normalized() * 0.1)

## Knee as a hinge: roll the thigh and the shin about their own axes so the kneecap faces straight
## out of the bend (towards where the knee points). The two-bone solver only aims bones, which
## leaves their roll arbitrary: the shin could twist against the thigh, pinching the knee into a
## point and turning the calf sideways. Only the bones themselves roll (positions don't change).
func _knee_hinge(up_leg: int, leg: int, foot: int) -> void:
	if not _knee_front_local.has(up_leg):
		return
	var hip := _g[up_leg].origin
	var knee := _g[leg].origin
	var ank := _g[foot].origin
	var line := (ank - hip).normalized()
	var k_out := (knee - hip) - line * (knee - hip).dot(line)
	if k_out.length() < 0.01:
		return                    # nearly straight: no defined bend plane
	k_out = k_out.normalized()
	for pair in [[up_leg, knee - hip], [leg, ank - knee]]:
		var b: int = pair[0]
		var ax: Vector3 = (pair[1] as Vector3).normalized()
		var want := (k_out - ax * k_out.dot(ax)).normalized()
		var cur: Vector3 = _g[b].basis * (_knee_front_local[b] as Vector3)
		cur = cur - ax * cur.dot(ax)
		if cur.length() < 1e-4:
			continue
		cur = cur.normalized()
		var ang := atan2(cur.cross(want).dot(ax), cur.dot(want))
		_g[b].basis = Basis(ax, ang) * _g[b].basis

var last_twist := {1.0: 0.0, -1.0: 0.0}   # tools: hand-vs-forearm twist (rad) per side
var _elog := {}
var _elog_fb := 0
var _elbow_s := {}             # side -> elbow position actually shown last frame (skeleton space)
var _elbow_out := {}           # side -> (value, velocity): eased extra elbow swing for tank clearance
var _knee_out := {}
var _frame_dt := 1.0 / 60.0
var _torso_lift := Vector2.ZERO

## The elbow follows its solved position smoothly: a short time constant and a speed cap, so a
## quick change of body position (flicking into a lean, the clearance push) swings it over a few
## frames instead of snapping it 4-5 cm in one. The hand stays on the grip: only the elbow's place
## on its circle around the shoulder-wrist line is eased. If easing would put the arm into the
## bodywork, it moves straight to the clear pose.
func _smooth_elbow(side: float, arm: int, fore: int, hand: int, wrist_target: Vector3) -> void:
	var e_now: Vector3 = _g[fore].origin
	if not _elbow_s.has(side) or _frame_dt <= 0.0 or frozen:
		_elbow_s[side] = e_now
		return
	var es: Vector3 = _elbow_s[side]
	var step := (e_now - es) * (1.0 - exp(-ELBOW_FOLLOW * _frame_dt))
	step = step.limit_length(ELBOW_MAX_SPEED * _frame_dt)
	var goal := es + step
	if (goal - e_now).length() > 0.0005:
		var clear_before := _arm_clearance(arm, fore, hand) if not _grid.is_empty() else 1.0
		var s0: Vector3 = _g[arm].origin
		var pole_e := goal - s0
		var keep := _g.duplicate()
		_two_bone(arm, fore, hand, wrist_target, pole_e)
		# Only when the direct solve really is clear: in a deep hang-off the outside arm cannot fully
		# clear the tank either way, and switching between the two then made the elbow jitter.
		if clear_before >= 0.0 and _arm_clearance(arm, fore, hand) < -0.003:
			_g = keep           # easing would clip into the tank: keep the clear solve
			_elog_fb += 1
	_elbow_s[side] = _g[fore].origin

const ELBOW_FOLLOW := 12.0       # 1/s: ~80 ms to catch up
const ELBOW_MAX_SPEED := 0.55    # m/s

static func _elbow_pole(pole: Vector3, out: Vector3, amount: float) -> Vector3:
	return (pole + out * 0.45 * amount + Vector3.UP * 0.12 * amount).normalized()

## Per-bike riding posture value (BikeDefs "posture").
func _post(key: String) -> float:
	return float((def.get("posture", {}) as Dictionary).get(key, 0.0))

# ------------------------------------------------------------------ bodywork clearance
# Baked per bike by scripts/tools/bike_surface.gd: the top surface (max y per x,z) and the side
# profile (max |x| per y,z) of the bodywork, in bike space, on a 2 cm grid.
var _top := PackedFloat32Array()
var _side_prof := PackedFloat32Array()
var _grid: Array = []
var _probe_grid: Array = []     # surface kept for measuring even with --noclear
var _probe_top := PackedFloat32Array()
var _probe_side := PackedFloat32Array()

func _load_surface() -> void:
	if Game.has_flag("noclear"):
		return
	var path := "res://assets/bikes/surface_%s.res" % String(def.get("id", "r1"))
	if not ResourceLoader.exists(path):
		return
	var r: Resource = load(path)
	_top = r.get_meta("top")
	_side_prof = r.get_meta("side")
	_grid = r.get_meta("grid")
	_dil.clear()
	# Build the window sizes the pose solver uses now, at load, instead of on the first frame.
	for rad: float in [0.05, 0.055, 0.06, 0.1]:
		var rc := int(ceil(rad / float(_grid[3])))
		if not _dil.has(rc):
			_dilate(rc)
	if Game.has_flag("clearcheck"):
		var rng := RandomNumberGenerator.new()
		var bad := 0
		for i in 20000:
			var x := rng.randf_range(-0.7, 0.7)
			var z := rng.randf_range(-1.3, 1.3)
			var rad: float = [0.06, 0.1, 0.03][i % 3]
			if not is_equal_approx(_top_at(x, z, rad), _top_at_scan(x, z, rad)):
				bad += 1
		print("[clearcheck] mismatches=%d / 20000" % bad)

## Highest bodywork point within `rad` of (x, z), bike space (-1 if none).
## Uses a pre-dilated copy of the height map per window size (square max filter over an extended
## grid), so a query is one lookup instead of scanning (2r+1)^2 cells. Identical results.
var _dil := {}          # r (cells) -> PackedFloat32Array of (nx+2r) * (nz+2r)

func _top_at(x: float, z: float, rad: float = 0.06) -> float:
	if _grid.is_empty():
		return -1.0
	var x0: float = _grid[0]
	var z0: float = _grid[1]
	var st: float = _grid[3]
	var nx: int = _grid[4]
	var nz: int = _grid[5]
	var r := int(ceil(rad / st))
	var cx := int(floor((x - x0) / st)) + r
	var cz := int(floor((z - z0) / st)) + r
	var ex := nx + 2 * r
	if cx < 0 or cz < 0 or cx >= ex or cz >= nz + 2 * r:
		return -1.0
	var d: PackedFloat32Array = _dil.get(r, PackedFloat32Array())
	if d.is_empty():
		d = _dilate(r)
	return d[cz * ex + cx]

func _dilate(r: int) -> PackedFloat32Array:
	var nx: int = _grid[4]
	var nz: int = _grid[5]
	var ex := nx + 2 * r
	var ez := nz + 2 * r
	# Pass 1: max along x for every source row, into extended-x rows.
	var rows := PackedFloat32Array()
	rows.resize(ex * nz)
	for iz in nz:
		for jx in ex:
			var c := jx - r
			var m := -1.0
			for ix in range(maxi(c - r, 0), mini(c + r, nx - 1) + 1):
				m = maxf(m, _top[iz * nx + ix])
			rows[iz * ex + jx] = m
	# Pass 2: max along z.
	var out := PackedFloat32Array()
	out.resize(ex * ez)
	for jz in ez:
		var c := jz - r
		for jx in ex:
			var m := -1.0
			for iz in range(maxi(c - r, 0), mini(c + r, nz - 1) + 1):
				m = maxf(m, rows[iz * ex + jx])
			out[jz * ex + jx] = m
	_dil[r] = out
	return out

## Reference version (scan), kept for the equivalence check (--clearcheck).
func _top_at_scan(x: float, z: float, rad: float = 0.06) -> float:
	if _grid.is_empty():
		return -1.0
	var x0: float = _grid[0]
	var z0: float = _grid[1]
	var st: float = _grid[3]
	var nx: int = _grid[4]
	var nz: int = _grid[5]
	var r := int(ceil(rad / st))
	var cx := int(floor((x - x0) / st))
	var cz := int(floor((z - z0) / st))
	var best := -1.0
	for dz in range(-r, r + 1):
		var iz := cz + dz
		if iz < 0 or iz >= nz:
			continue
		for dx in range(-r, r + 1):
			var ix := cx + dx
			if ix < 0 or ix >= nx:
				continue
			best = maxf(best, _top[iz * nx + ix])
	return best

## Half-width of the bodywork at height y and position z (bike space).
func _side_at(y: float, z: float) -> float:
	if _grid.is_empty():
		return 0.0
	var z0: float = _grid[1]
	var y0: float = _grid[2]
	var st: float = _grid[3]
	var nz: int = _grid[5]
	var ny: int = _grid[6]
	var iz := int(floor((z - z0) / st))
	var iy := int(floor((y - y0) / st))
	var best := 0.0
	for dz in [-1, 0, 1]:
		for dy in [-1, 0, 1]:
			var a: int = iz + dz
			var b: int = iy + dy
			if a >= 0 and a < nz and b >= 0 and b < ny:
				best = maxf(best, _side_prof[a * ny + b])
	return best

## Gap (m) between a body point (skeleton space) with the given thickness and the top surface;
## negative = inside the bodywork.
func _gap(p_sk: Vector3, thick: float, rad: float = 0.06) -> float:
	var b := _sk(p_sk)
	var t := _top_at(b.x, b.z, rad)
	if t < 0.0:
		return 1.0
	return b.y - thick - t

## Torso: belly, chest and neck must stay a body-thickness above the tank/seat/fairing. Lift the
## upper body (less forward pitch about the lowest spine joint) by just enough.
func _keep_torso_clear(spine: Array) -> void:
	if _grid.is_empty():
		return
	# Total lift needed this frame (found on a scratch copy of the pose), then eased with a spring
	# and applied once: the bodywork map is a 2 cm grid, so the raw answer moves in small steps.
	var saved: Array[Transform3D] = _g.duplicate()
	var thick := [0.0, 0.13, 0.12]
	var total := 0.0
	for it in 5:
		var worst := 0.0
		for i in range(1, 3):
			worst = minf(worst, _gap(_g[spine[i]].origin, thick[i], 0.1))
		worst = minf(worst, _gap(_g[_bi(prof["neck"])].origin, 0.1, 0.1))
		if worst >= -0.002:
			break
		var piv := _g[spine[0]].origin
		var dist := maxf((_g[_bi(prof["neck"])].origin - piv).length(), 0.2)
		var a := asin(clampf(-worst / dist, 0.0, 0.5)) * 1.1
		total += a
		_rot(spine[0], Vector3.RIGHT, -a, piv)
	_g = saved
	var w := 16.0 if total > _torso_lift.x else 6.0
	_torso_lift = _spring(_torso_lift.x, _torso_lift.y, total, w, 1.0, _frame_dt)
	if _torso_lift.x > 1e-5:
		_rot(spine[0], Vector3.RIGHT, -_torso_lift.x, _g[spine[0]].origin)

## Arm clearance: worst gap of elbow, upper-arm middle and the rear half of the forearm.
func _arm_clearance(arm: int, fore: int, hand: int) -> float:
	if _grid.is_empty():
		return 1.0
	var sh := _g[arm].origin
	var el := _g[fore].origin
	var wr := _g[hand].origin
	var g := _gap(el, 0.055)
	g = minf(g, _gap(sh.lerp(el, 0.6), 0.06))
	g = minf(g, _gap(el.lerp(wr, 0.35), 0.05))
	return g

## Leg clearance against the side profile: knee and lower thigh outside the bodywork.
func _leg_clearance(up_leg: int, leg: int) -> float:
	if _grid.is_empty():
		return 1.0
	var worst := 1.0
	for t in [0.65, 1.0]:
		var p := _sk(_g[up_leg].origin.lerp(_g[leg].origin, t))
		var half := _side_at(p.y, p.z)
		if half > 0.0:
			worst = minf(worst, absf(p.x) - (half + 0.065))
	return worst

## Knee slider point (outside-front of the knee) in the bike's leaning frame, for knee-down sparks.
func knee_point(side: float) -> Vector3:
	var sd: Dictionary = _side[side]
	var k := _g[sd["leg"]].origin + Vector3(-side * 0.06, -0.02, 0.07)
	return Vector3(-k.x, k.y, -k.z)

## Head position (bike leaning frame) for the helmet camera.
func head_position() -> Vector3:
	var h := _g[_bi(prof["head"])].origin
	return Vector3(-h.x, h.y, -h.z)

## Head movement relative to the neutral seated pose (tuck down, hang-off sideways, braking).
func head_delta() -> Vector3:
	return head_position() - _head_rest

## How far the head is turned towards the corner (radians, + = right) for the helmet camera.
func head_yaw() -> float:
	return deg_to_rad(_look * 18.0 + _glance * 30.0)

## Thrown off in a crash: arms and legs flail while airborne and go limp, sprawled, once the rider
## is sliding on the ground. `t` = seconds since the crash, `ground` = 0 airborne .. 1 on the ground.
func update_crash_pose(t: float, ground: float) -> void:
	if skel == null:
		return
	_fk_all()
	var hips := _bi(prof["hips"])
	var spine: Array = (prof["spine"] as Array).map(func(b): return _b[b])
	var air := 1.0 - ground
	var fl := exp(-t * 0.9) * air          # flailing dies down
	# Torso curls in the air, flattens out on the ground.
	for i in 3:
		var bi: int = spine[i]
		_rot(bi, Vector3.RIGHT, deg_to_rad(10.0 * air + 6.0 * sin(t * 7.0 + i) * fl), _g[bi].origin)
	_rot(_bi(prof["head"]), Vector3.RIGHT, deg_to_rad(-15.0 * ground + 20.0 * sin(t * 5.0) * fl), _g[_bi(prof["head"])].origin)
	for side: float in [1.0, -1.0]:
		var sd: Dictionary = _side[side]
		var ph := 0.0 if side > 0 else 1.7
		# Arms (rest pose = T-pose, straight out): flail up/down and fore/aft; on the ground, limp
		# and spread above the head.
		var up_ang := deg_to_rad(lerpf(20.0, 55.0, ground) + 45.0 * sin(t * 9.0 + ph) * fl)
		var fwd_ang := deg_to_rad(lerpf(30.0, -10.0, ground) + 35.0 * sin(t * 6.5 + ph * 1.3) * fl)
		var arm: int = sd["arm"]
		# Rider's right arm points -X: raising it is a negative turn about +Z (and vice versa).
		_rot(arm, Vector3(0, 0, 1), up_ang * -side, _g[arm].origin)
		_rot(arm, Vector3.UP, fwd_ang * side, _g[arm].origin)
		_rot(sd["fore"], Vector3.UP, deg_to_rad(25.0 + 30.0 * absf(sin(t * 8.0 + ph)) * fl) * side, _g[sd["fore"]].origin)
		# Legs: kick and spread in the air, splayed and slightly bent on the ground.
		var leg: int = sd["upleg"]
		var flex := deg_to_rad(lerpf(35.0, 10.0, ground) + 40.0 * sin(t * 7.5 + ph) * fl)
		_rot(leg, Vector3.RIGHT, -flex, _g[leg].origin)
		_rot(leg, Vector3(0, 0, 1), deg_to_rad(lerpf(15.0, 22.0, ground)) * -side, _g[leg].origin)
		_rot(sd["leg"], Vector3.RIGHT, deg_to_rad(lerpf(55.0, 20.0, ground) + 30.0 * absf(sin(t * 6.0 + ph)) * fl), _g[sd["leg"]].origin)
	_apply()

## Convert working globals back to local bone poses. Finger and thumb joints are eased over a few
## frames so a change of grip (grip <-> brake/clutch lever) never pops from one frame to the next.
var _finger_bones := {}
var _wrap_prev := {}            # finger bone -> last wrap target (keeps the solver on one side)
var _finger_q := {}

func _apply(dt: float = 1.0) -> void:
	if _finger_bones.is_empty():
		for side: float in [1.0, -1.0]:
			var sd: Dictionary = _side[side]
			for chain: Array in sd["fingers"]:
				for b in chain:
					_finger_bones[b] = true
			for b in sd["thumb"]:
				_finger_bones[b] = true
	var k := 1.0 - exp(-16.0 * dt) if dt < 0.5 else 1.0
	for i in _g.size():
		var p := skel.get_bone_parent(i)
		var local: Transform3D = _g[i] if p < 0 else _g[p].affine_inverse() * _g[i]
		var q := local.basis.get_rotation_quaternion()
		if _finger_bones.has(i):
			if _finger_q.has(i):
				q = (_finger_q[i] as Quaternion).slerp(q, k)
			_finger_q[i] = q
		skel.set_bone_pose_position(i, local.origin)
		skel.set_bone_pose_rotation(i, q)
