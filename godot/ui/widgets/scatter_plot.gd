class_name OTLScatterPlot
extends Control
## Interactive 2D first-shot scatter plot for post-drill analytics.
##
## X axis = flick angle in degrees (`flick_deg`, how far the crosshair had to travel from the
## previous target / spawn pose). Y axis = signed `overshoot_deg` (+ = past the target,
## − = short of it). Dot colour encodes the outcome: amber = headshot, cyan = body hit,
## red = miss. Hovering a dot (within 12 px) shows reaction time, flick angle, error and
## signed overshoot. Drawn with primitives in [method _draw]; no assets.

signal hover_changed(info: Dictionary)

const Tokens = preload("res://ui/theme/tokens.gd")

const PAD_LEFT := 46.0
const PAD_RIGHT := 12.0
const PAD_TOP := 16.0
const PAD_BOTTOM := 26.0
const HOVER_RADIUS_PX := 12.0
const MAX_POINTS := 700

var _points: Array = []
var _hover_index: int = -1
var _mouse_pos: Vector2 = Vector2(-1.0, -1.0)
var _max_x: float = 12.0
var _y_lim: float = 3.0
var _plot_rect: Rect2 = Rect2()


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(300.0, 212.0)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mouse_exited.connect(_on_mouse_exited)


## Feed the per-shot log (`DrillRunnerNode.shots_json()` entries; see main.gd).
func set_shots(shots: Array) -> void:
	_points.clear()
	_hover_index = -1
	var max_x: float = 4.0
	var max_y: float = 1.0
	var stride: int = 1
	if shots.size() > MAX_POINTS:
		stride = int(ceil(float(shots.size()) / float(MAX_POINTS)))
	for i in range(0, shots.size()):
		if i % stride != 0:
			continue
		var entry: Variant = shots[i]
		if not (entry is Dictionary):
			continue
		var s: Dictionary = entry
		var x: float = _num(s.get("flick_deg", null))
		var y: float = _num(s.get("overshoot_deg", null))
		if is_nan(x) or is_nan(y):
			continue
		var point: Dictionary = {
			"index": int(_num(s.get("index", float(i)))),
			"x": maxf(0.0, x),
			"y": y,
			"hit": bool(s.get("hit", false)),
			"headshot": bool(s.get("headshot", false)),
			"reaction_ms": maxf(0.0, _nan0(_num(s.get("reaction_ms", null)))),
			"error_deg": maxf(0.0, _nan0(_num(s.get("error_deg", null)))),
		}
		_points.append(point)
		max_x = maxf(max_x, float(point["x"]))
		max_y = maxf(max_y, absf(y))
	_max_x = ceil(max_x / 4.0) * 4.0
	_y_lim = clampf(ceil(max_y), 3.0, 24.0)
	queue_redraw()


func clear() -> void:
	_points.clear()
	_hover_index = -1
	queue_redraw()


func point_count() -> int:
	return _points.size()


func _num(v: Variant) -> float:
	if typeof(v) == TYPE_FLOAT or typeof(v) == TYPE_INT:
		return float(v)
	return NAN


func _nan0(v: float) -> float:
	return 0.0 if is_nan(v) else v


func _to_px(p: Dictionary) -> Vector2:
	var r: Rect2 = _plot_rect
	var mid_y: float = r.position.y + r.size.y * 0.5
	var px: float = r.position.x + (float(p["x"]) / _max_x) * r.size.x
	var py: float = mid_y - (float(p["y"]) / _y_lim) * (r.size.y * 0.5)
	return Vector2(px, py)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		_mouse_pos = (event as InputEventMouseMotion).position
		var idx: int = _nearest(_mouse_pos)
		if idx != _hover_index:
			_hover_index = idx
			queue_redraw()
			hover_changed.emit(hover_info())


func _on_mouse_exited() -> void:
	if _hover_index != -1 or _mouse_pos.x >= 0.0:
		_hover_index = -1
		_mouse_pos = Vector2(-1.0, -1.0)
		queue_redraw()
		hover_changed.emit({})


func _nearest(mouse: Vector2) -> int:
	var best: int = -1
	var best_d2: float = HOVER_RADIUS_PX * HOVER_RADIUS_PX
	for i in range(_points.size()):
		var d2: float = _to_px(_points[i] as Dictionary).distance_squared_to(mouse)
		if d2 <= best_d2:
			best_d2 = d2
			best = i
	return best


## Info about the dot under the cursor ({} when nothing is hovered).
func hover_info() -> Dictionary:
	if _hover_index < 0 or _hover_index >= _points.size():
		return {}
	var p: Dictionary = _points[_hover_index] as Dictionary
	return {
		"index": int(p["index"]),
		"hit": bool(p["hit"]),
		"headshot": bool(p["headshot"]),
		"flick_deg": float(p["x"]),
		"overshoot_deg": float(p["y"]),
		"error_deg": float(p["error_deg"]),
		"reaction_ms": float(p["reaction_ms"]),
	}


