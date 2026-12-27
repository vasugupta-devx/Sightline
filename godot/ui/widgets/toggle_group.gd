class_name OTLToggleGroup
extends HFlowContainer
## Segmented pill selector built from toggle buttons - the clean replacement for the
## short OptionButton dropdowns (presets, graphics, theme, ...).
##
## Mirrors the slice of the OptionButton API the views used: add_item(label, tooltip),
## clear(), select(index), selected, item_count, get_item_text(i) and
## signal item_selected(index). select() is silent; item_selected fires only when the
## user clicks a different chip, exactly like OptionButton.

signal item_selected(index: int)

const Tokens = preload("res://ui/theme/tokens.gd")

## Smaller pill size for dense toolbars.
var compact: bool = false:
	set(value):
		compact = value
		_apply_variation()

## Index of the selected chip, or -1 when empty. Assigning is silent (no signal).
var selected: int = -1:
	set(index):
		selected = clampi(index, -1, _buttons.size() - 1)
		_sync_pressed()

## Number of chips currently in the group.
var item_count: int:
	get:
		return _buttons.size()

var _buttons: Array[Button] = []
var _group: ButtonGroup = null


func _init() -> void:
	add_theme_constant_override("h_separation", 6)
	add_theme_constant_override("v_separation", 6)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_group = ButtonGroup.new()


## Append a chip. [param tooltip] is optional hover text.
func add_item(label: String, tooltip: String = "") -> void:
	var b := Button.new()
	b.text = label
	b.tooltip_text = tooltip
	b.toggle_mode = true
	b.button_group = _group
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.action_mode = BaseButton.ACTION_MODE_BUTTON_RELEASE
	b.focus_mode = Control.FOCUS_ALL
	_buttons.append(b)
	b.button_pressed = _buttons.size() - 1 == selected
	b.pressed.connect(_on_chip_pressed.bind(b))
	_apply_variation_to(b)
	add_child(b)


## Remove every chip and reset the selection to -1 (silent).
func clear() -> void:
	for b in _buttons:
		if is_instance_valid(b):
			remove_child(b)
			b.queue_free()
	_buttons.clear()
	selected = -1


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


func _variation() -> StringName:
	return &"ToggleChipCompact" if compact else &"ToggleChip"


func _apply_variation() -> void:
	for b in _buttons:
		if is_instance_valid(b):
			_apply_variation_to(b)


func _apply_variation_to(b: Button) -> void:
	b.theme_type_variation = _variation()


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
