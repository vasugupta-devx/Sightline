extends Node
## Runtime smoke harness for Open Tactical Lab (v0.1.0-alpha sprint: runtime boot, parity and
## live calibrator).
##
## Windowed (Forward+ — full run: real shader compile, mouse capture, uncapped FPS sampling):
##   godot --path godot res://tests/runtime_smoke.tscn
## Headless (logic only — shaders are not compiled, mouse capture is a no-op):
##   godot --headless --path godot res://tests/runtime_smoke.tscn
##
## The harness boots the real res://main.tscn and drives it only through the entry points the
## UI uses: the AppShell `drill_requested` / `display_settings_changed` signals, synthetic
## InputEvents through `Input.parse_input_event` (mouse motion, buttons, keys) and the bridge
## nodes owned by the `Services` autoload. Every check prints `SMOKE PASS|FAIL <name> <detail>`
## and the process exits with the number of failed checks (0 = all passed).
##
## Checks
##   class_*      ClassDB.class_exists + ClassDB.instantiate for the 3 bridge classes
##   services_*   Services autoload wired by main.gd, telemetry DB open, 32 drills listed
##   shader_*     the five res:// shaders load; ShaderPrewarm renders and frees itself
##   aim_*        [aim] profile -> camera yaw per count (to_cm360 deg_per_count), not hardcoded
##   aspect_*     display presets -> camera KEEP_HEIGHT + VFOV(hfov, aspect) parity
##   d01_*        drill #01: 1 shot, shots_json, finish -> 1 telemetry row, heatmap ticks
##   restart_*    R resets elapsed / shots / finish flag in place, 0 new rows
##   d12_*        drill #12: grid_cover loads lazily only for #12, unloads on Esc/switch (0 rows)
##   d21_*        drill #21: tap + reset meters live, velocity gate blocks moving shots, 1 row
##   sweep_*      all 32 drills: load -> target visible -> R restart -> Esc abort (0 rows)
##   v040_*       bottomless HUD default, B searchable weapon picker, G recoil ghost, shotgun
##                pellet readout, Settings realistic-magazine-cap toggle live on the runner
##   sens_* / optimizer_* / ab_*  ML Sens Optimizer: sens_report ready from seeded trainer
##                sessions, rendered view (outputs, curve, histogram, history, reasons),
##                blind A/B pair through the real drill pipeline, apply-aim profile
##   cal_*        live calibrator: raw_push/raw_drain totals, 3-pass wizard, drift retry, live capture
##   fps_*        uncapped Forward+ frame times during #21 (avg / 1% low)

const Tokens = preload("res://ui/theme/tokens.gd")
const ThemeBuilder = preload("res://ui/theme/theme_builder.gd")
const ToggleGroup = preload("res://ui/components/segmented_pill_group.gd")

const D01 := "01_static_grid_acquisition"
const D12 := "12_rapid_cover_build_edit"
const D21 := "21_long_range_tap_reset"
const D29 := "29_close_quarters_pellet_snap"

const SNAP_YAW_DEG := 12
const SNAP_PITCH_DEG := 13
const SNAP_SHOTS_FIRED := 5
const SNAP_SPEED_GATE_OK := 18
const SNAP_SPREAD_DEG := 20
const SNAP_RECOIL_PITCH := 25
const SNAP_RECOIL_YAW := 26
const SNAP_RECOIL_RESET := 27
const SNAP_AMMO := 22
const SNAP_RELOADING := 24
const SNAP_MAG_CAP := 43
const SNAP_PELLETS_LAST := 44

const EV_SHOT_FIRED := 4
const EV_VELOCITY_BLOCKED := 12

const SETTINGS_PATH := "user://settings.cfg"
const PREWARM_MAX_FRAMES := 600
## Smoke runs write their telemetry rows to a throwaway database: main.gd reads OTL_DB_PATH
## before settings.cfg, so the player's real user://telemetry.db is never touched.
const ENV_DB_PATH := "OTL_DB_PATH"
const SMOKE_DB_PATH := "user://smoke_telemetry.db"

# Bridge nodes (named like the Services properties so tests/check_bridge_usage.py checks them).
var input_cal: Node = null
var runner: Node = null
var telemetry: Node = null

var _main: Node = null
var _shell: Node = null
var _hud: Node = null
var _headless: bool = false
var _ready_ticks_ms: int = 0

var _passes: int = 0
var _fails: PackedStringArray = PackedStringArray()

var _events: Array = []
var _finished_signals: Array = []

var _had_settings: bool = false
var _settings_backup: PackedByteArray = PackedByteArray()

var _fps_active: bool = false
var _fps_last_us: int = 0
var _fps_t0_us: int = 0
var _fps_frame_us: PackedFloat64Array = PackedFloat64Array()
var _fps_frame_at_ms: PackedFloat64Array = PackedFloat64Array()
var _fps_draw_calls: PackedFloat64Array = PackedFloat64Array()
var _fps_primitives: PackedFloat64Array = PackedFloat64Array()


func _process(_delta: float) -> void:
	if not _fps_active:
		return
	var now: int = Time.get_ticks_usec()
	if _fps_last_us > 0:
		_fps_frame_us.append(float(now - _fps_last_us))
		_fps_frame_at_ms.append(float(now - _fps_t0_us) / 1000.0)
		_fps_draw_calls.append(float(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)))
		_fps_primitives.append(float(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)))
	_fps_last_us = now


func _ready() -> void:
	_ready_ticks_ms = Time.get_ticks_msec()
	_headless = DisplayServer.get_name() == "headless"
	print("SMOKE harness start headless=%s godot=%s rendering_method=%s" % [
		_headless, str(Engine.get_version_info().get("string", "?")),
		str(ProjectSettings.get_setting("rendering/renderer/rendering_method"))
	])
	await _run()


func _run() -> void:
	_isolate_telemetry_db()
	_backup_settings()

	_check_classes()
	_check_shader_resources()

	var boot_ms: int = await _boot_main()
	_collect_bridges()
	var ready_ms: int = _ready_ticks_ms
	print("SMOKE BOOT ready_at_ms=%d (engine ticks at harness _ready) boot_to_hub_ms=%d (main.tscn add_child -> ShaderPrewarm freed) total_to_hub_ms=%d" % [
		ready_ms, boot_ms, ready_ms + boot_ms
	])
	if not _headless:
		_ok("boot_under_3s", boot_ms < 3000, "boot_ms=%d (main.tscn add_child -> ShaderPrewarm finished; ready_at_ms=%d)" % [boot_ms, ready_ms])
	else:
		print("SMOKE INFO boot_ms=%d (headless, no GPU shader compile)" % boot_ms)
	_check_boot()

	await _test_aim_and_aspect()
	await _test_drill01()
	await _test_restart_key()
	await _test_drill12()
	await _test_drill21()
	await _test_all_drills_sweep()
	await _test_v040_features()
	await _test_ui_refresh()
	await _test_v100_components()
	await _test_sens_optimizer()
	await _test_calibrator()
	await _test_settings_reset()
	await _test_fps()

	_restore_settings()
	_finish()


# ---------------------------------------------------------------------------
# Checks: classes, shaders, boot
# ---------------------------------------------------------------------------

func _check_classes() -> void:
	for cls in ["InputCalNode", "DrillRunnerNode", "TelemetryNode"]:
		var exists: bool = ClassDB.class_exists(cls)
		var inst: Variant = null
		if exists:
			inst = ClassDB.instantiate(cls)
		var ok: bool = exists and inst != null and (inst is Node)
		_ok("class_%s" % cls, ok, "exists=%s instantiated=%s" % [exists, inst != null])
		if inst is Node:
			(inst as Node).free()
	_ok("services_autoload", get_node_or_null("/root/Services") != null, "autoload /root/Services")


func _check_shader_resources() -> void:
	var paths: Array[String] = [
		"res://renderer/shaders/surface_pbr.gdshader",
		"res://renderer/shaders/lane_marker.gdshader",
		"res://renderer/shaders/target_rim.gdshader",
		"res://renderer/shaders/sky_procedural.gdshader",
		"res://renderer/shaders/shader_prewarm.gdshader",
	]
	var loaded: int = 0
	for p in paths:
		var res: Resource = load(p)
		if res is Shader and not (res as Shader).code.strip_edges().is_empty():
			loaded += 1
		else:
			print("SMOKE FAIL shader_load_%s" % p)
			_fails.append("shader_load_%s" % p)
	_ok("shader_resources", loaded == paths.size(), "%d/%d res:// shaders loaded" % [loaded, paths.size()])


func _boot_main() -> int:
	var t0: int = Time.get_ticks_msec()
	var scene: PackedScene = load("res://main.tscn")
	_main = scene.instantiate()
	add_child(_main)
	_shell = _main.get_node_or_null("AppShell")
	_hud = _main.get_node_or_null("HUD")
	var frames: int = 0
	while _main.get_node_or_null("ShaderPrewarm") != null and frames < PREWARM_MAX_FRAMES:
		await get_tree().process_frame
		frames += 1
	await _frames(2)
	var total_ms: int = Time.get_ticks_msec() - t0
	_ok("shader_prewarm_finished", _main.get_node_or_null("ShaderPrewarm") == null, "frames=%d total_ms=%d" % [frames, total_ms])
	return total_ms


func _collect_bridges() -> void:
	var svc: Node = get_node_or_null("/root/Services")
	if svc == null:
		return
	input_cal = svc.get("input_cal") as Node
	runner = svc.get("runner") as Node
	telemetry = svc.get("telemetry") as Node
	if runner != null:
		runner.connect("drill_event", Callable(self, "_on_drill_event"))
		runner.connect("drill_finished", Callable(self, "_on_drill_finished_signal"))


func _mark(label: String) -> void:
	# static_memory_mb is CPU-side; video/texture/buffer come from RenderingServer and cover the
	# render targets, shadow atlases and mesh buffers that make up most of the OS working set.
	var vmem: float = float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED)) / 1048576.0
	var tex: float = float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED)) / 1048576.0
	var buf: float = float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_BUFFER_MEM_USED)) / 1048576.0
	print("SMOKE MARK %s static_memory_mb=%.1f video_mem_mb=%.1f texture_mb=%.1f buffer_mb=%.1f" % [label, float(OS.get_static_memory_usage()) / 1048576.0, vmem, tex, buf])


func _check_boot() -> void:
	_ok("services_bridges", input_cal != null and runner != null and telemetry != null,
		"input_cal=%s runner=%s telemetry=%s" % [input_cal != null, runner != null, telemetry != null])
	_mark("hub")
	_ok("shell_visible", _shell != null and _shell.get("_current_screen") == "hub" and bool(_shell.get("visible")),
		"screen=%s" % str(_shell.get("_current_screen")) if _shell != null else "no shell")
	if telemetry == null or runner == null or input_cal == null:
		return
	_ok("telemetry_open", bool(telemetry.call("is_open")), "db=%s" % str(ProjectSettings.get_setting("application/config/name")))
	_ok("telemetry_isolated", OS.get_environment(ENV_DB_PATH) == SMOKE_DB_PATH and FileAccess.file_exists(SMOKE_DB_PATH),
		"env=%s db=%s exists=%s" % [ENV_DB_PATH, SMOKE_DB_PATH, FileAccess.file_exists(SMOKE_DB_PATH)])
	var drills: Dictionary = _parse(str(runner.call("list_drills")))
	var drill_list: Array = drills.get("drills", []) if drills.get("drills", []) is Array else []
	_ok("drills_listed", drill_list.size() == 32, "list_drills -> %d drills" % drill_list.size())
	# Every drill carries the v0.3.0 metadata: non-empty games[] + difficulty warmup|competitive|pro.
	var meta_ok: int = 0
	for entry in drill_list:
		if not (entry is Dictionary):
			continue
		var ed: Dictionary = entry
		var gv: Variant = ed.get("games", null)
		var diff: String = str(ed.get("difficulty", ""))
		if gv is Array and not (gv as Array).is_empty() and ["warmup", "competitive", "pro"].has(diff):
			meta_ok += 1
	_ok("drills_metadata", drill_list.size() == 32 and meta_ok == 32, "%d/%d drills have games[] + difficulty" % [meta_ok, drill_list.size()])
	var games: Dictionary = _parse(str(input_cal.call("list_games")))
	var game_list: Array = games.get("games", []) if games.get("games", []) is Array else []
	_ok("games_listed", game_list.size() >= 2, "list_games -> %d games" % game_list.size())


# ---------------------------------------------------------------------------
# Aim profile + aspect presets (main.gd _load_aim_profile / _apply_display)
# ---------------------------------------------------------------------------

func _write_aim_profile(game_id: String, sens: float, dpi: float) -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	cfg.set_value("aim", "game_id", game_id)
	cfg.set_value("aim", "sens", sens)
	cfg.set_value("aim", "dpi", dpi)
	cfg.save(SETTINGS_PATH)


func _isolate_telemetry_db() -> void:
	_remove_smoke_db()
	OS.set_environment(ENV_DB_PATH, SMOKE_DB_PATH)
	print("SMOKE INFO telemetry_isolated env=%s path=%s" % [ENV_DB_PATH, SMOKE_DB_PATH])


func _remove_smoke_db() -> void:
	for suffix in ["", "-wal", "-shm", "-journal"]:
		var path: String = SMOKE_DB_PATH + suffix
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _backup_settings() -> void:
	if FileAccess.file_exists(SETTINGS_PATH):
		_had_settings = true
		_settings_backup = FileAccess.get_file_as_bytes(SETTINGS_PATH)


func _restore_settings() -> void:
	if _had_settings:
		var f: FileAccess = FileAccess.open(SETTINGS_PATH, FileAccess.WRITE)
		if f != null:
			f.store_buffer(_settings_backup)
			f.close()
	elif FileAccess.file_exists(SETTINGS_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SETTINGS_PATH))


func _vfov_ref(hfov_deg: float, aw: float, ah: float) -> float:
	return rad_to_deg(2.0 * atan(tan(deg_to_rad(hfov_deg) * 0.5) * (ah / aw)))


func _test_aim_and_aspect() -> void:
	if runner == null or input_cal == null or _shell == null:
		return
	# Active aim profile: cs2 sens 0.5 @ 800 DPI (half of the old hardcoded 1.0 -> 0.011 deg/count).
	_write_aim_profile("cs2", 0.5, 800.0)
	var info: Dictionary = _parse(str(input_cal.call("to_cm360", "cs2", 0.5, 800.0, 1.0)))
	var dpc: float = float(info.get("deg_per_count", 0.0))
	_ok("aim_bridge_dpc", dpc > 0.0 and absf(dpc - 0.011) < 1e-4, "to_cm360(cs2, 0.5, 800) deg_per_count=%.5f" % dpc)

	_start_drill(D01)
	await _frames(3)
	var cam: Camera3D = _main.get("_camera") as Camera3D
	# The live user settings may hold any FOV/aspect (e.g. FOV 99), so apply the native 100
	# profile explicitly before checking the vFOV parity (forwarded to main._apply_display).
	_shell.emit_signal("display_settings_changed", {"aspect": "native_16_9", "fov": 100.0})
	await _frames(1)
	var want_native: float = _vfov_ref(100.0, 16.0, 9.0)
	_ok("aspect_native_16_9", cam != null and cam.keep_aspect == Camera3D.KEEP_HEIGHT and absf(cam.fov - want_native) < 0.05,
		"keep_aspect=%d fov=%.3f want_vfov=%.3f" % [cam.keep_aspect if cam != null else -1, cam.fov if cam != null else 0.0, want_native])

	# 100 raw counts to the right -> yaw += 100 * deg_per_count (0.011), not 100 * 0.022.
	# main.gd only consumes mouse motion while the pointer is captured; the headless display
	# server cannot capture, so this check is asserted on the windowed (real input) run only.
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		print("SMOKE INFO aim_profile_drives_camera skipped headless (mouse capture is a no-op; assert on the windowed run)")
	else:
		var yaw0: float = _snap()[SNAP_YAW_DEG]
		var dyaw: float = await _mouse_motion_until(Vector2(100.0, 0.0), SNAP_YAW_DEG, yaw0)
		_ok("aim_profile_drives_camera", absf(dyaw - 100.0 * dpc) < 0.08,
			"dyaw=%.4f for 100 counts; expected %.4f (100 * %.5f)" % [dyaw, 100.0 * dpc, dpc])
		# Same counts upward -> pitch increases (mouse up = positive pitch in sim_core).
		var pitch0: float = _snap()[SNAP_PITCH_DEG]
		var dpitch: float = await _mouse_motion_until(Vector2(0.0, -50.0), SNAP_PITCH_DEG, pitch0)
		_ok("aim_profile_drives_pitch", absf(dpitch - 50.0 * dpc) < 0.08,
			"dpitch=%.4f for 50 counts up; expected %.4f" % [dpitch, 50.0 * dpc])

	# Display presets -> KEEP_HEIGHT + VFOV(hfov, aspect) parity.
	for preset in [["stretch_4_3", 4.0, 3.0], ["aspect_16_10", 16.0, 10.0], ["aspect_21_9", 21.0, 9.0], ["native_16_9", 16.0, 9.0]]:
		var key: String = str(preset[0])
		_shell.emit_signal("display_settings_changed", {"aspect": key, "fov": 100.0})
		await _frames(1)
		var want: float = _vfov_ref(100.0, float(preset[1]), float(preset[2]))
		_ok("aspect_%s" % key, cam != null and cam.keep_aspect == Camera3D.KEEP_HEIGHT and absf(cam.fov - want) < 0.05,
			"fov=%.3f want_vfov=%.3f" % [cam.fov if cam != null else 0.0, want])

	# Esc with no shot fired -> back to the hub, no telemetry row.
	var rows0: int = _row_count()
	await _press_key(KEY_ESCAPE)
	await _frames(2)
	_ok("esc_abort_idle", not bool(_main.get("_active")) and _row_count() == rows0,
		"active=%s rows %d->%d screen=%s" % [bool(_main.get("_active")), rows0, _row_count(), str(_shell.get("_current_screen"))])

	# Drop the harness [aim] values so later drills use the user's real profile again.
	_restore_settings()


# ---------------------------------------------------------------------------
# Drill #01 — static grid acquisition
# ---------------------------------------------------------------------------

