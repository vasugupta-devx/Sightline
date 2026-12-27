class_name OTLCalibratorView
extends VBoxContainer
## Calibrator view: DPI wizard + cross-game sensitivity / FOV / ADS converter + export.
##
## Bridge usage (all guarded, sees null when gdext_bridge is not loaded):
##   Services.input_cal.call("dpi_start" | "dpi_submit_pass" | "dpi_cancel" | "dpi_state")
##   Services.input_cal.call("raw_push" | "raw_drain" | "raw_reset")   (live pass capture)
##   Services.input_cal.call("list_games" | "to_cm360" | "convert_sens")
##   Services.input_cal.call("fov_vfov" | "ads_multiplier" | "export_config")
##
## "Use as aim profile" writes the `[aim]` section (game_id / sens / dpi) to user://settings.cfg;
## main.gd reads it at every drill start and sets the camera aim model from it.

const Tokens = preload("res://ui/theme/tokens.gd")
const ThemeBuilder = preload("res://ui/theme/theme_builder.gd")
const Ui = preload("res://ui/ui_utils.gd")
const ToggleGroup = preload("res://ui/components/segmented_pill_group.gd")
const StatBar = preload("res://ui/widgets/stat_bar.gd")

const OFFLINE_TEXT := "Bridge offline — build gdext_bridge (tools/setup)"
const SETTINGS_PATH := "user://settings.cfg"

const RULER_LABELS: Array[String] = ["10 / 20 / 30 cm (3-pass)", "10 cm", "20 cm", "30 cm"]
const RULER_DISTANCES: Array = [
	[10.0, 20.0, 30.0],
	[10.0],
	[20.0],
	[30.0],
]
const ASPECT_LABELS: Array[String] = ["16:9", "16:10", "4:3 stretched", "21:9"]
const ASPECT_VALUES: Array = [[16.0, 9.0], [16.0, 10.0], [4.0, 3.0], [21.0, 9.0]]
const AIM_LABELS: Array[String] = ["360° matching", "Monitor 0%", "Monitor 56.25%", "Monitor 75%", "Monitor 100%"]
const AIM_MDM: Array[float] = [360.0, 0.0, 56.25, 75.0, 100.0]
const DRIFT_FULL_SCALE_PCT := 10.0
const DRIFT_LIMIT_PCT := 3.0

# DPI wizard
var _dpi_offline: PanelContainer = null
var _dpi_nominal: SpinBox = null
var _dpi_ruler: ToggleGroup = null
var _dpi_start_btn: Button = null
var _dpi_cancel_btn: Button = null
var _dpi_idle_label: Label = null
var _dpi_error: Label = null
var _dpi_step_panel: PanelContainer = null
var _dpi_message: Label = null
var _dpi_pass_label: Label = null
var _dpi_counts_x: LineEdit = null
var _dpi_counts_y: LineEdit = null
var _dpi_drift_in: LineEdit = null
var _dpi_record_btn: Button = null
var _dpi_step_error: Label = null
var _dpi_drift_bar: StatBar = null
var _dpi_results_panel: PanelContainer = null
var _dpi_res_measured: Label = null
var _dpi_res_deviation: Label = null
var _dpi_res_mult: Label = null
var _dpi_res_drift: Label = null
var _dpi_res_passes: Label = null
var _dpi_res_message: Label = null
var _dpi_retry_panel: PanelContainer = null
var _dpi_state: Dictionary = {}

# Live raw capture (raw_push / raw_drain / raw_reset) for the current pass.
var _dpi_live_btn: Button = null
var _dpi_live_label: Label = null
var _dpi_capturing: bool = false
var _cap_dx: float = 0.0
var _cap_dy: float = 0.0
var _cap_samples: int = 0
var _cap_start_us: int = 0
var _cap_span_us: int = 0
var _cap_peak_hz: float = 0.0

# Converter
var _conv_offline: PanelContainer = null
var _conv_error: Label = null
var _games: Array = []
var _from_scopes: Array = []
var _to_scopes: Array = []
var _from_game: OptionButton = null
var _from_sens: SpinBox = null
var _dpi_spin: SpinBox = null
var _from_scope: OptionButton = null
var _to_game: OptionButton = null
var _to_scope: OptionButton = null
var _lbl_provenance: Label = null
var _lbl_vfov: Label = null
var _fov_hfov: SpinBox = null
var _aspect: ToggleGroup = null
var _aim_mode: ToggleGroup = null
var _lbl_ads_mult: Label = null
var _outputs: Dictionary = {}
var _export_text: TextEdit = null
var _export_label: Label = null
var _copy_btn: Button = null
var _aim_btn: Button = null
var _lbl_copy_status: Label = null
var _export_raw: Dictionary = {}
var _syncing: bool = false


func _ready() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", Tokens.SPACE_4)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

	var title_label: Label = Ui.label("Calibrator", Tokens.TYPE_XL, Tokens.TEXT, true)
	add_child(title_label)
	var subtitle: Label = Ui.label(
		"Measure your true mouse DPI, convert sensitivity between games, and export a ready-to-paste config.",
		Tokens.TYPE_SM, Tokens.TEXT_MUTED, false
	)
	subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(subtitle)

	var tabs := TabContainer.new()
	tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.add_theme_constant_override("side_margin", 0)
	add_child(tabs)

	var dpi_root: VBoxContainer = _make_tab(tabs, "DPI Calibrator")
	_build_dpi_tab(dpi_root)
	var conv_root: VBoxContainer = _make_tab(tabs, "Cross-Game Converter")
	_build_converter_tab(conv_root)

	_refresh_bridge_state()


func _services() -> Node:
	return get_node_or_null("/root/Services")


func _input_cal() -> Node:
	return Ui.bridge(_services(), "input_cal")


# ---------------------------------------------------------------------------
# Live raw-mouse capture: input callback pushes samples, _process drains them
# ---------------------------------------------------------------------------

## DPI wizard keyboard + capture input:
##   live capture ON : mouse motion is recorded raw; Esc stops the capture and fills the fields.
##   live capture OFF: Space locks (records) the current pass, Esc cancels the whole wizard.
func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		if _dpi_capturing and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			var ic: Node = _input_cal()
			if ic != null:
				var mm: InputEventMouseMotion = event as InputEventMouseMotion
				# raw_push(dx, dy, timestamp_us): mouse right = +dx, mouse up (negative Y) = +dy.
				ic.call("raw_push", mm.screen_relative.x, -mm.screen_relative.y, Time.get_ticks_usec())
		return
	if not (event is InputEventKey):
		return
	var key: InputEventKey = event as InputEventKey
	if not key.pressed or key.echo:
		return
	if _dpi_capturing:
		if key.keycode == KEY_ESCAPE:
			get_viewport().set_input_as_handled()
			_stop_dpi_capture(true)
		return
	if not bool(_dpi_state.get("active", false)) or bool(_dpi_state.get("done", false)):
		return
	if key.keycode == KEY_SPACE:
		# Let Space type a space while one of the raw-count fields has keyboard focus.
		if get_viewport().gui_get_focus_owner() is LineEdit:
			return
		get_viewport().set_input_as_handled()
		_on_dpi_record()
	elif key.keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		_on_dpi_cancel()


func _process(_delta: float) -> void:
	if not _dpi_capturing:
		return
	if _input_cal() == null:
		_stop_dpi_capture(false)
		return
	_drain_raw()
	_update_live_label()


