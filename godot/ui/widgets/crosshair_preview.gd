class_name OTLCrosshairPreview
extends Control
## Live crosshair preview drawn with primitives (no image assets).
## Values are pixels; the preview renders them at 3x zoom so small 1080p values stay readable.

const Tokens = preload("res://ui/theme/tokens.gd")
const PREVIEW_ZOOM := 3.0

var length_px: float = 6.0
var gap_px: float = 3.0
var thickness_px: float = 2.0
var dot_on: bool = true
var cross_color: Color = Color("ffb020")
var outline_on: bool = true


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(220.0, 180.0)
	queue_redraw()


func apply(length_value: float, gap_value: float, thickness_value: float, dot_enabled: bool, color_value: Color, outline_enabled: bool) -> void:
	length_px = maxf(0.0, length_value)
	gap_px = maxf(0.0, gap_value)
	thickness_px = maxf(1.0, thickness_value)
	dot_on = dot_enabled
	cross_color = color_value
	outline_on = outline_enabled
	queue_redraw()


func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	if w <= 0.0 or h <= 0.0:
		return

	# Backdrop + soft centre guides
	draw_rect(Rect2(Vector2.ZERO, Vector2(w, h)), Tokens.BG)
	var mid: Vector2 = Vector2(w * 0.5, h * 0.5)
	var guide: Color = Tokens.with_alpha(Tokens.BORDER, 0.65)
	draw_line(Vector2(0.0, mid.y), Vector2(w, mid.y), guide, 1.0, true)
	draw_line(Vector2(mid.x, 0.0), Vector2(mid.x, h), guide, 1.0, true)

	var line_len: float = length_px * PREVIEW_ZOOM
	var gap: float = gap_px * PREVIEW_ZOOM
	var thickness: float = thickness_px * PREVIEW_ZOOM
	var outline_color: Color = Color("05070a")
	var dirs: Array[Vector2] = [Vector2(0.0, -1.0), Vector2(0.0, 1.0), Vector2(-1.0, 0.0), Vector2(1.0, 0.0)]

	if outline_on:
		for dir in dirs:
			if line_len <= 0.01:
				continue
			var a: Vector2 = mid + dir * gap
			var b: Vector2 = mid + dir * (gap + line_len)
			draw_line(a, b, outline_color, thickness + 3.0, true)

	for dir in dirs:
		if line_len <= 0.01:
			continue
		var a2: Vector2 = mid + dir * gap
		var b2: Vector2 = mid + dir * (gap + line_len)
		draw_line(a2, b2, cross_color, thickness, true)

	if dot_on:
		var dot_radius: float = maxf(thickness * 0.75, 2.5)
		if outline_on:
			draw_circle(mid, dot_radius + 2.0, outline_color)
		draw_circle(mid, dot_radius, cross_color)

	# Frame
	var frame := StyleBoxFlat.new()
	frame.bg_color = Color(0.0, 0.0, 0.0, 0.0)
	frame.border_color = Tokens.BORDER
	frame.set_border_width_all(1)
	frame.set_corner_radius_all(Tokens.RADIUS_MD)
	frame.corner_detail = 6
	frame.anti_aliasing = true
	draw_style_box(frame, Rect2(0.5, 0.5, w - 1.0, h - 1.0))
