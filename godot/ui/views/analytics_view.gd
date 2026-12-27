class_name OTLAnalyticsView
extends VBoxContainer
## Post-drill analytics: score, KPI tiles, 10-axis profile, recoil/reset timing,
## overshoot heatmap, interactive first-shot scatter plot, last-10 history,
## telemetry-driven recommendations and the live "Apply ML Sens Suggestion" card.
##
## Bridge usage (guarded): Services.telemetry.call("query_recent", 10),
## Services.telemetry.call("recommend") and TelemetryNode.sens_report (through
## OTLSensRequest). Result data arrives via [method show_result].
##
## Signals:
##   drill_selected(drill_id, preset) — launch a recommended drill
##   aim_change_requested(cfg)       — cfg = {game_id, sens, dpi}: persist as [aim]

signal drill_selected(drill_id: String, preset: String)
signal aim_change_requested(cfg: Dictionary)

const Tokens = preload("res://ui/theme/tokens.gd")
const ThemeBuilder = preload("res://ui/theme/theme_builder.gd")
const Ui = preload("res://ui/ui_utils.gd")
const StatBar = preload("res://ui/widgets/stat_bar.gd")
const Heatmap = preload("res://ui/widgets/heatmap.gd")
const SensRequest = preload("res://ui/sens_request.gd")

const AXIS_LABELS: Array[String] = [
	"Accuracy",
	"Reaction",
	"Tracking",
	"Flick Precision",
	"Switching",
	"Angle Clearing",
	"Counter-Strafe",
	"Recoil Reset",
	"Tap Cadence",
	"Movement",
]
const KPI_KEYS: Array[String] = ["accuracy", "headshot", "kills", "reaction", "combo", "time"]
const KPI_CAPTIONS: Array[String] = ["Accuracy", "Headshot %", "Kills", "Avg reaction", "Best combo", "Time"]
const SCATTER_HINT := "Hover a dot to inspect reaction time, flick angle, error and overshoot."

var _current_result: Dictionary = {}
var _current_preset: String = ""

var _title_label: Label = null
var _preset_label: Label = null
var _score_label: Label = null
var _kpi: Dictionary = {}
var _axis_bars: Array = []
var _recoil_bar: StatBar = null
var _recoil_caption: Label = null
var _heatmap: OTLHeatmap = null
var _history_hint: Label = null
var _history_list: VBoxContainer = null
var _history_empty: Label = null
var _rec_hint: Label = null
var _rec_row: HBoxContainer = null
var _refresh_btn: Button = null

# First-shot scatter (typed as Control: loaded dynamically, no global class cache dependency)
var _scatter: Control = null
var _scatter_hover: Label = null

# ML Sens Optimizer "apply" card
var _sens_meta: Label = null
var _sens_headline: Label = null
var _sens_reasoning: Label = null
var _sens_outputs_row: HBoxContainer = null
var _sens_note: String = ""
var _sens_note_label: Label = null


func _ready() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", Tokens.SPACE_4)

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

	_build_header(content)
	_build_kpis(content)
	_build_axis_profile(content)
	_build_recoil_and_heatmap(content)
	_build_scatter(content)
	_build_history(content)
	_build_recommendations(content)
	_build_sens_card(content)

	_show_placeholder()
	refresh_history()
	_refresh_recommendations()
	refresh_sens_card()


func _services() -> Node:
	return get_node_or_null("/root/Services")


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

## Populate every panel from a `get_result_json()` dictionary (see docs/bridge_layout.md).
func show_result(result: Dictionary) -> void:
	_current_result = result.duplicate(true)
	var preset: String = str(result.get("preset", ""))
	if not preset.is_empty():
		_current_preset = preset
	if _title_label == null:
		return
	_update_header()
	_update_kpis()
	_update_axes()
	_update_recoil_and_heatmap()
	_update_scatter()
	refresh_history()
	_refresh_recommendations()
	refresh_sens_card()


## Remember the active preset (used for header text and recommendation launches).
func set_preset(preset: String) -> void:
	_current_preset = preset
	if _preset_label == null:
		return
	if _current_result.is_empty():
		_preset_label.text = "Active preset: %s — finish a drill to see your breakdown." % _preset_display(preset)
	else:
		_update_header()


