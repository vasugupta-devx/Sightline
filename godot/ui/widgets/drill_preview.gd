class_name OTLDrillPreview
extends Control
## Tiny animated drill preview strip shown inside each Play Hub drill card.
##
## Resting state is a dim static frame (zero per-frame cost). When the card is hovered or
## focused the owner calls [method set_playing] and the strip loops a short schematic of the
## drill's aim family, keyed by the drill's `axis` (and a few archetype hints):
##   flick      - reticle snaps between two targets, ring pulse on arrival (precision, switching…)
##   tracking   - reticle trails an oscillating target with lag
##   peek       - target swings out of cover, reticle snaps, target returns
##   recoil     - reticle climbs, then resets cleanly to the head line
## Purely decorative; mouse-filter IGNORE so it never steals hover from the card overlay.

const Tokens = preload("res://ui/theme/tokens.gd")

const CYCLE_S := 2.4
const FLICK_AXES: Array[String] = ["precision", "switching", "accuracy", "angle_clearing", "explosive", "movement"]
const PEEK_AXES: Array[String] = ["reaction", "counter_strafe"]
const RECOIL_AXES: Array[String] = ["recoil_reset", "tap_cadence"]

var axis: String = "precision"
var archetype: String = ""

var _playing: bool = false
var _t: float = 0.62


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(120.0, 42.0)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	set_process(false)
	queue_redraw()


## Set the drill family. Keeps the resting frame when not playing.
func configure(axis_key: String, archetype_key: String = "") -> void:
	axis = axis_key
	archetype = archetype_key
	queue_redraw()


## Start / stop the loop. Stopping resets to a representative resting frame.
func set_playing(on: bool) -> void:
	if _playing == on:
		return
	_playing = on
	if not on:
		_t = 0.62
	set_process(on)
	queue_redraw()


func _process(delta: float) -> void:
	_t = fmod(_t + delta, CYCLE_S)
	queue_redraw()


func _family() -> String:
	if RECOIL_AXES.has(axis):
		return "recoil"
	if PEEK_AXES.has(axis):
		return "peek"
	if axis == "tracking":
		return "tracking"
	return "flick"


func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	if w <= 4.0 or h <= 8.0:
		return
	var strip := Rect2(0.0, 0.0, w, h)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Tokens.SURFACE_1.lerp(Tokens.SURFACE_2, 0.6)
	sb.border_color = Tokens.BORDER
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.corner_detail = 6
	sb.anti_aliasing = true
	draw_style_box(sb, strip)

	var centre: Vector2 = Vector2(w * 0.5, h * 0.5)
	var dim: float = 1.0 if _playing else 0.55
	var p: float = clampf(_t / CYCLE_S, 0.0, 1.0)

	# Floor hairline
	draw_line(Vector2(8.0, h - 7.0), Vector2(w - 8.0, h - 7.0), Tokens.with_alpha(Tokens.BORDER, dim), 1.0)

	# Scanline sweep so the strip reads as "playing" even between beat moments
	if _playing:
		var sx: float = 8.0 + (w - 16.0) * p
		draw_line(Vector2(sx, 4.0), Vector2(sx, h - 7.0), Tokens.with_alpha(Tokens.ACCENT_2, 0.16), 1.5, true)

	match _family():
		"recoil":
			_draw_recoil(centre, p, dim)
		"peek":
			_draw_peek(centre, p, dim)
		"tracking":
			_draw_tracking(centre, p, dim)
		_:
			_draw_flick(centre, p, dim)


func _draw_reticle(pos: Vector2, dim: float, hot: bool = false) -> void:
	var col: Color = Tokens.ACCENT if hot else Tokens.TEXT
	col.a = 0.95 * dim
	var gap: float = 2.5
	var ln: float = 4.5
	draw_line(pos + Vector2(-gap - ln, 0.0), pos + Vector2(-gap, 0.0), col, 1.6, true)
	draw_line(pos + Vector2(gap, 0.0), pos + Vector2(gap + ln, 0.0), col, 1.6, true)
	draw_line(pos + Vector2(0.0, -gap - ln), pos + Vector2(0.0, -gap), col, 1.6, true)
	draw_line(pos + Vector2(0.0, gap), pos + Vector2(0.0, gap + ln), col, 1.6, true)
	draw_circle(pos, 1.3, col)


func _draw_target(pos: Vector2, radius: float, dim: float, head: bool = true, fade: float = 1.0) -> void:
	var body: Color = Tokens.with_alpha(Tokens.ACCENT_2, 0.9 * dim * fade)
	draw_arc(pos, radius, 0.0, TAU, 24, body, 1.8, true)
	draw_circle(pos, maxf(1.5, radius * 0.32), body)
	if head:
		draw_circle(pos + Vector2(0.0, -radius - 2.5), maxf(1.6, radius * 0.36), Tokens.with_alpha(Tokens.TEXT, 0.8 * dim * fade))


func _draw_ring_pulse(pos: Vector2, radius: float, strength: float, dim: float) -> void:
	if strength <= 0.01:
		return
	draw_arc(pos, radius + 8.0 * (1.0 - strength), 0.0, TAU, 24, Tokens.with_alpha(Tokens.ACCENT, strength * dim), 2.0, true)


func _ease(x: float) -> float:
	var v: float = clampf(x, 0.0, 1.0)
	return 1.0 - (1.0 - v) * (1.0 - v)


