class_name Haptics
## All vibration goes through here so the Vibration setting is respected everywhere, and the
## continuous effects (knee scrape, rev limiter, ABS) are rate-limited instead of buzzing nonstop.

static var _next_ms := {}

static func pulse(ms: int, strength: float, channel: String = "", every_ms: int = 0) -> void:
	if not Game.vibration:
		return
	if channel != "":
		var now := Time.get_ticks_msec()
		if now < int(_next_ms.get(channel, 0)):
			return
		_next_ms[channel] = now + maxi(every_ms, ms)
	Input.vibrate_handheld(ms, clampf(strength, 0.05, 1.0))
	# Gamepads rumble too.
	for id in Input.get_connected_joypads():
		Input.start_joy_vibration(id, strength * 0.6, strength, ms / 1000.0)