## Reload the last 10 sessions from telemetry.
func refresh_history() -> void:
	if _history_list == null:
		return
	Ui.clear_children(_history_list)
	var telemetry: Node = Ui.bridge(_services(), "telemetry")
	if telemetry == null:
		_history_empty.visible = true
		_history_empty.text = "Telemetry bridge offline — history unavailable."
		_history_hint.text = "Last 10 sessions"
		return
	var data: Dictionary = Ui.parse_dict(telemetry.call("query_recent", 10))
	var sessions_value: Variant = data.get("sessions", [])
	if not (sessions_value is Array) or (sessions_value as Array).is_empty():
		_history_empty.visible = true
		_history_empty.text = "No sessions yet. Finish a drill to populate history."
		_history_hint.text = "Last 10 sessions"
		return
	var count: int = 0
	for entry in (sessions_value as Array):
		if count >= 10:
			break
		if not (entry is Dictionary):
			continue
		_history_list.add_child(_make_history_row(entry as Dictionary))
		count += 1
	_history_empty.visible = count == 0
	_history_empty.text = "No sessions yet. Finish a drill to populate history."
	_history_hint.text = "Last %d sessions · times in UTC" % count


# ---------------------------------------------------------------------------
# Construction
# ---------------------------------------------------------------------------

func _build_header(parent: VBoxContainer) -> void:
	var header: HBoxContainer = Ui.hbox(Tokens.SPACE_4)
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var title_col: VBoxContainer = Ui.vbox(4)
	title_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_label = Ui.label("No session loaded", Tokens.TYPE_XL, Tokens.TEXT, true)
	_title_label.clip_text = true
	_title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_col.add_child(_title_label)
	_preset_label = Ui.label("", Tokens.TYPE_SM, Tokens.TEXT_MUTED, false)
	_preset_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_preset_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_col.add_child(_preset_label)
	header.add_child(title_col)

	var score_col: VBoxContainer = Ui.vbox(0)
	score_col.size_flags_horizontal = Control.SIZE_SHRINK_END
	var score_caption: Label = Ui.label("SCORE", Tokens.TYPE_XS, Tokens.TEXT_MUTED, true)
	score_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	score_col.add_child(score_caption)
	_score_label = Ui.label("—", Tokens.TYPE_XL, Tokens.ACCENT, true)
	_score_label.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_XL))
	_score_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_score_label.custom_minimum_size = Vector2(120.0, 0.0)
	score_col.add_child(_score_label)
	header.add_child(score_col)

	_refresh_btn = Ui.ghost_button("Refresh")
	_refresh_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_refresh_btn.tooltip_text = "Reload history and recommendations from telemetry"
	_refresh_btn.pressed.connect(_on_refresh_pressed)
	header.add_child(_refresh_btn)
	parent.add_child(header)


func _build_kpis(parent: VBoxContainer) -> void:
	var row: HBoxContainer = Ui.hbox(Tokens.SPACE_3)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i in range(KPI_KEYS.size()):
		var tile: Dictionary = Ui.stat_tile(KPI_CAPTIONS[i])
		var tile_root: PanelContainer = tile["root"] as PanelContainer
		row.add_child(tile_root)
		_kpi[KPI_KEYS[i]] = tile["value"]
	parent.add_child(row)