func _draw_flick(centre: Vector2, p: float, dim: float) -> void:
	# Two halves: target A (left) then target B (right); reticle snaps then holds.
	var half: float = p * 2.0
	var leg: int = int(floor(half))
	var lp: float = half - float(leg)
	var span: float = minf(64.0, size.x * 0.24)
	var a: Vector2 = centre + Vector2(-span, 0.0)
	var b: Vector2 = centre + Vector2(span, 0.0)
	var from_pos: Vector2 = a if leg == 0 else b
	var to_pos: Vector2 = b if leg == 0 else a
	# Spawn pop on the first 10% of each leg
	var pop: float = clampf(lp / 0.1, 0.0, 1.0)
	_draw_target(from_pos, 6.5 * _ease(pop), dim)
	# Reticle moves during lp 0.10..0.36, then holds on target
	var move_t: float = _ease((lp - 0.10) / 0.26)
	var ret: Vector2 = from_pos.lerp(to_pos, move_t)
	_draw_reticle(ret, dim, move_t >= 0.999)
	# Arrival pulse and hit marker
	var hit_t: float = clampf((lp - 0.36) / 0.30, 0.0, 1.0)
	_draw_ring_pulse(to_pos, 7.0, 1.0 - hit_t, dim)
	if lp >= 0.36 and lp < 0.50:
		var k: float = (lp - 0.36) / 0.14
		var c: Color = Tokens.with_alpha(Tokens.ACCENT, (1.0 - k) * dim)
		for d in [Vector2(1, 1), Vector2(1, -1), Vector2(-1, 1), Vector2(-1, -1)]:
			draw_line(to_pos + d.normalized() * 5.0, to_pos + d.normalized() * 11.0, c, 1.8, true)


func _draw_tracking(centre: Vector2, p: float, dim: float) -> void:
	var span: float = minf(58.0, size.x * 0.22)
	var phase: float = p * TAU * 2.0
	var tx: float = centre.x + span * sin(phase)
	# Reticle trails the target with a fixed lag so the player reads "lead / catch up".
	var rx: float = centre.x + span * sin(phase - 0.85)
	var tpos := Vector2(tx, centre.y)
	var rpos := Vector2(rx, centre.y + 1.0)
	# Motion path hints
	draw_line(Vector2(centre.x - span, centre.y), Vector2(centre.x + span, centre.y), Tokens.with_alpha(Tokens.BORDER, dim * 0.8), 1.0)
	_draw_target(tpos, 6.0, dim)
	var near: bool = absf(tx - rx) < 8.0
	_draw_reticle(rpos, dim, near)
	if near:
		draw_arc(tpos, 10.5, 0.0, TAU, 24, Tokens.with_alpha(Tokens.GOOD, 0.55 * dim), 1.6, true)


func _draw_peek(centre: Vector2, p: float, dim: float) -> void:
	# Target swings out from a cover block on the left, holds, then tucks back.
	var cover_x: float = 26.0 if size.x > 120.0 else 16.0
	var hold_x: float = minf(centre.x + 26.0, size.x - 34.0)
	var cover := Rect2(cover_x - 12.0, 5.0, 16.0, size.y - 10.0)
	draw_rect(cover, Tokens.with_alpha(Tokens.SURFACE_3, dim))
	var out_t: float = _ease((p - 0.04) / 0.22)
	var back_t: float = _ease((p - 0.66) / 0.20)
	var show_x: float = lerpf(cover_x + 6.0, hold_x, out_t * (1.0 - back_t))
	var exposed: bool = p >= 0.06 and p <= 0.86
	var fade: float = 1.0 if exposed else 0.0
	if fade > 0.0:
		_draw_target(Vector2(show_x, centre.y), 6.0, dim, true, fade)
	# Reticle pre-aims on the hold spot and snaps the moment the target clears cover.
	var snap: float = _ease((p - 0.22) / 0.10)
	var rpos: Vector2 = Vector2(hold_x, centre.y).lerp(Vector2(show_x, centre.y), snap)
	_draw_reticle(rpos, dim, exposed and snap > 0.5 and back_t < 0.05)
	if exposed and snap > 0.99 and back_t < 0.05:
		_draw_ring_pulse(Vector2(show_x, centre.y), 7.0, 1.0 - clampf((p - 0.32) / 0.28, 0.0, 1.0), dim)


func _draw_recoil(centre: Vector2, p: float, dim: float) -> void:
	# Reticle climbs with recoil, target sits on the head line, then a clean reset.
	var climb: float = 15.0 * _ease(p / 0.46)
	var reset_t: float = _ease((p - 0.62) / 0.16)
	var y_off: float = -climb * (1.0 - reset_t)
	var head := centre + Vector2(0.0, -15.0)
	# Faint vertical spray guide
	draw_line(centre, head, Tokens.with_alpha(Tokens.BORDER, dim * 0.9), 1.0)
	_draw_target(head, 5.5, dim)
	var rpos: Vector2 = centre + Vector2(0.0, y_off + 4.0)
	_draw_reticle(rpos, dim, reset_t > 0.99)
	if reset_t > 0.99:
		# Clean reset flash ring around the resting point
		var k: float = clampf((p - 0.78) / 0.22, 0.0, 1.0)
		draw_arc(centre + Vector2(0.0, 4.0), 11.0, 0.0, TAU, 24, Tokens.with_alpha(Tokens.GOOD, (1.0 - k) * 0.8 * dim), 1.8, true)
