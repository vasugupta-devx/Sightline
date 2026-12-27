class_name OTLPlayHub
extends VBoxContainer
## Instant Play Hub — flagship-first drill catalogue with search, preset filter,
## VALORANT / CS2 / All FPS game-focus pills, pinned hero row (flagship drill + ML Sens
## Optimizer) and telemetry-driven recommendations.
##
## Bridge usage (all guarded, null when gdext_bridge is not loaded):
##   Services.runner.call("list_drills")              -> drill catalogue JSON
##   Services.runner.call("list_weapons")             -> weapon catalogue + real recoil patterns
##   Services.telemetry.call("recommend")             -> onboarding / weakest-axis picks
##   OTLSensRequest.fetch(...) -> TelemetryNode.sens_report (ML Sens Optimizer hero card)
##
## Signals:
##   drill_selected(drill_id, preset) — launch a drill
##   weapon_changed(weapon_id)        — loadout changed ("" = drill default)
##   optimizer_requested              — open the ML Sensitivity Optimizer screen

signal drill_selected(drill_id: String, preset: String)
## Loadout changed. weapon_id = "" restores each drill's own weapon.
signal weapon_changed(weapon_id: String)
## The hero ML Sens Optimizer card asked to open the optimizer screen.
signal optimizer_requested
## Transient notification request forwarded to the shell's toast host (text, kind).
signal toast_requested(text: String, kind: String)

const Tokens = preload("res://ui/theme/tokens.gd")
const ThemeBuilder = preload("res://ui/theme/theme_builder.gd")
const Ui = preload("res://ui/ui_utils.gd")
const VectorIcon = preload("res://ui/widgets/vector_icon.gd")
const ToggleGroup = preload("res://ui/components/segmented_pill_group.gd")
const DrillCard = preload("res://ui/widgets/drill_card.gd")
const RecoilPreview = preload("res://ui/widgets/recoil_preview.gd")
const SensRequest = preload("res://ui/sens_request.gd")

const SETTINGS_PATH := "user://settings.cfg"
const HUB_SECTION := "hub"
const GAUNTLET_ID := "20_cold_start_diagnostic_gauntlet"
const OFFLINE_TEXT := "Bridge offline — build gdext_bridge (tools/setup)"
const GAME_FILTERS: Array = [
	{"key": "valorant", "label": "VALORANT", "tip": "Focus VALORANT: VALORANT-tuned archetypes + cross-game drills (includes Drill 21 and the 7 new archetypes)"},
	{"key": "cs2", "label": "CS2", "tip": "Focus CS2: Counter-Strike 2 drills + cross-game drills (includes Drill 21 and 6 of the new archetypes)"},
	{"key": "all", "label": "All FPS", "tip": "Show every drill across all games"},
]
const FALLBACK_PRESETS: Array = [
	{"key": "tac_fps", "label": "Tactical FPS"},
	{"key": "hero_arena", "label": "Hero Arena"},
	{"key": "battle_royale", "label": "Battle Royale"},
	{"key": "extraction", "label": "Extraction"},
]

var _all_drills: Array = []
var _presets: Array = []
var _flagship_id: String = "21_long_range_tap_reset"
var _filter_keys: Array[String] = []
var _syncing: bool = false
var _built: bool = false

var _search: LineEdit = null
var _preset_filter: ToggleGroup = null
var _toolbar: HBoxContainer = null
var _quick_warmup_btn: Button = null
var _scroll: ScrollContainer = null
var _offline_panel: PanelContainer = null
var _offline_label: Label = null
var _retry_button: Button = null
var _content_box: VBoxContainer = null
var _recommended_hint: Label = null
var _recommended_row: HBoxContainer = null
var _flagship_slot: VBoxContainer = null
var _list_header: HBoxContainer = null
var _count_label: Label = null
var _grid: GridContainer = null
var _empty_label: Label = null

# Game-focus quick filter (VALORANT / CS2 / All FPS) + ML Sens Optimizer hero card
var _game_filter: String = ""
var _game_pill_row: HBoxContainer = null
var _game_pill_btns: Dictionary = {}
var _game_filter_hint: Label = null
var _sens_report: Dictionary = {}

# Loadout bar (weapon override + live recoil preview)
var _loadout_panel: PanelContainer = null
var _weapon_search: LineEdit = null
var _weapon_list: ItemList = null
var _weapon_info: Label = null
## Typed as Control (not OTLRecoilPreview) so the hub never depends on the editor's
## global class cache being regenerated after a fresh checkout.
var _recoil_preview: Control = null
var _weapons: Array = []
var _weapon_ids: Array[String] = []
var _weapon_selected: String = ""


func _ready() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", Tokens.SPACE_4)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()
	var svc: Node = _services()
	if svc != null and svc.has_signal("preset_changed"):
		svc.connect("preset_changed", Callable(self, "_on_external_preset_changed"))
	refresh()


func _services() -> Node:
	return get_node_or_null("/root/Services")


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