func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	if w <= 40.0 or h <= 40.0:
		return
	_plot_rect = Rect2(PAD_LEFT, PAD_TOP, w - PAD_LEFT - PAD_RIGHT, h - PAD_TOP - PAD_BOTTOM)
	var r: Rect2 = _plot_rect
	var small: Font = Tokens.font(Tokens.TYPE_XS, false)
	var mono: Font = Tokens.mono(Tokens.TYPE_XS)
	var bold_small: Font = Tokens.font(Tokens.TYPE_XS, true)

	# Plot background + hairline frame
	var frame := StyleBoxFlat.new()
	frame.bg_color = Tokens.SURFACE_1
	frame.border_color = Tokens.BORDER
	frame.set_border_width_all(1)
	frame.set_corner_radius_all(8)
	frame.corner_detail = 6
	frame.anti_aliasing = true
	draw_style_box(frame, r)

	if _points.is_empty():
		draw_string(small, Vector2(r.position.x, r.position.y + r.size.y * 0.5), "No per-shot data yet — finish a drill to plot flick angle vs. overshoot.", HORIZONTAL_ALIGNMENT_CENTER, r.size.x, Tokens.TYPE_XS, Tokens.TEXT_MUTED)
		return

	var mid_y: float = r.position.y + r.size.y * 0.5
	var half_h: float = r.size.y * 0.5

	# Horizontal grid: y = 0 (solid, brighter) and quarter lines
	for k in [-1.0, -0.5, 0.5, 1.0]:
		var gy: float = mid_y - k * half_h
		draw_line(Vector2(r.position.x + 1.0, gy), Vector2(r.end.x - 1.0, gy), Tokens.with_alpha(Tokens.BORDER, 0.55 if absf(k) < 0.99 else 0.9), 1.0)
	draw_line(Vector2(r.position.x + 1.0, mid_y), Vector2(r.end.x - 1.0, mid_y), Tokens.with_alpha(Tokens.TEXT_MUTED, 0.75), 1.5)

	# Vertical grid + x tick labels (4 divisions)
	var x_divs: int = 4
	for i in range(x_divs + 1):
		var gx: float = r.position.x + r.size.x * float(i) / float(x_divs)
		if i > 0 and i < x_divs:
			draw_line(Vector2(gx, r.position.y + 1.0), Vector2(gx, r.end.y - 1.0), Tokens.with_alpha(Tokens.BORDER, 0.5), 1.0)
		var tick_text: String = "%s°" % String.num(_max_x * float(i) / float(x_divs), 0)
		draw_string(mono, Vector2(gx - 30.0, r.end.y + 17.0), tick_text, HORIZONTAL_ALIGNMENT_CENTER, 60.0, Tokens.TYPE_XS, Tokens.TEXT_MUTED)

	# Y labels (left of the plot)
	var y_pos_text: String = "+%s° over" % String.num(_y_lim, 0)
	var y_neg_text: String = "−%s° under" % String.num(_y_lim, 0)
	draw_string(small, Vector2(0.0, r.position.y + 4.0), y_pos_text, HORIZONTAL_ALIGNMENT_RIGHT, r.position.x - 6.0, Tokens.TYPE_XS, Tokens.ACCENT)
	draw_string(small, Vector2(0.0, r.end.y), y_neg_text, HORIZONTAL_ALIGNMENT_RIGHT, r.position.x - 6.0, Tokens.TYPE_XS, Tokens.ACCENT_2)
	draw_string(mono, Vector2(0.0, mid_y + 4.0), "0°", HORIZONTAL_ALIGNMENT_RIGHT, r.position.x - 6.0, Tokens.TYPE_XS, Tokens.TEXT_MUTED)
	# Axis captions
	draw_string(small, Vector2(r.position.x + 6.0, r.position.y + 14.0), "overshoot (+ past target) ↑", HORIZONTAL_ALIGNMENT_LEFT, r.size.x - 12.0, Tokens.TYPE_XS, Tokens.with_alpha(Tokens.TEXT_MUTED, 0.85))
	draw_string(small, Vector2(r.position.x, r.end.y + 17.0), "flick →", HORIZONTAL_ALIGNMENT_LEFT, 46.0, Tokens.TYPE_XS, Tokens.with_alpha(Tokens.TEXT_MUTED, 0.85))

	# Dots: misses first (under), body hits, then headshots on top
	for pass_id in [0, 1, 2]:
		for i in range(_points.size()):
			var p: Dictionary = _points[i] as Dictionary
			var tier: int = 2 if bool(p["headshot"]) else (1 if bool(p["hit"]) else 0)
			if tier != pass_id:
				continue
			var pos: Vector2 = _to_px(p)
			pos.x = clampf(pos.x, r.position.x + 2.0, r.end.x - 2.0)
			pos.y = clampf(pos.y, r.position.y + 2.0, r.end.y - 2.0)
			var col: Color = Tokens.BAD
			var rad: float = 3.2
			if tier == 2:
				col = Tokens.ACCENT
				rad = 4.3
			elif tier == 1:
				col = Tokens.ACCENT_2
				rad = 3.5
			draw_circle(pos, rad + 1.2, Color(0.03, 0.04, 0.06, 0.85))
			if tier == 0:
				draw_circle(pos, rad, Tokens.with_alpha(col, 0.78))
			else:
				draw_circle(pos, rad, col)

	# Legend (top-right inside the plot)
	var lx: float = r.end.x - 152.0
	var ly: float = r.position.y + 14.0
	if lx > r.position.x + 120.0:
		draw_circle(Vector2(lx + 4.0, ly - 4.0), 3.5, Tokens.ACCENT)
		draw_string(small, Vector2(lx + 12.0, ly), "head", HORIZONTAL_ALIGNMENT_LEFT, 44.0, Tokens.TYPE_XS, Tokens.TEXT_MUTED)
		draw_circle(Vector2(lx + 52.0, ly - 4.0), 3.2, Tokens.ACCENT_2)
		draw_string(small, Vector2(lx + 60.0, ly), "hit", HORIZONTAL_ALIGNMENT_LEFT, 30.0, Tokens.TYPE_XS, Tokens.TEXT_MUTED)
		draw_circle(Vector2(lx + 90.0, ly - 4.0), 3.0, Tokens.with_alpha(Tokens.BAD, 0.85))
		draw_string(small, Vector2(lx + 98.0, ly), "miss", HORIZONTAL_ALIGNMENT_LEFT, 44.0, Tokens.TYPE_XS, Tokens.TEXT_MUTED)

	# Hover ring + tooltip
	if _hover_index >= 0 and _hover_index < _points.size():
		var hp: Dictionary = _points[_hover_index] as Dictionary
		var hpos: Vector2 = _to_px(hp)
		hpos.x = clampf(hpos.x, r.position.x + 2.0, r.end.x - 2.0)
		hpos.y = clampf(hpos.y, r.position.y + 2.0, r.end.y - 2.0)
		draw_arc(hpos, 9.0, 0.0, TAU, 24, Tokens.TEXT, 2.0, true)
		_draw_tooltip(hp, hpos, r, bold_small, mono, small)


