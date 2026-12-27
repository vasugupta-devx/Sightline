class_name OTLSegmentedPillGroup
extends HFlowContainer
## Segmented pill selector with a sliding indicator, replacing OptionButton dropdowns
## for short option lists (presets, graphics, theme, aspect, game, ...).
##
## Same API as the older OTLToggleGroup: add_item(label, tooltip), clear(),
## set_items(labels, tooltips, keep_index), select(index), selected, item_count,
## get_item_text(i), set_item_disabled(i, disabled) and signal item_selected(index).
## select() is silent; item_selected fires only when the user clicks a different chip.
##
## Chips are transparent buttons laid over a drawn pill indicator that slides (with a
## small overshoot) to the newly picked chip. Long lists wrap inside the HFlowContainer.

signal item_selected(index: int)

const Tokens = preload("res://ui/theme/tokens.gd")
const ThemeBuilder = preload("res://ui/theme/theme_builder.gd")

const CHIP_RADIUS := 18.0
const SLIDE_S := 0.22

## Smaller pill size for dense toolbars.
var compact: bool = false:
	set(value):
		compact = value
		_restyle_all()

## Index of the selected chip, or -1 when empty. Assigning is silent (no signal).
var selected: int = -1:
	set(index):
		selected = clampi(index, -1, _buttons.size() - 1)
		_sync_pressed()
		_refresh_colors()
		_sync_indicator(true)

## Number of chips currently in the group.
var item_count: int:
	get:
		return _buttons.size()

var _buttons: Array[Button] = []
var _group: ButtonGroup = null
var _indicator_rect: Rect2 = Rect2():
	set(value):
		_indicator_rect = value
		queue_redraw()
var _indicator_shown: bool = false
var _indicator_tween: Tween = null
var _sorted_queued: bool = false


func _init() -> void:
	add_theme_constant_override("h_separation", 4)
	add_theme_constant_override("v_separation", 4)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	clip_contents = false
	_group = ButtonGroup.new()
	sort_children.connect(_on_sort_children)
	resized.connect(_on_resized)


## Append a chip. [param tooltip] is optional hover text.
func add_item(label: String, tooltip: String = "") -> void:
	var b := Button.new()
	b.text = label
	b.tooltip_text = tooltip
	b.toggle_mode = true
	b.button_group = _group
	b.flat = true
	b.focus_mode = Control.FOCUS_ALL
	b.action_mode = BaseButton.ACTION_MODE_BUTTON_RELEASE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var empty := StyleBoxEmpty.new()
	for key in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		b.add_theme_stylebox_override(key, empty)
	_buttons.append(b)
	_style_chip(b, label)
	b.button_pressed = _buttons.size() - 1 == selected
	b.pressed.connect(_on_chip_pressed.bind(b))
	b.mouse_entered.connect(_refresh_colors)
	b.mouse_exited.connect(_refresh_colors)
	b.focus_entered.connect(_refresh_colors)
	b.focus_exited.connect(_refresh_colors)
	add_child(b)
	_refresh_colors()


## Remove every chip and reset the selection to -1 (silent).
func clear() -> void:
	for b in _buttons:
		if is_instance_valid(b):
			remove_child(b)
			b.queue_free()
	_buttons.clear()
	selected = -1
	_indicator_shown = false
	_indicator_rect = Rect2()
	queue_redraw()


## Replace the whole option list in one call; keeps the selection when [param keep_index] fits.
func set_items(labels: Array, tooltips: Array = [], keep_index: int = -1) -> void:
	var prev: int = selected if keep_index < 0 else keep_index
	clear()
	for i in range(labels.size()):
		var tip: String = str(tooltips[i]) if i < tooltips.size() else ""
		add_item(str(labels[i]), tip)
	select(prev)


## Select [param index] without emitting item_selected (like OptionButton.select).
func select(index: int) -> void:
	selected = index


## Text of chip [param index] ("" when out of range).
func get_item_text(index: int) -> String:
	if index < 0 or index >= _buttons.size():
		return ""
	return _buttons[index].text


## Disable or enable a single chip (keeps it visible).
func set_item_disabled(index: int, disabled: bool) -> void:
	if index >= 0 and index < _buttons.size():
		_buttons[index].disabled = disabled
		_refresh_colors()


## Text colour that reads well on the filled indicator in the active theme.
static func _on_accent_color() -> Color:
	return Tokens.BG if Tokens.ACCENT.get_luminance() > 0.5 else Color("ffffff")


