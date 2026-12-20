extends Node
## Global state: settings, save data, run configuration and dev/test flags.

const SAVE_PATH := "user://save.cfg"

enum Mode { ONE_WAY, TWO_WAY, TIME_TRIAL }
enum View { FIRST_PERSON, CHASE }
enum Steering { TILT, TOUCH }
enum TimeOfDay { DAY, SUNSET, NIGHT, CLOUDY }

const MODE_NAMES := ["One-Way", "Two-Way", "Time Trial"]
const TIME_NAMES := ["Day", "Sunset", "Night", "Cloudy"]
enum Route { FOREST, CITY, COAST, DESERT, SNOW }
const ROUTE_NAMES := ["Forest", "City", "Coast", "Desert", "Snow"]

# --- settings (persisted) ---
var steering: int = Steering.TILT
var view: int = View.FIRST_PERSON
var tilt_sensitivity: float = 1.0
var button_sensitivity: float = 1.0   # on-screen steering buttons: how hard/fast they steer
# Cockpit camera (POV) adjustments
var cam_height: float = 0.0           # metres, + = higher
var cam_forward: float = 0.0          # metres, + = closer to the bars
var chase_height: float = 0.0         # chase cam: metres above the default, + = higher
var chase_forward: float = 0.0        # chase cam: metres, + = closer to the bike
var cam_fov: float = 60.0             # degrees
var cam_pitch: float = -11.0          # degrees, negative = looking down
var handling: int = 0                # 0 Assisted, 1 Advanced, 2 Simulation (RidingConfig presets)
var camera_effects: float = 1.0       # 0..1 scales camera shake, FOV kicks, lean following
var debug_overlay: bool = false       # riding telemetry overlay (F3)
var manual_gears: bool = false    # manual gearbox (shift buttons, rev-matching)
var motion_blur: bool = true      # speed blur on the screen sides (passing cars)
var distance_blur: bool = true    # subtle depth of field far down the road
## Art style: 0 Original (photo skies, standard shading), 1 Painted (illustrated skies, painted
## light model, colour grade), 2 Comic (Painted + ink outlines, halftone, hatching), 3 Manga
## (black ink on paper, screentone; reds kept). See docs/PAINTED_VELOCITY.md. Applied per run.
const ART_STYLE_NAMES := ["Original", "Painted", "Comic", "Manga"]
var art_style: int = 2
var helmet_view: bool = false     # helmet visor frame over the cockpit view
var assist: bool = true            # steering assist: auto-lean through road curves
var sfx_volume: float = 0.9
var quality: int = 1               # base tier derived from the preset: 0 low, 1 medium, 2 high/ultra
var auto_quality: bool = true      # let the game move the graphics preset to keep the frame rate
var dynamic_resolution: bool = false  # render 3D slightly smaller during heavy moments (HUD stays sharp)

# --- graphics: a preset fills in every item below; changing any item makes it "Custom" ---
enum Preset { LOW, MEDIUM, HIGH, ULTRA, CUSTOM }
const PRESET_NAMES := ["Low", "Medium", "High", "Ultra", "Custom"]
var preset: int = Preset.HIGH
var render_scale: float = 1.0      # 3D resolution (HUD is always native)
var shadow_quality: int = 2        # 0 off, 1 medium, 2 high, 3 ultra
var road_reflections: int = 2      # wet road: 0 off (sheen only), 1 low, 2 high, 3 ultra
var mirror_quality: int = 1        # 0 static, 1 30 Hz, 2 every frame
var bike_reflections: int = 1      # paint/chrome world reflections: 0 sky only, 1 smooth, 2 every frame
var antialiasing: int = 2          # 0 off, 1 MSAA 2x, 2 MSAA 4x
var scenery_detail: int = 2        # trees, rocks, buildings, street lights: 0..2
var effects_quality: int = 2       # rain, spray, smoke, snow particles: 0..2
var bloom: bool = true

