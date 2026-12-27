class_name OTLSensOptimizerView
extends VBoxContainer
## ML Sensitivity Optimizer — explainable sensitivity tuning from trainer telemetry only.
##
## Shows the ridge/EWMA model report from [code]TelemetryNode.sens_report[/code]:
## headline + confidence, per-game output cards (VALORANT / CS2) with a 1-click clipboard
## config and "Apply as aim profile", the model score curve, overshoot-bias histogram,
## sensitivity history, the model's reasons, and a blind A/B protocol that runs
## Drill 01 twice per pair through this app's own aim model.
##
## SAFETY: nothing here reads, hooks, injects into or overlays VALORANT / CS2 or any
## other game. Sessions come from OTL's own telemetry.db; output is clipboard / config text.
##
## Signals:
##   ab_round_requested(meta)  -> shell/main: start Drill 01 with meta.deg_per_count
##   aim_change_requested(cfg) -> shell: persist cfg = {game_id, sens, dpi} as [aim]

signal ab_round_requested(meta: Dictionary)
signal aim_change_requested(cfg: Dictionary)
## Transient notification request forwarded to the shell's toast host (text, kind).
signal toast_requested(text: String, kind: String)

const Tokens = preload("res://ui/theme/tokens.gd")
const ThemeBuilder = preload("res://ui/theme/theme_builder.gd")
const Ui = preload("res://ui/ui_utils.gd")
const SensRequest = preload("res://ui/sens_request.gd")
const StatBar = preload("res://ui/widgets/stat_bar.gd")
const VectorIcon = preload("res://ui/widgets/vector_icon.gd")

const SETTINGS_PATH := "user://settings.cfg"
const AB_SECTION := "sens_ab"
const AB_DRILL_ID := "01_static_grid_acquisition"
const AB_PRESET := "tac_fps"
const HISTORY_ROWS := 8

var _report: Dictionary = {}
var _ab_reveal_text: String = ""
var _apply_note: String = ""

var _status_headline: Label = null
var _status_reasoning: Label = null
var _status_model: Label = null
var _confidence_bar: StatBar = null
var _outputs_row: HBoxContainer = null
var _apply_status_label: Label = null
var _curve_plot: Control = null
var _hist_plot: Control = null
var _history_plot: Control = null
var _history_list: VBoxContainer = null
var _history_empty: Label = null
var _history_hint: Label = null
var _reasons_list: VBoxContainer = null
var _reasons_empty: Label = null
var _ab_run_btn: Button = null
var _ab_scores_label: Label = null
var _ab_status_label: Label = null
var _ab_reveal_label: Label = null
var _refresh_btn: Button = null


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
	_build_status(content)
	_build_outputs(content)
	_build_charts(content)
	_build_history(content)
	_build_reasons(content)
	_build_ab(content)

	_render()


func _services() -> Node:
	return get_node_or_null("/root/Services")


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

## Re-fetch the optimizer report and redraw every section.
func refresh() -> void:
	var svc: Node = _services()
	var telemetry: Node = Ui.bridge(svc, "telemetry")
	var input_cal: Node = Ui.bridge(svc, "input_cal")
	if telemetry == null:
		_report = {}
		_ab_reveal_text = ""
		_render()
		return
	var ab: Dictionary = _load_ab()
	var candidate: float = float(ab.get("candidate_cm360", 0.0))
	var pending_n: int = _array_len(ab.get("pending", []))
	var report: Dictionary = SensRequest.fetch(telemetry, input_cal, _ab_request(ab) if candidate > 0.0 else null)
	if report.is_empty():
		_render()
		return
	_report = report
	# Re-seed the A/B candidate at pair boundaries whenever the recommendation moves.
	if str(report.get("status", "")) == "ready" and pending_n == 0:
		var rec: Dictionary = _as_dict(report.get("recommended", {}))
		var rec_cm: float = float(rec.get("cm360", 0.0))
		if rec_cm > 0.0:
			var moved: bool = candidate <= 0.0 or absf(rec_cm - candidate) > maxf(0.05, candidate * 0.01)
			if moved:
				var fresh: Dictionary = _fresh_ab(rec_cm, float(rec.get("sens", 0.0)))
				_save_ab(fresh)
				_ab_reveal_text = ""
				_apply_note = ""
				var redo: Dictionary = SensRequest.fetch(telemetry, input_cal, _ab_request(fresh))
				if not redo.is_empty() and str(redo.get("status", "")) != "invalid":
					_report = redo
	_render()


## Called by the shell when a blind A/B round finishes (result carries "ab_round").
func on_ab_round_finished(result: Dictionary) -> void:
	var ar_v: Variant = result.get("ab_round", {})
	if not (ar_v is Dictionary):
		refresh()
		return
	var ar: Dictionary = ar_v as Dictionary
	if ar.is_empty():
		refresh()
		return
	var ab: Dictionary = _load_ab()
	var pending: Array = []
	var pv: Variant = ab.get("pending", [])
	if pv is Array:
		pending = (pv as Array).duplicate()
	pending.append({
		"is_candidate": bool(ar.get("is_candidate", false)),
		"score": int(round(float(result.get("score", 0.0)))),
	})
	if pending.size() >= 2:
		var p0: Dictionary = _as_dict(pending[0])
		var p1: Dictionary = _as_dict(pending[1])
		var s0: int = int(p0.get("score", 0))
		var s1: int = int(p1.get("score", 0))
		var second_is_candidate: bool = bool(p1.get("is_candidate", false))
		var cand_score: int = s1 if second_is_candidate else s0
		var cur_score: int = s0 if second_is_candidate else s1
		var wc: int = int(ab.get("wins_candidate", 0))
		var wk: int = int(ab.get("wins_current", 0))
		var ties: int = int(ab.get("ties", 0))
		var verdict: String = "a tie"
		if cand_score > cur_score:
			wc += 1
			verdict = "the candidate sensitivity wins"
		elif cur_score > cand_score:
			wk += 1
			verdict = "your current sensitivity wins"
		else:
			ties += 1
		ab["wins_candidate"] = wc
		ab["wins_current"] = wk
		ab["ties"] = ties
		ab["round"] = int(ab.get("round", 0)) + 1
		ab["pending"] = []
		ab["order"] = []
		_ab_reveal_text = "Pair %d reveal  ·  candidate scored %d, current scored %d → %s." % [int(ab["round"]), cand_score, cur_score, verdict]
	else:
		ab["pending"] = pending
	_save_ab(ab)
	refresh()


