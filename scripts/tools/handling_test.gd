extends Node
## Dev tool (--handlingtest): rides scripted manoeuvres on a straight road with the real Rider
## physics (and rider model, whose tuck changes the drag) and prints measured results.
## Checks for NaN / infinite values on every step.

var road: Road
var failures := 0

func _ready() -> void:
	road = Road.new()
	road.force_straight = true
	add_child(road)
	road.setup(1, false, false)
	_run.call_deferred()

func _new_rider(v0: float, handling: int) -> Rider:
	var r := Rider.new()
	add_child(r)
	r.road = road
	r.cfg = RidingConfig.get_config().duplicate()
	r.cfg.handling = handling
	r.v = v0
	r.s = 50.0
	r.d = 1.8
	r.assist = true
	return r

func _step(r: Rider, dt: float) -> void:
	r.simulate(dt)
	r.update_visuals(dt)
	for val in [r.v, r.accel, r.lean, r.fz_front, r.fz_rear, r.susp_front, r.susp_rear, r.rpm]:
		if is_nan(val) or is_inf(val):
			failures += 1
			push_error("NaN/inf in rider state")

func _run() -> void:
	var dt := 1.0 / 60.0
	print("[handling] preset: 0 Assisted, 1 Advanced, 2 Simulation")
	# 1. Standing start.
	var r := _new_rider(0.0, 0)
	var t := 0.0
	var t100 := -1.0
	var t200 := -1.0
	while t < 40.0:
		r.throttle = 1.0
		_step(r, dt)
		t += dt
		if t100 < 0.0 and r.kmh() >= 100.0:
			t100 = t
		if t200 < 0.0 and r.kmh() >= 200.0:
			t200 = t
	print("[handling] standing start: 0-100 %.2f s, 0-200 %.2f s, speed after 40 s %.0f km/h (tuck %.2f, CdA %.3f m2)" % [t100, t200, r.kmh(), r.model._tuck, r.cda_now])
	r.queue_free()
	# 2. Top speed: tucked vs forced upright (same bike, same power).
	for upright in [false, true]:
		r = _new_rider(60.0, 0)
		t = 0.0
		while t < 60.0:
			r.throttle = 1.0
			if upright:
				r.model._tucked = false
				r.model._tuck_hold = 0.0
			_step(r, dt)
			t += dt
		print("[handling] top speed %s: %.1f km/h (CdA %.3f)" % ["upright" if upright else "tucked", r.kmh(), r.cda_now])
		r.queue_free()
	# 3. Emergency stop from 100 km/h, per preset.
	for preset in [0, 1, 2]:
		r = _new_rider(100.0 / 3.6, preset)
		t = 0.0
		var dist := 0.0
		var peak := 0.0
		var fz_f_peak := 0.0
		var fz_r_min := 1e9
		var lift_max := 0.0
		var sfront := 0.0
		while r.v > 0.1 and t < 10.0:
			r.throttle = 0.0
			r.brake = 1.0
			_step(r, dt)
			dist += r.v * dt
			peak = minf(peak, r.accel)
			fz_f_peak = maxf(fz_f_peak, r.fz_front)
			fz_r_min = minf(fz_r_min, r.fz_rear)
			lift_max = maxf(lift_max, r.rear_lift)
			sfront = maxf(sfront, r.susp_front)
			t += dt
		print("[handling] stop 100-0 preset %d: %.1f m in %.2f s, peak decel %.2f g, front load %.0f N, rear load min %.0f N, rear lift %.2f, fork travel %.0f mm, crashed=%s" % [preset, dist, t, -peak / 9.81, fz_f_peak, fz_r_min, lift_max, sfront * 1000.0, str(r.is_crashed)])
		r.queue_free()
	# 4. Braking in a steady 40 deg lean at 90 km/h: grip shared between cornering and braking.
	for preset in [0, 2]:
		r = _new_rider(90.0 / 3.6, preset)
		r.lean = deg_to_rad(40.0)
		r.curvature = 9.81 * tan(r.lean) / (r.v * r.v)
		r.assist = false
		t = 0.0
		var dec := 0.0
		var umax := 0.0
		var first_dec := 0.0
		while t < 1.5 and not r.is_crashed:
			r.steer = 0.74
			r.brake = 1.0
			r.throttle = 0.0
			_step(r, dt)
			dec = minf(dec, r.accel)
			umax = maxf(umax, r.use_front)
			if t < dt * 4.0:
				first_dec = minf(first_dec, r.accel)
			t += dt
		print("[handling] full brake at 40 deg lean, 90 km/h, preset %d: decel at full lean %.2f g (friction ellipse; upright ~1.1 g), peak %.2f g as braking stands the bike up, front grip use %.2f, crashed=%s" % [preset, -first_dec / 9.81, -dec / 9.81, umax, str(r.is_crashed)])
		r.queue_free()
	print("[handling] NaN/inf failures: %d" % failures)
	get_tree().quit()
