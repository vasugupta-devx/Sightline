class_name OTLSquashToggle
extends Button
## Squash-and-stretch pill switch for on/off settings (replaces the stock CheckButton).
##
## It is still a toggle Button - toggle_mode, text, button_pressed, toggled, focus and
## set_pressed_no_signal all behave as usual - but the switch is drawn by hand: a pill
## track with a thumb that stretches as it travels and settles back with a soft
## overshoot, and a cyan glow that fades in when the switch is on. Hovering or
## focusing the row lights a faint glass plate behind the label.

const Tokens = preload("res://ui/theme/tokens.gd")
const ThemeBuilder = preload("res://ui/theme/theme_builder.gd")

const TRACK_W := 42.0
const TRACK_H := 24.0
const TRACK_LEFT := 2.0
const THUMB_R := 8.5
const THUMB_TRAVEL_STRETCH := 0.22
const TEXT_INDENT := 52.0
const FLIP_S := 0.24

var _thumb_t: float = 0.0:
	set(value):
		_thumb_t = value
		queue_redraw()
var _hover_t: float = 0.0:
	set(value):
		_hover_t = value
		queue_redraw()
var _thumb_tween: Tween = null
var _hover_tween: Tween = null


func _init() -> void:
	toggle_mode = true
	flat = true
	focus_mode = Control.FOCUS_ALL
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	alignment = HORIZONTAL_ALIGNMENT_LEFT
	add_theme_font_override("font", Tokens.semibold(Tokens.TYPE_SM))
	add_theme_font_size_override("font_size", Tokens.TYPE_SM)
	for key in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		add_theme_color_override(key, Tokens.TEXT)
	add_theme_color_override("font_disabled_color", Tokens.TEXT_MUTED)
	add_theme_constant_override("outline_size", 0)
	# Left inset reserves room for the drawn switch; this is only used for text layout
	# and minimum size (flat Buttons do not paint styleboxes).
	var box: StyleBoxEmpty = StyleBoxEmpty.new()
	box.content_margin_left = TEXT_INDENT
	box.content_margin_right = 10.0
	box.content_margin_top = 6.0
	box.content_margin_bottom = 6.0
	for key in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		add_theme_stylebox_override(key, box)
	add_theme_stylebox_override("focus", ThemeBuilder._focus_box(Tokens.ACCENT_2, Tokens.RADIUS_SM))
	toggled.connect(_on_toggled)


func _ready() -> void:
	_thumb_t = 1.0 if button_pressed else 0.0
	mouse_entered.connect(_on_hover_changed.bind(true))
	mouse_exited.connect(_on_hover_changed.bind(false))
	focus_entered.connect(_on_hover_changed.bind(true))
	focus_exited.connect(_on_hover_changed.bind(false))
	resized.connect(queue_redraw)
	queue_redraw()


## Set the switch state programmatically without emitting toggled (wraps
## BaseButton.set_pressed_no_signal so the drawn thumb follows). [param animate]
## slides the thumb with the usual overshoot; false snaps it to rest.
func set_on(on: bool, animate: bool = false) -> void:
	if _thumb_tween != null and _thumb_tween.is_valid():
		_thumb_tween.kill()
	_thumb_tween = null
	super.set_pressed_no_signal(on)
	if animate and Tokens.motion_enabled and is_inside_tree():
		_thumb_tween = create_tween()
		_thumb_tween.tween_property(self, "_thumb_t", 1.0 if on else 0.0, FLIP_S) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	else:
		_thumb_t = 1.0 if on else 0.0


func _on_toggled(on: bool) -> void:
	if _thumb_tween != null and _thumb_tween.is_valid():
		_thumb_tween.kill()
	_thumb_tween = null
	var target: float = 1.0 if on else 0.0
	if not Tokens.motion_enabled or not is_inside_tree():
		_thumb_t = target
		return
	_thumb_tween = create_tween()
	_thumb_tween.tween_property(self, "_thumb_t", target, FLIP_S) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	queue_redraw()


