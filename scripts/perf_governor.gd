extends Node
class_name PerfGovernor
## Keeps the frame rate steady on every phone without the player touching settings.
##
## - Dynamic resolution: the 3D image is rendered a little smaller when frames run long and
##   sharpened back up when there is headroom (FSR 1 upscaling on the Mobile renderer). The HUD is
##   drawn separately at native resolution, so text and buttons always stay crisp.
## - Auto quality: at the end of a run the average resolution scale is used to move the graphics
##   tier up or down one step for the next run (only when "Auto graphics" is on).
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
var _overlay_t := 0.0

func setup(quality: int, ui_parent: Node) -> void:
	target_fps = maxi(Game.frame_rate, 30)
	Engine.max_fps = target_fps
	# Each tier has its own resolution range; the governor moves inside it.
	match quality:
		0:
			max_scale = 0.75
			min_scale = 0.5
		1:
			max_scale = 0.9
			min_scale = 0.55
		_:
			max_scale = 1.0
			min_scale = 0.62
	scale = max_scale
	enabled = Game.dynamic_resolution and not (Game.has_flag("shot") or Game.has_flag("shots"))
	var vp := get_viewport()
	# FSR 1 upscaling where the renderer supports it (Mobile / Forward+); bilinear otherwise.
	var method := str(ProjectSettings.get_setting("rendering/renderer/rendering_method", "mobile"))
	if RenderingServer.get_current_rendering_method() != "gl_compatibility" and method != "gl_compatibility":
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR
		vp.fsr_sharpness = 0.25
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
	var real_dt := delta / maxf(Engine.time_scale, 0.01)
	if _settle > 0.0:
		_settle -= real_dt
		_ft_avg = 1.0 / target_fps
		return
	_ft_avg = lerpf(_ft_avg, real_dt, 0.08)
	_fps_low = minf(_fps_low, 1.0 / maxf(real_dt, 0.001))
	var budget := 1.0 / target_fps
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
			_label.text = "%d fps  %.1f ms  3D %d%%  Q%d  dc %d" % [
				roundi(1.0 / maxf(_ft_avg, 0.001)), _ft_avg * 1000.0, roundi(scale * 100.0), Game.quality,
				int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))]

func _set_scale(s: float) -> void:
	scale = clampf(s, min_scale, max_scale)
	get_viewport().scaling_3d_scale = scale

## Average 3D scale this run, relative to the tier's range (0 = always at minimum, 1 = always full).
func headroom() -> float:
	if _scale_n == 0:
		return 1.0
	var avg := _scale_sum / _scale_n
	return clampf((avg - min_scale) / maxf(max_scale - min_scale, 0.01), 0.0, 1.0)

## Called at the end of a run: nudge the graphics tier for the next one.
func end_of_run(run_seconds: float) -> void:
	if not enabled or not Game.auto_quality or run_seconds < 20.0:
		return
	var h := headroom()
	if h < 0.25 and Game.quality > 0:
		Game.quality -= 1
		print("[perf] auto graphics: down to %d (headroom %.2f)" % [Game.quality, h])
	elif h > 0.97 and _ft_avg < (1.0 / target_fps) * 0.7 and Game.quality < 2:
		Game.quality += 1
		print("[perf] auto graphics: up to %d (headroom %.2f)" % [Game.quality, h])
	Game.save()
