class_name OTLSensHistoryPlot
extends Control
## Sensitivity tracking plot: one dot per logged drill at (recorded cm/360, score), joined in
## chronological order so players can see which sensitivity band scores best for them.

const Tokens = preload("res://ui/theme/tokens.gd")

var _points: Array = []


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(280.0, 150.0)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	queue_redraw()


## points: `report.history` entries [{cm360, score, recorded_sens, started_at_unix_ms, …}]
## (newest first, as emitted by the optimizer).
func set_history(points: Array) -> void:
	_points = []
	for entry in points:
		if entry is Dictionary:
			_points.append(entry)
	queue_redraw()


func clear() -> void:
	_points = []
	queue_redraw()


func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	if w <= 60.0 or h <= 50.0:
		return
	var r := Rect2(40.0, 12.0, w - 52.0, h - 30.0)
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

	var usable: Array = []
	for entry in _points:
		var p: Dictionary = entry as Dictionary
		var cm: float = float(p.get("cm360", 0.0))
		if cm > 0.0:
			usable.append(p)
	if usable.is_empty():
		draw_string(small, Vector2(r.position.x, r.position.y + r.size.y * 0.5), "Finish drills to plot score against your recorded cm/360.", HORIZONTAL_ALIGNMENT_CENTER, r.size.x, Tokens.TYPE_XS, Tokens.TEXT_MUTED)
		return

	var c_min: float = 1e9
	var c_max: float = -1e9
	var s_max: float = 1.0
	for entry in usable:
		var p: Dictionary = entry as Dictionary
		var cm: float = float(p.get("cm360", 0.0))
		c_min = minf(c_min, cm)
		c_max = maxf(c_max, cm)
		s_max = maxf(s_max, maxf(0.0, float(p.get("score", 0.0))))
	if c_max - c_min < 0.5:
		var mid: float = (c_max + c_min) * 0.5
		c_min = mid - 0.25
		c_max = mid + 0.25

	for k in [0.0, 0.5, 1.0]:
		var gy: float = r.end.y - k * r.size.y
		draw_line(Vector2(r.position.x + 1.0, gy), Vector2(r.end.x - 1.0, gy), Tokens.with_alpha(Tokens.BORDER, 0.7), 1.0)
		draw_string(mono, Vector2(0.0, gy + 4.0), "%d" % int(round(s_max * k)), HORIZONTAL_ALIGNMENT_RIGHT, 34.0, Tokens.TYPE_XS, Tokens.TEXT_MUTED)

	# Newest-first -> reverse for a chronological path.
	var line := PackedVector2Array()
	var dots: Array = []
	for i in range(usable.size() - 1, -1, -1):
		var p: Dictionary = usable[i] as Dictionary
		var cm: float = float(p.get("cm360", 0.0))
		var sc: float = clampf(float(p.get("score", 0.0)), 0.0, s_max)
		var px: float = r.position.x + ((cm - c_min) / (c_max - c_min)) * r.size.x
		var py: float = r.end.y - (sc / s_max) * r.size.y
		var pos := Vector2(clampf(px, r.position.x + 3.0, r.end.x - 3.0), clampf(py, r.position.y + 3.0, r.end.y - 3.0))
		line.append(pos)
		dots.append({"pos": pos, "recorded": bool(p.get("recorded_sens", false))})
	if line.size() >= 2:
		draw_polyline(line, Tokens.with_alpha(Tokens.ACCENT_2, 0.45), 1.6, true)
	for d in dots:
		var dd: Dictionary = d as Dictionary
		var pos2: Vector2 = dd["pos"] as Vector2
		var col: Color = Tokens.ACCENT_2 if bool(dd["recorded"]) else Tokens.TEXT_MUTED
		draw_circle(pos2, 4.6, Color(0.03, 0.04, 0.06, 0.85))
		draw_circle(pos2, 3.4, col)

	draw_string(mono, Vector2(r.position.x, r.end.y + 15.0), "%.1f" % c_min, HORIZONTAL_ALIGNMENT_LEFT, 60.0, Tokens.TYPE_XS, Tokens.TEXT_MUTED)
	draw_string(mono, Vector2(r.end.x - 70.0, r.end.y + 15.0), "%.1f cm/360" % c_max, HORIZONTAL_ALIGNMENT_RIGHT, 70.0, Tokens.TYPE_XS, Tokens.TEXT_MUTED)
	draw_string(small, Vector2(r.position.x + 6.0, r.position.y + 13.0), "score · cyan = recorded sens", HORIZONTAL_ALIGNMENT_LEFT, r.size.x - 12.0, Tokens.TYPE_XS, Tokens.with_alpha(Tokens.TEXT_MUTED, 0.85))