## Every item of each preset. High is tuned for mid-range phones (45+ fps at full resolution):
## it keeps every effect and full resolution, and only refreshes the things the eye can't follow
## at 60 Hz (mirror image, bike paint reflections, wet-road reflection) every other frame.
const PRESETS := {
	Preset.LOW:    {"render_scale": 0.8, "shadow_quality": 0, "road_reflections": 0, "mirror_quality": 0, "bike_reflections": 0, "antialiasing": 0, "scenery_detail": 0, "effects_quality": 0, "bloom": false},
	Preset.MEDIUM: {"render_scale": 0.9, "shadow_quality": 1, "road_reflections": 1, "mirror_quality": 1, "bike_reflections": 1, "antialiasing": 1, "scenery_detail": 1, "effects_quality": 1, "bloom": true},
	Preset.HIGH:   {"render_scale": 1.0, "shadow_quality": 2, "road_reflections": 2, "mirror_quality": 1, "bike_reflections": 1, "antialiasing": 2, "scenery_detail": 2, "effects_quality": 2, "bloom": true},
	Preset.ULTRA:  {"render_scale": 1.0, "shadow_quality": 3, "road_reflections": 3, "mirror_quality": 2, "bike_reflections": 2, "antialiasing": 2, "scenery_detail": 2, "effects_quality": 2, "bloom": true},
}
## The benchmark's quality ladder, best first. Each step gives up the least visible thing first;
## resolution is only lowered at the very bottom, when nothing else is left.
const LADDER := [
	[Preset.ULTRA, {}],
	[Preset.HIGH, {}],
	[Preset.HIGH, {"antialiasing": 1, "shadow_quality": 1}],
	[Preset.MEDIUM, {"render_scale": 1.0}],
	[Preset.MEDIUM, {"render_scale": 1.0, "antialiasing": 0, "bike_reflections": 0}],
	[Preset.LOW, {"render_scale": 1.0}],
	[Preset.LOW, {"render_scale": 0.85}],
	[Preset.LOW, {"render_scale": 0.75}],
	[Preset.LOW, {"render_scale": 0.6}],
]
var bench_level: int = -1          # ladder step in use (-1: never benchmarked / chosen by hand)
var benchmarked: bool = false      # the first-launch benchmark has finished once
var bench_state := {}              # persisted while a benchmark runs (survives the app being killed)
var bench_msg := ""                # result shown by the main menu after a benchmark
var benchmarking := false          # a benchmark trial is running right now

func apply_level(i: int) -> void:
	i = clampi(i, 0, LADDER.size() - 1)
	var base: int = LADDER[i][0]
	for k in PRESETS[base]:
		set(k, PRESETS[base][k])
	for k in LADDER[i][1]:
		set(k, LADDER[i][1][k])
	preset = Preset.CUSTOM
	for p in PRESETS:
		var same := true
		for k in PRESETS[p]:
			if not is_equal_approx(float(get(k)), float(PRESETS[p][k])):
				same = false
				break
		if same:
			preset = p
			break
	bench_level = i
	_sync_quality()

## Ladder step closest to the current preset (for phones that never ran the benchmark).
func level_for_preset() -> int:
	return [5, 3, 1, 0, 2][clampi(preset, 0, 4)]

const GRAPHICS_KEYS := ["render_scale", "shadow_quality", "road_reflections", "mirror_quality", "bike_reflections", "antialiasing", "scenery_detail", "effects_quality", "bloom"]

func apply_preset(p: int) -> void:
	preset = p
	if PRESETS.has(p):
		for k in PRESETS[p]:
			set(k, PRESETS[p][k])
	_sync_quality()

## Called when the player changes a single graphics item.
func set_graphics(key: String, value) -> void:
	set(key, value)
	bench_level = -1
	auto_quality = false
	preset = Preset.CUSTOM
	for p in PRESETS:
		var same := true
		for k in PRESETS[p]:
			if not is_equal_approx(float(get(k)), float(PRESETS[p][k])):
				same = false
				break
		if same:
			preset = p
			break
	_sync_quality()

