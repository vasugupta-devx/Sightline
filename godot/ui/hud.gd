class_name OTLHud
extends Control
## In-drill heads-up display. Pure Control drawn in `_draw()` plus Labels created in code.
##
## Bind with [method bind] after `Services.runner.configure(...)` or whenever a drill
## starts. Every frame it reads `runner.call("get_snapshot")` — a PackedFloat32Array of
## 46 floats (indices documented in docs/bridge_layout.md) — and caches
## `get_drill_meta()` until `current_drill_id()` changes. A null/unbound runner simply
## renders nothing (the HUD stays mouse-transparent).

const Tokens = preload("res://ui/theme/tokens.gd")
const Ui = preload("res://ui/ui_utils.gd")

# --- get_snapshot() indices (docs/bridge_layout.md, length 46) -------------
const SNAPSHOT_LEN := 46
const IDX_TIME_REMAINING_MS := 2
const IDX_FINISHED := 3
const IDX_SCORE := 4
const IDX_SHOTS_FIRED := 5
const IDX_SHOTS_HIT := 6
const IDX_COMBO := 10
const IDX_SPEED_GATE_OK := 18
const IDX_SPREAD_DEG := 20
const IDX_AMMO := 22
const IDX_AMMO_RESERVE := 23
const IDX_RELOADING := 24
const IDX_RECOIL_PITCH_DEG := 25
const IDX_RECOIL_YAW_DEG := 26
const IDX_RECOIL_RESET := 27
const IDX_RESET_TIMING_MS := 28
const IDX_RESET_READY_MS := 29
const IDX_RESET_WINDOW_OK := 30
const IDX_TAP_CADENCE_RPM := 31
const IDX_LAST_HIT_HEAD := 33
const IDX_LAST_REACTION_MS := 34
const IDX_LAST_DAMAGE := 35
const IDX_ON_TARGET := 36
const IDX_SUB_ROUND := 37
const IDX_SUB_ROUNDS_TOTAL := 38
const IDX_HAS_CUE := 39
const IDX_CUE_AZIMUTH_DEG := 40
const IDX_FLASHED := 42
# v0.4.0: magazine cap (0 = bottomless) + per-shot pellet readout
const IDX_MAG_CAP := 43
const IDX_PELLETS_LAST := 44
const IDX_PELLET_HITS_LAST := 45

const MISS_FLASH_MS := 80
const HIT_MARKER_MS := 120
const CROSSHAIR_LENGTH_PX := 7.0
const CROSSHAIR_THICKNESS_PX := 2.0
# Drill #21 recoil-reset feedback: after each shot a small ring around the crosshair fills as
# the recoil settles; RECOIL_PROMPT_MS keeps it on screen long enough to read.
const RECOIL_PROMPT_MS := 900
const RECOIL_DONE_THRESHOLD := 0.97
const RECOIL_RING_RADIUS := 34.0
# In-drill weapon selector: a compact bar above the strafe-gate pill (bottom centre) plus a
# transient picker list shown for WEAPON_PICKER_MS after a switch (mouse wheel cycles).
const WEAPON_PICKER_MS := 1600
const WEAPON_PICKER_FADE_MS := 300
const WEAPON_PICKER_RADIUS := 4
const WEAPON_BAR_W := 360.0
const WEAPON_BAR_H := 40.0
const WEAPON_BAR_GAP := 8.0
const WEAPON_PICKER_ROW_H := 22.0
# Searchable weapon picker (B): centred overlay listing the filtered catalogue.
const PICKER_W := 430.0
const PICKER_ROW_H := 24.0
const PICKER_MAX_ROWS := 8
# Per-shot shotgun readout under the crosshair ("8/12 pellets — 148 dmg").
const PELLET_READOUT_MS := 700
const PELLET_READOUT_FADE_MS := 180
# Per-pellet impact markers around the crosshair (degrees of spread -> pixels, clamped).
const PELLET_MARK_PX_PER_DEG := 5.0
const PELLET_MARK_MAX_PX := 150.0
const SHOT_TICK_MS := 160
# Recoil ghost overlay (G / Settings): the weapon's deterministic pattern drawn beside the
# crosshair in degrees -> pixels, with a live ring where the view's recoil offset sits now.
const GHOST_PX_PER_DEG := 8.0
const GHOST_OFFSET := Vector2(170.0, 10.0)
# Rhythm cues: short, peripheral pulses (rising edges only) that make counter-strafe
# timing, clean recoil resets and combo streaks readable without looking away from the
# target: strafe-gate pill pop + ring, clean-reset ring around the crosshair, combo label pop.
const GATE_PULSE_MS := 220
const RESET_PULSE_MS := 260
const COMBO_PULSE_MS := 240
const RESET_PULSE_R0 := 24.0
const RESET_PULSE_R1 := 46.0

# Live crosshair style (Settings → crosshair_changed → main.gd → set_crosshair()).
var _ch_length: float = CROSSHAIR_LENGTH_PX
var _ch_gap: float = 0.0
var _ch_thickness: float = CROSSHAIR_THICKNESS_PX
var _ch_dot: bool = true
var _ch_color: Color = Tokens.HUD_TEXT
var _ch_outline: bool = true

var _runner: Node = null
var _snapshot: PackedFloat32Array = PackedFloat32Array()
var _has_snapshot: bool = false
var _meta: Dictionary = {}
var _meta_drill_id: String = ""
var _drill_number: int = 0

var _prev_fired: float = -1.0
var _prev_hit: float = -1.0
var _now_ms: int = 0
var _miss_flash_until_ms: int = 0
var _hit_marker_until_ms: int = 0
var _hit_marker_head: bool = false
var _recoil_prompt_until_ms: int = 0
var _recoil_reset_val: float = 1.0
var _reset_ready_ms: float = 0.0
var _reset_window_ok: bool = false
var _prev_speed_gate_ok: bool = false
var _prev_reset_window_ok: bool = false
var _prev_combo: int = 0
var _pulse_gate_until_ms: int = 0
var _pulse_reset_until_ms: int = 0
var _pulse_combo_until_ms: int = 0

# Weapon bar state: catalogue from list_weapons(), current weapon id, picker deadline.
var _weapons: Array = []
var _weapon_id: String = ""
var _weapon_picker_until_ms: int = 0
# Bottomless HUD rhythm + per-shot pellet readout state.
var _last_shot_ms: int = -100000
var _pellet_show_until_ms: int = 0
var _pellet_text: String = ""
var _pellet_marks: Array = []
# Recoil ghost overlay (off by default; toggled by Settings or G mid-drill).
var _recoil_ghost: bool = false
# Searchable in-drill weapon picker (B).
var _picker_open: bool = false
var _picker_filter: String = ""
var _picker_matches: Array = []
var _picker_highlight: int = 0

# Cached styleboxes: built once in _ready so _draw never allocates.
var _sb_pill_ok: StyleBoxFlat = null
var _sb_pill_bad: StyleBoxFlat = null
var _sb_pulse_ring: StyleBoxFlat = null
var _sb_panel: StyleBoxFlat = null
var _sb_meter_bg: StyleBoxFlat = null
var _sb_meter_good: StyleBoxFlat = null
var _sb_meter_warn: StyleBoxFlat = null
var _sb_meter_recoil: StyleBoxFlat = null
var _sb_row_hi: StyleBoxFlat = null

var _lbl_timer: Label = null
var _lbl_title: Label = null
var _lbl_preset: Label = null
var _lbl_score: Label = null
var _lbl_combo: Label = null
var _lbl_ammo: Label = null
var _lbl_reloading: Label = null
var _lbl_accuracy: Label = null
var _lbl_reaction: Label = null
var _flash_rect: ColorRect = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_now_ms = Time.get_ticks_msec()
	_build_styles()
	_create_labels()
	set_process(true)
	queue_redraw()


func _build_styles() -> void:
	_sb_pill_ok = _make_pill_style(Tokens.HUD_GOOD)
	_sb_pill_bad = _make_pill_style(Tokens.HUD_BAD)
	# Outline-only ring used by the strafe-gate tick (border color set per frame, no alloc).
	_sb_pulse_ring = StyleBoxFlat.new()
	_sb_pulse_ring.bg_color = Color(0.0, 0.0, 0.0, 0.0)
	_sb_pulse_ring.set_border_width_all(2)
	_sb_pulse_ring.set_corner_radius_all(13)
	_sb_pulse_ring.corner_detail = 8
	_sb_pulse_ring.anti_aliasing = true
	_sb_panel = StyleBoxFlat.new()
	_sb_panel.bg_color = Tokens.with_alpha(Tokens.HUD_SURFACE_1, 0.88)
	_sb_panel.border_color = Tokens.with_alpha(Tokens.HUD_ACCENT, 0.5)
	_sb_panel.set_border_width_all(1)
	_sb_panel.set_corner_radius_all(Tokens.RADIUS_LG)
	_sb_panel.corner_detail = 6
	_sb_panel.anti_aliasing = true
	_sb_meter_bg = _meter_style(Tokens.HUD_SURFACE_3)
	_sb_meter_good = _meter_style(Tokens.HUD_GOOD)
	_sb_meter_warn = _meter_style(Tokens.HUD_WARN)
	_sb_meter_recoil = _meter_style(Tokens.HUD_ACCENT_2)
	_sb_row_hi = StyleBoxFlat.new()
	_sb_row_hi.bg_color = Tokens.with_alpha(Tokens.HUD_ACCENT, 0.18)
	_sb_row_hi.set_corner_radius_all(6)
	_sb_row_hi.corner_detail = 6
	_sb_row_hi.anti_aliasing = true