## Reload the drill catalogue and recommendations from the bridge.
func refresh() -> void:
	if not _built:
		return
	Ui.clear_children(_flagship_slot)
	Ui.clear_children(_grid)
	_all_drills = []
	var svc: Node = _services()
	var runner: Node = Ui.bridge(svc, "runner")
	if runner == null:
		_show_offline(OFFLINE_TEXT, true)
		return
	var data: Dictionary = Ui.parse_dict(runner.call("list_drills"))
	var drills_value: Variant = data.get("drills", null)
	if not (drills_value is Array):
		_show_offline("Drill catalog unavailable — list_drills() returned invalid data. Retry, or rebuild the bridge with tools/setup.", true)
		return
	_all_drills = drills_value as Array
	var presets_value: Variant = data.get("presets", [])
	_presets = []
	if presets_value is Array:
		_presets = presets_value as Array
	_flagship_id = str(data.get("flagship_id", "21_long_range_tap_reset"))
	_offline_panel.visible = false
	_toolbar.visible = true
	_scroll.visible = true
	if _game_pill_row != null:
		_game_pill_row.visible = true
	_load_saved_game_filter()
	_update_game_pill_styles()
	_refresh_loadout()
	_populate_presets()
	_sync_filter_to_services()
	_refresh_sens_report()
	_refresh_recommendations()
	_rebuild_list()


# ---------------------------------------------------------------------------
# Construction
# ---------------------------------------------------------------------------

