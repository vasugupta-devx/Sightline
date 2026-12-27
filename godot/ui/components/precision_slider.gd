class_name OTLPrecisionSlider
extends Control
## Precision slider with a glowing fill, an expanding thumb and exact value entry.
##
## Mirrors the slice of the HSlider API the Settings view uses - min_value, max_value,
## step, value (assigning emits value_changed), set_value_no_signal(v) - and adds:
##   - hover / drag / focus expands the thumb and lights up the fill glow,
##   - a floating monospace value badge above the thumb while hot,
##   - double-click opens an inline [LineEdit] for typing an exact value
##     (Enter or focus loss commits, Esc cancels),
##   - Left/Right (Shift = 5x) step the value from the keyboard once focused.

signal value_changed(value: float)

const Tokens = preload("res://ui/theme/tokens.gd")

const PAD_X := 13.0
const TRACK_H := 8.0
const TRACK_BOTTOM := 15.0
const BADGE_H := 20.0
const THUMB_R := 8.0
const THUMB_R_HOT := 11.5
const ENERGY_S := 0.14

var min_value: float = 0.0
var max_value: float = 100.0
var step: float = 1.0
## Unit appended in the badge and edit box, e.g. " px", "°", "%".
var suffix: String = ""

## Current value, snapped to the step grid and clamped to [min_value, max_value].
## Assigning emits [signal value_changed] when the snapped value actually changes.
var value: float = 0.0:
	set(v):
		var nv: float = _snap(v)
		var changed: bool = not is_equal_approx(nv, value)
		value = nv
		queue_redraw()
		if changed and not _silent:
			value_changed.emit(value)

var _silent: bool = false
var _dragging: bool = false
var _editing: bool = false
var _hovered: bool = false
var _focused: bool = false
var _edit: LineEdit = null
var _energy: float = 0.0:
	set(v):
		_energy = v
		queue_redraw()
var _energy_tween: Tween = null


func _init() -> void:
	custom_minimum_size = Vector2(160.0, 58.0)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	tooltip_text = "Drag to adjust - double-click to type an exact value"


func _ready() -> void:
	mouse_entered.connect(_on_hover_changed.bind(true))
	mouse_exited.connect(_on_hover_changed.bind(false))
	focus_entered.connect(_on_focus_changed.bind(true))
	focus_exited.connect(_on_focus_changed.bind(false))
	resized.connect(queue_redraw)


## Change the value without emitting value_changed (like Range.set_value_no_signal).
func set_value_no_signal(v: float) -> void:
	var prev: bool = _silent
	_silent = true
	value = v
	_silent = prev


## Snap [param v] to the step grid and clamp it to the range.
func _snap(v: float) -> float:
	var lo: float = minf(min_value, max_value)
	var hi: float = maxf(min_value, max_value)
	var c: float = clampf(v, lo, hi)
	if step > 0.0:
		c = lo + roundf((c - lo) / step) * step
	c = clampf(c, lo, hi)
	return roundf(c * 10000.0) / 10000.0


func _track_rect() -> Rect2:
	var w: float = maxf(TRACK_H * 2.0, size.x - PAD_X * 2.0)
	return Rect2(PAD_X, size.y - TRACK_BOTTOM - TRACK_H * 0.5, w, TRACK_H)


func _ratio() -> float:
	var span: float = max_value - min_value
	if span <= 0.0:
		return 0.0
	return clampf((value - min_value) / span, 0.0, 1.0)


func _thumb_x() -> float:
	var tr: Rect2 = _track_rect()
	return tr.position.x + tr.size.x * _ratio()


func _value_from_x(x: float) -> float:
	var tr: Rect2 = _track_rect()
	var t: float = clampf((x - tr.position.x) / maxf(1.0, tr.size.x), 0.0, 1.0)
	return min_value + (max_value - min_value) * t


static func format_number(v: float) -> String:
	var rounded: float = roundf(v * 100.0) / 100.0
	if is_equal_approx(rounded, roundf(rounded)):
		return str(int(roundf(rounded)))
	return String.num(rounded, 2)


func _on_hover_changed(hot: bool) -> void:
	_hovered = hot
	_update_energy()


func _on_focus_changed(hot: bool) -> void:
	_focused = hot
	_update_energy()


