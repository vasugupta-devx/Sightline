class_name OTLVectorIcon
extends Control
## Tiny vector icon drawn with [method CanvasItem._draw]. No image assets.
##
## Kinds: "crosshair", "target", "gauge", "chart", "spark", "settings", "copy", "play",
## "check", "warning", "arrow". The 24x24 design grid is scaled to [member size_px]
## and centred in the control rect.

var kind: String = "crosshair":
	set(value):
		kind = value
		_sync_min_size()
		queue_redraw()

var color: Color = Color("e8ecf2"):
	set(value):
		color = value
		queue_redraw()

var size_px: float = 20.0:
	set(value):
		size_px = maxf(4.0, value)
		_sync_min_size()
		queue_redraw()

var _s: float = 1.0
var _o: Vector2 = Vector2.ZERO
var _lw: float = 1.9


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_sync_min_size()
	queue_redraw()


func _sync_min_size() -> void:
	custom_minimum_size = Vector2(size_px, size_px)


func _pt(x: float, y: float) -> Vector2:
	return _o + Vector2(x, y) * _s


func _poly(points: Array, closed: bool = false, width: float = -1.0) -> void:
	var packed := PackedVector2Array()
	for p in points:
		if p is Vector2:
			packed.append(p as Vector2)
	if closed and packed.size() > 1:
		packed.append(packed[0])
	if packed.size() >= 2:
		draw_polyline(packed, color, _lw if width < 0.0 else width, true)


func _circle(radius_design: float, width: float = -1.0, center: Vector2 = Vector2(12.0, 12.0)) -> void:
	draw_arc(_o + center * _s, radius_design * _s, 0.0, TAU, 36, color, _lw if width < 0.0 else width, true)


func _dot(x: float, y: float, radius_design: float = 1.3) -> void:
	draw_circle(_pt(x, y), radius_design * _s, color)


func _rect_outline(x: float, y: float, w: float, h: float) -> void:
	_poly([
		_pt(x, y), _pt(x + w, y), _pt(x + w, y + h), _pt(x, y + h),
	], true)


func _draw() -> void:
	var side: float = minf(size.x, size.y)
	if side <= 0.0:
		return
	_s = side / 24.0
	_o = (size - Vector2(24.0, 24.0) * _s) * 0.5
	_lw = maxf(1.5, 1.9 * _s)

	match kind:
		"crosshair":
			_circle(6.5)
			draw_line(_pt(12.0, 1.5), _pt(12.0, 5.5), color, _lw, true)
			draw_line(_pt(12.0, 18.5), _pt(12.0, 22.5), color, _lw, true)
			draw_line(_pt(1.5, 12.0), _pt(5.5, 12.0), color, _lw, true)
			draw_line(_pt(18.5, 12.0), _pt(22.5, 12.0), color, _lw, true)
			_dot(12.0, 12.0, 1.2)
		"target":
			_circle(9.2)
			_circle(5.0)
			_dot(12.0, 12.0, 1.8)
		"gauge":
			draw_arc(_o + Vector2(12.0, 13.5) * _s, 8.5 * _s, deg_to_rad(150.0), deg_to_rad(390.0), 36, color, _lw, true)
			_dot(12.0, 13.5, 1.4)
			var ang: float = deg_to_rad(300.0)
			draw_line(_pt(12.0, 13.5), _pt(12.0 + cos(ang) * 6.0, 13.5 + sin(ang) * 6.0), color, _lw, true)
			_dot(4.2, 16.5, 0.9)
			_dot(19.8, 16.5, 0.9)
		"chart":
			draw_line(_pt(3.5, 19.5), _pt(20.5, 19.5), color, _lw, true)
			draw_line(_pt(3.5, 4.0), _pt(3.5, 19.5), color, _lw, true)
			draw_line(_pt(7.8, 18.0), _pt(7.8, 13.0), color, 2.6 * _s, true)
			draw_line(_pt(12.0, 18.0), _pt(12.0, 9.0), color, 2.6 * _s, true)
			draw_line(_pt(16.2, 18.0), _pt(16.2, 5.5), color, 2.6 * _s, true)
		"spark":
			# Optimizer: rising trend line with an end dot (sensitivity curve / tuning)
			_poly([_pt(3.0, 17.5), _pt(8.2, 12.2), _pt(12.4, 15.0), _pt(18.6, 7.2)])
			_dot(18.6, 7.2, 1.9)
			draw_line(_pt(3.0, 20.5), _pt(21.0, 20.5), color, _lw, true)
		"settings":
			_circle(5.4)
			_dot(12.0, 12.0, 2.0)
			for i in range(8):
				var a: float = float(i) * PI / 4.0 + PI / 8.0
				var dir := Vector2(cos(a), sin(a))
				draw_line(_pt(12.0 + dir.x * 6.6, 12.0 + dir.y * 6.6), _pt(12.0 + dir.x * 9.6, 12.0 + dir.y * 9.6), color, _lw * 1.25, true)
		"copy":
			_rect_outline(9.0, 3.0, 11.0, 13.0)
			_rect_outline(4.0, 8.0, 11.0, 13.0)
		"play":
			draw_colored_polygon(PackedVector2Array([_pt(8.0, 4.8), _pt(19.5, 12.0), _pt(8.0, 19.2)]), color)
		"check":
			_poly([_pt(4.5, 12.5), _pt(9.8, 17.8), _pt(19.5, 6.8)])
		"warning":
			_poly([_pt(12.0, 3.8), _pt(21.0, 19.5), _pt(3.0, 19.5)], true)
			draw_line(_pt(12.0, 9.2), _pt(12.0, 14.0), color, _lw, true)
			_dot(12.0, 16.7, 1.1)
		"arrow":
			draw_line(_pt(4.0, 12.0), _pt(19.0, 12.0), color, _lw, true)
			_poly([_pt(13.0, 6.0), _pt(19.0, 12.0), _pt(13.0, 18.0)])
		_:
			_circle(7.0)
			_dot(12.0, 12.0, 1.5)
