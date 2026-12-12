extends Node
class_name Benchmark
## First-launch (and on-demand) graphics benchmark, about two minutes.
##
## Rides the real game on autopilot in the heaviest scene (city, night, rain: wet-road reflections,
## street lights, dense traffic) and measures real frame times at different steps of
## Game.LADDER. It searches for the best-looking step that keeps at least 40 fps, with headroom for
## the phone warming up, then confirms the pick in a second heavy scene (forest at sunset, chase
## camera: long shadows and dense trees). If the confirmation misses, it steps down and confirms again.
##
## Safety:
## - The rider can't crash during the benchmark (no crash, no game over).
## - Progress is saved before every trial. If the app is killed or the graphics driver dies in a
##   trial, the next launch counts that step as failed and carries on from where it stopped.
## - Every trial has a hard time limit, so a stalled scene can't hang it.

const TARGET_FPS := 40.0
const PASS_AVG := 47.0         # average needed to pass (headroom for heat build-up during play)
const PASS_LOW := 40.0         # 10th-percentile fps needed (a few slow frames are allowed)
const WARMUP := 3.0            # seconds ignored after a scene starts (shader compiles, streaming)
const MEASURE := 10.0
const CONFIRM_MEASURE := 16.0
const TRIAL_TIMEOUT := 40.0    # seconds; a trial that hasn't finished by then counts as failed
const MAX_TRIALS := 6

const F_BTN := preload("res://assets/fonts/Inter-ExtraBoldItalic.otf")
const F_UI := preload("res://assets/fonts/Inter-SemiBold.otf")

const SCENES := {
	"search": {"route": 1, "time": 2, "rain": true, "view": 0},     # city, night, rain, cockpit
	"confirm": {"route": 0, "time": 1, "rain": false, "view": 1},   # forest, sunset, chase cam
}

var _st := {}                  # mirror of Game.bench_state
var _phase := ""               # "", "load", "warm", "measure"
var _t := 0.0                  # real seconds in the current phase
var _trial_t := 0.0
var _samples := PackedFloat32Array()
var _last_us := 0
var _started_us := 0
var _layer: CanvasLayer
var _title: Label
var _info: Label
var _bar: ColorRect
var _bar_bg: ColorRect

## Start a fresh benchmark (first launch or from Settings).
static func start() -> void:
	var g := Game
	if g.benchmarking:
		return
	g.bench_state = {
		"running": true,
		"results": {},                       # ladder step -> [avg, low] (or [-1, -1] if it died)
		"lo": 0, "hi": Game.LADDER.size() - 1,
		"next": clampi(g.level_for_preset() if g.bench_level < 0 else g.bench_level, 0, Game.LADDER.size() - 1),
		"stage": "search", "trials": 0,
		"pending": -1,
		"restore": {"route": g.route, "time": g.time_of_day, "rain": g.rain, "view": g.view,
			"mode": g.mode, "fps": g.frame_rate},
		"prev_level": g.bench_level, "prev_preset": g.preset,
	}
	_attach()

## Called at startup: resume a benchmark the app was killed in the middle of.
static func resume_if_needed() -> bool:
	if Game.bench_state.get("running", false) and not Game.benchmarking:
		var p: int = Game.bench_state.get("pending", -1)
		if p >= 0:
			# The app died during this step: never pick it.
			Game.bench_state["results"][p] = [-1.0, -1.0]
			Game.bench_state["pending"] = -1
			if Game.bench_state.get("stage", "") == "confirm":
				Game.bench_state["confirm_failed"] = true
		_attach()
		return true
	return false

static func _attach() -> void:
	var b := Benchmark.new()
	b.name = "Benchmark"
	b.process_mode = Node.PROCESS_MODE_ALWAYS
	Game.add_child(b)
	b._st = Game.bench_state
	Game.benchmarking = true
	b._next_trial.call_deferred()

func _ready() -> void:
	_started_us = Time.get_ticks_usec()
	_build_overlay()

# ------------------------------------------------------------------ search

func _results() -> Dictionary:
	return _st["results"]

func _passed(i: int) -> bool:
	var r = _results().get(i)
	return r != null and float(r[0]) >= PASS_AVG and float(r[1]) >= PASS_LOW