## The base tier for the few systems that aren't split into their own setting.
func _sync_quality() -> void:
	quality = clampi(scenery_detail, 0, 2) if preset == Preset.CUSTOM else clampi(preset, 0, 2)
var frame_rate: int = 60           # frame-rate cap: 30 (battery), 60, 90, 120
var perf_overlay: bool = false     # fps / frame time readout
var vibration: bool = true         # haptic feedback

# --- progress (persisted) ---
var best_scores := {}              # mode(int) -> score
var best_distance := 0.0
const TEST_UNLIMITED_CASH := true
var cash := 0
## Premium currency: spent on revives after a crash. Earned slowly by riding (see gems_for_run).
var gems := 10
## Gems to revive: the first, second and third revive in one run (no more after that).
const REVIVE_GEM_COSTS := [5, 10, 20]
## Revives a run may buy by watching a rewarded ad.
const REVIVE_ADS_PER_RUN := 1
var bike_color := 0
var suit_color := 0                # index into SUIT_COLORS
## Rider suit colourways: name, main panels, accents, glove leather, glove armour/stitching.
const SUIT_COLORS := [
	["Ice", Color(0.30, 0.62, 1.00), Color(0.98, 0.98, 1.00), Color(0.07, 0.08, 0.10), Color(0.30, 0.62, 1.00)],
	["Volt", Color(0.78, 1.00, 0.12), Color(0.10, 0.10, 0.11), Color(0.08, 0.08, 0.08), Color(0.78, 1.00, 0.12)],
	["Blaze", Color(1.00, 0.45, 0.08), Color(0.12, 0.12, 0.14), Color(0.09, 0.08, 0.08), Color(1.00, 0.45, 0.08)],
	["Crimson", Color(0.90, 0.10, 0.12), Color(0.95, 0.95, 0.97), Color(0.08, 0.07, 0.07), Color(0.90, 0.10, 0.12)],
	["Arctic", Color(0.95, 0.95, 0.97), Color(0.20, 0.22, 0.26), Color(0.10, 0.10, 0.11), Color(0.75, 0.76, 0.80)],
	["Stealth", Color(0.28, 0.29, 0.32), Color(0.70, 0.72, 0.76), Color(0.06, 0.06, 0.07), Color(0.40, 0.41, 0.45)],
]
var bike := 0                      # index into BikeDefs.LIST
var owned_bikes: Array = [0]
var upgrades := {"engine": 0, "brakes": 0, "handling": 0}
const UPGRADE_MAX := 5
const UPGRADE_INFO := {
	"engine": ["Engine", "+power, +top speed"],
	"brakes": ["Brakes", "shorter stopping"],
	"handling": ["Handling", "quicker lean & tighter lines"],
}

# --- per-run configuration ---
var mode: int = Mode.ONE_WAY
var time_of_day: int = TimeOfDay.DAY
var route: int = Route.FOREST
var rain := false
var run_seed: int = 0