func _test_drill01() -> void:
	if runner == null:
		return
	var rows_before: int = _row_count()
	_start_drill(D01)
	await _frames(4)
	_ok("d01_active", bool(_main.get("_active")) and str(runner.call("current_drill_id")) == D01,
		"drill=%s active=%s" % [str(runner.call("current_drill_id")), bool(_main.get("_active"))])
	_ok("d01_no_cover_mod", _main.get("_cover_mod") == null and not OTLModLoader.is_loaded("grid_cover"),
		"cover_mod=%s mod_loaded=%s" % [_main.get("_cover_mod") != null, OTLModLoader.is_loaded("grid_cover")])
	_ok("d01_hud_bound", _hud != null and _hud.get("_runner") == runner, "hud._runner bound=%s" % [_hud != null and _hud.get("_runner") == runner])

	# Wait for a visible target, then fire exactly one shot with a real LMB press/release.
	var waited: int = 0
	while _visible_target_count() == 0 and waited < 240:
		await get_tree().process_frame
		waited += 1
	_ok("d01_target_spawned", _visible_target_count() > 0, "visible targets=%d after %d frames" % [_visible_target_count(), waited])
	var ev_before: int = _events.size()
	await _click_left(2)
	await _frames(2)
	var snap: PackedFloat32Array = _snap()
	_ok("d01_shot_fired", int(snap[SNAP_SHOTS_FIRED]) == 1, "shots_fired=%d shot_events=%d" % [int(snap[SNAP_SHOTS_FIRED]), _count_events_since(ev_before, EV_SHOT_FIRED)])
	var shots: Array = _shots()
	_ok("d01_shots_json", shots.size() == 1 and shots[0] is Dictionary and (shots[0] as Dictionary).has("overshoot_deg"),
		"shots_json entries=%d first_has_overshoot=%s" % [shots.size(), shots.size() > 0 and shots[0] is Dictionary and (shots[0] as Dictionary).has("overshoot_deg")])

	_mark("d01_in_drill")
	await _finish_drill_now()
	var rows: Array = _recent()
	var result: Dictionary = _parse(str(runner.call("get_result_json")))
	_ok("d01_one_row", rows.size() == rows_before + 1, "rows %d -> %d" % [rows_before, rows.size()])
	_mark("d01_finished")
	if rows.size() > rows_before:
		var row: Dictionary = rows[0]
		_ok("d01_row_fields", str(row.get("drill_id", "")) == D01 and int(row.get("shots_fired", 0)) == 1,
			"drill_id=%s shots_fired=%s overshoot_bias_deg=%s" % [str(row.get("drill_id", "")), str(row.get("shots_fired", "")), str(row.get("overshoot_bias_deg", ""))])
		_ok("d01_row_overshoot_matches_result", absf(float(row.get("overshoot_bias_deg", 999.0)) - float(result.get("overshoot_bias_deg", 0.0))) < 1e-4,
			"row=%.5f result=%.5f" % [float(row.get("overshoot_bias_deg", 0.0)), float(result.get("overshoot_bias_deg", 0.0))])
		_ok("d01_result_has_overshoot_key", result.has("overshoot_bias_deg"), "result overshoot_bias_deg=%s" % str(result.get("overshoot_bias_deg", "")))
		var sid: int = int(row.get("id", -1))
		var stored: Dictionary = _parse(str(telemetry.call("query_session_shots", sid)))
		var stored_shots: Array = stored.get("shots", []) if stored.get("shots", []) is Array else []
		_ok("d01_telemetry_shots", stored_shots.size() == 1, "query_session_shots(%d) -> %d" % [sid, stored_shots.size()])
		# main.gd attaches `shots` to the result it hands the shell (not to the bridge JSON), so
		# read the result Analytics received.
		var shown: Dictionary = _analytics_result()
		var res_shots: Array = shown.get("shots", []) if shown.get("shots", []) is Array else []
		_ok("d01_result_shots", res_shots.size() == 1 and int(shown.get("session_id", -1)) == sid,
			"analytics result.shots=%d session_id=%s (telemetry row id=%d)" % [res_shots.size(), str(shown.get("session_id", "?")), sid])
	# The shell must show Analytics with the result and the heatmap must hold the per-shot tick.
	var analytics: Node = _shell.get("_analytics") as Node if _shell != null else null
	var heat: Variant = analytics.get("_heatmap") if analytics != null else null
	var ticks: int = 0
	if heat != null and heat.get("shot_overshoots") is PackedFloat32Array:
		ticks = (heat.get("shot_overshoots") as PackedFloat32Array).size()
	_ok("d01_heatmap_feedback", _shell != null and _shell.get("_current_screen") == "analytics" and heat != null and bool(heat.get("has_data")) and ticks == 1,
		"screen=%s has_data=%s shot_ticks=%d" % [str(_shell.get("_current_screen")) if _shell != null else "?", str(heat != null and bool(heat.get("has_data"))), ticks])


# ---------------------------------------------------------------------------
# R = instant restart
# ---------------------------------------------------------------------------

func _test_restart_key() -> void:
	if runner == null:
		return
	var rows_before: int = _row_count()
	_start_drill(D01)
	await _frames(4)
	var waited: int = 0
	while _visible_target_count() == 0 and waited < 240:
		await get_tree().process_frame
		waited += 1
	await _click_left(2)
	# Let real time pass so elapsed_ms is clearly non-zero before the restart.
	var t_start: int = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t_start < 600 and not bool(runner.call("is_finished")):
		await get_tree().process_frame
	var before: PackedFloat32Array = _snap()
	_ok("restart_precondition", int(before[SNAP_SHOTS_FIRED]) >= 1 and before[1] > 50.0,
		"before R: elapsed_ms=%d shots_fired=%d" % [int(before[1]), int(before[SNAP_SHOTS_FIRED])])
	await _press_key(KEY_R)
	await _frames(2)
	var after: PackedFloat32Array = _snap()
	_ok("restart_r_resets", bool(_main.get("_active")) and str(runner.call("current_drill_id")) == D01
		and int(after[SNAP_SHOTS_FIRED]) == 0 and after[1] < 500.0 and after[1] < before[1]
		and not bool(_main.get("_finish_handled")),
		"after R: active=%s drill=%s elapsed_ms=%d (was %d) shots_fired=%d" % [
			bool(_main.get("_active")), str(runner.call("current_drill_id")), int(after[1]), int(before[1]), int(after[SNAP_SHOTS_FIRED])
		])
	_ok("restart_r_no_rows", _row_count() == rows_before, "rows %d -> %d" % [rows_before, _row_count()])
	await _press_key(KEY_ESCAPE)
	await _frames(2)
	_ok("restart_esc_after", not bool(_main.get("_active")) and _row_count() == rows_before, "rows %d -> %d" % [rows_before, _row_count()])


# ---------------------------------------------------------------------------
# Drill #12 — lazy grid_cover mod
# ---------------------------------------------------------------------------

func _test_drill12() -> void:
	if runner == null:
		return
	var rows_before: int = _row_count()
	_ok("d12_unloaded_before", not OTLModLoader.is_loaded("grid_cover"), "is_loaded=%s" % OTLModLoader.is_loaded("grid_cover"))
	_start_drill(D12)
	await _frames(4)
	var mod_node: Node = _main.get("_cover_mod") as Node
	var mod_loaded: bool = OTLModLoader.is_loaded("grid_cover")
	var arena: Node = _main.get("_arena") as Node
	_ok("d12_mod_loaded", str(runner.call("current_drill_id")) == D12 and mod_node != null and mod_loaded and mod_node == OTLModLoader.get_mod("grid_cover") and arena != null and arena.is_ancestor_of(mod_node),
		"drill=%s mod=%s registry=%s parented_to_arena=%s" % [str(runner.call("current_drill_id")), mod_node != null, mod_loaded, arena != null and mod_node != null and arena.is_ancestor_of(mod_node)])
	_ok("d12_edit_mode_on", mod_node != null and bool(mod_node.call("get_edit_mode")), "edit_mode=%s" % str(mod_node != null and bool(mod_node.call("get_edit_mode"))))

	# Esc -> abort: mod unloaded, 0 telemetry rows.
	await _press_key(KEY_ESCAPE)
	await _frames(3)
	_ok("d12_esc_unloads_mod", not bool(_main.get("_active")) and _main.get("_cover_mod") == null and not OTLModLoader.is_loaded("grid_cover"),
		"active=%s cover_mod=%s registry=%s" % [bool(_main.get("_active")), _main.get("_cover_mod") != null, OTLModLoader.is_loaded("grid_cover")])
	_ok("d12_esc_zero_rows", _row_count() == rows_before, "rows %d -> %d" % [rows_before, _row_count()])

	# Switching straight from #12 into another drill also unloads the mod.
	_start_drill(D12)
	await _frames(3)
	var loaded_again: bool = OTLModLoader.is_loaded("grid_cover") and _main.get("_cover_mod") != null
	_start_drill(D01)
	await _frames(3)
	_ok("d12_switch_unloads_mod", loaded_again and not OTLModLoader.is_loaded("grid_cover") and _main.get("_cover_mod") == null and str(runner.call("current_drill_id")) == D01,
		"loaded_on_12=%s after_switch_to_01: registry=%s cover_mod=%s drone=%s" % [loaded_again, OTLModLoader.is_loaded("grid_cover"), _main.get("_cover_mod") != null, str(runner.call("current_drill_id"))])
	await _press_key(KEY_ESCAPE)
	await _frames(2)

	# R while the cover mod is in edit mode removes placed pieces (mod meaning), not the drill.
	_start_drill(D12)
	await _frames(4)
	mod_node = _main.get("_cover_mod") as Node
	var placed: int = 0
	if mod_node != null:
		for attempt in 3:
			await _click_left(2)
			await _frames(1)
			placed = int(mod_node.call("get_edit_count"))
			if placed > 0:
				break
	await _press_key(KEY_R)
	await _frames(2)
	var remaining: int = int(mod_node.call("get_edit_count")) if mod_node != null else -1
	_ok("d12_r_resets_edits", placed > 0 and remaining == 0 and str(runner.call("current_drill_id")) == D12 and bool(_main.get("_active")),
		"placed=%d after R=%d drill=%s active=%s" % [placed, remaining, str(runner.call("current_drill_id")), bool(_main.get("_active"))])
	# Toggle edit mode off (Tab) so the LMB fire path is free, fire a shot, then R restarts the drill.
	await _press_key(KEY_TAB)
	await _frames(1)
	_ok("d12_tab_toggles_edit", mod_node != null and not bool(mod_node.call("get_edit_mode")), "edit_mode=%s" % str(mod_node != null and bool(mod_node.call("get_edit_mode"))))
	await _click_left(2)
	await _frames(2)
	var fired_before: int = int(_snap()[SNAP_SHOTS_FIRED])
	await _press_key(KEY_R)
	await _frames(2)
	var after_r: PackedFloat32Array = _snap()
	_ok("d12_r_restarts_drill", fired_before >= 1 and int(after_r[SNAP_SHOTS_FIRED]) == 0 and str(runner.call("current_drill_id")) == D12 and bool(_main.get("_active")),
		"fired=%d after R: shots_fired=%d drill=%s active=%s" % [fired_before, int(after_r[SNAP_SHOTS_FIRED]), str(runner.call("current_drill_id")), bool(_main.get("_active"))])
	await _press_key(KEY_ESCAPE)
	await _frames(2)
	_ok("d12_final_cleanup", not OTLModLoader.is_loaded("grid_cover") and _row_count() == rows_before, "registry=%s rows %d -> %d" % [OTLModLoader.is_loaded("grid_cover"), rows_before, _row_count()])


# ---------------------------------------------------------------------------
# v0.4.0: bottomless magazines (default), searchable weapon picker (B), recoil ghost (G),
# multi-pellet shotgun readout, Settings realistic-magazine-cap toggle applied live.
# ---------------------------------------------------------------------------