func _build_axis_profile(parent: VBoxContainer) -> void:
	var card: PanelContainer = Ui.card()
	var v: VBoxContainer = Ui.vbox(Tokens.SPACE_3)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_child(v)

	var head: HBoxContainer = Ui.hbox(Tokens.SPACE_3)
	head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(Ui.label("Axis profile", Tokens.TYPE_LG, Tokens.TEXT, true))
	var note: Label = Ui.label("Each axis is scored 0–100 for this session.", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	note.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(note)
	v.add_child(head)

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", Tokens.SPACE_5)
	grid.add_theme_constant_override("v_separation", Tokens.SPACE_2)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(grid)

	_axis_bars.clear()
	for i in range(AXIS_LABELS.size()):
		var bar := StatBar.new()
		bar.custom_minimum_size = Vector2(240.0, 40.0)
		bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bar.setup(AXIS_LABELS[i], 0.0, Tokens.ACCENT)
		bar.set_disabled("No data")
		grid.add_child(bar)
		_axis_bars.append(bar)
	parent.add_child(card)


func _build_recoil_and_heatmap(parent: VBoxContainer) -> void:
	var row: HBoxContainer = Ui.hbox(Tokens.SPACE_4)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	# Recoil / reset timing
	var recoil_card: PanelContainer = Ui.card()
	recoil_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var recoil_v: VBoxContainer = Ui.vbox(Tokens.SPACE_3)
	recoil_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	recoil_card.add_child(recoil_v)
	recoil_v.add_child(Ui.label("Recoil / reset timing", Tokens.TYPE_MD, Tokens.TEXT, true))
	_recoil_bar = StatBar.new()
	_recoil_bar.custom_minimum_size = Vector2(0.0, 44.0)
	_recoil_bar.setup("Reset discipline", 0.0, Tokens.ACCENT_2)
	_recoil_bar.set_disabled("No data")
	recoil_v.add_child(_recoil_bar)
	_recoil_caption = Ui.label("Reset discipline appears after a session with recoil / reset timing data.", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	_recoil_caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_recoil_caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	recoil_v.add_child(_recoil_caption)
	row.add_child(recoil_card)

	# Overshoot heatmap
	var heat_card: PanelContainer = Ui.card()
	heat_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var heat_v: VBoxContainer = Ui.vbox(Tokens.SPACE_2)
	heat_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heat_card.add_child(heat_v)
	heat_v.add_child(Ui.label("Overshoot heatmap", Tokens.TYPE_MD, Tokens.TEXT, true))
	var heat_note: Label = Ui.label("First-shot error bias across the target: left is undershoot (−3°), right is overshoot (+3°).", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	heat_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heat_v.add_child(heat_note)
	_heatmap = Heatmap.new()
	_heatmap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_heatmap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	heat_v.add_child(_heatmap)
	row.add_child(heat_card)

	parent.add_child(row)


func _build_scatter(parent: VBoxContainer) -> void:
	var card: PanelContainer = Ui.card()
	var v: VBoxContainer = Ui.vbox(Tokens.SPACE_2)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_child(v)

	var head: HBoxContainer = Ui.hbox(Tokens.SPACE_3)
	head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(Ui.label("First-shot scatter", Tokens.TYPE_LG, Tokens.TEXT, true))
	var note: Label = Ui.label("Flick angle (x) vs. signed overshoot (y) for every shot in this session — hover a dot.", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	note.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(note)
	v.add_child(head)

	# Loaded dynamically and typed as Control so the view never depends on the editor's
	# global class cache being regenerated after a fresh checkout.
	var script: Script = load("res://ui/widgets/scatter_plot.gd") as Script
	var plot: Control = Control.new()
	if script != null:
		plot.set_script(script)
	plot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	plot.custom_minimum_size = Vector2(320.0, 216.0)
	plot.connect("hover_changed", Callable(self, "_on_scatter_hover_changed"))
	v.add_child(plot)
	_scatter = plot

	_scatter_hover = Ui.label(SCATTER_HINT, Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	_scatter_hover.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_XS))
	_scatter_hover.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_scatter_hover.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(_scatter_hover)
	parent.add_child(card)


func _build_history(parent: VBoxContainer) -> void:
	var card: PanelContainer = Ui.card()
	var v: VBoxContainer = Ui.vbox(Tokens.SPACE_2)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_child(v)

	var head: HBoxContainer = Ui.hbox(Tokens.SPACE_3)
	head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(Ui.label("History", Tokens.TYPE_LG, Tokens.TEXT, true))
	_history_hint = Ui.label("Last 10 sessions", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	_history_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_history_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_history_hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(_history_hint)
	v.add_child(head)

	v.add_child(_make_history_columns("When", "Drill", "Preset", "Score", "Accuracy", true))

	_history_list = Ui.vbox(6)
	_history_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(_history_list)

	_history_empty = Ui.label("No sessions yet. Finish a drill to populate history.", Tokens.TYPE_SM, Tokens.TEXT_MUTED, false)
	_history_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_history_empty.visible = false
	v.add_child(_history_empty)
	parent.add_child(card)


func _make_history_columns(when_text: String, drill_text: String, preset_text: String, score_text: String, acc_text: String, is_header: bool) -> HBoxContainer:
	var row: HBoxContainer = Ui.hbox(Tokens.SPACE_3)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var size: int = Tokens.TYPE_XS if is_header else Tokens.TYPE_SM
	var base_color: Color = Tokens.TEXT_MUTED if is_header else Tokens.TEXT

	var when_label: Label = Ui.label(when_text, size, Tokens.TEXT_MUTED, is_header)
	if not is_header:
		when_label.add_theme_color_override("font_color", Tokens.TEXT_MUTED)
		when_label.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_XS))
	when_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	when_label.size_flags_stretch_ratio = 1.25
	when_label.clip_text = true
	row.add_child(when_label)

	var drill_label: Label = Ui.label(drill_text, size, base_color, not is_header)
	drill_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	drill_label.size_flags_stretch_ratio = 2.6
	drill_label.clip_text = true
	drill_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	drill_label.tooltip_text = drill_text if not is_header else ""
	row.add_child(drill_label)

	var preset_label_col: Label = Ui.label(preset_text, size, Tokens.TEXT_MUTED, is_header)
	preset_label_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preset_label_col.size_flags_stretch_ratio = 1.0
	preset_label_col.clip_text = true
	row.add_child(preset_label_col)

	var score_label_col: Label = Ui.label(score_text, size, Tokens.ACCENT if not is_header else Tokens.TEXT_MUTED, true)
	score_label_col.add_theme_font_override("font", Tokens.mono(size))
	score_label_col.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	score_label_col.custom_minimum_size = Vector2(76.0, 0.0)
	row.add_child(score_label_col)

	var acc_label_col: Label = Ui.label(acc_text, size, base_color if not is_header else Tokens.TEXT_MUTED, is_header)
	acc_label_col.add_theme_font_override("font", Tokens.mono(size))
	acc_label_col.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	acc_label_col.custom_minimum_size = Vector2(84.0, 0.0)
	row.add_child(acc_label_col)
	return row


func _make_history_row(session: Dictionary) -> PanelContainer:
	var panel := PanelContainer.new()
	var sb: StyleBoxFlat = ThemeBuilder.panel_style(Tokens.SURFACE_2, Tokens.RADIUS_MD, Tokens.BORDER)
	sb.content_margin_left = 12.0
	sb.content_margin_right = 12.0
	sb.content_margin_top = 8.0
	sb.content_margin_bottom = 8.0
	panel.add_theme_stylebox_override("panel", sb)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var when_text: String = _fmt_when(float(session.get("started_at_unix_ms", 0.0)))
	var title: String = str(session.get("title", session.get("drill_id", "Drill")))
	var number: int = int(session.get("drill_number", session.get("number", 0)))
	var drill_text: String = "%02d · %s" % [number, title] if number > 0 else title
	var preset_text: String = _preset_display(str(session.get("preset", "")))
	var score_text: String = Ui.fmt_num(float(session.get("score", 0.0)), 0)
	var acc_text: String = Ui.fmt_pct(_session_accuracy_pct(session), 1)
	panel.add_child(_make_history_columns(when_text, drill_text, preset_text, score_text, acc_text, false))
	return panel


func _build_recommendations(parent: VBoxContainer) -> void:
	var card: PanelContainer = Ui.card()
	var v: VBoxContainer = Ui.vbox(Tokens.SPACE_2)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_child(v)
	v.add_child(Ui.label("Recommended next", Tokens.TYPE_LG, Tokens.TEXT, true))
	_rec_hint = Ui.label("", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	_rec_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_rec_hint)
	_rec_row = Ui.hbox(Tokens.SPACE_3)
	_rec_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(_rec_row)
	parent.add_child(card)


func _build_sens_card(parent: VBoxContainer) -> void:
	var card: PanelContainer = Ui.card()
	var sb: StyleBoxFlat = ThemeBuilder.card_style(Tokens.SURFACE_2, Tokens.RADIUS_LG, Tokens.with_alpha(Tokens.ACCENT_2, 0.45))
	card.add_theme_stylebox_override("panel", sb)
	var v: VBoxContainer = Ui.vbox(Tokens.SPACE_2)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_child(v)

	var head: HBoxContainer = Ui.hbox(Tokens.SPACE_2)
	head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(Ui.chip("ML SENS OPTIMIZER", false))
	_sens_meta = Ui.label("", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	_sens_meta.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_XS))
	_sens_meta.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sens_meta.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_sens_meta.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(_sens_meta)
	v.add_child(head)

	_sens_headline = Ui.label("", Tokens.TYPE_MD, Tokens.TEXT, true)
	_sens_headline.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sens_headline.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(_sens_headline)

	_sens_reasoning = Ui.label("", Tokens.TYPE_SM, Tokens.TEXT_MUTED, false)
	_sens_reasoning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sens_reasoning.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(_sens_reasoning)

	_sens_outputs_row = Ui.hbox(Tokens.SPACE_3)
	_sens_outputs_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(_sens_outputs_row)

	_sens_note_label = Ui.label("", Tokens.TYPE_XS, Tokens.GOOD, true)
	_sens_note_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sens_note_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sens_note_label.visible = false
	v.add_child(_sens_note_label)
	parent.add_child(card)


# ---------------------------------------------------------------------------
# Result rendering
# ---------------------------------------------------------------------------

func _show_placeholder() -> void:
	_title_label.text = "No session loaded"
	_preset_label.text = "Active preset: %s — finish a drill or pick one from the Play hub to see your breakdown." % _preset_display(_active_preset())
	_score_label.text = "—"
	for key in KPI_KEYS:
		_set_kpi(key, "—")
	for i in range(_axis_bars.size()):
		var bar: StatBar = _axis_bars[i] as StatBar
		bar.setup(AXIS_LABELS[i], 0.0, Tokens.ACCENT)
		bar.set_disabled("No data")
	_recoil_bar.setup("Reset discipline", 0.0, Tokens.ACCENT_2)
	_recoil_bar.set_disabled("No data")
	_recoil_caption.text = "Reset discipline appears after a session with recoil / reset timing data."
	_heatmap.clear()
	if _scatter != null:
		_scatter.call("clear")
	_scatter_hover.text = SCATTER_HINT


func _update_header() -> void:
	var title: String = str(_current_result.get("title", "Drill result"))
	var number: int = int(_current_result.get("number", 0))
	var preset_key: String = str(_current_result.get("preset", _active_preset()))
	var preset_text: String = _preset_display(preset_key)
	_title_label.text = title
	if number > 0:
		_preset_label.text = "Drill #%02d  ·  Preset: %s" % [number, preset_text]
	else:
		_preset_label.text = "Preset: %s" % preset_text
	_score_label.text = Ui.fmt_num(float(_current_result.get("score", 0.0)), 0)


func _update_kpis() -> void:
	var shots_fired: float = maxf(0.0, float(_current_result.get("shots_fired", 0.0)))
	var shots_hit: float = maxf(0.0, float(_current_result.get("shots_hit", 0.0)))
	var heads: float = maxf(0.0, float(_current_result.get("heads_hit", 0.0)))
	var accuracy_pct: float = 0.0
	if shots_fired > 0.0:
		accuracy_pct = clampf(shots_hit / shots_fired * 100.0, 0.0, 100.0)
	var headshot_pct: float = 0.0
	if shots_hit > 0.0:
		headshot_pct = clampf(heads / shots_hit * 100.0, 0.0, 100.0)
	var kills: int = int(_current_result.get("kills", 0))
	var reaction_ms: float = float(_current_result.get("avg_reaction_ms", 0.0))
	var best_combo: int = int(_current_result.get("best_combo", 0))
	var time_ms: float = float(_current_result.get("elapsed_ms", 0.0))
	if time_ms <= 0.0:
		time_ms = float(_current_result.get("duration_ms", 0.0))

	_set_kpi("accuracy", Ui.fmt_pct(accuracy_pct, 1))
	_set_kpi("headshot", Ui.fmt_pct(headshot_pct, 1))
	_set_kpi("kills", Ui.fmt_num(float(kills), 0))
	_set_kpi("reaction", ("%s ms" % Ui.fmt_num(reaction_ms, 0)) if reaction_ms > 0.0 else "—")
	_set_kpi("combo", "×%d" % maxi(0, best_combo))
	_set_kpi("time", Ui.fmt_clock(time_ms, false))


func _set_kpi(key: String, text: String) -> void:
	if not _kpi.has(key):
		return
	var l: Label = _kpi[key] as Label
	if l != null:
		l.text = text


func _axis_color(score_0_100: float) -> Color:
	if score_0_100 >= 75.0:
		return Tokens.GOOD
	if score_0_100 >= 45.0:
		return Tokens.ACCENT
	return Tokens.BAD


func _update_axes() -> void:
	var axes_value: Variant = _current_result.get("axis_scores", null)
	for i in range(_axis_bars.size()):
		var bar: StatBar = _axis_bars[i] as StatBar
		var has_value: bool = axes_value is Array and i < (axes_value as Array).size()
		if not has_value:
			bar.setup(AXIS_LABELS[i], 0.0, Tokens.ACCENT)
			bar.set_disabled("No data")
			continue
		var raw: Variant = (axes_value as Array)[i]
		if typeof(raw) != TYPE_FLOAT and typeof(raw) != TYPE_INT:
			bar.setup(AXIS_LABELS[i], 0.0, Tokens.ACCENT)
			bar.set_disabled("No data")
			continue
		var score: float = clampf(float(raw), 0.0, 100.0)
		bar.set_marker(-1.0)
		bar.set_value_text("")
		bar.setup(AXIS_LABELS[i], score / 100.0, _axis_color(score))


func _update_recoil_and_heatmap() -> void:
	var discipline_pct: float = clampf(float(_current_result.get("reset_discipline_pct", 0.0)), 0.0, 100.0)
	_recoil_bar.setup("Reset discipline", clampf(discipline_pct / 100.0, 0.0, 1.0), Tokens.ACCENT_2)
	_recoil_bar.set_value_text(Ui.fmt_pct(discipline_pct, 1))
	_recoil_bar.set_marker(clampf(discipline_pct / 100.0, 0.0, 1.0), Tokens.ACCENT)
	_recoil_bar.queue_redraw()

	var caption: String = "Reset discipline %s (marker at your score)" % Ui.fmt_pct(discipline_pct, 1)
	var rpm: float = float(_current_result.get("tap_cadence_rpm", 0.0))
	if rpm > 0.0:
		caption += "  ·  Tap cadence %s taps/min" % Ui.fmt_num(rpm, 0)
	var counter_pct: float = float(_current_result.get("counter_strafe_pct", 0.0))
	if counter_pct > 0.0:
		caption += "  ·  Counter-strafe %s" % Ui.fmt_pct(counter_pct, 1)
	_recoil_caption.text = caption

	_heatmap.set_bias(float(_current_result.get("overshoot_bias_deg", 0.0)))
	# Per-shot spread: `shots` is the parsed `DrillRunnerNode.shots_json()` array that main.gd
	# attaches to the result (each entry carries the signed `overshoot_deg`).
	_heatmap.set_shot_overshoots(_shot_overshoots(_current_result))


func _shot_overshoots(result: Dictionary) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var shots_value: Variant = result.get("shots", null)
	if not (shots_value is Array):
		return out
	for entry in (shots_value as Array):
		if not (entry is Dictionary):
			continue
		var shot: Dictionary = entry
		if not shot.has("overshoot_deg"):
			continue
		var v: Variant = shot["overshoot_deg"]
		if typeof(v) == TYPE_FLOAT or typeof(v) == TYPE_INT:
			out.append(float(v))
	return out


# ---------------------------------------------------------------------------
# Recommendations
# ---------------------------------------------------------------------------

func _refresh_recommendations() -> void:
	if _rec_row == null:
		return
	Ui.clear_children(_rec_row)
	var telemetry: Node = Ui.bridge(_services(), "telemetry")
	if telemetry == null:
		_rec_hint.text = "Telemetry bridge offline — recommendations unavailable."
		return
	var data: Dictionary = Ui.parse_dict(telemetry.call("recommend"))
	var recs_value: Variant = data.get("recommendations", [])
	if not (recs_value is Array) or (recs_value as Array).is_empty():
		_rec_hint.text = "No recommendations yet. Finish a drill to build your baseline."
		return
	var session_count: int = int(data.get("session_count", 0))
	if session_count <= 0:
		_rec_hint.text = "Onboarding picks — finish a drill to personalize these from your last 7 days."
	else:
		_rec_hint.text = "Weakest axes from your last 7 days (%d sessions)." % session_count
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
		b.custom_minimum_size = Vector2(0.0, 52.0)
		b.tooltip_text = str(rec.get("reason", ""))
		b.pressed.connect(_on_recommend_pressed.bind(rec_id))
		_rec_row.add_child(b)
		added += 1
	if added == 0:
		_rec_hint.text = "No recommendations yet. Finish a drill to build your baseline."


# ---------------------------------------------------------------------------
# First-shot scatter
# ---------------------------------------------------------------------------

func _update_scatter() -> void:
	if _scatter == null:
		return
	var shots: Array = []
	var sv: Variant = _current_result.get("shots", null)
	if sv is Array:
		shots = sv as Array
	_scatter.call("set_shots", shots)
	if shots.is_empty():
		_scatter_hover.text = "Per-shot data appears after your next drill."
	else:
		_scatter_hover.text = SCATTER_HINT


func _on_scatter_hover_changed(info: Dictionary) -> void:
	if _scatter_hover == null:
		return
	if info.is_empty():
		_scatter_hover.text = SCATTER_HINT
		return
	var outcome: String = "MISS"
	if bool(info.get("headshot", false)):
		outcome = "HEADSHOT"
	elif bool(info.get("hit", false)):
		outcome = "HIT"
	var over: float = float(info.get("overshoot_deg", 0.0))
	var over_sign: String = "+" if over >= 0.0 else "−"
	_scatter_hover.text = "Shot #%d  ·  %s  ·  flick %s°  ·  error %s°  ·  overshoot %s%s°  ·  %d ms" % [
		int(info.get("index", 0)) + 1,
		outcome,
		String.num(float(info.get("flick_deg", 0.0)), 1),
		String.num(float(info.get("error_deg", 0.0)), 2),
		over_sign,
		String.num(absf(over), 2),
		int(round(float(info.get("reaction_ms", 0.0)))),
	]


# ---------------------------------------------------------------------------
# ML Sens Optimizer apply card
# ---------------------------------------------------------------------------

## Re-fetch the optimizer report and redraw the suggestion card. Safe to call any time.
func refresh_sens_card() -> void:
	if _sens_outputs_row == null:
		return
	Ui.clear_children(_sens_outputs_row)
	_sens_note_label.text = _sens_note
	_sens_note_label.visible = not _sens_note.is_empty()
	var svc: Node = _services()
	var telemetry: Node = Ui.bridge(svc, "telemetry")
	var input_cal: Node = Ui.bridge(svc, "input_cal")
	if telemetry == null:
		_sens_meta.text = ""
		_sens_headline.text = "Optimizer offline"
		_sens_headline.add_theme_color_override("font_color", Tokens.TEXT_MUTED)
		_sens_reasoning.text = "The telemetry bridge is not loaded. Rebuild gdext_bridge (tools/setup) to unlock sensitivity suggestions."
		return
	var report: Dictionary = SensRequest.fetch(telemetry, input_cal)
	if report.is_empty():
		_sens_meta.text = ""
		_sens_headline.text = "Optimizer unavailable"
		_sens_headline.add_theme_color_override("font_color", Tokens.WARN)
		_sens_reasoning.text = "sens_report did not return a usable report. Press Refresh to retry."
		return

	var status: String = str(report.get("status", ""))
	var headline: String = str(report.get("headline", ""))
	var reasoning: String = str(report.get("reasoning", ""))
	var confidence: int = int(report.get("confidence", 0))
	var sessions_used: int = int(report.get("sessions_used", 0))
	var shots_used: int = int(report.get("shots_used", 0))
	var model: String = str(report.get("model", ""))
	_sens_meta.text = "%s  ·  confidence %d%%  ·  %d sessions  ·  %d shots" % [model, confidence, sessions_used, shots_used] if not model.is_empty() else ""

	if status != "ready":
		_sens_headline.add_theme_color_override("font_color", Tokens.ACCENT_2 if status == "collecting" else Tokens.WARN)
		var needed: int = int(report.get("drills_needed", 0))
		if status == "collecting":
			_sens_headline.text = "Collecting data — %d more drill%s needed for a sensitivity suggestion" % [maxi(needed, 0), "" if needed == 1 else "s"]
		else:
			_sens_headline.text = headline if not headline.is_empty() else "Sensitivity report unavailable"
		_sens_reasoning.text = reasoning if not reasoning.is_empty() else "Every drill you log feeds the ridge model — recommendations appear after 3 sessions and 12 shots."
		return

	_sens_headline.add_theme_color_override("font_color", Tokens.TEXT)
	_sens_headline.text = headline if not headline.is_empty() else "Sensitivity suggestion ready"
	_sens_reasoning.text = reasoning
	var outputs_v: Variant = report.get("outputs", [])
	if not (outputs_v is Array):
		return
	var profile: Dictionary = SensRequest.aim_profile()
	var dpi: float = float(profile.get("dpi", 800.0))
	if dpi <= 0.0:
		dpi = 800.0
	for entry in (outputs_v as Array):
		if entry is Dictionary:
			_sens_outputs_row.add_child(_make_sens_output_row(entry as Dictionary, dpi))


func _make_sens_output_row(out: Dictionary, dpi: float) -> PanelContainer:
	var game_id: String = str(out.get("id", ""))
	var display: String = SensRequest.display_name(game_id, str(out.get("label", "")))
	var sens: float = float(out.get("sens", 0.0))
	var sens_current: float = float(out.get("sens_current", 0.0))
	var cm360: float = float(out.get("cm360", 0.0))
	var command: String = str(out.get("command", ""))
	var changed: bool = bool(out.get("changed", false))

	var panel := PanelContainer.new()
	var sb: StyleBoxFlat = ThemeBuilder.panel_style(Tokens.SURFACE_1, Tokens.RADIUS_MD, Tokens.BORDER)
	sb.content_margin_left = 12.0
	sb.content_margin_right = 12.0
	sb.content_margin_top = 10.0
	sb.content_margin_bottom = 10.0
	panel.add_theme_stylebox_override("panel", sb)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var v: VBoxContainer = Ui.vbox(Tokens.SPACE_1)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_child(v)

	var top: HBoxContainer = Ui.hbox(Tokens.SPACE_2)
	top.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(Ui.label(display, Tokens.TYPE_SM, Tokens.TEXT, true))
	top.add_child(Ui.spacer())
	var sens_label: Label = Ui.label("%.3f" % sens, Tokens.TYPE_MD, Tokens.ACCENT if changed else Tokens.TEXT, true)
	sens_label.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_MD))
	top.add_child(sens_label)
	v.add_child(top)

	var sub: Label = Ui.label("was %.3f  ·  %.1f cm/360" % [sens_current, cm360], Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	sub.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_XS))
	v.add_child(sub)

	var cmd: Label = Ui.label(command, Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	cmd.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_XS))
	cmd.clip_text = true
	cmd.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	cmd.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cmd.tooltip_text = command
	cmd.mouse_filter = Control.MOUSE_FILTER_PASS
	v.add_child(cmd)

	var actions: HBoxContainer = Ui.hbox(Tokens.SPACE_2)
	actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var copy_btn: Button = Ui.ghost_button("Copy")
	copy_btn.tooltip_text = "Copy the %s console command to the clipboard" % display
	copy_btn.pressed.connect(_on_sens_copy_pressed.bind(command, copy_btn))
	actions.add_child(copy_btn)
	var apply_btn: Button = Ui.button("Apply", true)
	apply_btn.disabled = not changed
	apply_btn.tooltip_text = ("Set %s sens %.3f as your active aim profile" % [display, sens]) if changed else "Already your active aim profile"
	apply_btn.pressed.connect(_on_sens_apply_pressed.bind(game_id, sens, display, cm360, dpi))
	actions.add_child(apply_btn)
	v.add_child(actions)
	return panel


