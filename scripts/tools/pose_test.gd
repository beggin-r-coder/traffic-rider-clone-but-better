extends Node3D
## Dev tool (--posetest=DIR): renders the rider on the bike from several cameras in several input
## states so posture, grip, throttle roll and brake-finger poses can be reviewed as images.

var bike: BikeVisual
var rider: RiderModel
var cam: Camera3D
var _prev_hb := Basis()
var _prev_el := Vector3.ZERO
var _prev_kn := Vector3.ZERO

func _ready() -> void:
	if get_tree().current_scene == self:
		run(String(Game.flag("posetest", "/tmp/posetest")))

func run(dir: String) -> void:
	print("[posetest] run ", dir)
	DirAccess.make_dir_recursive_absolute(dir)
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.55, 0.6, 0.66)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.8, 0.82, 0.85)
	env.ambient_light_energy = 0.7
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-45, -40, 0)
	sun.light_energy = 1.4
	sun.shadow_enabled = true
	add_child(sun)
	var floor_mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(20, 20)
	floor_mi.mesh = pm
	var fm := StandardMaterial3D.new()
	fm.albedo_color = Color(0.45, 0.46, 0.48)
	floor_mi.material_override = fm
	add_child(floor_mi)
	bike = BikeVisual.new()
	add_child(bike)
	rider = RiderModel.new()
	bike.lean_node.add_child(rider)
	cam = Camera3D.new()
	add_child(cam)
	cam.current = true
	if Game.has_flag("posenum"):
		rider.speed = 30.0
		rider.brake = float(Game.flag("brakeval", "0"))
		for i in 30:
			rider.update_pose(1.0 / 30.0)
		var sd: Dictionary = rider._side[1.0]
		var bk := func(i: int) -> Vector3:
			var v: Vector3 = rider._g[i].origin
			return Vector3(-v.x, v.y, -v.z).snapped(Vector3.ONE * 0.001)
		for k in ["arm", "fore", "hand", "upleg", "leg", "foot"]:
			print("[posenum] ", k, " ", bk.call(sd[k]))
		var g := rider.GRIP_IN.lerp(rider.GRIP_OUT, 0.48)
		print("[posenum] grip centre ", g, " knuckle ", Vector3(-rider._knuckle(sd).x, rider._knuckle(sd).y, -rider._knuckle(sd).z))
		var toe: Vector3 = rider._toe_pt(sd)
		print("[posenum] fpcam ", rider.fp_camera_position())
		print("[posenum] peg ", rider.PEG, " toe ", Vector3(-toe.x, toe.y, -toe.z), " pitch_extra ", rad_to_deg(rider._pitch_extra))
		var gi: Vector3 = RiderModel._sk(rider.GRIP_IN)
		var go: Vector3 = RiderModel._sk(rider.GRIP_OUT)
		var ax := (go - gi).normalized()
		var c := gi.lerp(go, 0.48)
		var top := (Vector3.UP - ax * Vector3.UP.dot(ax)).normalized()
		for chain: Array in sd["fingers"] + [sd["thumb"]]:
			var line := ""
			for j in rider._chain_len(chain):
				var q: Vector3 = rider._chain_pt(chain, j) - c
				line += " %d:(a%+.3f u%+.3f r%.3f)" % [j, q.dot(ax), q.dot(top), (q - ax * q.dot(ax)).length()]
			print("[posenum] chain", line)
		get_tree().quit()
		return
	if Game.has_flag("rigdemo"):
		# Neutral vs bars turned 20 deg + fork compressed 6 cm + rear compressed 5 cm.
		var k := 0
		for state in [[0.0, 0.0, 0.0], [deg_to_rad(20.0), 0.06, 0.05]]:
			bike.set_steer(state[0])
			bike.set_front_compression(state[1])
			bike.set_rear_compression(state[2])
			rider.bars_xf = bike.steer_xform()
			rider.speed = 8.0
			for i in 40:
				rider.update_pose(1.0 / 30.0)
			rider.visible = not Game.has_flag("norider")
			var hub: Vector3 = bike.front_hub
			var rh: Vector3 = bike.rear_hub
			for v in [["top", Vector3(0.0, 2.0, -0.45), Vector3(0, 0.9, -0.45)], ["side", Vector3(2.6, 0.7, -0.1), Vector3(0, 0.55, -0.1)],
					["fork", hub + Vector3(1.3, 0.35, 0.0), hub + Vector3(0, 0.3, 0.05)], ["swing", rh + Vector3(1.3, 0.2, -0.3), rh + Vector3(0, 0.1, -0.3)]]:
				cam.fov = 34.0
				cam.global_transform = Transform3D(Basis(), v[1]).looking_at(v[2], Vector3.FORWARD if v[0] == "top" else Vector3.UP)
				await RenderingServer.frame_post_draw
				await RenderingServer.frame_post_draw
				get_viewport().get_texture().get_image().save_png("%s/rig_%d_%s.png" % [dir, k, v[0]])
			k += 1
		get_tree().quit()
		return
	if Game.has_flag("legtest"):
		# Heavy braking from 130 km/h into a left bend, lean building after 1.2 s; then a case where
		# the brake is released early (cancellation). Prints phase changes and the dangle weight.
		for case in ["full", "cancel"]:
			rider.leg_phase = RiderModel.Leg.INACTIVE
			rider._leg_cd = 0.0
			var last := ""
			for f in 240:
				var t := f / 60.0
				rider.speed = maxf(36.0 - t * 9.0, 5.0)
				rider.brake = 1.0 if (t < 1.4 and (case == "full" or t < 0.55)) else 0.0
				rider.accel = -9.0 if rider.brake > 0.5 else 0.0
				rider.turn_ahead = -0.8
				rider.lean = -clampf((t - 1.2) * 0.8, 0.0, 0.7)
				rider.update_pose(1.0 / 60.0)
				var ph: String = rider.leg_phase_name()
				if ph != last:
					print("[legtest] %s t=%.2f phase=%s weight=%.2f" % [case, t, ph, rider._leg_w])
					last = ph
		get_tree().quit()
		return
	if Game.has_flag("fxdemo"):
		# Tyre smoke + exhaust flames: the bike rolls forward at 6 m/s with the rear sliding while
		# the exhaust pops; frames from behind and from the side.
		var fx := RaceFx.new()
		add_child(fx)
		var spd := 6.0
		var shot := 0
		for f in 150:
			var t := f / 30.0
			var z := -spd * t
			bike.position = Vector3(0, 0, z)
			rider.speed = 10.0
			rider.update_pose(1.0 / 30.0)
			fx.update_tyre(Vector3(0, 0.02, z + bike.wheelbase * 0.5), Vector3(0, 0, -1), Vector3.UP, 0.0 if Game.has_flag("nosmoke") else 1.0)
			if f % 9 == 0:
				bike.flame(0.0, 0.6 + 0.4 * float(f % 18 == 0))
			bike.update_race_fx(1.0 / 30.0, 0.0, 10.0)
			await get_tree().physics_frame
			await RenderingServer.frame_post_draw
			if f in [60, 92, 120, 145] or (Game.has_flag("nosmoke") and f in [37, 64, 82, 109]):
				var views := [[Vector3(1.6, 1.3, 4.5), Vector3(0, 0.7, 1.0)], [Vector3(4.2, 1.0, 0.8), Vector3(0, 0.7, 1.4)]]
				if Game.has_flag("nosmoke"):
					views = [[bike.exhaust_tip + Vector3(1.1, 0.25, 0.9), bike.exhaust_tip + Vector3(0, 0, 0.25)], [bike.exhaust_tip + Vector3(0.4, 0.5, 1.6), bike.exhaust_tip + Vector3(0, 0, 0.2)]]
				var v: Array = views[shot % 2]
				cam.fov = 45.0
				cam.global_transform = Transform3D(Basis(), (v[0] as Vector3) + Vector3(0, 0, z)).looking_at((v[1] as Vector3) + Vector3(0, 0, z), Vector3.UP)
				await RenderingServer.frame_post_draw
				await RenderingServer.frame_post_draw
				get_viewport().get_texture().get_image().save_png("%s/fx_%d.png" % [dir, shot])
				shot += 1
		get_tree().quit()
		return
	if Game.has_flag("leadseq"):
		# Turn-in: the lean target steps to 0.6 rad at t=0.3 s, back to 0 at 2.2 s; the bike follows
		# with the game's roll dynamics. Logs when the rider's weight shift and the bike's lean reach
		# half way, and renders frames from behind (chase view) and the front.
		var lean := 0.0
		var rate := 0.0
		var cmd := 0.0
		var t_up := -1.0
		var t_bk := -1.0
		var shots := [0.0, 0.35, 0.5, 0.65, 0.8, 1.0, 1.5, 2.35, 2.6]
		var shot_i := 0
		for f in 200:
			var t := f / 60.0
			var goal := 0.6 if t >= 0.3 and t < 2.2 else 0.0
			cmd = lerpf(cmd, goal, 1.0 - exp(-3.7 / 60.0))
			var acc := clampf(3.6 * 3.6 * (cmd - lean) - 2.0 * 0.95 * 3.6 * rate, -5.0, 5.0)
			rate = clampf(rate + acc / 60.0, -0.95, 0.95)
			lean += rate / 60.0
			rider.speed = 40.0
			rider.throttle = 0.5
			rider.has_intent = true
			rider.lean_intent = goal
			rider.lean = lean
			rider.steer = clampf(goal / 0.6, -1.0, 1.0)
			bike.set_lean(lean)
			rider.update_pose(1.0 / 60.0)
			if t_up < 0.0 and rider._upper > 0.5:
				t_up = t - 0.3
			if t_bk < 0.0 and lean > 0.3:
				t_bk = t - 0.3
			if f % 6 == 0:
				print("[lead] t=%.2f goal=%.2f lean=%.2f upper=%.2f hang=%.2f seat=%.2f antic=%.2f" % [t, goal, lean, rider._upper, rider._hang, rider._seat, rider._antic])
			if shot_i < shots.size() and t >= shots[shot_i]:
				for vn in [["rear", Vector3(0, 1.45, 3.4), Vector3(0, 0.85, 0)], ["front", Vector3(0.0, 1.2, -3.0), Vector3(0, 0.95, 0)]]:
					cam.fov = 34.0
					cam.global_transform = Transform3D(Basis(), vn[1]).looking_at(vn[2], Vector3.UP)
					await RenderingServer.frame_post_draw
					await RenderingServer.frame_post_draw
					get_viewport().get_texture().get_image().save_png("%s/lead_%s_%d.png" % [dir, vn[0], shot_i])
				shot_i += 1
		print("[lead] rider half-way after %.2f s, bike half-way after %.2f s" % [t_up, t_bk])
		get_tree().quit()
		return
	if Game.has_flag("armseq"):
		# Accelerate 15 -> 80 m/s with throttle, then a lean left/right: report per-frame elbow /
		# wrist movement (both arms) to catch snapping.
		var worst := {1.0: 0.0, -1.0: 0.0}
		var prev := {}
		var jumps := 0
		var worst_shin := 0.0
		for f in 600:
			var t := f / 60.0
			rider.throttle = 1.0 if t < 6.0 else 0.4
			rider.brake = 0.0
			rider.speed = minf(15.0 + t * 12.0, 80.0)
			rider.accel = 6.0 if t < 6.0 else 0.0
			rider.lean = 0.0 if t < 6.0 else sin((t - 6.0) * 1.6) * 0.5
			rider.steer = 0.0 if t < 6.0 else cos((t - 6.0) * 1.6) * 0.6
			rider.force_dangle = smoothstep(3.0, 3.3, t) * (1.0 - smoothstep(4.5, 4.75, t))
			rider.update_pose(1.0 / 60.0)
			for side: float in [1.0, -1.0]:
				var tw: float = rad_to_deg(rider.last_twist[side])
				var key := "tw%d" % int(side)
				if not prev.has(key + "min"):
					prev[key + "min"] = tw
					prev[key + "max"] = tw
				prev[key + "min"] = minf(prev[key + "min"], tw)
				prev[key + "max"] = maxf(prev[key + "max"], tw)
				if prev.has(key) and absf(tw - prev[key]) > 8.0:
					print("[twist] t=%.2f side=%+d jump %.1f -> %.1f" % [t, side, prev[key], tw])
				prev[key] = tw
			for side: float in [1.0, -1.0]:
				var sdl: Dictionary = rider._side[side]
				var q: Quaternion = rider.skel.get_bone_global_pose(sdl["leg"]).basis.get_rotation_quaternion()
				if prev.has(side * 10.0):
					var da := rad_to_deg((prev[side * 10.0] as Quaternion).angle_to(q))
					if da > 5.0:
						print("[shin] t=%.2f side=%+d %.1f deg" % [t, side, da])
					worst_shin = maxf(worst_shin, da)
				prev[side * 10.0] = q
			for side: float in [1.0, -1.0]:
				var sd: Dictionary = rider._side[side]
				var el: Vector3 = rider.skel.get_bone_global_pose(sd["fore"]).origin
				if prev.has(side):
					var st: float = el.distance_to(prev[side])
					worst[side] = maxf(worst[side], st)
					if st > 0.012:
						jumps += 1
						if jumps < 40:
							print("[armseq] jump side=%+d t=%.2f step=%.3f m speed=%.0f tuck=%.2f eo=%s hang=%.2f upper=%.2f lift=%.3f sh=%s" % [side, t, st, rider.speed, rider._tuck, rider._elbow_out.get(side), rider._hang, rider._upper, rider._torso_lift.x, rider.skel.get_bone_global_pose(sd["arm"]).origin.snapped(Vector3.ONE*0.001)])
				prev[side] = el
		print("[armseq] twist R %.0f..%.0f deg, L %.0f..%.0f deg" % [prev["tw1min"], prev["tw1max"], prev["tw-1min"], prev["tw-1max"]])
		print("[armseq] max shin rotation per frame: %.2f deg" % worst_shin)
		print("[armseq] max elbow step per frame: right %.4f m, left %.4f m, frames with jumps: %d" % [worst[1.0], worst[-1.0], jumps])
		get_tree().quit()
		return
	if Game.has_flag("brakeseq"):
		# Brake press and release: report the per-frame movement of the right fingertip and wrist.
		rider.speed = 30.0
		for i in 60:
			rider.update_pose(1.0 / 60.0)
		var sd: Dictionary = rider._side[1.0]
		var chain: Array = sd["fingers"][0]
		var prev_tip := Vector3.ZERO
		var prev_wr := Vector3.ZERO
		var worst := 0.0
		var worst_wr := 0.0
		for f in 120:
			var t := f / 60.0
			rider.brake = clampf((t - 0.2) / 0.25, 0.0, 1.0) if t < 1.2 else clampf(1.0 - (t - 1.2) / 0.15, 0.0, 1.0)
			rider.update_pose(1.0 / 60.0)
			var last: int = chain[-1]
			var tip: Vector3 = rider.skel.get_bone_global_pose(last) * (rider._tip[last] as Vector3) if rider._tip.has(last) else rider.skel.get_bone_global_pose(last).origin
			var wr: Vector3 = rider._g[sd["hand"]].origin
			var hb: Basis = rider.skel.get_bone_global_pose(sd["hand"]).basis.orthonormalized()
			var el: Vector3 = rider.skel.get_bone_global_pose(sd["fore"]).origin
			if f > 0 and tip.distance_to(prev_tip) > 0.015:
				for fb in chain:
					print("[brakeseq]     bone %s local rot now %s" % [rider.skel.get_bone_name(fb), rider.skel.get_bone_pose_rotation(fb)])
				print("[brakeseq]   jump at t=%.2f: hand rotated %.1f deg, elbow moved %.3f m, knuckle moved %.3f" % [t, rad_to_deg(hb.get_rotation_quaternion().angle_to(_prev_hb.get_rotation_quaternion())), el.distance_to(_prev_el), rider._knuckle(sd).distance_to(_prev_kn)])
			_prev_hb = hb
			_prev_el = el
			_prev_kn = rider._knuckle(sd)
			if f > 0:
				worst = maxf(worst, tip.distance_to(prev_tip))
				worst_wr = maxf(worst_wr, wr.distance_to(prev_wr))
				if f % 6 == 0 or tip.distance_to(prev_tip) > 0.015:
					print("[brakeseq] t=%.2f brake=%.2f tip_step=%.4f wrist_step=%.4f" % [t, rider.brake, tip.distance_to(prev_tip), wr.distance_to(prev_wr)])
			prev_tip = tip
			prev_wr = wr
		print("[brakeseq] max fingertip step per frame %.4f m, max wrist step %.4f m" % [worst, worst_wr])
		get_tree().quit()
		return
	if Game.has_flag("clearance"):
		# Measure body/arm/leg penetration into the bodywork for several riding states.
		var r: Resource = load("res://assets/bikes/surface_%s.res" % bike.def["id"])
		rider._top = r.get_meta("top")
		rider._side_prof = r.get_meta("side")
		var keep_grid: Array = rider._grid
		rider._grid = r.get_meta("grid")
		var states := {"cruise": [0.3, 0.0, 0.0, 30.0, 0.0], "fast": [1.0, 0.0, 0.0, 60.0, 0.0], "tuck": [1.0, 0.0, 0.0, 75.0, 0.0],
			"lean_r": [0.6, 0.0, 0.6, 40.0, 0.6], "lean_l": [0.6, 0.0, -0.6, 40.0, -0.6], "knee": [0.5, 0.0, 0.9, 40.0, 1.0], "brake": [0.0, 1.0, 0.0, 30.0, 0.0]}
		for st in states:
			var sv: Array = states[st]
			rider.throttle = sv[0]
			rider.brake = sv[1]
			rider.lean = sv[2]
			rider.speed = sv[3]
			rider.turn_ahead = sv[4]
			rider._grid = keep_grid       # constraints as configured (--noclear disables)
			for i in 90:
				rider.update_pose(1.0 / 30.0)
			rider._grid = r.get_meta("grid")
			var spine: Array = (rider.prof["spine"] as Array).map(func(b): return rider._b[b])
			var torso := 1.0
			var th := [0.0, 0.13, 0.12]
			for i in range(1, 3):
				torso = minf(torso, rider._gap(rider._g[spine[i]].origin, th[i], 0.1))
			var arms := 1.0
			var legs := 1.0
			for side: float in [1.0, -1.0]:
				var sd: Dictionary = rider._side[side]
				arms = minf(arms, rider._arm_clearance(sd["arm"], sd["fore"], sd["hand"]))
				legs = minf(legs, rider._leg_clearance(sd["upleg"], sd["leg"]))
			print("[clear] %s %-7s torso=%+.3f arms=%+.3f legs=%+.3f lift=%.2f elbow_out=%.2f/%.2f" % [bike.def["id"], st, torso, arms, legs, rider._torso_lift.x, (rider._elbow_out.get(1.0, Vector2.ZERO) as Vector2).x, (rider._elbow_out.get(-1.0, Vector2.ZERO) as Vector2).x])
		get_tree().quit()
		return
	if Game.has_flag("crashpose"):
		# Thrown-rider poses: airborne flailing at a few moments, then limp on the ground.
		rider.get_parent().remove_child(rider)
		add_child(rider)
		bike.visible = false
		var k := 0
		for c in [[0.1, 0.0], [0.35, 0.0], [0.6, 0.0], [1.5, 1.0]]:
			rider.update_crash_pose(c[0], c[1])
			cam.fov = 40.0
			cam.global_transform = Transform3D(Basis(), Vector3(2.6, 1.6, 1.4)).looking_at(Vector3(0, 0.9, 0), Vector3.UP)
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
			get_viewport().get_texture().get_image().save_png("%s/crash_%d.png" % [dir, k])
			k += 1
		get_tree().quit()
		return
	if Game.has_flag("markers"):
		rider.visible = false
		var pts := [rider.GRIP_IN, rider.GRIP_OUT, rider.LEVER_IN, rider.LEVER_OUT, rider.PEG, rider.SEAT]
		var cols := [Color.RED, Color.GREEN, Color.YELLOW, Color.ORANGE, Color.CYAN, Color.MAGENTA]
		for i in pts.size():
			var sp := MeshInstance3D.new()
			var sm := SphereMesh.new()
			sm.radius = 0.008
			sm.height = 0.016
			sp.mesh = sm
			var mat := StandardMaterial3D.new()
			mat.albedo_color = cols[i]
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			mat.no_depth_test = true
			sp.material_override = mat
			sp.position = pts[i]
			bike.lean_node.add_child(sp)
		var gc: Vector3 = rider.GRIP_IN.lerp(rider.GRIP_OUT, 0.5)
		var mviews := {
			"m_top": [gc + Vector3(0, 0.7, -0.05), gc + Vector3(0, 0, -0.05), Vector3.FORWARD, 30.0],
			"m_side": [gc + Vector3(0.9, 0, -0.05), gc + Vector3(0, 0, -0.05), Vector3.UP, 20.0],
			"m_front": [gc + Vector3(0, 0.02, -0.95), gc + Vector3(0, 0, -0.05), Vector3.UP, 16.0],
			"m_feet": [rider.PEG + Vector3(1.0, 0.25, 0.0), rider.PEG, Vector3.UP, 30.0],
		}
		for vn in mviews:
			var v: Array = mviews[vn]
			cam.fov = v[3]
			cam.global_transform = Transform3D(Basis(), v[0]).looking_at(v[1], v[2])
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
			get_viewport().get_texture().get_image().save_png("%s/%s.png" % [dir, vn])
		get_tree().quit()
		return
	var states := {
		"cruise": [0.3, 0.0, 0.0, 30.0],
		"throttle": [1.0, 0.0, 0.0, 30.0],
		"brake": [0.0, 1.0, 0.0, 30.0],
		"lean": [0.6, 0.0, 0.6, 40.0],
		"tuck": [1.0, 0.0, 0.0, 75.0, 0.0],
		"street": [0.5, 0.0, 0.32, 30.0, 0.0],
		"stopped": [0.0, 0.0, -0.087, 0.0, 0.0],
		"kneedown": [0.5, 0.0, 0.9, 40.0, 1.0],
		"brakein": [0.0, 1.0, 0.05, 40.0, 0.8],
		"dangle": [0.0, 1.0, 0.08, 35.0, 0.8, 1.0],
	}
	var gc: Vector3 = rider.GRIP_IN.lerp(rider.GRIP_OUT, 0.5)
	var pg: Vector3 = rider.PEG
	var views := {
		"side": [Vector3(3.2, 1.1, -0.1), Vector3(0, 0.8, -0.1), 40.0],
		"sideclose": [Vector3(2.2, 1.15, 0.0), Vector3(0, 0.95, -0.05), 32.0],
		"rear34": [Vector3(1.6, 1.6, 2.2), Vector3(0, 1.0, 0.0), 36.0],
		"front": [Vector3(0.0, 1.2, -3.0), Vector3(0, 1.0, 0.0), 30.0],
		"feet_r": [pg + Vector3(0.75, 0.1, -0.02), pg + Vector3(0, 0.03, 0.02), 30.0],
		"feet_rear": [pg + Vector3(0.45, 0.3, 0.95), pg + Vector3(-0.02, 0.03, 0.02), 30.0],
		"dash": [Vector3(0.0, gc.y + 0.30, -0.30), Vector3(0.0, gc.y + 0.075, -0.6), 34.0],
		"front34": [Vector3(1.8, 1.5, -2.6), Vector3(0, 0.9, -0.2), 40.0],
		"hand_r": [gc + Vector3(0.46, 0.21, -0.35), gc, 30.0],
		"hand_top": [gc + Vector3(0, 0.51, 0.0), gc, 30.0],
		"hand_l": [gc * Vector3(-1, 1, 1) + Vector3(-0.46, 0.21, -0.35), gc * Vector3(-1, 1, 1), 30.0],
		"hand_under": [gc + Vector3(0.26, -0.16, -0.35), gc, 28.0],
		"left34": [Vector3(-2.0, 1.0, -1.2), Vector3(-0.2, 0.55, 0.1), 38.0],
		"legs": [Vector3(1.9, 0.7, 0.05), Vector3(0.0, 0.68, 0.05), 32.0],
		"wrist_l": [gc * Vector3(-1, 1, 1) + Vector3(-0.35, 0.25, 0.45), gc * Vector3(-1, 1, 1) + Vector3(0, -0.02, 0.1), 32.0],
		"wrist_r": [gc + Vector3(0.35, 0.25, 0.45), gc + Vector3(0, -0.02, 0.1), 32.0],
		"fpx_l": [gc * Vector3(-1, 1, 1) + Vector3(-0.45, 0.2, 0.1), gc * Vector3(-1, 1, 1) + Vector3(0, -0.05, 0.2), 40.0],
		"fpx_top": [gc * Vector3(-1, 1, 1) + Vector3(0, 0.55, 0.15), gc * Vector3(-1, 1, 1) + Vector3(0, 0, 0.15), 40.0],
		"chase_hi": [Vector3(0.6, 2.2, 3.2), Vector3(0, 0.8, 0.0), 34.0],
		"legs_top": [Vector3(0.0, 2.3, 0.15), Vector3(0.0, 0.7, 0.1), 34.0],
	}
	for st in states:
		var s: Array = states[st]
		rider.throttle = s[0]
		rider.brake = s[1]
		rider.speed = s[3]
		bike.set_lean(s[2])
		rider.lean = s[2]
		rider.turn_ahead = s[4] if s.size() > 4 else 0.0
		rider.accel = -9.0 if s[1] > 0.5 else 0.0
		rider.force_dangle = s[5] if s.size() > 5 else 0.0
		for i in 40:
			rider.update_pose(1.0 / 30.0)
		bike.set_levers(rider.lever_pull, rider.clutch_pull)
		print("[posetest] %s head_delta=%s yaw=%.1f" % [st, rider.head_delta().snapped(Vector3.ONE * 0.01), rad_to_deg(rider.head_yaw())])
		if bike.dash:
			if Game.has_flag("lamps"):
				bike.dash.indicator = 1
				bike.dash.tc_on = true
				bike.dash.lights_on = true
				bike.dash.lean_deg = 38.0
				bike.dash.coolant = 0.7
				bike.dash.start_ms = -100000
			bike.dash.set_values(s[3] * 3.6, 6000.0 + s[0] * 7200.0, 3)
		var only: Array = String(Game.flag("views", "")).split(",", false)
		var only_states: Array = String(Game.flag("states", "")).split(",", false)
		if not only_states.is_empty() and not st in only_states:
			continue
		for vn in views:
			if not only.is_empty() and not vn in only:
				continue
			if st != "cruise" and (vn.begins_with("feet") or vn == "dash"):
				continue
			var v: Array = views[vn]
			var lt := bike.lean_node.global_transform if (vn.begins_with("hand") or vn == "dash" or vn.begins_with("chase") or vn.begins_with("wrist") or vn.begins_with("fpx")) else Transform3D.IDENTITY
			cam.fov = v[2]
			var upv := Vector3.FORWARD if vn == "hand_top" else Vector3.UP
			cam.global_transform = Transform3D(Basis(), lt * v[0]).looking_at(lt * v[1], upv)
			rider.set_first_person(vn == "dash" or vn.begins_with("fpx"))
			if vn.begins_with("fpx"):
				rider.fp_cam_local = rider.fp_camera_position()
				for k in 10:
					rider.update_pose(1.0 / 30.0)
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
			get_viewport().get_texture().get_image().save_png("%s/%s_%s.png" % [dir, st, vn])
			if vn == "dash" and bike.dash:
				bike.dash.get_texture().get_image().save_png("%s/dash_texture.png" % dir)
		# first person
		if not only.is_empty() and not "fp" in only:
			continue
		rider.set_first_person(true)
		rider.fp_cam_local = rider.fp_camera_position()
		for i in 20:
			rider.update_pose(1.0 / 30.0)
		for variant in [[rider.fp_camera_position(), -11.0, "a"]]:
			var eye: Vector3 = bike.lean_node.global_transform * variant[0]
			cam.fov = 62.0
			var roll := Basis(Vector3.BACK, bike.lean_node.rotation.z * -0.58)
			cam.global_transform = Transform3D(bike.lean_node.global_transform.basis * roll * Basis(Vector3.RIGHT, deg_to_rad(variant[1])), eye)
			var pitch: float = variant[1]
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
			get_viewport().get_texture().get_image().save_png("%s/%s_fp_%s.png" % [dir, st, variant[2]])
	print("[posetest] done")
	get_tree().quit()
