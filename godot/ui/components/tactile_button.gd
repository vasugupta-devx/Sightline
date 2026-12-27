class_name OTLTactileButton
extends Button
## Tactile action button for primary, secondary and ghost actions across the shell.
##
## Keeps the regular Button API (text, pressed, disabled, focus, theme variations) and
## layers physical feedback on top: hovering lifts the button slightly, pressing
## squashes it to 96 % around its centre, and primary buttons grow a soft glow that
## shifts toward the cyan secondary accent while hovered. All motion is skipped while
## [member OTLTokens.motion_enabled] is false (an aim drill is running).

const Tokens = preload("res://ui/theme/tokens.gd")

const VARIANT_PRIMARY := "primary"
const VARIANT_SECONDARY := "secondary"
const VARIANT_GHOST := "ghost"
const HOVER_SCALE := 1.03
const PRESS_SCALE := 0.96
const TWEEN_S := 0.12

## "primary" (amber call-to-action), "secondary" (glass button) or "ghost" (tertiary).
var variant: String = VARIANT_SECONDARY:
	set(value):
		variant = _normalize_variant(value)
		_apply_variant()

var _tween: Tween = null
var _hovered: bool = false
var _held: bool = false


func _init() -> void:
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	focus_mode = Control.FOCUS_ALL
	_apply_variant()


func _ready() -> void:
	_update_pivot()
	mouse_entered.connect(_on_mouse_entered)
	mouse_exited.connect(_on_mouse_exited)
	button_down.connect(_on_button_down)
	button_up.connect(_on_button_up)


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_update_pivot()


static func _normalize_variant(value: String) -> String:
	var v: String = value.strip_edges().to_lower()
	if v == VARIANT_PRIMARY or v == VARIANT_GHOST:
		return v
	return VARIANT_SECONDARY


func _apply_variant() -> void:
	match variant:
		VARIANT_PRIMARY:
			theme_type_variation = &"PrimaryButton"
			_apply_primary_glow()
		VARIANT_GHOST:
			theme_type_variation = &"GhostButton"
			_clear_primary_glow()
		_:
			theme_type_variation = &""
			_clear_primary_glow()


## Primary buttons always carry a faint accent glow and swap it for a cyan-tinted rim
## plus wider halo on hover; pressed pulls the glow back in.
func _apply_primary_glow() -> void:
	add_theme_stylebox_override("normal", _glow_box(
		Tokens.ACCENT, Tokens.mix(Tokens.ACCENT, Tokens.TEXT, 0.25),
		Tokens.with_alpha(Tokens.ACCENT, 0.28), 8, 3.0))
	add_theme_stylebox_override("hover", _glow_box(
		Tokens.mix(Tokens.ACCENT, Tokens.TEXT, 0.16),
		Tokens.mix(Tokens.ACCENT, Tokens.ACCENT_2, 0.65),
		Tokens.with_alpha(Tokens.ACCENT_2, 0.52), 14, 4.0))
	add_theme_stylebox_override("pressed", _glow_box(
		Tokens.mix(Tokens.ACCENT, Tokens.BG, 0.18), Tokens.ACCENT,
		Tokens.with_alpha(Tokens.ACCENT, 0.34), 4, 1.0))


func _clear_primary_glow() -> void:
	for key in ["normal", "hover", "pressed"]:
		if has_theme_stylebox_override(key):
			remove_theme_stylebox_override(key)


static func _glow_box(bg: Color, border: Color, glow: Color, glow_size: int, glow_y: float) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(Tokens.RADIUS_MD)
	sb.corner_detail = 8
	sb.anti_aliasing = true
	sb.content_margin_left = 18.0
	sb.content_margin_right = 18.0
	sb.content_margin_top = 10.0
	sb.content_margin_bottom = 10.0
	sb.shadow_color = glow
	sb.shadow_size = glow_size
	sb.shadow_offset = Vector2(0.0, glow_y)
	return sb


func _update_pivot() -> void:
	pivot_offset = size * 0.5


func _on_mouse_entered() -> void:
	_hovered = true
	if not _held:
		_animate_scale(HOVER_SCALE)


func _on_mouse_exited() -> void:
	_hovered = false
	if not _held:
		_animate_scale(1.0)


func _on_button_down() -> void:
	_held = true
	_animate_scale(PRESS_SCALE)


func _on_button_up() -> void:
	_held = false
	_animate_scale(HOVER_SCALE if _hovered else 1.0)


func _animate_scale(target: float) -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = null
	if not Tokens.motion_enabled or not is_inside_tree():
		scale = Vector2(target, target)
		return
	_tween = create_tween()
	_tween.tween_property(self, "scale", Vector2(target, target), TWEEN_S) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
