class_name OTLSettingsView
extends VBoxContainer
## Settings: appearance (UI theme), aim & sensitivity (game, sens, DPI), crosshair builder
## with live preview, display/aspect/FOV, graphics, HUD & firing, audio mixes and
## telemetry database controls. Persists to `user://settings.cfg` on every change.
## Short option lists are OTLSegmentedPillGroup sliding pills; long lists (14 aim games)
## wrap. Switches are OTLSquashToggle and sliders OTLPrecisionSlider.
##
## Signals:
##   aim_changed(cfg)               cfg = {game_id, game_name, sens, dpi, deg_per_count}
##   crosshair_changed(cfg)         cfg = {length, gap, thickness, dot, color, outline}
##   display_settings_changed(cfg)  cfg = {aspect, aspect_label, aspect_w, aspect_h,
##                                         target_outline, fov}
##   ui_theme_changed(key)          key = one of OTLTokens.THEME_ORDER (already saved to [ui] theme)
##   hud_settings_changed(cfg)      cfg = {realistic_mag_cap, recoil_ghost} (both off by default)

signal aim_changed(cfg: Dictionary)
signal crosshair_changed(cfg: Dictionary)
signal display_settings_changed(cfg: Dictionary)
signal graphics_changed(cfg: Dictionary)
signal hud_settings_changed(cfg: Dictionary)
signal ui_theme_changed(key: String)
## Transient notification request for the shell's toast host: (text, kind).
signal toast_requested(text: String, kind: String)

const Tokens = preload("res://ui/theme/tokens.gd")
const ThemeBuilder = preload("res://ui/theme/theme_builder.gd")
const Ui = preload("res://ui/ui_utils.gd")
const ToggleGroup = preload("res://ui/components/segmented_pill_group.gd")
const CrosshairPreview = preload("res://ui/widgets/crosshair_preview.gd")
const CrosshairCode = preload("res://ui/crosshair_code.gd")
const SquashToggle = preload("res://ui/components/squash_toggle.gd")
const PrecisionSlider = preload("res://ui/components/precision_slider.gd")

const SETTINGS_PATH := "user://settings.cfg"
const DEFAULT_DB_PATH := "user://telemetry.db"
const OFFLINE_TEXT := "Telemetry bridge offline - build gdext_bridge (tools/setup)"
const CODE_STATUS_DEFAULT := "Share a crosshair: copy your code, or paste an OTL1-… code or a Valorant profile code (0;s;1;P;…) above."

const ASPECT_KEYS: Array[String] = ["native_16_9", "stretch_4_3", "aspect_16_10", "aspect_21_9"]
const ASPECT_LABELS: Array[String] = ["Native 16:9", "4:3 stretched", "16:10", "21:9"]
const ASPECT_RATIOS: Array = [[16.0, 9.0], [4.0, 3.0], [16.0, 10.0], [21.0, 9.0]]

const CROSSHAIR_COLORS: Array[Color] = [
	Color("ffb020"), Color("38d3f2"), Color("e8ecf2"), Color("3ddc97"), Color("ff5ac8"), Color("ff5c6c"),
]
# Target silhouette outline presets (mirrors OTLTargetVisual.OUTLINE_PRESETS; persisted as
# [targets] outline in user://settings.cfg).
const OUTLINE_PRESET_KEYS: Array[String] = ["cyan", "magenta", "yellow", "red", "off"]
const OUTLINE_PRESET_LABELS: Array[String] = ["Cyan", "Magenta", "Yellow", "Red", "Off"]
const OUTLINE_PRESET_SWATCH: Array[Color] = [
	Color(0.22, 0.83, 0.95), Color(0.98, 0.30, 0.78), Color(1.0, 0.90, 0.25),
	Color(1.0, 0.27, 0.24), Color(0.0, 0.0, 0.0, 0.0),
]
const AUDIO_KEYS: Array[String] = ["master", "sfx", "ui", "cues"]
const AUDIO_CAPTIONS: Array[String] = ["Master", "SFX", "UI", "Cues"]

# Graphics presets (persisted as [graphics] preset / low_latency in user://settings.cfg).
# Godot 4.8 has no built-in NVIDIA DLSS/DLAA, Ray Reconstruction or Reflex; the presets use
# Godot-native equivalents (supersampling / TAA, SSIL bounce light, VSync-off low latency).
const GRAPHICS_PRESET_KEYS: Array[String] = ["performance", "balanced", "quality", "ultra", "vibrant"]
const GRAPHICS_PRESET_LABELS: Array[String] = [
	"Performance — 85% render, 2× MSAA + FXAA",
	"Balanced — native, 2× MSAA (crisp AA)",
	"Quality — + TAA + SSIL bounce light",
	"Ultra — 125% supersampled (DLAA-like)",
	"Vibrant — rich colour grade, 4× MSAA + FXAA + SSIL",
]
## Short chip labels for the preset toggle group (full descriptions are chip tooltips).
const GRAPHICS_PRESET_SHORT: Array[String] = ["Performance", "Balanced", "Quality", "Ultra", "Vibrant"]
const GRAPHICS_DEFAULT_PRESET := "balanced"
# Backdrops (sky + lighting moods), persisted as [graphics] background. The key order and
# labels live in OTLWorldEnv.BACKDROPS / BACKDROP_ORDER so the dropdown and the renderer
# can never drift apart.
const GRAPHICS_DEFAULT_BACKGROUND := "dusk"

# Aim model defaults (must match main.gd: AIM_REFERENCE_GAME / AIM_DEFAULT_SENS / AIM_DEFAULT_DPI).
const AIM_DEFAULT_GAME := "cs2"
const AIM_DEFAULT_SENS := 1.0
const AIM_DEFAULT_DPI := 800.0
# Offline fallback yaw for the default reference game (deg per count at sensitivity 1.0).
const AIM_FALLBACK_YAW_DEG := 0.022

# Built-in defaults: the single source of truth for the initial state AND "Reset to Defaults".
const CH_DEFAULT_LENGTH := 6.0
const CH_DEFAULT_GAP := 3.0
const CH_DEFAULT_THICKNESS := 2.0
const CH_DEFAULT_DOT := true
const CH_DEFAULT_COLOR := Color("ffb020")
const CH_DEFAULT_OUTLINE := true
const DISPLAY_DEFAULT_ASPECT := "native_16_9"
const DISPLAY_DEFAULT_FOV := 100.0
const TARGET_DEFAULT_OUTLINE := "off"
const AUDIO_DEFAULTS: Dictionary = {"master": 80.0, "sfx": 85.0, "ui": 75.0, "cues": 80.0}
# HUD & firing defaults (persisted as [hud] realistic_mag_cap / recoil_ghost). Both off:
# bottomless magazines and no recoil ghost trace until the player opts in.
const HUD_DEFAULT_REALISTIC_MAG_CAP := false
const HUD_DEFAULT_RECOIL_GHOST := false

# Persisted state (defaults)
var _ch_length: float = CH_DEFAULT_LENGTH
var _ch_gap: float = CH_DEFAULT_GAP
var _ch_thickness: float = CH_DEFAULT_THICKNESS
var _ch_dot: bool = CH_DEFAULT_DOT
var _ch_color: Color = CH_DEFAULT_COLOR
var _ch_outline: bool = CH_DEFAULT_OUTLINE

var _aspect_index: int = 0
var _target_outline: String = TARGET_DEFAULT_OUTLINE
var _display_fov: float = DISPLAY_DEFAULT_FOV

var _audio: Dictionary = AUDIO_DEFAULTS.duplicate()

var _graphics_preset: String = GRAPHICS_DEFAULT_PRESET
var _graphics_low_latency: bool = false
var _graphics_background: String = GRAPHICS_DEFAULT_BACKGROUND

var _hud_realistic_mag_cap: bool = HUD_DEFAULT_REALISTIC_MAG_CAP
var _hud_recoil_ghost: bool = HUD_DEFAULT_RECOIL_GHOST

var _aim_game_id: String = AIM_DEFAULT_GAME
var _aim_sens: float = AIM_DEFAULT_SENS
var _aim_dpi: float = AIM_DEFAULT_DPI

var _db_path_value: String = DEFAULT_DB_PATH

# UI colour theme ([ui] theme in user://settings.cfg; one of OTLTokens.THEME_ORDER).
var _ui_theme: String = Tokens.THEME_DEFAULT

# Nodes
var _aim_games: Array = []
var _aim_game_option: ToggleGroup = null
var _aim_sens_edit: LineEdit = null
var _aim_dpi_edit: LineEdit = null
var _aim_status: Label = null
var _aim_tiles: Dictionary = {}
var _aim_readout: Dictionary = {}
var _preview: OTLCrosshairPreview = null
var _ch_sliders: Dictionary = {}
var _ch_value_labels: Dictionary = {}
var _crosshair_swatches: Array = []
var _dot_check: SquashToggle = null
var _outline_check: SquashToggle = null
var _code_edit: LineEdit = null
var _code_export_edit: LineEdit = null
var _code_status: Label = null
var _aspect_option: ToggleGroup = null
var _outline_buttons: Array = []
var _fov_slider: PrecisionSlider = null
var _fov_value_label: Label = null
var _audio_sliders: Dictionary = {}
var _audio_value_labels: Dictionary = {}
var _graphics_option: ToggleGroup = null
var _low_latency_check: SquashToggle = null
var _background_option: ToggleGroup = null
var _theme_group: ToggleGroup = null
var _theme_hint: Label = null
var _theme_swatches: Array[PanelContainer] = []
var _theme_preview: PanelContainer = null
var _theme_preview_dot: ColorRect = null
var _theme_preview_label: Label = null
var _theme_preview_chip: PanelContainer = null
var _theme_preview_chip_label: Label = null
var _graphics_status: Label = null
var _realistic_mag_check: SquashToggle = null
var _recoil_ghost_check: SquashToggle = null
var _db_path_edit: LineEdit = null
var _db_status: Label = null
var _reset_btn: Button = null
var _reset_status: Label = null


