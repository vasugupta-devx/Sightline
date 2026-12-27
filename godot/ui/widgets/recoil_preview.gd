class_name OTLRecoilPreview
extends Control
## Live recoil-pattern graph for the weapon selected in the Play hub loadout.
##
## The data is the real simulation curve: `DrillRunnerNode.list_weapons()` returns each
## weapon's deterministic pattern rows `[pitch_deg, yaw_deg]` straight from
## sim_core::ballistics::build_recoil_pattern(). Rows are accumulated shot by shot (pitch
## climbs up the screen, yaw drifts left/right) and plotted in true degree aspect.

const Tokens = preload("res://ui/theme/tokens.gd")
const ThemeBuilder = preload("res://ui/theme/theme_builder.gd")

const PAD_X := 12.0
const PAD_TOP := 28.0
const PAD_BOTTOM := 12.0
const HINT_SIZE := 11

var _weapon: Dictionary = {}
var _points: PackedVector2Array = PackedVector2Array()
var _max_abs_x: float = 0.0
var _max_y: float = 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_contents = true
	custom_minimum_size = Vector2(300.0, 122.0)
	resized.connect(queue_redraw)


## No weapon selected (drill default): shows a short hint instead of a graph.
func clear_weapon() -> void:
	_weapon = {}
	_points = PackedVector2Array()
	queue_redraw()


## Plot one `list_weapons()` entry.
func set_weapon(weapon: Dictionary) -> void:
	_weapon = weapon
	_points = PackedVector2Array()
	_max_abs_x = 0.0
	_max_y = 0.0
	var x: float = 0.0
	var y: float = 0.0
	_points.append(Vector2.ZERO)
	var pattern: Variant = weapon.get("pattern", [])
	if pattern is Array:
		for row in (pattern as Array):
			if row is Array and (row as Array).size() >= 2:
				y += float((row as Array)[0])
				x += float((row as Array)[1])
				_points.append(Vector2(x, y))
				_max_abs_x = maxf(_max_abs_x, absf(x))
				_max_y = maxf(_max_y, y)
	queue_redraw()


func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	var sb: StyleBoxFlat = ThemeBuilder.panel_style(Tokens.SURFACE_2, Tokens.RADIUS_MD, Tokens.BORDER, false)
	draw_style_box(sb, Rect2(Vector2.ZERO, size))

	var cap_font: Font = Tokens.font(Tokens.TYPE_XS, true)
	var mono_font: Font = Tokens.mono(Tokens.TYPE_XS)
	var hint_font: Font = Tokens.mono(HINT_SIZE)
	var inner_w: float = w - PAD_X * 2.0

	if _points.size() < 2:
		draw_string(cap_font, Vector2(PAD_X, 18.0), "RECOIL PATTERN", HORIZONTAL_ALIGNMENT_LEFT, -1.0, Tokens.TYPE_XS, Tokens.TEXT_MUTED)
		draw_string(mono_font, Vector2(PAD_X, h * 0.5 + 2.0), "Each drill uses its own weapon", HORIZONTAL_ALIGNMENT_CENTER, inner_w, Tokens.TYPE_XS, Tokens.TEXT_MUTED)
		draw_string(hint_font, Vector2(PAD_X, h * 0.5 + 20.0), "PICK A WEAPON TO SEE ITS REAL RECOIL CURVE", HORIZONTAL_ALIGNMENT_CENTER, inner_w, HINT_SIZE, Tokens.TEXT_MUTED.darkened(0.2))
		return

	# Header: caption left, weapon cycle stats right.
	draw_string(cap_font, Vector2(PAD_X, 18.0), "RECOIL PATTERN", HORIZONTAL_ALIGNMENT_LEFT, -1.0, Tokens.TYPE_XS, Tokens.TEXT_MUTED)
	var header: String = "%d RPM · %s" % [int(round(float(_weapon.get("rpm", 0.0)))), str(_weapon.get("fire_mode", "")).to_upper()]
	draw_string(mono_font, Vector2(PAD_X, 18.0), header, HORIZONTAL_ALIGNMENT_RIGHT, inner_w, Tokens.TYPE_XS, Tokens.ACCENT)

	var plot := Rect2(PAD_X, PAD_TOP, inner_w, h - PAD_TOP - PAD_BOTTOM)
	var origin := Vector2(plot.position.x + plot.size.x * 0.5, plot.position.y + plot.size.y - 1.0)
	var avail_up: float = plot.size.y - 4.0
	var avail_side: float = plot.size.x * 0.5 - 6.0
	# One uniform scale keeps pitch and yaw in true degree proportion.
	var deg_scale: float = minf(avail_up / maxf(_max_y, 0.001), avail_side / maxf(_max_abs_x, 0.001))

	# Guides: vertical recoil axis + three climb reference lines.
	draw_line(Vector2(origin.x, plot.position.y), Vector2(origin.x, origin.y), Tokens.with_alpha(Tokens.BORDER, 0.8), 1.0, true)
	for i in range(1, 4):
		var gy: float = origin.y - avail_up * float(i) / 3.0
		draw_line(Vector2(plot.position.x, gy), Vector2(plot.end.x, gy), Tokens.with_alpha(Tokens.BORDER, 0.35), 1.0, true)

	# Cumulative pattern trail (pitch up, yaw left/right) + one dot per shot.
	var px: PackedVector2Array = PackedVector2Array()
	for p in _points:
		px.append(origin + Vector2(p.x * deg_scale, -p.y * deg_scale))
	if px.size() >= 2:
		draw_polyline(px, Tokens.with_alpha(Tokens.ACCENT, 0.92), 2.0, true)
	for i in range(1, px.size()):
		var is_last: bool = i == px.size() - 1
		draw_circle(px[i], 3.4 if is_last else 2.2, Tokens.ACCENT if is_last else Tokens.TEXT, true, -1.0, true)
	# First shot: hollow ring so the start of the spray is obvious.
	draw_circle(px[0], 4.2, Tokens.SURFACE_2, true, -1.0, true)
	draw_arc(px[0], 4.2, 0.0, TAU, 20, Tokens.TEXT, 1.5, true)

	# Footer: full-spray climb + shot count.
	var footer: String = "%s° full climb · %d shots" % [String.num(_max_y, 1), _points.size() - 1]
	draw_string(hint_font, Vector2(PAD_X, h - 3.0), footer, HORIZONTAL_ALIGNMENT_LEFT, inner_w, HINT_SIZE, Tokens.TEXT_MUTED)
