class_name OTLHeatmap
extends Control
## Custom-drawn overshoot heatmap.
##
## Scale runs from −3° (undershoot, cyan, left) through 0° (centre) to +3°
## (overshoot, amber, right). A marker shows `overshoot_bias_deg` from the session
## result; short ticks along the top of the bar show each shot's signed `overshoot_deg`
## (per-shot log from `DrillRunnerNode.shots_json()`). Drawn entirely with primitives.

const Tokens = preload("res://ui/theme/tokens.gd")

const LIMIT_DEG := 3.0

var bias_deg: float = 0.0
var has_data: bool = false
## Signed per-shot overshoot (degrees), same convention as `bias_deg` (+ = past the target).
var shot_overshoots: PackedFloat32Array = PackedFloat32Array()


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(280.0, 104.0)
	queue_redraw()


func set_bias(overshoot_bias_deg: float) -> void:
	bias_deg = overshoot_bias_deg
	has_data = true
	queue_redraw()


func set_shot_overshoots(values: PackedFloat32Array) -> void:
	shot_overshoots = values
	queue_redraw()


func clear() -> void:
	has_data = false
	bias_deg = 0.0
	shot_overshoots = PackedFloat32Array()
	queue_redraw()


func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	if w <= 0.0 or h <= 0.0:
		return

	var small_font: Font = Tokens.font(Tokens.TYPE_XS, false)
	var value_font: Font = Tokens.mono(Tokens.TYPE_SM)
	if not has_data:
		draw_string(small_font, Vector2(0.0, h * 0.5), "No overshoot data yet — finish a drill to see where your first shots land.", HORIZONTAL_ALIGNMENT_CENTER, w, Tokens.TYPE_XS, Tokens.TEXT_MUTED)
		return

	var pad: float = 12.0
	var bar_x: float = pad
	var bar_w: float = maxf(20.0, w - pad * 2.0)
	var bar_y: float = 32.0
	var bar_h: float = 26.0
	var mid_x: float = bar_x + bar_w * 0.5

	# Gradient bar: undershoot (cyan) -> neutral -> overshoot (amber)
	var segments: int = 64
	var seg_w: float = bar_w / float(segments)
	for i in range(segments):
		var t: float = (float(i) + 0.5) / float(segments)   # 0..1 left to right
		var signed_t: float = (t - 0.5) * 2.0                # -1..1
		var seg_color: Color
		if signed_t < 0.0:
			seg_color = Tokens.SURFACE_3.lerp(Tokens.ACCENT_2, absf(signed_t))
		else:
			seg_color = Tokens.SURFACE_3.lerp(Tokens.ACCENT, signed_t)
		draw_rect(Rect2(bar_x + seg_w * float(i), bar_y, seg_w + 0.75, bar_h), seg_color)

	# Rounded hairline frame over the gradient
	var frame := StyleBoxFlat.new()
	frame.bg_color = Color(0.0, 0.0, 0.0, 0.0)
	frame.border_color = Tokens.BORDER
	frame.set_border_width_all(1)
	frame.set_corner_radius_all(6)
	frame.corner_detail = 6
	frame.anti_aliasing = true
	draw_style_box(frame, Rect2(bar_x, bar_y, bar_w, bar_h))

	# Scale labels
	draw_string(small_font, Vector2(bar_x, 22.0), "−3° undershoot", HORIZONTAL_ALIGNMENT_LEFT, bar_w, Tokens.TYPE_XS, Tokens.ACCENT_2)
	draw_string(small_font, Vector2(bar_x, 22.0), "0°", HORIZONTAL_ALIGNMENT_CENTER, bar_w, Tokens.TYPE_XS, Tokens.TEXT_MUTED)
	draw_string(small_font, Vector2(bar_x, 22.0), "+3° overshoot", HORIZONTAL_ALIGNMENT_RIGHT, bar_w, Tokens.TYPE_XS, Tokens.ACCENT)

	# Per-shot ticks: every logged shot's signed overshoot as a short tick in the top half of the
	# bar (clamped to ±3°). Drawn under the centre tick and the mean/bias marker.
	for v in shot_overshoots:
		var clamped_shot: float = clampf(v, -LIMIT_DEG, LIMIT_DEG)
		var tick_x: float = clampf(mid_x + (clamped_shot / LIMIT_DEG) * (bar_w * 0.5), bar_x + 1.0, bar_x + bar_w - 1.0)
		var tick_color: Color = Tokens.TEXT_MUTED
		if v > 0.02:
			tick_color = Tokens.ACCENT
		elif v < -0.02:
			tick_color = Tokens.ACCENT_2
		draw_line(Vector2(tick_x, bar_y + 1.5), Vector2(tick_x, bar_y + bar_h * 0.45), Tokens.with_alpha(tick_color, 0.9), 1.5, true)

	# Centre tick (zero bias)
	draw_line(Vector2(mid_x, bar_y - 4.0), Vector2(mid_x, bar_y + bar_h + 4.0), Tokens.with_alpha(Tokens.TEXT, 0.55), 1.5, true)

	# Bias marker
	var clamped_bias: float = clampf(bias_deg, -LIMIT_DEG, LIMIT_DEG)
	var marker_x: float = mid_x + (clamped_bias / LIMIT_DEG) * (bar_w * 0.5)
	marker_x = clampf(marker_x, bar_x + 2.0, bar_x + bar_w - 2.0)
	draw_line(Vector2(marker_x, bar_y - 3.0), Vector2(marker_x, bar_y + bar_h + 3.0), Tokens.TEXT, 2.5, true)
	draw_colored_polygon(PackedVector2Array([
		Vector2(marker_x - 6.0, bar_y - 10.0),
		Vector2(marker_x + 6.0, bar_y - 10.0),
		Vector2(marker_x, bar_y - 1.0),
	]), Tokens.TEXT)

	# Readout
	var direction: String = "centred"
	var read_color: Color = Tokens.TEXT
	if bias_deg > 0.05:
		direction = "overshoot"
		read_color = Tokens.ACCENT
	elif bias_deg < -0.05:
		direction = "undershoot"
		read_color = Tokens.ACCENT_2
	var sign_text: String = "+" if bias_deg >= 0.0 else "−"
	var readout: String = "Bias %s%s°  ·  %s" % [sign_text, String.num(absf(bias_deg), 2), direction]
	draw_string(value_font, Vector2(bar_x, bar_y + bar_h + 24.0), readout, HORIZONTAL_ALIGNMENT_CENTER, bar_w, Tokens.TYPE_SM, read_color)