func _ready() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", Tokens.SPACE_4)

	_load_settings()

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.follow_focus = true
	add_child(scroll)

	var content: VBoxContainer = Ui.vbox(Tokens.SPACE_4)
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(content)

	content.add_child(Ui.label("Settings", Tokens.TYPE_XL, Tokens.TEXT, true))
	var subtitle: Label = Ui.label("Tune your aim, crosshair, display, graphics and audio. Changes apply immediately and are saved to user://settings.cfg.", Tokens.TYPE_SM, Tokens.TEXT_MUTED, false)
	subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(subtitle)

	_build_appearance_section(content)
	_build_aim_section(content)
	_build_crosshair_section(content)
	_build_display_section(content)
	_build_graphics_section(content)
	_build_hud_section(content)
	_build_audio_section(content)
	_build_data_section(content)
	_build_reset_section(content)
	_build_about_footer(content)

	_update_preview()
	_refresh_telemetry_status()
	_refresh_theme_preview()
	# Populate the aim-game toggle chips only after the Aim card exists.
	_load_aim_games()
	_refresh_aim_readout()


func _services() -> Node:
	return get_node_or_null("/root/Services")


# ---------------------------------------------------------------------------
# Public config getters
# ---------------------------------------------------------------------------

## Active aim profile: {game_id, game_name, sens, dpi, deg_per_count}.
func aim_config() -> Dictionary:
	return {
		"game_id": _aim_game_id,
		"game_name": _aim_game_name(),
		"sens": _aim_sens,
		"dpi": _aim_dpi,
		"deg_per_count": float(_aim_readout.get("deg_per_count", AIM_FALLBACK_YAW_DEG * _aim_sens)),
	}


## Re-read the `[aim]` section from disk and refresh the Aim & Sensitivity controls.
## Called by the shell whenever Settings is shown (the Calibrator also writes `[aim]`).
func sync_aim_profile() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) == OK:
		_aim_game_id = str(cfg.get_value("aim", "game_id", AIM_DEFAULT_GAME)).strip_edges()
		if _aim_game_id.is_empty():
			_aim_game_id = AIM_DEFAULT_GAME
		var sens_v: float = float(cfg.get_value("aim", "sens", AIM_DEFAULT_SENS))
		var dpi_v: float = float(cfg.get_value("aim", "dpi", AIM_DEFAULT_DPI))
		_aim_sens = sens_v if sens_v > 0.0 else AIM_DEFAULT_SENS
		_aim_dpi = dpi_v if dpi_v > 0.0 else AIM_DEFAULT_DPI
	if _aim_sens_edit != null and not _aim_sens_edit.has_focus():
		_aim_sens_edit.text = _fmt_aim_sens(_aim_sens)
	if _aim_dpi_edit != null and not _aim_dpi_edit.has_focus():
		_aim_dpi_edit.text = _fmt_aim_dpi(_aim_dpi)
	_sync_aim_game_option()
	_refresh_aim_readout()


func crosshair_config() -> Dictionary:
	return {
		"length": _ch_length,
		"gap": _ch_gap,
		"thickness": _ch_thickness,
		"dot": _ch_dot,
		"color": _ch_color,
		"outline": _ch_outline,
	}


func display_config() -> Dictionary:
	var ratio: Array = ASPECT_RATIOS[clampi(_aspect_index, 0, ASPECT_RATIOS.size() - 1)]
	return {
		"aspect": ASPECT_KEYS[clampi(_aspect_index, 0, ASPECT_KEYS.size() - 1)],
		"aspect_label": ASPECT_LABELS[clampi(_aspect_index, 0, ASPECT_LABELS.size() - 1)],
		"aspect_w": float(ratio[0]),
		"aspect_h": float(ratio[1]),
		"target_outline": _target_outline,
		"fov": _display_fov,
	}


## Active graphics config: {preset, low_latency, background}.
func graphics_config() -> Dictionary:
	return {
		"preset": _graphics_preset,
		"low_latency": _graphics_low_latency,
		"background": _graphics_background,
	}


# ---------------------------------------------------------------------------
# Appearance section (UI colour theme with live swatch preview)
# ---------------------------------------------------------------------------

func _build_appearance_section(parent: VBoxContainer) -> void:
	var card: PanelContainer = Ui.card()
	var v: VBoxContainer = Ui.vbox(Tokens.SPACE_3)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_child(v)

	var head: HBoxContainer = Ui.hbox(Tokens.SPACE_2)
	head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(Ui.card_title("Appearance"))
	head.add_child(Ui.spacer())
	head.add_child(Ui.chip("LIVE · APPLIES IMMEDIATELY", true))
	v.add_child(head)

	var note: Label = Ui.label("Choose a colour theme for the menus. Frosted-glass surfaces, hairline edges and accent colours update the moment you pick one. The in-drill HUD keeps its high-contrast dark palette so it stays readable over the arena.", Tokens.TYPE_SM, Tokens.TEXT_MUTED, false)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(note)

	var theme_col: VBoxContainer = Ui.vbox(Tokens.SPACE_1)
	theme_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	theme_col.add_child(Ui.label("Interface theme", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false))
	_theme_group = ToggleGroup.new()
	_theme_group.name = "ThemeToggleGroup"
	for key in Tokens.THEME_ORDER:
		_theme_group.add_item(Tokens.theme_label(str(key)), Tokens.theme_hint(str(key)))
	_theme_group.select(maxi(0, Tokens.THEME_ORDER.find(_ui_theme)))
	_theme_group.tooltip_text = "UI colour theme for every menu and panel (saved as [ui] theme)"
	_theme_group.item_selected.connect(_on_theme_selected)
	theme_col.add_child(_theme_group)
	_theme_hint = Ui.label("", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	_theme_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	theme_col.add_child(_theme_hint)
	v.add_child(theme_col)

	# Live preview strip: five palette swatches + a mini glass card in the chosen theme.
	var preview_row: HBoxContainer = Ui.hbox(Tokens.SPACE_2)
	preview_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview_row.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_theme_swatches.clear()
	var swatch_names: Array[String] = ["Background", "Glass surface", "Accent", "Secondary accent", "Text"]
	for i in range(swatch_names.size()):
		var sw := PanelContainer.new()
		sw.custom_minimum_size = Vector2(30.0, 22.0)
		sw.mouse_filter = Control.MOUSE_FILTER_IGNORE
		sw.tooltip_text = swatch_names[i]
		_theme_swatches.append(sw)
		preview_row.add_child(sw)
	preview_row.add_child(Ui.spacer())

	_theme_preview = PanelContainer.new()
	_theme_preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_theme_preview.tooltip_text = "Preview: frosted glass card with the theme's text and accent colours"
	var pv: HBoxContainer = Ui.hbox(8)
	pv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pv.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_theme_preview_dot = ColorRect.new()
	_theme_preview_dot.custom_minimum_size = Vector2(8.0, 8.0)
	_theme_preview_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_theme_preview_dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pv.add_child(_theme_preview_dot)
	_theme_preview_label = Ui.label("Glass card · Aa", Tokens.TYPE_XS, null, true)
	pv.add_child(_theme_preview_label)
	_theme_preview_chip = PanelContainer.new()
	_theme_preview_chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_theme_preview_chip_label = Ui.label("Chip", Tokens.TYPE_XS, null, true)
	_theme_preview_chip.add_child(_theme_preview_chip_label)
	pv.add_child(_theme_preview_chip)
	_theme_preview.add_child(pv)
	preview_row.add_child(_theme_preview)
	v.add_child(preview_row)

	parent.add_child(card)


## Hairline edge that stays visible on both light and dark preview tiles.
func _preview_edge(fill: Color) -> Color:
	return Color(0.0, 0.0, 0.0, 0.30) if fill.get_luminance() > 0.5 else Color(1.0, 1.0, 1.0, 0.24)


## Redraw the swatch strip + mini glass card from _ui_theme (candidate palette; works
## before the shell has rebuilt its Theme, so the preview is instant on click).
func _refresh_theme_preview() -> void:
	var key: String = Tokens.normalize_theme(_ui_theme)
	var sw: Array[Color] = Tokens.theme_swatch(key)
	if _theme_hint != null:
		_theme_hint.text = "%s — %s" % [Tokens.theme_label(key), Tokens.theme_hint(key)]
	for i in range(_theme_swatches.size()):
		var tile: PanelContainer = _theme_swatches[i]
		if tile == null or i >= sw.size():
			continue
		var fill: Color = sw[i]
		var sb: StyleBoxFlat = ThemeBuilder.panel_style(fill, 7, _preview_edge(fill), false)
		sb.content_margin_left = 0.0
		sb.content_margin_right = 0.0
		sb.content_margin_top = 0.0
		sb.content_margin_bottom = 0.0
		tile.add_theme_stylebox_override("panel", sb)
	if _theme_preview != null:
		# Mini frosted card drawn with the candidate theme's glass, text and accent colours.
		var glass: Color = sw[1]
		var card_sb: StyleBoxFlat = ThemeBuilder.panel_style(glass, 12, _preview_edge(glass), false)
		card_sb.content_margin_left = 12.0
		card_sb.content_margin_right = 12.0
		card_sb.content_margin_top = 7.0
		card_sb.content_margin_bottom = 7.0
		_theme_preview.add_theme_stylebox_override("panel", card_sb)
	if _theme_preview_dot != null:
		_theme_preview_dot.color = sw[2]
	if _theme_preview_label != null:
		_theme_preview_label.add_theme_color_override("font_color", sw[4])
	if _theme_preview_chip != null:
		var chip_sb: StyleBoxFlat = ThemeBuilder.panel_style(Tokens.with_alpha(sw[2], 0.20), 12, sw[2], false)
		chip_sb.content_margin_left = 9.0
		chip_sb.content_margin_right = 9.0
		chip_sb.content_margin_top = 2.0
		chip_sb.content_margin_bottom = 2.0
		_theme_preview_chip.add_theme_stylebox_override("panel", chip_sb)
	if _theme_preview_chip_label != null:
		_theme_preview_chip_label.add_theme_color_override("font_color", sw[2])


## A theme chip was clicked: update the preview, persist [ui] theme, then tell the shell
## to rebuild its Theme + views (emitted last: the shell frees this view while rebuilding).
func _on_theme_selected(index: int) -> void:
	if index < 0 or index >= Tokens.THEME_ORDER.size():
		return
	var key: String = Tokens.normalize_theme(Tokens.THEME_ORDER[index])
	if key == _ui_theme:
		return
	_ui_theme = key
	_refresh_theme_preview()
	_save_settings()
	ui_theme_changed.emit(_ui_theme)


# ---------------------------------------------------------------------------
# Aim & Sensitivity section
# ---------------------------------------------------------------------------

func _build_aim_section(parent: VBoxContainer) -> void:
	var card: PanelContainer = Ui.card()
	var v: VBoxContainer = Ui.vbox(Tokens.SPACE_3)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_child(v)

	var head: HBoxContainer = Ui.hbox(Tokens.SPACE_2)
	head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(Ui.card_title("Aim & Sensitivity"))
	head.add_child(Ui.spacer())
	head.add_child(Ui.chip("LIVE · APPLIES IMMEDIATELY", true))
	v.add_child(head)

	var note: Label = Ui.label("Pick the game you play, then type its in-game sensitivity and your mouse DPI. Every drill converts your real mouse movement with this profile, so flicks and tracking transfer to your game.", Tokens.TYPE_SM, Tokens.TEXT_MUTED, false)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(note)

	# Game picker: wrapped toggle chips on their own full-width row (14 games).
	var game_col: VBoxContainer = Ui.vbox(Tokens.SPACE_1)
	game_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	game_col.add_child(Ui.label("Game", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false))
	_aim_game_option = ToggleGroup.new()
	_aim_game_option.name = "AimGameToggleGroup"
	_aim_game_option.tooltip_text = "The game whose yaw (deg per count) is used as this trainer's aim model"
	_aim_game_option.item_selected.connect(_on_aim_game_selected)
	game_col.add_child(_aim_game_option)
	v.add_child(game_col)

	var row: HBoxContainer = Ui.hbox(Tokens.SPACE_3)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	# Sensitivity
	var sens_col: VBoxContainer = Ui.vbox(Tokens.SPACE_1)
	sens_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sens_col.add_child(Ui.label("Sensitivity (in-game)", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false))
	_aim_sens_edit = LineEdit.new()
	_aim_sens_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_aim_sens_edit.custom_minimum_size = Vector2(120.0, 38.0)
	_aim_sens_edit.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_SM))
	_aim_sens_edit.placeholder_text = "e.g. 1.0"
	_aim_sens_edit.tooltip_text = "Your hipfire sensitivity in the selected game"
	_aim_sens_edit.text = _fmt_aim_sens(_aim_sens)
	_aim_sens_edit.text_changed.connect(_on_aim_sens_changed)
	_aim_sens_edit.text_submitted.connect(_on_aim_field_submitted)
	_aim_sens_edit.focus_exited.connect(_on_aim_field_committed)
	sens_col.add_child(_aim_sens_edit)
	row.add_child(sens_col)

	# DPI
	var dpi_col: VBoxContainer = Ui.vbox(Tokens.SPACE_1)
	dpi_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dpi_col.add_child(Ui.label("Mouse DPI", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false))
	_aim_dpi_edit = LineEdit.new()
	_aim_dpi_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_aim_dpi_edit.custom_minimum_size = Vector2(120.0, 38.0)
	_aim_dpi_edit.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_SM))
	_aim_dpi_edit.placeholder_text = "e.g. 800"
	_aim_dpi_edit.tooltip_text = "Your mouse's DPI / CPI setting (used for cm/360 and eDPI)"
	_aim_dpi_edit.text = _fmt_aim_dpi(_aim_dpi)
	_aim_dpi_edit.text_changed.connect(_on_aim_dpi_changed)
	_aim_dpi_edit.text_submitted.connect(_on_aim_field_submitted)
	_aim_dpi_edit.focus_exited.connect(_on_aim_field_committed)
	dpi_col.add_child(_aim_dpi_edit)
	row.add_child(dpi_col)
	v.add_child(row)

	# Live conversion readout: cm/360, in/360, eDPI, deg per count.
	var tiles: HBoxContainer = Ui.hbox(Tokens.SPACE_2)
	tiles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for spec in [["cm360", "CM / 360°"], ["in360", "IN / 360°"], ["edpi", "eDPI"], ["dpc", "DEG / COUNT"]]:
		var pair: Array = spec
		var tile: Dictionary = Ui.stat_tile(str(pair[1]))
		_aim_tiles[str(pair[0])] = tile["value"] as Label
		tiles.add_child(tile["root"] as Control)
	v.add_child(tiles)

	_aim_status = Ui.label("", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	_aim_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_aim_status)
	parent.add_child(card)