func _update_energy() -> void:
	var target: float = 1.0 if (_hovered or _focused or _dragging or _editing) else 0.0
	if _energy_tween != null and _energy_tween.is_valid():
		_energy_tween.kill()
	_energy_tween = null
	if not Tokens.motion_enabled or not is_inside_tree():
		_energy = target
		return
	_energy_tween = create_tween()
	_energy_tween.tween_property(self, "_energy", target, ENERGY_S) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)


func _gui_input(event: InputEvent) -> void:
	if _editing:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				if mb.double_click:
					_begin_inline_edit()
					accept_event()
					return
				_dragging = true
				grab_focus()
				value = _value_from_x(mb.position.x)
				_update_energy()
			elif _dragging:
				_dragging = false
				_update_energy()
			accept_event()
	elif event is InputEventMouseMotion and _dragging:
		value = _value_from_x((event as InputEventMouseMotion).position.x)
		accept_event()
	elif event is InputEventKey and event.pressed:
		var k := event as InputEventKey
		var mult: float = 5.0 if k.shift_pressed else 1.0
		if k.keycode == KEY_LEFT or k.keycode == KEY_DOWN:
			value = value - step * mult
			accept_event()
		elif k.keycode == KEY_RIGHT or k.keycode == KEY_UP:
			value = value + step * mult
			accept_event()


func _begin_inline_edit() -> void:
	if _editing:
		return
	_editing = true
	var tr: Rect2 = _track_rect()
	var cy: float = tr.position.y + tr.size.y * 0.5
	var w: float = 78.0
	var h: float = 24.0
	_edit = LineEdit.new()
	_edit.name = "InlineEdit"
	_edit.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_edit.max_length = 12
	_edit.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_XS))
	_edit.add_theme_font_size_override("font_size", Tokens.TYPE_XS)
	_edit.text = format_number(value)
	add_child(_edit)
	var cx: float = clampf(_thumb_x(), w * 0.5, maxf(w * 0.5, size.x - w * 0.5))
	_edit.position = Vector2(cx - w * 0.5, maxf(0.0, cy - 11.0 - h - 9.0))
	_edit.size = Vector2(w, h)
	_edit.text_submitted.connect(_on_edit_submitted)
	_edit.focus_exited.connect(_on_edit_focus_exited)
	_edit.gui_input.connect(_on_edit_gui_input)
	_edit.grab_focus()
	_edit.select_all()
	_update_energy()
	queue_redraw()


func _end_inline_edit(refocus: bool) -> void:
	if not _editing:
		return
	_editing = false
	var e: LineEdit = _edit
	_edit = null
	if e != null and is_instance_valid(e):
		e.queue_free()
	if refocus and is_inside_tree():
		grab_focus()
	_update_energy()
	queue_redraw()


func _on_edit_submitted(text: String) -> void:
	var cleaned: String = text.strip_edges().to_lower()
	var sfx: String = suffix.strip_edges().to_lower()
	if sfx != "":
		cleaned = cleaned.trim_suffix(sfx)
	for extra in ["px", "deg", "°", "%"]:
		cleaned = cleaned.trim_suffix(extra)
	cleaned = cleaned.strip_edges()
	if cleaned.is_valid_float():
		value = cleaned.to_float()
	_end_inline_edit(true)


func _on_edit_focus_exited() -> void:
	if _editing:
		_on_edit_submitted(_edit.text if (_edit != null and is_instance_valid(_edit)) else "")
		_end_inline_edit(false)


func _on_edit_gui_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and (event as InputEventKey).keycode == KEY_ESCAPE:
		if _edit != null and is_instance_valid(_edit):
			_edit.accept_event()
		_end_inline_edit(true)