func _exit_tree() -> void:
	if _dpi_capturing:
		_dpi_capturing = false
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _drain_raw() -> void:
	var ic: Node = _input_cal()
	if ic == null:
		return
	var raw: Variant = ic.call("raw_drain", Time.get_ticks_usec())
	if raw is PackedFloat32Array:
		# [dx, dy, samples, span_us, hz]
		var arr: PackedFloat32Array = raw as PackedFloat32Array
		if arr.size() >= 5:
			_cap_dx += float(arr[0])
			_cap_dy += float(arr[1])
			_cap_samples += int(arr[2])
			_cap_span_us += int(arr[3])
			_cap_peak_hz = maxf(_cap_peak_hz, float(arr[4]))


func _update_live_label() -> void:
	if _dpi_live_label == null:
		return
	if not _dpi_capturing:
		if _cap_samples > 0:
			_dpi_live_label.text = "Captured dx %d · dy %d counts in %d samples (peak %s Hz) — check the fields, then Record pass." % [
				int(round(_cap_dx)), int(round(_cap_dy)), _cap_samples, Ui.fmt_num(_cap_peak_hz, 0)
			]
		else:
			_dpi_live_label.text = "Live capture idle — raw counts stay in this window (the OS pointer is locked)."
		return
	var elapsed_s: float = maxf(0.001, float(Time.get_ticks_usec() - _cap_start_us) / 1000000.0)
	_dpi_live_label.text = "Recording…  dx %d  dy %d  ·  %d samples  ·  %.1f s  ·  press Esc to stop and fill" % [
		int(round(_cap_dx)), int(round(_cap_dy)), _cap_samples, elapsed_s
	]


func _on_dpi_live_pressed() -> void:
	if _dpi_capturing:
		_stop_dpi_capture(true)
		return
	_set_error(_dpi_step_error, "")
	if not bool(_dpi_state.get("active", false)):
		_set_error(_dpi_step_error, "Start calibration first — live capture records the current pass.")
		return
	var ic: Node = _input_cal()
	if ic == null:
		_set_error(_dpi_step_error, OFFLINE_TEXT)
		return
	_cap_dx = 0.0
	_cap_dy = 0.0
	_cap_samples = 0
	_cap_span_us = 0
	_cap_peak_hz = 0.0
	_cap_start_us = Time.get_ticks_usec()
	ic.call("raw_reset")
	_dpi_capturing = true
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	if _dpi_live_btn != null:
		_dpi_live_btn.text = "Stop live capture (Esc)"
	_update_live_label()


func _stop_dpi_capture(fill: bool) -> void:
	if not _dpi_capturing:
		return
	_drain_raw()
	_dpi_capturing = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if _dpi_live_btn != null:
		_dpi_live_btn.text = "Start live capture"
	_update_live_label()
	if fill:
		_fill_from_capture()


## Fill counts_x (primary axis), counts_y (lateral axis) and lateral_drift_cm from the captured
## stroke. Primary axis = the one with the larger |net| count (horizontal strokes are the norm,
## vertical strokes still work). Drift = distance_cm * |lateral| / |primary|.
func _fill_from_capture() -> void:
	if _cap_samples <= 0:
		_set_error(_dpi_step_error, "Live capture saw no mouse motion — move the mouse along the ruler while recording, or type the raw counts from your mouse software.")
		return
	var ax: float = absf(_cap_dx)
	var ay: float = absf(_cap_dy)
	var primary: float = ax
	var lateral: float = ay
	var counts_primary: float = _cap_dx
	var counts_lateral: float = _cap_dy
	if ay > ax:
		primary = ay
		lateral = ax
		counts_primary = _cap_dy
		counts_lateral = _cap_dx
	if primary <= 0.0001:
		_set_error(_dpi_step_error, "Live capture recorded no motion along the ruler — try again.")
		return
	var drift_pct: float = 100.0 * lateral / primary
	var distance_cm: float = float(_dpi_state.get("distance_cm", 0.0))
	var drift_cm: float = maxf(0.0, distance_cm * lateral / primary)
	if _dpi_counts_x != null:
		_dpi_counts_x.text = "%d" % int(round(counts_primary))
	if _dpi_counts_y != null:
		_dpi_counts_y.text = "%d" % int(round(counts_lateral))
	if _dpi_drift_in != null:
		_dpi_drift_in.text = "%.2f" % drift_cm
	_update_drift_bar(drift_pct)
	_set_error(_dpi_step_error, "")


func _make_tab(tabs: TabContainer, tab_title: String) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.name = tab_title
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.follow_focus = true
	tabs.add_child(scroll)

	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_theme_constant_override("margin_left", Tokens.SPACE_5)
	margin.add_theme_constant_override("margin_right", Tokens.SPACE_5)
	margin.add_theme_constant_override("margin_top", Tokens.SPACE_5)
	margin.add_theme_constant_override("margin_bottom", Tokens.SPACE_5)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scroll.add_child(margin)

	var root: VBoxContainer = Ui.vbox(Tokens.SPACE_4)
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(root)
	return root