func _fmt_aim_sens(value: float) -> String:
	return "%.3f" % value


func _fmt_aim_dpi(value: float) -> String:
	return str(int(round(value)))


func _aim_game_name() -> String:
	for entry in _aim_games:
		if entry is Dictionary and str((entry as Dictionary).get("id", "")) == _aim_game_id:
			return str((entry as Dictionary).get("name", _aim_game_id))
	return _aim_game_id.to_upper() if not _aim_game_id.is_empty() else AIM_DEFAULT_GAME.to_upper()


## Fill the game dropdown from input_cal.list_games(); falls back to the saved game offline.
func _load_aim_games() -> void:
	_aim_games = []
	var cal_node: Node = Ui.bridge(_services(), "input_cal")
	if cal_node != null:
		var data: Dictionary = Ui.parse_dict(cal_node.call("list_games"))
		var games_value: Variant = data.get("games", [])
		if games_value is Array:
			for g in (games_value as Array):
				if g is Dictionary:
					var gd: Dictionary = g
					var gid: String = str(gd.get("id", "")).strip_edges()
					if gid.is_empty():
						continue
					_aim_games.append({
						"id": gid,
						"name": str(gd.get("name", gid)),
						"sens_min": float(gd.get("sens_min", 0.0)),
						"sens_max": float(gd.get("sens_max", 0.0)),
						"sens_unit": str(gd.get("sens_unit", "decimal")),
					})
	var found: bool = false
	for entry in _aim_games:
		if str((entry as Dictionary).get("id", "")) == _aim_game_id:
			found = true
			break
	if not found:
		# Keep the saved profile selectable even when the bridge is offline or lacks the id.
		_aim_games.append({"id": _aim_game_id, "name": _aim_game_id.to_upper(), "sens_min": 0.0, "sens_max": 0.0, "sens_unit": "decimal"})
	if _aim_game_option == null:
		return
	_fill_aim_game_items()
	_sync_aim_game_option()


## (Re)fill the aim-game toggle chips from _aim_games; the full game name is the tooltip.
func _fill_aim_game_items() -> void:
	if _aim_game_option == null:
		return
	_aim_game_option.clear()
	for entry in _aim_games:
		var gname: String = str((entry as Dictionary).get("name", ""))
		_aim_game_option.add_item(gname, "Use %s as the aim model (yaw per count)" % gname)


func _sync_aim_game_option() -> void:
	if _aim_game_option == null:
		return
	var selected: int = -1
	for i in range(_aim_games.size()):
		if str((_aim_games[i] as Dictionary).get("id", "")) == _aim_game_id:
			selected = i
			break
	if selected < 0:
		_aim_games.append({"id": _aim_game_id, "name": _aim_game_id.to_upper(), "sens_min": 0.0, "sens_max": 0.0, "sens_unit": "decimal"})
		selected = _aim_games.size() - 1
	if _aim_game_option.item_count != _aim_games.size():
		# Rebuild if the list drifted from the toggle group (e.g. games loaded while it was empty).
		_fill_aim_game_items()
	if _aim_game_option.item_count > selected and _aim_game_option.selected != selected:
		_aim_game_option.select(selected)


## Recompute the live readout from input_cal.to_cm360 (or the offline fallback).
func _refresh_aim_readout() -> void:
	var info: Dictionary = {}
	var cal_node: Node = Ui.bridge(_services(), "input_cal")
	if cal_node != null and _aim_sens > 0.0 and _aim_dpi > 0.0:
		info = Ui.parse_dict(cal_node.call("to_cm360", _aim_game_id, _aim_sens, _aim_dpi, 1.0))
	var online: bool = not info.is_empty()
	if not online:
		var dpc_f: float = AIM_FALLBACK_YAW_DEG * _aim_sens
		var in360_f: float = 360.0 / maxf(dpc_f, 0.000001) / _aim_dpi
		info = {
			"deg_per_count": dpc_f,
			"cm360": in360_f * 2.54,
			"in360": in360_f,
			"edpi": _aim_dpi * _aim_sens,
		}
	_aim_readout = info
	if _aim_tiles.has("cm360"):
		(_aim_tiles["cm360"] as Label).text = "%s cm" % Ui.fmt_num(float(info.get("cm360", 0.0)), 2)
	if _aim_tiles.has("in360"):
		(_aim_tiles["in360"] as Label).text = "%s in" % Ui.fmt_num(float(info.get("in360", 0.0)), 2)
	if _aim_tiles.has("edpi"):
		(_aim_tiles["edpi"] as Label).text = Ui.fmt_num(float(info.get("edpi", 0.0)), 0)
	if _aim_tiles.has("dpc"):
		(_aim_tiles["dpc"] as Label).text = "%.5f°" % float(info.get("deg_per_count", 0.0))
	if _aim_status != null:
		if online:
			_aim_status.text = "Active aim model: %s  ·  %s sens  ·  %s DPI  →  %.5f° per mouse count. Every drill uses it right away." % [_aim_game_name(), _fmt_aim_sens(_aim_sens), _fmt_aim_dpi(_aim_dpi), float(info.get("deg_per_count", 0.0))]
			_aim_status.add_theme_color_override("font_color", Tokens.GOOD)
		else:
			_aim_status.text = "Calibration bridge offline — saved, and using the default %.3f°/count aim model until the bridge is available." % AIM_FALLBACK_YAW_DEG
			_aim_status.add_theme_color_override("font_color", Tokens.WARN)