func _make_pill_style(fill: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.set_corner_radius_all(13)
	sb.corner_detail = 8
	sb.anti_aliasing = true
	return sb


## Attach a DrillRunnerNode (or null to detach). Safe to call repeatedly.
func bind(runner: Node) -> void:
	_runner = runner
	_snapshot = PackedFloat32Array()
	_has_snapshot = false
	_meta = {}
	_meta_drill_id = ""
	_drill_number = 0
	_prev_fired = -1.0
	_prev_hit = -1.0
	_miss_flash_until_ms = 0
	_hit_marker_until_ms = 0
	_hit_marker_head = false
	_recoil_prompt_until_ms = 0
	_recoil_reset_val = 1.0
	_reset_ready_ms = 0.0
	_reset_window_ok = false
	_prev_speed_gate_ok = false
	_prev_reset_window_ok = false
	_prev_combo = 0
	_pulse_gate_until_ms = 0
	_pulse_reset_until_ms = 0
	_pulse_combo_until_ms = 0
	if _lbl_combo != null:
		_lbl_combo.scale = Vector2.ONE
		_lbl_combo.add_theme_color_override("font_color", Tokens.HUD_TEXT_MUTED)
	_weapons = []
	_weapon_id = ""
	_weapon_picker_until_ms = 0
	_last_shot_ms = -100000
	_pellet_show_until_ms = 0
	_pellet_text = ""
	_pellet_marks = []
	_picker_open = false
	_picker_filter = ""
	_picker_matches = []
	_picker_highlight = 0
	_load_weapons()
	_set_labels_visible(false)
	if _flash_rect != null:
		_flash_rect.visible = false
	queue_redraw()


## Cache the weapon catalogue (list_weapons) for the in-drill weapon bar.
func _load_weapons() -> void:
	_weapons = []
	if _runner == null or not is_instance_valid(_runner) or not _runner.has_method("list_weapons"):
		return
	var payload: Dictionary = Ui.parse_dict(_runner.call("list_weapons"))
	var raw: Variant = payload.get("weapons", [])
	if raw is Array:
		for entry in raw:
			if entry is Dictionary:
				_weapons.append(entry)


## Switch the weapon shown in the HUD bar (main calls this after a live swap). Flashes the
## picker list for a moment so the new loadout is readable mid-drill.
func set_weapon(weapon_id: String) -> void:
	var id: String = weapon_id.strip_edges()
	if id.is_empty() or id == _weapon_id:
		return
	_weapon_id = id
	_weapon_picker_until_ms = _now_ms + WEAPON_PICKER_MS
	_pellet_show_until_ms = 0
	_pellet_text = ""
	_pellet_marks = []
	queue_redraw()


## Enable or disable the recoil ghost overlay (Settings toggle or G key).
func set_recoil_ghost(enabled: bool) -> void:
	_recoil_ghost = enabled
	queue_redraw()


## G key: flip the recoil ghost overlay and return the new state.
func toggle_recoil_ghost() -> bool:
	_recoil_ghost = not _recoil_ghost
	queue_redraw()
	return _recoil_ghost


func recoil_ghost_enabled() -> bool:
	return _recoil_ghost


# ---------------------------------------------------------------------------
# Searchable weapon picker (B): type to filter the catalogue, Up/Down to move,
# Enter to equip, Esc or B to close. main.gd forwards keys and applies the choice.
# ---------------------------------------------------------------------------

func is_weapon_picker_open() -> bool:
	return _picker_open


func toggle_weapon_picker() -> void:
	if _picker_open:
		close_weapon_picker()
	else:
		open_weapon_picker()


func open_weapon_picker() -> void:
	if _weapons.is_empty():
		_load_weapons()
	_picker_open = true
	_picker_filter = ""
	_refresh_picker_matches()
	_picker_highlight = 0
	var cur: int = _weapon_index(_weapon_id)
	if cur >= 0:
		var at: int = _picker_matches.find(cur)
		if at >= 0:
			_picker_highlight = at
	queue_redraw()


func close_weapon_picker() -> void:
	_picker_open = false
	_picker_filter = ""
	_picker_matches = []
	_picker_highlight = 0
	queue_redraw()


## Weapon id under the picker highlight ("" when nothing matches).
func weapon_picker_selected() -> String:
	if _picker_highlight < 0 or _picker_highlight >= _picker_matches.size():
		return ""
	var wi: int = int(_picker_matches[_picker_highlight])
	if wi < 0 or wi >= _weapons.size():
		return ""
	return str((_weapons[wi] as Dictionary).get("id", ""))


## Handle one key while the picker is open. Returns 0 = still open, 1 = apply (Enter on a
## highlighted match), 2 = closed (Esc / B).
func weapon_picker_key(keycode: int, unicode: int) -> int:
	if not _picker_open:
		return 2
	if keycode == KEY_ESCAPE or keycode == KEY_B:
		close_weapon_picker()
		return 2
	if keycode == KEY_ENTER or keycode == KEY_KP_ENTER:
		if _picker_matches.is_empty():
			return 0
		return 1
	if keycode == KEY_UP:
		_move_picker_highlight(-1)
		return 0
	if keycode == KEY_DOWN:
		_move_picker_highlight(1)
		return 0
	if keycode == KEY_BACKSPACE:
		if not _picker_filter.is_empty():
			_picker_filter = _picker_filter.substr(0, _picker_filter.length() - 1)
			_refresh_picker_matches()
			_picker_highlight = 0
		return 0
	if unicode >= 33 and unicode <= 126:
		_picker_filter += char(unicode).to_lower()
		_refresh_picker_matches()
		_picker_highlight = 0
		return 0
	return 0


func _move_picker_highlight(step: int) -> void:
	if _picker_matches.is_empty():
		_picker_highlight = 0
	else:
		_picker_highlight = posmod(_picker_highlight + step, _picker_matches.size())
	queue_redraw()


## Recompute the filtered index list: case-insensitive substring match on the weapon name,
## id, class, archetype, game_ref and fire mode. An empty filter lists the whole catalogue.
func _refresh_picker_matches() -> void:
	_picker_matches = []
	var needle: String = _picker_filter.strip_edges().to_lower()
	for i in range(_weapons.size()):
		var wd: Dictionary = _weapons[i] as Dictionary
		if needle.is_empty():
			_picker_matches.append(i)
			continue
		var hay: String = "%s %s %s %s %s %s" % [
			str(wd.get("name", "")), str(wd.get("id", "")), str(wd.get("class", "")),
			str(wd.get("archetype", "")), str(wd.get("game_ref", "")), str(wd.get("fire_mode", "")),
		]
		if hay.to_lower().findn(needle) >= 0:
			_picker_matches.append(i)
	_picker_highlight = clampi(_picker_highlight, 0, maxi(0, _picker_matches.size() - 1))
	queue_redraw()


func _weapon_def(weapon_id: String) -> Dictionary:
	for entry in _weapons:
		if entry is Dictionary and str((entry as Dictionary).get("id", "")) == weapon_id:
			return entry as Dictionary
	return {}


func _weapon_index(weapon_id: String) -> int:
	for i in range(_weapons.size()):
		if _weapons[i] is Dictionary and str((_weapons[i] as Dictionary).get("id", "")) == weapon_id:
			return i
	return -1


func _fire_mode_text(mode: String, burst_count: int) -> String:
	match mode:
		"auto":
			return "AUTO"
		"burst":
			return "BURST ×%d" % maxi(1, burst_count)
		"single":
			return "SEMI"
		"bolt":
			return "BOLT"
		_:
			return mode.to_upper()


## Apply the Settings crosshair config: {length, gap, thickness, dot, color, outline}.
func set_crosshair(cfg: Dictionary) -> void:
	_ch_length = clampf(float(cfg.get("length", _ch_length)), 0.0, 20.0)
	_ch_gap = clampf(float(cfg.get("gap", _ch_gap)), 0.0, 20.0)
	_ch_thickness = clampf(float(cfg.get("thickness", _ch_thickness)), 1.0, 8.0)
	_ch_dot = bool(cfg.get("dot", _ch_dot))
	var col_value: Variant = cfg.get("color", null)
	if col_value is Color:
		_ch_color = col_value as Color
	_ch_outline = bool(cfg.get("outline", _ch_outline))
	queue_redraw()


# ---------------------------------------------------------------------------
# Label construction (anchored to the four corners / top centre)
# ---------------------------------------------------------------------------

func _create_labels() -> void:
	_lbl_title = _make_label(22.0, 16.0, 600.0, 50.0, HORIZONTAL_ALIGNMENT_LEFT, Tokens.TYPE_MD, Tokens.HUD_TEXT, true)
	_lbl_preset = _make_label(22.0, 50.0, 600.0, 72.0, HORIZONTAL_ALIGNMENT_LEFT, Tokens.TYPE_XS, Tokens.HUD_TEXT_MUTED, false)

	_lbl_timer = _make_label(-140.0, 14.0, 140.0, 62.0, HORIZONTAL_ALIGNMENT_CENTER, Tokens.TYPE_XL, Tokens.HUD_TEXT, true, Vector2(0.5, 0.0), Vector2(0.5, 0.0))
	_lbl_timer.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_XL))

	_lbl_score = _make_label(-340.0, 22.0, -32.0, 56.0, HORIZONTAL_ALIGNMENT_RIGHT, Tokens.TYPE_LG, Tokens.HUD_ACCENT, true, Vector2(1.0, 0.0), Vector2(1.0, 0.0))
	_lbl_score.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_LG))
	_lbl_combo = _make_label(-340.0, 56.0, -32.0, 78.0, HORIZONTAL_ALIGNMENT_RIGHT, Tokens.TYPE_XS, Tokens.HUD_TEXT_MUTED, false, Vector2(1.0, 0.0), Vector2(1.0, 0.0))

	_lbl_ammo = _make_label(32.0, -68.0, 380.0, -28.0, HORIZONTAL_ALIGNMENT_LEFT, Tokens.TYPE_LG, Tokens.HUD_TEXT, true, Vector2(0.0, 1.0), Vector2(0.0, 1.0))
	_lbl_ammo.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_LG))
	_lbl_reloading = _make_label(32.0, -94.0, 380.0, -70.0, HORIZONTAL_ALIGNMENT_LEFT, Tokens.TYPE_SM, Tokens.HUD_BAD, true, Vector2(0.0, 1.0), Vector2(0.0, 1.0))

	_lbl_accuracy = _make_label(-360.0, -68.0, -32.0, -42.0, HORIZONTAL_ALIGNMENT_RIGHT, Tokens.TYPE_MD, Tokens.HUD_TEXT, true, Vector2(1.0, 1.0), Vector2(1.0, 1.0))
	_lbl_accuracy.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_MD))
	_lbl_reaction = _make_label(-360.0, -42.0, -32.0, -22.0, HORIZONTAL_ALIGNMENT_RIGHT, Tokens.TYPE_XS, Tokens.HUD_TEXT_MUTED, false, Vector2(1.0, 1.0), Vector2(1.0, 1.0))

	# White flash overlay sits above the labels; created last so it draws on top.
	_flash_rect = ColorRect.new()
	_flash_rect.color = Color(1.0, 1.0, 1.0, 0.6)
	_flash_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_flash_rect.visible = false
	add_child(_flash_rect)
	_flash_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func _make_label(
	left: float, top: float, right: float, bottom: float,
	align: HorizontalAlignment, font_size: int, color: Color, bold: bool,
	anchor: Vector2 = Vector2(0.0, 0.0), anchor_end: Vector2 = Vector2(0.0, 0.0)
) -> Label:
	var l: Label = Ui.label("", font_size, color, bold)
	l.horizontal_alignment = align
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.clip_text = true
	l.visible = false
	add_child(l)
	l.anchor_left = anchor.x
	l.anchor_top = anchor.y
	l.anchor_right = anchor_end.x
	l.anchor_bottom = anchor_end.y
	l.offset_left = left
	l.offset_top = top
	l.offset_right = right
	l.offset_bottom = bottom
	return l


