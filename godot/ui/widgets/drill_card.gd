class_name OTLDrillCard
extends PanelContainer
## Clickable drill card for the Instant Play Hub grid.
##
## Layout: number badge + title, 2-line summary, animated preview strip (plays on hover /
## focus), tag chips, difficulty pill + duration + weapon footer. Flagship cards get an
## amber 2 px border. A transparent overlay Button covers the whole card so a single click
## (or Enter/Space when focused) fires [signal selected].

signal selected(drill_id: String)

const Tokens = preload("res://ui/theme/tokens.gd")
const ThemeBuilder = preload("res://ui/theme/theme_builder.gd")
const Ui = preload("res://ui/ui_utils.gd")
const VectorIcon = preload("res://ui/widgets/vector_icon.gd")
const DrillPreview = preload("res://ui/widgets/drill_preview.gd")

const DIFFICULTY_LABELS: Dictionary = {"warmup": "Warm-Up", "competitive": "Competitive", "pro": "Pro"}

var drill_id: String = ""
var flagship: bool = false
var preset_key: String = "tac_fps"
var difficulty: String = "competitive"

var _hovered: bool = false
var _focused: bool = false
var _overlay: Button = null
var _title_text: String = ""
var _title_label: Label = null
var _arrow_icon: VectorIcon = null
var _preview: Control = null
var _hover_tween: Tween = null
var _badge: PanelContainer = null
var _badge_sb: StyleBoxFlat = null
var _pulse_t: float = 0.0

const HOVER_LIFT := 1.018
const LIFT_TIME_S := 0.10
## Flagship badge glow pulse: one full breathe cycle every 1.9 s.
const PULSE_PERIOD_S := 1.9


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	custom_minimum_size = Vector2(250.0, 218.0)
	_refresh_style()


## Populate from one `list_drills()` entry (see docs/bridge_layout.md).
func setup(d: Dictionary, preset: String = "tac_fps") -> void:
	drill_id = str(d.get("id", ""))
	flagship = bool(d.get("flagship", false))
	preset_key = preset
	difficulty = str(d.get("difficulty", "competitive"))
	_hovered = false
	_focused = false
	if _hover_tween != null and _hover_tween.is_valid():
		_hover_tween.kill()
	scale = Vector2.ONE
	Ui.clear_children(self)
	_overlay = null
	_title_label = null
	_arrow_icon = null
	_preview = null
	_badge = null
	_badge_sb = null
	_pulse_t = 0.0
	_build(d)
	_refresh_style()
	set_process(flagship)