func _field(caption: String, control: Control, controls: Array) -> VBoxContainer:
	var box: VBoxContainer = Ui.vbox(Tokens.SPACE_1)
	var cap: Label = Ui.label(caption, Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	cap.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(cap)
	box.add_child(control)
	if controls.has(control):
		control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return box


func _set_error(label: Label, text: String) -> void:
	if label == null:
		return
	label.text = text
	label.visible = not text.is_empty()


# ===========================================================================
# Bridge state
# ===========================================================================

func _refresh_bridge_state() -> void:
	var ic: Node = _input_cal()
	if ic == null:
		_dpi_offline.visible = true
		_conv_offline.visible = true
		_dpi_start_btn.disabled = true
		_dpi_cancel_btn.disabled = true
		_dpi_record_btn.disabled = true
		_copy_btn.disabled = true
		_dpi_idle_label.visible = true
		_dpi_idle_label.text = OFFLINE_TEXT
		_dpi_step_panel.visible = false
		_dpi_results_panel.visible = false
		_dpi_drift_bar.set_disabled("Offline")
		_conv_error.text = "Bridge offline — build gdext_bridge (tools/setup)"
		_conv_error.visible = true
		_clear_outputs()
		return

	_dpi_offline.visible = false
	_conv_offline.visible = false
	_dpi_start_btn.disabled = false
	_dpi_record_btn.disabled = false
	_copy_btn.disabled = false
	_dpi_cancel_btn.disabled = true
	_dpi_drift_bar.set_marker(DRIFT_LIMIT_PCT / DRIFT_FULL_SCALE_PCT, Tokens.TEXT_MUTED)

	var state: Dictionary = Ui.parse_dict(ic.call("dpi_state"))
	if state.is_empty():
		_dpi_idle_label.visible = true
		_dpi_idle_label.text = "Wizard idle. Press Start calibration to begin."
		_dpi_step_panel.visible = false
		_dpi_results_panel.visible = false
	else:
		_apply_dpi_state(state)

	_update_drift_bar(float(state.get("median_drift_pct", 0.0)) if not state.is_empty() else 0.0)
	_load_games()


# ===========================================================================
# Tab 1 — DPI Calibrator
# ===========================================================================

func _build_dpi_tab(root: VBoxContainer) -> void:
	_dpi_offline = Ui.banner(OFFLINE_TEXT, Tokens.WARN, "warning")
	_dpi_offline.visible = false
	root.add_child(_dpi_offline)

	# --- Setup card ---------------------------------------------------------
	var setup_card: PanelContainer = Ui.card()
	var setup_v: VBoxContainer = Ui.vbox(Tokens.SPACE_3)
	setup_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	setup_card.add_child(setup_v)
	setup_v.add_child(Ui.label("Ruler measurement", Tokens.TYPE_LG, Tokens.TEXT, true))

	var note: Label = Ui.label(
		"Physical-mouse checklist — 1. Lay a ruler flat on the mousepad and mark 0 cm and the end of each pass (10, 20 and 30 cm on the 3-pass ruler). 2. Click Start calibration. 3. Move the mouse in a straight line from the start mark to the end mark: click Start live capture to lock the pointer in this window and stroke the ruler (Esc stops the capture and fills the raw fields), or type the counts from your mouse software and how far you drifted sideways. 4. Press Space (or click Record pass) to lock the pass — repeat at 20 cm and 30 cm. Esc cancels the wizard. Passes that drift more than 3 % sideways raise a retry banner.",
		Tokens.TYPE_SM, Tokens.TEXT_MUTED, false
	)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	setup_v.add_child(note)

	var controls_row: HBoxContainer = Ui.hbox(Tokens.SPACE_4)
	controls_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	_dpi_nominal = SpinBox.new()
	_dpi_nominal.min_value = 100.0
	_dpi_nominal.max_value = 32000.0
	_dpi_nominal.step = 100.0
	_dpi_nominal.value = 800.0
	_dpi_nominal.custom_minimum_size = Vector2(160.0, 0.0)
	_dpi_nominal.tooltip_text = "The DPI value configured in your mouse software (100–32000)"
	controls_row.add_child(_field("Nominal mouse DPI", _dpi_nominal, []))

	_dpi_ruler = ToggleGroup.new()
	_dpi_ruler.name = "DpiRulerToggleGroup"
	_dpi_ruler.compact = true
	for i in range(RULER_LABELS.size()):
		_dpi_ruler.add_item(RULER_LABELS[i])
	_dpi_ruler.select(0)
	_dpi_ruler.tooltip_text = "Distances of the passes in the wizard. 3-pass (10 / 20 / 30 cm) is recommended."
	controls_row.add_child(_field("Ruler preset", _dpi_ruler, [_dpi_ruler]))
	controls_row.add_child(Ui.spacer())
	setup_v.add_child(controls_row)

	var action_row: HBoxContainer = Ui.hbox(Tokens.SPACE_3)
	_dpi_start_btn = Ui.button("Start calibration", true)
	_dpi_start_btn.pressed.connect(_on_dpi_start)
	action_row.add_child(_dpi_start_btn)
	_dpi_cancel_btn = Ui.ghost_button("Cancel")
	_dpi_cancel_btn.disabled = true
	_dpi_cancel_btn.pressed.connect(_on_dpi_cancel)
	action_row.add_child(_dpi_cancel_btn)
	setup_v.add_child(action_row)

	_dpi_idle_label = Ui.label("Wizard idle. Press Start calibration to begin.", Tokens.TYPE_SM, Tokens.TEXT_MUTED, false)
	_dpi_idle_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	setup_v.add_child(_dpi_idle_label)

	_dpi_error = Ui.label("", Tokens.TYPE_SM, Tokens.BAD, false)
	_dpi_error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_dpi_error.visible = false
	setup_v.add_child(_dpi_error)
	root.add_child(setup_card)

	# --- Drift meter card ---------------------------------------------------
	var drift_card: PanelContainer = Ui.card()
	var drift_v: VBoxContainer = Ui.vbox(Tokens.SPACE_2)
	drift_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	drift_card.add_child(drift_v)
	drift_v.add_child(Ui.label("Drift meter", Tokens.TYPE_MD, Tokens.TEXT, true))
	var drift_note: Label = Ui.label(
		"Straight-line drift of the last completed pass. Scale 0–10%; the tick marks the 3% retry threshold.",
		Tokens.TYPE_XS, Tokens.TEXT_MUTED, false
	)
	drift_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	drift_v.add_child(drift_note)
	_dpi_drift_bar = StatBar.new()
	_dpi_drift_bar.custom_minimum_size = Vector2(0.0, 44.0)
	_dpi_drift_bar.setup("Median lateral drift", 0.0, Tokens.GOOD)
	_dpi_drift_bar.set_value_text("0.00% (limit 3%)")
	_dpi_drift_bar.set_marker(DRIFT_LIMIT_PCT / DRIFT_FULL_SCALE_PCT, Tokens.TEXT_MUTED)
	drift_v.add_child(_dpi_drift_bar)

	# Step panel (visible only while a pass is pending)
	_dpi_step_panel = PanelContainer.new()
	var step_style: StyleBoxFlat = ThemeBuilder.panel_style(Tokens.SURFACE_2, Tokens.RADIUS_MD, Tokens.BORDER)
	step_style.content_margin_left = 14.0
	step_style.content_margin_right = 14.0
	step_style.content_margin_top = 14.0
	step_style.content_margin_bottom = 14.0
	_dpi_step_panel.add_theme_stylebox_override("panel", step_style)
	_dpi_step_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_dpi_step_panel.visible = false
	var step_v: VBoxContainer = Ui.vbox(Tokens.SPACE_3)
	step_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_dpi_step_panel.add_child(step_v)

	_dpi_message = Ui.label("", Tokens.TYPE_MD, Tokens.TEXT, true)
	_dpi_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	step_v.add_child(_dpi_message)
	_dpi_pass_label = Ui.label("", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	_dpi_pass_label.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_XS))
	step_v.add_child(_dpi_pass_label)

	# Live raw capture row: Start -> stroke along the ruler -> Esc stops, fills the fields below.
	var live_row: HBoxContainer = Ui.hbox(Tokens.SPACE_3)
	live_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_dpi_live_btn = Ui.button("Start live capture", false)
	_dpi_live_btn.tooltip_text = "Captures raw mouse counts while the mouse is captured in this window: stroke along the ruler, then press Esc to stop and fill the fields."
	_dpi_live_btn.pressed.connect(_on_dpi_live_pressed)
	live_row.add_child(_dpi_live_btn)
	_dpi_live_label = Ui.label(
		"Live capture idle — raw counts stay in this window (the OS pointer is locked).",
		Tokens.TYPE_XS, Tokens.TEXT_MUTED, false
	)
	_dpi_live_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_dpi_live_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_dpi_live_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	live_row.add_child(_dpi_live_label)
	step_v.add_child(live_row)

	var raw_caption: Label = Ui.label(
		"Raw-capture values — live capture fills them automatically; you can also type the raw counts from your mouse software's count readout (counts_x may be signed; abs(counts_x) drives the DPI math).",
		Tokens.TYPE_XS, Tokens.TEXT_MUTED, false
	)
	raw_caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	step_v.add_child(raw_caption)

	var inputs_row: HBoxContainer = Ui.hbox(Tokens.SPACE_3)
	inputs_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	_dpi_counts_x = LineEdit.new()
	_dpi_counts_x.placeholder_text = "e.g. 7350"
	_dpi_counts_x.tooltip_text = "Raw counts_x captured while moving from the start mark to the end mark"
	inputs_row.add_child(_field("counts_x (raw capture)", _dpi_counts_x, [_dpi_counts_x]))

	_dpi_counts_y = LineEdit.new()
	_dpi_counts_y.placeholder_text = "e.g. 14"
	_dpi_counts_y.tooltip_text = "Raw counts_y captured during the same stroke"
	inputs_row.add_child(_field("counts_y (raw capture)", _dpi_counts_y, [_dpi_counts_y]))

	_dpi_drift_in = LineEdit.new()
	_dpi_drift_in.placeholder_text = "e.g. 0.4"
	_dpi_drift_in.tooltip_text = "Lateral deviation from the straight start→end line in centimetres (absolute)"
	inputs_row.add_child(_field("lateral_drift_cm (raw capture)", _dpi_drift_in, [_dpi_drift_in]))
	step_v.add_child(inputs_row)

	var step_buttons: HBoxContainer = Ui.hbox(Tokens.SPACE_3)
	_dpi_record_btn = Ui.button("Record pass (Space)", true)
	_dpi_record_btn.tooltip_text = "Locks this pass: submits the raw counts above (keyboard shortcut: Space)"
	_dpi_record_btn.pressed.connect(_on_dpi_record)
	step_buttons.add_child(_dpi_record_btn)
	var step_cancel_btn: Button = Ui.ghost_button("Cancel (Esc)")
	step_cancel_btn.tooltip_text = "Abort the wizard and discard the passes recorded so far (keyboard shortcut: Esc)"
	step_cancel_btn.pressed.connect(_on_dpi_cancel)
	step_buttons.add_child(step_cancel_btn)
	step_v.add_child(step_buttons)

	_dpi_step_error = Ui.label("", Tokens.TYPE_XS, Tokens.BAD, false)
	_dpi_step_error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_dpi_step_error.visible = false
	step_v.add_child(_dpi_step_error)

	drift_v.add_child(_dpi_step_panel)
	root.add_child(drift_card)

	# --- Results card -------------------------------------------------------
	_dpi_results_panel = Ui.card()
	_dpi_results_panel.visible = false
	var res_v: VBoxContainer = Ui.vbox(Tokens.SPACE_3)
	res_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_dpi_results_panel.add_child(res_v)
	res_v.add_child(Ui.label("Results", Tokens.TYPE_LG, Tokens.TEXT, true))

	_dpi_retry_panel = Ui.banner(
		"Retry recommended — sideways (vertical) drift above 3 % or a rejected outlier pass. Press Start calibration and retry with a slower, straighter stroke along the ruler.",
		Tokens.BAD, "warning"
	)
	_dpi_retry_panel.visible = false
	res_v.add_child(_dpi_retry_panel)

	var res_grid := GridContainer.new()
	res_grid.columns = 2
	res_grid.add_theme_constant_override("h_separation", Tokens.SPACE_6)
	res_grid.add_theme_constant_override("v_separation", Tokens.SPACE_2)
	res_v.add_child(res_grid)
	_dpi_res_measured = _add_result_row(res_grid, "Measured DPI")
	_dpi_res_deviation = _add_result_row(res_grid, "Deviation")
	_dpi_res_mult = _add_result_row(res_grid, "Compensation multiplier")
	_dpi_res_drift = _add_result_row(res_grid, "Straight-line drift (median)")
	_dpi_res_passes = _add_result_row(res_grid, "Passes used / rejected")

	_dpi_res_message = Ui.label("", Tokens.TYPE_SM, Tokens.TEXT_MUTED, false)
	_dpi_res_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	res_v.add_child(_dpi_res_message)
	root.add_child(_dpi_results_panel)