## The full report currently on screen (used by smoke tests).
func current_report() -> Dictionary:
	return _report


## Pending A/B state as persisted in settings.cfg (used by smoke tests).
func ab_state() -> Dictionary:
	return _load_ab()


# ---------------------------------------------------------------------------
# Construction
# ---------------------------------------------------------------------------

func _build_header(parent: VBoxContainer) -> void:
	var header: HBoxContainer = Ui.hbox(Tokens.SPACE_4)
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var title_col: VBoxContainer = Ui.vbox(2)
	title_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_col.add_child(Ui.label("ML Sensitivity Optimizer", Tokens.TYPE_XL, Tokens.TEXT, true))
	var sub: Label = Ui.label(
		"Explainable sensitivity tuning for VALORANT and CS2, computed only from your Sightline drill telemetry. Nothing hooks, reads or overlays the game — export is a clipboard config.",
		Tokens.TYPE_SM, Tokens.TEXT_MUTED, false
	)
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_col.add_child(sub)
	header.add_child(title_col)

	_refresh_btn = Ui.ghost_button("Refresh")
	_refresh_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_refresh_btn.tooltip_text = "Re-run the optimizer on the latest telemetry"
	_refresh_btn.pressed.connect(_on_refresh_pressed)
	header.add_child(_refresh_btn)
	parent.add_child(header)


func _build_status(parent: VBoxContainer) -> void:
	var card: PanelContainer = Ui.card()
	var v: VBoxContainer = Ui.vbox(Tokens.SPACE_3)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_child(v)

	_status_headline = Ui.label("Waiting for telemetry…", Tokens.TYPE_LG, Tokens.TEXT, true)
	_status_headline.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_headline.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(_status_headline)

	_status_reasoning = Ui.label("", Tokens.TYPE_SM, Tokens.TEXT_MUTED, false)
	_status_reasoning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_reasoning.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(_status_reasoning)

	var bar_row: HBoxContainer = Ui.hbox(Tokens.SPACE_4)
	bar_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_confidence_bar = StatBar.new()
	_confidence_bar.custom_minimum_size = Vector2(260.0, 44.0)
	_confidence_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_confidence_bar.setup("Model confidence", 0.0, Tokens.ACCENT_2)
	_confidence_bar.set_disabled("Collecting")
	bar_row.add_child(_confidence_bar)
	_status_model = Ui.label("", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	_status_model.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_XS))
	_status_model.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_status_model.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	bar_row.add_child(_status_model)
	v.add_child(bar_row)
	parent.add_child(card)


