extends Node
class_name PerfGovernor
## Keeps the frame rate steady on every phone without the player touching settings.
##
## - Dynamic resolution (opt-in): the 3D image is rendered a little smaller when frames run long
##   and sharpened back up when there is headroom. The HUD is drawn separately at native
##   resolution, so text and buttons always stay crisp.
## - Struggle fallback: if frames stay over budget, the mirror and wet-road reflection refresh at
##   half rate (no change in resolution or detail).
## - Auto graphics: if a whole run averaged under 45 fps, the next run uses one preset lower.
## - Overlay: optional on-screen readout (fps, frame time, 3D scale, draw calls).

const STEP_DOWN := 0.06
const STEP_UP := 0.03

var target_fps := 60
var min_scale := 0.6
var max_scale := 1.0
var scale := 1.0
var enabled := true

var _ft_avg := 0.0             # smoothed frame time (s)
var _over_t := 0.0             # time spent over budget
var _under_t := 0.0            # time spent with headroom
var _settle := 1.5             # ignore the first frames (loading hitches)
var _scale_sum := 0.0
var _scale_n := 0
var _fps_low := 999.0
var _label: Label
var on_struggle: Callable       # called once when even the lowest resolution can't keep up
## Auto graphics: applied one at a time (every few seconds) while the frame rate stays under
## FLOOR_FPS during a ride. Using them also steps the saved settings down for the next ride.
var fallbacks: Array[Callable] = []
var _fb_used := 0
var _low_t := 0.0
var _win_t := 0.0
var _win_n := 0
var _win_fps := 60.0
const FLOOR_FPS := 40.0
var _overlay_t := 0.0

var _ft_sum := 0.0
var _ft_n := 0

func setup(_quality: int, ui_parent: Node) -> void:
	target_fps = maxi(Game.frame_rate, 30)
	Engine.max_fps = target_fps
	# The governor only ever goes below the chosen render scale, never above it.
	max_scale = clampf(Game.render_scale, 0.5, 1.0)
	min_scale = maxf(max_scale * 0.7, 0.5)
	scale = max_scale
	enabled = Game.dynamic_resolution and not (Game.has_flag("shot") or Game.has_flag("shots"))
	var vp := get_viewport()
	# FSR 1 upscaling only exists on Forward+; the Mobile renderer uses bilinear.
	if RenderingServer.get_current_rendering_method() == "forward_plus":
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR
		vp.fsr_sharpness = 0.25
	else:
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	if enabled:
		vp.scaling_3d_scale = scale
	if Game.perf_overlay or Game.has_flag("perfoverlay"):
		var layer := CanvasLayer.new()
		layer.layer = 50
		ui_parent.add_child(layer)
		_label = Label.new()
		_label.position = Vector2(12, 8)
		_label.add_theme_font_size_override("font_size", 18)
		_label.add_theme_color_override("font_color", Color(0.6, 1.0, 0.6))
		_label.add_theme_color_override("font_outline_color", Color.BLACK)
		_label.add_theme_constant_override("outline_size", 4)
		layer.add_child(_label)