# --- dev flags (passed after `--` on the command line) ---
var flags := {}
var harness_time := 0.0   # total simulated time across restarts (for --until)

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for a in OS.get_cmdline_user_args():
		var s := String(a)
		if s.begins_with("--"):
			s = s.substr(2)
			var eq := s.find("=")
			if eq >= 0:
				flags[s.substr(0, eq)] = s.substr(eq + 1)
			else:
				flags[s] = true
	if not has_flag("fresh"):
		if not FileAccess.file_exists(SAVE_PATH):
			apply_preset(detect_quality())
		load_save()
	if has_flag("mode"):
		mode = int(flag("mode", "0"))
	if has_flag("time"):
		var t := String(flag("time", "day"))
		time_of_day = maxi(0, ["day", "sunset", "night", "cloudy"].find(t))
	if has_flag("manual"):
		manual_gears = true
	if has_flag("steering"):
		steering = Steering.TOUCH if flag("steering", "touch") == "touch" else Steering.TILT
	if has_flag("nomotionblur"):
		motion_blur = false
	if has_flag("nodistblur"):
		distance_blur = false
	if has_flag("route"):
		route = maxi(0, ["forest", "city", "coast", "desert", "snow"].find(String(flag("route", "forest"))))
	if has_flag("rain"):
		rain = str(flag("rain", "1")) not in ["0", "false"]
	if has_flag("view"):
		view = View.CHASE if flag("view", "fp") == "chase" else View.FIRST_PERSON
	if has_flag("touch"):
		steering = Steering.TOUCH
	# TESTING: unlimited coins so every bike / upgrade / paint can be tried. Never in a store build
	# (the "Android Store" export preset sets the "store" feature).
	if TEST_UNLIMITED_CASH and not OS.has_feature("store"):
		cash = maxi(cash, 9_999_999)
		gems = maxi(gems, 99)
	if has_flag("gems"):
		gems = int(flag("gems", "0"))
	if has_flag("cash"):
		cash = int(flag("cash", "0"))
	if has_flag("bike"):
		var bf := String(flag("bike", "0"))
		bike = int(bf) if bf.is_valid_int() else maxi(0, ["r1", "zx6r"].find(bf))
	if has_flag("noautoq"):
		auto_quality = false
	if has_flag("style"):
		art_style = maxi(0, ["original", "painted", "comic", "manga"].find(String(flag("style", "comic"))))
	if has_flag("suit"):
		suit_color = int(flag("suit", "0"))
	if has_flag("paint"):
		bike_color = int(flag("paint", "0"))
	if has_flag("chase-height"):
		chase_height = float(flag("chase-height", "0"))
	if has_flag("chase-forward"):
		chase_forward = float(flag("chase-forward", "0"))
	if has_flag("handling"):
		handling = clampi(int(flag("handling", "0")), 0, 2)
	if has_flag("telemetry"):
		debug_overlay = true
	if has_flag("helmet"):
		helmet_view = true
	if has_flag("quality"):
		apply_preset(clampi(int(flag("quality", "1")), 0, 3))
	if has_flag("dynres"):
		dynamic_resolution = true
	run_seed = int(flag("seed", str(randi() % 100000)))
	Engine.max_fps = frame_rate
	if has_flag("fps"):
		frame_rate = int(flag("fps", "60"))
		Engine.max_fps = frame_rate
	if has_flag("posetest"):
		return
	if has_flag("bake-grass"):
		var gb = load("res://scripts/tools/impostor_baker.gd").new()
		add_child(gb)
		gb.run_grass.call_deferred(String(flag("bake-grass")))
		return
	if has_flag("bake-vegetation"):
		var baker = load("res://scripts/tools/impostor_baker.gd").new()
		add_child(baker)
		baker.run.call_deferred(String(flag("bake-vegetation")))
		return
	if has_flag("handlingtest"):
		var ht = load("res://scripts/tools/handling_test.gd").new()
		add_child.call_deferred(ht)
		return
	if has_flag("dyntest"):
		_dyn_test.call_deferred()
		return
	if has_flag("audiotest"):
		BikeAudio.self_test()
		get_tree().quit()
		return
	if has_flag("bake-audio"):
		BikeAudio.bake_all()
		get_tree().quit()
		return
	# Start straight into the game for test runs.
	if has_flag("game") or has_flag("autotest"):
		call_deferred("_goto_game_from_flags")
	elif (has_flag("shot") or has_flag("shots")) and not has_flag("menu"):
		call_deferred("_goto_game_from_flags")

func _goto_game_from_flags() -> void:
	if get_tree().current_scene and get_tree().current_scene.scene_file_path == "res://scenes/main_menu.tscn":
		get_tree().change_scene_to_file("res://scenes/game.tscn")