func _build_outputs(parent: VBoxContainer) -> void:
	var section: VBoxContainer = Ui.vbox(Tokens.SPACE_2)
	section.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var head: HBoxContainer = Ui.hbox(Tokens.SPACE_3)
	head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(Ui.label("Your sensitivities", Tokens.TYPE_LG, Tokens.TEXT, true))
	var note: Label = Ui.label("Side by side · same cm/360, each game's own units", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	note.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(note)
	section.add_child(head)

	_outputs_row = Ui.hbox(Tokens.SPACE_4)
	_outputs_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	section.add_child(_outputs_row)

	_apply_status_label = Ui.label("", Tokens.TYPE_XS, Tokens.GOOD, true)
	_apply_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_apply_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	section.add_child(_apply_status_label)
	parent.add_child(section)


func _build_charts(parent: VBoxContainer) -> void:
	var row: HBoxContainer = Ui.hbox(Tokens.SPACE_4)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var curve_card: PanelContainer = Ui.card()
	curve_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var curve_v: VBoxContainer = Ui.vbox(Tokens.SPACE_1)
	curve_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	curve_card.add_child(curve_v)
	curve_v.add_child(Ui.label("Predicted score curve", Tokens.TYPE_MD, Tokens.TEXT, true))
	var curve_note: Label = Ui.label("Model-predicted composite aim score across cm/360 (±18% around your current setting).", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	curve_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	curve_v.add_child(curve_note)
	_curve_plot = _new_plot("res://ui/widgets/sens_curve_plot.gd")
	curve_v.add_child(_curve_plot)
	row.add_child(curve_card)

	var hist_card: PanelContainer = Ui.card()
	hist_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var hist_v: VBoxContainer = Ui.vbox(Tokens.SPACE_1)
	hist_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hist_card.add_child(hist_v)
	hist_v.add_child(Ui.label("Overshoot bias", Tokens.TYPE_MD, Tokens.TEXT, true))
	var hist_note: Label = Ui.label("Signed first-shot overshoot (hit samples). Bars left of zero = undershoot, right = overshoot; white tick = mean.", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	hist_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hist_v.add_child(hist_note)
	_hist_plot = _new_plot("res://ui/widgets/bias_histogram.gd")
	hist_v.add_child(_hist_plot)
	row.add_child(hist_card)

	parent.add_child(row)


func _build_history(parent: VBoxContainer) -> void:
	var card: PanelContainer = Ui.card()
	var v: VBoxContainer = Ui.vbox(Tokens.SPACE_2)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_child(v)

	var head: HBoxContainer = Ui.hbox(Tokens.SPACE_3)
	head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(Ui.label("Sensitivity history", Tokens.TYPE_LG, Tokens.TEXT, true))
	_history_hint = Ui.label("", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	_history_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_history_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_history_hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(_history_hint)
	v.add_child(head)

	_history_plot = _new_plot("res://ui/widgets/history_plot.gd")
	v.add_child(_history_plot)

	v.add_child(_make_history_columns("When", "Drill", "cm/360", "Sens", "Score", true))
	_history_list = Ui.vbox(6)
	_history_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(_history_list)
	_history_empty = Ui.label("No sessions logged yet. Finish a drill to start tracking.", Tokens.TYPE_SM, Tokens.TEXT_MUTED, false)
	_history_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_history_empty)
	parent.add_child(card)


func _build_reasons(parent: VBoxContainer) -> void:
	var card: PanelContainer = Ui.card()
	var v: VBoxContainer = Ui.vbox(Tokens.SPACE_2)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_child(v)
	v.add_child(Ui.label("Why this suggestion", Tokens.TYPE_LG, Tokens.TEXT, true))
	_reasons_list = Ui.vbox(6)
	_reasons_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(_reasons_list)
	_reasons_empty = Ui.label("Reasons appear once the optimizer has enough sessions to model your aim.", Tokens.TYPE_SM, Tokens.TEXT_MUTED, false)
	_reasons_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_reasons_empty)
	parent.add_child(card)


func _build_ab(parent: VBoxContainer) -> void:
	var card: PanelContainer = Ui.card()
	var sb: StyleBoxFlat = ThemeBuilder.card_style(Tokens.SURFACE_2, Tokens.RADIUS_LG, Tokens.with_alpha(Tokens.ACCENT_2, 0.45))
	card.add_theme_stylebox_override("panel", sb)
	var v: VBoxContainer = Ui.vbox(Tokens.SPACE_2)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_child(v)

	var head: HBoxContainer = Ui.hbox(Tokens.SPACE_2)
	head.add_child(Ui.chip("BLIND A/B", false))
	head.add_child(Ui.label("Test the suggestion on your own aim", Tokens.TYPE_LG, Tokens.TEXT, true))
	v.add_child(head)

	var note: Label = Ui.label(
		"Each pair = two runs of Drill 01 — Static Grid Acquisition on the Tactical FPS preset, in random order: once with your current sensitivity, once with the candidate. You are not told which is which until both rounds are logged. Runs go through Sightline's own aim model only.",
		Tokens.TYPE_SM, Tokens.TEXT_MUTED, false
	)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(note)

	var bottom: HBoxContainer = Ui.hbox(Tokens.SPACE_3)
	bottom.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var col: VBoxContainer = Ui.vbox(2)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ab_scores_label = Ui.label("", Tokens.TYPE_SM, Tokens.TEXT, true)
	_ab_scores_label.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_SM))
	col.add_child(_ab_scores_label)
	_ab_status_label = Ui.label("", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	_ab_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ab_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(_ab_status_label)
	bottom.add_child(col)
	_ab_run_btn = Ui.button("Start blind A/B", true)
	_ab_run_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_ab_run_btn.custom_minimum_size = Vector2(0.0, 42.0)
	_ab_run_btn.tooltip_text = "Launch Drill 01 with either your current or the candidate sensitivity (random order)"
	_ab_run_btn.pressed.connect(_on_ab_run_pressed)
	bottom.add_child(_ab_run_btn)
	v.add_child(bottom)

	_ab_reveal_label = Ui.label("", Tokens.TYPE_SM, Tokens.ACCENT, true)
	_ab_reveal_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ab_reveal_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(_ab_reveal_label)
	parent.add_child(card)


func _new_plot(script_path: String) -> Control:
	# Loaded dynamically and typed as Control so the view never depends on the editor's
	# global class cache being regenerated after a fresh checkout.
	var script: Script = load(script_path) as Script
	var plot: Control = Control.new()
	if script != null:
		plot.set_script(script)
	plot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return plot


func _make_history_columns(when_text: String, drill_text: String, cm_text: String, sens_text: String, score_text: String, is_header: bool) -> HBoxContainer:
	var row: HBoxContainer = Ui.hbox(Tokens.SPACE_3)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var size: int = Tokens.TYPE_XS if is_header else Tokens.TYPE_SM

	var when_label: Label = Ui.label(when_text, size, Tokens.TEXT_MUTED, is_header)
	if not is_header:
		when_label.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_XS))
	when_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	when_label.size_flags_stretch_ratio = 1.5
	when_label.clip_text = true
	row.add_child(when_label)

	var drill_label: Label = Ui.label(drill_text, size, Tokens.TEXT if not is_header else Tokens.TEXT_MUTED, not is_header)
	drill_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	drill_label.size_flags_stretch_ratio = 1.0
	drill_label.clip_text = true
	drill_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(drill_label)

	for i in range(2):
		var mono: Label = Ui.label(cm_text if i == 0 else sens_text, size, Tokens.TEXT if not is_header else Tokens.TEXT_MUTED, is_header)
		mono.add_theme_font_override("font", Tokens.mono(size))
		mono.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		mono.custom_minimum_size = Vector2(96.0, 0.0)
		row.add_child(mono)

	var score_label: Label = Ui.label(score_text, size, Tokens.ACCENT if not is_header else Tokens.TEXT_MUTED, true)
	score_label.add_theme_font_override("font", Tokens.mono(size))
	score_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	score_label.custom_minimum_size = Vector2(70.0, 0.0)
	row.add_child(score_label)
	return row