func _process(delta: float) -> void:
	if Game.benchmarking:
		return            # the benchmark measures the settings exactly as chosen
	var real_dt := delta / maxf(Engine.time_scale, 0.01)
	if _settle > 0.0:
		_settle -= real_dt
		_ft_avg = 1.0 / target_fps
		return
	_ft_avg = lerpf(_ft_avg, real_dt, 0.08)
	_fps_low = minf(_fps_low, 1.0 / maxf(real_dt, 0.001))
	if Engine.time_scale > 0.9:
		_ft_sum += real_dt
		_ft_n += 1
	if Game.has_flag("slowplay"):
		# Dev: a phone that runs too slow; each fallback used makes frames 15% cheaper.
		OS.delay_usec(int(float(Game.flag("slowplay", "30")) * 1000.0 * pow(0.85, _fb_used)))
	_guard(real_dt)
	var budget := 1.0 / target_fps
	if not enabled:
		_over_t = _over_t + real_dt if _ft_avg > budget * 1.1 else maxf(_over_t - real_dt, 0.0)
		if _over_t > 2.0 and on_struggle.is_valid():
			on_struggle.call()
			on_struggle = Callable()
	if enabled:
		if _ft_avg > budget * 1.1:
			_over_t += real_dt
			_under_t = 0.0
		elif _ft_avg < budget * 0.82:
			_under_t += real_dt
			_over_t = 0.0
		else:
			_over_t = maxf(_over_t - real_dt, 0.0)
			_under_t = maxf(_under_t - real_dt, 0.0)
		# React quickly to slowdowns, recover slowly (avoids pumping between two sizes).
		if _over_t > 0.6 and scale > min_scale:
			_set_scale(scale - STEP_DOWN)
			_over_t = 0.0
		elif _over_t > 2.0 and on_struggle.is_valid():
			on_struggle.call()
			on_struggle = Callable()
		elif _under_t > 3.0 and scale < max_scale:
			_set_scale(scale + STEP_UP)
			_under_t = 0.0
	_scale_sum += scale
	_scale_n += 1
	if _label:
		_overlay_t += real_dt
		if _overlay_t > 0.25:
			_overlay_t = 0.0
			_label.text = "%d fps  %.1f ms  3D %d%%  %s  dc %d" % [
				roundi(1.0 / maxf(_ft_avg, 0.001)), _ft_avg * 1000.0, roundi(get_viewport().scaling_3d_scale * 100.0), Game.PRESET_NAMES[Game.preset],
				int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))]

## Keeps 40+ fps during play: measures fps over 1 s windows; after 3 s below the floor, applies the
## next fallback, then waits for it to take effect before judging again.
func _guard(real_dt: float) -> void:
	if not Game.auto_quality or Engine.time_scale < 0.9 or get_tree().paused:
		return
	_win_t += real_dt
	_win_n += 1
	if _win_t < 1.0:
		return
	_win_fps = _win_n / _win_t
	_win_t = 0.0
	_win_n = 0
	if _win_fps < minf(FLOOR_FPS, target_fps * 0.9):
		_low_t += 1.0
	else:
		_low_t = maxf(_low_t - 1.0, 0.0)
	if _low_t >= 3.0 and _fb_used < fallbacks.size():
		print("[perf] fallback %d at %.1f fps" % [_fb_used, _win_fps])
		fallbacks[_fb_used].call()
		_fb_used += 1
		_low_t = 0.0

func _set_scale(s: float) -> void:
	scale = clampf(s, min_scale, max_scale)
	get_viewport().scaling_3d_scale = scale

## Average 3D scale this run, relative to the tier's range (0 = always at minimum, 1 = always full).
func headroom() -> float:
	if _scale_n == 0:
		return 1.0
	var avg := _scale_sum / _scale_n
	return clampf((avg - min_scale) / maxf(max_scale - min_scale, 0.01), 0.0, 1.0)

## Average frame rate over the run (real time, slow-motion excluded).
func average_fps() -> float:
	return _ft_n / maxf(_ft_sum, 0.001) if _ft_n > 0 else float(target_fps)

## Called at the end of a run: if live fallbacks were needed (beyond the half-rate refresh) or the
## run averaged under 40 fps, save one ladder step lower so the next ride starts where it can hold.
func end_of_run(run_seconds: float) -> void:
	if not Game.auto_quality or run_seconds < 15.0:
		return
	var fps := average_fps()
	if _fb_used >= 2 or fps < minf(FLOOR_FPS, target_fps * 0.9):
		var lvl := Game.bench_level if Game.bench_level >= 0 else Game.level_for_preset()
		if lvl < Game.LADDER.size() - 1:
			Game.apply_level(lvl + 1)
			print("[perf] auto graphics: step %d -> %d (avg %.1f fps, fallbacks %d)" % [lvl, lvl + 1, fps, _fb_used])
			Game.save()