func _test_v040_features() -> void:
	if runner == null or _main == null or _hud == null:
		_ok("v040_features_ready", false, "runner/main/hud missing")
		return
	var view: Node = _shell.get("_settings") as Node if _shell != null else null
	var rows_before: int = _row_count()
	_start_drill(D01)
	await _frames(8)
	_ok("v040_d01_active", bool(_main.get("_active")) and str(runner.call("current_drill_id")) == D01,
		"drill=%s active=%s" % [str(runner.call("current_drill_id")), bool(_main.get("_active"))])

	# --- Bottomless default: 46-float snapshot, mag_cap 0, HUD shows the firing rhythm instead of ammo.
	var snap: PackedFloat32Array = _snap()
	_ok("v040_snapshot_46", snap.size() == 46, "snapshot floats=%d" % snap.size())
	var ammo_before: float = snap[SNAP_AMMO] if snap.size() > SNAP_AMMO else -1.0
	var lbl_ammo: Label = _hud.get("_lbl_ammo") as Label
	var lbl_reloading: Label = _hud.get("_lbl_reloading") as Label
	var reload_text: String = lbl_reloading.text if lbl_reloading != null else "null"
	var bottomless_ok: bool = (snap.size() >= 46 and absf(snap[SNAP_MAG_CAP]) < 0.5
		and lbl_ammo != null and lbl_ammo.text.begins_with("BOTTOMLESS")
		and lbl_reloading != null and lbl_reloading.visible
		and (reload_text.begins_with("RESET READY") or reload_text.begins_with("RECOIL RESET")))
	_ok("v040_bottomless_hud_default", bottomless_ok,
		"mag_cap=%.1f ammo=%.1f lbl_ammo='%s' lbl_reloading='%s' visible=%s" % [
			snap[SNAP_MAG_CAP] if snap.size() > SNAP_MAG_CAP else -1.0, ammo_before,
			lbl_ammo.text if lbl_ammo != null else "null", reload_text,
			str(lbl_reloading.visible) if lbl_reloading != null else "null"])

	# Fire once: bottomless means ammo does not drop and no reload starts.
	await _click_left(3)
	await _frames(3)
	var snap_shot: PackedFloat32Array = _snap()
	_ok("v040_bottomless_no_ammo_spend", snap_shot.size() >= 46 and int(snap_shot[SNAP_SHOTS_FIRED]) >= 1
		and absf(snap_shot[SNAP_AMMO] - ammo_before) < 0.01 and snap_shot[SNAP_RELOADING] < 0.5,
		"shots=%d ammo %.1f -> %.1f reloading=%.1f" % [int(snap_shot[SNAP_SHOTS_FIRED]) if snap_shot.size() > SNAP_SHOTS_FIRED else -1,
			ammo_before, snap_shot[SNAP_AMMO] if snap_shot.size() > SNAP_AMMO else -1.0, snap_shot[SNAP_RELOADING] if snap_shot.size() > SNAP_RELOADING else -1.0])

	# --- B opens the searchable weapon picker; Esc closes it without leaving the drill.
	await _press_key(KEY_B)
	var cat_raw: Variant = _hud.get("_weapons")
	var catalogue: Array = cat_raw as Array if cat_raw is Array else []
	var all_raw: Variant = _hud.get("_picker_matches")
	var all_matches: Array = all_raw as Array if all_raw is Array else []
	_ok("v040_picker_opens_on_b", bool(_hud.call("is_weapon_picker_open")) and bool(_hud.get("_picker_open")) and catalogue.size() == 66 and all_matches.size() == 66,
		"open=%s catalogue=%d matches=%d" % [bool(_hud.call("is_weapon_picker_open")), catalogue.size(), all_matches.size()])
	await _press_key(KEY_ESCAPE)
	_ok("v040_picker_esc_closes_keeps_drill", not bool(_hud.call("is_weapon_picker_open")) and bool(_main.get("_active")) and str(runner.call("current_drill_id")) == D01,
		"open=%s active=%s drill=%s" % [bool(_hud.call("is_weapon_picker_open")), bool(_main.get("_active")), str(runner.call("current_drill_id"))])

	# --- Type to filter, Backspace, Down, Enter -> the highlighted weapon is equipped live.
	var orig_override: String = str(_main.get("_weapon_override"))
	var meta0: Dictionary = _main.get("_meta") if _main.get("_meta") is Dictionary else {}
	var orig_weapon: String = str(meta0.get("weapon", ""))
	await _press_key(KEY_B)
	for ch in "shotgun":
		_hud.call("weapon_picker_key", 0, int(ch.unicode_at(0)))
	await _frames(1)
	var filter_typed: String = str(_hud.get("_picker_filter"))
	var typed_raw: Variant = _hud.get("_picker_matches")
	var typed_matches: Array = typed_raw as Array if typed_raw is Array else []
	await _press_key(KEY_BACKSPACE)
	await _frames(1)
	var filter_bs: String = str(_hud.get("_picker_filter"))
	await _press_key(KEY_DOWN)
	await _frames(1)
	var picked: String = str(_hud.call("weapon_picker_selected"))
	var highlight: int = int(_hud.get("_picker_highlight"))
	_ok("v040_picker_filter_type_backspace_down", filter_typed == "shotgun" and typed_matches.size() >= 2 and typed_matches.size() < 66 and filter_bs == "shotgu" and highlight == 1 and not picked.is_empty(),
		"typed='%s' typed_matches=%d after_backspace='%s' highlight=%d picked='%s'" % [filter_typed, typed_matches.size(), filter_bs, highlight, picked])
	await _press_key(KEY_ENTER)
	await _frames(3)
	var meta_after: Dictionary = _main.get("_meta") if _main.get("_meta") is Dictionary else {}
	_ok("v040_picker_enter_equips_weapon", not picked.is_empty() and not bool(_hud.call("is_weapon_picker_open")) and str(meta_after.get("weapon", "")) == picked and str(runner.call("current_drill_id")) == D01 and bool(_main.get("_active")),
		"picked='%s' meta.weapon='%s' open=%s active=%s" % [picked, str(meta_after.get("weapon", "")), bool(_hud.call("is_weapon_picker_open")), bool(_main.get("_active"))])
	# Restore the previous loadout so the rest of the run uses the default weapon choice.
	_main.call("_on_weapon_changed", orig_override)
	if not orig_weapon.is_empty():
		_hud.call("set_weapon", orig_weapon)
	if _shell != null and _shell.has_method("sync_weapon_selection"):
		_shell.call("sync_weapon_selection", orig_override)
	await _frames(2)

	# --- G toggles the recoil ghost overlay (drawn while on) and persists [hud] recoil_ghost.
	await _press_key(KEY_G)
	await _frames(3)
	var cfg_g := ConfigFile.new()
	var cfg_g_ok: int = cfg_g.load(SETTINGS_PATH)
	var ghost_check: BaseButton = view.get("_recoil_ghost_check") as BaseButton if view != null else null
	_ok("v040_g_toggles_recoil_ghost", bool(_hud.get("_recoil_ghost")) and cfg_g_ok == OK and bool(cfg_g.get_value("hud", "recoil_ghost", false)) and ghost_check != null and ghost_check.button_pressed,
		"ghost=%s persisted=%s settings_check=%s" % [bool(_hud.get("_recoil_ghost")), bool(cfg_g.get_value("hud", "recoil_ghost", false)), str(ghost_check.button_pressed) if ghost_check != null else "null"])
	await _press_key(KEY_G)
	await _frames(3)
	var cfg_g2 := ConfigFile.new()
	var cfg_g2_ok: int = cfg_g2.load(SETTINGS_PATH)
	_ok("v040_g_toggles_recoil_ghost_off", not bool(_hud.get("_recoil_ghost")) and cfg_g2_ok == OK and not bool(cfg_g2.get_value("hud", "recoil_ghost", true)) and ghost_check != null and not ghost_check.button_pressed,
		"ghost=%s persisted=%s settings_check=%s" % [bool(_hud.get("_recoil_ghost")), bool(cfg_g2.get_value("hud", "recoil_ghost", true)), str(ghost_check.button_pressed) if ghost_check != null else "null"])

	# --- Vibrant graphics preset: listed in the Settings dropdown, and applying it switches the
	#     OTLWorldEnv colour grade to vibrant (saturation 1.42, contrast 1.22, stronger glow).
	#     Switching back restores the tuned baseline grade (saturation 1.12) for Balanced/Ultra.
	# (The Settings dropdown is now an OTLToggleGroup of toggle chips; the API is the same.)
	var gfx_opt: Variant = view.get("_graphics_option") if view != null else null
	var gfx_cfg_before: Dictionary = view.call("graphics_config") if view != null and view.has_method("graphics_config") else {}
	var gfx_items: int = int(gfx_opt.get("item_count")) if gfx_opt != null else -1
	var vibrant_listed: bool = gfx_opt != null and gfx_items == 5 and str(gfx_opt.call("get_item_text", 4)).begins_with("Vibrant")
	var rig: Variant = _main.get("_rig")
	var wenv: Variant = rig.call("get_world_env") if rig != null and rig.has_method("get_world_env") else null
	_main.call("_apply_graphics", {"preset": "vibrant", "low_latency": false, "background": str(gfx_cfg_before.get("background", "dusk"))})
	var active_gfx: Dictionary = _main.get("_graphics") if _main.get("_graphics") is Dictionary else {}
	var env_v: Environment = wenv.built_environment if wenv != null and wenv.get("built_environment") != null else null
	var grade_v: String = str(wenv.call("get_color_grade")) if wenv != null else "null"
	var vibrant_ok: bool = (vibrant_listed and str(active_gfx.get("preset", "")) == "vibrant" and env_v != null
		and grade_v == "vibrant" and absf(env_v.adjustment_saturation - 1.42) < 0.01 and absf(env_v.adjustment_contrast - 1.22) < 0.01
		and absf(env_v.glow_intensity - 0.58) < 0.01 and env_v.ssil_enabled)
	_ok("v040_vibrant_preset_applies_grade", vibrant_ok,
		"listed=%s items=%d preset=%s grade=%s sat=%s contrast=%s glow=%s ssil=%s" % [str(vibrant_listed), gfx_items,
			str(active_gfx.get("preset", "")), grade_v,
			str(env_v.adjustment_saturation) if env_v != null else "null", str(env_v.adjustment_contrast) if env_v != null else "null",
			str(env_v.glow_intensity) if env_v != null else "null", str(env_v.ssil_enabled) if env_v != null else "null"])
	# Restore whatever preset was active before this check (default: Balanced, baseline grade).
	_main.call("_apply_graphics", gfx_cfg_before)
	var active_gfx2: Dictionary = _main.get("_graphics") if _main.get("_graphics") is Dictionary else {}
	var grade_back: String = str(wenv.call("get_color_grade")) if wenv != null else "null"
	var sat_back: float = env_v.adjustment_saturation if env_v != null else -1.0
	var glow_back: float = env_v.glow_intensity if env_v != null else -1.0
	_ok("v040_vibrant_preset_restores_baseline", wenv != null and grade_back == "default"
		and absf(sat_back - 1.12) < 0.01 and absf(glow_back - 0.42) < 0.01
		and str(active_gfx2.get("preset", "")) == str(gfx_cfg_before.get("preset", "balanced")),
		"grade=%s sat=%.3f glow=%.3f preset=%s (was %s)" % [grade_back, sat_back, glow_back,
			str(active_gfx2.get("preset", "")), str(gfx_cfg_before.get("preset", "?"))])

	# --- Settings toggle: realistic magazine caps -> mag_cap becomes the magazine, HUD swaps to ammo / reserve.
	var mag_check: BaseButton = view.get("_realistic_mag_check") as BaseButton if view != null else null
	if mag_check != null:
		mag_check.button_pressed = true
	await _frames(5)
	var snap_cap: PackedFloat32Array = _snap()
	var lbl_ammo_cap: Label = _hud.get("_lbl_ammo") as Label
	var cap_cfg := ConfigFile.new()
	var cap_loaded: int = cap_cfg.load(SETTINGS_PATH)
	_ok("v040_realistic_cap_toggle_on", mag_check != null and snap_cap.size() >= 46 and snap_cap[SNAP_MAG_CAP] > 0.5
		and lbl_ammo_cap != null and not lbl_ammo_cap.text.begins_with("BOTTOMLESS") and lbl_ammo_cap.text.contains(" / ")
		and cap_loaded == OK and bool(cap_cfg.get_value("hud", "realistic_mag_cap", false)),
		"check=%s mag_cap=%.1f ammo='%s' persisted=%s" % [str(mag_check != null), snap_cap[SNAP_MAG_CAP] if snap_cap.size() > SNAP_MAG_CAP else -1.0,
			lbl_ammo_cap.text if lbl_ammo_cap != null else "null", bool(cap_cfg.get_value("hud", "realistic_mag_cap", false))])
	if mag_check != null:
		mag_check.button_pressed = false
	await _frames(5)
	var snap_back: PackedFloat32Array = _snap()
	var lbl_ammo_back: Label = _hud.get("_lbl_ammo") as Label
	var cap_cfg2 := ConfigFile.new()
	var cap_loaded2: int = cap_cfg2.load(SETTINGS_PATH)
	_ok("v040_realistic_cap_toggle_off", snap_back.size() >= 46 and absf(snap_back[SNAP_MAG_CAP]) < 0.5
		and lbl_ammo_back != null and lbl_ammo_back.text.begins_with("BOTTOMLESS")
		and cap_loaded2 == OK and not bool(cap_cfg2.get_value("hud", "realistic_mag_cap", true)),
		"mag_cap=%.1f ammo='%s' persisted=%s" % [snap_back[SNAP_MAG_CAP] if snap_back.size() > SNAP_MAG_CAP else -1.0,
			lbl_ammo_back.text if lbl_ammo_back != null else "null", bool(cap_cfg2.get_value("hud", "realistic_mag_cap", true))])
	await _press_key(KEY_ESCAPE)
	await _frames(4)

	# --- Drill #29 (multi-pellet shotgun): one shell -> pellets_last 8, HUD pellet readout text.
	# Clear any Play hub weapon override (user://settings.cfg [weapon] id) so #29 fields its own shotgun.
	_main.call("_on_weapon_changed", "")
	await _frames(2)
	_start_drill(D29)
	var tw: int = Time.get_ticks_msec()
	while Time.get_ticks_msec() - tw < 3000:
		if bool(_main.get("_active")) and str(runner.call("current_drill_id")) == D29:
			break
		await get_tree().process_frame
	await _frames(4)
	var t29: int = Time.get_ticks_msec()
	while _visible_target_count() == 0 and Time.get_ticks_msec() - t29 < 3000:
		await get_tree().process_frame
	var d29_meta: Dictionary = _main.get("_meta") if _main.get("_meta") is Dictionary else {}
	await _click_left(3)
	await _frames(3)
	var snap29: PackedFloat32Array = _snap()
	var pellet_text: String = str(_hud.get("_pellet_text"))
	_ok("v040_d29_pellet_readout", str(runner.call("current_drill_id")) == D29 and snap29.size() >= 46 and int(snap29[SNAP_PELLETS_LAST]) == 8 and pellet_text.contains("pellets") and pellet_text.contains("/8"),
		"drill=%s weapon=%s pellets_last=%.0f pellet_text='%s'" % [str(runner.call("current_drill_id")), str(d29_meta.get("weapon", "?")), snap29[SNAP_PELLETS_LAST] if snap29.size() > SNAP_PELLETS_LAST else -1.0, pellet_text])
	# Per-pellet impact markers: get_pellet_marks() reports one [dx, dy, landed] entry per pellet
	# and the HUD fetched the same set when the shell fired.
	var marks_raw: Variant = JSON.parse_string(str(runner.call("get_pellet_marks")))
	var marks_dict: Dictionary = marks_raw as Dictionary if marks_raw is Dictionary else {}
	var marks_arr: Array = marks_dict.get("marks", []) as Array if marks_dict.get("marks", []) is Array else []
	var marks_landed: int = 0
	var marks_first: Array = marks_arr[0] as Array if not marks_arr.is_empty() and marks_arr[0] is Array else []
	for m in marks_arr:
		if m is Array and (m as Array).size() == 3 and float((m as Array)[2]) > 0.5:
			marks_landed += 1
	var hud_marks: Array = _hud.get("_pellet_marks") as Array if _hud.get("_pellet_marks") is Array else []
	var pellet_hits29: int = int(snap29[45]) if snap29.size() > 45 else -1
	_ok("v040_d29_pellet_marks", int(marks_dict.get("pellets", 0)) == 8 and marks_arr.size() == 8 and marks_first.size() == 3
		and int(marks_dict.get("hits", -1)) == pellet_hits29 and marks_landed == pellet_hits29
		and hud_marks.size() == 8 and bool(_hud.get("_now_ms")) and int(_hud.get("_pellet_show_until_ms")) > 0,
		"pellets=%s hits=%s marks=%d landed=%d snapshot_hits=%d hud_marks=%d first=%s" % [str(marks_dict.get("pellets", "?")), str(marks_dict.get("hits", "?")), marks_arr.size(), marks_landed, pellet_hits29, hud_marks.size(), str(marks_first)])
	await _press_key(KEY_ESCAPE)
	await _frames(4)
	# Restore the loadout that was saved before this test.
	_main.call("_on_weapon_changed", orig_override)
	if not orig_override.is_empty():
		_hud.call("set_weapon", orig_override)
	if _shell != null and _shell.has_method("sync_weapon_selection"):
		_shell.call("sync_weapon_selection", orig_override)
	await _frames(2)
	var rows_after: int = _row_count()
	_ok("v040_no_rows_written", rows_after == rows_before and str(_shell.get("_current_screen")) == "hub",
		"telemetry rows %d -> %d screen=%s" % [rows_before, rows_after, str(_shell.get("_current_screen")) if _shell != null else "?"])


# ---------------------------------------------------------------------------
# UI refresh (v0.5 pass) — every short dropdown is an OTLToggleGroup of toggle
# chips, glass card surfaces + ambient backdrop, and a live-switchable UI theme
# (6 palettes). The in-drill HUD keeps its fixed dark HUD_* palette.
# ---------------------------------------------------------------------------

func _tg_items(tg: Variant) -> int:
	return int(tg.get("item_count")) if tg != null else -1


func _tg_text(tg: Variant, index: int) -> String:
	return str(tg.call("get_item_text", index)) if tg != null else ""


func _tg_selected(tg: Variant) -> int:
	return int(tg.get("selected")) if tg != null else -999


func _count_option_buttons(root: Node) -> int:
	if root == null:
		return 0
	var n: int = 1 if root is OptionButton else 0
	for c in root.get_children():
		n += _count_option_buttons(c)
	return n