func _make_history_row(entry: Dictionary) -> PanelContainer:
	var panel := PanelContainer.new()
	var sb: StyleBoxFlat = ThemeBuilder.panel_style(Tokens.SURFACE_2, Tokens.RADIUS_MD, Tokens.BORDER)
	sb.content_margin_left = 12.0
	sb.content_margin_right = 12.0
	sb.content_margin_top = 7.0
	sb.content_margin_bottom = 7.0
	panel.add_theme_stylebox_override("panel", sb)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var when_text: String = _fmt_when(float(entry.get("started_at_unix_ms", 0.0)))
	var number: int = int(entry.get("drill_number", 0))
	var drill_text: String = "#%02d" % number if number > 0 else "—"
	var cm_text: String = "%.1f" % float(entry.get("cm360", 0.0))
	var sens_text: String = "%.3f" % float(entry.get("sens", 0.0))
	var score_text: String = Ui.fmt_num(float(entry.get("score", 0.0)), 0)
	var row: HBoxContainer = _make_history_columns(when_text, drill_text, cm_text, sens_text, score_text, false)
	if not bool(entry.get("recorded_sens", false)):
		row.modulate = Color(1.0, 1.0, 1.0, 0.62)
	panel.add_child(row)
	return panel


# ---------------------------------------------------------------------------
# Rendering
# ---------------------------------------------------------------------------

func _render() -> void:
	if _status_headline == null:
		return
	_render_status()
	_render_outputs()
	_render_charts()
	_render_history()
	_render_reasons()
	_update_ab_ui()


func _render_status() -> void:
	var report: Dictionary = _report
	if report.is_empty():
		_status_headline.text = "Optimizer bridge offline"
		_status_reasoning.text = "The telemetry bridge is not loaded, so no report can be computed. Rebuild gdext_bridge (tools/setup) and press Refresh."
		_confidence_bar.setup("Model confidence", 0.0, Tokens.ACCENT_2)
		_confidence_bar.set_disabled("Offline")
		_status_model.text = ""
		return

	var status: String = str(report.get("status", ""))
	var headline: String = str(report.get("headline", ""))
	var reasoning: String = str(report.get("reasoning", ""))
	var confidence: float = clampf(float(report.get("confidence", 0)), 0.0, 100.0) / 100.0
	var sessions_used: int = int(report.get("sessions_used", 0))
	var sessions_available: int = int(report.get("sessions_available", 0))
	var shots_used: int = int(report.get("shots_used", 0))
	var model: String = str(report.get("model", ""))
	var version: String = str(report.get("version", ""))

	if status == "ready":
		_status_headline.text = headline if not headline.is_empty() else "Sensitivity suggestion ready"
		_status_headline.add_theme_color_override("font_color", Tokens.TEXT)
		_status_reasoning.text = reasoning
		_confidence_bar.setup("Model confidence", confidence, Tokens.ACCENT_2)
		_confidence_bar.set_value_text("%d%%" % int(report.get("confidence", 0)))
	elif status == "collecting":
		var needed: int = int(report.get("drills_needed", 0))
		_status_headline.text = "Collecting data — %d more drill%s needed" % [maxi(needed, 0), "" if needed == 1 else "s"]
		_status_headline.add_theme_color_override("font_color", Tokens.ACCENT_2)
		var tail: String = reasoning if not reasoning.is_empty() else "Finish any drills — every logged session feeds the model."
		_status_reasoning.text = (headline + " " if not headline.is_empty() else "") + tail
		_confidence_bar.setup("Model confidence", 0.0, Tokens.ACCENT_2)
		_confidence_bar.set_disabled("Collecting")
	else:
		_status_headline.text = headline if not headline.is_empty() else "Sensitivity report unavailable"
		_status_headline.add_theme_color_override("font_color", Tokens.WARN)
		_status_reasoning.text = reasoning if not reasoning.is_empty() else "The optimizer returned an invalid report. Press Refresh to retry."
		_confidence_bar.setup("Model confidence", 0.0, Tokens.ACCENT_2)
		_confidence_bar.set_disabled("Unavailable")

	var bits: Array[String] = []
	bits.append("%d session%s in window" % [sessions_used, "" if sessions_used == 1 else "s"])
	if sessions_available > sessions_used:
		bits.append("%d logged" % sessions_available)
	bits.append("%d shots" % shots_used)
	if not model.is_empty():
		bits.append(model + ((" · " + version) if not version.is_empty() else ""))
	_status_model.text = "  ·  ".join(bits)


func _render_outputs() -> void:
	if _outputs_row == null:
		return
	Ui.clear_children(_outputs_row)
	_apply_status_label.text = _apply_note
	_apply_status_label.visible = not _apply_note.is_empty()
	if _report.is_empty():
		return
	var outputs_v: Variant = _report.get("outputs", [])
	if not (outputs_v is Array) or (outputs_v as Array).is_empty():
		return
	var current: Dictionary = _as_dict(_report.get("current", {}))
	var active_game: String = str(current.get("game_id", ""))
	var profile: Dictionary = SensRequest.aim_profile()
	var dpi: float = float(profile.get("dpi", 800.0))
	if dpi <= 0.0:
		dpi = 800.0
	for entry in (outputs_v as Array):
		if entry is Dictionary:
			var out: Dictionary = entry as Dictionary
			var game_id: String = str(out.get("id", ""))
			_outputs_row.add_child(_make_output_card(out, dpi, game_id == active_game))


