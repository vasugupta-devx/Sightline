class_name OTLAppShell
extends Control
## Root application shell: left navigation rail + one of five views (Play hub,
## Optimizer, Calibrator, Analytics, Settings). Built entirely in code and themed with
## [method OTLTheme.build] over an [OTLAmbientBackdrop] glass backdrop.
##
## The active UI colour theme (OTLTokens.THEME_ORDER) is read from `[ui] theme` in
## user://settings.cfg at boot. Settings -> Appearance emits `ui_theme_changed`; the
## shell then rewrites the tokens, rebuilds its Theme, restyles its chrome and rebuilds
## the views so every colour picks up the new palette.
## Bridge coupling is indirect: the shell only reads/writes `Services.preset`
## (when present), persists an "apply sens suggestion" request to user://settings.cfg
## and forwards view signals. It never calls bridge methods itself, so it stays usable
## when the gdext bridge is missing.

signal drill_requested(drill_id: String, preset: String)
signal crosshair_changed(cfg: Dictionary)
signal display_settings_changed(cfg: Dictionary)
signal aim_changed(cfg: Dictionary)
signal graphics_changed(cfg: Dictionary)
## HUD & firing options changed (Settings): {realistic_mag_cap, recoil_ghost}.
signal hud_settings_changed(cfg: Dictionary)
signal weapon_changed(weapon_id: String)
## Blind A/B round requested by the ML Sens Optimizer: {drill_id, preset, is_candidate,
## cm360, deg_per_count, round_index, pair}. main.gd starts the drill with deg_per_count.
signal ab_round_requested(meta: Dictionary)

const Tokens = preload("res://ui/theme/tokens.gd")
const ThemeBuilder = preload("res://ui/theme/theme_builder.gd")
const Ui = preload("res://ui/ui_utils.gd")
const VectorIcon = preload("res://ui/widgets/vector_icon.gd")
const ToggleGroup = preload("res://ui/components/segmented_pill_group.gd")
const AmbientBackdrop = preload("res://ui/widgets/ambient_backdrop.gd")
const SensRequest = preload("res://ui/sens_request.gd")
const PlayHub = preload("res://ui/views/play_hub.gd")
const CalibratorView = preload("res://ui/views/calibrator_view.gd")
const AnalyticsView = preload("res://ui/views/analytics_view.gd")
const SensOptimizerView = preload("res://ui/views/sens_optimizer_view.gd")
const SettingsView = preload("res://ui/views/settings_view.gd")
const AnimatedToast = preload("res://ui/components/animated_toast.gd")
const BRAND_LOGO_PATH := "res://assets/branding/sightline_logo_256.png"

const SETTINGS_PATH := "user://settings.cfg"
const VERSION_TEXT := "v1.0.0-rc1"
const SCREENS: Array[String] = ["hub", "optimizer", "calibrator", "analytics", "settings"]
const PRESET_KEYS: Array[String] = ["tac_fps", "hero_arena", "battle_royale", "extraction"]
const PRESET_LABELS: Array[String] = ["Tactical FPS", "Hero Arena", "Battle Royale", "Extraction"]
const NAV_SPECS: Array = [
	{"key": "hub", "label": "Play", "icon": "play"},
	{"key": "optimizer", "label": "Optimizer", "icon": "spark"},
	{"key": "calibrator", "label": "Calibrate", "icon": "gauge"},
	{"key": "analytics", "label": "Analytics", "icon": "chart"},
	{"key": "settings", "label": "Settings", "icon": "settings"},
]

var _current_screen: String = "hub"
var _current_preset: String = "tac_fps"
var _syncing_preset: bool = false

var _nav_entries: Array = []
var _nav_hover: String = ""
var _applied_theme: String = Tokens.THEME_DEFAULT
var _preset_option: ToggleGroup = null
var _backdrop: AmbientBackdrop = null
var _rail: PanelContainer = null
var _logo: TextureRect = null
var _wordmark: Label = null
var _app_name: Label = null
var _version_label: Label = null
var _preset_caption: Label = null
var _preset_hint: Label = null
var _content: VBoxContainer = null
var _play_hub: OTLPlayHub = null
var _calibrator: OTLCalibratorView = null
var _analytics: OTLAnalyticsView = null
# Typed as Control: the script is created from the preload below, so the view never depends
# on the editor's global class cache listing OTLSensOptimizerView.
var _optimizer: Control = null
var _settings: OTLSettingsView = null
var _last_started_meta: Dictionary = {}
var _screen_tween: Tween = null
var _toasts: AnimatedToast = null