func _test_ui_refresh() -> void:
	if _shell == null or _hud == null or runner == null:
		_ok("v050_ui_ready", false, "shell/hud/runner missing")
		return
	var start_theme: String = str(_shell.call("ui_theme"))
	var start_ok: bool = Tokens.THEME_ORDER.has(start_theme) and start_theme == Tokens.theme_key()
	_shell.call("show_screen", "settings")
	await _frames(3)
	var view: Node = _shell.get("_settings") as Node
	var hub: Node = _shell.get("_play_hub") as Node
	var cal: Node = _shell.get("_calibrator") as Node
	_ok("v050_ui_ready", view != null and hub != null and cal != null and start_ok,
		"view=%s hub=%s cal=%s theme=%s token_key=%s" % [str(view != null), str(hub != null), str(cal != null), start_theme, Tokens.theme_key()])
	if view == null or hub == null or cal == null:
		return

	# --- 1. Short dropdowns are now OTLToggleGroup toggle chips.
	var tg_rail: Variant = _shell.get("_preset_option")
	var tg_hub: Variant = hub.get("_preset_filter")
	var tg_theme: Variant = view.get("_theme_group")
	var tg_aim: Variant = view.get("_aim_game_option")
	var tg_aspect: Variant = view.get("_aspect_option")
	var tg_gfx: Variant = view.get("_graphics_option")
	var tg_bg: Variant = view.get("_background_option")
	var tg_ruler: Variant = cal.get("_dpi_ruler")
	var tg_caspect: Variant = cal.get("_aspect")
	var tg_aimmode: Variant = cal.get("_aim_mode")
	var tg_pairs: Array = [
		["rail_preset", tg_rail], ["hub_preset_filter", tg_hub], ["settings_theme", tg_theme],
		["settings_aim_game", tg_aim], ["settings_aspect", tg_aspect], ["settings_graphics", tg_gfx],
		["settings_background", tg_bg], ["calibrator_dpi_ruler", tg_ruler],
		["calibrator_aspect", tg_caspect], ["calibrator_aim_mode", tg_aimmode],
	]
	var tg_bad: PackedStringArray = PackedStringArray()
	for pair in tg_pairs:
		var node: Variant = pair[1]
		if not (node is Node) or (node as Node).get_script() != ToggleGroup:
			tg_bad.append(str(pair[0]))
	_ok("v050_toggle_groups_replace_dropdowns", tg_bad.is_empty(), "not_toggle_group=[%s] of %d" % [", ".join(tg_bad), tg_pairs.size()])

	# --- 2. No OptionButton remains in the nav rail, Play Hub or Settings (the Calibrator
	#        keeps its long from/to game + scope lists as dropdowns).
	var opt_rail: int = _count_option_buttons(_shell.get("_rail") as Node)
	var opt_hub: int = _count_option_buttons(hub)
	var opt_settings: int = _count_option_buttons(view)
	_ok("v050_no_option_buttons_in_shell_hub_settings", opt_rail == 0 and opt_hub == 0 and opt_settings == 0,
		"rail=%d hub=%d settings=%d" % [opt_rail, opt_hub, opt_settings])

	# --- 3. Chip lists + selection mirror the old option lists.
	var gfx_keys: Array[String] = ["performance", "balanced", "quality", "ultra", "vibrant"]
	var rail_ok: bool = _tg_items(tg_rail) == 4 and _tg_text(tg_rail, 0) == "Tactical FPS" and _tg_text(tg_rail, 3) == "Extraction" and _tg_selected(tg_rail) >= 0
	var hub_ok: bool = _tg_items(tg_hub) == 5 and _tg_text(tg_hub, 0) == "All presets" and _tg_selected(tg_hub) >= 0
	var theme_ok: bool = _tg_items(tg_theme) == 6 and _tg_text(tg_theme, 0) == "Midnight Amber" and _tg_text(tg_theme, 5) == "Daylight Frost" and _tg_selected(tg_theme) == Tokens.THEME_ORDER.find(start_theme)
	var aim_n: int = _tg_items(tg_aim)
	var aim_ok: bool = aim_n >= 1 and _tg_selected(tg_aim) >= 0 and _tg_selected(tg_aim) < aim_n
	var aspect_ok: bool = _tg_items(tg_aspect) == 4 and _tg_selected(tg_aspect) == clampi(int(view.get("_aspect_index")), 0, 3) and _tg_text(tg_aspect, 2) == "16:10" and _tg_text(tg_aspect, 1) == "4:3 stretched"
	var gfx_ok: bool = _tg_items(tg_gfx) == 5 and _tg_text(tg_gfx, 4) == "Vibrant" and _tg_selected(tg_gfx) == maxi(0, gfx_keys.find(str(view.get("_graphics_preset"))))
	var bg_ok: bool = _tg_items(tg_bg) == 6 and _tg_text(tg_bg, 0) == "Dusk" and _tg_selected(tg_bg) >= 0 and _tg_selected(tg_bg) < 6
	var cal_ok: bool = _tg_items(tg_ruler) == 4 and _tg_items(tg_caspect) == 4 and _tg_items(tg_aimmode) == 5 and _tg_selected(tg_ruler) >= 0 and _tg_selected(tg_caspect) >= 0 and _tg_selected(tg_aimmode) >= 0
	_ok("v050_toggle_group_items", rail_ok and hub_ok and theme_ok and aim_ok and aspect_ok and gfx_ok and bg_ok and cal_ok,
		"rail=%d/%s hub=%d/%s theme=%d/%s[%d] aim=%d sel=%d aspect=%s gfx=%s bg=%s cal=%s" % [_tg_items(tg_rail), _tg_text(tg_rail, 0), _tg_items(tg_hub), _tg_text(tg_hub, 0), _tg_items(tg_theme), _tg_text(tg_theme, 5), _tg_selected(tg_theme), aim_n, _tg_selected(tg_aim), str(aspect_ok), str(gfx_ok), str(bg_ok), str(cal_ok)])

	# --- 4. Glassmorphism: translucent card fill + hairline border + soft shadow, drawn
	#        over the ambient backdrop (two accent glows).
	var card_sb: StyleBoxFlat = ThemeBuilder.card_style()
	var backdrop: Variant = _shell.get("_backdrop")
	var backdrop_script: Script = (backdrop as Node).get_script() if backdrop is Node else null
	var backdrop_ok: bool = (backdrop is Control and (backdrop as Control).is_inside_tree()
		and backdrop_script != null and str(backdrop_script.resource_path).ends_with("ambient_backdrop.gd")
		and (backdrop as Control).mouse_filter == Control.MOUSE_FILTER_IGNORE)
	var glass_ok: bool = (card_sb != null and card_sb.bg_color.a > 0.05 and card_sb.bg_color.a < 0.97
		and card_sb.border_color.a > 0.02 and card_sb.shadow_size > 0 and card_sb.corner_radius_top_left >= Tokens.RADIUS_LG)
	_ok("v050_glass_surfaces", glass_ok and backdrop_ok,
		"card_bg_a=%.2f border_a=%.2f shadow=%d radius=%d backdrop=%s" % [
			card_sb.bg_color.a if card_sb != null else -1.0, card_sb.border_color.a if card_sb != null else -1.0,
			card_sb.shadow_size if card_sb != null else -99, card_sb.corner_radius_top_left if card_sb != null else -99, str(backdrop_ok)])

	# --- 5. Live theme switch by clicking a chip in Settings: aurora (violet glass).
	#        Tokens update, the shell Theme is rebuilt, chrome + every view are rebuilt.
	var target: String = "aurora" if start_theme != "aurora" else "ocean"
	var idx_target: int = Tokens.THEME_ORDER.find(target)
	var exp_sw: Array[Color] = Tokens.theme_swatch(target)
	var old_theme: Theme = _shell.get("theme") as Theme
	var old_view_id: int = view.get_instance_id()
	var old_hub_id: int = hub.get_instance_id()
	var chip_t: Button = (tg_theme as Node).get_child(idx_target) as Button
	chip_t.emit_signal("pressed")
	await _frames(3)
	view = _shell.get("_settings") as Node
	hub = _shell.get("_play_hub") as Node
	cal = _shell.get("_calibrator") as Node
	var cfg_a := ConfigFile.new()
	var cfg_a_ok: int = cfg_a.load(SETTINGS_PATH)
	var rail_style: StyleBox = (_shell.get("_rail") as PanelContainer).get_theme_stylebox("panel") if _shell.get("_rail") is PanelContainer else null
	var wordmark: Label = _shell.get("_wordmark") as Label
	var new_tg_theme: Variant = view.get("_theme_group") if view != null else null
	var hub_rebuilt: bool = hub != null and hub.get_instance_id() != old_hub_id
	var new_theme: Theme = _shell.get("theme") as Theme
	var theme_obj_new: bool = new_theme != null and new_theme != old_theme
	var view_rebuilt: bool = view != null and view.get_instance_id() != old_view_id
	var aurora_ok: bool = (str(_shell.call("ui_theme")) == target and Tokens.theme_key() == target
		and Tokens.ACCENT.is_equal_approx(exp_sw[2]) and Tokens.BG.is_equal_approx(exp_sw[0])
		and theme_obj_new and view_rebuilt and str(view.get("_ui_theme")) == target
		and _tg_selected(new_tg_theme) == idx_target
		and cfg_a_ok == OK and str(cfg_a.get_value("ui", "theme", "")) == target
		and hub_rebuilt
		and rail_style is StyleBoxFlat and (rail_style as StyleBoxFlat).bg_color.is_equal_approx(Tokens.SURFACE_1)
		and wordmark != null and wordmark.get_theme_color("font_color").is_equal_approx(Tokens.ACCENT))
	_ok("v050_theme_switch_" + target, aurora_ok,
		"theme=%s token=%s accent=%s theme_obj_new=%s view_new=%s view_theme=%s sel=%d cfg=%s hub_new=%s rail=%s wordmark=%s" % [
			str(_shell.call("ui_theme")), Tokens.theme_key(), Tokens.ACCENT.to_html(false), str(theme_obj_new), str(view_rebuilt),
			str(view.get("_ui_theme")) if view != null else "null", _tg_selected(new_tg_theme),
			str(cfg_a.get_value("ui", "theme", "?")), str(hub_rebuilt),
			str(rail_style is StyleBoxFlat and (rail_style as StyleBoxFlat).bg_color.is_equal_approx(Tokens.SURFACE_1)),
			str(wordmark != null and wordmark.get_theme_color("font_color").is_equal_approx(Tokens.ACCENT))])
	if view == null:
		return

	# --- 6. Light theme: tokens flip to the light palette while the in-drill HUD keeps
	#        its fixed dark HUD_* colours (readable over the arena).
	var hud_title: Label = _hud.get("_lbl_title") as Label
	var hud_col_before: Color = hud_title.get_theme_color("font_color") if hud_title != null else Color.BLACK
	var tg_theme2: Variant = view.get("_theme_group")
	var idx_light: int = Tokens.THEME_ORDER.find("daylight")
	var light_sw: Array[Color] = Tokens.theme_swatch("daylight")
	((tg_theme2 as Node).get_child(idx_light) as Button).emit_signal("pressed")
	await _frames(3)
	view = _shell.get("_settings") as Node
	hub = _shell.get("_play_hub") as Node
	var hint: Label = view.get("_theme_hint") as Label if view != null else null
	var hud_col_after: Color = hud_title.get_theme_color("font_color") if hud_title != null else Color.WHITE
	var light_ok: bool = (str(_shell.call("ui_theme")) == "daylight" and Tokens.theme_key() == "daylight"
		and Tokens.BG.is_equal_approx(light_sw[0]) and Tokens.TEXT.is_equal_approx(light_sw[4])
		and Tokens.BG.get_luminance() > 0.7
		and hud_col_after.is_equal_approx(Tokens.HUD_TEXT) and hud_col_after.is_equal_approx(hud_col_before)
		and not Tokens.HUD_TEXT.is_equal_approx(Tokens.TEXT)
		and hint != null and hint.text.contains("Daylight Frost"))
	_ok("v050_daylight_tokens_hud_fixed", light_ok,
		"theme=%s bg=%s text=%s lum=%.2f hud_before=%s hud_after=%s hud_text=%s hint='%s'" % [
			str(_shell.call("ui_theme")), Tokens.BG.to_html(false), Tokens.TEXT.to_html(false), Tokens.BG.get_luminance(),
			hud_col_before.to_html(false), hud_col_after.to_html(false), Tokens.HUD_TEXT.to_html(false), hint.text if hint != null else "null"])
	if view == null:
		return

	# --- 7. select() is silent (no rebuild); clicking a chip switches. Back to midnight
	#        (the default theme, which _test_settings_reset expects active).
	var tg_theme3: Variant = view.get("_theme_group")
	var idx_mid: int = Tokens.THEME_ORDER.find("midnight")
	var view_id_pre: int = view.get_instance_id()
	# Silent select of a chip OTHER than the one clicked next (clicking the already-selected
	# chip is a no-op by design), so the following click is a real user switch.
	var idx_silent: int = 1 if idx_mid != 1 else 2
	(tg_theme3 as Node).call("select", idx_silent)
	await _frames(2)
	var silent_ok: bool = str(_shell.call("ui_theme")) == "daylight" and view.get_instance_id() == view_id_pre and _tg_selected(tg_theme3) == idx_silent
	((tg_theme3 as Node).get_child(idx_mid) as Button).emit_signal("pressed")
	await _frames(3)
	view = _shell.get("_settings") as Node
	var cfg_m := ConfigFile.new()
	var cfg_m_ok: int = cfg_m.load(SETTINGS_PATH)
	var mid_ok: bool = (str(_shell.call("ui_theme")) == "midnight" and Tokens.theme_key() == "midnight"
		and Tokens.BG.is_equal_approx(Color("0a0c10")) and Tokens.ACCENT.is_equal_approx(Color("ffb224"))
		and cfg_m_ok == OK and str(cfg_m.get_value("ui", "theme", "")) == "midnight"
		and view != null and str(view.get("_ui_theme")) == "midnight" and _tg_selected(view.get("_theme_group")) == idx_mid)
	_ok("v050_theme_back_to_midnight", silent_ok and mid_ok,
		"silent=%s theme=%s token=%s bg=%s accent=%s cfg=%s view_theme=%s" % [str(silent_ok), str(_shell.call("ui_theme")), Tokens.theme_key(),
			Tokens.BG.to_html(false), Tokens.ACCENT.to_html(false), str(cfg_m.get_value("ui", "theme", "?")), str(view.get("_ui_theme")) if view != null else "null"])

	_shell.call("show_screen", "hub")
	await _frames(2)


# ---------------------------------------------------------------------------
# v1.0.0 Sightline: branding, tactile component library, toasts, profile codes.
# ---------------------------------------------------------------------------

func _v100_collect(node: Node, out: Dictionary) -> void:
	if node == null:
		return
	var scr: Script = node.get_script() as Script
	if scr != null:
		var path: String = scr.resource_path
		if path.ends_with("ui/components/squash_toggle.gd"):
			(out["squash"] as Array).append(node)
		elif path.ends_with("ui/components/precision_slider.gd"):
			(out["slider"] as Array).append(node)
		elif path.ends_with("ui/components/tactile_button.gd"):
			(out["tactile"] as Array).append(node)
		elif path.ends_with("ui/components/segmented_pill_group.gd"):
			(out["pills"] as Array).append(node)
	if node is CheckButton:
		(out["stock_check"] as Array).append(node)
	if node is HSlider:
		(out["stock_slider"] as Array).append(node)
	for c in node.get_children():
		_v100_collect(c, out)