func _labels() -> Array:
	return [_lbl_title, _lbl_preset, _lbl_timer, _lbl_score, _lbl_combo, _lbl_ammo, _lbl_reloading, _lbl_accuracy, _lbl_reaction]


func _set_labels_visible(show_labels: bool) -> void:
	for l in _labels():
		if l != null:
			(l as Label).visible = show_labels
	if not show_labels and _lbl_reloading != null:
		_lbl_reloading.visible = false


# ---------------------------------------------------------------------------
# Per-frame update
# ---------------------------------------------------------------------------

func _process(_delta: float) -> void:
	_now_ms = Time.get_ticks_msec()
	if _runner == null or not is_instance_valid(_runner):
		if _has_snapshot:
			_has_snapshot = false
			_set_labels_visible(false)
			if _flash_rect != null:
				_flash_rect.visible = false
		queue_redraw()
		return

	var current_id_raw: Variant = _runner.call("current_drill_id")
	var current_id: String = ""
	if typeof(current_id_raw) == TYPE_STRING or typeof(current_id_raw) == TYPE_STRING_NAME:
		current_id = str(current_id_raw)
	if current_id != _meta_drill_id:
		_meta_drill_id = current_id
		_prev_fired = -1.0
		_prev_hit = -1.0
		_miss_flash_until_ms = 0
		_hit_marker_until_ms = 0
		_load_meta()

	var snap_raw: Variant = _runner.call("get_snapshot")
	if snap_raw is PackedFloat32Array and (snap_raw as PackedFloat32Array).size() >= SNAPSHOT_LEN:
		_snapshot = snap_raw as PackedFloat32Array
		_has_snapshot = true
	else:
		_snapshot = PackedFloat32Array()
		_has_snapshot = false

	if _has_snapshot:
		_update_from_snapshot()
	else:
		_set_labels_visible(false)
		if _flash_rect != null:
			_flash_rect.visible = false
	queue_redraw()


func _load_meta() -> void:
	_meta = {}
	_drill_number = 0
	if _runner != null and is_instance_valid(_runner):
		_meta = Ui.parse_dict(_runner.call("get_drill_meta"))
	_drill_number = int(_meta.get("number", 0))
	var weapon_meta: String = str(_meta.get("weapon", "")).strip_edges()
	if not weapon_meta.is_empty() and _weapon_def(weapon_meta).size() > 0:
		_weapon_id = weapon_meta
	var title: String = str(_meta.get("title", ""))
	if title.is_empty():
		title = _meta_drill_id if not _meta_drill_id.is_empty() else "No drill"
	if _lbl_title != null:
		_lbl_title.text = title
	if _lbl_preset != null:
		var preset_key: String = str(_meta.get("preset", ""))
		var preset_text: String = preset_key
		match preset_key:
			"tac_fps":
				preset_text = "Tactical FPS"
			"hero_arena":
				preset_text = "Hero Arena"
			"battle_royale":
				preset_text = "Battle Royale"
			"extraction":
				preset_text = "Extraction"
			"":
				preset_text = "—"
		_lbl_preset.text = "PRESET · %s" % preset_text


func _s(index: int) -> float:
	if index < 0 or index >= _snapshot.size():
		return 0.0
	return _snapshot[index]