func _on_aim_game_selected(index: int) -> void:
	if index < 0 or index >= _aim_games.size():
		return
	var gid: String = str((_aim_games[index] as Dictionary).get("id", ""))
	if gid.is_empty() or gid == _aim_game_id:
		return
	_aim_game_id = gid
	_emit_aim_changed()


func _on_aim_sens_changed(new_text: String) -> void:
	var v: float = Ui.parse_float(new_text.strip_edges(), -1.0)
	if v <= 0.0:
		if _aim_status != null:
			_aim_status.text = "Sensitivity must be a number greater than 0."
			_aim_status.add_theme_color_override("font_color", Tokens.BAD)
		return
	var clamped: float = clampf(v, 0.001, 100.0)
	if is_equal_approx(clamped, _aim_sens):
		_refresh_aim_readout()
		return
	_aim_sens = clamped
	_emit_aim_changed()


func _on_aim_dpi_changed(new_text: String) -> void:
	var v: float = Ui.parse_float(new_text.strip_edges(), -1.0)
	if v < 100.0:
		if _aim_status != null:
			_aim_status.text = "Mouse DPI must be a number of 100 or more (e.g. 800)."
			_aim_status.add_theme_color_override("font_color", Tokens.BAD)
		return
	var clamped: float = clampf(v, 100.0, 12800.0)
	if is_equal_approx(clamped, _aim_dpi):
		_refresh_aim_readout()
		return
	_aim_dpi = clamped
	_emit_aim_changed()


func _on_aim_field_submitted(_text: String) -> void:
	_on_aim_field_committed()


## Tidy the text fields to the canonical number once editing ends (e.g. "1." -> "1.000").
func _on_aim_field_committed() -> void:
	if _aim_sens_edit != null and not _aim_sens_edit.has_focus():
		_aim_sens_edit.text = _fmt_aim_sens(_aim_sens)
	if _aim_dpi_edit != null and not _aim_dpi_edit.has_focus():
		_aim_dpi_edit.text = _fmt_aim_dpi(_aim_dpi)


## HUD & firing options: {realistic_mag_cap, recoil_ghost}.
func hud_config() -> Dictionary:
	return {"realistic_mag_cap": _hud_realistic_mag_cap, "recoil_ghost": _hud_recoil_ghost}


## Sync the HUD & firing toggles with values changed elsewhere (G key mid-drill) without
## emitting hud_settings_changed.
func sync_hud_config(cfg: Dictionary) -> void:
	_hud_realistic_mag_cap = bool(cfg.get("realistic_mag_cap", _hud_realistic_mag_cap))
	_hud_recoil_ghost = bool(cfg.get("recoil_ghost", _hud_recoil_ghost))
	if _realistic_mag_check != null:
		_realistic_mag_check.set_on(_hud_realistic_mag_cap)
	if _recoil_ghost_check != null:
		_recoil_ghost_check.set_on(_hud_recoil_ghost)


func _emit_aim_changed() -> void:
	_refresh_aim_readout()
	_save_settings()
	aim_changed.emit(aim_config())


# ---------------------------------------------------------------------------
# Crosshair section
# ---------------------------------------------------------------------------