func has_flag(n: String) -> bool:
	return flags.has(n)

func flag(n: String, def = null):
	return flags.get(n, def)

func best_score(m: int) -> int:
	return int(best_scores.get(m, 0))

func submit_run(m: int, score: int, distance: float, earned: int, gems_earned: int = 0) -> bool:
	var is_best := score > best_score(m)
	if is_best:
		best_scores[m] = score
	best_distance = maxf(best_distance, distance)
	cash += earned
	gems += gems_earned
	save()
	return is_best

## Gems for a finished run: one per 2 km ridden, plus one for a new best.
static func gems_for_run(distance: float, is_best: bool) -> int:
	return int(distance / 2000.0) + (1 if is_best else 0)

## Spend gems; false (and nothing spent) if there are not enough.
func spend_gems(n: int) -> bool:
	if gems < n:
		return false
	gems -= n
	save()
	return true

func upgrade_level(kind: String) -> int:
	return int(upgrades.get(kind, 0))

func upgrade_cost(kind: String) -> int:
	return int(round(400.0 * pow(upgrade_level(kind) + 1.0, 1.7) / 10.0)) * 10

func buy_upgrade(kind: String) -> bool:
	var lvl := upgrade_level(kind)
	var cost := upgrade_cost(kind)
	if lvl >= UPGRADE_MAX or cash < cost:
		return false
	cash -= cost
	upgrades[kind] = lvl + 1
	save()
	return true

## First launch: pick a starting graphics preset from the GPU; "Auto graphics" refines it.
func detect_quality() -> int:
	if OS.get_name() != "Android" and OS.get_name() != "iOS":
		return Preset.HIGH
	var gpu := RenderingServer.get_video_adapter_name().to_lower()
	var rx := RegEx.new()
	# Flagships of the last few years.
	rx.compile("adreno.*(7[3-9]\\d|8\\d\\d)|immortalis|xclipse 9|mali-g7[1-9]0")
	if rx.search(gpu):
		return Preset.ULTRA
	# Mid-range and older flagships: High is tuned to hold 45+ fps on these.
	rx.compile("adreno.*(6[1-9]\\d|7[0-2]\\d)|mali-g7\\d|mali-g6[1-9]0|mali-g57|xclipse|powervr.*(dxt|bxm)")
	if rx.search(gpu):
		return Preset.HIGH
	rx.compile("adreno.*(5[1-9]\\d|60\\d)|mali-g(5|6)\\d")
	if rx.search(gpu):
		return Preset.MEDIUM
	return Preset.LOW if gpu != "" else Preset.MEDIUM