func _update_from_snapshot() -> void:
	var fired: float = _s(IDX_SHOTS_FIRED)
	var hit: float = _s(IDX_SHOTS_HIT)

	# The same drill restarted (same drill id, counters back at zero): re-arm the
	# edge detectors without firing a transient marker.
	if _prev_fired >= 0.0 and (fired < _prev_fired or hit < _prev_hit):
		_prev_fired = fired
		_prev_hit = hit
		_miss_flash_until_ms = 0
		_hit_marker_until_ms = 0
		_recoil_prompt_until_ms = 0
		_prev_speed_gate_ok = false
		_prev_reset_window_ok = false
		_prev_combo = 0
		_pulse_gate_until_ms = 0
		_pulse_reset_until_ms = 0
		_pulse_combo_until_ms = 0
		_pellet_show_until_ms = 0
		_pellet_text = ""
		_pellet_marks = []

	# Shot edge detection -> transient hit marker / miss flash timers.
	if _prev_fired >= 0.0:
		if hit > _prev_hit:
			_hit_marker_until_ms = _now_ms + HIT_MARKER_MS
			_hit_marker_head = _s(IDX_LAST_HIT_HEAD) > 0.5
		elif fired > _prev_fired:
			_miss_flash_until_ms = _now_ms + MISS_FLASH_MS
		if fired > _prev_fired and _drill_number == 21:
			_recoil_prompt_until_ms = _now_ms + RECOIL_PROMPT_MS
		if fired > _prev_fired:
			_last_shot_ms = _now_ms
			if _s(IDX_PELLETS_LAST) > 1.5:
				_pellet_show_until_ms = _now_ms + PELLET_READOUT_MS
				_pellet_marks = _fetch_pellet_marks()
	_prev_fired = fired
	_prev_hit = hit

	# Per-shot pellet readout (shotguns): stays live for PELLET_READOUT_MS after the shell.
	var pellets_last: int = int(round(_s(IDX_PELLETS_LAST)))
	if _now_ms < _pellet_show_until_ms and pellets_last > 1:
		var pellet_hits: int = clampi(int(round(_s(IDX_PELLET_HITS_LAST))), 0, pellets_last)
		_pellet_text = "%d/%d pellets — %s dmg" % [pellet_hits, pellets_last, Ui.fmt_num(maxf(0.0, _s(IDX_LAST_DAMAGE)), 0)]

	_recoil_reset_val = clampf(_s(IDX_RECOIL_RESET), 0.0, 1.0)
	_reset_ready_ms = maxf(0.0, _s(IDX_RESET_READY_MS))
	_reset_window_ok = _s(IDX_RESET_WINDOW_OK) > 0.5

	# Rhythm cues — rising edges only, so holding a state never re-triggers the pulse.
	var gate_ok: bool = _s(IDX_SPEED_GATE_OK) > 0.5
	if gate_ok and not _prev_speed_gate_ok:
		_pulse_gate_until_ms = _now_ms + GATE_PULSE_MS
	_prev_speed_gate_ok = gate_ok
	if _reset_window_ok and not _prev_reset_window_ok:
		_pulse_reset_until_ms = _now_ms + RESET_PULSE_MS
	_prev_reset_window_ok = _reset_window_ok

	_set_labels_visible(true)

	# Top centre: countdown mm:ss
	_lbl_timer.text = Ui.fmt_clock(_s(IDX_TIME_REMAINING_MS), true)

	# Top right: score + combo (x1.05 per stack hint)
	var combo: int = int(round(_s(IDX_COMBO)))
	if combo > _prev_combo and combo > 1:
		_pulse_combo_until_ms = _now_ms + COMBO_PULSE_MS
	_prev_combo = combo
	_lbl_score.text = Ui.fmt_num(_s(IDX_SCORE), 0)
	if combo > 1:
		_lbl_combo.text = "COMBO ×%d  ·  ×%.2f score" % [combo, 1.0 + 0.05 * float(combo)]
	else:
		_lbl_combo.text = "COMBO ×%d" % maxi(0, combo)
	# Combo streak pulse: the combo label brightens and pops briefly on every increase.
	if _now_ms < _pulse_combo_until_ms:
		var cp: float = clampf(float(_pulse_combo_until_ms - _now_ms) / float(COMBO_PULSE_MS), 0.0, 1.0)
		_lbl_combo.add_theme_color_override("font_color", Tokens.HUD_TEXT_MUTED.lerp(Tokens.HUD_ACCENT, cp))
		_lbl_combo.pivot_offset = Vector2(_lbl_combo.size.x, 0.0)
		_lbl_combo.scale = Vector2.ONE * (1.0 + 0.16 * cp * cp)
	elif _lbl_combo.scale != Vector2.ONE:
		_lbl_combo.scale = Vector2.ONE
		_lbl_combo.add_theme_color_override("font_color", Tokens.HUD_TEXT_MUTED)

	# Bottom left: ammo / reserve + reloading flag, OR (bottomless magazine, mag_cap 0, the
	# default) no ammo readout at all — the same corner shows the firing / recoil-reset
	# rhythm instead: live cadence on the main line, reset state above it.
	if _s(IDX_MAG_CAP) < 0.5:
		var cadence: float = _s(IDX_TAP_CADENCE_RPM)
		if cadence <= 0.5:
			cadence = float(_weapon_def(_weapon_id).get("rpm", 0.0))
		_lbl_ammo.text = "BOTTOMLESS · %s RPM" % Ui.fmt_num(cadence, 0)
		_lbl_ammo.add_theme_color_override("font_color", Tokens.HUD_ACCENT if _now_ms - _last_shot_ms < 140 else Tokens.HUD_TEXT)
		var reset_val: float = clampf(_s(IDX_RECOIL_RESET), 0.0, 1.0)
		var reset_ready: bool = reset_val >= RECOIL_DONE_THRESHOLD and (_s(IDX_RESET_WINDOW_OK) > 0.5 or _s(IDX_RESET_READY_MS) <= 0.0)
		if reset_ready:
			_lbl_reloading.text = "RESET READY"
			_lbl_reloading.add_theme_color_override("font_color", Tokens.HUD_GOOD)
		else:
			_lbl_reloading.text = "RECOIL RESET %d%%" % int(round(reset_val * 100.0))
			_lbl_reloading.add_theme_color_override("font_color", Tokens.HUD_WARN)
		_lbl_reloading.visible = true
	else:
		var ammo: int = int(round(_s(IDX_AMMO)))
		var reserve: int = int(round(_s(IDX_AMMO_RESERVE)))
		_lbl_ammo.text = "%d / %d" % [ammo, reserve]
		_lbl_ammo.add_theme_color_override("font_color", Tokens.HUD_TEXT)
		_lbl_reloading.add_theme_color_override("font_color", Tokens.HUD_BAD)
		_lbl_reloading.visible = _s(IDX_RELOADING) > 0.5

	# Bottom right: accuracy + last reaction
	var shots_fired: float = maxf(0.0, fired)
	var shots_hit: float = maxf(0.0, hit)
	var accuracy_pct: float = 0.0
	if shots_fired > 0.0:
		accuracy_pct = clampf(shots_hit / shots_fired * 100.0, 0.0, 100.0)
	var reaction_ms: float = _s(IDX_LAST_REACTION_MS)
	var reaction_text: String = ("LAST REACTION %s ms" % Ui.fmt_num(reaction_ms, 0)) if reaction_ms > 0.0 else "LAST REACTION —"
	_lbl_accuracy.text = "ACC %s" % Ui.fmt_pct(accuracy_pct, 1)
	_lbl_reaction.text = reaction_text

	# Flash overlay
	if _flash_rect != null:
		_flash_rect.visible = _s(IDX_FLASHED) > 0.5


# ---------------------------------------------------------------------------
# Drawing
# ---------------------------------------------------------------------------

func _draw() -> void:
	if not _has_snapshot:
		return
	var vp: Vector2 = size
	if vp.x <= 0.0 or vp.y <= 0.0:
		return
	var centre: Vector2 = vp * 0.5

	_draw_cue(centre)
	_draw_flashes(centre)
	_draw_crosshair(centre, vp.y)
	_draw_hit_marker(centre)
	_draw_rhythm_cues(centre)
	if _drill_number == 21:
		_draw_recoil_reset(centre)
	_draw_pellet_readout(centre)
	_draw_pellet_marks(centre)
	_draw_strafe_gate(vp)
	_draw_weapon_bar(vp)
	if _drill_number == 21:
		_draw_drill21_block(vp)
	_draw_bottomless_rhythm(vp)
	_draw_recoil_ghost(centre)
	_draw_weapon_picker_overlay(vp)


func _draw_crosshair(centre: Vector2, vp_height: float) -> void:
	var spread_deg: float = maxf(0.0, _s(IDX_SPREAD_DEG))
	var gap_px: float = 0.0
	if vp_height > 0.0:
		gap_px = tan(deg_to_rad(spread_deg)) * (vp_height * 0.5) / tan(deg_to_rad(45.0))
	gap_px = clampf(gap_px, 0.0, 40.0)
	var on_target: bool = _s(IDX_ON_TARGET) > 0.5
	var col: Color = Tokens.HUD_ACCENT if on_target else _ch_color
	var outline: Color = Color(0.02, 0.03, 0.04, 0.72)
	var half_len: float = _ch_length * 0.5
	var inner: float = gap_px + _ch_gap
	var thickness: float = _ch_thickness
	var dirs: Array[Vector2] = [Vector2(0.0, -1.0), Vector2(0.0, 1.0), Vector2(-1.0, 0.0), Vector2(1.0, 0.0)]
	# Dark outline pass (keeps the crosshair readable over bright arenas)
	if _ch_outline:
		for dir in dirs:
			var a: Vector2 = centre + dir * inner
			var b: Vector2 = centre + dir * (inner + half_len)
			draw_line(a, b, outline, thickness + 2.0, true)
	for dir in dirs:
		var a2: Vector2 = centre + dir * inner
		var b2: Vector2 = centre + dir * (inner + half_len)
		draw_line(a2, b2, col, thickness, true)
	if _ch_dot:
		if _ch_outline:
			draw_circle(centre, 3.2, outline)
		draw_circle(centre, 1.8, col)


func _draw_flashes(centre: Vector2) -> void:
	# Miss flash: red ring + faint full-screen tint for 80 ms.
	if _now_ms < _miss_flash_until_ms:
		var t: float = float(_miss_flash_until_ms - _now_ms) / float(MISS_FLASH_MS)
		t = clampf(t, 0.0, 1.0)
		draw_rect(Rect2(Vector2.ZERO, size), Tokens.with_alpha(Tokens.HUD_BAD, 0.07 * t))
		draw_arc(centre, 24.0, 0.0, TAU, 32, Tokens.with_alpha(Tokens.HUD_BAD, 0.9 * t), 3.0, true)


