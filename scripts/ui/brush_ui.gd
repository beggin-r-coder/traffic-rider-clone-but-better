extends RefCounted
class_name BrushUI
## Shared pieces of the brush-ink UI (menus, HUD, results): fonts, dry-brush buttons, labels
## and the splash text. Textures come from tools/paint_ui.py (assets/ui/brush/).

const RED := Color(0.89, 0.09, 0.12)
const CREAM := Color(0.97, 0.94, 0.86)
const INK := Color(0.035, 0.03, 0.035)
const TEAL := Color(0.25, 0.95, 0.85)

const F_BRUSH := preload("res://assets/fonts/PermanentMarker-Regular.ttf")
const F_COMIC := preload("res://assets/fonts/Bangers-Regular.ttf")

const TEX := {
	"red": preload("res://assets/ui/brush/stroke_red.png"),
	"black": preload("res://assets/ui/brush/stroke_black.png"),
	"cream": preload("res://assets/ui/brush/stroke_cream.png"),
	"white": preload("res://assets/ui/brush/stroke_white.png"),
	"ink": preload("res://assets/ui/brush/stroke_ink.png"),        # black with a paper rim
	"red_rim": preload("res://assets/ui/brush/stroke_red_rim.png"),
}
const SLASH_RED := preload("res://assets/ui/brush/slash_red.png")
const SLASH_WHITE := preload("res://assets/ui/brush/slash_white.png")
const SPLAT_RED := preload("res://assets/ui/brush/splatter_red.png")
const SPLAT_BLACK := preload("res://assets/ui/brush/splatter_black.png")
const MENU_STROKES := preload("res://assets/ui/brush/menu_strokes.png")
const EDGE_BURST := preload("res://assets/ui/brush/edge_burst.png")
const EDGE_BURST_RED := preload("res://assets/ui/brush/edge_burst_red.png")
const HALFTONE := preload("res://assets/ui/brush/halftone_red.png")

## A dry-brush stroke as a stretchable box (the bristle streaks run along it, so it stretches
## well horizontally). `tint` multiplies the texture (white stroke = any colour).
static func stroke_box(kind: String, ml: float = 46, mr: float = 40, mv: float = 10, tint := Color.WHITE) -> StyleBoxTexture:
	var sb := StyleBoxTexture.new()
	sb.texture = TEX[kind]
	# Only the ends are kept at their painted width; the stroke scales with the box height and
	# spills a little past it (the texture has transparent padding round the bristles).
	sb.texture_margin_left = 70
	sb.texture_margin_right = 150
	sb.texture_margin_top = 0
	sb.texture_margin_bottom = 0
	sb.expand_margin_top = 8
	sb.expand_margin_bottom = 8
	sb.expand_margin_left = 6
	sb.expand_margin_right = 14
	sb.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_STRETCH
	sb.content_margin_left = ml
	sb.content_margin_right = mr
	sb.content_margin_top = mv
	sb.content_margin_bottom = mv
	sb.modulate_color = tint
	return sb

## Text with a heavy ink outline; `font` defaults to the brush font. A same-colour outline
## (bold > 0) thickens the marker strokes into a brush-pen weight.
static func label(t: String, sz: int, col: Color = CREAM, font: Font = null, outline: int = 0, outline_col: Color = INK) -> Label:
	var l := Label.new()
	l.text = t
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_override("font", font if font else F_BRUSH)
	l.add_theme_font_size_override("font_size", sz)
	l.add_theme_color_override("font_color", col)
	if outline > 0:
		l.add_theme_constant_override("outline_size", outline)
		l.add_theme_color_override("font_outline_color", outline_col)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.55))
	l.add_theme_constant_override("shadow_offset_x", 3)
	l.add_theme_constant_override("shadow_offset_y", 4)
	return l

## A brush button: red (primary), black or cream stroke behind marker text.
static func button(t: String, kind: String = "black", sz: int = 34, min_size := Vector2(300, 74)) -> Button:
	var b := Button.new()
	b.text = t
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = min_size
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.add_theme_font_override("font", F_BRUSH)
	b.add_theme_font_size_override("font_size", sz)
	var fg := INK if kind == "cream" else CREAM
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		b.add_theme_color_override(c, fg)
	b.add_theme_color_override("font_outline_color", fg)
	b.add_theme_constant_override("outline_size", 2)       # a touch bolder
	b.add_theme_stylebox_override("normal", stroke_box(kind, 40, 60, 8))
	b.add_theme_stylebox_override("hover", stroke_box(kind, 40, 60, 8, Color(1.12, 1.12, 1.12)))
	b.add_theme_stylebox_override("pressed", stroke_box(kind, 46, 54, 8, Color(1.3, 1.25, 1.25)))
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	b.pivot_offset = min_size * 0.5
	b.button_down.connect(func(): b.scale = Vector2(0.96, 0.96))
	b.button_up.connect(func(): b.scale = Vector2.ONE)
	return b

## Sprite-like texture rect (for strokes, splatter, bursts) that ignores the mouse.
static func tex(t: Texture2D, pos: Vector2, sz: Vector2, rot_deg: float = 0.0, col := Color.WHITE) -> TextureRect:
	var r := TextureRect.new()
	r.texture = t
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_SCALE
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.position = pos
	r.size = sz
	r.pivot_offset = sz * 0.5
	r.rotation_degrees = rot_deg
	r.modulate = col
	return r

## Number with thousands separators.
static func fmt(v: int) -> String:
	var s := str(absi(v))
	var out := ""
	while s.length() > 3:
		out = "," + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	return ("-" if v < 0 else "") + s + out
