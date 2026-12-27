class_name OTLSensCurvePlot
extends Control
## Predicted composite aim score vs. cm/360 (the optimizer's 25-point model curve).
##
## Ambers line = predicted score, vertical amber marker = recommended cm/360, grey marker =
## current cm/360. X spans the curve's cm/360 range; Y is 0..100.

const Tokens = preload("res://ui/theme/tokens.gd")

var _points: Array = []
var _current_cm360: float = 0.0
var _rec_cm360: float = 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(280.0, 168.0)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	queue_redraw()


## points: [{cm360, sens, delta_pct, score}] from `report.curve`.
func set_curve(points: Array, current_cm360: float, rec_cm360: float) -> void:
	_points = points
	_current_cm360 = current_cm360
	_rec_cm360 = rec_cm360
	queue_redraw()


func clear() -> void:
	_points = []
	queue_redraw()


func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	if w <= 60.0 or h <= 50.0:
		return
	var r := Rect2(40.0, 12.0, w - 52.0, h - 34.0)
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

	if _points.size() < 2:
		draw_string(small, Vector2(r.position.x, r.position.y + r.size.y * 0.5), "Score curve appears once the optimizer has data.", HORIZONTAL_ALIGNMENT_CENTER, r.size.x, Tokens.TYPE_XS, Tokens.TEXT_MUTED)
		return

	var c_min: float = float((_points[0] as Dictionary).get("cm360", 0.0))
	var c_max: float = float((_points[_points.size() - 1] as Dictionary).get("cm360", 1.0))
	if c_max - c_min < 1e-6:
		c_max = c_min + 1.0
	for p in _points:
		var c: float = float((p as Dictionary).get("cm360", 0.0))
		c_min = minf(c_min, c)
		c_max = maxf(c_max, c)

	# Horizontal grid at 0 / 50 / 100
	for k in [0.0, 50.0, 100.0]:
		var gy: float = r.end.y - (k / 100.0) * r.size.y
		draw_line(Vector2(r.position.x + 1.0, gy), Vector2(r.end.x - 1.0, gy), Tokens.with_alpha(Tokens.BORDER, 0.7), 1.0)
		draw_string(mono, Vector2(0.0, gy + 4.0), "%d" % int(k), HORIZONTAL_ALIGNMENT_RIGHT, 34.0, Tokens.TYPE_XS, Tokens.TEXT_MUTED)

	var poly := PackedVector2Array()
	for entry in _points:
		var pd: Dictionary = entry as Dictionary
		var cm: float = float(pd.get("cm360", 0.0))
		var sc: float = clampf(float(pd.get("score", 0.0)), 0.0, 100.0)
		var px: float = r.position.x + ((cm - c_min) / (c_max - c_min)) * r.size.x
		var py: float = r.end.y - (sc / 100.0) * r.size.y
		poly.append(Vector2(clampf(px, r.position.x + 1.0, r.end.x - 1.0), clampf(py, r.position.y + 1.0, r.end.y - 1.0)))

	# Soft area under the curve
	if poly.size() >= 2:
		var fill := PackedVector2Array(poly)
		fill.append(Vector2(poly[poly.size() - 1].x, r.end.y - 1.0))
		fill.append(Vector2(poly[0].x, r.end.y - 1.0))
		draw_colored_polygon(fill, Tokens.with_alpha(Tokens.ACCENT, 0.10))
		draw_polyline(poly, Tokens.with_alpha(Tokens.ACCENT_2, 0.95), 2.4, true)

	# Current + recommended markers
	_draw_marker(r, c_min, c_max, _current_cm360, Tokens.TEXT_MUTED, "now", false, small, mono)
	_draw_marker(r, c_min, c_max, _rec_cm360, Tokens.ACCENT, "rec", true, small, mono)

	# X labels
	draw_string(mono, Vector2(r.position.x, r.end.y + 16.0), "%.1f" % c_min, HORIZONTAL_ALIGNMENT_LEFT, 60.0, Tokens.TYPE_XS, Tokens.TEXT_MUTED)
	draw_string(mono, Vector2(r.end.x - 60.0, r.end.y + 16.0), "%.1f cm/360" % c_max, HORIZONTAL_ALIGNMENT_RIGHT, 60.0, Tokens.TYPE_XS, Tokens.TEXT_MUTED)


func _draw_marker(r: Rect2, c_min: float, c_max: float, cm: float, col: Color, tag: String, solid: bool, small: Font, mono: Font) -> void:
	if cm <= 0.0:
		return
	var t: float = clampf((cm - c_min) / (c_max - c_min), 0.0, 1.0)
	var x: float = r.position.x + t * r.size.x
	x = clampf(x, r.position.x + 2.0, r.end.x - 2.0)
	if solid:
		draw_line(Vector2(x, r.position.y + 1.0), Vector2(x, r.end.y - 1.0), Tokens.with_alpha(col, 0.95), 2.0, true)
	else:
		draw_dashed_line(Vector2(x, r.position.y + 1.0), Vector2(x, r.end.y - 1.0), Tokens.with_alpha(col, 0.85), 1.5, 5.0)
	draw_string(mono, Vector2(x - 44.0, r.position.y + 13.0), tag, HORIZONTAL_ALIGNMENT_CENTER, 88.0, Tokens.TYPE_XS, col)
