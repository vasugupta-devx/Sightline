class_name OTLStatBar
extends Control
## Labelled horizontal meter with an animated, ease-out cubic fill.
## Drawn manually (no textures): title + value on the first row, rounded track below.

const Tokens = preload("res://ui/theme/tokens.gd")

var title: String = ""
var color: Color = Color("ffb020")
var value_text_override: String = ""
var marker01: float = -1.0
var marker_color: Color = Color("e8ecf2")
var disabled: bool = false
var disabled_text: String = "No data"

var _from: float = 0.0
var _to: float = 0.0
var _t: float = 1.0
var _duration_s: float = float(Tokens.DUR_BASE_MS) / 1000.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(160.0, 40.0)
	if _t >= 1.0:
		set_process(false)
	queue_redraw()


## Configure title, target value (0..1) and fill colour. Animates from zero.
func setup(title_text: String, value01: float, bar_color: Color) -> void:
	title = title_text
	color = bar_color
	disabled = false
	value_text_override = ""
	_from = _display_value() if _to > 0.0 else 0.0
	if is_equal_approx(_from, clampf(value01, 0.0, 1.0)):
		_from = clampf(value01, 0.0, 1.0)
		_to = _from
		_t = 1.0
		set_process(false)
	else:
		_to = clampf(value01, 0.0, 1.0)
		_t = 0.0
		set_process(true)
	custom_minimum_size = Vector2(160.0, 40.0)
	queue_redraw()


## Animate to a new 0..1 value from wherever the fill currently sits.
func set_value(value01: float) -> void:
	var target: float = clampf(value01, 0.0, 1.0)
	if disabled:
		disabled = false
	if is_equal_approx(target, _to):
		return
	_from = _display_value()
	_to = target
	_t = 0.0
	set_process(true)
	queue_redraw()


## Show a muted "unavailable" track instead of a value.
func set_disabled(reason: String = "No data") -> void:
	disabled = true
	disabled_text = reason
	value_text_override = ""
	_to = 0.0
	_t = 1.0
	set_process(false)
	queue_redraw()


## Override the right-hand text (e.g. "1.2% (limit 3%)"). Empty string restores auto "%".
func set_value_text(text: String) -> void:
	value_text_override = text
	queue_redraw()


## Draw a vertical threshold tick at [param value01] (0..1). Pass a negative value to hide it.
func set_marker(value01: float, tick_color: Color = Color("e8ecf2")) -> void:
	marker01 = value01
	marker_color = tick_color
	queue_redraw()


func _display_value() -> float:
	return lerpf(_from, _to, Tokens.ease_out_cubic(_t))


func _process(delta: float) -> void:
	if _t >= 1.0:
		set_process(false)
		return
	_t = minf(1.0, _t + delta / maxf(0.001, _duration_s))
	queue_redraw()
	if _t >= 1.0:
		set_process(false)


func _bar_style(fill_color: Color, radius: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill_color
	sb.set_corner_radius_all(radius)
	sb.corner_detail = 6
	sb.anti_aliasing = true
	return sb


func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	if w <= 0.0 or h <= 0.0:
		return

	var value: float = clampf(_display_value(), 0.0, 1.0)
	var title_font: Font = Tokens.font(Tokens.TYPE_SM, false)
	var value_font: Font = Tokens.mono(Tokens.TYPE_SM)
	var title_color: Color = Tokens.with_alpha(Tokens.TEXT_MUTED, 0.6) if disabled else Tokens.TEXT
	var value_color: Color = Tokens.TEXT_MUTED if disabled else color

	var right_text: String = ""
	if disabled:
		right_text = disabled_text
	elif value_text_override != "":
		right_text = value_text_override
	else:
		right_text = "%d%%" % int(round(value * 100.0))

	var base_y: float = 14.0
	var text_width: float = maxf(0.0, w - 92.0)
	draw_string(title_font, Vector2(0.0, base_y), title, HORIZONTAL_ALIGNMENT_LEFT, text_width, Tokens.TYPE_SM, title_color)
	draw_string(value_font, Vector2(0.0, base_y), right_text, HORIZONTAL_ALIGNMENT_RIGHT, w, Tokens.TYPE_SM, value_color)

	var track_h: float = 8.0
	var track_y: float = minf(maxf(base_y + 9.0, 24.0), maxf(24.0, h - track_h - 4.0))
	var track_rect := Rect2(0.0, track_y, w, track_h)
	draw_style_box(_bar_style(Tokens.SURFACE_3, 4), track_rect)

	if not disabled and value > 0.0005:
		var fill_w: float = clampf(w * value, minf(8.0, w), w)
		draw_style_box(_bar_style(color, 4), Rect2(0.0, track_y, fill_w, track_h))

	if marker01 >= 0.0 and marker01 <= 1.0:
		var mx: float = clampf(marker01 * w, 1.0, w - 1.0)
		draw_line(Vector2(mx, track_y - 3.0), Vector2(mx, track_y + track_h + 3.0), marker_color, 2.0, true)