const SCREEN_FADE_S := 0.16
const SCREEN_SLIDE_PX := 10.0


func _ready() -> void:
	# Apply the persisted UI theme BEFORE building the Theme so every surface is born
	# with the right palette. Missing file / missing [ui] key -> the default matte theme.
	var cfg := ConfigFile.new()
	var cfg_ok: bool = cfg.load(SETTINGS_PATH) == OK
	_applied_theme = Tokens.set_theme(Tokens.theme_from_config(cfg) if cfg_ok else Tokens.THEME_DEFAULT)
	theme = ThemeBuilder.build()
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_current_preset = _service_preset()
	if _current_preset.is_empty():
		_current_preset = PRESET_KEYS[0]

	_build()

	var svc: Node = _services()
	if svc != null and svc.has_signal("preset_changed"):
		svc.connect("preset_changed", Callable(self, "_on_external_preset_changed"))

	_analytics.set_preset(_current_preset)
	_sync_preset_option()
	show_screen("hub")


func _services() -> Node:
	return get_node_or_null("/root/Services")


func _service_preset() -> String:
	var svc: Node = _services()
	if svc == null:
		return ""
	var raw: Variant = svc.get("preset")
	if typeof(raw) == TYPE_STRING and not (raw as String).is_empty():
		return raw as String
	return ""


# ---------------------------------------------------------------------------
# Construction
# ---------------------------------------------------------------------------

func _build() -> void:
	# Ambient glass backdrop: opaque theme base + soft accent glows behind the translucent
	# rail and cards (this is what makes the frosted surfaces read as glass).
	_backdrop = AmbientBackdrop.new()
	_backdrop.name = "AmbientBackdrop"
	add_child(_backdrop)

	var layout := HBoxContainer.new()
	layout.add_theme_constant_override("separation", 0)
	layout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(layout)
	layout.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_rail = _build_nav_rail()
	layout.add_child(_rail)

	# Content column (views are stacked here; only the active one is visible)
	var content_margin := MarginContainer.new()
	content_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content_margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content_margin.add_theme_constant_override("margin_left", Tokens.SPACE_5 + Tokens.SPACE_1)
	content_margin.add_theme_constant_override("margin_right", Tokens.SPACE_5 + Tokens.SPACE_1)
	content_margin.add_theme_constant_override("margin_top", Tokens.SPACE_5)
	content_margin.add_theme_constant_override("margin_bottom", Tokens.SPACE_5)
	layout.add_child(content_margin)

	_content = VBoxContainer.new()
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", 0)
	_content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content_margin.add_child(_content)

	_build_views()

	# Toast host: last child of the shell root so notifications float above every view
	# (and survive view rebuilds on theme switches). Never takes mouse or focus input.
	_toasts = AnimatedToast.new()
	_toasts.name = "Toasts"
	add_child(_toasts)


## Build every view inside _content. Called once from _build() and again by
## _rebuild_views() after a UI theme switch (views cache token colours at build time).
func _build_views() -> void:
	_play_hub = PlayHub.new()
	_play_hub.name = "PlayHub"
	_play_hub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_play_hub.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_play_hub.drill_selected.connect(_on_view_drill_selected)
	_play_hub.weapon_changed.connect(_on_hub_weapon_changed)
	_play_hub.optimizer_requested.connect(_on_optimizer_requested)
	_play_hub.toast_requested.connect(_on_view_toast)
	_content.add_child(_play_hub)

	_calibrator = CalibratorView.new()
	_calibrator.name = "CalibratorView"
	_calibrator.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_calibrator.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_content.add_child(_calibrator)

	_analytics = AnalyticsView.new()
	_analytics.name = "AnalyticsView"
	_analytics.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_analytics.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_analytics.drill_selected.connect(_on_view_drill_selected)
	_analytics.aim_change_requested.connect(_on_apply_aim_requested)
	_content.add_child(_analytics)

	_optimizer = SensOptimizerView.new()
	_optimizer.name = "SensOptimizerView"
	_optimizer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_optimizer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_optimizer.ab_round_requested.connect(_on_optimizer_ab_round_requested)
	_optimizer.aim_change_requested.connect(_on_apply_aim_requested)
	_optimizer.toast_requested.connect(_on_view_toast)
	_content.add_child(_optimizer)

	_settings = SettingsView.new()
	_settings.name = "SettingsView"
	_settings.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_settings.crosshair_changed.connect(_on_settings_crosshair_changed)
	_settings.display_settings_changed.connect(_on_settings_display_changed)
	_settings.aim_changed.connect(_on_settings_aim_changed)
	_settings.graphics_changed.connect(_on_settings_graphics_changed)
	_settings.hud_settings_changed.connect(_on_settings_hud_changed)
	_settings.ui_theme_changed.connect(_on_settings_ui_theme_changed)
	_settings.toast_requested.connect(_on_view_toast)
	_content.add_child(_settings)