func _on_sens_copy_pressed(command: String, btn: Button) -> void:
	if command.is_empty():
		return
	DisplayServer.clipboard_set(command)
	if btn != null and is_instance_valid(btn):
		btn.text = "Copied"
		var tree: SceneTree = get_tree()
		if tree != null:
			var timer: SceneTreeTimer = tree.create_timer(1.5)
			timer.timeout.connect(_restore_sens_copy_btn.bind(btn))


func _restore_sens_copy_btn(btn: Button) -> void:
	if btn != null and is_instance_valid(btn):
		btn.text = "Copy"


func _on_sens_apply_pressed(game_id: String, sens: float, display: String, cm360: float, dpi: float) -> void:
	if game_id.is_empty() or sens <= 0.0:
		return
	_sens_note = "Applied %s sens %.3f (%.1f cm/360 at %.0f DPI) as your active aim profile. Every drill now uses it." % [display, sens, cm360, dpi]
	_sens_note_label.text = _sens_note
	_sens_note_label.visible = true
	aim_change_requested.emit({"game_id": game_id, "sens": sens, "dpi": dpi})


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _active_preset() -> String:
	if not _current_preset.is_empty():
		return _current_preset
	var result_preset: String = str(_current_result.get("preset", ""))
	if not result_preset.is_empty():
		return result_preset
	var svc: Node = _services()
	if svc != null:
		var raw: Variant = svc.get("preset")
		if typeof(raw) == TYPE_STRING and not (raw as String).is_empty():
			return raw as String
	return "tac_fps"


