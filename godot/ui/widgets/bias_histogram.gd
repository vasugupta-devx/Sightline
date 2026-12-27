class_name OTLBiasHistogram
extends Control
## Overshoot-bias histogram from the ML Sens Optimizer (`report.histogram`).
## Left of zero = undershoot (cyan), right = overshoot (amber); the white tick is the mean.

const Tokens = preload("res://ui/theme/tokens.gd")

var _hist: Dictionary = {}


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(280.0, 168.0)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	queue_redraw()


## hist: {lo_deg, hi_deg, bin_deg, bins[], under, centred, over, mean_deg, samples}
func set_histogram(hist: Dictionary) -> void:
	_hist = hist
	queue_redraw()


func clear() -> void:
	_hist = {}
	queue_redraw()


func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	if w <= 60.0 or h <= 50.0:
		return
	var r := Rect2(34.0, 12.0, w - 46.0, h - 46.0)
	var small: Font = Tokens.font(Tokens.TYPE_XS, false)
	var mono: Font = Tokens.mono(Tokens.TYPE_XS)

	var bg := StyleBoxFlat.new()
	bg.bg_color = Tokens.SURFACE_1
	bg.border_color = Tokens.BORDER
	bg.set_border_width_all(1)
	bg.set_corner_radius_all(8)
	bg.corner_detail = 6
	bg.anti_aliasing = true
	draw_style_box(bg, r)

	var bins_value: Variant = _hist.get("bins", [])
	var samples: int = int(_hist.get("samples", 0))
	if not (bins_value is Array) or (bins_value as Array).is_empty() or samples <= 0:
		draw_string(small, Vector2(r.position.x, r.position.y + r.size.y * 0.5), "No signed overshoot samples yet — hit targets to fill the histogram.", HORIZONTAL_ALIGNMENT_CENTER, r.size.x, Tokens.TYPE_XS, Tokens.TEXT_MUTED)
		return
	var bins: Array = bins_value as Array
	var lo: float = float(_hist.get("lo_deg", -3.0))
	var hi: float = float(_hist.get("hi_deg", 3.0))
	var bin_deg: float = float(_hist.get("bin_deg", 0.5))
	var n: int = bins.size()
	var max_count: int = 0
	for b in bins:
		max_count = maxi(max_count, int(b))
	if max_count <= 0:
		max_count = 1

	var gap: float = 2.0
	var bar_w: float = (r.size.x - gap * float(n + 1)) / float(n)
	for i in range(n):
		var count: int = int(bins[i])
		var centre_deg: float = lo + (float(i) + 0.5) * bin_deg
		var bh: float = (float(count) / float(max_count)) * (r.size.y - 6.0)
		var bx: float = r.position.x + gap + float(i) * (bar_w + gap)
		var by: float = r.end.y - maxf(bh, 1.0)
		var col: Color = Tokens.SURFACE_3
		if centre_deg < -1e-6:
			col = Tokens.ACCENT_2
		elif centre_deg > 1e-6:
			col = Tokens.ACCENT
		draw_rect(Rect2(bx, by, bar_w, maxf(bh, 1.0)), Tokens.with_alpha(col, 0.9 if count > 0 else 0.25))
		if count > 0:
			draw_string(mono, Vector2(bx - 4.0, by - 3.0), "%d" % count, HORIZONTAL_ALIGNMENT_CENTER, bar_w + 8.0, Tokens.TYPE_XS - 2, Tokens.TEXT_MUTED)

	# Zero line (if zero falls inside the range)
	if lo < 0.0 and hi > 0.0:
		var zt: float = (0.0 - lo) / (hi - lo)
		var zx: float = r.position.x + zt * r.size.x
		draw_line(Vector2(zx, r.position.y + 1.0), Vector2(zx, r.end.y - 1.0), Tokens.with_alpha(Tokens.TEXT_MUTED, 0.8), 1.5, true)

	# Mean marker
	var mean_deg: float = float(_hist.get("mean_deg", 0.0))
	var mt: float = clampf((mean_deg - lo) / (hi - lo), 0.0, 1.0)
	var mx: float = r.position.x + mt * r.size.x
	draw_line(Vector2(mx, r.position.y + 2.0), Vector2(mx, r.end.y - 1.0), Tokens.TEXT, 2.0, true)
	draw_colored_polygon(PackedVector2Array([Vector2(mx - 5.0, r.end.y + 1.0), Vector2(mx + 5.0, r.end.y + 1.0), Vector2(mx, r.end.y - 6.0)]), Tokens.TEXT)

	# Labels
	draw_string(mono, Vector2(r.position.x, r.end.y + 26.0), "%+.1f° under" % minf(lo, 0.0), HORIZONTAL_ALIGNMENT_LEFT, 90.0, Tokens.TYPE_XS, Tokens.ACCENT_2)
	draw_string(mono, Vector2(r.end.x - 90.0, r.end.y + 26.0), "%+.1f° over" % maxf(hi, 0.0), HORIZONTAL_ALIGNMENT_RIGHT, 90.0, Tokens.TYPE_XS, Tokens.ACCENT)
	var foot: String = "mean %s%.2f°  ·  %d samples" % ["+" if mean_deg >= 0.0 else "−", absf(mean_deg), samples]
	draw_string(mono, Vector2(r.position.x, r.end.y + 26.0), foot, HORIZONTAL_ALIGNMENT_CENTER, r.size.x, Tokens.TYPE_XS, Tokens.TEXT_MUTED)