func _draw_hit_marker(centre: Vector2) -> void:
	# Hit marker X: four short diagonals around the centre for 120 ms.
	if _now_ms >= _hit_marker_until_ms:
		return
	var t: float = clampf(float(_hit_marker_until_ms - _now_ms) / float(HIT_MARKER_MS), 0.0, 1.0)
	var col: Color = Tokens.HUD_ACCENT if _hit_marker_head else Tokens.HUD_TEXT
	col.a = 0.35 + 0.65 * t
	var inner: float = 8.0
	var outer: float = 16.0
	var diagonals: Array[Vector2] = [Vector2(1.0, 1.0), Vector2(1.0, -1.0), Vector2(-1.0, 1.0), Vector2(-1.0, -1.0)]
	for d in diagonals:
		var n: Vector2 = d.normalized()
		var a: Vector2 = centre + n * inner
		var b: Vector2 = centre + n * outer
		draw_line(a, b, Color(0.02, 0.03, 0.04, 0.7), 4.5, true)
		draw_line(a, b, col, 2.5, true)


func _draw_cue(centre: Vector2) -> void:
	if _s(IDX_HAS_CUE) < 0.5:
		return
	# Azimuth in degrees around the view centre; 0 = straight ahead (up on screen),
	# positive = clockwise to the right.
	var angle: float = deg_to_rad(_s(IDX_CUE_AZIMUTH_DEG)) - PI * 0.5
	var dir := Vector2(cos(angle), sin(angle))
	var perp := Vector2(-dir.y, dir.x)
	var pulse: float = 0.5 + 0.5 * sin(float(_now_ms) * 0.009)
	var radius: float = 92.0 + 26.0 * pulse
	var tip: Vector2 = centre + dir * (radius + 10.0)
	var base: Vector2 = centre + dir * (radius - 4.0)
	var wing: float = 10.0
	var glow: Color = Tokens.with_alpha(Tokens.HUD_ACCENT, 0.35 + 0.35 * pulse)
	var solid: Color = Tokens.with_alpha(Tokens.HUD_ACCENT, 0.65 + 0.35 * pulse)
	# Outer ghost chevron for the pulse
	var ghost_tip: Vector2 = centre + dir * (radius + 24.0)
	var ghost_base: Vector2 = centre + dir * (radius + 10.0)
	draw_polyline(PackedVector2Array([ghost_base - perp * wing, ghost_tip, ghost_base + perp * wing]), Tokens.with_alpha(Tokens.HUD_ACCENT, 0.35 * pulse), 3.0, true)
	# Main chevron pointing outward toward the cue
	draw_polyline(PackedVector2Array([base - perp * wing, tip, base + perp * wing]), glow, 7.0, true)
	draw_polyline(PackedVector2Array([base - perp * wing, tip, base + perp * wing]), solid, 3.5, true)


## Clean-reset ring: one GOOD ring expanding out from the crosshair when the reset window
## opens (tap / recoil-reset drills). Peripheral only, ~260 ms, drawn under the hit marker ring.
func _draw_rhythm_cues(centre: Vector2) -> void:
	if _now_ms >= _pulse_reset_until_ms:
		return
	var t: float = clampf(float(_pulse_reset_until_ms - _now_ms) / float(RESET_PULSE_MS), 0.0, 1.0)
	var r: float = lerpf(RESET_PULSE_R0, RESET_PULSE_R1, 1.0 - t)
	draw_arc(centre, r, 0.0, TAU, 40, Color(0.02, 0.03, 0.04, 0.45 * t), 5.0, true)
	draw_arc(centre, r, 0.0, TAU, 40, Tokens.with_alpha(Tokens.HUD_GOOD, 0.85 * t), 2.5, true)


func _draw_strafe_gate(vp: Vector2) -> void:
	var ok: bool = _s(IDX_SPEED_GATE_OK) > 0.5
	var text: String = "STRAFE GATE"
	var font: Font = Tokens.font(Tokens.TYPE_XS, true)
	var text_size: Vector2 = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, Tokens.TYPE_XS)
	var pill_w: float = text_size.x + 34.0
	var pill_h: float = 26.0
	var pill := Rect2((vp.x - pill_w) * 0.5, vp.y - pill_h - 34.0, pill_w, pill_h)
	var sb: StyleBoxFlat = _sb_pill_ok if ok else _sb_pill_bad
	# Counter-strafe tick: on the rising edge of "gate ok" the pill pops and sheds one ring.
	var pop: float = 0.0
	var ring_t: float = 0.0
	if _now_ms < _pulse_gate_until_ms:
		ring_t = clampf(float(_pulse_gate_until_ms - _now_ms) / float(GATE_PULSE_MS), 0.0, 1.0)
		pop = 3.5 * ring_t * ring_t
	draw_style_box(sb, pill.grow(pop))
	if ring_t > 0.0 and _sb_pulse_ring != null:
		_sb_pulse_ring.border_color = Tokens.with_alpha(Tokens.HUD_GOOD, 0.85 * ring_t)
		draw_style_box(_sb_pulse_ring, pill.grow(pop + 2.0 + 7.0 * (1.0 - ring_t)))
	var baseline_y: float = pill.position.y + (pill_h + text_size.y) * 0.5 - 2.0 - pop
	draw_string(font, Vector2(pill.position.x, baseline_y), text, HORIZONTAL_ALIGNMENT_CENTER, pill_w, Tokens.TYPE_XS, Tokens.HUD_BG)


## Bottom-centre weapon bar: current weapon name, class, fire mode, RPM and index. Sits
## just above the strafe-gate pill; the transient picker list opens above it after a switch.
func _draw_weapon_bar(vp: Vector2) -> void:
	var wd: Dictionary = _weapon_def(_weapon_id)
	if wd.is_empty():
		return
	var w: float = WEAPON_BAR_W
	var h: float = WEAPON_BAR_H
	var x: float = (vp.x - w) * 0.5
	var y: float = vp.y - 60.0 - WEAPON_BAR_GAP - h
	draw_style_box(_sb_panel, Rect2(x, y, w, h))

	var name_font: Font = Tokens.font(Tokens.TYPE_SM, true)
	var small_font: Font = Tokens.font(Tokens.TYPE_XS, false)
	var mono: Font = Tokens.mono(Tokens.TYPE_XS)
	var pad: float = 14.0
	var inner_w: float = w - pad * 2.0

	draw_string(name_font, Vector2(x + pad, y + 17.0), str(wd.get("name", _weapon_id)), HORIZONTAL_ALIGNMENT_LEFT, inner_w * 0.62, Tokens.TYPE_SM, Tokens.HUD_TEXT)
	var idx: int = _weapon_index(_weapon_id)
	if idx >= 0:
		var counter: String = "%d / %d" % [idx + 1, _weapons.size()]
		draw_string(mono, Vector2(x + pad, y + 17.0), counter, HORIZONTAL_ALIGNMENT_RIGHT, inner_w, Tokens.TYPE_XS, Tokens.HUD_ACCENT)

	var mode_text: String = _fire_mode_text(str(wd.get("fire_mode", "")), int(wd.get("burst_count", 1)))
	var cls: String = str(wd.get("class", "")).to_upper()
	var rpm: String = Ui.fmt_num(float(wd.get("rpm", 0.0)), 0)
	var line: String = "%s · %s · %s RPM" % [cls, mode_text, rpm]
	draw_string(small_font, Vector2(x + pad, y + 32.0), line, HORIZONTAL_ALIGNMENT_LEFT, inner_w * 0.58, Tokens.TYPE_XS, Tokens.HUD_TEXT_MUTED)
	draw_string(small_font, Vector2(x + pad, y + 32.0), "Wheel · switch · B search", HORIZONTAL_ALIGNMENT_RIGHT, inner_w, Tokens.TYPE_XS, Tokens.HUD_TEXT_MUTED)

	if _now_ms < _weapon_picker_until_ms and _weapons.size() > 1 and idx >= 0:
		_draw_weapon_picker(x, y, idx)


func _draw_weapon_picker(bar_x: float, bar_y: float, idx: int) -> void:
	var alpha: float = clampf(float(_weapon_picker_until_ms - _now_ms) / float(WEAPON_PICKER_FADE_MS), 0.0, 1.0)
	var lo: int = maxi(0, idx - WEAPON_PICKER_RADIUS)
	var hi: int = mini(_weapons.size() - 1, idx + WEAPON_PICKER_RADIUS)
	var rows: int = hi - lo + 1
	var w: float = 300.0
	var row_h: float = WEAPON_PICKER_ROW_H
	var pad_y: float = 6.0
	var h: float = float(rows) * row_h + pad_y * 2.0
	var x: float = bar_x + (WEAPON_BAR_W - w) * 0.5
	var y: float = bar_y - 6.0 - h
	draw_rect(Rect2(x, y, w, h), Tokens.with_alpha(Tokens.HUD_SURFACE_1, 0.92 * alpha))
	draw_rect(Rect2(x, y, w, h), Tokens.with_alpha(Tokens.HUD_ACCENT, 0.45 * alpha), false, 1.0)
	var small_font: Font = Tokens.font(Tokens.TYPE_XS, false)
	var bold_font: Font = Tokens.font(Tokens.TYPE_XS, true)
	var mono: Font = Tokens.mono(Tokens.TYPE_XS)
	for i in range(lo, hi + 1):
		var entry: Dictionary = _weapons[i] as Dictionary
		var ry: float = y + pad_y + float(i - lo) * row_h
		var current: bool = i == idx
		if current:
			draw_style_box(_sb_row_hi, Rect2(x + 6.0, ry, w - 12.0, row_h))
		var col: Color = Tokens.with_alpha(Tokens.HUD_ACCENT if current else Tokens.HUD_TEXT, alpha)
		var font: Font = bold_font if current else small_font
		var baseline: float = ry + row_h * 0.5 + 4.0
		draw_string(font, Vector2(x + 16.0, baseline), str(entry.get("name", entry.get("id", "?"))), HORIZONTAL_ALIGNMENT_LEFT, w - 130.0, Tokens.TYPE_XS, col)
		var sub: String = "%s · %s" % [_fire_mode_text(str(entry.get("fire_mode", "")), int(entry.get("burst_count", 1))), str(entry.get("class", "")).to_upper()]
		draw_string(mono, Vector2(x + 16.0, baseline), sub, HORIZONTAL_ALIGNMENT_RIGHT, w - 32.0, Tokens.TYPE_XS, Tokens.with_alpha(Tokens.HUD_TEXT_MUTED, alpha))