func _make_output_card(out: Dictionary, dpi: float, is_active: bool) -> PanelContainer:
	var game_id: String = str(out.get("id", ""))
	var display: String = SensRequest.display_name(game_id, str(out.get("label", "")))
	var sens: float = float(out.get("sens", 0.0))
	var sens_current: float = float(out.get("sens_current", 0.0))
	var cm360: float = float(out.get("cm360", 0.0))
	var command: String = str(out.get("command", ""))
	var changed: bool = bool(out.get("changed", false))
	var at_limit: bool = bool(out.get("at_limit", false))
	var delta_pct: float = float(_report.get("delta_pct", 0.0))

	var card: PanelContainer = Ui.card()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if is_active:
		var sb: StyleBoxFlat = ThemeBuilder.card_style(Tokens.SURFACE_2, Tokens.RADIUS_LG, Tokens.with_alpha(Tokens.ACCENT, 0.55))
		card.add_theme_stylebox_override("panel", sb)
	var v: VBoxContainer = Ui.vbox(Tokens.SPACE_2)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_child(v)

	# Header: game name + state chips
	var head: HBoxContainer = Ui.hbox(Tokens.SPACE_2)
	head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(Ui.label(display, Tokens.TYPE_MD, Tokens.TEXT, true))
	if is_active:
		head.add_child(Ui.chip("ACTIVE GAME", true))
	head.add_child(Ui.spacer())
	if changed:
		head.add_child(Ui.chip(_fmt_cm_delta(delta_pct), false))
	else:
		head.add_child(Ui.chip("UNCHANGED", false))
	if at_limit:
		head.add_child(Ui.chip("RANGE LIMIT", false))
	v.add_child(head)

	# Big recommended sens + was/now + cm/360
	var value_row: HBoxContainer = Ui.hbox(Tokens.SPACE_2)
	value_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sens_big: Label = Ui.label("%.3f" % sens, Tokens.TYPE_XL, Tokens.ACCENT if changed else Tokens.TEXT, true)
	sens_big.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_XL))
	value_row.add_child(sens_big)
	var was_col: VBoxContainer = Ui.vbox(0)
	was_col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var was_label: Label = Ui.label("was %.3f" % sens_current, Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	was_label.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_XS))
	was_col.add_child(was_label)
	var cm_label: Label = Ui.label("%.1f cm/360" % cm360, Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	cm_label.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_XS))
	was_col.add_child(cm_label)
	value_row.add_child(was_col)
	value_row.add_child(Ui.spacer())
	if is_active and float(_report.get("predicted_gain", 0.0)) > 0.0:
		var gain_col: VBoxContainer = Ui.vbox(0)
		gain_col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var gain_cap: Label = Ui.label("PREDICTED", Tokens.TYPE_XS, Tokens.TEXT_MUTED, true)
		gain_cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		gain_col.add_child(gain_cap)
		var gain_val: Label = Ui.label("+%s score" % String.num(float(_report.get("predicted_gain", 0.0)), 1), Tokens.TYPE_SM, Tokens.GOOD, true)
		gain_val.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_SM))
		gain_val.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		gain_col.add_child(gain_val)
		value_row.add_child(gain_col)
	v.add_child(value_row)

	# Console command
	var cmd_panel := PanelContainer.new()
	var cmd_sb: StyleBoxFlat = ThemeBuilder.panel_style(Tokens.SURFACE_1, Tokens.RADIUS_SM, Tokens.BORDER)
	cmd_sb.content_margin_left = 10.0
	cmd_sb.content_margin_right = 10.0
	cmd_sb.content_margin_top = 7.0
	cmd_sb.content_margin_bottom = 7.0
	cmd_panel.add_theme_stylebox_override("panel", cmd_sb)
	cmd_panel.mouse_filter = Control.MOUSE_FILTER_PASS
	cmd_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var cmd_v: VBoxContainer = Ui.vbox(3)
	cmd_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var cmd_caption: Label = Ui.label("CONSOLE COMMAND", Tokens.TYPE_XS - 1, Tokens.TEXT_MUTED, true)
	cmd_caption.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_XS - 1))
	cmd_v.add_child(cmd_caption)
	var cmd_label: Label = Ui.label(command, Tokens.TYPE_XS, Tokens.TEXT, false)
	cmd_label.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_XS))
	cmd_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	cmd_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cmd_label.tooltip_text = command
	cmd_v.add_child(cmd_label)
	cmd_panel.add_child(cmd_v)
	v.add_child(cmd_panel)

	# Actions
	var actions: HBoxContainer = Ui.hbox(Tokens.SPACE_2)
	actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var copy_btn: Button = Ui.button("Copy config", true)
	copy_btn.tooltip_text = "Copy the console command for %s to the clipboard" % display
	copy_btn.pressed.connect(_on_copy_pressed.bind(command, copy_btn))
	actions.add_child(copy_btn)
	var apply_btn: Button = Ui.button("Apply as aim profile", false)
	apply_btn.disabled = not changed
	apply_btn.tooltip_text = ("Set %s sens %.3f as your active aim profile (every drill uses it right away)" % [display, sens]) if changed else "Already your active aim profile"
	apply_btn.pressed.connect(_on_apply_pressed.bind(game_id, sens))
	actions.add_child(apply_btn)
	v.add_child(actions)

	if not changed and is_active:
		# Subtle reassuring line instead of a dead button.
		var hint: Label = Ui.label("This is already your active aim profile — copy it into the game console above.", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		v.add_child(hint)
	return card


func _render_charts() -> void:
	if _curve_plot == null or _hist_plot == null:
		return
	if _report.is_empty():
		_curve_plot.call("clear")
		_hist_plot.call("clear")
		return
	var current: Dictionary = _as_dict(_report.get("current", {}))
	var rec: Dictionary = _as_dict(_report.get("recommended", {}))
	var curve_v: Variant = _report.get("curve", [])
	var curve: Array = curve_v as Array if curve_v is Array else []
	_curve_plot.call("set_curve", curve, float(current.get("cm360", 0.0)), float(rec.get("cm360", 0.0)))
	var hist_v: Variant = _report.get("histogram", {})
	_hist_plot.call("set_histogram", _as_dict(hist_v))


func _render_history() -> void:
	if _history_list == null:
		return
	Ui.clear_children(_history_list)
	var history: Array = []
	if not _report.is_empty():
		var hv: Variant = _report.get("history", [])
		if hv is Array:
			history = hv as Array
	_history_plot.call("set_history", history)
	var recorded_n: int = 0
	for entry in history:
		if entry is Dictionary and bool((entry as Dictionary).get("recorded_sens", false)):
			recorded_n += 1
	if history.is_empty():
		_history_hint.text = "No sessions yet"
	else:
		_history_hint.text = "%d session%s tracked  ·  %d with recorded cm/360  ·  times in UTC" % [history.size(), "" if history.size() == 1 else "s", recorded_n]
	var added: int = 0
	for entry in history:
		if added >= HISTORY_ROWS:
			break
		if not (entry is Dictionary):
			continue
		_history_list.add_child(_make_history_row(entry as Dictionary))
		added += 1
	_history_list.visible = added > 0
	_history_empty.visible = added == 0
	_history_empty.text = "No sessions logged yet. Finish a drill to start tracking."


func _render_reasons() -> void:
	if _reasons_list == null:
		return
	Ui.clear_children(_reasons_list)
	var reasons: Array = []
	if not _report.is_empty():
		var rv: Variant = _report.get("reasons", [])
		if rv is Array:
			reasons = rv as Array
	var added: int = 0
	for entry in reasons:
		var text: String = str(entry).strip_edges()
		if text.is_empty():
			continue
		_reasons_list.add_child(_make_reason_row(text))
		added += 1
	_reasons_list.visible = added > 0
	if added > 0:
		_reasons_empty.visible = false
	else:
		_reasons_empty.visible = true
		_reasons_empty.text = "Reasons appear once the optimizer has enough sessions to model your aim." if not _report.is_empty() and str(_report.get("status", "")) != "ready" else ("No specific reasons were returned for this report." if not _report.is_empty() else "Optimizer offline.")


func _make_reason_row(text: String) -> PanelContainer:
	var panel := PanelContainer.new()
	var sb: StyleBoxFlat = ThemeBuilder.panel_style(Tokens.SURFACE_2, Tokens.RADIUS_MD, Tokens.BORDER)
	sb.content_margin_left = 12.0
	sb.content_margin_right = 12.0
	sb.content_margin_top = 8.0
	sb.content_margin_bottom = 8.0
	panel.add_theme_stylebox_override("panel", sb)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var row: HBoxContainer = Ui.hbox(Tokens.SPACE_2)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var dot: Label = Ui.label("•", Tokens.TYPE_SM, Tokens.ACCENT, true)
	dot.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	row.add_child(dot)
	var l: Label = Ui.label(text, Tokens.TYPE_SM, Tokens.TEXT, false)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(l)
	panel.add_child(row)
	return panel


func _update_ab_ui() -> void:
	if _ab_run_btn == null:
		return
	var ab: Dictionary = _load_ab()
	var status: String = str(_report.get("status", ""))
	var pending_v: Variant = ab.get("pending", [])
	var pending_n: int = _array_len(pending_v)
	var round_n: int = int(ab.get("round", 0))
	var wc: int = int(ab.get("wins_candidate", 0))
	var wk: int = int(ab.get("wins_current", 0))
	var ties: int = int(ab.get("ties", 0))

	_ab_scores_label.text = "Candidate %d   ·   Current %d   ·   Ties %d   (pair %d)" % [wc, wk, ties, round_n]
	_ab_reveal_label.text = _ab_reveal_text
	_ab_reveal_label.visible = not _ab_reveal_text.is_empty()

	if _report.is_empty():
		_ab_run_btn.disabled = true
		_ab_run_btn.text = "Blind A/B unavailable"
		_ab_status_label.text = "Optimizer offline — the A/B test needs the telemetry bridge."
		return
	if status != "ready":
		_ab_run_btn.disabled = true
		_ab_run_btn.text = "A/B unlocks when the optimizer is ready"
		var used: int = int(_report.get("sessions_used", 0))
		var needed: int = int(_report.get("drills_needed", 0))
		_ab_status_label.text = "Needs about 3 logged drills (min. 12 shots) before A/B unlocks — %d logged so far, %d more to go. The candidate is pinned when A/B unlocks." % [used, maxi(needed, 0)]
		return

	_ab_run_btn.disabled = false
	if pending_n == 0:
		_ab_run_btn.text = "Start blind A/B (pair %d)" % (round_n + 1)
		_ab_run_btn.tooltip_text = "Launch round 1 of pair %d — Drill 01 with either your current or the candidate sensitivity (random order)" % (round_n + 1)
	elif pending_n == 1:
		_ab_run_btn.text = "Run round 2 of 2 (blind)"
		_ab_run_btn.tooltip_text = "Launch round 2 of pair %d — the other sensitivity; the winner is revealed afterwards" % (round_n + 1)
	else:
		_ab_run_btn.disabled = true
		_ab_run_btn.text = "Blind A/B state needs a refresh"

	var status_bits: Array[String] = []
	if pending_n == 0:
		if round_n == 0:
			status_bits.append("Candidate %.1f cm/360 (sens %.3f) vs your current %.1f cm/360. Each pair = 2 runs of Drill 01; every judged pair sharpens both the A/B posterior and the next suggestion." % [float(ab.get("candidate_cm360", 0.0)), float(ab.get("candidate_sens", 0.0)), float(_as_dict(_report.get("current", {})).get("cm360", 0.0))])
		else:
			status_bits.append("Pair %d judged. Start the next pair whenever you want more evidence." % round_n)
	elif pending_n == 1:
		status_bits.append("Round 1 of pair %d is logged (score hidden). Run round 2 to reveal the winner." % (round_n + 1))
	var ab_report: Dictionary = _as_dict(_report.get("ab", {}))
	var comparisons: float = float(ab_report.get("comparisons", 0.0))
	var p_cand: float = float(ab_report.get("p_candidate_better", 0.5))
	if comparisons > 0.0:
		var cmp_n: int = int(round(comparisons))
		if bool(ab_report.get("active", false)):
			status_bits.append("Posterior: candidate better with %.0f%% probability (%d effective comparison%s) — the model now weighs this evidence." % [p_cand * 100.0, cmp_n, "" if cmp_n == 1 else "s"])
		else:
			status_bits.append("Posterior: candidate better %.0f%% (%d effective comparison%s). Three comparisons activate the A/B pressure signal." % [p_cand * 100.0, cmp_n, "" if cmp_n == 1 else "s"])
	_ab_status_label.text = " ".join(status_bits)


# ---------------------------------------------------------------------------
# A/B persistence + launch
# ---------------------------------------------------------------------------

func _fresh_ab(candidate_cm360: float, candidate_sens: float) -> Dictionary:
	return {
		"candidate_cm360": candidate_cm360,
		"candidate_sens": candidate_sens,
		"wins_candidate": 0,
		"wins_current": 0,
		"ties": 0,
		"round": 0,
		"pending": [],
		"order": [],
	}


func _load_ab() -> Dictionary:
	var out: Dictionary = _fresh_ab(0.0, 0.0)
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK or not cfg.has_section(AB_SECTION):
		return out
	out["candidate_cm360"] = maxf(0.0, float(cfg.get_value(AB_SECTION, "candidate_cm360", 0.0)))
	out["candidate_sens"] = maxf(0.0, float(cfg.get_value(AB_SECTION, "candidate_sens", 0.0)))
	out["wins_candidate"] = maxi(0, int(cfg.get_value(AB_SECTION, "wins_candidate", 0)))
	out["wins_current"] = maxi(0, int(cfg.get_value(AB_SECTION, "wins_current", 0)))
	out["ties"] = maxi(0, int(cfg.get_value(AB_SECTION, "ties", 0)))
	out["round"] = maxi(0, int(cfg.get_value(AB_SECTION, "round", 0)))
	var pending: Array = []
	var pv: Variant = cfg.get_value(AB_SECTION, "pending", [])
	if pv is Array:
		for entry in (pv as Array):
			if entry is Dictionary:
				var ed: Dictionary = entry as Dictionary
				pending.append({"is_candidate": bool(ed.get("is_candidate", false)), "score": int(ed.get("score", 0))})
	out["pending"] = pending
	var order: Array = []
	var ov: Variant = cfg.get_value(AB_SECTION, "order", [])
	if ov is Array:
		for entry in (ov as Array):
			order.append(bool(entry))
	out["order"] = order
	return out


func _save_ab(ab: Dictionary) -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)  # keep every other section (aim, graphics, crosshair, …)
	cfg.set_value(AB_SECTION, "candidate_cm360", float(ab.get("candidate_cm360", 0.0)))
	cfg.set_value(AB_SECTION, "candidate_sens", float(ab.get("candidate_sens", 0.0)))
	cfg.set_value(AB_SECTION, "wins_candidate", int(ab.get("wins_candidate", 0)))
	cfg.set_value(AB_SECTION, "wins_current", int(ab.get("wins_current", 0)))
	cfg.set_value(AB_SECTION, "ties", int(ab.get("ties", 0)))
	cfg.set_value(AB_SECTION, "round", int(ab.get("round", 0)))
	var pending_out: Array = []
	var pv: Variant = ab.get("pending", [])
	if pv is Array:
		for entry in (pv as Array):
			if entry is Dictionary:
				var ed: Dictionary = entry as Dictionary
				pending_out.append({"is_candidate": bool(ed.get("is_candidate", false)), "score": int(ed.get("score", 0))})
	cfg.set_value(AB_SECTION, "pending", pending_out)
	var order_out: Array = []
	var ov: Variant = ab.get("order", [])
	if ov is Array:
		for entry in (ov as Array):
			order_out.append(bool(entry))
	cfg.set_value(AB_SECTION, "order", order_out)
	cfg.save(SETTINGS_PATH)