func _preset_display(key: String) -> String:
	match key:
		"tac_fps":
			return "Tactical FPS"
		"hero_arena":
			return "Hero Arena"
		"battle_royale":
			return "Battle Royale"
		"extraction":
			return "Extraction"
		"":
			return "—"
	return key


func _fmt_when(unix_ms: float) -> String:
	if unix_ms <= 0.0:
		return "—"
	var seconds: int = int(unix_ms / 1000.0)
	var dt: Dictionary = Time.get_datetime_dict_from_unix_time(seconds)
	return "%04d-%02d-%02d %02d:%02d" % [
		int(dt.get("year", 1970)), int(dt.get("month", 1)), int(dt.get("day", 1)),
		int(dt.get("hour", 0)), int(dt.get("minute", 0)),
	]


## Telemetry stores `accuracy` either as 0..1 or 0..100 depending on the producer;
## normalise to a percentage and fall back to shots_hit / shots_fired.
func _session_accuracy_pct(session: Dictionary) -> float:
	if session.has("accuracy"):
		var v: float = float(session.get("accuracy", 0.0))
		if v > 0.0 and v <= 1.0:
			v *= 100.0
		return clampf(v, 0.0, 100.0)
	var fired: float = float(session.get("shots_fired", 0.0))
	var hit: float = float(session.get("shots_hit", 0.0))
	if fired > 0.0:
		return clampf(hit / fired * 100.0, 0.0, 100.0)
	return 0.0


func _on_refresh_pressed() -> void:
	_sens_note = ""
	refresh_history()
	_refresh_recommendations()
	refresh_sens_card()


func _on_recommend_pressed(drill_id: String) -> void:
	drill_selected.emit(drill_id, _active_preset())