## Bottom-left bottomless rhythm meter: a thin track (just above the BOTTOMLESS readout)
## that fills with the recoil-reset progress, turns GOOD when the reset window is open, and
## gets a bright tick that decays after every shot so the firing rhythm stays visible.
func _draw_bottomless_rhythm(vp: Vector2) -> void:
	if _s(IDX_MAG_CAP) >= 0.5:
		return
	var x: float = 32.0
	var y: float = vp.y - 112.0
	var w: float = 190.0
	var h: float = 6.0
	draw_style_box(_sb_meter_bg, Rect2(x, y, w, h))
	var reset: float = clampf(_s(IDX_RECOIL_RESET), 0.0, 1.0)
	var ready: bool = reset >= RECOIL_DONE_THRESHOLD and (_s(IDX_RESET_WINDOW_OK) > 0.5 or _s(IDX_RESET_READY_MS) <= 0.0)
	if reset > 0.001:
		draw_style_box(_sb_meter_good if ready else _sb_meter_recoil, Rect2(x, y, clampf(w * reset, 6.0, w), h))
	if _now_ms - _last_shot_ms < SHOT_TICK_MS:
		var k: float = clampf(1.0 - float(_now_ms - _last_shot_ms) / float(SHOT_TICK_MS), 0.0, 1.0)
		var tick_x: float = x + w - 14.0 + 14.0 * (1.0 - k)
		draw_rect(Rect2(tick_x, y - 2.0, 3.0, h + 4.0), Tokens.with_alpha(Tokens.HUD_ACCENT, k))


## Per-shot shotgun readout under the crosshair: "N/M pellets — X dmg" for PELLET_READOUT_MS.
func _draw_pellet_readout(centre: Vector2) -> void:
	if _now_ms >= _pellet_show_until_ms or _pellet_text.is_empty():
		return
	var life: float = clampf(float(_pellet_show_until_ms - _now_ms) / float(PELLET_READOUT_FADE_MS), 0.0, 1.0)
	var font: Font = Tokens.font(Tokens.TYPE_SM, true)
	var ts: Vector2 = font.get_string_size(_pellet_text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, Tokens.TYPE_SM)
	var pad_x: float = 12.0
	var w: float = ts.x + pad_x * 2.0
	var h: float = 28.0
	var pos := Vector2(centre.x - w * 0.5, centre.y + 58.0)
	draw_rect(Rect2(pos, Vector2(w, h)), Color(0.02, 0.03, 0.05, 0.62 * life))
	draw_rect(Rect2(pos, Vector2(w, h)), Tokens.with_alpha(Tokens.HUD_ACCENT, 0.55 * life), false, 1.0)
	draw_string(font, Vector2(pos.x + pad_x, pos.y + 19.0), _pellet_text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, Tokens.TYPE_SM, Tokens.with_alpha(Tokens.HUD_TEXT, life))


## Per-pellet spread markers of the most recent shotgun shell as the bridge reports them:
## [[dx_right_deg, dy_up_deg, landed], ...] (eight entries for an 8-pellet pump shotgun).
func _fetch_pellet_marks() -> Array:
	if _runner == null:
		return []
	var parsed: Variant = JSON.parse_string(str(_runner.call("get_pellet_marks")))
	if parsed is Dictionary and (parsed as Dictionary).get("marks", null) is Array:
		return (parsed as Dictionary)["marks"] as Array
	return []


## Diegetic pellet-impact markers for the last shotgun shell: one dot per pellet around the
## crosshair at its spread offset (solid accent = landed, hollow = missed), fading with the
## pellet readout badge. No panels, no text - just where the cone went.
func _draw_pellet_marks(centre: Vector2) -> void:
	if _now_ms >= _pellet_show_until_ms or _pellet_marks.is_empty():
		return
	var life: float = clampf(float(_pellet_show_until_ms - _now_ms) / float(PELLET_READOUT_FADE_MS), 0.0, 1.0)
	for m in _pellet_marks:
		if not (m is Array) or (m as Array).size() < 3:
			continue
		var dx: float = clampf(float((m as Array)[0]) * PELLET_MARK_PX_PER_DEG, -PELLET_MARK_MAX_PX, PELLET_MARK_MAX_PX)
		var dy: float = clampf(float((m as Array)[1]) * PELLET_MARK_PX_PER_DEG, -PELLET_MARK_MAX_PX, PELLET_MARK_MAX_PX)
		var landed: bool = float((m as Array)[2]) > 0.5
		var p: Vector2 = centre + Vector2(dx, -dy)
		if landed:
			draw_circle(p, 3.0, Tokens.with_alpha(Tokens.HUD_ACCENT, 0.9 * life))
			draw_arc(p, 5.5, 0.0, TAU, 14, Tokens.with_alpha(Tokens.HUD_ACCENT, 0.45 * life), 1.2, true)
		else:
			draw_arc(p, 2.6, 0.0, TAU, 10, Tokens.with_alpha(Tokens.HUD_TEXT_MUTED, 0.8 * life), 1.2, true)


## Deterministic recoil pattern rows [pitch_deg, yaw_deg] of the current weapon from the
## catalogue (authored sprays and seeded sway sequences alike; [] when offline/unknown).
func _ghost_pattern() -> Array:
	var wd: Dictionary = _weapon_def(_weapon_id)
	if wd.is_empty():
		return []
	var raw: Variant = wd.get("pattern", [])
	if raw is Array:
		return raw as Array
	return []