## The A/B subset the optimizer expects in OptimizeRequest.ab.
func _ab_request(ab: Dictionary) -> Dictionary:
	return {
		"candidate_cm360": float(ab.get("candidate_cm360", 0.0)),
		"candidate_sens": float(ab.get("candidate_sens", 0.0)),
		"wins_candidate": int(ab.get("wins_candidate", 0)),
		"wins_current": int(ab.get("wins_current", 0)),
		"ties": int(ab.get("ties", 0)),
		"round": int(ab.get("round", 0)),
	}


## Degrees per mouse count for a given cm/360 and DPI: 360 / ((cm360 / 2.54) * dpi).
static func deg_per_count_for_cm360(cm360: float, dpi: float) -> float:
	if cm360 <= 0.0 or dpi <= 0.0:
		return 0.0
	return 360.0 / ((cm360 / 2.54) * dpi)


func _on_ab_run_pressed() -> void:
	if _ab_run_btn != null:
		_ab_run_btn.disabled = true
	var ab: Dictionary = _load_ab()
	var pending: Array = []
	var pv: Variant = ab.get("pending", [])
	if pv is Array:
		pending = (pv as Array).duplicate()
	var had_pending: bool = pending.size() == 1

	if not had_pending:
		# New pair: pin the candidate to the current recommendation and randomise the order.
		var rec: Dictionary = _as_dict(_report.get("recommended", {}))
		var rec_cm: float = float(rec.get("cm360", 0.0))
		if rec_cm <= 0.0:
			_update_ab_ui()
			return
		ab["candidate_cm360"] = rec_cm
		ab["candidate_sens"] = float(rec.get("sens", 0.0))
		var first_is_candidate: bool = (randi() % 2) == 0
		ab["order"] = [first_is_candidate, not first_is_candidate]
		ab["pending"] = []
		_ab_reveal_text = ""
		_apply_note = ""
		pending = []

	var order_v: Variant = ab.get("order", [])
	if not (order_v is Array) or (order_v as Array).size() < 2:
		var first_c: bool = (randi() % 2) == 0
		ab["order"] = [first_c, not first_c]
		ab["pending"] = []
		pending = []
	var order: Array = ab.get("order", []) as Array
	var is_candidate: bool = bool(order[pending.size()])
	var dpi: float = float(SensRequest.aim_profile().get("dpi", 800.0))
	if dpi <= 0.0:
		dpi = 800.0
	var cm360: float = float(ab.get("candidate_cm360", 0.0)) if is_candidate else float(_as_dict(_report.get("current", {})).get("cm360", 0.0))
	var dpc: float = deg_per_count_for_cm360(cm360, dpi)
	if dpc <= 0.0:
		_update_ab_ui()
		return
	_save_ab(ab)
	var meta: Dictionary = {
		"drill_id": AB_DRILL_ID,
		"preset": AB_PRESET,
		"is_candidate": is_candidate,
		"cm360": cm360,
		"deg_per_count": dpc,
		"round_index": pending.size() + 1,
		"pair": int(ab.get("round", 0)) + 1,
	}
	ab_round_requested.emit(meta)