func _next_trial() -> void:
	var last := Game.LADDER.size() - 1
	if _st["stage"] == "search":
		# Binary search for the best step that passes, starting from the phone's likely step.
		var lo: int = _st["lo"]
		var hi: int = _st["hi"]
		var nxt: int = _st["next"]
		if lo >= hi or int(_st["trials"]) >= MAX_TRIALS:
			# Best known passing step; if none passed, the lightest one.
			var pick := last
			for i in range(lo, last + 1):
				if _passed(i):
					pick = i
					break
			_st["stage"] = "confirm"
			_st["pick"] = pick
			_st["next"] = pick
			_st["confirms"] = 0
		elif _results().has(nxt):
			# Already measured (e.g. resumed): fold it in and pick the next midpoint.
			_fold(nxt)
			_next_trial()
			return
	if _st["stage"] == "confirm":
		if _st.get("confirm_failed", false):
			_st.erase("confirm_failed")
			_st["pick"] = mini(int(_st["pick"]) + 1, last)
			_st["confirms"] = int(_st["confirms"]) + 1
		if int(_st["confirms"]) >= 3 or (int(_st["pick"]) == last and int(_st["confirms"]) >= 1):
			_finish()
			return
		_st["next"] = _st["pick"]
	_run(int(_st["next"]), String(_st["stage"]))

func _fold(i: int) -> void:
	if _passed(i):
		_st["hi"] = i
	else:
		_st["lo"] = i + 1
	_st["next"] = (int(_st["lo"]) + int(_st["hi"])) / 2

func _run(level: int, stage: String) -> void:
	var sc: Dictionary = SCENES["confirm" if stage == "confirm" else "search"]
	Game.apply_level(level)
	Game.route = sc["route"]
	Game.time_of_day = sc["time"]
	Game.rain = sc["rain"]
	Game.view = sc["view"]
	Game.mode = 0
	Game.run_seed = 4242
	Game.frame_rate = 60
	Engine.max_fps = 60
	_st["pending"] = level
	_st["trials"] = int(_st["trials"]) + 1
	Game.bench_state = _st
	Game.save()                      # if this step kills the app, the next launch skips it
	if Game.has_flag("benchkill") and level == int(Game.flag("benchkill", "-1")) and not Game.has_flag("benchkilled"):
		print("[bench] simulated app death at level %d" % level)
		get_tree().quit()
		return
	_samples.clear()
	_phase = "load"
	_t = 0.0
	_trial_t = 0.0
	_update_overlay()
	get_tree().paused = false
	Engine.time_scale = 1.0
	get_tree().change_scene_to_file("res://scenes/game.tscn")

## Leaving the app mid-test (call, notification shade) makes the numbers meaningless: redo the test.
func _notification(what: int) -> void:
	if what in [NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT]:
		if _phase in ["warm", "measure"]:
			_phase = "warm"
			_t = 0.0
			_trial_t = 0.0
			_samples.clear()
		_last_us = 0

func _process(_delta: float) -> void:
	if get_tree().paused:
		get_tree().paused = false
	if Game.has_flag("benchslow") and _phase != "":
		# Dev: pretend to be a slow phone (frame cost in ms per ladder step, heaviest first).
		var cost := [30.0, 25.0, 21.5, 17.0, 15.0, 12.0, 10.0, 8.0, 6.0]
		OS.delay_usec(int(cost[clampi(int(_st.get("pending", 8)), 0, 8)] * 1000.0 * float(Game.flag("benchslow", "1"))))
	var now := Time.get_ticks_usec()
	var dt := (now - _last_us) / 1e6 if _last_us > 0 else 0.0
	_last_us = now
	if _phase == "":
		return
	_t += dt
	_trial_t += dt
	if _trial_t > TRIAL_TIMEOUT:
		_end_trial(true)
		return
	match _phase:
		"load":
			var cs := get_tree().current_scene
			if cs and cs.scene_file_path == "res://scenes/game.tscn":
				_phase = "warm"
				_t = 0.0
		"warm":
			# First test in a scene: extra time for first-launch shader compiling.
			var key := "warmed_" + String(_st["stage"])
			var need_w := WARMUP if _st.get(key, false) else WARMUP + 3.0
			if _t >= need_w:
				_st[key] = true
				_phase = "measure"
				_t = 0.0
		"measure":
			if dt > 0.0:
				_samples.append(dt)
			var need := CONFIRM_MEASURE if _st["stage"] == "confirm" else MEASURE
			if Game.has_flag("benchshot") and _t >= 4.0 and not _st.get("shot_done", false):
				_st["shot_done"] = true
				Game.save_shot(String(Game.flag("benchshot")))
			if _t >= need:
				_end_trial(false)
				return
	_update_overlay()

func _end_trial(timed_out: bool) -> void:
	_phase = ""
	var level: int = _st["pending"]
	var avg := -1.0
	var low := -1.0
	if not timed_out and _samples.size() > 10:
		var total := 0.0
		for x in _samples:
			total += x
		avg = _samples.size() / total
		var sorted := _samples.duplicate()
		sorted.sort()
		low = 1.0 / sorted[int(sorted.size() * 0.9)]     # 10% slowest frames
	print("[bench] %s level=%d avg=%.1f low10=%.1f frames=%d%s" % [_st["stage"], level, avg, low, _samples.size(), " TIMEOUT" if timed_out else ""])
	_st["pending"] = -1
	if _st["stage"] == "search":
		_results()[level] = [avg, low]
		_fold(level)
	else:
		_st["confirm_avg"] = avg
		if avg >= PASS_AVG - 2.0 and low >= PASS_LOW - 3.0:
			_st["confirms"] = 99        # confirmed
		else:
			_st["confirm_failed"] = true
		_results()[level] = _results().get(level, [avg, low])
	Game.bench_state = _st
	Game.save()
	_next_trial()