func _build(d: Dictionary) -> void:
	var number: int = int(d.get("number", 0))
	var title: String = str(d.get("title", "Untitled drill"))
	var summary: String = str(d.get("summary", ""))
	var tags: Array = d.get("tags", []) if d.get("tags", []) is Array else []
	var duration_s: float = float(d.get("duration_s", 0.0))
	var weapon: String = str(d.get("weapon", "")).replace("_", " ")
	_title_text = title

	var margin := MarginContainer.new()
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_left", Tokens.SPACE_4)
	margin.add_theme_constant_override("margin_right", Tokens.SPACE_4)
	margin.add_theme_constant_override("margin_top", Tokens.SPACE_4)
	margin.add_theme_constant_override("margin_bottom", Tokens.SPACE_4)
	add_child(margin)

	var root: VBoxContainer = Ui.vbox(Tokens.SPACE_2)
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(root)

	# Header: number badge + title
	var header: HBoxContainer = Ui.hbox(Tokens.SPACE_2)
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(_make_badge(number))
	_title_label = Ui.label(title, Tokens.TYPE_MD, Tokens.TEXT, true)
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_title_label.clip_text = true
	_title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title_label.tooltip_text = title
	header.add_child(_title_label)
	root.add_child(header)

	# 2-line summary
	var summary_label: Label = Ui.label(summary, Tokens.TYPE_SM, Tokens.TEXT_MUTED, false)
	summary_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	summary_label.max_lines_visible = 2
	summary_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	summary_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	summary_label.custom_minimum_size = Vector2(0.0, 38.0)
	root.add_child(summary_label)

	# Animated hover preview strip (schematic of the drill's aim family)
	var preview := DrillPreview.new()
	preview.configure(str(d.get("axis", "")), str(d.get("archetype", "")))
	root.add_child(preview)
	_preview = preview

	# Tag chips (at most three, then "+N")
	var tag_row: HBoxContainer = Ui.hbox(6)
	tag_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var shown: int = 0
	for tag_value in tags:
		if shown >= 3:
			break
		var tag: String = str(tag_value)
		if tag.is_empty():
			continue
		tag_row.add_child(Ui.chip(tag.to_upper(), tag == "flagship"))
		shown += 1
	if tags.size() > shown:
		tag_row.add_child(Ui.chip("+%d" % (tags.size() - shown), false))
	root.add_child(tag_row)

	# Flexible gap so footers line up across a row
	var gap := Control.new()
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(gap)

	# Footer: duration + weapon
	var footer: HBoxContainer = Ui.hbox(Tokens.SPACE_2)
	footer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(_make_difficulty_pill())
	var duration_label: Label = Ui.label("%s s" % Ui.fmt_num(duration_s, 0), Tokens.TYPE_XS, Tokens.TEXT_MUTED, true)
	duration_label.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_XS))
	footer.add_child(duration_label)
	footer.add_child(Ui.label("·", Tokens.TYPE_XS, Tokens.BORDER, true))
	var weapon_label: Label = Ui.label(weapon, Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	weapon_label.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_XS))
	weapon_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	weapon_label.clip_text = true
	weapon_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	weapon_label.tooltip_text = weapon
	footer.add_child(weapon_label)
	_arrow_icon = VectorIcon.new()
	_arrow_icon.kind = "arrow"
	_arrow_icon.color = Tokens.ACCENT if flagship else Tokens.TEXT_MUTED
	_arrow_icon.size_px = 16.0
	footer.add_child(_arrow_icon)
	root.add_child(footer)

	# Full-card overlay button (fills the PanelContainer content rect, drawn on top)
	_overlay = Button.new()
	_overlay.text = ""
	_overlay.flat = true
	_overlay.focus_mode = Control.FOCUS_ALL
	_overlay.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_overlay.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_overlay.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_overlay.tooltip_text = "Start %s" % title
	_overlay.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	_overlay.add_theme_stylebox_override("hover", _overlay_style(Color(1.0, 1.0, 1.0, 0.025), 1, Color(0.0, 0.0, 0.0, 0.0), 0))
	_overlay.add_theme_stylebox_override("pressed", _overlay_style(Color(1.0, 1.0, 1.0, 0.055), 1, Color(0.0, 0.0, 0.0, 0.0), 0))
	_overlay.add_theme_stylebox_override("hover_pressed", _overlay_style(Color(1.0, 1.0, 1.0, 0.055), 1, Color(0.0, 0.0, 0.0, 0.0), 0))
	_overlay.add_theme_stylebox_override("focus", _overlay_style(Color(0.0, 0.0, 0.0, 0.0), 1, Tokens.ACCENT, 2))
	_overlay.add_theme_stylebox_override("disabled", StyleBoxEmpty.new())
	_overlay.pressed.connect(_on_pressed)
	_overlay.mouse_entered.connect(_on_mouse_entered)
	_overlay.mouse_exited.connect(_on_mouse_exited)
	_overlay.focus_entered.connect(_on_focus_entered)
	_overlay.focus_exited.connect(_on_focus_exited)
	add_child(_overlay)


## Difficulty tier pill: Warm-Up (green), Competitive (cyan), Pro (amber).
func _make_difficulty_pill() -> PanelContainer:
	var pill := PanelContainer.new()
	pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var tier: Color = Tokens.ACCENT_2
	match difficulty:
		"warmup":
			tier = Tokens.GOOD
		"pro":
			tier = Tokens.ACCENT
		_:
			tier = Tokens.ACCENT_2
	var sb: StyleBoxFlat = ThemeBuilder.panel_style(Tokens.with_alpha(tier, 0.14), Tokens.RADIUS_SM, Tokens.with_alpha(tier, 0.55))
	sb.content_margin_left = 6.0
	sb.content_margin_right = 6.0
	sb.content_margin_top = 1.0
	sb.content_margin_bottom = 1.0
	pill.add_theme_stylebox_override("panel", sb)
	var label_text: String = str(DIFFICULTY_LABELS.get(difficulty, difficulty.capitalize()))
	var tier_label: Label = Ui.label(label_text, Tokens.TYPE_XS - 1, tier, true)
	pill.add_child(tier_label)
	pill.tooltip_text = "Difficulty tier: %s" % label_text
	return pill


func _make_badge(number: int) -> PanelContainer:
	var badge := PanelContainer.new()
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var bg: Color = Tokens.ACCENT if flagship else Tokens.SURFACE_3
	var border: Color = Tokens.ACCENT if flagship else Tokens.BORDER
	var sb: StyleBoxFlat = ThemeBuilder.panel_style(bg, Tokens.RADIUS_SM, border)
	sb.content_margin_left = 7.0
	sb.content_margin_right = 7.0
	sb.content_margin_top = 2.0
	sb.content_margin_bottom = 2.0
	if flagship:
		# Breathing amber glow behind the badge; driven from _process while animations are on.
		sb.shadow_color = Tokens.with_alpha(Tokens.ACCENT, 0.24)
		sb.shadow_size = 4
		sb.shadow_offset = Vector2(0.0, 0.0)
		_badge = badge
		_badge_sb = sb
	badge.add_theme_stylebox_override("panel", sb)
	var num_label: Label = Ui.label("%02d" % number, Tokens.TYPE_XS, Tokens.BG if flagship else Tokens.TEXT, true)
	num_label.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_XS))
	badge.add_child(num_label)
	return badge