func _add_result_row(grid: GridContainer, caption: String) -> Label:
	var cap: Label = Ui.label(caption, Tokens.TYPE_SM, Tokens.TEXT_MUTED, false)
	cap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(cap)
	var value: Label = Ui.label("—", Tokens.TYPE_MD, Tokens.TEXT, true)
	value.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_MD))
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(value)
	return value


func _rulers_distances(index: int) -> PackedFloat32Array:
	var result := PackedFloat32Array()
	var safe_index: int = clampi(index, 0, RULER_DISTANCES.size() - 1)
	var source: Array = RULER_DISTANCES[safe_index]
	for d in source:
		result.append(float(d))
	return result


func _on_dpi_start() -> void:
	_stop_dpi_capture(false)
	_set_error(_dpi_error, "")
	_set_error(_dpi_step_error, "")
	var ic: Node = _input_cal()
	if ic == null:
		_set_error(_dpi_error, OFFLINE_TEXT)
		return
	var nominal: float = float(_dpi_nominal.value)
	var distances: PackedFloat32Array = _rulers_distances(_dpi_ruler.selected)
	var state: Dictionary = Ui.parse_dict(ic.call("dpi_start", nominal, distances))
	if state.is_empty():
		_set_error(_dpi_error, "dpi_start() returned an invalid response.")
		return
	_clear_dpi_inputs()
	_apply_dpi_state(state)


func _on_dpi_record() -> void:
	_set_error(_dpi_error, "")
	_set_error(_dpi_step_error, "")
	var ic: Node = _input_cal()
	if ic == null:
		_set_error(_dpi_error, OFFLINE_TEXT)
		return
	var cx_text: String = _dpi_counts_x.text.strip_edges()
	var cy_text: String = _dpi_counts_y.text.strip_edges()
	var drift_text: String = _dpi_drift_in.text.strip_edges()
	if not cx_text.is_valid_float():
		_set_error(_dpi_step_error, "Enter raw counts_x as a number (e.g. 7350).")
		return
	if not cy_text.is_valid_float():
		_set_error(_dpi_step_error, "Enter raw counts_y as a number (e.g. 14).")
		return
	if not drift_text.is_valid_float():
		_set_error(_dpi_step_error, "Enter lateral_drift_cm as a number in centimetres (e.g. 0.4).")
		return
	var counts_x: float = cx_text.to_float()
	var counts_y: float = cy_text.to_float()
	var drift_cm: float = drift_text.to_float()
	if absf(counts_x) <= 0.0001:
		_set_error(_dpi_step_error, "counts_x must be non-zero — move the mouse along the ruler before recording the pass.")
		return
	if drift_cm < 0.0:
		_set_error(_dpi_step_error, "lateral_drift_cm cannot be negative (use the absolute deviation).")
		return
	var state: Dictionary = Ui.parse_dict(ic.call("dpi_submit_pass", counts_x, counts_y, drift_cm))
	if state.is_empty():
		_set_error(_dpi_step_error, "dpi_submit_pass() returned an invalid response.")
		return
	if not bool(state.get("done", false)):
		_clear_dpi_inputs()
	_apply_dpi_state(state)


func _on_dpi_cancel() -> void:
	_stop_dpi_capture(false)
	_set_error(_dpi_error, "")
	_set_error(_dpi_step_error, "")
	var ic: Node = _input_cal()
	if ic == null:
		_set_error(_dpi_error, OFFLINE_TEXT)
		return
	ic.call("dpi_cancel")
	_clear_dpi_inputs()
	var state: Dictionary = Ui.parse_dict(ic.call("dpi_state"))
	if state.is_empty():
		state = {"active": false, "done": false, "message": "Calibration cancelled."}
	_apply_dpi_state(state)
	if not bool(state.get("done", false)):
		_dpi_idle_label.visible = true
		_dpi_idle_label.text = "Calibration cancelled."