## Recoil ghost overlay (G / Settings): a faint live guide beside the crosshair.
## - fixed_pattern: the deterministic spray trace plus the exact opposite pull path (the trace
##   mirrored through the crosshair) that the player drags along to stay on target.
## - seeded_sway: the trace plus the horizontal sway window (the yaw band the seeded sway can
##   occupy) so the player sees how wide the side-to-side correction has to be.
## The dots up to the run's current pattern position are highlighted as fired and a live ring
## shows where the view's actual recoil offset is right now.
func _draw_recoil_ghost(centre: Vector2) -> void:
	if not _recoil_ghost:
		return
	var rows: Array = _ghost_pattern()
	if rows.is_empty():
		return
	var pts: PackedVector2Array = PackedVector2Array()
	var cx: float = 0.0
	var cy: float = 0.0
	for r in rows:
		if not (r is Array) or (r as Array).size() < 2:
			continue
		cy += float((r as Array)[0])
		cx += float((r as Array)[1])
		pts.append(Vector2(cx, cy))
	if pts.size() < 2:
		return
	var wd: Dictionary = _weapon_def(_weapon_id)
	var model: String = str(wd.get("recoil_model", ""))
	var has_pull: bool = model == "fixed_pattern"
	var has_window: bool = model == "seeded_sway"
	var actual := Vector2(_s(IDX_RECOIL_YAW_DEG), _s(IDX_RECOIL_PITCH_DEG))
	var fired_idx: int = -1
	var best: float = INF
	for i in range(pts.size()):
		var d: float = pts[i].distance_squared_to(actual)
		if d < best:
			best = d
			fired_idx = i
	if actual.length() < 0.05 or actual.y < -0.01:
		fired_idx = -1
	# Data extent of everything drawn (the pattern; fixed_pattern adds its mirror image).
	var ex_min_x: float = 0.0
	var ex_max_x: float = 0.0
	var ex_min_y: float = 0.0
	var ex_max_y: float = 0.0
	for pt in pts:
		ex_min_x = minf(ex_min_x, pt.x)
		ex_max_x = maxf(ex_max_x, pt.x)
		ex_min_y = minf(ex_min_y, pt.y)
		ex_max_y = maxf(ex_max_y, pt.y)
	if has_pull:
		ex_min_x = minf(ex_min_x, -ex_max_x)
		ex_max_x = maxf(ex_max_x, -ex_min_x)
		ex_min_y = minf(ex_min_y, -ex_max_y)
		ex_max_y = maxf(ex_max_y, -ex_min_y)
	# Degrees -> pixels, shrunk when needed so the whole guide fits the panel.
	var ext_x: float = maxf(0.25, ex_max_x - ex_min_x)
	var ext_y: float = maxf(0.25, ex_max_y - ex_min_y)
	var k: float = minf(GHOST_PX_PER_DEG, minf((300.0 - 44.0) / ext_x, (340.0 - 72.0) / ext_y))
	var box_w: float = clampf(ext_x * k + 44.0, 150.0, 300.0)
	var box_h: float = clampf(ext_y * k + 72.0, 128.0, 340.0)
	var box_pos := Vector2(centre.x + GHOST_OFFSET.x, centre.y - box_h * 0.5 + GHOST_OFFSET.y)
	if box_pos.x + box_w > size.x - 12.0:
		box_pos.x = maxf(12.0, centre.x - GHOST_OFFSET.x - box_w)
	box_pos.y = clampf(box_pos.y, 12.0, maxf(12.0, size.y - box_h - 12.0))
	var panel := Rect2(box_pos, Vector2(box_w, box_h))
	draw_style_box(_sb_panel, panel)
	draw_rect(panel, Tokens.with_alpha(Tokens.HUD_ACCENT_2, 0.4), false, 1.0)
	var head_font: Font = Tokens.font(Tokens.TYPE_XS, true)
	var small_font: Font = Tokens.font(Tokens.TYPE_XS, false)
	draw_string(head_font, Vector2(panel.position.x + 10.0, panel.position.y + 16.0), "RECOIL GHOST", HORIZONTAL_ALIGNMENT_LEFT, box_w - 20.0, Tokens.TYPE_XS, Tokens.HUD_ACCENT_2)
	var sub: String = model.replace("_", " ").to_upper()
	if has_pull:
		sub += " - OPPOSITE PULL"
	elif has_window:
		sub += " - SWAY WINDOW"
	draw_string(small_font, Vector2(panel.position.x + 10.0, panel.position.y + 30.0), sub, HORIZONTAL_ALIGNMENT_LEFT, box_w - 20.0, Tokens.TYPE_XS, Tokens.HUD_TEXT_MUTED)
	# Plot area: all data is centred in it at k px/deg.
	var plot_h: float = box_h - 52.0
	var plot_c := Vector2(panel.position.x + box_w * 0.5, panel.position.y + 40.0 + plot_h * 0.5)
	var origin := Vector2(plot_c.x - (ex_min_x + ex_max_x) * 0.5 * k, plot_c.y + (ex_min_y + ex_max_y) * 0.5 * k)
	var top_y: float = plot_c.y - plot_h * 0.5
	var bot_y: float = plot_c.y + plot_h * 0.5
	# seeded_sway: horizontal sway window = the yaw band the seeded pattern occupies.
	if has_window:
		var yaw_min: float = 0.0
		var yaw_max: float = 0.0
		for pt in pts:
			yaw_min = minf(yaw_min, pt.x)
			yaw_max = maxf(yaw_max, pt.x)
		var bx0: float = origin.x + yaw_min * k
		var bx1: float = origin.x + yaw_max * k
		draw_rect(Rect2(bx0, top_y, maxf(2.0, bx1 - bx0), bot_y - top_y), Tokens.with_alpha(Tokens.HUD_ACCENT_2, 0.12))
		draw_line(Vector2(bx0, top_y), Vector2(bx0, bot_y), Tokens.with_alpha(Tokens.HUD_ACCENT_2, 0.45), 1.0)
		draw_line(Vector2(bx1, top_y), Vector2(bx1, bot_y), Tokens.with_alpha(Tokens.HUD_ACCENT_2, 0.45), 1.0)
		draw_string(small_font, Vector2(bx0 + 3.0, top_y + 10.0), "SWAY WINDOW", HORIZONTAL_ALIGNMENT_LEFT, -1.0, Tokens.TYPE_XS, Tokens.with_alpha(Tokens.HUD_ACCENT_2, 0.8))
	# Spray trace (cumulative recoil path: pitch up = up on screen, yaw = sideways).
	var line_pts: PackedVector2Array = PackedVector2Array()
	for pt in pts:
		line_pts.append(Vector2(origin.x + pt.x * k, origin.y - pt.y * k))
	# fixed_pattern: the exact opposite pull path - the same trace mirrored through the origin.
	if has_pull:
		var pull_pts: PackedVector2Array = PackedVector2Array()
		for pt in pts:
			pull_pts.append(Vector2(origin.x - pt.x * k, origin.y + pt.y * k))
		draw_polyline(pull_pts, Tokens.with_alpha(Tokens.HUD_GOOD, 0.5), 2.0, true)
		var pull_end: Vector2 = pull_pts[pull_pts.size() - 1]
		draw_circle(pull_end, 3.2, Tokens.with_alpha(Tokens.HUD_GOOD, 0.8))
		draw_string(small_font, pull_end + Vector2(6.0, 12.0), "PULL", HORIZONTAL_ALIGNMENT_LEFT, -1.0, Tokens.TYPE_XS, Tokens.with_alpha(Tokens.HUD_GOOD, 0.9))
	draw_polyline(line_pts, Tokens.with_alpha(Tokens.HUD_ACCENT_2, 0.55), 2.0, true)
	for i in range(line_pts.size()):
		var fired: bool = fired_idx >= 0 and i <= fired_idx
		draw_circle(line_pts[i], 3.2 if fired else 2.2, Tokens.HUD_ACCENT if fired else Tokens.with_alpha(Tokens.HUD_ACCENT_2, 0.6))
	# Live ring: where the view's recoil offset actually is right now.
	var live := Vector2(origin.x + actual.x * k, origin.y - actual.y * k)
	draw_arc(live, 6.0, 0.0, TAU, 16, Tokens.HUD_GOOD, 2.0, true)


## Searchable weapon picker overlay (B): centred panel with a search field, the filtered
## rows (windowed around the highlight) and a key hint footer.
func _draw_weapon_picker_overlay(vp: Vector2) -> void:
	if not _picker_open:
		return
	var w: float = minf(PICKER_W, maxf(260.0, vp.x - 32.0))
	var row_h: float = PICKER_ROW_H
	var head_h: float = 68.0
	var foot_h: float = 26.0
	var pad: float = 8.0
	var shown: int = mini(_picker_matches.size(), PICKER_MAX_ROWS)
	var empty_row: bool = _picker_matches.is_empty()
	var rows: int = 1 if empty_row else shown
	var h: float = head_h + float(rows) * row_h + pad + foot_h
	var x: float = (vp.x - w) * 0.5
	var y: float = maxf(12.0, (vp.y - h) * 0.5 - 24.0)
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.02, 0.03, 0.05, 0.42))
	var panel := Rect2(x, y, w, h)
	draw_style_box(_sb_panel, panel)
	draw_rect(panel, Tokens.with_alpha(Tokens.HUD_ACCENT, 0.55), false, 1.0)
	var bold_font: Font = Tokens.font(Tokens.TYPE_SM, true)
	var small_font: Font = Tokens.font(Tokens.TYPE_XS, false)
	var mono: Font = Tokens.mono(Tokens.TYPE_XS)
	var inner_x: float = x + 18.0
	var inner_w: float = w - 36.0
	draw_string(bold_font, Vector2(inner_x, y + 24.0), "WEAPON PICKER", HORIZONTAL_ALIGNMENT_LEFT, inner_w * 0.6, Tokens.TYPE_SM, Tokens.HUD_TEXT)
	draw_string(mono, Vector2(inner_x, y + 24.0), "%d / %d" % [_picker_matches.size(), _weapons.size()], HORIZONTAL_ALIGNMENT_RIGHT, inner_w, Tokens.TYPE_XS, Tokens.HUD_ACCENT)
	var field := Rect2(inner_x - 6.0, y + 32.0, inner_w + 12.0, 26.0)
	draw_rect(field, Tokens.with_alpha(Tokens.HUD_SURFACE_3, 0.92))
	draw_rect(field, Tokens.with_alpha(Tokens.HUD_ACCENT, 0.65), false, 1.0)
	if _picker_filter.is_empty():
		draw_string(mono, Vector2(inner_x, y + 50.0), "type to search: name, class, fire mode…", HORIZONTAL_ALIGNMENT_LEFT, inner_w, Tokens.TYPE_XS, Tokens.HUD_TEXT_MUTED)
	else:
		var caret: String = "_" if int(_now_ms / 500) % 2 == 0 else " "
		draw_string(mono, Vector2(inner_x, y + 50.0), _picker_filter + caret, HORIZONTAL_ALIGNMENT_LEFT, inner_w, Tokens.TYPE_XS, Tokens.HUD_TEXT)
	var list_y: float = y + head_h
	if empty_row:
		draw_string(small_font, Vector2(inner_x, list_y + 16.0), "No weapon matches that search.", HORIZONTAL_ALIGNMENT_LEFT, inner_w, Tokens.TYPE_XS, Tokens.HUD_TEXT_MUTED)
	else:
		var lo: int = 0
		if _picker_matches.size() > shown and shown > 0:
			lo = clampi(_picker_highlight - shown / 2, 0, _picker_matches.size() - shown)
		for r in range(shown):
			var mi: int = lo + r
			var wi: int = int(_picker_matches[mi])
			if wi < 0 or wi >= _weapons.size():
				continue
			var wd: Dictionary = _weapons[wi] as Dictionary
			var ry: float = list_y + float(r) * row_h
			var is_hi: bool = mi == _picker_highlight
			var is_cur: bool = str(wd.get("id", "")) == _weapon_id
			if is_hi:
				draw_style_box(_sb_row_hi, Rect2(inner_x - 6.0, ry + 1.0, inner_w + 12.0, row_h - 2.0))
			var name_col: Color = Tokens.HUD_ACCENT if is_hi else Tokens.HUD_TEXT
			var font: Font = bold_font if is_hi else small_font
			var base_y: float = ry + row_h * 0.5 + 5.0
			draw_string(font, Vector2(inner_x, base_y), str(wd.get("name", wd.get("id", "?"))), HORIZONTAL_ALIGNMENT_LEFT, inner_w - 170.0, Tokens.TYPE_SM if is_hi else Tokens.TYPE_XS, name_col)
			var sub_text: String = "%s · %s" % [str(wd.get("class", "")).to_upper(), _fire_mode_text(str(wd.get("fire_mode", "")), int(wd.get("burst_count", 1)))]
			draw_string(mono, Vector2(inner_x, base_y), sub_text, HORIZONTAL_ALIGNMENT_RIGHT, inner_w - 52.0, Tokens.TYPE_XS, Tokens.with_alpha(Tokens.HUD_TEXT_MUTED, 0.95))
			if is_cur:
				draw_string(mono, Vector2(inner_x, base_y), "NOW", HORIZONTAL_ALIGNMENT_RIGHT, inner_w, Tokens.TYPE_XS, Tokens.HUD_GOOD)
	draw_string(mono, Vector2(inner_x, y + h - 11.0), "Type · Up/Down · Enter equip · Esc close", HORIZONTAL_ALIGNMENT_LEFT, inner_w, Tokens.TYPE_XS, Tokens.HUD_TEXT_MUTED)