func _draw_tooltip(p: Dictionary, anchor: Vector2, r: Rect2, bold_font: Font, mono: Font, small_font: Font) -> void:
	var outcome: String = "MISS"
	if bool(p["headshot"]):
		outcome = "HEADSHOT"
	elif bool(p["hit"]):
		outcome = "HIT"
	var line1: String = "#%d  %s" % [int(p["index"]) + 1, outcome]
	var line2: String = "flick %s°  ·  error %s°" % [String.num(float(p["x"]), 1), String.num(float(p["error_deg"]), 2)]
	var sign_text: String = "+" if float(p["y"]) >= 0.0 else "−"
	var line3: String = "overshoot %s%s°" % [sign_text, String.num(absf(float(p["y"])), 2)]
	var react: float = float(p["reaction_ms"])
	if react > 0.0:
		line3 += "  ·  %d ms" % int(round(react))
	var box_w: float = maxf(bold_font.get_string_size(line1, HORIZONTAL_ALIGNMENT_LEFT, -1.0, Tokens.TYPE_XS).x, maxf(mono.get_string_size(line2, HORIZONTAL_ALIGNMENT_LEFT, -1.0, Tokens.TYPE_XS).x, mono.get_string_size(line3, HORIZONTAL_ALIGNMENT_LEFT, -1.0, Tokens.TYPE_XS).x)) + 20.0
	box_w = clampf(box_w, 120.0, size.x - 8.0)
	var box_h: float = 58.0
	var bx: float = anchor.x + 14.0
	if bx + box_w > size.x - 4.0:
		bx = anchor.x - 14.0 - box_w
	bx = clampf(bx, 4.0, maxf(4.0, size.x - box_w - 4.0))
	var by: float = clampf(anchor.y - box_h - 10.0, 4.0, maxf(4.0, size.y - box_h - 4.0))
	var tip := StyleBoxFlat.new()
	tip.bg_color = Tokens.with_alpha(Tokens.SURFACE_3, 0.97)
	tip.border_color = Tokens.BORDER_STRONG
	tip.set_border_width_all(1)
	tip.set_corner_radius_all(6)
	tip.corner_detail = 6
	tip.anti_aliasing = true
	draw_style_box(tip, Rect2(bx, by, box_w, box_h))
	var out_col: Color = Tokens.BAD
	if bool(p["headshot"]):
		out_col = Tokens.ACCENT
	elif bool(p["hit"]):
		out_col = Tokens.ACCENT_2
	draw_string(bold_font, Vector2(bx + 10.0, by + 17.0), line1, HORIZONTAL_ALIGNMENT_LEFT, box_w - 20.0, Tokens.TYPE_XS, out_col)
	draw_string(mono, Vector2(bx + 10.0, by + 33.0), line2, HORIZONTAL_ALIGNMENT_LEFT, box_w - 20.0, Tokens.TYPE_XS, Tokens.TEXT)
	draw_string(mono, Vector2(bx + 10.0, by + 49.0), line3, HORIZONTAL_ALIGNMENT_LEFT, box_w - 20.0, Tokens.TYPE_XS, Tokens.TEXT_MUTED)