func _style_chip(b: Button, label: String) -> void:
	var font_size: int = Tokens.TYPE_XS if compact else Tokens.TYPE_SM
	var pad_h: float = 11.0 if compact else 15.0
	var pad_v: float = 5.0 if compact else 7.0
	var font: Font = Tokens.semibold(font_size)
	b.add_theme_font_override("font", font)
	b.add_theme_font_size_override("font_size", font_size)
	b.add_theme_color_override("font_color", Tokens.TEXT_MUTED)
	b.add_theme_color_override("font_hover_color", Tokens.TEXT)
	b.add_theme_color_override("font_pressed_color", _on_accent_color())
	b.add_theme_color_override("font_hover_pressed_color", _on_accent_color())
	b.add_theme_color_override("font_focus_color", _on_accent_color())
	b.add_theme_color_override("font_disabled_color", Tokens.with_alpha(Tokens.TEXT_MUTED, 0.45))
	b.add_theme_constant_override("outline_size", 0)
	var text_w: float = font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var text_h: float = font.get_height(font_size)
	b.custom_minimum_size = Vector2(ceilf(text_w) + pad_h * 2.0, ceilf(text_h) + pad_v * 2.0)


func _restyle_all() -> void:
	for b in _buttons:
		if is_instance_valid(b):
			_style_chip(b, b.text)
	_sync_indicator(true)


func _refresh_colors() -> void:
	var on_accent: Color = _on_accent_color()
	for i in range(_buttons.size()):
		var b: Button = _buttons[i]
		if not is_instance_valid(b):
			continue
		if i == selected:
			b.add_theme_color_override("font_color", on_accent)
			b.add_theme_color_override("font_hover_color", on_accent)
			b.add_theme_color_override("font_focus_color", on_accent)
		else:
			var hot: bool = (not b.disabled) and (b.is_hovered() or b.has_focus())
			b.add_theme_color_override("font_color", Tokens.TEXT if hot else Tokens.TEXT_MUTED)
			b.add_theme_color_override("font_hover_color", Tokens.TEXT)
			b.add_theme_color_override("font_focus_color", Tokens.TEXT)


func _sync_pressed() -> void:
	for i in range(_buttons.size()):
		var b: Button = _buttons[i]
		if is_instance_valid(b):
			b.set_pressed_no_signal(i == selected)


func _on_chip_pressed(b: Button) -> void:
	var index: int = _buttons.find(b)
	if index < 0:
		return
	if index == selected:
		# Clicking the active chip keeps it active (ButtonGroup, allow_unpress = false).
		b.set_pressed_no_signal(true)
		return
	selected = index
	item_selected.emit(index)


func _on_sort_children() -> void:
	if not _sorted_queued:
		_sorted_queued = true
		call_deferred("_sync_indicator", true)


func _on_resized() -> void:
	_sync_indicator(true)


func _selected_target_rect() -> Rect2:
	if selected < 0 or selected >= _buttons.size():
		return Rect2()
	var b: Button = _buttons[selected]
	if not is_instance_valid(b):
		return Rect2()
	return Rect2(b.position, b.size)


func _sync_indicator(snap: bool) -> void:
	_sorted_queued = false
	var target: Rect2 = _selected_target_rect()
	if target.size.x <= 0.0 or target.size.y <= 0.0:
		_indicator_shown = false
		_indicator_rect = Rect2()
		return
	if _indicator_tween != null and _indicator_tween.is_valid():
		_indicator_tween.kill()
	_indicator_tween = null
	if snap or not _indicator_shown or not Tokens.motion_enabled or not is_inside_tree():
		_indicator_shown = true
		_indicator_rect = target
		return
	_indicator_tween = create_tween()
	_indicator_tween.tween_property(self, "_indicator_rect", target, SLIDE_S) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _draw() -> void:
	if _indicator_shown and _indicator_rect.size.x > 0.5 and _indicator_rect.size.y > 0.5:
		var h: float = _indicator_rect.size.y
		var radius: int = int(round(minf(CHIP_RADIUS, h * 0.5)))
		var sb := StyleBoxFlat.new()
		sb.bg_color = Tokens.ACCENT
		sb.border_color = Tokens.mix(Tokens.ACCENT, Tokens.TEXT, 0.35)
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(radius)
		sb.corner_detail = 10
		sb.anti_aliasing = true
		sb.shadow_color = Tokens.with_alpha(Tokens.ACCENT, 0.34)
		sb.shadow_size = 7
		sb.shadow_offset = Vector2(0.0, 2.0)
		draw_style_box(sb, _indicator_rect)