func _draw_drill21_block(vp: Vector2) -> void:
	# Drill #21 (Long-Range Tap & Reset) telemetry block, top-right under the score.
	var w: float = 268.0
	var h: float = 128.0
	var panel := Rect2(vp.x - w - 32.0, 108.0, w, h)

	draw_style_box(_sb_panel, panel)

	var x: float = panel.position.x + 14.0
	var inner_w: float = w - 28.0
	var top: float = panel.position.y
	var small: Font = Tokens.font(Tokens.TYPE_XS, false)
	var small_bold: Font = Tokens.font(Tokens.TYPE_XS, true)
	var mono: Font = Tokens.mono(Tokens.TYPE_XS)

	var reset_ms: float = maxf(0.0, _s(IDX_RESET_TIMING_MS))
	var ready_ms: float = maxf(0.0, _s(IDX_RESET_READY_MS))
	var window_ok: bool = _s(IDX_RESET_WINDOW_OK) > 0.5
	var recoil_reset: float = clampf(_s(IDX_RECOIL_RESET), 0.0, 1.0)
	var cadence: float = maxf(0.0, _s(IDX_TAP_CADENCE_RPM))
	var sub_round: int = int(round(_s(IDX_SUB_ROUND)))
	var sub_total: int = int(round(_s(IDX_SUB_ROUNDS_TOTAL)))

	# Header + window status
	draw_string(small_bold, Vector2(x, top + 23.0), "RESET TIMING", HORIZONTAL_ALIGNMENT_LEFT, inner_w * 0.6, Tokens.TYPE_XS, Tokens.HUD_TEXT)
	var status_text: String = "WINDOW OK" if window_ok else "TOO EARLY"
	var status_color: Color = Tokens.HUD_GOOD if window_ok else Tokens.HUD_WARN
	if ready_ms <= 0.0:
		status_text = "READY"
		status_color = Tokens.HUD_GOOD
	draw_string(small_bold, Vector2(x, top + 23.0), status_text, HORIZONTAL_ALIGNMENT_RIGHT, inner_w, Tokens.TYPE_XS, status_color)

	# Reset timing readout
	draw_string(mono, Vector2(x, top + 43.0), "reset %s ms / ready %s ms" % [Ui.fmt_num(reset_ms, 0), Ui.fmt_num(ready_ms, 0)], HORIZONTAL_ALIGNMENT_LEFT, inner_w, Tokens.TYPE_XS, Tokens.HUD_TEXT_MUTED)

	# Reset timing meter: how far reset_timing is toward reset_ready, tinted by window_ok
	var meter_y: float = top + 52.0
	draw_style_box(_sb_meter_bg, Rect2(x, meter_y, inner_w, 8.0))
	var frac: float = 0.0
	if ready_ms > 0.0:
		frac = clampf(reset_ms / ready_ms, 0.0, 1.0)
	if frac > 0.001:
		var fill_w: float = clampf(inner_w * frac, 8.0, inner_w)
		draw_style_box(_sb_meter_good if window_ok else _sb_meter_warn, Rect2(x, meter_y, fill_w, 8.0))

	# Recoil reset row
	var recoil_y: float = top + 78.0
	draw_string(small, Vector2(x, recoil_y), "recoil reset", HORIZONTAL_ALIGNMENT_LEFT, 84.0, Tokens.TYPE_XS, Tokens.HUD_TEXT_MUTED)
	var rb_x: float = x + 86.0
	var rb_w: float = inner_w - 86.0 - 48.0
	draw_style_box(_sb_meter_bg, Rect2(rb_x, recoil_y - 8.0, rb_w, 7.0))
	if recoil_reset > 0.001:
		draw_style_box(_sb_meter_recoil, Rect2(rb_x, recoil_y - 8.0, clampf(rb_w * recoil_reset, 6.0, rb_w), 7.0))
	draw_string(mono, Vector2(x + inner_w - 44.0, recoil_y), "%d%%" % int(round(recoil_reset * 100.0)), HORIZONTAL_ALIGNMENT_RIGHT, 44.0, Tokens.TYPE_XS, Tokens.HUD_ACCENT_2)

	# Tap cadence + sub-mode
	var foot_y: float = top + 108.0
	draw_string(mono, Vector2(x, foot_y), "%s taps/min" % Ui.fmt_num(cadence, 0), HORIZONTAL_ALIGNMENT_LEFT, inner_w * 0.55, Tokens.TYPE_XS, Tokens.HUD_TEXT)
	draw_string(mono, Vector2(x, foot_y), "Sub-mode %d/%d" % [sub_round, sub_total], HORIZONTAL_ALIGNMENT_RIGHT, inner_w, Tokens.TYPE_XS, Tokens.HUD_TEXT_MUTED)


# Drill #21 recoil-reset ring around the crosshair: fills while the recoil settles after a
# shot and turns green (READY) once the reset window is open, so the player knows when the
# next tap is clean without reading the corner panel.
func _draw_recoil_reset(centre: Vector2) -> void:
	if _now_ms >= _recoil_prompt_until_ms:
		return
	var life: float = clampf(float(_recoil_prompt_until_ms - _now_ms) / float(RECOIL_PROMPT_MS), 0.0, 1.0)
	var fade: float = smoothstep(0.0, 0.25, life)
	var done: bool = _recoil_reset_val >= RECOIL_DONE_THRESHOLD
	var ready: bool = done and (_reset_window_ok or _reset_ready_ms <= 0.0)
	var col: Color = Tokens.HUD_GOOD if ready else (Tokens.HUD_ACCENT if done else Tokens.HUD_WARN)
	var r: float = RECOIL_RING_RADIUS
	draw_arc(centre, r, 0.0, TAU, 36, Color(0.02, 0.03, 0.04, 0.55 * fade), 5.0, true)
	draw_arc(centre, r, 0.0, TAU, 36, Tokens.with_alpha(Tokens.HUD_SURFACE_3, 0.75 * fade), 3.0, true)
	# Background track + filled progress arc (starts at 12 o'clock, clockwise).
	var sweep: float = TAU * _recoil_reset_val
	if sweep > 0.01:
		draw_arc(centre, r, -PI * 0.5, -PI * 0.5 + sweep, 36, Tokens.with_alpha(col, fade), 3.0, true)
	var font: Font = Tokens.font(Tokens.TYPE_XS, true)
	var label: String = "READY" if ready else ("RESET" if done else "SETTLE")
	var text_size: Vector2 = font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, Tokens.TYPE_XS)
	var ty: float = centre.y + r + 18.0
	draw_string(font, Vector2(centre.x - text_size.x * 0.5, ty), label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, Tokens.TYPE_XS, Tokens.with_alpha(col, fade))


func _meter_style(fill: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.set_corner_radius_all(4)
	sb.corner_detail = 6
	sb.anti_aliasing = true
	return sb