func _clear_dpi_inputs() -> void:
	if _dpi_counts_x != null:
		_dpi_counts_x.text = ""
	if _dpi_counts_y != null:
		_dpi_counts_y.text = ""
	if _dpi_drift_in != null:
		_dpi_drift_in.text = ""
	_cap_dx = 0.0
	_cap_dy = 0.0
	_cap_samples = 0
	_cap_span_us = 0
	_cap_peak_hz = 0.0
	_update_live_label()


func _update_drift_bar(drift_pct: float) -> void:
	if _dpi_drift_bar == null:
		return
	var safe: float = maxf(0.0, drift_pct)
	_dpi_drift_bar.set_marker(DRIFT_LIMIT_PCT / DRIFT_FULL_SCALE_PCT, Tokens.TEXT_MUTED)
	_dpi_drift_bar.color = Tokens.GOOD if safe <= DRIFT_LIMIT_PCT else Tokens.BAD
	_dpi_drift_bar.set_value(clampf(safe / DRIFT_FULL_SCALE_PCT, 0.0, 1.0))
	_dpi_drift_bar.set_value_text("%s (limit %s)" % [Ui.fmt_pct(safe, 2), Ui.fmt_pct(DRIFT_LIMIT_PCT, 0)])
	_dpi_drift_bar.queue_redraw()


func _apply_dpi_state(state: Dictionary) -> void:
	if state.is_empty():
		return
	_dpi_state = state
	var active: bool = bool(state.get("active", false))
	var done: bool = bool(state.get("done", false))
	if not active or done:
		_stop_dpi_capture(false)
	var message: String = str(state.get("message", ""))
	var drift_pct: float = maxf(0.0, float(state.get("median_drift_pct", 0.0)))

	if done:
		_dpi_idle_label.visible = false
		_dpi_step_panel.visible = false
		_dpi_results_panel.visible = true
		_dpi_cancel_btn.disabled = not active
		_set_error(_dpi_error, "")
		_set_error(_dpi_step_error, "")

		var measured: float = float(state.get("measured_dpi", 0.0))
		var deviation: float = float(state.get("deviation_pct", 0.0))
		var multiplier: float = float(state.get("compensation_multiplier", 1.0))
		var used: int = int(state.get("used_passes", 0))
		var rejected: int = int(state.get("rejected_passes", 0))
		_dpi_res_measured.text = "%s DPI" % Ui.fmt_num(measured, 1)
		_dpi_res_deviation.text = "%s" % Ui.fmt_pct(deviation, 2)
		_dpi_res_mult.text = "×%s" % Ui.fmt_num(multiplier, 4)
		_dpi_res_mult.tooltip_text = "Multiply pointer movement by this factor to compensate for the measured DPI."
		_dpi_res_drift.text = Ui.fmt_pct(drift_pct, 2)
		_dpi_res_passes.text = "%d used · %d rejected" % [used, rejected]
		_dpi_res_message.text = message
		_dpi_retry_panel.visible = bool(state.get("needs_retry", false))
		_update_drift_bar(drift_pct)
	elif active:
		_dpi_results_panel.visible = false
		_dpi_idle_label.visible = false
		_dpi_step_panel.visible = true
		_dpi_cancel_btn.disabled = false
		_set_error(_dpi_error, "")
		_set_error(_dpi_step_error, "")
		var pass_index: int = int(state.get("pass_index", 0))
		var total_passes: int = int(state.get("total_passes", 0))
		var distance_cm: float = float(state.get("distance_cm", 0.0))
		_dpi_message.text = message if not message.is_empty() else "Pass %d of %d — move the mouse exactly %s cm along the ruler." % [pass_index + 1, total_passes, Ui.fmt_num(distance_cm, 1)]
		_dpi_pass_label.text = "PASS %d OF %d  ·  DISTANCE %s CM  ·  NOMINAL %s DPI" % [pass_index + 1, total_passes, Ui.fmt_num(distance_cm, 1), Ui.fmt_num(float(state.get("nominal_dpi", _dpi_nominal.value)), 0)]
		_update_drift_bar(drift_pct)
	else:
		_dpi_step_panel.visible = false
		_dpi_results_panel.visible = false
		_dpi_idle_label.visible = true
		_dpi_idle_label.text = message if not message.is_empty() else "Wizard idle. Press Start calibration to begin."
		_dpi_cancel_btn.disabled = true


# ===========================================================================
# Tab 2 — Cross-Game Converter
# ===========================================================================

