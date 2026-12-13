extends Node
## Rewarded ads (autoload "Ads"). The game only calls `show_rewarded(cb)`; `cb.call(true)` means
## the player watched to the end and earned the reward, `cb.call(false)` that they closed it early
## or no ad could be shown.
##
## No ad network is linked yet, so a PLACEHOLDER ad is shown: a full-screen card with a countdown
## that can be closed (and rewards) once it reaches zero. This keeps the revive flow testable.
## Store builds (feature "store") never show the placeholder: the ad option is simply not offered.
## To ship real ads, add an ad network's Godot Android plugin (e.g. AdMob), implement
## `_network_ready()` / `_show_network_ad()` against it, and set USE_PLACEHOLDER = false
## (docs/RELEASE_CHECKLIST.md, "Ads").

const USE_PLACEHOLDER := true
const PLACEHOLDER_SECONDS := 5

var _busy := false

## True when a rewarded ad can be offered right now.
func rewarded_available() -> bool:
	if _busy:
		return false
	if USE_PLACEHOLDER:
		return not OS.has_feature("store")      # never show the placeholder in a store build
	return _network_ready()

## Show a rewarded ad; `on_done(rewarded: bool)` is called exactly once afterwards.
func show_rewarded(on_done: Callable) -> void:
	if _busy:
		on_done.call(false)
		return
	_busy = true
	var finish := func(ok: bool):
		_busy = false
		on_done.call(ok)
	if USE_PLACEHOLDER:
		_show_placeholder(finish)
	else:
		_show_network_ad(finish)

# ------------------------------------------------------------------ real network (to implement)

func _network_ready() -> bool:
	return false

func _show_network_ad(finish: Callable) -> void:
	finish.call(false)

# ------------------------------------------------------------------ placeholder

func _show_placeholder(finish: Callable) -> void:
	var layer := CanvasLayer.new()
	layer.layer = 120
	layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(layer)
	var bg := ColorRect.new()
	bg.color = Color(0.04, 0.05, 0.08)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_STOP
	layer.add_child(bg)
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_FULL_RECT)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", 18)
	bg.add_child(v)
	var title := _lbl("ADVERTISEMENT", 54, Color.WHITE)
	v.add_child(title)
	v.add_child(_lbl("Placeholder ad: no ad network connected yet", 24, Color(0.7, 0.74, 0.82)))
	var count := _lbl("", 30, Color(1.0, 0.8, 0.25))
	v.add_child(count)
	var close := Button.new()
	close.text = "CLOSE"
	close.focus_mode = Control.FOCUS_NONE
	close.custom_minimum_size = Vector2(240, 64)
	close.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	close.add_theme_font_size_override("font_size", 28)
	close.disabled = true
	v.add_child(close)
	var left := PLACEHOLDER_SECONDS
	count.text = "Reward in %d" % left
	var tick := Timer.new()
	tick.wait_time = 1.0
	tick.process_mode = Node.PROCESS_MODE_ALWAYS
	tick.ignore_time_scale = true
	layer.add_child(tick)
	tick.timeout.connect(func():
		left -= 1
		if left > 0:
			count.text = "Reward in %d" % left
		else:
			tick.stop()
			count.text = "Reward earned"
			close.disabled = false)
	tick.start()
	close.pressed.connect(func():
		layer.queue_free()
		finish.call(left <= 0))
	if Game.has_flag("autotest"):
		# Headless tests: skip the wait.
		layer.queue_free.call_deferred()
		finish.call_deferred(true)

func _lbl(t: String, fs: int, col: Color) -> Label:
	var l := Label.new()
	l.text = t
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", fs)
	l.add_theme_color_override("font_color", col)
	return l