## Frosted-glass rail surface: translucent SURFACE_1 with a hairline right edge.
func _rail_style() -> StyleBoxFlat:
	var rail_style := StyleBoxFlat.new()
	rail_style.bg_color = Tokens.SURFACE_1
	rail_style.border_color = Tokens.BORDER
	rail_style.border_width_left = 0
	rail_style.border_width_top = 0
	rail_style.border_width_bottom = 0
	rail_style.border_width_right = 1
	rail_style.anti_aliasing = true
	rail_style.content_margin_left = 18.0
	rail_style.content_margin_right = 18.0
	rail_style.content_margin_top = 22.0
	rail_style.content_margin_bottom = 20.0
	return rail_style


func _build_nav_rail() -> PanelContainer:
	var rail := PanelContainer.new()
	rail.custom_minimum_size = Vector2(236.0, 0.0)
	rail.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rail.add_theme_stylebox_override("panel", _rail_style())

	var v: VBoxContainer = Ui.vbox(Tokens.SPACE_2)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rail.add_child(v)

	# Brand block: Sightline emblem + wordmark + version.
	var brand_row: HBoxContainer = Ui.hbox(Tokens.SPACE_3)
	brand_row.name = "BrandRow"
	var logo := TextureRect.new()
	logo.name = "BrandLogo"
	logo.custom_minimum_size = Vector2(54.0, 54.0)
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if ResourceLoader.exists(BRAND_LOGO_PATH):
		var tex: Resource = load(BRAND_LOGO_PATH)
		if tex is Texture2D:
			logo.texture = tex as Texture2D
	brand_row.add_child(logo)
	var brand_text: VBoxContainer = Ui.vbox(1)
	brand_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	brand_text.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var wordmark: Label = Ui.label("SIGHTLINE", 20, Tokens.ACCENT, true)
	brand_text.add_child(wordmark)
	var app_name: Label = Ui.label("AIM TRAINER", Tokens.TYPE_XS, Tokens.TEXT, true)
	brand_text.add_child(app_name)
	var version_label: Label = Ui.label(VERSION_TEXT, Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	version_label.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_XS))
	brand_text.add_child(version_label)
	brand_row.add_child(brand_text)
	v.add_child(brand_row)
	_logo = logo
	_wordmark = wordmark
	_app_name = app_name
	_version_label = version_label

	var gap_top := Control.new()
	gap_top.custom_minimum_size = Vector2(0.0, 22.0)
	gap_top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(gap_top)

	# Nav buttons
	_nav_entries.clear()
	_nav_hover = ""
	for spec in NAV_SPECS:
		var sp: Dictionary = spec
		v.add_child(_make_nav_button(str(sp["key"]), str(sp["label"]), str(sp["icon"])))

	# Push the preset selector to the bottom
	var grow := Control.new()
	grow.size_flags_vertical = Control.SIZE_EXPAND_FILL
	grow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(grow)

	var preset_caption: Label = Ui.label("ACTIVE PRESET", Tokens.TYPE_XS, Tokens.TEXT_MUTED, true)
	v.add_child(preset_caption)

	# Preset picker: compact toggle chips (wrapped in the 200 px rail column).
	_preset_option = ToggleGroup.new()
	_preset_option.compact = true
	_preset_option.name = "PresetToggleGroup"
	for i in range(PRESET_KEYS.size()):
		_preset_option.add_item(PRESET_LABELS[i], "Use the %s preset for new drills" % PRESET_LABELS[i])
	_preset_option.select(maxi(0, PRESET_KEYS.find(_current_preset)))
	_preset_option.tooltip_text = "Preset used for new drills. Synced with the Play hub filter and Services.preset."
	_preset_option.item_selected.connect(_on_preset_option_selected)
	v.add_child(_preset_option)

	var preset_hint: Label = Ui.label("Sets target size, speed and reaction windows for the next drill.", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	preset_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	preset_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(preset_hint)
	_preset_caption = preset_caption
	_preset_hint = preset_hint

	_update_nav_styles()
	return rail


func _make_nav_button(screen_key: String, text: String, icon_kind: String) -> PanelContainer:
	var root := PanelContainer.new()
	root.custom_minimum_size = Vector2(0.0, 42.0)
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var row: HBoxContainer = Ui.hbox(Tokens.SPACE_3)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL

	var icon := VectorIcon.new()
	icon.kind = icon_kind
	icon.size_px = 18.0
	icon.color = Tokens.TEXT_MUTED
	row.add_child(icon)

	var text_label: Label = Ui.label(text, Tokens.TYPE_SM, Tokens.TEXT_MUTED, false)
	text_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(text_label)
	root.add_child(row)

	var overlay := Button.new()
	overlay.text = ""
	overlay.flat = true
	overlay.focus_mode = Control.FOCUS_ALL
	overlay.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	overlay.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	overlay.size_flags_vertical = Control.SIZE_EXPAND_FILL
	overlay.tooltip_text = "Open %s" % text
	_apply_nav_overlay_styles(overlay)
	overlay.pressed.connect(_on_nav_pressed.bind(screen_key))
	overlay.mouse_entered.connect(_on_nav_hover.bind(screen_key, true))
	overlay.mouse_exited.connect(_on_nav_hover.bind(screen_key, false))
	overlay.focus_entered.connect(_on_nav_hover.bind(screen_key, true))
	overlay.focus_exited.connect(_on_nav_hover.bind(screen_key, false))
	root.add_child(overlay)

	_nav_entries.append({
		"key": screen_key,
		"root": root,
		"icon": icon,
		"label": text_label,
		"overlay": overlay,
	})
	return root


func _nav_overlay_style() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	# Subtle white wash over the glass rail (works on dark and light themes alike).
	sb.bg_color = Tokens.with_alpha(Tokens.TEXT, 0.05)
	sb.set_corner_radius_all(Tokens.RADIUS_MD)
	sb.corner_detail = 6
	sb.anti_aliasing = true
	return sb


## (Re)apply the overlay + focus styleboxes of a nav button; called at build time and
## again from _restyle_chrome() after a theme switch.
func _apply_nav_overlay_styles(overlay: Button) -> void:
	if overlay == null:
		return
	overlay.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	overlay.add_theme_stylebox_override("hover", _nav_overlay_style())
	overlay.add_theme_stylebox_override("pressed", _nav_overlay_style())
	overlay.add_theme_stylebox_override("hover_pressed", _nav_overlay_style())
	overlay.add_theme_stylebox_override("disabled", StyleBoxEmpty.new())
	var focus_style: StyleBoxFlat = ThemeBuilder.panel_style(Color(0.0, 0.0, 0.0, 0.0), Tokens.RADIUS_MD, Tokens.ACCENT, false)
	focus_style.set_border_width_all(2)
	focus_style.expand_margin_left = 1.0
	focus_style.expand_margin_right = 1.0
	focus_style.expand_margin_top = 1.0
	focus_style.expand_margin_bottom = 1.0
	overlay.add_theme_stylebox_override("focus", focus_style)


func _update_nav_styles() -> void:
	for entry in _nav_entries:
		if not (entry is Dictionary):
			continue
		var e: Dictionary = entry
		var key: String = str(e["key"])
		var root: PanelContainer = e["root"] as PanelContainer
		var icon: VectorIcon = e["icon"] as VectorIcon
		var text_label: Label = e["label"] as Label
		if root == null or icon == null or text_label == null:
			continue
		var active: bool = key == _current_screen
		var hot: bool = key == _nav_hover

		var sb: StyleBoxFlat = ThemeBuilder.panel_style(Color(0.0, 0.0, 0.0, 0.0), Tokens.RADIUS_MD, Color(0.0, 0.0, 0.0, 0.0))
		sb.content_margin_left = 12.0
		sb.content_margin_right = 12.0
		sb.content_margin_top = 9.0
		sb.content_margin_bottom = 9.0
		if active:
			sb.bg_color = Tokens.with_alpha(Tokens.ACCENT, 0.13)
			sb.border_color = Tokens.with_alpha(Tokens.ACCENT, 0.55)
			sb.set_border_width_all(1)
		elif hot:
			sb.bg_color = Tokens.SURFACE_2
			sb.border_color = Tokens.BORDER
			sb.set_border_width_all(1)
		root.add_theme_stylebox_override("panel", sb)

		var tint: Color = Tokens.TEXT_MUTED
		if active:
			tint = Tokens.ACCENT
		elif hot:
			tint = Tokens.TEXT
		icon.color = tint
		text_label.add_theme_color_override("font_color", tint)
		text_label.add_theme_font_override("font", Tokens.font(Tokens.TYPE_SM, active))


## Re-apply the active palette to the shell chrome (backdrop, rail, brand labels, nav
## overlay + focus styles). Views are rebuilt separately by _rebuild_views().
func _restyle_chrome() -> void:
	if _backdrop != null:
		_backdrop.queue_redraw()
	if _rail != null:
		_rail.add_theme_stylebox_override("panel", _rail_style())
	if _wordmark != null:
		_wordmark.add_theme_color_override("font_color", Tokens.ACCENT)
	if _app_name != null:
		_app_name.add_theme_color_override("font_color", Tokens.TEXT)
	if _version_label != null:
		_version_label.add_theme_color_override("font_color", Tokens.TEXT_MUTED)
	if _preset_caption != null:
		_preset_caption.add_theme_color_override("font_color", Tokens.TEXT_MUTED)
	if _preset_hint != null:
		_preset_hint.add_theme_color_override("font_color", Tokens.TEXT_MUTED)
	for entry in _nav_entries:
		if entry is Dictionary:
			_apply_nav_overlay_styles((entry as Dictionary).get("overlay") as Button)
	_update_nav_styles()


## Free every view and build them again with the current palette (views cache token
## colours at construction time). Keeps the active screen, preset and chrome.
func _rebuild_views() -> void:
	if _content == null:
		return
	var screen: String = _current_screen
	if _screen_tween != null and _screen_tween.is_valid():
		_screen_tween.kill()
	for child in _content.get_children():
		_content.remove_child(child)
		child.queue_free()
	_play_hub = null
	_calibrator = null
	_analytics = null
	_optimizer = null
	_settings = null
	_build_views()
	_sync_preset_option()
	_analytics.set_preset(_current_preset)
	show_screen(screen)


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

## Active UI colour theme key (one of OTLTokens.THEME_ORDER).
func ui_theme() -> String:
	return _applied_theme


## Switch the UI colour theme live: rewrite the tokens, rebuild the Theme, restyle the
## chrome and rebuild every view so cached token colours pick up the new palette.
## Unknown keys fall back to the default theme. Returns true when the theme changed.
func apply_ui_theme(key: String) -> bool:
	var applied: String = Tokens.normalize_theme(key)
	if applied == _applied_theme:
		return false
	Tokens.set_theme(applied)
	_applied_theme = applied
	theme = ThemeBuilder.build()
	_restyle_chrome()
	_rebuild_views()
	return true


## Switch the visible view: "hub" | "optimizer" | "calibrator" | "analytics" | "settings".
## The incoming view fades/slides in (0.18 s) so navigation feels responsive.
func show_screen(screen: String) -> void:
	var target: String = screen if SCREENS.has(screen) else "hub"
	_current_screen = target
	if _play_hub != null:
		_play_hub.visible = target == "hub"
	if _optimizer != null:
		_optimizer.visible = target == "optimizer"
	if _calibrator != null:
		_calibrator.visible = target == "calibrator"
	if _analytics != null:
		_analytics.visible = target == "analytics"
	if _settings != null:
		_settings.visible = target == "settings"
	_update_nav_styles()
	if target == "hub" and _play_hub != null:
		_play_hub.refresh()
	elif target == "optimizer" and _optimizer != null:
		_optimizer.refresh()
	elif target == "analytics" and _analytics != null:
		_analytics.set_preset(_current_preset)
	elif target == "settings" and _settings != null:
		# The Calibrator may have saved a new aim profile since this view was built.
		_settings.sync_aim_profile()
	_play_screen_transition(target)


func _play_screen_transition(target: String) -> void:
	var view: Control = null
	match target:
		"hub":
			view = _play_hub
		"optimizer":
			view = _optimizer
		"calibrator":
			view = _calibrator
		"analytics":
			view = _analytics
		"settings":
			view = _settings
	if view == null or not is_inside_tree():
		return
	if _screen_tween != null and _screen_tween.is_valid():
		_screen_tween.kill()
	# Ease-out fade plus a short slide from the right on the incoming view. Containers own
	# the resting position, so the slide starts from a temporary offset.
	view.modulate = Color(1.0, 1.0, 1.0, 0.0)
	if not Tokens.motion_enabled:
		view.modulate = Color(1.0, 1.0, 1.0, 1.0)
		return
	var home: Vector2 = view.position
	view.position = home + Vector2(SCREEN_SLIDE_PX, 0.0)
	_screen_tween = create_tween()
	_screen_tween.set_ease(Tween.EASE_OUT)
	_screen_tween.set_trans(Tween.TRANS_CUBIC)
	_screen_tween.set_parallel(true)
	_screen_tween.tween_property(view, "modulate:a", 1.0, SCREEN_FADE_S)
	_screen_tween.tween_property(view, "position", home, SCREEN_FADE_S + 0.04)


## Keep the hub's weapon picker in sync with the persisted loadout (called by main).
func sync_weapon_selection(weapon_id: String) -> void:
	if _play_hub != null:
		_play_hub.set_weapon_selection(weapon_id)


## Keep the Settings HUD & firing toggles in sync with values changed mid-drill (G key).
func sync_hud_settings(cfg: Dictionary) -> void:
	if _settings != null:
		_settings.sync_hud_config(cfg)


## Update the active preset everywhere (nav selector, Services.preset, hub, analytics).
func set_preset(key: String) -> void:
	if key.is_empty():
		return
	_current_preset = key
	_sync_preset_option()
	if _analytics != null:
		_analytics.set_preset(key)
	var svc: Node = _services()
	if svc != null:
		var previous: Variant = svc.get("preset")
		if typeof(previous) != TYPE_STRING or (previous as String) != key:
			svc.set("preset", key)
			if svc.has_signal("preset_changed"):
				svc.emit_signal("preset_changed", key)


func current_preset() -> String:
	return _current_preset


## Slide-and-squash toast in the bottom-right corner. [param kind] is "info",
## "success", "warn" or "error". Safe to call at any time; never grabs focus.
func toast(text: String, kind: String = "info", duration: float = 2.6) -> void:
	if _toasts != null:
		_toasts.show_toast(text, kind, duration)


## The toast host (for smoke tests).
func toast_host() -> Control:
	return _toasts


func _on_view_toast(text: String, kind: String) -> void:
	toast(text, kind)


## Called by main when a drill launches: hide the shell so the 3-D arena and HUD show,
## and switch decorative motion off so hover/press tweens cannot add frame jitter.
func on_drill_started(meta: Dictionary) -> void:
	_last_started_meta = meta
	Tokens.motion_enabled = false
	visible = false


## Called by main when a drill ends: show the shell on Analytics with the result.
## Blind A/B rounds (result carries "ab_round") return to the Optimizer instead so the
## pair is judged and revealed there.
func on_drill_finished(result: Dictionary) -> void:
	Tokens.motion_enabled = true
	visible = true
	var ab_v: Variant = result.get("ab_round", {})
	if ab_v is Dictionary and not (ab_v as Dictionary).is_empty():
		show_screen("optimizer")
		if _optimizer != null:
			_optimizer.on_ab_round_finished(result)
		return
	show_screen("analytics")
	_analytics.show_result(result)


## Reload the Play hub catalogue and recommendations.
func refresh_hub() -> void:
	if _play_hub != null:
		_play_hub.refresh()


## Re-fetch the ML Sens Optimizer report and redraw it (also used by smoke tests).
func refresh_optimizer() -> void:
	if _optimizer != null:
		_optimizer.refresh()


## The Optimizer view (for smoke tests / deep links).
func optimizer_view() -> Control:
	return _optimizer


## The Analytics view (for smoke tests).
func analytics_view() -> OTLAnalyticsView:
	return _analytics


# ---------------------------------------------------------------------------
# Internal handlers
# ---------------------------------------------------------------------------

func _sync_preset_option() -> void:
	if _preset_option == null:
		return
	var index: int = PRESET_KEYS.find(_current_preset)
	if index < 0 or _preset_option.selected == index:
		return
	_syncing_preset = true
	_preset_option.select(index)
	_syncing_preset = false


func _on_preset_option_selected(index: int) -> void:
	if _syncing_preset:
		return
	if index < 0 or index >= PRESET_KEYS.size():
		return
	set_preset(PRESET_KEYS[index])


func _on_external_preset_changed(key: String) -> void:
	if key.is_empty():
		return
	if key == _current_preset:
		_sync_preset_option()
		return
	_current_preset = key
	_sync_preset_option()
	if _analytics != null:
		_analytics.set_preset(key)


func _on_nav_pressed(screen_key: String) -> void:
	show_screen(screen_key)


func _on_nav_hover(screen_key: String, entered: bool) -> void:
	if entered:
		_nav_hover = screen_key
	elif _nav_hover == screen_key:
		_nav_hover = ""
	_update_nav_styles()


func _on_view_drill_selected(drill_id: String, preset: String) -> void:
	if not preset.is_empty() and preset != _current_preset:
		set_preset(preset)
	drill_requested.emit(drill_id, preset)


func _on_settings_crosshair_changed(cfg: Dictionary) -> void:
	crosshair_changed.emit(cfg)


func _on_settings_display_changed(cfg: Dictionary) -> void:
	display_settings_changed.emit(cfg)


func _on_settings_aim_changed(cfg: Dictionary) -> void:
	aim_changed.emit(cfg)


func _on_settings_graphics_changed(cfg: Dictionary) -> void:
	graphics_changed.emit(cfg)


func _on_settings_hud_changed(cfg: Dictionary) -> void:
	hud_settings_changed.emit(cfg)


## Settings -> Appearance picked a new UI theme (already saved to [ui] theme by the view).
func _on_settings_ui_theme_changed(key: String) -> void:
	if apply_ui_theme(key):
		toast("Theme: %s" % Tokens.theme_label(key), "info", 2.0)


func _on_hub_weapon_changed(weapon_id: String) -> void:
	weapon_changed.emit(weapon_id)
	if not weapon_id.is_empty():
		toast("Loadout updated", "info", 1.8)


func _on_optimizer_requested() -> void:
	show_screen("optimizer")


func _on_optimizer_ab_round_requested(meta: Dictionary) -> void:
	if meta.is_empty():
		return
	ab_round_requested.emit(meta)


## "Apply as aim profile" pressed on the Optimizer or Analytics card: persist [aim] into
## user://settings.cfg (other sections preserved), tell main (aim_changed -> live runner
## aim model), refresh Settings and re-run the optimizer so the view shows the new profile.
func _on_apply_aim_requested(cfg: Dictionary) -> void:
	var game_id: String = str(cfg.get("game_id", "")).strip_edges()
	var sens: float = float(cfg.get("sens", 0.0))
	var dpi: float = float(cfg.get("dpi", 0.0))
	if game_id.is_empty() or sens <= 0.0 or dpi <= 0.0:
		return
	var file := ConfigFile.new()
	file.load(SETTINGS_PATH)  # keep crosshair, display, graphics, audio, data, hub, sens_ab…
	file.set_value("aim", "game_id", game_id)
	file.set_value("aim", "sens", sens)
	file.set_value("aim", "dpi", dpi)
	file.save(SETTINGS_PATH)
	if _settings != null:
		_settings.sync_aim_profile()
	aim_changed.emit({
		"game_id": game_id,
		"game_name": SensRequest.display_name(game_id),
		"sens": sens,
		"dpi": dpi,
		"deg_per_count": 0.0,
	})
	if _optimizer != null:
		_optimizer.refresh()
	if _analytics != null:
		_analytics.refresh_sens_card()
	toast("Sensitivity applied to your aim profile", "success")