func _build_converter_tab(root: VBoxContainer) -> void:
	_conv_offline = Ui.banner(OFFLINE_TEXT, Tokens.WARN, "warning")
	_conv_offline.visible = false
	root.add_child(_conv_offline)

	_conv_error = Ui.label(OFFLINE_TEXT, Tokens.TYPE_SM, Tokens.BAD, false)
	_conv_error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_conv_error.visible = false
	root.add_child(_conv_error)

	# --- Inputs card --------------------------------------------------------
	var input_card: PanelContainer = Ui.card()
	var input_v: VBoxContainer = Ui.vbox(Tokens.SPACE_3)
	input_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	input_card.add_child(input_v)
	input_v.add_child(Ui.label("Sensitivity inputs", Tokens.TYPE_LG, Tokens.TEXT, true))

	var from_row: HBoxContainer = Ui.hbox(Tokens.SPACE_3)
	from_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_from_game = OptionButton.new()
	_from_game.custom_minimum_size = Vector2(220.0, 0.0)
	_from_game.item_selected.connect(_on_from_game_selected)
	from_row.add_child(_field("From game", _from_game, [_from_game]))

	_from_sens = SpinBox.new()
	_from_sens.min_value = 0.01
	_from_sens.max_value = 100.0
	_from_sens.step = 0.001
	_from_sens.value = 0.35
	_from_sens.custom_minimum_size = Vector2(130.0, 0.0)
	_from_sens.tooltip_text = "Sensitivity in the from-game's own unit"
	_from_sens.value_changed.connect(_on_value_changed)
	from_row.add_child(_field("From sensitivity", _from_sens, []))

	_dpi_spin = SpinBox.new()
	_dpi_spin.min_value = 100.0
	_dpi_spin.max_value = 32000.0
	_dpi_spin.step = 50.0
	_dpi_spin.value = 800.0
	_dpi_spin.custom_minimum_size = Vector2(130.0, 0.0)
	_dpi_spin.tooltip_text = "Mouse DPI (counts per inch)"
	_dpi_spin.value_changed.connect(_on_value_changed)
	from_row.add_child(_field("Mouse DPI", _dpi_spin, []))

	_from_scope = OptionButton.new()
	_from_scope.custom_minimum_size = Vector2(170.0, 0.0)
	_from_scope.tooltip_text = "Scope / zoom used for the yaw conversion (hipfire = 1.0×)"
	_from_scope.item_selected.connect(_on_scope_changed)
	from_row.add_child(_field("From scope", _from_scope, []))
	input_v.add_child(from_row)

	_lbl_provenance = Ui.label("", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	_lbl_provenance.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_lbl_provenance.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	input_v.add_child(_lbl_provenance)

	var to_row: HBoxContainer = Ui.hbox(Tokens.SPACE_3)
	to_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_to_game = OptionButton.new()
	_to_game.custom_minimum_size = Vector2(220.0, 0.0)
	_to_game.item_selected.connect(_on_to_game_selected)
	to_row.add_child(_field("To game", _to_game, [_to_game]))

	_to_scope = OptionButton.new()
	_to_scope.custom_minimum_size = Vector2(170.0, 0.0)
	_to_scope.tooltip_text = "Target scope / zoom for the converted sensitivity"
	_to_scope.item_selected.connect(_on_scope_changed)
	to_row.add_child(_field("To scope", _to_scope, []))
	to_row.add_child(Ui.spacer())
	input_v.add_child(to_row)
	root.add_child(input_card)

	# --- Output tiles card ----------------------------------------------------
	var out_card: PanelContainer = Ui.card()
	var out_v: VBoxContainer = Ui.vbox(Tokens.SPACE_3)
	out_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	out_card.add_child(out_v)
	out_v.add_child(Ui.label("Converted outputs", Tokens.TYPE_LG, Tokens.TEXT, true))
	var tiles: HBoxContainer = Ui.hbox(Tokens.SPACE_3)
	tiles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var keys: Array[String] = ["cm360", "in360", "edpi", "sens", "yaw"]
	var captions: Array[String] = ["cm/360°", "in/360°", "eDPI", "Converted sens", "Yaw / count"]
	for i in range(keys.size()):
		var tile: Dictionary = Ui.stat_tile(captions[i])
		var root_panel: PanelContainer = tile["root"] as PanelContainer
		tiles.add_child(root_panel)
		_outputs[keys[i]] = tile["value"]
	out_v.add_child(tiles)
	root.add_child(out_card)

	# --- FOV + ADS row ----------------------------------------------------------
	var fov_ads_row: HBoxContainer = Ui.hbox(Tokens.SPACE_4)
	fov_ads_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var fov_card: PanelContainer = Ui.card()
	fov_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var fov_v: VBoxContainer = Ui.vbox(Tokens.SPACE_3)
	fov_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fov_card.add_child(fov_v)
	fov_v.add_child(Ui.label("Field of view", Tokens.TYPE_MD, Tokens.TEXT, true))
	var fov_row: HBoxContainer = Ui.hbox(Tokens.SPACE_3)
	fov_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_fov_hfov = SpinBox.new()
	_fov_hfov.min_value = 40.0
	_fov_hfov.max_value = 140.0
	_fov_hfov.step = 0.1
	_fov_hfov.value = 103.0
	_fov_hfov.custom_minimum_size = Vector2(130.0, 0.0)
	_fov_hfov.tooltip_text = "Horizontal FOV at the aspect ratio selected below"
	_fov_hfov.value_changed.connect(_on_value_changed)
	fov_row.add_child(_field("HFOV (°)", _fov_hfov, [_fov_hfov]))
	_aspect = ToggleGroup.new()
	_aspect.name = "ConvertAspectToggleGroup"
	_aspect.compact = true
	for label in ASPECT_LABELS:
		_aspect.add_item(label, "Aspect / stretch used for the vertical-FOV readout: %s" % label)
	_aspect.select(0)
	_aspect.item_selected.connect(_on_value_changed)
	fov_row.add_child(_field("Aspect / stretch", _aspect, [_aspect]))
	fov_v.add_child(fov_row)
	_lbl_vfov = Ui.label("—", Tokens.TYPE_LG, Tokens.ACCENT_2, true)
	_lbl_vfov.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_LG))
	_lbl_vfov.tooltip_text = "Vertical FOV for the selected horizontal FOV and aspect ratio"
	fov_v.add_child(_lbl_vfov)
	fov_ads_row.add_child(fov_card)

	var ads_card: PanelContainer = Ui.card()
	ads_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var ads_v: VBoxContainer = Ui.vbox(Tokens.SPACE_3)
	ads_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ads_card.add_child(ads_v)
	ads_v.add_child(Ui.label("ADS matching", Tokens.TYPE_MD, Tokens.TEXT, true))
	_aim_mode = ToggleGroup.new()
	_aim_mode.name = "AimModeToggleGroup"
	_aim_mode.compact = true
	for label in AIM_LABELS:
		_aim_mode.add_item(label, "Monitor Distance Matching: %s" % label)
	_aim_mode.select(0)
	_aim_mode.tooltip_text = "Monitor Distance Matching percentage. 360° matching means ADS keeps the same cm/360 as hipfire."
	_aim_mode.item_selected.connect(_on_value_changed)
	ads_v.add_child(_field("Aim mode (MDM)", _aim_mode, [_aim_mode]))
	_lbl_ads_mult = Ui.label("—", Tokens.TYPE_LG, Tokens.ACCENT_2, true)
	_lbl_ads_mult.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_LG))
	_lbl_ads_mult.tooltip_text = "ADS sensitivity multiplier relative to hipfire for the selected to-scope zoom"
	ads_v.add_child(_lbl_ads_mult)
	var ads_note: Label = Ui.label("ADS multiplier is applied to the converted sensitivity for the selected to-scope zoom.", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	ads_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ads_v.add_child(ads_note)
	fov_ads_row.add_child(ads_card)
	root.add_child(fov_ads_row)

	# --- Export card -------------------------------------------------------------
	var export_card: PanelContainer = Ui.card()
	var export_v: VBoxContainer = Ui.vbox(Tokens.SPACE_2)
	export_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	export_card.add_child(export_v)
	export_v.add_child(Ui.label("Export config", Tokens.TYPE_MD, Tokens.TEXT, true))
	_export_label = Ui.label("Export label", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	_export_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	export_v.add_child(_export_label)
	_export_text = TextEdit.new()
	_export_text.editable = false
	_export_text.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_export_text.custom_minimum_size = Vector2(0.0, 92.0)
	_export_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_export_text.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_SM))
	_export_text.add_theme_font_size_override("font_size", Tokens.TYPE_SM)
	_export_text.add_theme_color_override("font_color", Tokens.TEXT)
	_export_text.add_theme_color_override("font_readonly_color", Tokens.TEXT)
	var te_normal: StyleBoxFlat = ThemeBuilder.panel_style(Tokens.SURFACE_1, Tokens.RADIUS_MD, Tokens.BORDER)
	te_normal.content_margin_left = 10.0
	te_normal.content_margin_right = 10.0
	te_normal.content_margin_top = 8.0
	te_normal.content_margin_bottom = 8.0
	var te_focus: StyleBoxFlat = ThemeBuilder.panel_style(Tokens.SURFACE_1, Tokens.RADIUS_MD, Tokens.ACCENT)
	te_focus.content_margin_left = 10.0
	te_focus.content_margin_right = 10.0
	te_focus.content_margin_top = 8.0
	te_focus.content_margin_bottom = 8.0
	_export_text.add_theme_stylebox_override("normal", te_normal)
	_export_text.add_theme_stylebox_override("read_only", te_normal)
	_export_text.add_theme_stylebox_override("focus", te_focus)
	export_v.add_child(_export_text)

	var copy_row: HBoxContainer = Ui.hbox(Tokens.SPACE_3)
	_copy_btn = Ui.button("Copy", false)
	_copy_btn.tooltip_text = "Copy the export text to the clipboard"
	_copy_btn.pressed.connect(_on_copy_pressed)
	copy_row.add_child(_copy_btn)
	_aim_btn = Ui.ghost_button("Use as aim profile")
	_aim_btn.tooltip_text = "Save the From game, sensitivity and DPI as the aim model for the 3-D drills (written to [aim] in user://settings.cfg)."
	_aim_btn.pressed.connect(_on_use_as_aim_pressed)
	copy_row.add_child(_aim_btn)
	_lbl_copy_status = Ui.label("", Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	_lbl_copy_status.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	copy_row.add_child(_lbl_copy_status)
	export_v.add_child(copy_row)
	root.add_child(export_card)


func _load_games() -> void:
	var ic: Node = _input_cal()
	if ic == null:
		return
	var data: Dictionary = Ui.parse_dict(ic.call("list_games"))
	var games_value: Variant = data.get("games", [])
	if not (games_value is Array):
		_set_error(_conv_error, "list_games() returned invalid data.")
		return
	_games = games_value as Array
	_syncing = true
	_from_game.clear()
	_to_game.clear()
	for entry in _games:
		if not (entry is Dictionary):
			continue
		var g: Dictionary = entry
		var display_name: String = str(g.get("name", g.get("id", "Game")))
		_from_game.add_item(display_name)
		_to_game.add_item(display_name)
	var count: int = _from_game.item_count
	if count == 0:
		_syncing = false
		_set_error(_conv_error, "list_games() returned no games.")
		return
	var from_index: int = 0
	var to_index: int = 1 if count > 1 else 0
	# Prefer VALORANT -> CS2 when present, otherwise first two entries.
	var valorant_index: int = _game_index("valorant")
	var cs2_index: int = _game_index("cs2")
	if valorant_index >= 0:
		from_index = valorant_index
	if cs2_index >= 0 and cs2_index != from_index:
		to_index = cs2_index
	_from_game.select(from_index)
	_to_game.select(to_index)
	_populate_scopes(_from_scope, _from_scopes, from_index)
	_populate_scopes(_to_scope, _to_scopes, to_index)
	_sync_sens_range()
	_sync_fov_default()
	_syncing = false
	_set_error(_conv_error, "")
	_recompute()


func _game_index(game_id: String) -> int:
	for i in range(_games.size()):
		if not (_games[i] is Dictionary):
			continue
		var g: Dictionary = _games[i]
		if str(g.get("id", "")) == game_id:
			return i
	return -1


func _game_at(index: int) -> Dictionary:
	if index < 0 or index >= _games.size():
		return {}
	if not (_games[index] is Dictionary):
		return {}
	return _games[index] as Dictionary


func _scopes_of(game: Dictionary) -> Array:
	var scopes_value: Variant = game.get("scopes", [])
	if scopes_value is Array and not (scopes_value as Array).is_empty():
		return scopes_value as Array
	return [{"id": "hip", "label": "Hipfire", "zoom": 1.0}]


func _populate_scopes(option: OptionButton, cache: Array, game_index: int) -> void:
	cache.clear()
	option.clear()
	var game: Dictionary = _game_at(game_index)
	var scopes: Array = _scopes_of(game)
	var first_index: int = 0
	for i in range(scopes.size()):
		if not (scopes[i] is Dictionary):
			continue
		var sc: Dictionary = scopes[i]
		cache.append(sc)
		var zoom: float = float(sc.get("zoom", 1.0))
		var sc_label: String = str(sc.get("label", sc.get("id", "Scope")))
		option.add_item("%s  (%.2f×)" % [sc_label, zoom])
		if str(sc.get("id", "")) == "hip" and first_index == 0:
			first_index = option.item_count - 1
	if option.item_count > 0:
		option.select(clampi(first_index, 0, option.item_count - 1))


func _scope_at(option: OptionButton, cache: Array) -> Dictionary:
	var idx: int = option.selected if option != null else 0
	if idx < 0 or idx >= cache.size():
		return {"id": "hip", "label": "Hipfire", "zoom": 1.0}
	if not (cache[idx] is Dictionary):
		return {"id": "hip", "label": "Hipfire", "zoom": 1.0}
	return cache[idx] as Dictionary


func _scope_zoom(option: OptionButton, cache: Array) -> float:
	var sc: Dictionary = _scope_at(option, cache)
	return maxf(0.01, float(sc.get("zoom", 1.0)))


func _sync_sens_range() -> void:
	var game: Dictionary = _game_at(_from_game.selected)
	var lo: float = float(game.get("sens_min", 0.01))
	var hi: float = float(game.get("sens_max", 100.0))
	if hi <= lo:
		hi = lo + 1.0
	var unit: String = str(game.get("sens_unit", "decimal"))
	var step: float = 0.001
	if unit == "percent":
		step = 0.1
	elif unit == "legacy_0_1":
		step = 0.01
	elif unit == "m_yaw":
		step = 0.001
	var current: float = float(_from_sens.value)
	var target: float = clampf(current, lo, hi)
	_from_sens.min_value = lo
	_from_sens.max_value = hi
	_from_sens.step = step
	_from_sens.value = target
	_from_sens.tooltip_text = "Sensitivity in %s units (%s … %s)" % [str(game.get("name", "the from-game")), Ui.fmt_num(lo, 3), Ui.fmt_num(hi, 3)]


func _sync_fov_default() -> void:
	var game: Dictionary = _game_at(_from_game.selected)
	var hip_hfov: float = float(game.get("hip_hfov_deg", 103.0))
	if hip_hfov > 0.0:
		_fov_hfov.value = clampf(hip_hfov, _fov_hfov.min_value, _fov_hfov.max_value)

	# Confidence + provenance for the from-game
	var conf: String = str(game.get("yaw_confidence", "unknown"))
	var note: String = str(game.get("source_note", ""))
	var conf_color: Color = Tokens.TEXT_MUTED
	if conf == "confirmed":
		conf_color = Tokens.GOOD
	elif conf == "community":
		conf_color = Tokens.ACCENT_2
	elif conf == "approximate":
		conf_color = Tokens.WARN
	_lbl_provenance.text = "Yaw confidence: %s%s" % [conf.to_upper(), ("  ·  " + note) if not note.is_empty() else ""]
	_lbl_provenance.add_theme_color_override("font_color", conf_color)
	_lbl_provenance.tooltip_text = note


func _on_from_game_selected(index: int) -> void:
	if _syncing:
		return
	_syncing = true
	_populate_scopes(_from_scope, _from_scopes, index)
	_sync_sens_range()
	_sync_fov_default()
	_syncing = false
	_lbl_copy_status.text = ""
	_recompute()


func _on_to_game_selected(index: int) -> void:
	if _syncing:
		return
	_syncing = true
	_populate_scopes(_to_scope, _to_scopes, index)
	_syncing = false
	_lbl_copy_status.text = ""
	_recompute()


func _on_scope_changed(_index: int) -> void:
	if _syncing:
		return
	_lbl_copy_status.text = ""
	_recompute()


func _on_value_changed(_value: float) -> void:
	if _syncing:
		return
	_lbl_copy_status.text = ""
	_recompute()


func _set_output(key: String, text: String) -> void:
	if _outputs.has(key) and _outputs[key] != null:
		var l: Label = _outputs[key] as Label
		l.text = text


func _clear_outputs() -> void:
	for key in ["cm360", "in360", "edpi", "sens", "yaw"]:
		_set_output(key, "—")
	if _lbl_vfov != null:
		_lbl_vfov.text = "—"
	if _lbl_ads_mult != null:
		_lbl_ads_mult.text = "—"
	if _export_text != null:
		_export_text.text = ""
	if _export_label != null:
		_export_label.text = "Export unavailable."
	_export_raw = {}


func _recompute() -> void:
	if _from_game == null or _from_game.item_count == 0:
		return
	var ic: Node = _input_cal()
	if ic == null:
		_set_error(_conv_error, OFFLINE_TEXT)
		_clear_outputs()
		return
	var from_game: Dictionary = _game_at(_from_game.selected)
	var to_game: Dictionary = _game_at(_to_game.selected)
	if from_game.is_empty() or to_game.is_empty():
		return
	var from_id: String = str(from_game.get("id", ""))
	var to_id: String = str(to_game.get("id", ""))
	if from_id.is_empty() or to_id.is_empty():
		return
	var sens: float = float(_from_sens.value)
	var dpi: float = float(_dpi_spin.value)
	var from_zoom: float = _scope_zoom(_from_scope, _from_scopes)
	var to_zoom: float = _scope_zoom(_to_scope, _to_scopes)

	# Converted sensitivity: from sensitivity at from-zoom -> to-game sensitivity at to-zoom.
	var converted: float = sens
	var err_text: String = ""
	var converted_value: Variant = ic.call("convert_sens", from_id, sens, to_id)
	if typeof(converted_value) == TYPE_FLOAT or typeof(converted_value) == TYPE_INT:
		converted = float(converted_value) * (to_zoom / from_zoom)
	else:
		err_text = "convert_sens() returned an invalid value."
	_set_output("sens", Ui.fmt_num(converted, 3) if err_text.is_empty() else "—")

	# cm/360, in/360, eDPI, yaw from the from-game at the from-scope.
	var c360: Dictionary = Ui.parse_dict(ic.call("to_cm360", from_id, sens, dpi, from_zoom))
	if not c360.is_empty():
		_set_output("cm360", "%s cm" % Ui.fmt_num(float(c360.get("cm360", 0.0)), 2))
		_set_output("in360", "%s in" % Ui.fmt_num(float(c360.get("in360", 0.0)), 2))
		_set_output("edpi", Ui.fmt_num(float(c360.get("edpi", 0.0)), 0))
		_set_output("yaw", "%s°" % Ui.fmt_num(float(c360.get("yaw_deg", 0.0)), 4))
	else:
		_set_output("cm360", "—")
		_set_output("in360", "—")
		_set_output("edpi", "—")
		_set_output("yaw", "—")
		if err_text.is_empty():
			err_text = "to_cm360() returned an invalid response."

	# FOV block.
	var aspect_values: Array = ASPECT_VALUES[clampi(_aspect.selected, 0, ASPECT_VALUES.size() - 1)]
	var aw: float = float(aspect_values[0])
	var ah: float = float(aspect_values[1])
	var hfov: float = float(_fov_hfov.value)
	var vfov_value: Variant = ic.call("fov_vfov", hfov, aw, ah)
	if typeof(vfov_value) == TYPE_FLOAT or typeof(vfov_value) == TYPE_INT:
		var vfov: float = float(vfov_value)
		_lbl_vfov.text = "VFOV %s°  ·  HFOV %s°  @ %s" % [Ui.fmt_num(vfov, 2), Ui.fmt_num(hfov, 1), ASPECT_LABELS[clampi(_aspect.selected, 0, ASPECT_LABELS.size() - 1)]]
	else:
		_lbl_vfov.text = "—"

	# ADS block (MDM relative to the from-game hipfire FOV, for the to-scope zoom).
	var mdm: float = AIM_MDM[clampi(_aim_mode.selected, 0, AIM_MDM.size() - 1)]
	var hip_hfov: float = float(from_game.get("hip_hfov_deg", hfov))
	var ads_value: Variant = ic.call("ads_multiplier", hip_hfov, to_zoom, mdm)
	if typeof(ads_value) == TYPE_FLOAT or typeof(ads_value) == TYPE_INT:
		_lbl_ads_mult.text = "ADS ×%s  ·  %s" % [Ui.fmt_num(float(ads_value), 3), AIM_LABELS[clampi(_aim_mode.selected, 0, AIM_LABELS.size() - 1)]]
	else:
		_lbl_ads_mult.text = "—"

	# Export block (use the selected to-scope zoom for the ads multiplier).
	_export_raw = Ui.parse_dict(ic.call("export_config", to_id, converted, dpi, to_zoom, mdm, hip_hfov))
	if not _export_raw.is_empty():
		_export_text.text = str(_export_raw.get("text", ""))
		var export_name: String = str(_export_raw.get("label", ""))
		if export_name.is_empty():
			export_name = str(to_game.get("export_label", "Export"))
		_export_label.text = "%s — %s · %s DPI · scope zoom %.2f× · MDM %s" % [
			export_name, str(to_game.get("name", to_id)), Ui.fmt_num(float(_export_raw.get("dpi", dpi)), 0), to_zoom, Ui.fmt_num(mdm, 2)
		]
		_export_text.placeholder_text = ""
		if err_text.is_empty() and str(_export_raw.get("text", "")).is_empty():
			err_text = "export_config() returned an empty template."
	else:
		_export_text.text = ""
		_export_label.text = "Export unavailable."
		if err_text.is_empty():
			err_text = "export_config() returned an invalid response."
	_set_error(_conv_error, err_text)


func _on_copy_pressed() -> void:
	if _export_text == null:
		return
	var text: String = _export_text.text
	if text.is_empty():
		_lbl_copy_status.text = "Nothing to copy yet."
		return
	DisplayServer.clipboard_set(text)
	_lbl_copy_status.text = "Copied to clipboard."


## Write the From-game / sensitivity / DPI inputs to `[aim]` in user://settings.cfg. main.gd
## turns that into the camera aim model (`to_cm360(game_id, sens, dpi, 1.0).deg_per_count`)
## from the next drill start on. Other sections of the file are preserved.
func _on_use_as_aim_pressed() -> void:
	if _from_game == null or _from_game.item_count == 0:
		_lbl_copy_status.text = "Pick a From game first."
		return
	var from_game: Dictionary = _game_at(_from_game.selected)
	var game_id: String = str(from_game.get("id", ""))
	if game_id.is_empty():
		_lbl_copy_status.text = "Pick a From game first."
		return
	var sens: float = float(_from_sens.value)
	var dpi: float = float(_dpi_spin.value)
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	cfg.set_value("aim", "game_id", game_id)
	cfg.set_value("aim", "sens", sens)
	cfg.set_value("aim", "dpi", dpi)
	var err: int = cfg.save(SETTINGS_PATH)
	if err != OK:
		_lbl_copy_status.text = "Could not write %s (error %d)." % [SETTINGS_PATH, err]
		return
	var dpc_text: String = "—"
	var ic: Node = _input_cal()
	if ic != null:
		var info: Dictionary = Ui.parse_dict(ic.call("to_cm360", game_id, sens, dpi, 1.0))
		if info.has("deg_per_count"):
			dpc_text = "%s°/count" % Ui.fmt_num(float(info.get("deg_per_count", 0.0)), 4)
	_lbl_copy_status.text = "Aim profile saved: %s · sens %s @ %s DPI → %s. Applies on the next drill start." % [
		str(from_game.get("name", game_id)), Ui.fmt_num(sens, 3), Ui.fmt_num(dpi, 0), dpc_text
	]