func _on_hover_changed(hot: bool) -> void:
	var target: float = 1.0 if hot else 0.0
	if _hover_tween != null and _hover_tween.is_valid():
		_hover_tween.kill()
	_hover_tween = null
	if not Tokens.motion_enabled or not is_inside_tree():
		_hover_t = target
		return
	_hover_tween = create_tween()
	_hover_tween.tween_property(self, "_hover_t", target, Tokens.DUR_FAST_MS / 1000.0) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)


func _draw() -> void:
	var t: float = clampf(_thumb_t, -0.25, 1.25)
	var on: float = clampf(t, 0.0, 1.0)
	var track := Rect2(TRACK_LEFT, (size.y - TRACK_H) * 0.5, TRACK_W, TRACK_H)

	# Hover / focus plate behind the whole row.
	if _hover_t > 0.01 and not disabled:
		var plate := StyleBoxFlat.new()
		plate.bg_color = Tokens.with_alpha(Tokens.SURFACE_2, 0.75 * _hover_t)
		plate.set_corner_radius_all(Tokens.RADIUS_MD)
		plate.corner_detail = 8
		plate.anti_aliasing = true
		draw_style_box(plate, Rect2(0.0, 3.0, size.x, maxf(8.0, size.y - 6.0)))

	# Pill track: glass when off, cyan fill + glow when on.
	var sb := StyleBoxFlat.new()
	var off_fill: Color = Tokens.mix(Tokens.SURFACE_3, Tokens.BG, 0.18)
	var on_fill: Color = Tokens.ACCENT_2 if not disabled else Tokens.mix(Tokens.ACCENT_2, Tokens.SURFACE_3, 0.5)
	sb.bg_color = off_fill.lerp(on_fill, on)
	var edge_off: Color = Tokens.BORDER_STRONG
	var edge_on: Color = Tokens.mix(Tokens.ACCENT_2, Tokens.TEXT, 0.35)
	sb.border_color = edge_off.lerp(edge_on, on)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(int(TRACK_H * 0.5))
	sb.corner_detail = 10
	sb.anti_aliasing = true
	if on > 0.02 and not disabled:
		sb.shadow_color = Tokens.with_alpha(Tokens.ACCENT_2, 0.42 * on)
		sb.shadow_size = int(round(9.0 * on))
		sb.shadow_offset = Vector2.ZERO
	draw_style_box(sb, track)

	# Thumb: stretches along the travel direction while moving, dark on the lit track.
	var stretch: float = 1.0 + clampf(sin(_travel_phase() * PI), 0.0, 1.0) * THUMB_TRAVEL_STRETCH
	var cy: float = track.position.y + track.size.y * 0.5
	var x0: float = track.position.x + TRACK_H * 0.5
	var x1: float = track.position.x + track.size.x - TRACK_H * 0.5
	var cx: float = lerpf(x0, x1, t)
	var rx: float = (THUMB_R + 0.6 * _hover_t + 0.5 * on) * stretch
	var ry: float = THUMB_R + 0.6 * _hover_t + 0.5 * on
	var thumb := StyleBoxFlat.new()
	thumb.bg_color = Color("f4f7fb").lerp(Tokens.BG, 0.86 * on)
	thumb.set_corner_radius_all(int(ceilf(ry)))
	thumb.corner_detail = 10
	thumb.anti_aliasing = true
	thumb.shadow_color = Color(0.0, 0.0, 0.0, 0.30)
	thumb.shadow_size = 3
	thumb.shadow_offset = Vector2(0.0, 1.0)
	draw_style_box(thumb, Rect2(cx - rx, cy - ry, rx * 2.0, ry * 2.0))


## 0 at rest, 1 at the fastest point of the flip - used only to widen the thumb mid-flight.
func _travel_phase() -> float:
	var frac: float = absf(_thumb_t - roundf(_thumb_t))
	return clampf(1.0 - frac * 2.0, 0.0, 1.0)