func _test_v100_components() -> void:
	if _shell == null or _hud == null:
		_ok("v100_ready", false, "shell/hud missing")
		return
	var TactileButton: GDScript = load("res://ui/components/tactile_button.gd") as GDScript
	var SquashToggle: GDScript = load("res://ui/components/squash_toggle.gd") as GDScript
	var PrecisionSlider: GDScript = load("res://ui/components/precision_slider.gd") as GDScript
	var ToastHost: GDScript = load("res://ui/components/animated_toast.gd") as GDScript
	var PillGroup: GDScript = load("res://ui/components/segmented_pill_group.gd") as GDScript
	var CrosshairCode: GDScript = load("res://ui/crosshair_code.gd") as GDScript

	# --- 1. Branding: project metadata, emblem + wordmark in the rail, boot splash, user dir.
	var pname: String = str(ProjectSettings.get_setting("application/config/name", ""))
	var pver: String = str(ProjectSettings.get_setting("application/config/version", ""))
	var logo: TextureRect = _shell.get("_logo") as TextureRect
	var wordmark: Label = _shell.get("_wordmark") as Label
	var ver_label: Label = _shell.get("_version_label") as Label
	var splash_path: String = str(ProjectSettings.get_setting("application/boot_splash/image", ""))
	var icon_path: String = str(ProjectSettings.get_setting("application/config/icon", ""))
	var udir: String = OS.get_user_data_dir()
	var logo_ok: bool = logo != null and logo.texture != null and logo.size.x > 20.0
	var brand_ok: bool = (pname == "Sightline" and pver == "1.0.0-rc1" and logo_ok
		and wordmark != null and wordmark.text == "SIGHTLINE"
		and ver_label != null and ver_label.text == "v1.0.0-rc1"
		and bool(ProjectSettings.get_setting("application/boot_splash/show_image", false))
		and splash_path != "" and ResourceLoader.exists(splash_path)
		and icon_path != "" and ResourceLoader.exists(icon_path)
		and udir.get_file() == "Sightline")
	_ok("v100_branding_sightline", brand_ok,
		"name=%s version=%s logo=%s wordmark=%s ver=%s splash=%s(%s) icon=%s user_dir=%s" % [pname, pver, str(logo_ok),
			wordmark.text if wordmark != null else "null", ver_label.text if ver_label != null else "null",
			splash_path, str(splash_path != "" and ResourceLoader.exists(splash_path)), icon_path, udir])

	_shell.call("show_screen", "settings")
	await _frames(6)
	var view: Node = _shell.get("_settings") as Node
	var hub: Node = _shell.get("_play_hub") as Node
	var cal: Node = _shell.get("_calibrator") as Node
	if view == null or hub == null or cal == null:
		_ok("v100_ready", false, "views missing after show_screen(settings)")
		return

	# --- 2. Component inventory: Settings uses the new library everywhere, no stock controls.
	var inv: Dictionary = {"squash": [], "slider": [], "tactile": [], "pills": [], "stock_check": [], "stock_slider": []}
	_v100_collect(view, inv)
	var inv_hub: Dictionary = {"squash": [], "slider": [], "tactile": [], "pills": [], "stock_check": [], "stock_slider": []}
	_v100_collect(hub, inv_hub)
	var n_squash: int = (inv["squash"] as Array).size()
	var n_slider: int = (inv["slider"] as Array).size()
	var n_tactile: int = (inv["tactile"] as Array).size()
	var n_pills: int = (inv["pills"] as Array).size()
	var n_stock: int = (inv["stock_check"] as Array).size() + (inv["stock_slider"] as Array).size()
	var reset_btn: Variant = view.get("_reset_btn")
	var reset_ok: bool = reset_btn is Button and (reset_btn as Node).get_script() == TactileButton and str((reset_btn as Node).get("variant")) == "ghost"
	var quick_btn: Variant = hub.get("_quick_warmup_btn")
	var quick_ok: bool = quick_btn is Button and (quick_btn as Node).get_script() == TactileButton and str((quick_btn as Node).get("variant")) == "primary"
	var inv_ok: bool = n_squash == 5 and n_slider >= 8 and n_tactile >= 2 and n_pills >= 5 and n_stock == 0 and reset_ok and quick_ok and (inv_hub["tactile"] as Array).size() >= 2
	_ok("v100_component_inventory", inv_ok,
		"settings: squash=%d slider=%d tactile=%d pills=%d stock=%d reset_ghost=%s | hub: tactile=%d quick_primary=%s" % [n_squash, n_slider, n_tactile, n_pills, n_stock, str(reset_ok), (inv_hub["tactile"] as Array).size(), str(quick_ok)])

	# --- 3. Segmented pills: sliding indicator sits exactly under the selected theme chip.
	var tg_theme: Variant = view.get("_theme_group")
	var pills_ok: bool = false
	var pill_detail: String = ""
	if tg_theme is Control and tg_theme.get_script() == PillGroup:
		var sel: int = _tg_selected(tg_theme)
		var chip: Button = (tg_theme as Node).get_child(sel) as Button if sel >= 0 and sel < (tg_theme as Node).get_child_count() else null
		var rect: Rect2 = tg_theme.get("_indicator_rect")
		var shown: bool = bool(tg_theme.get("_indicator_shown"))
		pills_ok = chip != null and shown and rect.size.x > 10.0 and absf(rect.position.x - chip.position.x) < 0.6 and absf(rect.position.y - chip.position.y) < 0.6 and absf(rect.size.x - chip.size.x) < 0.6 and absf(rect.size.y - chip.size.y) < 0.6
		pill_detail = "sel=%d shown=%s rect=%s chip=%s" % [sel, str(shown), str(rect), str(Rect2(chip.position, chip.size)) if chip != null else "null"]
	else:
		pill_detail = "theme group is not OTLSegmentedPillGroup"
	_ok("v100_pill_indicator_aligned", pills_ok, pill_detail)

	# --- 4. Squash toggle: reflects state, flipping persists, thumb settles on the new side.
	var dot_btn: BaseButton = view.get("_dot_check") as BaseButton
	var before_dot: bool = bool(view.get("_ch_dot"))
	var dot_reflect_ok: bool = dot_btn != null and dot_btn.get_script() == SquashToggle and dot_btn.button_pressed == before_dot
	dot_btn.button_pressed = not before_dot
	await _frames(2)
	var cfg_d := ConfigFile.new()
	var cfg_d_ok: int = cfg_d.load(SETTINGS_PATH)
	var flip_on_ok: bool = bool(view.get("_ch_dot")) == (not before_dot) and cfg_d_ok == OK and bool(cfg_d.get_value("crosshair", "dot", before_dot)) == (not before_dot)
	await get_tree().create_timer(0.36).timeout
	var thumb_mid: float = float(dot_btn.get("_thumb_t"))
	var thumb_ok: bool = (thumb_mid > 0.9) if not before_dot else (thumb_mid < 0.1)
	dot_btn.button_pressed = before_dot
	await _frames(2)
	var cfg_d2 := ConfigFile.new()
	var cfg_d2_ok: int = cfg_d2.load(SETTINGS_PATH)
	var flip_back_ok: bool = bool(view.get("_ch_dot")) == before_dot and cfg_d2_ok == OK and bool(cfg_d2.get_value("crosshair", "dot", not before_dot)) == before_dot
	dot_btn.call("set_on", before_dot, false)
	var snap_ok: bool = absf(float(dot_btn.get("_thumb_t")) - (1.0 if before_dot else 0.0)) < 0.001
	_ok("v100_squash_toggle", dot_reflect_ok and flip_on_ok and thumb_ok and flip_back_ok and snap_ok,
		"reflect=%s flip_on=%s thumb=%.3f(target %.0f)=%s flip_back=%s set_on_snap=%s" % [str(dot_reflect_ok), str(flip_on_ok), thumb_mid, 0.0 if before_dot else 1.0, str(thumb_ok), str(flip_back_ok), str(snap_ok)])

	# --- 5. Precision slider: API mirror, step snapping, value_changed, silent sync.
	var ch_sliders: Dictionary = view.get("_ch_sliders") as Dictionary
	var len_s: Variant = ch_sliders.get("length")
	var len_api_ok: bool = (len_s is Control and len_s.get_script() == PrecisionSlider and
		is_equal_approx(float(len_s.get("min_value")), 0.0) and is_equal_approx(float(len_s.get("max_value")), 20.0) and
		is_equal_approx(float(len_s.get("step")), 0.5) and str(len_s.get("suffix")) == " px")
	var got: Array = []
	var on_len := func(v: float) -> void: got.append(v)
	(len_s as Control).connect("value_changed", on_len)
	var orig_len: float = float(view.get("_ch_length"))
	len_s.set("value", 9.3)
	await _frames(2)
	var snap_emit_ok: bool = is_equal_approx(float(len_s.get("value")), 9.5) and got.size() == 1 and is_equal_approx(float(got[0]), 9.5) and is_equal_approx(float(view.get("_ch_length")), 9.5)
	len_s.call("set_value_no_signal", orig_len)
	await _frames(1)
	var silent_ok: bool = got.size() == 1 and is_equal_approx(float(len_s.get("value")), orig_len)
	(len_s as Control).disconnect("value_changed", on_len)
	# The silent set left the view at 9.5; a real change must drive it again, then restore.
	var probe_val: float = orig_len + 1.0 if orig_len < 20.0 else orig_len - 1.0
	len_s.set("value", probe_val)
	await _frames(2)
	var mid_ok: bool = is_equal_approx(float(view.get("_ch_length")), probe_val) and is_equal_approx(float(len_s.get("value")), probe_val)
	len_s.set("value", orig_len)
	await _frames(2)
	var restore_ok: bool = mid_ok and is_equal_approx(float(view.get("_ch_length")), orig_len) and is_equal_approx(float(len_s.get("value")), orig_len)
	var fmt_ok: bool = PrecisionSlider.format_number(7.5) == "7.5" and PrecisionSlider.format_number(8.0) == "8" and PrecisionSlider.format_number(0.25) == "0.25"
	_ok("v100_precision_slider", len_api_ok and snap_emit_ok and silent_ok and restore_ok and fmt_ok,
		"api=%s snap+emit=%s(val=%.2f emits=%d state=%.2f) silent=%s restore=%s(mid=%s) fmt=%s" % [str(len_api_ok), str(snap_emit_ok), float(len_s.get("value")), got.size(), float(view.get("_ch_length")), str(silent_ok), str(restore_ok), str(mid_ok), str(fmt_ok)])

	# --- 6. Toast host: floats above the shell, ignores input, shows + clears pills.
	var toasts: Variant = _shell.call("toast_host")
	var toasts_ok: bool = toasts is Control and toasts.get_script() == ToastHost and (toasts as Control).mouse_filter == Control.MOUSE_FILTER_IGNORE
	var toasts_last: bool = toasts is Control and (toasts as Control).get_index() == _shell.get_child_count() - 1
	var host_size: Vector2 = (toasts as Control).size if toasts is Control else Vector2.ZERO
	if toasts is Control and (host_size.x < 2.0 or host_size.y < 2.0):
		host_size = (toasts as Control).get_parent_area_size()
	(toasts as Node).call("clear_toasts")
	await _frames(1)
	var probe: Control = (toasts as Node).call("show_toast", "Probe toast", "info", 0.5) as Control
	await _frames(2)
	var probe_ok: bool = (probe != null and str((toasts as Node).call("newest_text")) == "Probe toast" and int((toasts as Node).call("toast_count")) >= 1 and
		probe.mouse_filter == Control.MOUSE_FILTER_IGNORE and probe.focus_mode == Control.FOCUS_NONE and
		probe.position.x >= 0.0 and probe.position.x + probe.size.x <= host_size.x + 1.0 and
		probe.position.y + probe.size.y <= host_size.y + 1.0 and probe.position.y >= 0.0)
	_ok("v100_toast_host", toasts_ok and toasts_last and probe_ok,
		"script=%s ignore=%s last_child=%s host=%s probe_pos=%s probe_size=%s newest='%s' count=%d" % [str(toasts is Control and toasts.get_script() == ToastHost), str(toasts is Control and (toasts as Control).mouse_filter == Control.MOUSE_FILTER_IGNORE), str(toasts_last), str(host_size), str(probe.position) if probe != null else "null", str(probe.size) if probe != null else "null", str((toasts as Node).call("newest_text")), int((toasts as Node).call("toast_count"))])
	(toasts as Node).call("clear_toasts")
	await _frames(1)
	var cleared_ok: bool = int((toasts as Node).call("toast_count")) == 0 and str((toasts as Node).call("newest_text")) == ""

	# --- 7. Screen transition settles (fade + slide) and decorative motion pauses in drills.
	_shell.call("show_screen", "analytics")
	await get_tree().create_timer(0.32).timeout
	var analytics: Control = _shell.get("_analytics") as Control
	var fade_ok: bool = analytics != null and analytics.modulate.a >= 0.995
	_shell.call("show_screen", "hub")
	await get_tree().create_timer(0.32).timeout
	var hub_fade_ok: bool = hub.modulate.a >= 0.995
	_shell.call("on_drill_started", {"drill_id": "probe"})
	var motion_off_ok: bool = not Tokens.motion_enabled
	_shell.call("on_drill_finished", {})
	var motion_on_ok: bool = Tokens.motion_enabled and bool((_shell as Control).visible)
	_ok("v100_transition_and_motion", cleared_ok and fade_ok and hub_fade_ok and motion_off_ok and motion_on_ok,
		"cleared=%s analytics_fade=%s(%.2f) hub_fade=%s(%.2f) motion_off=%s motion_on=%s" % [str(cleared_ok), str(fade_ok), analytics.modulate.a if analytics != null else -1.0, str(hub_fade_ok), hub.modulate.a, str(motion_off_ok), str(motion_on_ok)])

	# --- 8. Crosshair codes: OTL1 round trip + a real-world profile code through Settings.
	var src_cfg: Dictionary = {"length": 7.5, "gap": 2.0, "thickness": 3.0, "dot": true, "color": Color.html("ff8800"), "outline": false}
	var otl_code: String = str(CrosshairCode.call("encode", src_cfg))
	var rt: Dictionary = CrosshairCode.call("decode", otl_code)
	var rt_cfg: Dictionary = rt.get("cfg", {}) as Dictionary
	var rt_ok: bool = (bool(rt.get("ok", false)) and str(rt.get("format", "")) == "otl1" and
		is_equal_approx(float(rt_cfg.get("length", -1.0)), 7.5) and is_equal_approx(float(rt_cfg.get("gap", -1.0)), 2.0) and
		is_equal_approx(float(rt_cfg.get("thickness", -1.0)), 3.0) and bool(rt_cfg.get("dot", false)) and
		not bool(rt_cfg.get("outline", true)) and (rt_cfg.get("color", Color.BLACK) as Color).to_html(false) == "ff8800" and
		(rt.get("skipped", PackedStringArray()) as PackedStringArray).is_empty() and str(rt.get("error", "x")).is_empty())

	var user_code: String = "0;s;1;P;c;5;h;0;m;1;0l;4;0o;2;0a;1;0f;0;1b;0;S;c;4;o;1"
	var dec: Dictionary = CrosshairCode.call("decode", user_code)
	var dec_cfg: Dictionary = dec.get("cfg", {}) as Dictionary
	var dec_skip: PackedStringArray = dec.get("skipped", PackedStringArray()) as PackedStringArray
	var dec_ok: bool = (bool(dec.get("ok", false)) and str(dec.get("format", "")) == "valorant" and
		is_equal_approx(float(dec_cfg.get("length", -1.0)), 4.0) and is_equal_approx(float(dec_cfg.get("gap", -1.0)), 2.0) and
		is_equal_approx(float(dec_cfg.get("thickness", -1.0)), 2.0) and not bool(dec_cfg.get("dot", true)) and
		(dec_cfg.get("color", Color.BLACK) as Color).to_html(false) == "00ffff" and not bool(dec_cfg.get("outline", true)) and
		dec_skip.has("sniper scope crosshair"))

	_shell.call("show_screen", "settings")
	await _frames(3)
	view = _shell.get("_settings") as Node
	(toasts as Node).call("clear_toasts")
	var code_edit: LineEdit = view.get("_code_edit") as LineEdit
	code_edit.text = user_code
	view.call("_on_code_import")
	await _frames(2)
	var cfg_i := ConfigFile.new()
	var cfg_i_ok: int = cfg_i.load(SETTINGS_PATH)
	var col_i: Color = cfg_i.get_value("crosshair", "color", Color.BLACK) as Color
	var applied_ok: bool = (is_equal_approx(float(view.get("_ch_length")), 4.0) and is_equal_approx(float(view.get("_ch_gap")), 2.0)
		and is_equal_approx(float(view.get("_ch_thickness")), 2.0) and not bool(view.get("_ch_dot")) and bool(view.get("_ch_outline")) == false
		and (view.get("_ch_color") as Color).to_html(false) == "00ffff"
		and cfg_i_ok == OK and is_equal_approx(_cfg_float(cfg_i, "crosshair", "length"), 4.0) and is_equal_approx(_cfg_float(cfg_i, "crosshair", "gap"), 2.0)
		and is_equal_approx(_cfg_float(cfg_i, "crosshair", "thickness"), 2.0) and not bool(cfg_i.get_value("crosshair", "dot", true))
		and not bool(cfg_i.get_value("crosshair", "outline", true)) and col_i.to_html(false) == "00ffff")
	var code_status: Label = view.get("_code_status") as Label
	var status_text: String = code_status.text if code_status != null else ""
	var status_ok: bool = status_text.contains("Valorant profile code imported") and status_text.contains("sniper scope crosshair")
	var import_toast_ok: bool = str((toasts as Node).call("newest_text")) == "Crosshair imported"
	var after_save_toast_ok: bool = false
	if import_toast_ok:
		await get_tree().create_timer(1.0).timeout
		after_save_toast_ok = str((toasts as Node).call("newest_text")) == "Settings saved"
	_ok("v100_crosshair_profile_code", rt_ok and dec_ok and applied_ok and status_ok and import_toast_ok and after_save_toast_ok,
		"otl1=%s(%s) valorant=%s applied=%s status=%s import_toast=%s saved_toast=%s saved_toast='%s' skipped=[%s]" % [str(rt_ok), otl_code, str(dec_ok), str(applied_ok), str(status_ok), str(import_toast_ok), str(after_save_toast_ok), str((toasts as Node).call("newest_text")), ", ".join(dec_skip)])
	# A malformed profile code is rejected with a readable message and changes nothing.
	var bad_edit: LineEdit = view.get("_code_edit") as LineEdit
	bad_edit.text = "0;P;c;9"
	view.call("_on_code_import")
	await _frames(1)
	var bad_status: String = (view.get("_code_status") as Label).text if view.get("_code_status") != null else ""
	var bad_ok: bool = bad_status.contains("colour preset") and is_equal_approx(float(view.get("_ch_length")), 4.0)
	_ok("v100_crosshair_bad_profile_code", bad_ok, "status='%s' length=%.1f" % [bad_status, float(view.get("_ch_length"))])

	(toasts as Node).call("clear_toasts")
	_shell.call("show_screen", "hub")
	await _frames(2)


# ---------------------------------------------------------------------------
# All-32-drills load sweep: configure -> start -> target visible -> R restart -> Esc abort.
# No telemetry rows are written: every drill is aborted with Esc before finishing.
# ---------------------------------------------------------------------------

func _test_all_drills_sweep() -> void:
	if runner == null or _shell == null or _main == null:
		_ok("sweep_all_32_drills", false, "runner/shell/main missing")
		return
	var drills: Dictionary = _parse(str(runner.call("list_drills")))
	var drill_list: Array = drills.get("drills", []) if drills.get("drills", []) is Array else []
	var rows_before: int = _row_count()
	var loaded: int = 0
	var failed: PackedStringArray = PackedStringArray()
	for entry in drill_list:
		if not (entry is Dictionary):
			continue
		var did: String = str((entry as Dictionary).get("id", ""))
		if did.is_empty():
			continue
		var t0: int = Time.get_ticks_msec()
		_shell.emit_signal("drill_requested", did, "tac_fps")
		var active: bool = false
		while Time.get_ticks_msec() - t0 < 2500:
			if bool(_main.get("_active")) and str(runner.call("current_drill_id")) == did:
				active = true
				break
			await get_tree().process_frame
		var meta: Dictionary = _main.get("_meta") if _main.get("_meta") is Dictionary else {}
		var meta_ok: bool = str(meta.get("id", "")) == did
		var snap: PackedFloat32Array = _snap()
		var t1: int = Time.get_ticks_msec()
		while _visible_target_count() == 0 and Time.get_ticks_msec() - t1 < 3000:
			await get_tree().process_frame
		var targets: int = _visible_target_count()
		# R = restart: still active, same drill, snapshot still valid.
		await _press_key(KEY_R)
		await _frames(3)
		var after_r: bool = bool(_main.get("_active")) and str(runner.call("current_drill_id")) == did
		var snap_r: PackedFloat32Array = _snap()
		var r_ok: bool = after_r and snap_r.size() == snap.size()
		# Esc = abort: back to the hub, no row written.
		await _press_key(KEY_ESCAPE)
		await _frames(4)
		var after_esc: bool = not bool(_main.get("_active")) and str(_shell.get("_current_screen")) == "hub"
		var ok: bool = active and meta_ok and snap.size() > 0 and targets > 0 and r_ok and after_esc
		if ok:
			loaded += 1
		else:
			failed.append(did)
		print("SMOKE SWEEP %s %s active=%s meta=%s snap=%d targets=%d R=%s Esc=%s" % [
			"ok" if ok else "FAIL", did, active, meta_ok, snap.size(), targets, r_ok, after_esc])
	# Hub "Quick Warm-Up": one click on the hub toolbar button launches Drill 20 immediately.
	_shell.call("show_screen", "hub")
	await _frames(2)
	var hub: Node = _shell.get("_play_hub") as Node
	var warm_btn: Button = hub.get("_quick_warmup_btn") as Button if hub != null else null
	var warm_ok: bool = false
	var warm_detail: String = "hub=%s button=%s" % [str(hub != null), str(warm_btn != null)]
	if warm_btn != null:
		warm_btn.emit_signal("pressed")
		var tw: int = Time.get_ticks_msec()
		while Time.get_ticks_msec() - tw < 2500:
			if bool(_main.get("_active")) and str(runner.call("current_drill_id")) == "20_cold_start_diagnostic_gauntlet":
				warm_ok = true
				break
			await get_tree().process_frame
		warm_detail = "text='%s' active=%s drill=%s" % [warm_btn.text, str(_main.get("_active")), str(runner.call("current_drill_id"))]
		await _press_key(KEY_ESCAPE)
		await _frames(4)
	_ok("hub_quick_warmup_button", warm_ok and str(_shell.get("_current_screen")) == "hub", warm_detail)

	var rows_after: int = _row_count()
	_ok("sweep_all_32_drills", drill_list.size() == 32 and loaded == 32 and failed.is_empty(),
		"%d/%d drills loaded, target spawned, R restarted, Esc aborted%s" % [loaded, drill_list.size(), (", failing: " + ", ".join(failed)) if not failed.is_empty() else ""])
	_ok("sweep_no_rows_written", rows_after == rows_before, "telemetry rows %d -> %d (all aborted, none finished)" % [rows_before, rows_after])


# ---------------------------------------------------------------------------
# ML Sens Optimizer — sens_report (bridge) -> Optimizer view -> blind A/B -> apply aim
# ---------------------------------------------------------------------------