## Flagship cards breathe: the amber glow behind the number badge swells and relaxes.
## Processing is enabled only for flagship cards and rests while a drill is running.
func _process(delta: float) -> void:
	if _badge_sb == null or _badge == null or not is_instance_valid(_badge):
		return
	if not Tokens.motion_enabled:
		_badge_sb.shadow_color = Tokens.with_alpha(Tokens.ACCENT, 0.22)
		_badge_sb.shadow_size = 4
		return
	_pulse_t = fmod(_pulse_t + delta / PULSE_PERIOD_S, 1.0)
	var wave: float = 0.5 - 0.5 * cos(_pulse_t * TAU)
	_badge_sb.shadow_color = Tokens.with_alpha(Tokens.ACCENT, 0.10 + 0.44 * wave)
	_badge_sb.shadow_size = int(round(2.0 + 9.0 * wave))


func _overlay_style(bg: Color, radius: int, border: Color, border_width: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_width)
	sb.set_corner_radius_all(radius)
	sb.corner_detail = 6
	sb.anti_aliasing = true
	return sb


func _refresh_style() -> void:
	var sb: StyleBoxFlat
	var hot: bool = _hovered or _focused
	if flagship:
		var bg: Color = Tokens.SURFACE_3 if hot else Tokens.SURFACE_2
		var border: Color = Tokens.mix(Tokens.ACCENT, Tokens.ACCENT_2, 0.75) if hot else Tokens.ACCENT
		sb = ThemeBuilder.panel_style(bg, Tokens.RADIUS_MD, border)
		sb.set_border_width_all(2)
	else:
		var bg2: Color = Tokens.SURFACE_2 if hot else Tokens.SURFACE_1
		var border2: Color = Tokens.ACCENT_2 if hot else Tokens.BORDER
		sb = ThemeBuilder.panel_style(bg2, Tokens.RADIUS_MD, border2)
		sb.set_border_width_all(1)
	if hot:
		# Cyan rim glow while the card is hovered or focused.
		sb.shadow_color = Tokens.with_alpha(Tokens.ACCENT_2, 0.26)
		sb.shadow_size = 16
		sb.shadow_offset = Vector2(0.0, 5.0)
	sb.content_margin_left = 0.0
	sb.content_margin_right = 0.0
	sb.content_margin_top = 0.0
	sb.content_margin_bottom = 0.0
	add_theme_stylebox_override("panel", sb)
	# Hover / focus affordances inside the card: title and arrow warm up to the accent.
	if _title_label != null:
		var title_col: Color = Tokens.TEXT
		if _hovered or _focused:
			title_col = Tokens.ACCENT if flagship else Tokens.ACCENT_2
		_title_label.add_theme_color_override("font_color", title_col)
	if _arrow_icon != null:
		var arrow_col: Color = Tokens.TEXT_MUTED
		if flagship:
			arrow_col = Tokens.ACCENT
		elif _hovered or _focused:
			arrow_col = Tokens.ACCENT_2
		_arrow_icon.color = arrow_col


func _animate_lift(raised: bool) -> void:
	if not is_inside_tree():
		return
	pivot_offset = size * 0.5
	if _hover_tween != null and _hover_tween.is_valid():
		_hover_tween.kill()
	var target_scale: float = HOVER_LIFT if raised else 1.0
	if not Tokens.motion_enabled:
		scale = Vector2(target_scale, target_scale)
		return
	_hover_tween = create_tween()
	_hover_tween.set_ease(Tween.EASE_OUT)
	_hover_tween.set_trans(Tween.TRANS_CUBIC)
	_hover_tween.tween_property(self, "scale", Vector2(target_scale, target_scale), LIFT_TIME_S)


func _on_pressed() -> void:
	if drill_id.is_empty():
		return
	selected.emit(drill_id)


func _sync_preview() -> void:
	if _preview != null and is_instance_valid(_preview):
		_preview.call("set_playing", _hovered or _focused)


func _on_mouse_entered() -> void:
	_hovered = true
	_refresh_style()
	_animate_lift(true)
	_sync_preview()


func _on_mouse_exited() -> void:
	_hovered = false
	_refresh_style()
	_animate_lift(false)
	_sync_preview()


func _on_focus_entered() -> void:
	_focused = true
	_refresh_style()
	_sync_preview()


func _on_focus_exited() -> void:
	_focused = false
	_refresh_style()
	_sync_preview()
