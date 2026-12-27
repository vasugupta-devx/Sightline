class_name OTLAnimatedToast
extends Control
## Bottom-right toast host: slide-and-squash notifications with a shrinking timer bar.
##
## Add it last under the app shell root (full-rect anchors, mouse_filter IGNORE) and
## call show_toast(text, kind). Toasts never take mouse or keyboard focus and every
## input event passes straight through, so they are safe to show while a drill runs.
## [param kind] tints the accent strip: "info" (cyan), "success" (green), "warn"
## (amber) or "error" (red).

const Tokens = preload("res://ui/theme/tokens.gd")

const MAX_VISIBLE := 3
const MARGIN_RIGHT := 26.0
const MARGIN_BOTTOM := 26.0
const GAP := 10.0
const DEFAULT_DURATION := 2.6


class ToastPill extends Control:
	signal finished(pill: Control)

	const Tokens = preload("res://ui/theme/tokens.gd")
	const PILL_H := 42.0
	const STRIP_X := 12.0
	const TEXT_X := 28.0
	const TEXT_PAD_R := 18.0

	var text: String = ""
	var kind: String = "info"
	var _progress: float = 1.0:
		set(v):
			_progress = v
			queue_redraw()
	var _tween: Tween = null

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		focus_mode = Control.FOCUS_NONE

	func accent() -> Color:
		match kind:
			"success":
				return Tokens.GOOD
			"warn":
				return Tokens.WARN
			"error":
				return Tokens.BAD
		return Tokens.ACCENT_2

	func pill_width() -> float:
		var font: Font = Tokens.font_variation(Tokens.TYPE_SM, Tokens.SANS_WEIGHT_SEMIBOLD)
		var tw: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, Tokens.TYPE_SM).x
		return ceilf(TEXT_X + tw + TEXT_PAD_R)

	func play(duration: float) -> void:
		var dur: float = maxf(0.6, duration)
		size = Vector2(pill_width(), PILL_H)
		pivot_offset = size * 0.5
		_progress = 1.0
		if not Tokens.motion_enabled or not is_inside_tree():
			modulate.a = 1.0
			_tween = create_tween()
			_tween.tween_interval(dur)
			_tween.tween_callback(_finish)
			return
		modulate.a = 0.0
		scale = Vector2(0.86, 0.86)
		_tween = create_tween()
		_tween.set_parallel(true)
		_tween.tween_property(self, "modulate:a", 1.0, 0.14).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		_tween.tween_property(self, "scale", Vector2.ONE, 0.26).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		_tween.set_parallel(false)
		_tween.tween_property(self, "_progress", 0.0, dur).set_trans(Tween.TRANS_LINEAR).set_ease(Tween.EASE_IN_OUT)
		_tween.tween_property(self, "modulate:a", 0.0, 0.16).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
		_tween.parallel().tween_property(self, "scale", Vector2(0.94, 0.94), 0.16).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		_tween.tween_callback(_finish)

	func _finish() -> void:
		finished.emit(self)

	func _draw() -> void:
		var col: Color = accent()
		var bg: Color = Tokens.mix(Tokens.SURFACE_3, Tokens.BG, 0.10)
		bg.a = 0.97
		var sb := StyleBoxFlat.new()
		sb.bg_color = bg
		sb.border_color = Tokens.with_alpha(col, 0.55)
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(10)
		sb.corner_detail = 10
		sb.anti_aliasing = true
		sb.shadow_color = Tokens.SHADOW
		sb.shadow_size = 16
		sb.shadow_offset = Vector2(0.0, 6.0)
		draw_style_box(sb, Rect2(Vector2.ZERO, size))
		# Accent strip on the left.
		var strip := StyleBoxFlat.new()
		strip.bg_color = col
		strip.set_corner_radius_all(2)
		strip.corner_detail = 6
		strip.anti_aliasing = true
		draw_style_box(strip, Rect2(STRIP_X, 9.0, 4.0, size.y - 22.0))
		# Message.
		var font: Font = Tokens.font_variation(Tokens.TYPE_SM, Tokens.SANS_WEIGHT_SEMIBOLD)
		var asc: float = font.get_ascent(Tokens.TYPE_SM)
		var desc: float = font.get_descent(Tokens.TYPE_SM)
		var baseline: float = (size.y - 5.0 - (asc + desc)) * 0.5 + asc
		draw_string(font, Vector2(TEXT_X, baseline), text, HORIZONTAL_ALIGNMENT_LEFT, -1, Tokens.TYPE_SM, Tokens.TEXT)
		# Shrinking timer bar.
		var bar_x: float = STRIP_X
		var bar_w: float = maxf(0.0, size.x - STRIP_X * 2.0)
		var bar_y: float = size.y - 9.0
		var bar_bg := StyleBoxFlat.new()
		bar_bg.bg_color = Tokens.with_alpha(Tokens.TEXT_MUTED, 0.20)
		bar_bg.set_corner_radius_all(1)
		bar_bg.corner_detail = 4
		bar_bg.anti_aliasing = true
		draw_style_box(bar_bg, Rect2(bar_x, bar_y, bar_w, 2.0))
		if _progress > 0.005:
			var bar_fill := StyleBoxFlat.new()
			bar_fill.bg_color = col
			bar_fill.set_corner_radius_all(1)
			bar_fill.corner_detail = 4
			bar_fill.anti_aliasing = true
			draw_style_box(bar_fill, Rect2(bar_x, bar_y, maxf(2.0, bar_w * clampf(_progress, 0.0, 1.0)), 2.0))