## Log `count` synthetic, strongly over-flicking sessions into the isolated smoke DB. Every
## session has 5 shots (3 hits, overshoot +0.8°) and sens_cm360 41.56, so the ridge model has
## more than MIN_SESSIONS (3) / MIN_SHOTS (12) to work with and recommends a lower sens.
func _seed_sens_sessions(count: int) -> void:
	if telemetry == null:
		return
	var base_ms: int = int(Time.get_unix_time_from_system() * 1000.0) - count * 120000
	for i in range(count):
		var shots: Array = []
		for k in range(5):
			var hit: bool = k >= 2
			shots.append({
				"index": k,
				"target_id": 1 if hit else 0,
				"hit": hit,
				"headshot": k == 3,
				"reaction_ms": 310.0,
				"error_deg": 0.25 if hit else 1.4,
				"reset_ms": 180.0,
				"distance_m": 18.0,
				"moving": false,
				"on_target": false,
				"overshoot_deg": 0.8,
				"flick_deg": 2.0,
			})
		var payload: Dictionary = {
			"drill_id": D01,
			"drill_number": 1,
			"title": "Static Grid Acquisition",
			"preset": "tac_fps",
			"started_at_unix_ms": base_ms + i * 120000,
			"duration_ms": 60000,
			"score": 800 + i * 10,
			"accuracy": 60.0,
			"ttk_ms": 480.0,
			"avg_reaction_ms": 320.0,
			"overshoot_bias_deg": 0.8,
			"counter_strafe_deadzone_pct": 0.0,
			"recoil_reset_discipline_pct": 0.0,
			"angle_clearing_score": 0.0,
			"tap_cadence_rpm": 0.0,
			"shots_fired": 5,
			"shots_hit": 3,
			"heads_hit": 1,
			"kills": 3,
			"best_combo": 3,
			"sens_cm360": 41.5636,
			"axis_scores": [60.0, 50.0, 0.0, 55.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
			"shots": shots,
		}
		telemetry.call("log_session", JSON.stringify(payload))


func _test_sens_optimizer() -> void:
	if runner == null or telemetry == null or input_cal == null or _shell == null:
		_ok("sens_report_ready", false, "bridges missing")
		return
	# --- bridge: malformed request degrades to {"status":"error"} (never crashes) ---
	var bad: Dictionary = _parse(str(telemetry.call("sens_report", "not json")))
	_ok("sens_report_invalid_json", str(bad.get("status", "")) == "error", "status=%s" % str(bad.get("status", "")))

	# --- seed sessions so the model has a ready window ---
	var rows_before: int = _row_count()
	_seed_sens_sessions(4)
	_ok("sens_seed_rows", _row_count() == rows_before + 4, "rows %d -> %d" % [rows_before, _row_count()])

	_shell.call("show_screen", "optimizer")
	await _frames(3)
	var opt: Control = _shell.call("optimizer_view") as Control
	_ok("optimizer_screen", opt != null and str(_shell.get("_current_screen")) == "optimizer" and opt.visible,
		"screen=%s view=%s" % [str(_shell.get("_current_screen")), str(opt != null)])
	if opt == null:
		return
	opt.call("refresh")
	await _frames(2)
	var report: Dictionary = opt.call("current_report") as Dictionary
	var status: String = str(report.get("status", ""))
	var rec_v: Variant = report.get("recommended", {})
	var rec: Dictionary = rec_v as Dictionary if rec_v is Dictionary else {}
	var delta: float = float(report.get("delta_pct", 0.0))
	var raw_delta: float = float(report.get("raw_delta_pct", 0.0))
	_ok("sens_report_ready", status == "ready" and int(report.get("sessions_used", 0)) >= 3 and int(report.get("shots_used", 0)) >= 12,
		"status=%s sessions=%s shots=%s confidence=%s model=%s" % [status, str(report.get("sessions_used", "?")), str(report.get("shots_used", "?")), str(report.get("confidence", "?")), str(report.get("model", "?"))])
	_ok("sens_report_outputs", _array_size(report.get("outputs", [])) == 2 and str(rec.get("game_id", "")) == "cs2",
		"outputs=%d rec_game=%s rec_sens=%.3f" % [_array_size(report.get("outputs", [])), str(rec.get("game_id", "")), float(rec.get("sens", 0.0))])
	# Over-flicking (positive overshoot) must suggest a LOWER sens = MORE cm/360, capped at ±12 %.
	_ok("sens_report_delta_capped", delta > 0.0 and absf(delta) <= 12.0 + 1e-6 and bool(report.get("capped", false)) == (absf(raw_delta) > 12.0 + 1e-6),
		"delta_pct=%.3f raw_delta_pct=%.3f capped=%s headline=%s" % [delta, raw_delta, str(report.get("capped", false)), str(report.get("headline", ""))])
	var hist: Dictionary = report.get("histogram", {}) as Dictionary if report.get("histogram", {}) is Dictionary else {}
	_ok("sens_report_curve_hist_reasons", _array_size(report.get("curve", [])) == 25 and _array_size(hist.get("bins", [])) == 12 and _array_size(report.get("reasons", [])) >= 2 and _array_size(report.get("history", [])) >= 4,
		"curve=%d hist_bins=%d reasons=%d history=%d" % [_array_size(report.get("curve", [])), _array_size(hist.get("bins", [])), _array_size(report.get("reasons", [])), _array_size(report.get("history", []))])

	# --- view rendered every section from the report ---
	var outputs_row: Node = opt.get("_outputs_row") as Node
	var cards: int = outputs_row.get_child_count() if outputs_row != null else -1
	_ok("optimizer_view_rendered", cards == 2 and opt.get("_curve_plot") != null and opt.get("_hist_plot") != null and opt.get("_history_plot") != null and (opt.get("_apply_status_label") as Label) != null,
		"output_cards=%d curve=%s histogram=%s history=%s" % [cards, str(opt.get("_curve_plot") != null), str(opt.get("_hist_plot") != null), str(opt.get("_history_plot") != null)])
	var reasons_list: Node = opt.get("_reasons_list") as Node
	var hist_list: Node = opt.get("_history_list") as Node
	_ok("optimizer_view_lists", reasons_list != null and reasons_list.get_child_count() >= 2 and hist_list != null and hist_list.get_child_count() >= 4,
		"reason_rows=%d history_rows=%d" % [reasons_list.get_child_count() if reasons_list != null else -1, hist_list.get_child_count() if hist_list != null else -1])

	# --- hub hero card + game-focus pills reflect the same report ---
	_shell.call("show_screen", "hub")
	await _frames(2)
	var hub: Node = _shell.get("_play_hub") as Node
	var hub_report: Dictionary = hub.get("_sens_report") as Dictionary if hub != null else {}
	_ok("hub_sens_hero_ready", hub != null and str(hub_report.get("status", "")) == "ready" and hub.get("_game_pill_btns") is Dictionary and (hub.get("_game_pill_btns") as Dictionary).size() == 3,
		"hero_status=%s pills=%d filter=%s" % [str(hub_report.get("status", "")), (hub.get("_game_pill_btns") as Dictionary).size() if hub != null and hub.get("_game_pill_btns") is Dictionary else -1, str(hub.get("_game_filter")) if hub != null else "?"])
	_shell.call("show_screen", "optimizer")
	await _frames(2)

	# --- blind A/B: both halves of a pair run through the real drill pipeline ---
	var ab_btn: Button = opt.get("_ab_run_btn") as Button
	var ab0: Dictionary = opt.call("ab_state") as Dictionary
	_ok("optimizer_ab_seeded", float(ab0.get("candidate_cm360", 0.0)) > 0.0 and int(ab0.get("round", 0)) == 0 and _array_size(ab0.get("pending", [])) == 0 and ab_btn != null and not ab_btn.disabled,
		"candidate=%.2f cm/360 round=%d button=%s" % [float(ab0.get("candidate_cm360", 0.0)), int(ab0.get("round", 0)), str(ab_btn != null and not ab_btn.disabled)])
	if ab_btn == null:
		return
	var rows_ab0: int = _row_count()
	var cand_flags: Array = []
	var last_cm360: float = 0.0
	for half in range(2):
		ab_btn.emit_signal("pressed")
		await _frames(2)
		var ar: Dictionary = _main.get("_ab_round") as Dictionary if _main.get("_ab_round") is Dictionary else {}
		if half == 0:
			var dpc: float = float(ar.get("deg_per_count", 0.0))
			_ok("ab_round_started", bool(_main.get("_active")) and not ar.is_empty() and str(runner.call("current_drill_id")) == D01 and dpc > 0.0 and float(ar.get("cm360", 0.0)) > 0.0,
				"active=%s drill=%s is_candidate=%s cm360=%.2f deg_per_count=%.5f pair=%s round_index=%s" % [str(bool(_main.get("_active"))), str(runner.call("current_drill_id")), str(ar.get("is_candidate", "?")), float(ar.get("cm360", 0.0)), dpc, str(ar.get("pair", "?")), str(ar.get("round_index", "?"))])
			# The round must run on the override aim model, not [aim]: 100 raw counts of yaw =
			# 100 * deg_per_count (windowed only: mouse capture is a no-op headless).
			if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and dpc > 0.0:
				var yaw0: float = _snap()[SNAP_YAW_DEG]
				var dyaw_raw: float = await _mouse_motion_until(Vector2(100.0, 0.0), SNAP_YAW_DEG, yaw0)
				var moved: float = absf(rad_to_deg(wrapf(deg_to_rad(dyaw_raw), -PI, PI)))
				_ok("ab_round_uses_override_dpc", absf(moved - 100.0 * dpc) < 0.25, "yaw moved %.4f deg, expected %.4f (100 counts x %.5f)" % [moved, 100.0 * dpc, dpc])
		cand_flags.append(bool(ar.get("is_candidate", false)))
		last_cm360 = float(ar.get("cm360", 0.0))
		await _finish_drill_now()
		await _frames(2)
		var abn: Dictionary = opt.call("ab_state") as Dictionary
		var pending_n: int = _array_size(abn.get("pending", []))
		var screen_now: String = str(_shell.get("_current_screen"))
		if half == 0:
			_ok("ab_half1_pending", screen_now == "optimizer" and pending_n == 1 and int(abn.get("round", 0)) == 0 and not bool(_main.get("_active")),
				"screen=%s pending=%d round=%d active=%s" % [screen_now, pending_n, int(abn.get("round", 0)), str(bool(_main.get("_active")))])
		else:
			var decided: int = int(abn.get("wins_candidate", 0)) + int(abn.get("wins_current", 0)) + int(abn.get("ties", 0))
			var reveal_l: Label = opt.get("_ab_reveal_label") as Label
			_ok("ab_pair_judged", screen_now == "optimizer" and pending_n == 0 and int(abn.get("round", 0)) == 1 and decided == 1 and cand_flags.size() == 2 and bool(cand_flags[0]) != bool(cand_flags[1]),
				"screen=%s pending=%d round=%d wins(candidate=%d current=%d ties=%d) order_is_candidate=%s reveal='%s'" % [screen_now, pending_n, int(abn.get("round", 0)), int(abn.get("wins_candidate", 0)), int(abn.get("wins_current", 0)), int(abn.get("ties", 0)), str(cand_flags), reveal_l.text if reveal_l != null else "?"])
	var rows_ab: Array = _recent()
	var new_sens: float = float((rows_ab[0] as Dictionary).get("sens_cm360", 0.0)) if rows_ab.size() > 0 else -1.0
	_ok("ab_rounds_logged_override_sens", _row_count() == rows_ab0 + 2 and absf(new_sens - last_cm360) < 0.01,
		"rows %d -> %d, newest sens_cm360=%.3f (last A/B round cm360=%.3f)" % [rows_ab0, _row_count(), new_sens, last_cm360])

	# --- apply: aim_change_requested -> shell persists [aim] -> main updates the live aim model ---
	var cs2_out: Dictionary = {}
	for entry in (report.get("outputs", []) as Array):
		if entry is Dictionary and str((entry as Dictionary).get("id", "")) == "cs2":
			cs2_out = entry as Dictionary
	var apply_sens: float = float(cs2_out.get("sens", 0.0))
	opt.emit_signal("aim_change_requested", {"game_id": "cs2", "sens": apply_sens, "dpi": 800.0})
	await _frames(2)
	var cfg := ConfigFile.new()
	var cfg_ok: bool = cfg.load(SETTINGS_PATH) == OK
	_ok("apply_aim_persisted", apply_sens > 0.0 and cfg_ok and str(cfg.get_value("aim", "game_id", "")) == "cs2" and absf(float(cfg.get_value("aim", "sens", 0.0)) - apply_sens) < 1e-4 and absf(float(_main.get("_aim_sens")) - apply_sens) < 1e-4,
		"aim.sens=%.3f (recommended %.3f) main._aim_sens=%.3f" % [float(cfg.get_value("aim", "sens", 0.0)) if cfg_ok else -1.0, apply_sens, float(_main.get("_aim_sens"))])
	var analytics: Node = _shell.call("analytics_view") as Node
	_ok("apply_aim_refreshes_views", analytics != null and opt.call("current_report") is Dictionary and not (opt.call("current_report") as Dictionary).is_empty(),
		"optimizer report refetched=%s" % str(not (opt.call("current_report") as Dictionary).is_empty()))
	# Put the harness aim profile back (cs2 1.0 @ 800 DPI) for the tests that follow.
	_shell.call("_on_apply_aim_requested", {"game_id": "cs2", "sens": 1.0, "dpi": 800.0})
	await _frames(2)
	_shell.call("show_screen", "hub")
	await _frames(2)


func _array_size(v: Variant) -> int:
	if v is Array:
		return (v as Array).size()
	return 0


# ---------------------------------------------------------------------------
# Drill #21 — flagship long-range tap & reset + velocity gate
# ---------------------------------------------------------------------------

func _test_drill21() -> void:
	if runner == null:
		return
	var rows_before: int = _row_count()
	_start_drill(D21)
	await _frames(4)
	var meta: Dictionary = _main.get("_meta") if _main.get("_meta") is Dictionary else {}
	var subs: Array = meta.get("sub_modes", []) if meta.get("sub_modes", []) is Array else []
	_ok("d21_active_flagship", bool(_main.get("_active")) and str(runner.call("current_drill_id")) == D21 and bool(meta.get("flagship", false)) and subs.size() == 4,
		"drill=%s flagship=%s sub_modes=%d" % [str(runner.call("current_drill_id")), str(meta.get("flagship", "")), subs.size()])

	var waited: int = 0
	while _visible_target_count() == 0 and waited < 300:
		await get_tree().process_frame
		waited += 1
	_mark("d21_in_drill")

	# --- Stationary tap: recoil meters go live, reset progress recovers --------------------
	var ev_before: int = _events.size()
	# 3 frames down: a 1-frame synthetic press (~5 ms at 180 FPS) can be missed by the polled
	# button state (harness race seen once in the 5-run series); 3 frames is ~15 ms.
	await _click_left(3)
	await _frames(1)
	var snap: PackedFloat32Array = _snap()
	var recoil_pitch_after: float = snap[SNAP_RECOIL_PITCH]
	var reset_min: float = snap[SNAP_RECOIL_RESET]
	var hud_recoil_live: bool = false
	var hud_ms: int = Time.get_ticks_msec()
	while Time.get_ticks_msec() - hud_ms < 2500:
		await get_tree().process_frame
		var s: PackedFloat32Array = _snap()
		reset_min = minf(reset_min, s[SNAP_RECOIL_RESET])
		var hs: Variant = _hud.get("_snapshot") if _hud != null else null
		if hs is PackedFloat32Array and (hs as PackedFloat32Array).size() > SNAP_RECOIL_RESET:
			if float((hs as PackedFloat32Array)[SNAP_RECOIL_RESET]) < 0.99 and float((hs as PackedFloat32Array)[SNAP_RECOIL_RESET]) > 0.0:
				hud_recoil_live = true
		if s[SNAP_RECOIL_RESET] >= 0.999 and Time.get_ticks_msec() - hud_ms > 600:
			break
	var snap_end: PackedFloat32Array = _snap()
	_ok("d21_tap_fired", int(snap_end[SNAP_SHOTS_FIRED]) == 1 and _count_events_since(ev_before, EV_SHOT_FIRED) == 1,
		"shots_fired=%d shot_events=%d" % [int(snap_end[SNAP_SHOTS_FIRED]), _count_events_since(ev_before, EV_SHOT_FIRED)])
	_ok("d21_recoil_kick_live", recoil_pitch_after > 0.0, "recoil_pitch_deg right after tap=%.3f" % recoil_pitch_after)
	_ok("d21_recoil_reset_bar_live", reset_min < 0.99 and snap_end[SNAP_RECOIL_RESET] >= 0.999 and hud_recoil_live,
		"reset progress min=%.3f now=%.3f hud_saw_mid_recovery=%s" % [reset_min, snap_end[SNAP_RECOIL_RESET], hud_recoil_live])
	_ok("d21_stationary_not_blocked", _count_events_since(ev_before, EV_VELOCITY_BLOCKED) == 0, "velocity_blocked_events=%d" % _count_events_since(ev_before, EV_VELOCITY_BLOCKED))

	# --- Moving shot: hold W, wait until the speed gate closes, tap -> VelocityBlocked -----
	var ev_move: int = _events.size()
	var spread_still: float = _snap()[SNAP_SPREAD_DEG]
	await _hold_key(KEY_W, 40)   # ~0.3-0.6 s: player accelerates above the deadzone
	var moving_snap: PackedFloat32Array = _snap()
	var gate_ok_moving: bool = bool(moving_snap[SNAP_SPEED_GATE_OK] > 0.5)
	await _click_left_down()
	await _click_left_up()
	await _frames(2)
	var blocked: int = _count_events_since(ev_move, EV_VELOCITY_BLOCKED)
	var spread_moving: float = _snap()[SNAP_SPREAD_DEG]
	_ok("d21_velocity_gate_blocks", blocked >= 1 and not gate_ok_moving,
		"speed_gate_ok_while_moving=%s velocity_blocked_events=%d" % [gate_ok_moving, blocked])
	_ok("d21_moving_spread_wider", spread_moving > spread_still, "spread still=%.3f deg moving=%.3f deg" % [spread_still, spread_moving])

	# --- Finish: exactly 1 telemetry row, overshoot + shots wired, Analytics updated --------
	_mark("d21_after_moving_shot")
	await _finish_drill_now()
	var rows: Array = _recent()
	_ok("d21_one_row", rows.size() == rows_before + 1, "rows %d -> %d" % [rows_before, rows.size()])
	_mark("d21_finished")
	var result: Dictionary = _parse(str(runner.call("get_result_json")))
	if rows.size() > rows_before:
		var row: Dictionary = rows[0]
		_ok("d21_row_fields", str(row.get("drill_id", "")) == D21 and int(row.get("shots_fired", 0)) >= 2,
			"drill_id=%s shots_fired=%s shots_hit=%s tap_rpm=%s" % [str(row.get("drill_id", "")), str(row.get("shots_fired", "")), str(row.get("shots_hit", "")), str(row.get("tap_cadence_rpm", ""))])
		var cs_pct: float = float(row.get("counter_strafe_deadzone_pct", 100.0))
		_ok("d21_velocity_gate_penalized", cs_pct < 100.0, "counter_strafe_deadzone_pct=%.1f (moving tap counted as blocked)" % cs_pct)
		_ok("d21_row_overshoot_number", row.get("overshoot_bias_deg") != null and absf(float(row.get("overshoot_bias_deg", 0.0)) - float(result.get("overshoot_bias_deg", 0.0))) < 1e-4,
			"row=%.5f result=%.5f" % [float(row.get("overshoot_bias_deg", 0.0)), float(result.get("overshoot_bias_deg", 0.0))])
		var shown: Dictionary = _analytics_result()
		var shown_shots: Array = shown.get("shots", []) if shown.get("shots", []) is Array else []
		_ok("d21_result_shots_match", shown_shots.size() == int(row.get("shots_fired", -1)),
			"analytics result.shots=%d shots_fired=%s" % [shown_shots.size(), str(row.get("shots_fired", ""))])
		var by_id: Dictionary = {}
		for entry in _drills_by_id():
			by_id[str(entry.get("id", ""))] = entry
		var d21: Dictionary = by_id.get(D21, {})
		_ok("d21_meta_flagship", bool(d21.get("flagship", false)) and str(d21.get("axis", "")) == "tap_cadence", "flagship=%s axis=%s" % [str(d21.get("flagship", "")), str(d21.get("axis", ""))])
	var analytics: Node = _shell.get("_analytics") as Node if _shell != null else null
	var heat: Variant = analytics.get("_heatmap") if analytics != null else null
	var ticks: int = 0
	if heat != null and heat.get("shot_overshoots") is PackedFloat32Array:
		ticks = (heat.get("shot_overshoots") as PackedFloat32Array).size()
	var fired_now: int = int(result.get("shots_fired", 0))
	_ok("d21_heatmap_shot_ticks", _shell != null and _shell.get("_current_screen") == "analytics" and heat != null and ticks == fired_now and ticks >= 2,
		"screen=%s shot_ticks=%d shots_fired=%d" % [str(_shell.get("_current_screen")) if _shell != null else "?", ticks, fired_now])


# ---------------------------------------------------------------------------
# Live calibrator: raw accumulator + 3-pass DPI wizard + live capture
# ---------------------------------------------------------------------------

func _cal_submit(view: Node, cx: String, cy: String, drift: String) -> void:
	(view.get("_dpi_counts_x") as LineEdit).text = cx
	(view.get("_dpi_counts_y") as LineEdit).text = cy
	(view.get("_dpi_drift_in") as LineEdit).text = drift
	(view.get("_dpi_record_btn") as Button).emit_signal("pressed")
	await _frames(2)


func _test_calibrator() -> void:
	if input_cal == null or _shell == null:
		_ok("cal_bridge", false, "input_cal or shell missing")
		return
	var was_captured: bool = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	_shell.call("show_screen", "calibrator")
	await _frames(3)
	var view: Node = _shell.get("_calibrator") as Node
	_ok("cal_view_shown", view != null and view.get("_dpi_start_btn") is Button and view.get("_dpi_live_btn") is Button,
		"view=%s" % str(view != null))

	# --- raw_push / raw_drain accumulator (bridge-level) ---
	input_cal.call("raw_reset")
	var t0: int = Time.get_ticks_usec()
	for i in range(20):
		input_cal.call("raw_push", 10.0 if i % 2 == 0 else 9.0, -1.0, t0 + i * 1000)
	input_cal.call("raw_push", NAN, 0.0, t0 + 30000)  # rejected by the bridge (non-finite)
	var raw: Variant = input_cal.call("raw_drain", t0 + 40000)
	var raw_ok: bool = raw is PackedFloat32Array and (raw as PackedFloat32Array).size() >= 5
	var rdx: float = float((raw as PackedFloat32Array)[0]) if raw_ok else 0.0
	var rdy: float = float((raw as PackedFloat32Array)[1]) if raw_ok else 0.0
	var rsamples: int = int((raw as PackedFloat32Array)[2]) if raw_ok else 0
	var rhz: float = float((raw as PackedFloat32Array)[4]) if raw_ok else 0.0
	_ok("cal_raw_accumulator", raw_ok and rsamples == 20 and absf(rdx - 190.0) < 0.01 and absf(rdy + 20.0) < 0.01 and rhz > 100.0,
		"dx=%.1f dy=%.1f samples=%d hz=%.0f" % [rdx, rdy, rsamples, rhz])
	var drained: Variant = input_cal.call("raw_drain", t0 + 50000)
	_ok("cal_raw_drain_empties", drained is PackedFloat32Array and int((drained as PackedFloat32Array)[2]) == 0,
		"samples_after=%d" % (int((drained as PackedFloat32Array)[2]) if drained is PackedFloat32Array else -1))

	if view == null:
		_shell.call("show_screen", "hub")
		return

	# --- pass 1: live capture fills the fields ---
	(view.get("_dpi_nominal") as SpinBox).value = 800.0
	(view.get("_dpi_ruler") as Node).call("select", 0)  # 10 / 20 / 30 cm
	(view.get("_dpi_start_btn") as Button).emit_signal("pressed")
	await _frames(2)
	var st: Dictionary = view.get("_dpi_state") as Dictionary
	_ok("cal_start", bool(st.get("active", false)) and not bool(st.get("done", true)) and int(st.get("total_passes", 0)) == 3 and absf(float(st.get("distance_cm", 0.0)) - 10.0) < 1e-3,
		"active=%s passes=%s distance_cm=%s" % [str(st.get("active", "")), str(st.get("total_passes", "")), str(st.get("distance_cm", ""))])

	var live_done: bool = false
	if _headless:
		print("SMOKE INFO cal_live_capture skipped headless (mouse capture is a no-op)")
	else:
		(view.get("_dpi_live_btn") as Button).emit_signal("pressed")
		await _frames(1)
		var capturing: bool = bool(view.get("_dpi_capturing")) and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
		if capturing:
			for i in range(10):
				_mouse_motion(Vector2(315.0, 0.0))
				await _frames(1)
			await _press_key(KEY_ESCAPE)
			await _frames(2)
			var cx_text: String = (view.get("_dpi_counts_x") as LineEdit).text
			var cy_text: String = (view.get("_dpi_counts_y") as LineEdit).text
			var dr_text: String = (view.get("_dpi_drift_in") as LineEdit).text
			var stopped: bool = not bool(view.get("_dpi_capturing")) and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE
			_ok("cal_live_capture_fills", stopped and absf(cx_text.to_float() - 3150.0) <= 1.0 and absf(cy_text.to_float()) <= 0.01 and absf(dr_text.to_float()) <= 0.01,
				"counts_x=%s counts_y=%s drift_cm=%s stopped=%s samples=%d" % [cx_text, cy_text, dr_text, str(stopped), int(view.get("_cap_samples"))])
			live_done = true
			(view.get("_dpi_record_btn") as Button).emit_signal("pressed")
			await _frames(2)
		else:
			_ok("cal_live_capture_fills", false, "capture did not engage (mouse_mode=%d)" % int(Input.mouse_mode))
	if not live_done:
		await _cal_submit(view, "3150", "0", "0.00")

	# --- passes 2 and 3 (20 cm -> 6300, 30 cm -> 9450 at 800 DPI) ---
	await _cal_submit(view, "6304", "0", "0.05")
	await _cal_submit(view, "9448", "0", "0.08")
	st = view.get("_dpi_state") as Dictionary
	var measured: float = float(st.get("measured_dpi", 0.0))
	_ok("cal_three_pass_done", bool(st.get("done", false)) and absf(measured - 800.0) < 1.0 and float(st.get("deviation_pct", 99.0)) < 0.1 and int(st.get("used_passes", 0)) == 3,
		"measured_dpi=%.2f deviation_pct=%.3f used=%s rejected=%s" % [measured, float(st.get("deviation_pct", 0.0)), str(st.get("used_passes", "")), str(st.get("rejected_passes", ""))])
	_ok("cal_result_panel", absf(float(st.get("compensation_multiplier", 0.0)) - 1.0) < 0.002
		and (view.get("_dpi_res_measured") as Label).text.contains("800"),
		"compensation=%.4f label='%s'" % [float(st.get("compensation_multiplier", 0.0)), (view.get("_dpi_res_measured") as Label).text])

	# --- run 2: one bad pass (7500 instead of 6300) -> outlier rejected; 6 % drift -> retry ---
	(view.get("_dpi_start_btn") as Button).emit_signal("pressed")
	await _frames(2)
	await _cal_submit(view, "3150", "0", "0.60")   # 10 cm, 0.60 cm = 6.0 % drift
	await _cal_submit(view, "7500", "0", "0.05")   # 20 cm, outlier (+19 %)
	await _cal_submit(view, "9450", "0", "0.10")   # 30 cm
	st = view.get("_dpi_state") as Dictionary
	_ok("cal_outlier_rejected", bool(st.get("done", false)) and int(st.get("rejected_passes", 0)) == 1 and int(st.get("used_passes", 0)) == 2 and absf(float(st.get("measured_dpi", 0.0)) - 800.0) < 1.0,
		"used=%s rejected=%s measured_dpi=%.2f" % [str(st.get("used_passes", "")), str(st.get("rejected_passes", "")), float(st.get("measured_dpi", 0.0))])
	_ok("cal_drift_retry_panel", bool(st.get("needs_retry", false)) and (view.get("_dpi_retry_panel") as Control).visible and float(st.get("median_drift_pct", 0.0)) > 3.0,
		"needs_retry=%s panel_visible=%s median_drift_pct=%.2f" % [str(st.get("needs_retry", "")), str((view.get("_dpi_retry_panel") as Control).visible), float(st.get("median_drift_pct", 0.0))])

	# --- keyboard flow: Space locks the pass, Esc cancels the whole wizard ---
	(view.get("_dpi_start_btn") as Button).emit_signal("pressed")
	await _frames(2)
	(view.get("_dpi_counts_x") as LineEdit).text = "3150"
	(view.get("_dpi_counts_y") as LineEdit).text = "0"
	(view.get("_dpi_drift_in") as LineEdit).text = "0.00"
	await _press_key(KEY_SPACE)
	await _frames(2)
	st = view.get("_dpi_state") as Dictionary
	var space_ok: bool = bool(st.get("active", false)) and int(st.get("pass_index", -1)) == 1 and absf(float(st.get("distance_cm", 0.0)) - 20.0) < 1e-3
	_ok("cal_space_locks_pass", space_ok, "pass_index=%s distance_cm=%s" % [str(st.get("pass_index", "")), str(st.get("distance_cm", ""))])
	var rec_text: String = (view.get("_dpi_record_btn") as Button).text
	_ok("cal_record_btn_label", rec_text.contains("Space"), "text='%s'" % rec_text)
	await _press_key(KEY_ESCAPE)
	await _frames(2)
	st = view.get("_dpi_state") as Dictionary
	var idle: Label = view.get("_dpi_idle_label") as Label
	_ok("cal_esc_cancels_wizard", not bool(st.get("active", true)) and idle.visible and idle.text.contains("cancelled"),
		"active=%s idle='%s' visible=%s" % [str(st.get("active", "")), idle.text, str(idle.visible)])

	# --- cleanup: cancel calibration, hide the live label, back to the hub ---
	(view.get("_dpi_cancel_btn") as Button).emit_signal("pressed")
	await _frames(2)
	st = view.get("_dpi_state") as Dictionary
	_ok("cal_cancel", not bool(st.get("active", true)) and not bool(view.get("_dpi_capturing")),
		"active=%s capturing=%s" % [str(st.get("active", "")), str(view.get("_dpi_capturing"))])
	_shell.call("show_screen", "hub")
	await _frames(2)
	if was_captured:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	else:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


# ---------------------------------------------------------------------------
# Settings: Reset to Defaults (state -> settings.cfg -> widgets -> signals)
# ---------------------------------------------------------------------------

func _cfg_float(cfg: ConfigFile, section: String, key: String) -> float:
	return float(cfg.get_value(section, key, -999.0))


func _test_settings_reset() -> void:
	if _shell == null:
		_ok("settings_reset_button", false, "shell missing")
		return
	var was_captured: bool = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	_shell.call("show_screen", "settings")
	await _frames(3)
	var view: Node = _shell.get("_settings") as Node
	var reset_btn: Button = view.get("_reset_btn") as Button if view != null else null
	_ok("settings_reset_button", view != null and reset_btn != null and reset_btn.text.contains("Reset to Defaults"),
		"view=%s button='%s'" % [str(view != null), reset_btn.text if reset_btn != null else "null"])
	if view == null or reset_btn == null:
		_shell.call("show_screen", "hub")
		return

	# Count the live-change signals the shell / main.gd listen to.
	var signals: Dictionary = {"aim": 0, "crosshair": 0, "display": 0, "graphics": 0, "hud": 0}
	view.connect("aim_changed", func(_c: Dictionary) -> void: signals["aim"] += 1)
	view.connect("crosshair_changed", func(_c: Dictionary) -> void: signals["crosshair"] += 1)
	view.connect("display_settings_changed", func(_c: Dictionary) -> void: signals["display"] += 1)
	view.connect("graphics_changed", func(_c: Dictionary) -> void: signals["graphics"] += 1)
	view.connect("hud_settings_changed", func(_c: Dictionary) -> void: signals["hud"] += 1)

	# 1. Non-default state persisted to user://settings.cfg.
	view.set("_ch_length", 14.0)
	view.set("_ch_gap", 0.0)
	view.set("_ch_thickness", 5.0)
	view.set("_ch_dot", false)
	view.set("_ch_color", Color("00ff66"))
	view.set("_ch_outline", false)
	view.set("_aspect_index", 2)
	view.set("_target_outline", "red")
	view.set("_display_fov", 112.0)
	view.set("_audio", {"master": 35.0, "sfx": 40.0, "ui": 45.0, "cues": 50.0})
	view.set("_graphics_preset", "performance")
	view.set("_graphics_low_latency", true)
	view.set("_graphics_background", "noon")
	view.set("_aim_game_id", "valorant")
	view.set("_aim_sens", 2.5)
	view.set("_aim_dpi", 1600.0)
	view.set("_db_path_value", "user://custom_telemetry.db")
	view.set("_hud_realistic_mag_cap", true)
	view.set("_hud_recoil_ghost", true)
	view.call("_save_settings")
	var before_cfg := ConfigFile.new()
	var loaded_before: int = before_cfg.load(SETTINGS_PATH)
	_ok("settings_custom_persisted", loaded_before == OK
		and absf(_cfg_float(before_cfg, "crosshair", "length") - 14.0) < 1e-4
		and absf(_cfg_float(before_cfg, "display", "fov") - 112.0) < 1e-4
		and str(before_cfg.get_value("graphics", "preset", "")) == "performance"
		and bool(before_cfg.get_value("graphics", "low_latency", false))
		and str(before_cfg.get_value("graphics", "background", "")) == "noon"
		and absf(_cfg_float(before_cfg, "audio", "master") - 35.0) < 1e-4
		and str(before_cfg.get_value("data", "db_path", "")) == "user://custom_telemetry.db"
		and bool(before_cfg.get_value("hud", "realistic_mag_cap", false))
		and bool(before_cfg.get_value("hud", "recoil_ghost", false)),
		"file: length=%.1f fov=%.0f preset=%s background=%s master=%.0f db=%s hud=%s/%s" % [
			_cfg_float(before_cfg, "crosshair", "length"), _cfg_float(before_cfg, "display", "fov"),
			str(before_cfg.get_value("graphics", "preset", "")), str(before_cfg.get_value("graphics", "background", "")),
			_cfg_float(before_cfg, "audio", "master"), str(before_cfg.get_value("data", "db_path", "")),
			str(before_cfg.get_value("hud", "realistic_mag_cap", "?")), str(before_cfg.get_value("hud", "recoil_ghost", "?"))])

	# 2. Press "Reset to Defaults".
	reset_btn.emit_signal("pressed")
	await _frames(3)

	# 3. File on disk is back to defaults.
	var cfg := ConfigFile.new()
	var loaded_after: int = cfg.load(SETTINGS_PATH)
	var color_after: Color = cfg.get_value("crosshair", "color", Color.BLACK) as Color
	var file_ok: bool = (loaded_after == OK
		and str(cfg.get_value("aim", "game_id", "")) == "cs2"
		and absf(_cfg_float(cfg, "aim", "sens") - 1.0) < 1e-4
		and absf(_cfg_float(cfg, "aim", "dpi") - 800.0) < 1e-4
		and absf(_cfg_float(cfg, "crosshair", "length") - 6.0) < 1e-4
		and absf(_cfg_float(cfg, "crosshair", "gap") - 3.0) < 1e-4
		and absf(_cfg_float(cfg, "crosshair", "thickness") - 2.0) < 1e-4
		and bool(cfg.get_value("crosshair", "dot", false))
		and color_after.is_equal_approx(Color("ffb020"))
		and bool(cfg.get_value("crosshair", "outline", false))
		and str(cfg.get_value("display", "aspect", "")) == "native_16_9"
		and absf(_cfg_float(cfg, "display", "fov") - 100.0) < 1e-4
		and str(cfg.get_value("targets", "outline", "")) == "cyan"
		and str(cfg.get_value("graphics", "preset", "")) == "balanced"
		and not bool(cfg.get_value("graphics", "low_latency", true))
		and str(cfg.get_value("graphics", "background", "")) == "dusk"
		and absf(_cfg_float(cfg, "audio", "master") - 80.0) < 1e-4
		and absf(_cfg_float(cfg, "audio", "sfx") - 85.0) < 1e-4
		and absf(_cfg_float(cfg, "audio", "ui") - 75.0) < 1e-4
		and absf(_cfg_float(cfg, "audio", "cues") - 80.0) < 1e-4
		and str(cfg.get_value("data", "db_path", "")) == "user://telemetry.db"
		and not bool(cfg.get_value("hud", "realistic_mag_cap", true))
		and not bool(cfg.get_value("hud", "recoil_ghost", true))
		and str(cfg.get_value("ui", "theme", "")) == "midnight")
	_ok("settings_reset_file_defaults", file_ok,
		"cfg: aim=%s/%.3f/%.0f ch=%.1f/%.1f/%.1f dot=%s color=%s outline=%s aspect=%s fov=%.0f target=%s gfx=%s ll=%s bg=%s audio=%.0f/%.0f/%.0f/%.0f db=%s hud=%s/%s ui_theme=%s" % [
			str(cfg.get_value("aim", "game_id", "")), _cfg_float(cfg, "aim", "sens"), _cfg_float(cfg, "aim", "dpi"),
			_cfg_float(cfg, "crosshair", "length"), _cfg_float(cfg, "crosshair", "gap"), _cfg_float(cfg, "crosshair", "thickness"),
			str(cfg.get_value("crosshair", "dot", "")), color_after.to_html(false), str(cfg.get_value("crosshair", "outline", "")),
			str(cfg.get_value("display", "aspect", "")), _cfg_float(cfg, "display", "fov"), str(cfg.get_value("targets", "outline", "")),
			str(cfg.get_value("graphics", "preset", "")), str(cfg.get_value("graphics", "low_latency", "")), str(cfg.get_value("graphics", "background", "")),
			_cfg_float(cfg, "audio", "master"), _cfg_float(cfg, "audio", "sfx"), _cfg_float(cfg, "audio", "ui"), _cfg_float(cfg, "audio", "cues"),
			str(cfg.get_value("data", "db_path", "")), str(cfg.get_value("hud", "realistic_mag_cap", "?")), str(cfg.get_value("hud", "recoil_ghost", "?")),
			str(cfg.get_value("ui", "theme", "?"))])

	# 4. In-memory state + widgets synced.
	var audio: Dictionary = view.get("_audio") as Dictionary
	var ch_sliders: Dictionary = view.get("_ch_sliders") as Dictionary
	var audio_sliders: Dictionary = view.get("_audio_sliders") as Dictionary
	var color_state: Color = view.get("_ch_color") as Color
	var state_ok: bool = (str(view.get("_aim_game_id")) == "cs2" and absf(float(view.get("_aim_sens")) - 1.0) < 1e-4 and absf(float(view.get("_aim_dpi")) - 800.0) < 1e-4
		and absf(float(view.get("_ch_length")) - 6.0) < 1e-4 and absf(float(view.get("_ch_gap")) - 3.0) < 1e-4 and absf(float(view.get("_ch_thickness")) - 2.0) < 1e-4
		and bool(view.get("_ch_dot")) and bool(view.get("_ch_outline")) and color_state.is_equal_approx(Color("ffb020"))
		and int(view.get("_aspect_index")) == 0 and str(view.get("_target_outline")) == "cyan" and absf(float(view.get("_display_fov")) - 100.0) < 1e-4
		and str(view.get("_graphics_preset")) == "balanced" and not bool(view.get("_graphics_low_latency")) and str(view.get("_graphics_background")) == "dusk"
		and absf(float(audio.get("master", 0.0)) - 80.0) < 1e-4 and absf(float(audio.get("sfx", 0.0)) - 85.0) < 1e-4
		and absf(float(audio.get("ui", 0.0)) - 75.0) < 1e-4 and absf(float(audio.get("cues", 0.0)) - 80.0) < 1e-4
		and str(view.get("_db_path_value")) == "user://telemetry.db"
		and not bool(view.get("_hud_realistic_mag_cap")) and not bool(view.get("_hud_recoil_ghost"))
		and str(view.get("_ui_theme")) == "midnight" and _tg_selected(view.get("_theme_group")) == 0)
	_ok("settings_reset_state_defaults", state_ok,
		"aim=%s/%.3f/%.0f ch=%s/%s/%s gfx=%s ll=%s bg=%s fov=%s db=%s hud=%s/%s theme=%s" % [
			str(view.get("_aim_game_id")), float(view.get("_aim_sens")), float(view.get("_aim_dpi")),
			str(view.get("_ch_length")), str(view.get("_ch_gap")), str(view.get("_ch_thickness")),
			str(view.get("_graphics_preset")), str(view.get("_graphics_low_latency")), str(view.get("_graphics_background")),
			str(view.get("_display_fov")), str(view.get("_db_path_value")),
			str(view.get("_hud_realistic_mag_cap")), str(view.get("_hud_recoil_ghost")), str(view.get("_ui_theme"))])
	# OTLPrecisionSlider is a plain Control with `value`, so these are held untyped.
	var len_slider: Variant = ch_sliders.get("length")
	var fov_slider: Variant = view.get("_fov_slider")
	# Toggle groups (OTLToggleGroup) expose the same `.selected` the OptionButtons did.
	var gfx_option: Variant = view.get("_graphics_option")
	var aspect_option: Variant = view.get("_aspect_option")
	var low_latency: BaseButton = view.get("_low_latency_check") as BaseButton
	var bg_option: Variant = view.get("_background_option")
	var dot_check: BaseButton = view.get("_dot_check") as BaseButton
	var outline_check: BaseButton = view.get("_outline_check") as BaseButton
	var sens_edit: LineEdit = view.get("_aim_sens_edit") as LineEdit
	var dpi_edit: LineEdit = view.get("_aim_dpi_edit") as LineEdit
	var db_edit: LineEdit = view.get("_db_path_edit") as LineEdit
	var master_slider: Variant = audio_sliders.get("master")
	var mag_check: BaseButton = view.get("_realistic_mag_check") as BaseButton
	var ghost_check: BaseButton = view.get("_recoil_ghost_check") as BaseButton
	var reset_status: Label = view.get("_reset_status") as Label
	var widget_ok: bool = (len_slider != null and absf(len_slider.value - 6.0) < 1e-4
		and fov_slider != null and absf(fov_slider.value - 100.0) < 1e-4
		and gfx_option != null and gfx_option.selected == 1
		and aspect_option != null and aspect_option.selected == 0
		and low_latency != null and not low_latency.button_pressed
		and bg_option != null and bg_option.selected == 0
		and dot_check != null and dot_check.button_pressed
		and outline_check != null and outline_check.button_pressed
		and sens_edit != null and sens_edit.text == "1.000"
		and dpi_edit != null and dpi_edit.text == "800"
		and db_edit != null and db_edit.text == "user://telemetry.db"
		and master_slider != null and absf(master_slider.value - 80.0) < 1e-4
		and mag_check != null and not mag_check.button_pressed
		and ghost_check != null and not ghost_check.button_pressed
		and reset_status != null and not reset_status.text.is_empty())
	_ok("settings_reset_widgets_synced", widget_ok,
		"len=%s fov=%s gfx_idx=%s aspect_idx=%s ll=%s bg_idx=%s dot=%s outline=%s sens='%s' dpi='%s' db='%s' master=%s mag=%s ghost=%s status='%s'" % [
			str(len_slider.value if len_slider != null else -1.0), str(fov_slider.value if fov_slider != null else -1.0),
			str(gfx_option.selected if gfx_option != null else -1), str(aspect_option.selected if aspect_option != null else -1),
			str(low_latency.button_pressed if low_latency != null else "?"), str(bg_option.selected if bg_option != null else -1),
			str(dot_check.button_pressed if dot_check != null else "?"), str(outline_check.button_pressed if outline_check != null else "?"),
			sens_edit.text if sens_edit != null else "?", dpi_edit.text if dpi_edit != null else "?", db_edit.text if db_edit != null else "?",
			str(master_slider.value if master_slider != null else -1.0),
			str(mag_check.button_pressed if mag_check != null else "?"), str(ghost_check.button_pressed if ghost_check != null else "?"),
			reset_status.text if reset_status != null else "?"])
	_ok("settings_reset_signals", int(signals["aim"]) == 1 and int(signals["crosshair"]) == 1 and int(signals["display"]) == 1 and int(signals["graphics"]) == 1 and int(signals["hud"]) == 1,
		"aim=%d crosshair=%d display=%d graphics=%d hud=%d" % [int(signals["aim"]), int(signals["crosshair"]), int(signals["display"]), int(signals["graphics"]), int(signals["hud"])])

	# 5. Reload path: scramble memory, re-read disk -> defaults come back (and a missing key falls back to its default).
	view.set("_ch_length", 1.0)
	view.set("_graphics_preset", "ultra")
	view.set("_display_fov", 81.0)
	view.set("_hud_realistic_mag_cap", true)
	view.set("_hud_recoil_ghost", true)
	view.call("_load_settings")
	_ok("settings_load_from_disk", absf(float(view.get("_ch_length")) - 6.0) < 1e-4 and str(view.get("_graphics_preset")) == "balanced" and absf(float(view.get("_display_fov")) - 100.0) < 1e-4
		and not bool(view.get("_hud_realistic_mag_cap")) and not bool(view.get("_hud_recoil_ghost")),
		"length=%s preset=%s fov=%s hud=%s/%s" % [str(view.get("_ch_length")), str(view.get("_graphics_preset")), str(view.get("_display_fov")), str(view.get("_hud_realistic_mag_cap")), str(view.get("_hud_recoil_ghost"))])

	_shell.call("show_screen", "hub")
	await _frames(2)
	if was_captured:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	else:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


# ---------------------------------------------------------------------------
# FPS sampling (uncapped) during the flagship drill
# ---------------------------------------------------------------------------

func _test_fps() -> void:
	if runner == null or _headless:
		if _headless:
			print("SMOKE INFO fps_skip (headless has no renderer)")
		return
	_start_drill(D21)
	await _frames(4)
	var waited: int = 0
	while _visible_target_count() == 0 and waited < 300:
		await get_tree().process_frame
		waited += 1

	var prev_vsync: int = DisplayServer.window_get_vsync_mode()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var prev_max_fps: int = Engine.max_fps
	Engine.max_fps = 0

	# Changing the vsync mode rebuilds the swapchain and stalls the next frame(s) for a few
	# hundred ms; that is harness setup, not gameplay, so let it pass before sampling starts.
	await _frames(1)
	var settle_ms: int = Time.get_ticks_msec()
	while Time.get_ticks_msec() - settle_ms < 900:
		await get_tree().process_frame

	_fps_frame_us = PackedFloat64Array()
	_fps_frame_at_ms = PackedFloat64Array()
	_fps_draw_calls = PackedFloat64Array()
	_fps_primitives = PackedFloat64Array()
	_fps_last_us = 0
	_fps_t0_us = Time.get_ticks_usec()
	_fps_active = true
	var t0: int = Time.get_ticks_msec()
	# ~4 s of frames, firing a tap every ~40 frames so the drill is doing real work.
	var n: int = 0
	while Time.get_ticks_msec() - t0 < 4000 and n < 4000:
		if n % 40 == 0:
			await _click_left(1)
		else:
			await get_tree().process_frame
		n += 1
	_fps_active = false
	var window_ms: int = Time.get_ticks_msec() - t0

	var raw_times: PackedFloat64Array = _fps_frame_us.duplicate()
	var count: int = raw_times.size()
	if count < 60:
		_ok("fps_samples", false, "only %d frame samples" % count)
		DisplayServer.window_set_vsync_mode(prev_vsync)
		Engine.max_fps = prev_max_fps
		await _press_key(KEY_ESCAPE)
		return
	var total_us: float = 0.0
	var worst_i: int = 0
	var over8: int = 0
	for i in range(count):
		total_us += raw_times[i]
		if raw_times[i] > raw_times[worst_i]:
			worst_i = i
		if raw_times[i] > 8000.0:
			over8 += 1
	var times: PackedFloat64Array = raw_times.duplicate()
	times.sort()
	var avg_fps: float = float(count) / (total_us / 1000000.0)
	var p50_us: float = times[int(float(count) * 0.50)]
	var p95_us: float = times[mini(count - 1, int(floor(float(count) * 0.95)))]
	var p99_us: float = times[mini(count - 1, int(floor(float(count) * 0.99)))]
	var worst_us: float = times[count - 1]
	var low1_fps: float = 1000000.0 / maxf(1.0, p99_us)
	print("SMOKE FPS window_ms=%d frames=%d avg_fps=%.1f p50_fps=%.1f 1pct_low_fps=%.1f worst_frame_fps=%.1f (p50=%.2f ms p95=%.2f ms p99=%.2f ms max=%.2f ms) frames_over_8ms=%d" % [
		window_ms, count, avg_fps, 1000000.0 / p50_us, low1_fps, 1000000.0 / worst_us, p50_us / 1000.0, p95_us / 1000.0, p99_us / 1000.0, worst_us / 1000.0, over8
	])
	var first_ms: Array = []
	for i in range(mini(8, count)):
		first_ms.append("%.1f@%.0f" % [raw_times[i] / 1000.0, _fps_frame_at_ms[i]])
	print("SMOKE FPS first_frames_ms(at_ms)=%s" % str(first_ms))
	var lo: int = maxi(0, worst_i - 3)
	var hi: int = mini(count - 1, worst_i + 3)
	var neigh: Array = []
	for i in range(lo, hi + 1):
		neigh.append("%s%.1f@%.0fms" % ["*" if i == worst_i else "", raw_times[i] / 1000.0, _fps_frame_at_ms[i]])
	print("SMOKE FPS worst_neighbours=%s" % " ".join(neigh))
	# Average without the single worst frame, as context for how much one hitch costs.
	var avg_no_worst: float = float(count - 1) / ((total_us - raw_times[worst_i]) / 1000000.0)
	print("SMOKE FPS avg_fps_excluding_single_worst_frame=%.1f worst_frame_share_of_window_pct=%.1f" % [avg_no_worst, raw_times[worst_i] / float(window_ms * 1000) * 100.0])
	# Scene load (what the renderer was asked to draw per frame).
	var dc_max: float = 0.0
	var prim_max: float = 0.0
	for i in range(mini(_fps_draw_calls.size(), count)):
		dc_max = maxf(dc_max, _fps_draw_calls[i])
		prim_max = maxf(prim_max, _fps_primitives[i])
	var win: Window = get_window()
	var full_size: Vector2i = win.size
	print("SMOKE FPS draw_calls_max=%d primitives_max=%d window_px=%dx%d" % [int(dc_max), int(prim_max), full_size.x, full_size.y])
	print("SMOKE MEM static_memory_bytes=%d static_memory_peak_bytes=%d" % [OS.get_static_memory_usage(), OS.get_static_memory_peak_usage()])
	_ok("fps_avg_ge_240", avg_fps >= 240.0, "avg_fps=%.1f (target 240-360+ on Forward+)" % avg_fps)
	_ok("fps_1pct_low_ge_144", low1_fps >= 144.0, "1pct_low_fps=%.1f (target >= 144)" % low1_fps)
	_ok("fps_window_sustained", window_ms >= 3000 and count >= 600, "window_ms=%d frames=%d" % [window_ms, count])

	# Diagnostic only (not a pass/fail check, and not a game setting): repeat ~1.5 s at half the
	# window size. If FPS scales up with fewer pixels the steady frame cost is GPU fill-rate
	# bound; if it barely moves, it is CPU / presentation bound. The window size is restored.
	win.size = Vector2i(int(full_size.x / 2), int(full_size.y / 2))
	await _frames(1)
	var settle2: int = Time.get_ticks_msec()
	while Time.get_ticks_msec() - settle2 < 400:
		await get_tree().process_frame
	var t_half: int = Time.get_ticks_msec()
	var half_frames: int = 0
	while Time.get_ticks_msec() - t_half < 1500:
		await get_tree().process_frame
		half_frames += 1
	var half_ms: int = Time.get_ticks_msec() - t_half
	var half_size: Vector2i = win.size
	print("SMOKE FPS diag_half_window_px=%dx%d frames=%d avg_fps=%.1f (compare with full-size avg_fps=%.1f)" % [
		half_size.x, half_size.y, half_frames, float(half_frames) * 1000.0 / float(maxi(1, half_ms)), avg_fps
	])
	win.size = full_size
	await _frames(2)
	DisplayServer.window_set_vsync_mode(prev_vsync)
	Engine.max_fps = prev_max_fps
	await _press_key(KEY_ESCAPE)
	await _frames(2)


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _ok(name: String, cond: bool, detail: String = "") -> void:
	if cond:
		_passes += 1
		print("SMOKE PASS %s %s" % [name, detail])
	else:
		_fails.append(name)
		print("SMOKE FAIL %s %s" % [name, detail])


func _finish() -> void:
	# Close the throwaway telemetry DB before deleting it, then clear the env override.
	if telemetry != null and is_instance_valid(telemetry) and bool(telemetry.call("is_open")):
		telemetry.call("close")
	OS.set_environment(ENV_DB_PATH, "")
	_remove_smoke_db()
	print("SMOKE INFO smoke_db_removed exists=%s" % FileAccess.file_exists(SMOKE_DB_PATH))
	print("SMOKE SUMMARY passed=%d failed=%d [%s]" % [_passes, _fails.size(), ", ".join(_fails)])
	get_tree().quit(_fails.size())


func _frames(n: int) -> void:
	for i in range(n):
		await get_tree().process_frame


func _parse(text: String) -> Dictionary:
	if text.is_empty():
		return {}
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		return parsed as Dictionary
	return {}


func _snap() -> PackedFloat32Array:
	if runner == null:
		return PackedFloat32Array()
	var raw: Variant = runner.call("get_snapshot")
	if raw is PackedFloat32Array:
		return raw as PackedFloat32Array
	return PackedFloat32Array()


func _targets() -> PackedFloat32Array:
	if runner == null:
		return PackedFloat32Array()
	var raw: Variant = runner.call("get_targets")
	if raw is PackedFloat32Array:
		return raw as PackedFloat32Array
	return PackedFloat32Array()


## Target stride in get_targets(): 10 floats = [id, x, y, z, radius_m, hp, max_hp, visible,
## axis_tag, flags]. Index 7 is a float visibility (>= 0.5 = shown); index 9 is the audio-cue /
## highlighted flag word (see godot/renderer/target_renderer.gd).
func _visible_target_count() -> int:
	var t: PackedFloat32Array = _targets()
	var stride: int = 10
	var n: int = int(t.size() / stride)
	var visible: int = 0
	for i in range(n):
		if t[i * stride + 7] >= 0.5:
			visible += 1
	return visible


func _shots() -> Array:
	if runner == null:
		return []
	var raw: Variant = JSON.parse_string(str(runner.call("shots_json")))
	if raw is Array:
		return raw as Array
	return []


## The result dictionary the shell handed to Analytics when the last drill finished (this is
## the one main.gd decorates with `shots` / `session_id` / `accuracy`).
func _analytics_result() -> Dictionary:
	var analytics: Node = _shell.get("_analytics") as Node if _shell != null else null
	if analytics == null:
		return {}
	var cur: Variant = analytics.get("_current_result")
	if cur is Dictionary:
		return cur as Dictionary
	return {}


func _drills_by_id() -> Array:
	if runner == null:
		return []
	var data: Dictionary = _parse(str(runner.call("list_drills")))
	var list_value: Variant = data.get("drills", [])
	if list_value is Array:
		return list_value as Array
	return []


func _recent() -> Array:
	if telemetry == null:
		return []
	var data: Dictionary = _parse(str(telemetry.call("query_recent", 500)))
	var value: Variant = data.get("sessions", [])
	if value is Array:
		return value as Array
	return []


func _row_count() -> int:
	return _recent().size()


func _on_drill_event(kind: int, target_id: int, value: float, flags: int) -> void:
	_events.append({"kind": kind, "target_id": target_id, "value": value, "flags": flags})


func _on_drill_finished_signal(score: int) -> void:
	_finished_signals.append(score)


func _count_events_since(start_index: int, kind: int) -> int:
	var c: int = 0
	for i in range(start_index, _events.size()):
		var e: Dictionary = _events[i]
		if int(e.get("kind", -1)) == kind:
			c += 1
	return c


func _start_drill(drill_id: String, preset: String = "tac_fps") -> void:
	if _shell == null:
		return
	_shell.emit_signal("drill_requested", drill_id, preset)


## Advance the runner to the end of the drill in one burst (0.1 s per call = MAX_FRAME_S), then
## let main.gd's frame loop notice is_finished() and run _finish_drill().
func _finish_drill_now(max_calls: int = 1100) -> void:
	if runner == null:
		return
	for i in range(max_calls):
		if bool(runner.call("is_finished")):
			break
		runner.call("advance", 0.1, 0.0, 0.0, 0.0, 0.0, 0)
	await _frames(4)


func _mouse_motion(rel: Vector2) -> void:
	var mm := InputEventMouseMotion.new()
	mm.position = Vector2(960.0, 540.0)
	mm.relative = rel
	mm.screen_relative = rel
	Input.parse_input_event(mm)


## Sends a relative mouse motion and waits (up to max_frames) for snapshot index `idx` to move
## away from `before`. A fixed frame wait flaked under heavy external GPU load, when a buffered
## input event can arrive a few frames late; polling the condition is robust either way.
func _mouse_motion_until(rel: Vector2, idx: int, before: float, max_frames: int = 20) -> float:
	_mouse_motion(rel)
	for i in range(max_frames):
		await _frames(1)
		var v: float = _snap()[idx]
		if absf(v - before) > 1e-6:
			return v - before
	return _snap()[idx] - before


func _button_event(button: MouseButton, pressed: bool) -> void:
	var mb := InputEventMouseButton.new()
	mb.button_index = button
	mb.pressed = pressed
	mb.position = Vector2(960.0, 540.0)
	Input.parse_input_event(mb)


func _click_left(frames_down: int = 2) -> void:
	_button_event(MOUSE_BUTTON_LEFT, true)
	await _frames(frames_down)
	_button_event(MOUSE_BUTTON_LEFT, false)
	await _frames(1)


func _click_left_down() -> void:
	_button_event(MOUSE_BUTTON_LEFT, true)
	await _frames(1)


func _click_left_up() -> void:
	_button_event(MOUSE_BUTTON_LEFT, false)
	await _frames(1)


func _key_event(keycode: Key, pressed: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = pressed
	Input.parse_input_event(ev)


func _press_key(keycode: Key) -> void:
	_key_event(keycode, true)
	await _frames(2)
	_key_event(keycode, false)
	await _frames(1)


func _hold_key(keycode: Key, frames: int) -> void:
	_key_event(keycode, true)
	await _frames(frames)
	_key_event(keycode, false)
	await _frames(1)