func save() -> void:
	if has_flag("nosave"):
		return
	var c := ConfigFile.new()
	c.set_value("settings", "steering", steering)
	c.set_value("settings", "view", view)
	c.set_value("settings", "tilt_sensitivity", tilt_sensitivity)
	c.set_value("settings", "cam_pitch", cam_pitch)
	c.set_value("settings", "cam_fov", cam_fov)
	c.set_value("settings", "cam_forward", cam_forward)
	c.set_value("settings", "cam_height", cam_height)
	c.set_value("settings", "chase_height", chase_height)
	c.set_value("settings", "chase_forward", chase_forward)
	c.set_value("settings", "button_sensitivity", button_sensitivity)
	c.set_value("settings", "assist", assist)
	c.set_value("settings", "helmet_view", helmet_view)
	c.set_value("settings", "motion_blur", motion_blur)
	c.set_value("settings", "manual_gears", manual_gears)
	c.set_value("settings", "distance_blur", distance_blur)
	c.set_value("settings", "art_style", art_style)
	c.set_value("settings", "art_v", 1)
	c.set_value("settings", "handling", handling)
	c.set_value("settings", "camera_effects", camera_effects)
	c.set_value("settings", "debug_overlay", debug_overlay)
	c.set_value("settings", "sfx_volume", sfx_volume)
	c.set_value("settings", "quality", quality)
	c.set_value("settings", "preset", preset)
	c.set_value("settings", "gfx_v", 2)
	c.set_value("bench", "level", bench_level)
	c.set_value("bench", "done", benchmarked)
	c.set_value("bench", "state", bench_state)
	for k in GRAPHICS_KEYS:
		c.set_value("graphics", k, get(k))
	c.set_value("settings", "auto_quality", auto_quality)
	c.set_value("settings", "dynamic_resolution", dynamic_resolution)
	c.set_value("settings", "frame_rate", frame_rate)
	c.set_value("settings", "perf_overlay", perf_overlay)
	c.set_value("settings", "vibration", vibration)
	c.set_value("progress", "best_scores", best_scores)
	c.set_value("progress", "best_distance", best_distance)
	c.set_value("progress", "cash", cash)
	c.set_value("progress", "gems", gems)
	c.set_value("progress", "bike_color", bike_color)
	c.set_value("progress", "suit_color", suit_color)
	c.set_value("progress", "upgrades", upgrades)
	c.set_value("progress", "bike", bike)
	var ids: Array = []
	for i in BikeDefs.count():
		ids.append(BikeDefs.get_def(i)["id"])
	c.set_value("progress", "bike_ids", ids)
	c.set_value("progress", "owned_bikes", owned_bikes)
	c.set_value("run", "mode", mode)
	c.set_value("run", "time_of_day", time_of_day)
	c.set_value("run", "route", route)
	c.set_value("run", "rain", rain)
	c.save(SAVE_PATH)

func load_save() -> void:
	var c := ConfigFile.new()
	if c.load(SAVE_PATH) != OK:
		return
	steering = c.get_value("settings", "steering", steering)
	view = c.get_value("settings", "view", view)
	tilt_sensitivity = c.get_value("settings", "tilt_sensitivity", tilt_sensitivity)
	cam_pitch = c.get_value("settings", "cam_pitch", cam_pitch)
	cam_fov = c.get_value("settings", "cam_fov", cam_fov)
	cam_forward = c.get_value("settings", "cam_forward", cam_forward)
	cam_height = c.get_value("settings", "cam_height", cam_height)
	chase_height = c.get_value("settings", "chase_height", chase_height)
	chase_forward = c.get_value("settings", "chase_forward", chase_forward)
	button_sensitivity = c.get_value("settings", "button_sensitivity", button_sensitivity)
	assist = c.get_value("settings", "assist", assist)
	helmet_view = c.get_value("settings", "helmet_view", helmet_view)
	motion_blur = c.get_value("settings", "motion_blur", motion_blur)
	manual_gears = c.get_value("settings", "manual_gears", manual_gears)
	distance_blur = c.get_value("settings", "distance_blur", distance_blur)
	art_style = c.get_value("settings", "art_style", art_style)
	# v0.6: Comic became the default look; move saves from before it over once.
	if int(c.get_value("settings", "art_v", 0)) < 1:
		art_style = 2
	handling = c.get_value("settings", "handling", handling)
	camera_effects = c.get_value("settings", "camera_effects", camera_effects)
	debug_overlay = c.get_value("settings", "debug_overlay", debug_overlay)
	sfx_volume = c.get_value("settings", "sfx_volume", sfx_volume)
	quality = c.get_value("settings", "quality", quality)
	bench_level = c.get_value("bench", "level", bench_level)
	benchmarked = c.get_value("bench", "done", benchmarked)
	bench_state = c.get_value("bench", "state", {})
	if c.has_section_key("settings", "preset"):
		preset = c.get_value("settings", "preset", preset)
		for k in GRAPHICS_KEYS:
			set(k, c.get_value("graphics", k, get(k)))
		_sync_quality()
	else:
		apply_preset(clampi(quality, 0, 2))   # saves from before per-item settings
	auto_quality = c.get_value("settings", "auto_quality", auto_quality)
	# Older saves had dynamic resolution on by default; it's now opt-in (full resolution always).
	if c.get_value("settings", "gfx_v", 1) >= 2:
		dynamic_resolution = c.get_value("settings", "dynamic_resolution", dynamic_resolution)
	frame_rate = c.get_value("settings", "frame_rate", frame_rate)
	perf_overlay = c.get_value("settings", "perf_overlay", perf_overlay)
	vibration = c.get_value("settings", "vibration", vibration)
	best_scores = c.get_value("progress", "best_scores", {})
	best_distance = c.get_value("progress", "best_distance", 0.0)
	cash = c.get_value("progress", "cash", 0)
	gems = c.get_value("progress", "gems", gems)
	bike_color = c.get_value("progress", "bike_color", 0)
	suit_color = c.get_value("progress", "suit_color", 0)
	bike = c.get_value("progress", "bike", 0)
	owned_bikes = c.get_value("progress", "owned_bikes", [0])
	# Saves store bikes by list position: map an older list (with the removed H2) onto the current one.
	var old_ids: Array = c.get_value("progress", "bike_ids", ["r1", "h2", "zx6r"])
	var cur_ids: Array = []
	for i in BikeDefs.count():
		cur_ids.append(BikeDefs.get_def(i)["id"])
	if old_ids != cur_ids:
		var remap := func(i: int) -> int:
			return cur_ids.find(old_ids[i]) if i >= 0 and i < old_ids.size() else -1
		bike = maxi(0, remap.call(bike))
		var ob: Array = []
		for i in owned_bikes:
			var n: int = remap.call(int(i))
			if n >= 0 and not n in ob:
				ob.append(n)
		owned_bikes = ob if not ob.is_empty() else [0]
	if not bike in owned_bikes:
		bike = 0
	var up: Dictionary = c.get_value("progress", "upgrades", {})
	for k in up:
		upgrades[k] = int(up[k])
	mode = c.get_value("run", "mode", mode)
	time_of_day = c.get_value("run", "time_of_day", time_of_day)
	route = c.get_value("run", "route", route)
	rain = c.get_value("run", "rain", rain)