var _pills: Array[Control] = []


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	clip_contents = false


func _ready() -> void:
	resized.connect(_layout.bind(true))


## Show a toast; returns the pill (freed automatically after [param duration] seconds).
## Older toasts slide up to make room and at most MAX_VISIBLE stay on screen.
func show_toast(text: String, kind: String = "info", duration: float = DEFAULT_DURATION) -> Control:
	if text.strip_edges() == "":
		return null
	while _pills.size() >= MAX_VISIBLE:
		var oldest: Control = _pills[0]
		_pills.remove_at(0)
		if is_instance_valid(oldest):
			oldest.queue_free()
	var pill := ToastPill.new()
	pill.text = text
	pill.kind = kind
	pill.finished.connect(_on_pill_finished)
	_pills.append(pill)
	add_child(pill)
	_layout(false)
	pill.play(duration)
	return pill


## Remove every toast on screen immediately.
func clear_toasts() -> void:
	for p in _pills:
		if is_instance_valid(p):
			p.queue_free()
	_pills.clear()


## Number of toasts currently hosted (alive or fading out).
func toast_count() -> int:
	var n: int = 0
	for p in _pills:
		if is_instance_valid(p):
			n += 1
	return n


## Text of the newest toast ("" when none); handy for smoke tests.
func newest_text() -> String:
	if _pills.is_empty():
		return ""
	var p: Control = _pills[_pills.size() - 1]
	if not is_instance_valid(p):
		return ""
	return str(p.get("text"))


func _on_pill_finished(pill: Control) -> void:
	var idx: int = _pills.find(pill)
	if idx >= 0:
		_pills.remove_at(idx)
	if is_instance_valid(pill):
		pill.queue_free()
	_layout(true)


func _host_size() -> Vector2:
	if size.x > 1.0 and size.y > 1.0:
		return size
	return get_parent_area_size()


func _layout(animate: bool) -> void:
	var hs: Vector2 = _host_size()
	var n: int = _pills.size()
	for i in range(n):
		var pill: Control = _pills[i]
		if not is_instance_valid(pill):
			continue
		var w: float = pill.call("pill_width")
		var h: float = ToastPill.PILL_H
		var target := Vector2(hs.x - MARGIN_RIGHT - w, hs.y - MARGIN_BOTTOM - float(n - i) * (h + GAP) + GAP)
		pill.size = Vector2(w, h)
		if animate and Tokens.motion_enabled and is_inside_tree():
			var tw: Tween = pill.create_tween()
			tw.tween_property(pill, "position", target, 0.16).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		else:
			pill.position = target
		pill.pivot_offset = pill.size * 0.5