func _draw() -> void:
	var tr: Rect2 = _track_rect()
	var cy: float = tr.position.y + tr.size.y * 0.5
	var tx: float = _thumb_x()
	var energy: float = clampf(_energy, 0.0, 1.0)

	# Track.
	var track_sb := StyleBoxFlat.new()
	track_sb.bg_color = Tokens.mix(Tokens.SURFACE_3, Tokens.BG, 0.22)
	track_sb.border_color = Tokens.with_alpha(Tokens.BORDER_STRONG, 0.55 + 0.45 * energy)
	track_sb.set_border_width_all(1)
	track_sb.set_corner_radius_all(int(tr.size.y * 0.5))
	track_sb.corner_detail = 8
	track_sb.anti_aliasing = true
	draw_style_box(track_sb, tr)

	# Glowing fill from the left edge to the thumb.
	var fill_w: float = clampf(tx - tr.position.x, 0.0, tr.size.x)
	if fill_w > 0.5:
		var fill_sb := StyleBoxFlat.new()
		fill_sb.bg_color = Tokens.ACCENT.lerp(Tokens.mix(Tokens.ACCENT, Tokens.TEXT, 0.28), energy)
		fill_sb.set_corner_radius_all(int(tr.size.y * 0.5))
		fill_sb.corner_detail = 8
		fill_sb.anti_aliasing = true
		var glow_col: Color = Tokens.ACCENT_2 if _dragging else Tokens.ACCENT
		fill_sb.shadow_color = Tokens.with_alpha(glow_col, 0.28 + 0.36 * energy)
		fill_sb.shadow_size = int(round(5.0 + 6.0 * energy))
		fill_sb.shadow_offset = Vector2.ZERO
		draw_style_box(fill_sb, Rect2(tr.position.x, tr.position.y, maxf(fill_w, tr.size.y), tr.size.y))

	# Thumb.
	var r: float = lerpf(THUMB_R, THUMB_R_HOT, energy)
	var thumb_sb := StyleBoxFlat.new()
	thumb_sb.bg_color = Tokens.TEXT
	thumb_sb.border_color = Tokens.ACCENT_2 if _dragging else Tokens.ACCENT
	thumb_sb.set_border_width_all(2)
	thumb_sb.set_corner_radius_all(int(ceilf(r)))
	thumb_sb.corner_detail = 12
	thumb_sb.anti_aliasing = true
	thumb_sb.shadow_color = Tokens.with_alpha(glow_col_for(energy), 0.32 + 0.3 * energy)
	thumb_sb.shadow_size = int(round(4.0 + 6.0 * energy))
	thumb_sb.shadow_offset = Vector2(0.0, 1.0)
	draw_style_box(thumb_sb, Rect2(tx - r, cy - r, r * 2.0, r * 2.0))

	# Floating value badge while hot (hidden during inline editing).
	if energy > 0.01 and not _editing:
		var label: String = format_number(value) + suffix
		var font: Font = Tokens.mono(Tokens.TYPE_XS)
		var tw: float = font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, Tokens.TYPE_XS).x
		var bw: float = ceilf(tw) + 18.0
		var bx: float = clampf(tx - bw * 0.5, 0.0, maxf(0.0, size.x - bw))
		var by: float = cy - 9.0 - BADGE_H - 10.0
		var bsb := StyleBoxFlat.new()
		bsb.bg_color = Tokens.with_alpha(Tokens.mix(Tokens.SURFACE_3, Tokens.BG, 0.12), 0.97 * energy)
		bsb.border_color = Tokens.with_alpha(Tokens.ACCENT_2, 0.7 * energy)
		bsb.set_border_width_all(1)
		bsb.set_corner_radius_all(6)
		bsb.corner_detail = 8
		bsb.anti_aliasing = true
		bsb.shadow_color = Tokens.with_alpha(Tokens.SHADOW, 0.8 * energy)
		bsb.shadow_size = 6
		bsb.shadow_offset = Vector2(0.0, 2.0)
		draw_style_box(bsb, Rect2(bx, by, bw, BADGE_H))
		var asc: float = font.get_ascent(Tokens.TYPE_XS)
		var desc: float = font.get_descent(Tokens.TYPE_XS)
		var baseline: float = by + (BADGE_H - (asc + desc)) * 0.5 + asc
		draw_string(font, Vector2(bx + 9.0, baseline), label, HORIZONTAL_ALIGNMENT_LEFT, -1, Tokens.TYPE_XS, Tokens.with_alpha(Tokens.TEXT, energy))


func glow_col_for(energy: float) -> Color:
	return Tokens.ACCENT_2 if _dragging else Tokens.mix(Tokens.ACCENT, Tokens.ACCENT_2, energy * 0.5)