func _build() -> void:
	_built = true

	# Header
	var title_label: Label = Ui.label("Instant Play Hub", Tokens.TYPE_XL, Tokens.TEXT, true)
	add_child(title_label)
	var subtitle: Label = Ui.label(
		"Pick a drill, choose your preset, and start training. Every session feeds your analytics and recommendations.",
		Tokens.TYPE_SM, Tokens.TEXT_MUTED, false
	)
	subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(subtitle)

	# Game-focus quick filter: VALORANT / CS2 / All FPS (remembers your last active game)
	_build_game_pills()

	# Loadout bar: weapon selector + real recoil pattern preview
	_build_loadout()

	# Toolbar
	_toolbar = Ui.hbox(Tokens.SPACE_2)
	_toolbar.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	_search = LineEdit.new()
	_search.placeholder_text = "Search drills by title, summary, or tag…"
	_search.clear_button_enabled = true
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search.custom_minimum_size = Vector2(240.0, 38.0)
	_search.tooltip_text = "Case-insensitive search across drill titles, summaries and tags"
	_search.text_changed.connect(_on_search_changed)
	_toolbar.add_child(_search)

	# Preset filter: compact toggle chips (synced with the active preset) instead of a dropdown.
	_preset_filter = ToggleGroup.new()
	_preset_filter.name = "PresetFilterToggleGroup"
	_preset_filter.compact = true
	_preset_filter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_preset_filter.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_preset_filter.size_flags_stretch_ratio = 1.6
	_preset_filter.tooltip_text = "Filter drills by preset (synced with the active preset)"
	_preset_filter.item_selected.connect(_on_filter_selected)
	_toolbar.add_child(_preset_filter)

	# Quick Warm-Up: one click from launch (Hub is the first screen) straight into Drill 20,
	# the Cold-Start Diagnostic Gauntlet (6 mini-rounds across every aim axis).
	_quick_warmup_btn = Ui.button("Quick Warm-Up", true)
	_quick_warmup_btn.tooltip_text = "1-click warm-up: starts Drill 20 — Cold-Start Diagnostic Gauntlet (6 mini-rounds, all aim axes)"
	_quick_warmup_btn.pressed.connect(_on_gauntlet_pressed)
	_toolbar.add_child(_quick_warmup_btn)
	add_child(_toolbar)

	# Offline / error panel
	_offline_panel = PanelContainer.new()
	var offline_style: StyleBoxFlat = ThemeBuilder.panel_style(Tokens.with_alpha(Tokens.WARN, 0.10), Tokens.RADIUS_MD, Tokens.with_alpha(Tokens.WARN, 0.55))
	offline_style.content_margin_left = 14.0
	offline_style.content_margin_right = 14.0
	offline_style.content_margin_top = 12.0
	offline_style.content_margin_bottom = 12.0
	_offline_panel.add_theme_stylebox_override("panel", offline_style)
	_offline_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var offline_row: HBoxContainer = Ui.hbox(Tokens.SPACE_3)
	offline_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var offline_icon := VectorIcon.new()
	offline_icon.kind = "warning"
	offline_icon.color = Tokens.WARN
	offline_icon.size_px = 20.0
	offline_row.add_child(offline_icon)
	_offline_label = Ui.label("", Tokens.TYPE_SM, Tokens.TEXT, false)
	_offline_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_offline_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_offline_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	offline_row.add_child(_offline_label)
	_retry_button = Ui.ghost_button("Retry")
	_retry_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_retry_button.pressed.connect(refresh)
	offline_row.add_child(_retry_button)
	_offline_panel.add_child(offline_row)
	_offline_panel.visible = false
	add_child(_offline_panel)

	# Scrollable body
	_scroll = ScrollContainer.new()
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_scroll.follow_focus = true
	add_child(_scroll)

	_content_box = Ui.vbox(Tokens.SPACE_4)
	_content_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_content_box)

	# Recommended next strip
	var rec_section: VBoxContainer = Ui.vbox(6)
	rec_section.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rec_section.add_child(Ui.label("Recommended next", Tokens.TYPE_LG, Tokens.TEXT, true))
	_recommended_hint = Ui.label("", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	_recommended_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rec_section.add_child(_recommended_hint)
	_recommended_row = Ui.hbox(Tokens.SPACE_3)
	_recommended_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rec_section.add_child(_recommended_row)
	_content_box.add_child(rec_section)

	# Flagship slot (pinned first inside the drill list)
	_flagship_slot = Ui.vbox(0)
	_flagship_slot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content_box.add_child(_flagship_slot)

	# List header
	_list_header = Ui.hbox(Tokens.SPACE_3)
	_list_header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_header.add_child(Ui.label("All drills", Tokens.TYPE_LG, Tokens.TEXT, true))
	_count_label = Ui.label("", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	_count_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_count_label.size_flags_vertical = Control.SIZE_SHRINK_END
	_count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_list_header.add_child(_count_label)
	_content_box.add_child(_list_header)

	# Drill grid (3 columns)
	_grid = GridContainer.new()
	_grid.columns = 3
	_grid.add_theme_constant_override("h_separation", Tokens.SPACE_3)
	_grid.add_theme_constant_override("v_separation", Tokens.SPACE_3)
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_content_box.add_child(_grid)

	_empty_label = Ui.label("", Tokens.TYPE_SM, Tokens.TEXT_MUTED, false)
	_empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_label.custom_minimum_size = Vector2(0.0, 80.0)
	_empty_label.visible = false
	_content_box.add_child(_empty_label)


func _show_offline(message: String, show_retry: bool) -> void:
	_offline_label.text = message
	_retry_button.visible = show_retry
	_offline_panel.visible = true
	_toolbar.visible = false
	_scroll.visible = false
	if _loadout_panel != null:
		_loadout_panel.visible = false
	if _game_pill_row != null:
		_game_pill_row.visible = false


# ---------------------------------------------------------------------------
# Game-focus pills (VALORANT / CS2 / All FPS)
# ---------------------------------------------------------------------------

func _build_game_pills() -> void:
	_game_pill_row = Ui.hbox(Tokens.SPACE_2)
	_game_pill_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var cap: Label = Ui.label("GAME FOCUS", Tokens.TYPE_XS, Tokens.TEXT_MUTED, true)
	cap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_game_pill_row.add_child(cap)
	_game_pill_btns.clear()
	for spec in GAME_FILTERS:
		var sp: Dictionary = spec
		var key: String = str(sp["key"])
		var b: Button = Ui.button(str(sp["label"]), false)
		b.custom_minimum_size = Vector2(116.0, 36.0)
		b.tooltip_text = str(sp["tip"])
		b.pressed.connect(_on_game_filter_pressed.bind(key))
		_game_pill_row.add_child(b)
		_game_pill_btns[key] = b
	_game_pill_row.add_child(Ui.spacer())
	_game_filter_hint = Ui.label("", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	_game_filter_hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_game_pill_row.add_child(_game_filter_hint)
	add_child(_game_pill_row)


func _is_game_filter(key: String) -> bool:
	for spec in GAME_FILTERS:
		if str((spec as Dictionary).get("key", "")) == key:
			return true
	return false


## Saved [hub] filter, else the [aim] game_id when it is valorant/cs2, else "all".
func _load_saved_game_filter() -> void:
	if not _game_filter.is_empty():
		return
	_game_filter = "all"
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return
	var saved: String = str(cfg.get_value(HUB_SECTION, "filter", "")).strip_edges().to_lower()
	if _is_game_filter(saved):
		_game_filter = saved
		return
	var aim_game: String = str(cfg.get_value("aim", "game_id", "")).strip_edges().to_lower()
	if aim_game == "valorant" or aim_game == "cs2":
		_game_filter = aim_game


func _save_game_filter() -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)  # keep every other section
	cfg.set_value(HUB_SECTION, "filter", _game_filter)
	cfg.save(SETTINGS_PATH)


func _update_game_pill_styles() -> void:
	for spec in GAME_FILTERS:
		var sp: Dictionary = spec
		var key: String = str(sp.get("key", ""))
		var b: Button = _game_pill_btns.get(key, null) as Button
		if b == null:
			continue
		var active: bool = key == _game_filter
		var normal_bg: Color = Tokens.with_alpha(Tokens.ACCENT, 0.16) if active else Tokens.SURFACE_2
		var normal_border: Color = Tokens.with_alpha(Tokens.ACCENT, 0.80) if active else Tokens.BORDER
		var hover_bg: Color = Tokens.with_alpha(Tokens.ACCENT, 0.24) if active else Tokens.SURFACE_3
		var hover_border: Color = Tokens.ACCENT if active else Tokens.BORDER_STRONG
		var normal: StyleBoxFlat = ThemeBuilder.panel_style(normal_bg, Tokens.RADIUS_MD, normal_border)
		normal.content_margin_left = 18.0
		normal.content_margin_right = 18.0
		normal.content_margin_top = 8.0
		normal.content_margin_bottom = 8.0
		var hover: StyleBoxFlat = ThemeBuilder.panel_style(hover_bg, Tokens.RADIUS_MD, hover_border)
		hover.content_margin_left = 18.0
		hover.content_margin_right = 18.0
		hover.content_margin_top = 8.0
		hover.content_margin_bottom = 8.0
		b.add_theme_stylebox_override("normal", normal)
		b.add_theme_stylebox_override("hover", hover)
		b.add_theme_stylebox_override("pressed", hover)
		b.add_theme_stylebox_override("hover_pressed", hover)
		var tint: Color = Tokens.ACCENT if active else Tokens.TEXT
		b.add_theme_color_override("font_color", tint)
		b.add_theme_color_override("font_hover_color", tint)
		b.add_theme_color_override("font_pressed_color", tint)
		b.add_theme_color_override("font_hover_pressed_color", tint)
		b.add_theme_color_override("font_focus_color", tint)
		b.add_theme_font_override("font", Tokens.font(Tokens.TYPE_SM, active))
	if _game_filter_hint != null:
		match _game_filter:
			"valorant":
				_game_filter_hint.text = "VALORANT-tuned + cross-game drills"
			"cs2":
				_game_filter_hint.text = "CS2-tuned + cross-game drills"
			_:
				_game_filter_hint.text = "Every drill, every game"


func _on_game_filter_pressed(key: String) -> void:
	if not _is_game_filter(key) or key == _game_filter:
		return
	_game_filter = key
	_save_game_filter()
	_update_game_pill_styles()
	_rebuild_list()


func _has_game(d: Dictionary, game_id: String) -> bool:
	var games_v: Variant = d.get("games", null)
	if not (games_v is Array):
		return true
	var games: Array = games_v as Array
	if games.is_empty():
		return true
	return games.has(game_id)


# ---------------------------------------------------------------------------
# ML Sens Optimizer hero card
# ---------------------------------------------------------------------------

func _refresh_sens_report() -> void:
	var svc: Node = _services()
	var telemetry: Node = Ui.bridge(svc, "telemetry")
	var input_cal: Node = Ui.bridge(svc, "input_cal")
	if telemetry == null:
		_sens_report = {}
		return
	_sens_report = SensRequest.fetch(telemetry, input_cal)


## Build the pinned ML Sens Optimizer hero card (always shown beside the flagship card).
func _build_ml_hero_card() -> PanelContainer:
	var report: Dictionary = _sens_report
	var status: String = str(report.get("status", ""))
	var headline: String = ""
	var detail: String = ""
	var ready: bool = status == "ready"
	if report.is_empty():
		headline = "Telemetry bridge offline"
		detail = "The optimizer reads trainer telemetry through the Rust bridge."
	elif ready:
		headline = str(report.get("headline", "Sensitivity suggestion ready"))
		if headline.is_empty():
			headline = "Sensitivity suggestion ready"
		detail = "Confidence %d%%  ·  %d sessions  ·  %d shots  ·  %s" % [
			int(report.get("confidence", 0)), int(report.get("sessions_used", 0)),
			int(report.get("shots_used", 0)), str(report.get("model", "")),
		]
	elif status == "collecting":
		var needed: int = maxi(int(report.get("drills_needed", 0)), 0)
		headline = "Collecting data — %d more drill%s needed" % [needed, "" if needed == 1 else "s"]
		detail = "Finish any drill — every logged session feeds the model."
	else:
		headline = str(report.get("headline", "Optimizer unavailable"))
		if headline.is_empty():
			headline = "Optimizer unavailable"
		detail = "Open the optimizer and press Refresh to retry."

	var card := PanelContainer.new()
	var sb: StyleBoxFlat = ThemeBuilder.panel_style(Tokens.SURFACE_2, Tokens.RADIUS_LG, Tokens.ACCENT_2)
	sb.set_border_width_all(2)
	sb.content_margin_left = 20.0
	sb.content_margin_right = 20.0
	sb.content_margin_top = 18.0
	sb.content_margin_bottom = 18.0
	card.add_theme_stylebox_override("panel", sb)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.size_flags_vertical = Control.SIZE_EXPAND_FILL
	card.custom_minimum_size = Vector2(290.0, 0.0)
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var root: VBoxContainer = Ui.vbox(Tokens.SPACE_2)
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	card.add_child(root)

	var chip_row: HBoxContainer = Ui.hbox(Tokens.SPACE_2)
	chip_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	chip_row.add_child(Ui.chip("ML SENS OPTIMIZER", false))
	chip_row.add_child(Ui.chip("NO GAME HOOKS", false))
	root.add_child(chip_row)

	var title_l: Label = Ui.label("Sensitivity Optimizer", Tokens.TYPE_LG, Tokens.TEXT, true)
	title_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(title_l)

	var head_l: Label = Ui.label(headline, Tokens.TYPE_SM, Tokens.ACCENT_2 if ready else Tokens.TEXT, true)
	head_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	head_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head_l.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(head_l)

	var detail_l: Label = Ui.label(detail, Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	detail_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_child(detail_l)

	var bottom: HBoxContainer = Ui.hbox(Tokens.SPACE_2)
	bottom.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(Ui.spacer())
	var open_btn: Button = Ui.button("Open optimizer", true)
	open_btn.tooltip_text = "Open the ML Sensitivity Optimizer: cm/360 curve, overshoot bias, VALORANT + CS2 configs and blind A/B"
	open_btn.pressed.connect(_on_optimizer_pressed)
	bottom.add_child(open_btn)
	root.add_child(bottom)
	return card


func _on_optimizer_pressed() -> void:
	optimizer_requested.emit()


# ---------------------------------------------------------------------------
# Loadout bar (weapon override + recoil preview)
# ---------------------------------------------------------------------------

func _build_loadout() -> void:
	_loadout_panel = PanelContainer.new()
	var sb: StyleBoxFlat = ThemeBuilder.panel_style(Tokens.SURFACE_1, Tokens.RADIUS_LG, Tokens.BORDER)
	sb.content_margin_left = 16.0
	sb.content_margin_right = 16.0
	sb.content_margin_top = 12.0
	sb.content_margin_bottom = 12.0
	_loadout_panel.add_theme_stylebox_override("panel", sb)
	_loadout_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_loadout_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var row: HBoxContainer = Ui.hbox(Tokens.SPACE_4)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var left: VBoxContainer = Ui.vbox(Tokens.SPACE_1)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_child(Ui.label("LOADOUT · WEAPON & RECOIL", Tokens.TYPE_XS, Tokens.TEXT_MUTED, true))

	_weapon_search = LineEdit.new()
	_weapon_search.placeholder_text = "Search weapons — name, class, fire mode…"
	_weapon_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_weapon_search.custom_minimum_size = Vector2(260.0, 34.0)
	_weapon_search.clear_button_enabled = true
	_weapon_search.tooltip_text = "Type to filter the weapon catalogue by name, class, archetype or fire mode. 'Drill default' keeps each drill's own configured weapon."
	_weapon_search.text_changed.connect(_on_weapon_search_changed)
	left.add_child(_weapon_search)

	_weapon_list = ItemList.new()
	_weapon_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_weapon_list.custom_minimum_size = Vector2(260.0, 158.0)
	_weapon_list.max_text_lines = 1
	_weapon_list.allow_reselect = false
	_weapon_list.tooltip_text = "Pick the weapon every drill uses — the live recoil preview follows your choice."
	_weapon_list.item_selected.connect(_on_weapon_selected)
	left.add_child(_weapon_list)

	_weapon_info = Ui.label("", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	_weapon_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_weapon_info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_child(_weapon_info)
	row.add_child(left)

	_recoil_preview = RecoilPreview.new()
	_recoil_preview.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_recoil_preview)

	_loadout_panel.add_child(row)
	_loadout_panel.visible = false
	add_child(_loadout_panel)


## Reload the weapon catalogue and sync the search box / list / preview with `[weapon] id`.
func _refresh_loadout() -> void:
	if _loadout_panel == null:
		return
	_weapons = []
	_weapon_ids = []
	var runner: Node = Ui.bridge(_services(), "runner")
	if runner == null:
		_loadout_panel.visible = false
		return
	var data: Dictionary = Ui.parse_dict(runner.call("list_weapons"))
	var arr_value: Variant = data.get("weapons", null)
	if not (arr_value is Array) or (arr_value as Array).is_empty():
		_loadout_panel.visible = false
		_recoil_preview.clear_weapon()
		return
	_weapons = arr_value as Array
	_weapon_selected = _saved_weapon_id()
	if _weapon_by_id(_weapon_selected).is_empty():
		_weapon_selected = ""
	if _weapon_search != null:
		_weapon_search.text = ""
	_refresh_weapon_list()
	_update_loadout_preview()
	_loadout_panel.visible = true


## Rebuild the visible weapon rows for the search box text. An empty search lists the full
## catalogue with "Drill default" first; any text filters case-insensitively on the weapon
## name, id, class, archetype and fire mode.
func _refresh_weapon_list() -> void:
	if _weapon_list == null:
		return
	var needle: String = _weapon_search.text.strip_edges().to_lower() if _weapon_search != null else ""
	_weapon_list.clear()
	_weapon_ids = []
	var selected_row: int = -1
	if needle.is_empty():
		_weapon_ids.append("")
		_weapon_list.add_item("Drill default — each drill's own weapon")
		if _weapon_selected.is_empty():
			selected_row = 0
	for entry in _weapons:
		if not (entry is Dictionary):
			continue
		var wd: Dictionary = entry as Dictionary
		var wid: String = str(wd.get("id", ""))
		var cls: String = str(wd.get("class", "")).to_upper()
		var hay: String = "%s %s %s %s %s" % [str(wd.get("name", "")), wid, str(wd.get("class", "")), str(wd.get("archetype", "")), str(wd.get("fire_mode", ""))]
		if not needle.is_empty() and hay.to_lower().findn(needle) < 0:
			continue
		var label: String = "%s · %s" % [str(wd.get("name", "?")), cls] if not cls.is_empty() else str(wd.get("name", "?"))
		var row: int = _weapon_ids.size()
		_weapon_ids.append(wid)
		_weapon_list.add_item(label)
		if wid == _weapon_selected:
			selected_row = row
	if selected_row >= 0 and selected_row < _weapon_list.item_count:
		_weapon_list.select(selected_row)
		_weapon_list.ensure_current_is_visible()
	var shown_weapons: int = _weapon_ids.size() - (1 if needle.is_empty() else 0)
	_weapon_list.tooltip_text = "%d of %d weapons shown — every drill runs with the chosen one" % [maxi(0, shown_weapons), _weapon_count()]


func _on_weapon_search_changed(_text: String) -> void:
	_refresh_weapon_list()


func _weapon_count() -> int:
	var n: int = 0
	for entry in _weapons:
		if entry is Dictionary:
			n += 1
	return n


func _saved_weapon_id() -> String:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return ""
	return str(cfg.get_value("weapon", "id", "")).strip_edges()


func _weapon_by_id(weapon_id: String) -> Dictionary:
	if weapon_id.is_empty():
		return {}
	for entry in _weapons:
		if entry is Dictionary and str((entry as Dictionary).get("id", "")) == weapon_id:
			return entry as Dictionary
	return {}


func _update_loadout_preview() -> void:
	var w: Dictionary = _weapon_by_id(_weapon_selected)
	if w.is_empty():
		_recoil_preview.clear_weapon()
		_weapon_info.text = "%d weapons available. Each drill runs with the weapon its config names — pick one above to lock every drill to it." % _weapon_count()
		return
	_recoil_preview.set_weapon(w)
	var rc: Dictionary = w.get("recoil", {}) if w.get("recoil", {}) is Dictionary else {}
	var climb: float = 0.0
	var pattern: Variant = w.get("pattern", [])
	if pattern is Array:
		for r in (pattern as Array):
			if r is Array and (r as Array).size() >= 2:
				climb += float((r as Array)[0])
	var mode: String = str(w.get("fire_mode", "")).to_upper()
	if int(w.get("burst_count", 1)) > 1:
		mode = "%s ×%d" % [mode, int(w.get("burst_count", 1))]
	_weapon_info.text = "%s · %d RPM · %s dmg (×%.1f headshot) · %d-round mag · %s/%s° per shot · %s° full-spray climb · resets in %d ms" % [
		mode,
		int(round(float(w.get("rpm", 0.0)))),
		Ui.fmt_num(float(w.get("damage", 0.0)), 0),
		float(w.get("headshot_multiplier", 1.0)),
		int(w.get("magazine", 0)),
		Ui.fmt_num(float(rc.get("per_shot_pitch_deg", 0.0)), 2),
		Ui.fmt_num(float(rc.get("per_shot_yaw_deg", 0.0)), 2),
		String.num(climb, 1),
		int(rc.get("reset_ready_ms", 0)),
	]


func _on_weapon_selected(index: int) -> void:
	if index < 0 or index >= _weapon_ids.size():
		return
	var id: String = _weapon_ids[index]
	if id == _weapon_selected:
		return
	_weapon_selected = id
	_update_loadout_preview()
	weapon_changed.emit(id)


## Sync the search list with `[weapon] id` without emitting (used when main restores the saved
## loadout after an in-drill switch). Unknown ids fall back to "Drill default".
func set_weapon_selection(weapon_id: String) -> void:
	var id: String = weapon_id.strip_edges()
	if id == _weapon_selected:
		return
	if not id.is_empty() and _weapon_by_id(id).is_empty():
		id = ""
	_weapon_selected = id
	if _weapon_list == null or _weapon_ids.is_empty():
		return
	var idx: int = _weapon_ids.find(id)
	if idx < 0 and _weapon_search != null and not _weapon_search.text.is_empty():
		# The new choice is hidden by the current search: clear it so the row is visible.
		_weapon_search.text = ""
		_refresh_weapon_list()
		idx = _weapon_ids.find(id)
	if idx >= 0:
		_weapon_list.select(idx)
		_weapon_list.ensure_current_is_visible()
	_update_loadout_preview()


# ---------------------------------------------------------------------------
# Preset filter
# ---------------------------------------------------------------------------

func _populate_presets() -> void:
	_filter_keys.clear()
	_preset_filter.clear()
	_filter_keys.append("all")
	_preset_filter.add_item("All presets")
	var source: Array = _presets
	if source.is_empty():
		source = FALLBACK_PRESETS
	for item in source:
		if not (item is Dictionary):
			continue
		var pd: Dictionary = item
		var key: String = str(pd.get("key", ""))
		if key.is_empty() or _filter_keys.has(key):
			continue
		var preset_label: String = str(pd.get("label", key.capitalize()))
		_preset_filter.add_item(preset_label)
		_filter_keys.append(key)


func _service_preset() -> String:
	var svc: Node = _services()
	if svc == null:
		return ""
	var raw: Variant = svc.get("preset")
	if typeof(raw) == TYPE_STRING and not (raw as String).is_empty():
		return raw as String
	return ""


func _active_preset() -> String:
	if _preset_filter != null and _preset_filter.selected >= 0 and _preset_filter.selected < _filter_keys.size():
		var key: String = _filter_keys[_preset_filter.selected]
		if key != "all":
			return key
	var svc_key: String = _service_preset()
	if not svc_key.is_empty():
		return svc_key
	if _filter_keys.has("tac_fps"):
		return "tac_fps"
	for k in _filter_keys:
		if k != "all":
			return k
	return "tac_fps"


func _sync_filter_to_services() -> void:
	var key: String = _service_preset()
	if key.is_empty():
		return
	var index: int = _filter_keys.find(key)
	if index < 0 or _preset_filter == null:
		return
	if _preset_filter.selected == index:
		return
	_syncing = true
	_preset_filter.select(index)
	_syncing = false


func _on_filter_selected(index: int) -> void:
	if _syncing:
		return
	if index < 0 or index >= _filter_keys.size():
		return
	var key: String = _filter_keys[index]
	if key == "all":
		_rebuild_list()
		return
	var svc: Node = _services()
	if svc != null:
		svc.set("preset", key)
		svc.emit_signal("preset_changed", key)
	_rebuild_list()


func _on_external_preset_changed(_key: String) -> void:
	if not _built:
		return
	_sync_filter_to_services()
	_rebuild_list()


# ---------------------------------------------------------------------------
# Recommendations
# ---------------------------------------------------------------------------

func _refresh_recommendations() -> void:
	Ui.clear_children(_recommended_row)
	var svc: Node = _services()
	var telemetry: Node = Ui.bridge(svc, "telemetry")
	if telemetry == null:
		_recommended_hint.text = "Telemetry bridge offline — recommendations unavailable."
		return
	var data: Dictionary = Ui.parse_dict(telemetry.call("recommend"))
	var recs_value: Variant = data.get("recommendations", [])
	if not (recs_value is Array) or (recs_value as Array).is_empty():
		_recommended_hint.text = "No recommendations yet. Finish a drill to build your baseline."
		return
	var session_count: int = int(data.get("session_count", 0))
	if session_count <= 0:
		_recommended_hint.text = "Onboarding picks — finish a drill to personalize these from your last 7 days."
	else:
		_recommended_hint.text = "Based on your last 7 days of telemetry (%d sessions)." % session_count
	var added: int = 0
	for entry in (recs_value as Array):
		if added >= 3:
			break
		if not (entry is Dictionary):
			continue
		var rec: Dictionary = entry
		var rec_id: String = str(rec.get("drill_id", ""))
		if rec_id.is_empty():
			continue
		var axis_label: String = str(rec.get("axis_label", rec.get("axis", "")))
		var b: Button = Ui.button("", false)
		b.text = "%s  ·  %s" % [str(rec.get("title", rec_id)), axis_label]
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.clip_text = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(0.0, 46.0)
		b.tooltip_text = str(rec.get("reason", ""))
		b.pressed.connect(_on_recommend_pressed.bind(rec_id))
		_recommended_row.add_child(b)
		added += 1
	if added == 0:
		_recommended_hint.text = "No recommendations yet. Finish a drill to build your baseline."


# ---------------------------------------------------------------------------
# Drill list
# ---------------------------------------------------------------------------

func _rebuild_list() -> void:
	if _grid == null:
		return
	Ui.clear_children(_flagship_slot)
	Ui.clear_children(_grid)

	var query: String = ""
	if _search != null:
		query = _search.text.strip_edges().to_lower()
	var filter_key: String = "all"
	if _preset_filter != null and _preset_filter.selected >= 0 and _preset_filter.selected < _filter_keys.size():
		filter_key = _filter_keys[_preset_filter.selected]

	var flagship: Dictionary = {}
	var has_flagship: bool = false
	var remaining: Array = []
	var visible_total: int = 0
	var game_filter: String = _game_filter if _is_game_filter(_game_filter) else "all"
	for entry in _all_drills:
		if not (entry is Dictionary):
			continue
		var d: Dictionary = entry
		if game_filter != "all" and not _has_game(d, game_filter):
			continue
		if filter_key != "all" and not _has_preset(d, filter_key):
			continue
		if not _matches_query(d, query):
			continue
		visible_total += 1
		var is_flagship: bool = bool(d.get("flagship", false)) or str(d.get("id", "")) == _flagship_id
		if is_flagship and not has_flagship:
			flagship = d
			has_flagship = true
		else:
			remaining.append(d)

	# Pinned hero row: flagship drill (when it matches the filters) + ML Sens Optimizer.
	var hero_row: HBoxContainer = Ui.hbox(Tokens.SPACE_3)
	hero_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if has_flagship:
		var flagship_card: PanelContainer = _build_flagship_card(flagship)
		flagship_card.size_flags_stretch_ratio = 1.75
		hero_row.add_child(flagship_card)
	var ml_card: PanelContainer = _build_ml_hero_card()
	ml_card.size_flags_stretch_ratio = 1.0
	hero_row.add_child(ml_card)
	_flagship_slot.add_child(hero_row)
	_flagship_slot.visible = true

	var active_preset: String = _active_preset()
	for entry in remaining:
		var rd: Dictionary = entry
		var card := DrillCard.new()
		card.setup(rd, active_preset)
		card.selected.connect(_on_card_selected)
		_grid.add_child(card)
	_grid.visible = remaining.size() > 0

	_list_header.visible = visible_total > 0
	_count_label.text = "%d of %d drills" % [visible_total, _all_drills.size()]
	_empty_label.visible = visible_total == 0
	if not query.is_empty():
		_empty_label.text = "No drills match \"%s\"." % _search.text.strip_edges()
	elif game_filter != "all":
		_empty_label.text = "No %s-focus drills for this preset. Try All FPS or another preset." % game_filter.to_upper()
	else:
		_empty_label.text = "No drills available for this preset."


func _has_preset(d: Dictionary, key: String) -> bool:
	var presets_value: Variant = d.get("presets", [])
	if presets_value is Array:
		return (presets_value as Array).has(key)
	return true


func _matches_query(d: Dictionary, query: String) -> bool:
	if query.is_empty():
		return true
	if str(d.get("title", "")).to_lower().contains(query):
		return true
	if str(d.get("summary", "")).to_lower().contains(query):
		return true
	var tags_value: Variant = d.get("tags", [])
	if tags_value is Array:
		for tag in (tags_value as Array):
			if str(tag).to_lower().contains(query):
				return true
	return false


func _build_flagship_card(d: Dictionary) -> PanelContainer:
	var card := PanelContainer.new()
	var sb: StyleBoxFlat = ThemeBuilder.panel_style(Tokens.SURFACE_2, Tokens.RADIUS_LG, Tokens.ACCENT)
	sb.set_border_width_all(2)
	sb.content_margin_left = 20.0
	sb.content_margin_right = 20.0
	sb.content_margin_top = 18.0
	sb.content_margin_bottom = 18.0
	card.add_theme_stylebox_override("panel", sb)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var root: VBoxContainer = Ui.vbox(Tokens.SPACE_3)
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_child(root)

	var number: int = int(d.get("number", 21))
	var drill_id: String = str(d.get("id", _flagship_id))
	var title_text: String = str(d.get("title", "Long-Range Tap & Reset"))
	var summary: String = str(d.get("summary", ""))
	var duration_s: float = float(d.get("duration_s", 60.0))
	var weapon: String = str(d.get("weapon", "")).replace("_", " ")

	# Chip row: FLAGSHIP · Drill 21, four sub-mode chips, meta on the right
	var chip_row: HBoxContainer = Ui.hbox(Tokens.SPACE_2)
	chip_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	chip_row.add_child(Ui.chip("FLAGSHIP · Drill %d" % number, true))
	var sub_modes_value: Variant = d.get("sub_modes", [])
	if sub_modes_value is Array:
		for sm in (sub_modes_value as Array):
			var sm_text: String = str(sm).replace("_", " ").to_upper()
			if not sm_text.is_empty():
				chip_row.add_child(Ui.chip(sm_text, false))
	chip_row.add_child(Ui.spacer())
	var meta_label: Label = Ui.label("%s s  ·  %s" % [Ui.fmt_num(duration_s, 0), weapon], Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	meta_label.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_XS))
	meta_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	chip_row.add_child(meta_label)
	root.add_child(chip_row)

	# Title + summary
	root.add_child(Ui.label(title_text, Tokens.TYPE_LG, Tokens.TEXT, true))
	var summary_label: Label = Ui.label(summary, Tokens.TYPE_SM, Tokens.TEXT_MUTED, false)
	summary_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	summary_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_child(summary_label)

	# Bottom row: axis/map chips + start button
	var bottom_row: HBoxContainer = Ui.hbox(Tokens.SPACE_2)
	bottom_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var axis_label: String = str(d.get("axis", "")).replace("_", " ").to_upper()
	if not axis_label.is_empty():
		bottom_row.add_child(Ui.chip("PRIMARY AXIS · %s" % axis_label, false))
	var map_label: String = str(d.get("map", "")).replace("_", " ").to_upper()
	if not map_label.is_empty():
		bottom_row.add_child(Ui.chip("MAP · %s" % map_label, false))
	bottom_row.add_child(Ui.spacer())
	var start_button: Button = Ui.button("Start flagship drill", true)
	start_button.tooltip_text = "Start %s with the active preset" % title_text
	start_button.pressed.connect(_on_flagship_pressed.bind(drill_id))
	bottom_row.add_child(start_button)
	root.add_child(bottom_row)

	return card


# ---------------------------------------------------------------------------
# Signal handlers
# ---------------------------------------------------------------------------

func _on_search_changed(_new_text: String) -> void:
	_rebuild_list()


func _on_card_selected(drill_id: String) -> void:
	drill_selected.emit(drill_id, _active_preset())


func _on_flagship_pressed(drill_id: String) -> void:
	drill_selected.emit(drill_id, _active_preset())


func _on_recommend_pressed(drill_id: String) -> void:
	drill_selected.emit(drill_id, _active_preset())


## Quick Warm-Up button: launches Drill 20 (Cold-Start Diagnostic Gauntlet) immediately.
func _on_gauntlet_pressed() -> void:
	drill_selected.emit(GAUNTLET_ID, _active_preset())
