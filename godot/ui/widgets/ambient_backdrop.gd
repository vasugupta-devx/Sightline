class_name OTLAmbientBackdrop
extends Control
## Ambient glass backdrop drawn behind the translucent shell: the theme's opaque base
## colour plus a few large, soft radial colour glows taken from the theme's accent
## colours. Widgets built on translucent SURFACE_* tokens sit on top of this, which is
## what gives the frosted "glassmorphism" look without any blur pass.
##
## The glows are drawn as stacked translucent circles (vector only, no textures): a
## GradientTexture2D would be generated on a worker thread and draw as a white
## placeholder on its first frame, which is exactly what a per-redraw texture looked like.

const Tokens = preload("res://ui/theme/tokens.gd")
## Number of stacked circles per glow (more = smoother falloff).
const GLOW_STEPS := 24


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	resized.connect(queue_redraw)


## Colours are read from OTLTokens at draw time, so a redraw (queue_redraw) after
## OTLTokens.set_theme() is enough to re-tint the backdrop.
func _draw() -> void:
	var s: Vector2 = size
	if s.x <= 0.0 or s.y <= 0.0:
		return
	draw_rect(Rect2(Vector2.ZERO, s), Tokens.BG, true)
	var span: float = maxf(s.x, s.y)
	# Accent glow top-right, secondary glow bottom-left, a faint warm bloom mid-left.
	_draw_glow(Vector2(s.x * 0.86, s.y * 0.05), span * 0.66, Tokens.ACCENT, 0.22)
	_draw_glow(Vector2(s.x * 0.08, s.y * 0.94), span * 0.72, Tokens.ACCENT_2, 0.18)
	_draw_glow(Vector2(s.x * 0.34, s.y * 0.52), span * 0.46, Tokens.ACCENT, 0.07)


## Soft radial glow: circles from the outside in, each with the alpha that lifts the
## accumulated opacity of everything already drawn beneath it to the target falloff
## T(r) = strength * (1 - r / radius)^2.
func _draw_glow(center: Vector2, radius: float, tint: Color, strength: float) -> void:
	if radius <= 1.0 or strength <= 0.0:
		return
	var prev_t: float = 0.0  # T(k+1): accumulated target of the larger circles already drawn
	for k in range(GLOW_STEPS, 0, -1):
		var x: float = float(k) / float(GLOW_STEPS)
		var target: float = strength * (1.0 - x) * (1.0 - x)
		var alpha: float = 1.0 - (1.0 - target) / (1.0 - prev_t)
		prev_t = target
		if alpha > 0.0005:
			draw_circle(center, radius * x, Color(tint.r, tint.g, tint.b, alpha))