func _start_pose_test() -> void:
	print("[posetest] starting")
	# Replace the menu with the pose-test scene.
	var pt: Node3D = load("res://scripts/tools/pose_test.gd").new()
	get_tree().root.add_child(pt)
	if get_tree().current_scene:
		get_tree().current_scene.queue_free()
	get_tree().current_scene = pt
	pt.call("run", String(flag("posetest")))

## Prints the bike's response to a steering step at 150 km/h (--dyntest [--pro]).
func _dyn_test() -> void:
	var road := Road.new()
	add_child(road)
	road.setup(1, false, false)
	var r := Rider.new()
	add_child(r)
	r.road = road
	r.assist = not has_flag("pro")
	r.v = float(flag("kmh", "150")) / 3.6
	r.gear = 4
	r.d = 1.8
	var dt := 1.0 / 60.0
	var t := 0.0
	print("[dyn] assist=", r.assist, " v=", r.kmh())
	while t < 3.0:
		if r.assist:
			r.steer = 1.0 if t < 0.6 else 0.0
		else:
			r.steer = 0.5 if t < 0.45 else (-0.5 if t < 0.8 else 0.0)
		r.throttle = 0.5
		r.simulate(dt)
		if int(round(t * 60.0)) % 6 == 0:
			print("[dyn] t=%.1f steer=%+.1f lean=%+5.1f psi=%+5.2f d=%5.2f kmh=%.0f" % [t, r.steer, rad_to_deg(r.lean), rad_to_deg(r.psi), r.d, r.kmh()])
		t += dt
	get_tree().quit()

## Saves a screenshot of the main viewport.
func save_shot(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(path)
	print("[shot] saved ", path)