func _build_crosshair_section(parent: VBoxContainer) -> void:
	var card: PanelContainer = Ui.card()
	var v: VBoxContainer = Ui.vbox(Tokens.SPACE_3)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_child(v)
	v.add_child(Ui.card_title("Crosshair"))

	var row: HBoxContainer = Ui.hbox(Tokens.SPACE_5)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var preview_col: VBoxContainer = Ui.vbox(Tokens.SPACE_1)
	_preview = CrosshairPreview.new()
	_preview.custom_minimum_size = Vector2(240.0, 190.0)
	preview_col.add_child(_preview)
	var preview_caption: Label = Ui.label("LIVE PREVIEW · 3× ZOOM", Tokens.TYPE_XS, Tokens.TEXT_MUTED, true)
	preview_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	preview_col.add_child(preview_caption)
	row.add_child(preview_col)

	var controls: VBoxContainer = Ui.vbox(Tokens.SPACE_2)
	controls.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var specs: Array = [
		{"key": "length", "caption": "Length", "min": 0.0, "max": 20.0, "step": 0.5, "value": _ch_length},
		{"key": "gap", "caption": "Gap", "min": 0.0, "max": 20.0, "step": 0.5, "value": _ch_gap},
		{"key": "thickness", "caption": "Thickness", "min": 1.0, "max": 8.0, "step": 0.5, "value": _ch_thickness},
	]
	for spec in specs:
		var sp: Dictionary = spec
		var key: String = str(sp["key"])
		var slider_row: HBoxContainer = _make_slider_row(str(sp["caption"]), float(sp["min"]), float(sp["max"]), float(sp["step"]), float(sp["value"]), " px", [])
		var slider: PrecisionSlider = _last_slider(slider_row)
		var value_label: Label = _last_value_label(slider_row)
		slider.value_changed.connect(_on_crosshair_slider_changed.bind(key))
		_ch_sliders[key] = slider
		_ch_value_labels[key] = value_label
		controls.add_child(slider_row)

	# Dot + outline toggles
	var toggle_row: HBoxContainer = Ui.hbox(Tokens.SPACE_5)
	_dot_check = SquashToggle.new()
	_dot_check.text = "Center dot"
	_dot_check.button_pressed = _ch_dot
	_dot_check.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_dot_check.toggled.connect(_on_dot_toggled)
	toggle_row.add_child(_dot_check)
	_outline_check = SquashToggle.new()
	_outline_check.text = "Outline"
	_outline_check.button_pressed = _ch_outline
	_outline_check.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_outline_check.toggled.connect(_on_outline_toggled)
	toggle_row.add_child(_outline_check)
	controls.add_child(toggle_row)

	# Colour swatches
	var swatch_row: HBoxContainer = Ui.hbox(Tokens.SPACE_2)
	var swatch_caption: Label = Ui.label("Colour", Tokens.TYPE_SM, Tokens.TEXT_MUTED, false)
	swatch_caption.custom_minimum_size = Vector2(110.0, 0.0)
	swatch_caption.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	swatch_row.add_child(swatch_caption)
	_crosshair_swatches = _make_swatches(CROSSHAIR_COLORS, _ch_color, "crosshair")
	for entry in _crosshair_swatches:
		swatch_row.add_child((entry as Dictionary)["button"] as Button)
	controls.add_child(swatch_row)

	# Share code import row: paste an OTL1-… code from a friend and press Import.
	var import_row: HBoxContainer = Ui.hbox(Tokens.SPACE_2)
	var import_caption: Label = Ui.label("Import code", Tokens.TYPE_SM, Tokens.TEXT_MUTED, false)
	import_caption.custom_minimum_size = Vector2(110.0, 0.0)
	import_caption.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	import_row.add_child(import_caption)
	_code_edit = LineEdit.new()
	_code_edit.placeholder_text = "OTL1-… share code or Valorant profile code (0;s;1;P;…)"
	_code_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_code_edit.custom_minimum_size = Vector2(240.0, 0.0)
	_code_edit.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_SM))
	_code_edit.tooltip_text = "Paste an OTL1-… share code or a Valorant-style profile code, then press Import or Enter"
	_code_edit.text_submitted.connect(_on_code_submitted)
	import_row.add_child(_code_edit)
	var import_btn: Button = Ui.button("Import", true)
	import_btn.tooltip_text = "Apply the crosshair described by the pasted code"
	import_btn.pressed.connect(_on_code_import)
	import_row.add_child(import_btn)
	controls.add_child(import_row)

	# Share code export row: the current crosshair as a read-only code + Copy.
	var export_row: HBoxContainer = Ui.hbox(Tokens.SPACE_2)
	var export_caption: Label = Ui.label("Your code", Tokens.TYPE_SM, Tokens.TEXT_MUTED, false)
	export_caption.custom_minimum_size = Vector2(110.0, 0.0)
	export_caption.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	export_row.add_child(export_caption)
	_code_export_edit = LineEdit.new()
	_code_export_edit.editable = false
	_code_export_edit.selecting_enabled = true
	_code_export_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_code_export_edit.custom_minimum_size = Vector2(240.0, 0.0)
	_code_export_edit.tooltip_text = "Share this code so others can import your crosshair"
	_code_export_edit.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_SM))
	export_row.add_child(_code_export_edit)
	var copy_btn: Button = Ui.ghost_button("Copy")
	copy_btn.tooltip_text = "Copy your crosshair code to the clipboard"
	copy_btn.pressed.connect(_on_code_copy)
	export_row.add_child(copy_btn)
	controls.add_child(export_row)

	_code_status = Ui.label(CODE_STATUS_DEFAULT, Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	_code_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	controls.add_child(_code_status)

	row.add_child(controls)
	v.add_child(row)
	parent.add_child(card)


func _on_crosshair_slider_changed(value: float, key: String) -> void:
	match key:
		"length":
			_ch_length = value
		"gap":
			_ch_gap = value
		"thickness":
			_ch_thickness = value
	if _ch_value_labels.has(key):
		(_ch_value_labels[key] as Label).text = _slider_text(value, " px")
	_update_preview()
	_save_settings()
	crosshair_changed.emit(crosshair_config())


func _on_dot_toggled(pressed: bool) -> void:
	_ch_dot = pressed
	_update_preview()
	_save_settings()
	crosshair_changed.emit(crosshair_config())


func _on_outline_toggled(pressed: bool) -> void:
	_ch_outline = pressed
	_update_preview()
	_save_settings()
	crosshair_changed.emit(crosshair_config())


func _update_preview() -> void:
	if _preview != null:
		_preview.apply(_ch_length, _ch_gap, _ch_thickness, _ch_dot, _ch_color, _ch_outline)
	_refresh_export_code()


## Keep the read-only "Your code" field in sync with the live crosshair values.
func _refresh_export_code() -> void:
	if _code_export_edit != null:
		_code_export_edit.text = CrosshairCode.encode(crosshair_config())


func _on_code_submitted(_text: String) -> void:
	_on_code_import()


func _on_code_import() -> void:
	if _code_edit == null:
		return
	var result: Dictionary = CrosshairCode.decode(_code_edit.text)
	if not bool(result.get("ok", false)):
		_set_code_status(str(result.get("error", "That code could not be read.")), Tokens.BAD)
		return
	_apply_crosshair_cfg(result.get("cfg", {}) as Dictionary)
	_code_edit.text = ""
	var skipped: PackedStringArray = result.get("skipped", PackedStringArray()) as PackedStringArray
	var source: String = "Valorant profile code" if str(result.get("format", "otl1")) == "valorant" else "Share code"
	var message: String = "%s imported — applied and saved." % source
	if not skipped.is_empty():
		message += " Not supported here, skipped: %s." % ", ".join(skipped)
	_set_code_status(message, Tokens.GOOD)
	toast_requested.emit("Crosshair imported", "success")


func _on_code_copy() -> void:
	if _code_export_edit == null:
		return
	DisplayServer.clipboard_set(_code_export_edit.text)
	_set_code_status("Code copied to clipboard.", Tokens.GOOD)
	toast_requested.emit("Crosshair code copied", "success")


func _set_code_status(text: String, tint: Color) -> void:
	if _code_status == null:
		return
	_code_status.text = text
	_code_status.add_theme_color_override("font_color", tint)


## Apply a decoded crosshair config: controls, preview, persistence and the HUD signal.
func _apply_crosshair_cfg(cfg: Dictionary) -> void:
	_ch_length = clampf(float(cfg.get("length", _ch_length)), 0.0, 20.0)
	_ch_gap = clampf(float(cfg.get("gap", _ch_gap)), 0.0, 20.0)
	_ch_thickness = clampf(float(cfg.get("thickness", _ch_thickness)), 1.0, 8.0)
	_ch_dot = bool(cfg.get("dot", _ch_dot))
	_ch_outline = bool(cfg.get("outline", _ch_outline))
	var col_value: Variant = cfg.get("color", null)
	if col_value is Color:
		_ch_color = col_value as Color

	if _ch_sliders.has("length"):
		(_ch_sliders["length"] as PrecisionSlider).set_value_no_signal(_ch_length)
	if _ch_sliders.has("gap"):
		(_ch_sliders["gap"] as PrecisionSlider).set_value_no_signal(_ch_gap)
	if _ch_sliders.has("thickness"):
		(_ch_sliders["thickness"] as PrecisionSlider).set_value_no_signal(_ch_thickness)
	if _ch_value_labels.has("length"):
		(_ch_value_labels["length"] as Label).text = _slider_text(_ch_length, " px")
	if _ch_value_labels.has("gap"):
		(_ch_value_labels["gap"] as Label).text = _slider_text(_ch_gap, " px")
	if _ch_value_labels.has("thickness"):
		(_ch_value_labels["thickness"] as Label).text = _slider_text(_ch_thickness, " px")
	if _dot_check != null:
		_dot_check.set_on(_ch_dot)
	if _outline_check != null:
		_outline_check.set_on(_ch_outline)
	_refresh_swatches(_crosshair_swatches, _ch_color)

	_update_preview()
	_save_settings()
	crosshair_changed.emit(crosshair_config())


# ---------------------------------------------------------------------------
# Display section
# ---------------------------------------------------------------------------

func _build_display_section(parent: VBoxContainer) -> void:
	var card: PanelContainer = Ui.card()
	var v: VBoxContainer = Ui.vbox(Tokens.SPACE_3)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_child(v)
	v.add_child(Ui.card_title("Display"))

	var row: HBoxContainer = Ui.hbox(Tokens.SPACE_5)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var aspect_col: VBoxContainer = Ui.vbox(Tokens.SPACE_2)
	aspect_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_aspect_option = ToggleGroup.new()
	_aspect_option.name = "AspectToggleGroup"
	for i in range(ASPECT_LABELS.size()):
		_aspect_option.add_item(ASPECT_LABELS[i], _aspect_tip(ASPECT_KEYS[i]))
	_aspect_option.select(clampi(_aspect_index, 0, ASPECT_LABELS.size() - 1))
	_aspect_option.item_selected.connect(_on_aspect_selected)
	aspect_col.add_child(Ui.label("Aspect / stretch", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false))
	aspect_col.add_child(_aspect_option)

	var outline_col: VBoxContainer = Ui.vbox(Tokens.SPACE_2)
	outline_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	outline_col.add_child(Ui.label("Target outline", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false))
	var preset_row: HBoxContainer = Ui.hbox(Tokens.SPACE_2)
	_outline_buttons = _make_outline_buttons()
	for entry in _outline_buttons:
		preset_row.add_child((entry as Dictionary)["button"] as Button)
	outline_col.add_child(preset_row)
	row.add_child(aspect_col)
	row.add_child(outline_col)
	v.add_child(row)

	var fov_row: HBoxContainer = _make_slider_row("FOV (80–120°)", 80.0, 120.0, 1.0, _display_fov, "°", [])
	_fov_slider = _last_slider(fov_row)
	_fov_value_label = _last_value_label(fov_row)
	_fov_slider.value_changed.connect(_on_fov_changed)
	v.add_child(fov_row)
	parent.add_child(card)


func _aspect_tip(key: String) -> String:
	match key:
		"native_16_9":
			return "Native widescreen — no stretching"
		"stretch_4_3":
			return "4:3 stretched to fill the screen (classic tactical FPS look)"
		"aspect_16_10":
			return "16:10 — slightly taller field"
		"aspect_21_9":
			return "21:9 ultrawide — wider field of view"
	return ""


func _on_aspect_selected(index: int) -> void:
	_aspect_index = clampi(index, 0, ASPECT_KEYS.size() - 1)
	_save_settings()
	display_settings_changed.emit(display_config())


func _on_fov_changed(value: float) -> void:
	_display_fov = clampf(value, 80.0, 120.0)
	if _fov_value_label != null:
		_fov_value_label.text = _slider_text(_display_fov, "°")
	_save_settings()
	display_settings_changed.emit(display_config())


# ---------------------------------------------------------------------------
# Graphics section
# ---------------------------------------------------------------------------

func _build_graphics_section(parent: VBoxContainer) -> void:
	var card: PanelContainer = Ui.card()
	var v: VBoxContainer = Ui.vbox(Tokens.SPACE_3)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_child(v)
	v.add_child(Ui.card_title("Graphics"))

	# Quality preset: five toggle chips on their own full-width row. Each chip's tooltip
	# carries the full description; chip text is the short preset name.
	var preset_col: VBoxContainer = Ui.vbox(Tokens.SPACE_2)
	preset_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preset_col.add_child(Ui.label("Quality preset", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false))
	_graphics_option = ToggleGroup.new()
	_graphics_option.name = "GraphicsPresetToggleGroup"
	for i in range(GRAPHICS_PRESET_KEYS.size()):
		_graphics_option.add_item(GRAPHICS_PRESET_SHORT[i], GRAPHICS_PRESET_LABELS[i])
	_graphics_option.select(maxi(0, GRAPHICS_PRESET_KEYS.find(_graphics_preset)))
	_graphics_option.item_selected.connect(_on_graphics_preset_selected)
	preset_col.add_child(_graphics_option)
	v.add_child(preset_col)

	var row: HBoxContainer = Ui.hbox(Tokens.SPACE_5)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var bg_col: VBoxContainer = Ui.vbox(Tokens.SPACE_2)
	bg_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bg_col.size_flags_stretch_ratio = 1.8
	bg_col.add_child(Ui.label("Background", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false))
	_background_option = ToggleGroup.new()
	_background_option.name = "BackgroundToggleGroup"
	for key in OTLWorldEnv.BACKDROP_ORDER:
		var bkey: String = str(key)
		_background_option.add_item(_backdrop_short_name(bkey), str(OTLWorldEnv.BACKDROP_LABELS.get(bkey, bkey)))
	_background_option.select(maxi(0, OTLWorldEnv.BACKDROP_ORDER.find(_graphics_background)))
	_background_option.tooltip_text = "Arena backdrop: sky, horizon scenery and the lighting mood. Applied instantly; the sun direction and gameplay never change."
	_background_option.item_selected.connect(_on_background_selected)
	bg_col.add_child(_background_option)
	row.add_child(bg_col)

	var latency_col: VBoxContainer = Ui.vbox(Tokens.SPACE_2)
	latency_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	latency_col.add_child(Ui.label("Latency", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false))
	_low_latency_check = SquashToggle.new()
	_low_latency_check.text = "Low-latency mode (VSync off)"
	_low_latency_check.button_pressed = _graphics_low_latency
	_low_latency_check.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_low_latency_check.tooltip_text = "Disable VSync so rendered frames reach the display as soon as possible"
	_low_latency_check.toggled.connect(_on_low_latency_toggled)
	latency_col.add_child(_low_latency_check)
	row.add_child(latency_col)
	v.add_child(row)

	_graphics_status = Ui.label("", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	_graphics_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_graphics_status)

	var note: Label = Ui.label("NVIDIA DLSS / DLAA, Ray Reconstruction and Reflex are not available in Godot 4.8 (they need the NVIDIA NGX SDK and RTX hardware). Quality and Ultra use the closest Godot-native equivalents: temporal / supersampled anti-aliasing, screen-space indirect bounce light and a VSync-off low-latency mode.", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(note)
	parent.add_child(card)
	_refresh_graphics_status()


## Short chip label for a backdrop: "Dusk — warm sun, mountain ranges" -> "Dusk".
func _backdrop_short_name(key: String) -> String:
	var full: String = str(OTLWorldEnv.BACKDROP_LABELS.get(key, key))
	return full.get_slice(" —", 0).strip_edges()


func _on_graphics_preset_selected(index: int) -> void:
	_graphics_preset = GRAPHICS_PRESET_KEYS[clampi(index, 0, GRAPHICS_PRESET_KEYS.size() - 1)]
	_refresh_graphics_status()
	_save_settings()
	graphics_changed.emit(graphics_config())


func _on_low_latency_toggled(pressed: bool) -> void:
	_graphics_low_latency = pressed
	_refresh_graphics_status()
	_save_settings()
	graphics_changed.emit(graphics_config())


func _on_background_selected(index: int) -> void:
	_graphics_background = OTLWorldEnv.BACKDROP_ORDER[clampi(index, 0, OTLWorldEnv.BACKDROP_ORDER.size() - 1)]
	_refresh_graphics_status()
	_save_settings()
	graphics_changed.emit(graphics_config())


func _refresh_graphics_status() -> void:
	if _graphics_status == null:
		return
	var desc := "Native resolution, 2× MSAA, PBR surfaces with 6-layer parallax, 4-split cascaded shadows, SSR + reflection probe, volumetric god rays + bloom."
	match _graphics_preset:
		"performance":
			desc = "85% 3D render scale, 2× MSAA + FXAA, 2-split shadows, 4-layer parallax; reflections and volumetric fog off."
		"quality":
			desc = "Native resolution, 4× MSAA + TAA, SSIL bounce light, 8-layer parallax, 4-split shadows, SSR + reflection probe, volumetric god rays + bloom."
		"ultra":
			desc = "125% supersampled (DLAA-like), 4× MSAA + FXAA, SSIL bounce light, 8-layer parallax, 4-split shadows, SSR + reflection probe, volumetric god rays + bloom."
		"vibrant":
			desc = "Native resolution, 4× MSAA + FXAA, SSIL bounce light, 8-layer parallax, full reflections + volumetric god rays + bloom, vibrant colour grade (richer saturation + contrast, stronger glow)."
	var bg_name: String = str(OTLWorldEnv.BACKDROP_LABELS.get(_graphics_background, _graphics_background)).get_slice(" —", 0)
	_graphics_status.text = "Active: %s  ·  Low latency: %s  ·  Background: %s" % [desc, "on (VSync off)" if _graphics_low_latency else "off (VSync on)", bg_name]


# ---------------------------------------------------------------------------
# HUD & firing section (bottomless magazines, recoil ghost trace)
# ---------------------------------------------------------------------------

func _build_hud_section(parent: VBoxContainer) -> void:
	var card: PanelContainer = Ui.card()
	var v: VBoxContainer = Ui.vbox(Tokens.SPACE_3)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_child(v)
	v.add_child(Ui.card_title("HUD & Firing"))

	var row: HBoxContainer = Ui.hbox(Tokens.SPACE_5)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var mag_col: VBoxContainer = Ui.vbox(Tokens.SPACE_2)
	mag_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mag_col.add_child(Ui.label("Magazines", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false))
	_realistic_mag_check = SquashToggle.new()
	_realistic_mag_check.text = "Realistic magazine caps & reloads"
	_realistic_mag_check.button_pressed = _hud_realistic_mag_cap
	_realistic_mag_check.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_realistic_mag_check.tooltip_text = "Off (default): bottomless magazines — firing never spends ammo and the HUD shows your firing / recoil-reset rhythm instead. On: guns run dry, reloading and reserve ammo come back."
	_realistic_mag_check.toggled.connect(_on_realistic_mag_toggled)
	mag_col.add_child(_realistic_mag_check)
	row.add_child(mag_col)

	var ghost_col: VBoxContainer = Ui.vbox(Tokens.SPACE_2)
	ghost_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ghost_col.add_child(Ui.label("Recoil", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false))
	_recoil_ghost_check = SquashToggle.new()
	_recoil_ghost_check.text = "Recoil ghost trace"
	_recoil_ghost_check.button_pressed = _hud_recoil_ghost
	_recoil_ghost_check.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_recoil_ghost_check.tooltip_text = "Draws the weapon's deterministic recoil pattern (authored sprays and seeded sway sequences alike) beside the crosshair while you fire, so you can pull against it. G toggles it mid-drill."
	_recoil_ghost_check.toggled.connect(_on_recoil_ghost_toggled)
	ghost_col.add_child(_recoil_ghost_check)
	row.add_child(ghost_col)
	v.add_child(row)

	var note: Label = Ui.label("Both are off by default. Bottomless magazines keep every drill focused on aim; realistic caps restore the classic ammo / reload flow. Changes apply to the running drill immediately.", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(note)

	parent.add_child(card)


func _on_realistic_mag_toggled(pressed: bool) -> void:
	_hud_realistic_mag_cap = pressed
	_save_settings()
	hud_settings_changed.emit(hud_config())


func _on_recoil_ghost_toggled(pressed: bool) -> void:
	_hud_recoil_ghost = pressed
	_save_settings()
	hud_settings_changed.emit(hud_config())


# ---------------------------------------------------------------------------
# Audio section
# ---------------------------------------------------------------------------

func _build_audio_section(parent: VBoxContainer) -> void:
	var card: PanelContainer = Ui.card()
	var v: VBoxContainer = Ui.vbox(Tokens.SPACE_2)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_child(v)
	v.add_child(Ui.card_title("Audio"))
	for key in AUDIO_KEYS:
		var current: float = float(_audio.get(key, 80.0))
		var caption: String = AUDIO_CAPTIONS[AUDIO_KEYS.find(key)]
		var row: HBoxContainer = _make_slider_row(caption, 0.0, 100.0, 1.0, current, "%", [])
		var slider: PrecisionSlider = _last_slider(row)
		var value_label: Label = _last_value_label(row)
		slider.value_changed.connect(_on_audio_slider_changed.bind(key))
		_audio_sliders[key] = slider
		_audio_value_labels[key] = value_label
		v.add_child(row)
	parent.add_child(card)


func _on_audio_slider_changed(value: float, key: String) -> void:
	_audio[key] = value
	if _audio_value_labels.has(key):
		(_audio_value_labels[key] as Label).text = _slider_text(value, "%")
	_save_settings()


# ---------------------------------------------------------------------------
# Data section
# ---------------------------------------------------------------------------

func _build_data_section(parent: VBoxContainer) -> void:
	var card: PanelContainer = Ui.card()
	var v: VBoxContainer = Ui.vbox(Tokens.SPACE_3)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_child(v)
	v.add_child(Ui.card_title("Data"))
	var note: Label = Ui.label("Telemetry SQLite database. Open or close the connection managed by the telemetry bridge.", Tokens.TYPE_SM, Tokens.TEXT_MUTED, false)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(note)

	var row: HBoxContainer = Ui.hbox(Tokens.SPACE_3)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_db_path_edit = LineEdit.new()
	_db_path_edit.text = _db_path_value
	_db_path_edit.placeholder_text = DEFAULT_DB_PATH
	_db_path_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_db_path_edit.custom_minimum_size = Vector2(240.0, 0.0)
	_db_path_edit.tooltip_text = "SQLite file path, e.g. user://telemetry.db"
	_db_path_edit.text_changed.connect(_on_db_path_changed)
	_db_path_edit.text_submitted.connect(_on_db_path_submitted)
	row.add_child(_db_path_edit)

	var open_btn: Button = Ui.button("Open", true)
	open_btn.tooltip_text = "Open the telemetry database at this path"
	open_btn.pressed.connect(_on_db_open)
	row.add_child(open_btn)

	var close_btn: Button = Ui.ghost_button("Close")
	close_btn.tooltip_text = "Close the telemetry database connection"
	close_btn.pressed.connect(_on_db_close)
	row.add_child(close_btn)
	v.add_child(row)

	_db_status = Ui.label("", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	_db_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_db_status)
	parent.add_child(card)


func _on_db_path_changed(new_text: String) -> void:
	_db_path_value = new_text.strip_edges()
	if _db_path_value.is_empty():
		_db_path_value = DEFAULT_DB_PATH
	_save_settings()


func _on_db_path_submitted(_new_text: String) -> void:
	_save_settings()


func _on_db_open() -> void:
	var telemetry: Node = Ui.bridge(_services(), "telemetry")
	if telemetry == null:
		_set_db_status(OFFLINE_TEXT, Tokens.BAD)
		return
	var path: String = _db_path_edit.text.strip_edges()
	if path.is_empty():
		path = DEFAULT_DB_PATH
	_db_path_edit.text = path
	_db_path_value = path
	_save_settings()
	var result: Variant = telemetry.call("open", path)
	if not (result is bool) or not bool(result):
		_set_db_status("Could not open %s — check that the folder exists and is writable." % path, Tokens.BAD)
		return
	_refresh_telemetry_status()


func _on_db_close() -> void:
	var telemetry: Node = Ui.bridge(_services(), "telemetry")
	if telemetry == null:
		_set_db_status(OFFLINE_TEXT, Tokens.BAD)
		return
	telemetry.call("close")
	_refresh_telemetry_status()


func _refresh_telemetry_status() -> void:
	var telemetry: Node = Ui.bridge(_services(), "telemetry")
	if telemetry == null:
		_set_db_status(OFFLINE_TEXT, Tokens.BAD)
		return
	var open_value: Variant = telemetry.call("is_open")
	if open_value is bool and bool(open_value):
		_set_db_status("Connected — %s" % _db_path_value, Tokens.GOOD)
	else:
		_set_db_status("Closed — press Open to connect to %s." % _db_path_value, Tokens.TEXT_MUTED)


func _set_db_status(text: String, tint: Color) -> void:
	if _db_status == null:
		return
	_db_status.text = text
	_db_status.add_theme_color_override("font_color", tint)


# ---------------------------------------------------------------------------
# Shared builders
# ---------------------------------------------------------------------------

## Build a caption + OTLPrecisionSlider + value label row. [param controls] receives [slider, value_label].
func _make_slider_row(caption: String, min_v: float, max_v: float, step_v: float, value_v: float, suffix: String, controls: Array) -> HBoxContainer:
	var row: HBoxContainer = Ui.hbox(Tokens.SPACE_3)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var cap: Label = Ui.label(caption, Tokens.TYPE_SM, Tokens.TEXT_MUTED, false)
	cap.custom_minimum_size = Vector2(150.0, 0.0)
	cap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(cap)

	var slider := PrecisionSlider.new()
	slider.min_value = min_v
	slider.max_value = max_v
	slider.step = step_v
	slider.suffix = suffix
	slider.value = clampf(value_v, min_v, max_v)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(slider)

	var value_label: Label = Ui.label(_slider_text(slider.value, suffix), Tokens.TYPE_SM, Tokens.TEXT, true)
	value_label.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_SM))
	value_label.custom_minimum_size = Vector2(64.0, 0.0)
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(value_label)

	controls.append(slider)
	controls.append(value_label)
	return row


func _last_slider(row: HBoxContainer) -> PrecisionSlider:
	for child in row.get_children():
		if child.get_script() == PrecisionSlider:
			return child as PrecisionSlider
	return null


func _last_value_label(row: HBoxContainer) -> Label:
	var found: Label = null
	for child in row.get_children():
		if child is Label:
			found = child as Label
	return found


func _slider_text(value: float, suffix: String) -> String:
	if suffix == " px":
		return "%s px" % Ui.fmt_num(value, 1)
	return "%s%s" % [Ui.fmt_num(value, 0), suffix]


func _swatch_style(fill: Color, ring: Color, ring_width: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.border_color = ring
	sb.set_border_width_all(ring_width)
	sb.set_corner_radius_all(6)
	sb.corner_detail = 6
	sb.anti_aliasing = true
	sb.content_margin_left = 0.0
	sb.content_margin_right = 0.0
	sb.content_margin_top = 0.0
	sb.content_margin_bottom = 0.0
	return sb


func _apply_swatch_style(button: Button, swatch: Color, selected: bool) -> void:
	var ring: Color = Tokens.TEXT if selected else Tokens.BORDER
	var width: int = 2 if selected else 1
	button.add_theme_stylebox_override("normal", _swatch_style(swatch, ring, width))
	button.add_theme_stylebox_override("hover", _swatch_style(swatch, Tokens.TEXT, width))
	button.add_theme_stylebox_override("pressed", _swatch_style(swatch, Tokens.ACCENT, 2))
	button.add_theme_stylebox_override("hover_pressed", _swatch_style(swatch, Tokens.ACCENT, 2))
	button.add_theme_stylebox_override("focus", _swatch_style(Color(0.0, 0.0, 0.0, 0.0), Tokens.ACCENT, 2))


func _make_swatches(colors: Array[Color], current: Color, target: String) -> Array:
	var list: Array = []
	for c in colors:
		var b := Button.new()
		b.text = ""
		b.custom_minimum_size = Vector2(30.0, 30.0)
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.tooltip_text = "Colour #%s" % c.to_html(false).to_upper()
		_apply_swatch_style(b, c, c.is_equal_approx(current))
		b.pressed.connect(_on_swatch_pressed.bind(target, c))
		list.append({"button": b, "color": c})
	return list


func _refresh_swatches(list: Array, current: Color) -> void:
	for entry in list:
		if not (entry is Dictionary):
			continue
		var e: Dictionary = entry
		var b: Button = e.get("button") as Button
		var c: Color = e.get("color") as Color
		if b != null:
			_apply_swatch_style(b, c, c.is_equal_approx(current))


func _on_swatch_pressed(target: String, swatch: Color) -> void:
	if target == "crosshair":
		_ch_color = swatch
		_refresh_swatches(_crosshair_swatches, _ch_color)
		_update_preview()
		_save_settings()
		crosshair_changed.emit(crosshair_config())


func _outline_preset_style(fill: Color, ring: Color, ring_width: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.border_color = ring
	sb.set_border_width_all(ring_width)
	sb.set_corner_radius_all(6)
	sb.corner_detail = 6
	sb.anti_aliasing = true
	sb.content_margin_left = 10.0
	sb.content_margin_right = 10.0
	sb.content_margin_top = 4.0
	sb.content_margin_bottom = 4.0
	return sb


func _apply_outline_button_style(button: Button, swatch: Color, label_color: Color, selected: bool) -> void:
	var ring: Color = Tokens.ACCENT if selected else Tokens.BORDER
	var width: int = 2 if selected else 1
	button.add_theme_stylebox_override("normal", _outline_preset_style(swatch, ring, width))
	button.add_theme_stylebox_override("hover", _outline_preset_style(swatch, Tokens.TEXT, width))
	button.add_theme_stylebox_override("pressed", _outline_preset_style(swatch, Tokens.ACCENT, 2))
	button.add_theme_stylebox_override("hover_pressed", _outline_preset_style(swatch, Tokens.ACCENT, 2))
	button.add_theme_stylebox_override("focus", _outline_preset_style(swatch, Tokens.ACCENT_2, 2))
	button.add_theme_color_override("font_color", label_color)
	button.add_theme_color_override("font_hover_color", label_color)
	button.add_theme_color_override("font_pressed_color", label_color)
	button.add_theme_color_override("font_focus_color", label_color)


func _make_outline_buttons() -> Array:
	var list: Array = []
	for i in OUTLINE_PRESET_KEYS.size():
		var key: String = OUTLINE_PRESET_KEYS[i]
		var b := Button.new()
		b.text = OUTLINE_PRESET_LABELS[i]
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.tooltip_text = "Target silhouette outline: %s" % OUTLINE_PRESET_LABELS[i]
		var swatch: Color = OUTLINE_PRESET_SWATCH[i]
		var is_swatch: bool = key != "off"
		var fill: Color = Tokens.with_alpha(swatch, 0.22) if is_swatch else Tokens.SURFACE_2
		var label_col: Color = Tokens.BG if is_swatch and key == _target_outline else Tokens.TEXT
		_apply_outline_button_style(b, Tokens.mix(fill, swatch, 0.65) if key == _target_outline else fill, label_col, key == _target_outline)
		b.pressed.connect(_on_outline_preset_pressed.bind(key))
		list.append({"button": b, "key": key, "swatch": swatch})
	return list


func _refresh_outline_buttons() -> void:
	for entry in _outline_buttons:
		if not (entry is Dictionary):
			continue
		var e: Dictionary = entry
		var b: Button = e.get("button") as Button
		var key: String = str(e.get("key", ""))
		var swatch: Color = e.get("swatch") as Color
		if b == null:
			continue
		var selected: bool = key == _target_outline
		var is_swatch: bool = key != "off"
		var fill: Color = Tokens.with_alpha(swatch, 0.22) if is_swatch else Tokens.SURFACE_2
		var label_col: Color = Tokens.BG if is_swatch and selected else Tokens.TEXT
		_apply_outline_button_style(b, Tokens.mix(fill, swatch, 0.65) if selected else fill, label_col, selected)


func _on_outline_preset_pressed(preset: String) -> void:
	if OUTLINE_PRESET_KEYS.find(preset) < 0:
		return
	_target_outline = preset
	_refresh_outline_buttons()
	_save_settings()
	display_settings_changed.emit(display_config())


# ---------------------------------------------------------------------------
# Reset to Defaults
# ---------------------------------------------------------------------------

func _build_reset_section(parent: VBoxContainer) -> void:
	var card: PanelContainer = Ui.card()
	var v: VBoxContainer = Ui.vbox(Tokens.SPACE_2)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_child(v)
	v.add_child(Ui.card_title("Defaults"))
	var note: Label = Ui.label("Restores every section above — aim profile, crosshair, display, graphics, HUD & firing, audio and data path — to its built-in default and saves to user://settings.cfg. Your telemetry database and recorded sessions are not touched.", Tokens.TYPE_SM, Tokens.TEXT_MUTED, false)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(note)
	var row: HBoxContainer = Ui.hbox(Tokens.SPACE_3)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_reset_status = Ui.label("", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	_reset_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_reset_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_reset_status.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_reset_status)
	_reset_btn = Ui.ghost_button("Reset to Defaults")
	_reset_btn.tooltip_text = "Restore every setting in this screen to its built-in default and save"
	_reset_btn.pressed.connect(_on_reset_defaults)
	row.add_child(_reset_btn)
	v.add_child(row)
	parent.add_child(card)


## Licence and non-affiliation notice shown at the bottom of Settings.
func _build_about_footer(parent: VBoxContainer) -> void:
	var ver: String = str(ProjectSettings.get_setting("application/config/version", ""))
	var text: String = "Sightline %s — free and open source under the MIT License. Not affiliated with Riot Games, Valve, or Epic Games; all product names are the property of their respective owners." % ver
	var note: Label = Ui.label(text, Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	note.name = "AboutFooter"
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(note)


## Restore every in-memory setting to its built-in default.
func _reset_state_to_defaults() -> void:
	_ch_length = CH_DEFAULT_LENGTH
	_ch_gap = CH_DEFAULT_GAP
	_ch_thickness = CH_DEFAULT_THICKNESS
	_ch_dot = CH_DEFAULT_DOT
	_ch_color = CH_DEFAULT_COLOR
	_ch_outline = CH_DEFAULT_OUTLINE

	_aspect_index = maxi(0, ASPECT_KEYS.find(DISPLAY_DEFAULT_ASPECT))
	_target_outline = TARGET_DEFAULT_OUTLINE
	_display_fov = DISPLAY_DEFAULT_FOV

	_audio = AUDIO_DEFAULTS.duplicate()

	_graphics_preset = GRAPHICS_DEFAULT_PRESET
	_graphics_low_latency = false
	_graphics_background = GRAPHICS_DEFAULT_BACKGROUND

	_aim_game_id = AIM_DEFAULT_GAME
	_aim_sens = AIM_DEFAULT_SENS
	_aim_dpi = AIM_DEFAULT_DPI

	_hud_realistic_mag_cap = HUD_DEFAULT_REALISTIC_MAG_CAP
	_hud_recoil_ghost = HUD_DEFAULT_RECOIL_GHOST

	_db_path_value = DEFAULT_DB_PATH
	_ui_theme = Tokens.THEME_DEFAULT


## Reset to Defaults: state -> saved file -> widgets -> live signals. The telemetry
## database itself is never modified (db_path only points back at the default path).
func _on_reset_defaults() -> void:
	_reset_state_to_defaults()
	_suppress_save_toast = true
	_save_settings()
	_suppress_save_toast = false
	_sync_controls_to_state()
	_update_preview()
	_refresh_aim_readout()
	_refresh_graphics_status()
	_refresh_telemetry_status()
	_set_code_status(CODE_STATUS_DEFAULT, Tokens.TEXT_MUTED)
	if _reset_status != null:
		_reset_status.text = "All settings restored to defaults and saved."
		_reset_status.add_theme_color_override("font_color", Tokens.GOOD)
	toast_requested.emit("Settings reset to defaults", "info")
	aim_changed.emit(aim_config())
	crosshair_changed.emit(crosshair_config())
	display_settings_changed.emit(display_config())
	graphics_changed.emit(graphics_config())
	hud_settings_changed.emit(hud_config())
	# Last: the shell rebuilds every view (including this one) when the theme changes.
	ui_theme_changed.emit(_ui_theme)


## Push the in-memory state into every widget without firing their change handlers.
func _sync_controls_to_state() -> void:
	if _theme_group != null:
		_theme_group.select(maxi(0, Tokens.THEME_ORDER.find(_ui_theme)))
	_refresh_theme_preview()
	if _aim_sens_edit != null:
		_aim_sens_edit.text = _fmt_aim_sens(_aim_sens)
	if _aim_dpi_edit != null:
		_aim_dpi_edit.text = _fmt_aim_dpi(_aim_dpi)
	_sync_aim_game_option()

	for key in ["length", "gap", "thickness"]:
		var v: float = _ch_length if key == "length" else (_ch_gap if key == "gap" else _ch_thickness)
		if _ch_sliders.has(key):
			(_ch_sliders[key] as PrecisionSlider).set_value_no_signal(v)
		if _ch_value_labels.has(key):
			(_ch_value_labels[key] as Label).text = _slider_text(v, " px")
	if _dot_check != null:
		_dot_check.set_on(_ch_dot)
	if _outline_check != null:
		_outline_check.set_on(_ch_outline)
	_refresh_swatches(_crosshair_swatches, _ch_color)

	if _aspect_option != null:
		_aspect_option.select(clampi(_aspect_index, 0, ASPECT_LABELS.size() - 1))
	_refresh_outline_buttons()
	if _fov_slider != null:
		_fov_slider.set_value_no_signal(_display_fov)
	if _fov_value_label != null:
		_fov_value_label.text = _slider_text(_display_fov, "°")

	if _graphics_option != null:
		_graphics_option.select(maxi(0, GRAPHICS_PRESET_KEYS.find(_graphics_preset)))
	if _low_latency_check != null:
		_low_latency_check.set_on(_graphics_low_latency)
	if _background_option != null:
		_background_option.select(maxi(0, OTLWorldEnv.BACKDROP_ORDER.find(_graphics_background)))
	if _realistic_mag_check != null:
		_realistic_mag_check.set_on(_hud_realistic_mag_cap)
	if _recoil_ghost_check != null:
		_recoil_ghost_check.set_on(_hud_recoil_ghost)

	for key in AUDIO_KEYS:
		var av: float = float(_audio.get(key, 80.0))
		if _audio_sliders.has(key):
			(_audio_sliders[key] as PrecisionSlider).set_value_no_signal(av)
		if _audio_value_labels.has(key):
			(_audio_value_labels[key] as Label).text = _slider_text(av, "%")

	if _db_path_edit != null:
		_db_path_edit.text = _db_path_value


# ---------------------------------------------------------------------------
# Persistence
# ---------------------------------------------------------------------------

func _color_or(raw: Variant, fallback: Color) -> Color:
	if raw is Color:
		return raw as Color
	return fallback


func _load_settings() -> void:
	_reset_state_to_defaults()
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return
	_ch_length = clampf(float(cfg.get_value("crosshair", "length", _ch_length)), 0.0, 20.0)
	_ch_gap = clampf(float(cfg.get_value("crosshair", "gap", _ch_gap)), 0.0, 20.0)
	_ch_thickness = clampf(float(cfg.get_value("crosshair", "thickness", _ch_thickness)), 1.0, 8.0)
	_ch_dot = bool(cfg.get_value("crosshair", "dot", _ch_dot))
	_ch_color = _color_or(cfg.get_value("crosshair", "color", _ch_color), _ch_color)
	_ch_outline = bool(cfg.get_value("crosshair", "outline", _ch_outline))

	var aspect_key: String = str(cfg.get_value("display", "aspect", ASPECT_KEYS[0]))
	var aspect_idx: int = ASPECT_KEYS.find(aspect_key)
	_aspect_index = aspect_idx if aspect_idx >= 0 else 0
	_target_outline = str(cfg.get_value("targets", "outline", _target_outline)).strip_edges().to_lower()
	if OUTLINE_PRESET_KEYS.find(_target_outline) < 0:
		_target_outline = TARGET_DEFAULT_OUTLINE
	_display_fov = clampf(float(cfg.get_value("display", "fov", _display_fov)), 80.0, 120.0)

	var gfx_preset: String = str(cfg.get_value("graphics", "preset", GRAPHICS_DEFAULT_PRESET)).strip_edges().to_lower()
	_graphics_preset = gfx_preset if GRAPHICS_PRESET_KEYS.find(gfx_preset) >= 0 else GRAPHICS_DEFAULT_PRESET
	_graphics_low_latency = bool(cfg.get_value("graphics", "low_latency", false))
	var gfx_bg: String = str(cfg.get_value("graphics", "background", GRAPHICS_DEFAULT_BACKGROUND)).strip_edges().to_lower()
	_graphics_background = gfx_bg if OTLWorldEnv.BACKDROP_ORDER.has(gfx_bg) else GRAPHICS_DEFAULT_BACKGROUND
	_hud_realistic_mag_cap = bool(cfg.get_value("hud", "realistic_mag_cap", HUD_DEFAULT_REALISTIC_MAG_CAP))
	_hud_recoil_ghost = bool(cfg.get_value("hud", "recoil_ghost", HUD_DEFAULT_RECOIL_GHOST))

	for key in AUDIO_KEYS:
		_audio[key] = clampf(float(cfg.get_value("audio", key, float(_audio.get(key, 80.0)))), 0.0, 100.0)

	_db_path_value = str(cfg.get_value("data", "db_path", _db_path_value)).strip_edges()
	if _db_path_value.is_empty():
		_db_path_value = DEFAULT_DB_PATH

	# [aim] is shared with the Calibrator's "Use as aim profile" and main.gd's aim model.
	_aim_game_id = str(cfg.get_value("aim", "game_id", AIM_DEFAULT_GAME)).strip_edges()
	if _aim_game_id.is_empty():
		_aim_game_id = AIM_DEFAULT_GAME
	var aim_sens: float = float(cfg.get_value("aim", "sens", AIM_DEFAULT_SENS))
	var aim_dpi: float = float(cfg.get_value("aim", "dpi", AIM_DEFAULT_DPI))
	_aim_sens = aim_sens if aim_sens > 0.0 else AIM_DEFAULT_SENS
	_aim_dpi = aim_dpi if aim_dpi > 0.0 else AIM_DEFAULT_DPI

	# [ui] theme: unknown / missing keys fall back to the default theme.
	_ui_theme = Tokens.normalize_theme(str(cfg.get_value("ui", "theme", Tokens.THEME_DEFAULT)))


func _save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)  # keep any foreign keys; missing file is fine

	cfg.set_value("aim", "game_id", _aim_game_id)
	cfg.set_value("aim", "sens", _aim_sens)
	cfg.set_value("aim", "dpi", _aim_dpi)

	cfg.set_value("crosshair", "length", _ch_length)
	cfg.set_value("crosshair", "gap", _ch_gap)
	cfg.set_value("crosshair", "thickness", _ch_thickness)
	cfg.set_value("crosshair", "dot", _ch_dot)
	cfg.set_value("crosshair", "color", _ch_color)
	cfg.set_value("crosshair", "outline", _ch_outline)

	cfg.set_value("display", "aspect", ASPECT_KEYS[clampi(_aspect_index, 0, ASPECT_KEYS.size() - 1)])
	cfg.set_value("display", "fov", _display_fov)
	cfg.set_value("targets", "outline", _target_outline)
	cfg.set_value("graphics", "preset", _graphics_preset)
	cfg.set_value("graphics", "low_latency", _graphics_low_latency)
	cfg.set_value("graphics", "background", _graphics_background)
	cfg.set_value("hud", "realistic_mag_cap", _hud_realistic_mag_cap)
	cfg.set_value("hud", "recoil_ghost", _hud_recoil_ghost)

	for key in AUDIO_KEYS:
		cfg.set_value("audio", key, float(_audio.get(key, 80.0)))

	cfg.set_value("data", "db_path", _db_path_value)
	cfg.set_value("ui", "theme", _ui_theme)
	cfg.save(SETTINGS_PATH)
	_queue_saved_toast()


## Toast for "Settings saved": debounced so dragging a slider or typing in a field
## shows a single confirmation shortly after the last edit instead of one per tick.
var _save_toast_gen: int = 0
var _suppress_save_toast: bool = false


func _queue_saved_toast() -> void:
	if _suppress_save_toast or not is_inside_tree():
		return
	_save_toast_gen += 1
	var gen: int = _save_toast_gen
	await get_tree().create_timer(0.75).timeout
	if gen == _save_toast_gen and is_inside_tree():
		toast_requested.emit("Settings saved", "success")