func _finish() -> void:
	var pick: int = _st["pick"]
	var rs: Dictionary = _st["restore"]
	Game.route = rs["route"]
	Game.time_of_day = rs["time"]
	Game.rain = rs["rain"]
	Game.view = rs["view"]
	Game.mode = rs["mode"]
	Game.frame_rate = maxi(int(rs["fps"]), 60)
	Engine.max_fps = Game.frame_rate
	Game.apply_level(pick)
	Game.auto_quality = true
	Game.dynamic_resolution = false
	Game.benchmarked = true
	var fps := float(_st.get("confirm_avg", -1.0))
	var name: String = Game.PRESET_NAMES[Game.preset]
	if Game.preset == Game.Preset.CUSTOM:
		name = "%s (tuned)" % Game.PRESET_NAMES[Game.LADDER[pick][0]]
	if fps >= TARGET_FPS:
		Game.bench_msg = "Graphics set to %s for this phone.\nMeasured %d fps in the heaviest scenes." % [name, roundi(fps)]
	elif fps > 0.0:
		Game.bench_msg = "Graphics set to %s, the lightest setting.\nThis phone reached %d fps; closing background apps may help." % [name, roundi(fps)]
	else:
		Game.bench_msg = "Graphics set to %s." % name
	Game.bench_state = {}
	Game.benchmarking = false
	Game.save()
	print("[bench] done level=%d preset=%s fps=%.1f elapsed=%.0fs" % [pick, name, fps, (Time.get_ticks_usec() - _started_us) / 1e6])
	get_tree().paused = false
	Engine.time_scale = 1.0
	if Game.has_flag("benchquit"):
		get_tree().quit()
		return
	get_tree().change_scene_to_file("res://scenes/main_menu.tscn")
	queue_free()

# ------------------------------------------------------------------ overlay

func _build_overlay() -> void:
	_layer = CanvasLayer.new()
	_layer.layer = 120
	add_child(_layer)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP     # the ride underneath is not interactive
	_layer.add_child(root)
	var shade := ColorRect.new()
	shade.color = Color(0.02, 0.02, 0.03, 0.9)
	shade.set_anchors_preset(Control.PRESET_TOP_WIDE)
	shade.custom_minimum_size = Vector2(0, 118)
	shade.size = Vector2(0, 118)
	root.add_child(shade)
	_title = Label.new()
	_title.text = "OPTIMISING GRAPHICS FOR YOUR PHONE"
	_title.add_theme_font_override("font", F_BTN)
	_title.add_theme_font_size_override("font_size", 28)
	_title.position = Vector2(36, 16)
	root.add_child(_title)
	_info = Label.new()
	_info.add_theme_font_override("font", F_UI)
	_info.add_theme_font_size_override("font_size", 19)
	_info.add_theme_color_override("font_color", Color(1, 1, 1, 0.8))
	_info.position = Vector2(36, 56)
	root.add_child(_info)
	_bar_bg = ColorRect.new()
	_bar_bg.color = Color(1, 1, 1, 0.12)
	_bar_bg.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_bar_bg.position = Vector2(0, 112)
	_bar_bg.size = Vector2(0, 6)
	root.add_child(_bar_bg)
	_bar = ColorRect.new()
	_bar.color = Color(0.9, 0.13, 0.16)
	_bar.position = Vector2(0, 112)
	_bar.size = Vector2(0, 6)
	root.add_child(_bar)

func _update_overlay() -> void:
	if _info == null:
		return
	var vw := get_viewport().get_visible_rect().size.x
	_bar_bg.size = Vector2(vw, 6)
	var elapsed := (Time.get_ticks_usec() - _started_us) / 1e6
	_bar.size = Vector2(vw * clampf(elapsed / 120.0, 0.02, 0.97), 6)
	var step := "Checking the best setting" if _st.get("stage", "") == "confirm" else "Test %d" % int(_st.get("trials", 1))
	var fps_txt := ""
	if _phase == "measure" and _samples.size() > 20:
		var tail := 0.0
		var n := mini(_samples.size(), 30)
		for i in n:
			tail += _samples[_samples.size() - 1 - i]
		fps_txt = "   ·   %d fps" % roundi(n / maxf(tail, 0.001))
	_info.text = "%s   ·   about %d s left%s   ·   please don't close the game" % [step, maxi(0, roundi(120.0 - elapsed)), fps_txt]