# ---------------------------------------------------------------------------
# Output actions
# ---------------------------------------------------------------------------

func _on_copy_pressed(command: String, btn: Button) -> void:
	if command.is_empty():
		return
	DisplayServer.clipboard_set(command)
	if btn != null and is_instance_valid(btn):
		btn.text = "Copied to clipboard"
		var tree: SceneTree = get_tree()
		if tree != null:
			var timer: SceneTreeTimer = tree.create_timer(1.5)
			timer.timeout.connect(_restore_copy_button.bind(btn))


func _restore_copy_button(btn: Button) -> void:
	if btn != null and is_instance_valid(btn):
		btn.text = "Copy config"


func _on_apply_pressed(game_id: String, sens: float) -> void:
	if game_id.is_empty() or sens <= 0.0:
		return
	var profile: Dictionary = SensRequest.aim_profile()
	var dpi: float = float(profile.get("dpi", 800.0))
	if dpi <= 0.0:
		dpi = 800.0
	var rec: Dictionary = _as_dict(_report.get("recommended", {}))
	var cm360: float = float(rec.get("cm360", 0.0))
	_apply_note = "Applied %s sens %.3f (%.1f cm/360 at %.0f DPI) as your active aim profile. Every drill now uses it." % [SensRequest.display_name(game_id), sens, cm360, dpi]
	_apply_status_label.text = _apply_note
	_apply_status_label.visible = true
	aim_change_requested.emit({"game_id": game_id, "sens": sens, "dpi": dpi})


func _on_refresh_pressed() -> void:
	_apply_note = ""
	refresh()


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _as_dict(v: Variant) -> Dictionary:
	if v is Dictionary:
		return v as Dictionary
	return {}


func _array_len(v: Variant) -> int:
	if v is Array:
		return (v as Array).size()
	return 0


func _fmt_cm_delta(delta_pct: float) -> String:
	if absf(delta_pct) < 0.05:
		return "0.0% cm/360"
	return "%+.1f%% cm/360" % delta_pct


func _fmt_when(unix_ms: float) -> String:
	if unix_ms <= 0.0:
		return "—"
	var seconds: int = int(unix_ms / 1000.0)
	var dt: Dictionary = Time.get_datetime_dict_from_unix_time(seconds)
	return "%04d-%02d-%02d %02d:%02d" % [
		int(dt.get("year", 1970)), int(dt.get("month", 1)), int(dt.get("day", 1)),
		int(dt.get("hour", 0)), int(dt.get("minute", 0)),
	]
