extends Node
## Sightline - application glue for `main.tscn`.
##
## Owns the 3-D world (lighting rig, pool of target visuals, player camera, current arena and
## optional lazy mod), creates the three native bridge nodes, and connects the AppShell to the
## DrillRunnerNode:
##
##   AppShell.drill_requested(drill_id, preset)  -> configure + reset + load arena (+ mod) + run
##   DrillRunnerNode.advance(...) every frame    -> camera + target pool + HUD (run inside the node)
##   runner.is_finished()                        -> log session to telemetry, show Analytics
##   AppShell.crosshair_changed / display_settings_changed -> HUD crosshair, camera FOV
##   AppShell.aim_changed(cfg)                   -> live aim model (set_aim_model) + [aim]
##   AppShell.graphics_changed(cfg)              -> live viewport / environment preset + backdrop
##   AppShell.weapon_changed(weapon_id)          -> runner.set_weapon + [weapon] id
##   AppShell.hud_settings_changed(cfg)          -> runner.set_realistic_mag_cap + HUD recoil ghost
##
## In-drill keys: LMB fire, RMB aim, F alt-fire (burst / blast), Space jump, Ctrl/C crouch,
## R restart (reload with realistic caps), Tab grid-cover edit (Drill #12), wheel cycle weapon,
## B searchable weapon picker, G recoil ghost overlay, Esc abort.
##
## The bridge nodes are created through `ClassDB.instantiate()` instead of being placed in the
## scene so the Shell/Hub still boot (in offline mode) when the gdextension is missing.
## Every bridge call is made dynamically with a method name from `godot/bridge_api.txt`, checked
## by `tests/check_bridge_usage.py`.

const SHADER_PREWARM: PackedScene = preload("res://renderer/shader_prewarm.tscn")

const SETTINGS_PATH := "user://settings.cfg"
const DEFAULT_DB_PATH := "user://telemetry.db"
## Environment variable that overrides the telemetry database (tests point it at a temp file so
## a smoke run never writes the player's real rows).
const ENV_DB_PATH := "OTL_DB_PATH"
## User-data folder of the pre-1.0 "Open Tactical Lab" builds (the v1.0 folder is "Sightline",
## see config/use_custom_user_dir in project.godot). Copied once, never deleted.
const LEGACY_USER_DIR_NAME := "Open Tactical Lab"
const LEGACY_DATA_FILES: Array[String] = ["settings.cfg", "telemetry.db", "telemetry.db-wal", "telemetry.db-shm"]

const DEFAULT_PRESET := "tac_fps"
const DEFAULT_HFOV_DEG := 100.0
const DEFAULT_DEG_PER_COUNT := 0.022
## Game whose yaw is used as the universal aim model for the in-game camera (0.022 deg/count).
## Overridden by the `[aim]` section of user://settings.cfg (calibrator: "Use as aim profile").
const AIM_REFERENCE_GAME := "cs2"
const AIM_DEFAULT_SENS := 1.0
const AIM_DEFAULT_DPI := 800.0

# Graphics presets + backdrop (Settings Graphics card -> [graphics] preset / low_latency /
# background in settings.cfg). The backdrop (sky, horizon scenery, haze and light mood) is
# applied through OTLLightingRig.apply_backdrop(); the sun direction never changes.
# Godot 4.8 has no built-in NVIDIA DLSS/DLAA, Ray Reconstruction or Reflex; these are the
# Godot-native equivalents: Ultra supersamples to 125% (DLAA-like), Quality adds TAA + SSIL
# bounce light, and low_latency disables VSync (the only latency lever Godot exposes).
const DEFAULT_GFX_PRESET := "balanced"
# Every preset also drives the cinematic pass: SSR/reflection probe, volumetric god rays,
# POM layer count (OTLMapMaterials.set_pom_quality) and CSM split count (2 or 4). The look
# stays consistent; Performance trades those extras for frame rate.
const GFX_PRESETS: Dictionary = {
	"performance": {"scale": 0.85, "msaa": "2x", "fxaa": true, "taa": false, "ssil": false,
		"ssr": false, "reflection": false, "volumetric": false, "shadow_splits": 2, "pom": 4},
	"balanced": {"scale": 1.0, "msaa": "2x", "fxaa": false, "taa": false, "ssil": false,
		"ssr": true, "reflection": true, "volumetric": true, "shadow_splits": 4, "pom": 6},
	"quality": {"scale": 1.0, "msaa": "4x", "fxaa": false, "taa": true, "ssil": true,
		"ssr": true, "reflection": true, "volumetric": true, "shadow_splits": 4, "pom": 8},
	"ultra": {"scale": 1.25, "msaa": "4x", "fxaa": true, "taa": false, "ssil": true,
		"ssr": true, "reflection": true, "volumetric": true, "shadow_splits": 4, "pom": 8},
	# Vibrant: native resolution, 4x MSAA + FXAA + SSIL with the rich colour grade
	# (OTLWorldEnv.set_color_grade("vibrant"): saturation, contrast, stronger glow).
	"vibrant": {"scale": 1.0, "msaa": "4x", "fxaa": true, "taa": false, "ssil": true, "grade": "vibrant",
		"ssr": true, "reflection": true, "volumetric": true, "shadow_splits": 4, "pom": 8},
}

## Settings aspect preset key -> [width, height]. All presets keep vertical-FOV parity
## (`native_16_9` is the 100% HFOV reference; the others derive VFOV for their aspect).
const ASPECT_RATIOS := {
	"native_16_9": [16.0, 9.0],
	"stretch_4_3": [4.0, 3.0],
	"aspect_16_10": [16.0, 10.0],
	"aspect_21_9": [21.0, 9.0],
}

# `advance()` button bitmask (docs/bridge_layout.md)
const BTN_FIRE := 1
const BTN_ALT_FIRE := 2
const BTN_JUMP := 4
const BTN_CROUCH := 8
const BTN_RELOAD := 16
const BTN_WEAPON_ALT := 32

# Snapshot indices (docs/bridge_layout.md, 46 floats)
const SNAP_YAW_DEG := 12
const SNAP_PITCH_DEG := 13
const SNAP_EYE_X := 14
const SNAP_EYE_Y := 15
const SNAP_EYE_Z := 16
const SNAP_RECOIL_PITCH_DEG := 25
const SNAP_RECOIL_YAW_DEG := 26
const SNAP_SHOTS_FIRED := 5
const SNAP_LAST_HIT := 32
const SNAP_LAST_HEAD := 33

# get_targets() stride (docs/bridge_layout.md): id, x, y, z, radius, hp, max_hp, visible, ...
const TARGET_STRIDE := 10
const TARGET_FIELD_VISIBLE := 7
# Muzzle offset in camera space (matches the rifle viewmodel's muzzle, so the tracer starts
# where the gun is drawn rather than at the centre of the screen).
const MUZZLE_RIGHT := 0.22
const MUZZLE_UP := -0.16
const MUZZLE_FWD := 0.55
const SHOT_RAY_LENGTH := 250.0

const MAX_FRAME_STEP_S := 0.1

# Bridge nodes (named like the Services properties so the static bridge-usage check tracks them).
var input_cal: Node = null
var runner: Node = null
var telemetry: Node = null

var _services: Node = null
var _world: Node3D = null
var _rig: OTLLightingRig = null
var _camera: Camera3D = null
var _targets: OTLTargetRenderer = null
var _vfx: OTLVfxPool = null
var _last_shots_fired: int = -1
var _arena: Node3D = null
var _cover_mod: Node = null
var _hud: Control = null
var _shell: Control = null

var _active: bool = false
var _finish_handled: bool = false
var _meta: Dictionary = {}
var _started_ms: int = 0
## Blind A/B round launched from the ML Sens Optimizer: {drill_id, preset, is_candidate,
## cm360, deg_per_count, round_index, pair}. Non-empty only while that round is running; it
## overrides the aim model for the drill and tags the logged session + result.
var _ab_round: Dictionary = {}

var _pending_dx: float = 0.0
var _pending_dy: float = 0.0

var _crosshair: Dictionary = {}
var _display: Dictionary = {}
var _graphics: Dictionary = {"preset": DEFAULT_GFX_PRESET, "low_latency": false, "background": "dusk"}
var _hfov_deg: float = DEFAULT_HFOV_DEG

var _aim_game_id: String = AIM_REFERENCE_GAME
var _aim_sens: float = AIM_DEFAULT_SENS
var _aim_dpi: float = AIM_DEFAULT_DPI
## Weapon chosen in the Play hub loadout ("" = each drill uses the weapon its config names).
var _weapon_override: String = ""
## Weapon catalogue cache from runner.list_weapons() for in-drill mouse-wheel switching.
var _weapons: Array = []
## HUD & firing options from [hud] in user://settings.cfg. Both off by default:
## realistic_mag_cap = false is bottomless magazines; recoil_ghost draws the spray pattern.
var _hud_settings: Dictionary = {"realistic_mag_cap": false, "recoil_ghost": false}


func _ready() -> void:
	# Copy settings + telemetry from a pre-1.0 install's folder before anything reads user://.
	_ensure_user_data()

	_services = get_node_or_null("/root/Services")
	_world = get_node_or_null("World") as Node3D
	_hud = get_node_or_null("HUD") as Control
	_shell = get_node_or_null("AppShell") as Control

	_setup_world()
	_setup_bridge()
	_load_weapons_catalogue()
	_connect_shell()
	_load_settings()
	_start_prewarm()

	if _hud != null:
		_hud.call("bind", null)
	if _shell != null:
		_shell.call("show_screen", "hub")


func _exit_tree() -> void:
	if telemetry != null and is_instance_valid(telemetry):
		if bool(telemetry.call("is_open")):
			telemetry.call("flush")
			telemetry.call("close")


# ---------------------------------------------------------------------------
# Boot
# ---------------------------------------------------------------------------

## One-time, copy-only migration from the previous "Open Tactical Lab" user-data folder into
## the new "Sightline" folder (application/config/use_custom_user_dir). Runs before the bridge
## opens the database and before settings are loaded. Nothing in the old folder is changed or
## removed, and existing files in the new folder are never overwritten.
func _ensure_user_data() -> void:
	var new_dir: String = OS.get_user_data_dir()
	if new_dir.is_empty() or FileAccess.file_exists(SETTINGS_PATH):
		return
	var legacy_dir: String = _legacy_user_data_dir(new_dir)
	if legacy_dir.is_empty() or legacy_dir == new_dir or not DirAccess.dir_exists_absolute(legacy_dir):
		return
	if not DirAccess.dir_exists_absolute(new_dir):
		DirAccess.make_dir_recursive_absolute(new_dir)
	var copied: PackedStringArray = PackedStringArray()
	for file_name in LEGACY_DATA_FILES:
		var src: String = legacy_dir.path_join(file_name)
		if not FileAccess.file_exists(src) or FileAccess.file_exists("user://" + file_name):
			continue
		var err: int = DirAccess.copy_absolute(src, new_dir.path_join(file_name))
		if err == OK:
			copied.append(file_name)
		else:
			push_warning("Sightline: could not copy previous %s (error %d)." % [file_name, err])
	if not copied.is_empty():
		print("Sightline: copied user data from the previous folder (%s)" % ", ".join(copied))


## Old Godot app_userdata folder of the pre-1.0 builds for this platform ("" if unknown).
func _legacy_user_data_dir(new_dir: String) -> String:
	var parent: String = new_dir.get_base_dir()
	if parent.is_empty():
		return ""
	if OS.get_name() == "Linux":
		return parent.path_join("godot/app_userdata").path_join(LEGACY_USER_DIR_NAME)
	return parent.path_join("Godot/app_userdata").path_join(LEGACY_USER_DIR_NAME)


func _setup_world() -> void:
	if _world == null:
		return

	# Lighting rig owns the single WorldEnvironment (AgX tonemap, SSAO, bloom, fog, sky shader).
	_rig = OTLLightingRig.new()
	_rig.name = "LightingRig"
	_world.add_child(_rig)
	_apply_arena_lighting("")

	# Pooled procedural target visuals, driven from runner.get_targets() every frame.
	_targets = OTLTargetRenderer.new()
	_targets.name = "TargetRenderer"
	_world.add_child(_targets)

	_camera = Camera3D.new()
	_camera.name = "PlayerCamera"
	_camera.keep_aspect = Camera3D.KEEP_WIDTH
	_camera.fov = _hfov_deg
	_camera.near = 0.05
	_camera.far = 400.0
	_camera.current = true
	_camera.position = Vector3(0.0, 1.65, 0.0)
	_world.add_child(_camera)

	# Pooled shot feedback (tracer, impact sparks, hit / headshot ring). Built once here so no
	# shot ever allocates or compiles a pipeline mid-drill.
	_vfx = OTLVfxPool.new()
	_vfx.name = "VfxPool"
	_world.add_child(_vfx)
	_vfx.setup(_camera)
	_last_shots_fired = -1


func _setup_bridge() -> void:
	input_cal = _instantiate_bridge("InputCalNode")
	runner = _instantiate_bridge("DrillRunnerNode")
	telemetry = _instantiate_bridge("TelemetryNode")

	if _services != null:
		_services.set("input_cal", input_cal)
		_services.set("runner", runner)
		_services.set("telemetry", telemetry)

	if telemetry != null:
		var db_path: String = _saved_db_path()
		if not bool(telemetry.call("is_open")):
			telemetry.call("open", db_path)


func _instantiate_bridge(bridge_class: String) -> Node:
	if not ClassDB.class_exists(bridge_class):
		push_warning("Sightline: bridge class %s is not registered (gdextension missing or failed to load) - running in UI-only mode." % bridge_class)
		return null
	var raw: Variant = ClassDB.instantiate(bridge_class)
	if raw == null or not (raw is Node):
		push_warning("Sightline: could not instantiate bridge class %s." % bridge_class)
		return null
	var node: Node = raw as Node
	node.name = bridge_class.trim_suffix("Node")
	add_child(node)
	return node


func _connect_shell() -> void:
	if _shell == null:
		return
	if _shell.has_signal("drill_requested"):
		_shell.connect("drill_requested", Callable(self, "_on_drill_requested"))
	if _shell.has_signal("crosshair_changed"):
		_shell.connect("crosshair_changed", Callable(self, "_apply_crosshair"))
	if _shell.has_signal("display_settings_changed"):
		_shell.connect("display_settings_changed", Callable(self, "_apply_display"))
	if _shell.has_signal("aim_changed"):
		_shell.connect("aim_changed", Callable(self, "_on_aim_changed"))
	if _shell.has_signal("graphics_changed"):
		_shell.connect("graphics_changed", Callable(self, "_on_graphics_changed"))
	if _shell.has_signal("weapon_changed"):
		_shell.connect("weapon_changed", Callable(self, "_on_weapon_changed"))
	if _shell.has_signal("hud_settings_changed"):
		_shell.connect("hud_settings_changed", Callable(self, "_on_hud_settings_changed"))
	if _shell.has_signal("ab_round_requested"):
		_shell.connect("ab_round_requested", Callable(self, "_on_ab_round_requested"))


func _start_prewarm() -> void:
	var prewarm: Node = SHADER_PREWARM.instantiate()
	prewarm.name = "ShaderPrewarm"
	prewarm.connect("warmup_finished", Callable(self, "_on_warmup_finished"))
	add_child(prewarm)


func _on_warmup_finished() -> void:
	print("Sightline: shader warm-up finished")


# ---------------------------------------------------------------------------
# Settings (user://settings.cfg, written by the Settings view)
# ---------------------------------------------------------------------------

func _load_settings() -> void:
	var cfg := ConfigFile.new()
	var loaded: bool = cfg.load(SETTINGS_PATH) == OK
	if loaded:
		_apply_crosshair({
			"length": float(cfg.get_value("crosshair", "length", 6.0)),
			"gap": float(cfg.get_value("crosshair", "gap", 3.0)),
			"thickness": float(cfg.get_value("crosshair", "thickness", 2.0)),
			"dot": bool(cfg.get_value("crosshair", "dot", true)),
			"color": cfg.get_value("crosshair", "color", Color(0.75, 0.78, 0.82, 1.0)),
			"outline": bool(cfg.get_value("crosshair", "outline", true)),
		})
		_apply_display({
			"aspect": str(cfg.get_value("display", "aspect", "native_16_9")),
			"fov": float(cfg.get_value("display", "fov", DEFAULT_HFOV_DEG)),
		})
		_load_aim_profile(cfg)
		_apply_graphics(_read_graphics(cfg))
		_load_weapon_override(cfg)
		_apply_outline_preset(str(cfg.get_value("targets", "outline", OTLTargetVisual.OUTLINE_DEFAULT)))
		_hud_settings = _read_hud_settings(cfg)
	else:
		_apply_crosshair({
			"length": 6.0, "gap": 3.0, "thickness": 2.0, "dot": true,
			"color": Color(0.75, 0.78, 0.82, 1.0), "outline": true,
		})
		_apply_display({"aspect": "native_16_9", "fov": DEFAULT_HFOV_DEG})
		_load_aim_profile(null)
		_apply_graphics(_read_graphics(null))
		_load_weapon_override(null)
		_apply_outline_preset(OTLTargetVisual.OUTLINE_DEFAULT)
		_hud_settings = _read_hud_settings(null)
	# Push the saved loadout into the runner before the first drill starts.
	_apply_weapon_override()
	_apply_hud_settings()


## Read the `[weapon]` section (Play hub loadout): `id = ""` = each drill's own weapon.
func _load_weapon_override(cfg: ConfigFile) -> void:
	var source: ConfigFile = cfg
	if source == null:
		source = ConfigFile.new()
		if source.load(SETTINGS_PATH) != OK:
			source = null
	_weapon_override = ""
	if source == null:
		return
	_weapon_override = str(source.get_value("weapon", "id", "")).strip_edges()


## Apply _weapon_override to the runner (no-op while the bridge is offline).
func _apply_weapon_override() -> void:
	if runner != null:
		runner.call("set_weapon", _weapon_override)


## Save `[weapon] id` back to settings.cfg without disturbing any other section.
func _save_weapon_override() -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	cfg.set_value("weapon", "id", _weapon_override)
	cfg.save(SETTINGS_PATH)


## Hub loadout changed: remember it, push it to the runner and persist it. The next drill
## (and an immediate re-configure of the active drill) uses the new weapon.
func _on_weapon_changed(weapon_id: String) -> void:
	_weapon_override = weapon_id.strip_edges()
	_save_weapon_override()
	_apply_weapon_override()
	# Re-configure an idle drill so its next start already reflects the new weapon. Never
	# touch a running drill.
	if not _active and _meta.has("id") and runner != null:
		if bool(runner.call("configure", str(_meta.get("id", "")), str(_meta.get("preset", DEFAULT_PRESET)))):
			var meta: Dictionary = _parse_json(str(runner.call("get_drill_meta")))
			if not meta.is_empty():
				_meta = meta


## Cache the weapon catalogue (list_weapons) for in-drill switching. No-op when offline.
func _load_weapons_catalogue() -> void:
	_weapons = []
	if runner == null:
		return
	var payload: Dictionary = _parse_json(str(runner.call("list_weapons")))
	var raw: Variant = payload.get("weapons", [])
	if raw is Array:
		for entry in raw:
			if entry is Dictionary:
				_weapons.append(entry)


## Mouse wheel while a drill is running: step through the weapon catalogue (-1 = previous,
## +1 = next, wraps around).
func _cycle_weapon(step: int) -> void:
	if step == 0:
		return
	if _weapons.is_empty():
		_load_weapons_catalogue()
	if _weapons.is_empty():
		return
	var current: String = str(_meta.get("weapon", "")).strip_edges()
	if current.is_empty():
		current = _weapon_override
	var idx: int = -1
	for i in range(_weapons.size()):
		if str((_weapons[i] as Dictionary).get("id", "")) == current:
			idx = i
			break
	var next_idx: int
	if idx < 0:
		next_idx = 0 if step > 0 else _weapons.size() - 1
	else:
		next_idx = posmod(idx + step, _weapons.size())
	_swap_weapon(str((_weapons[next_idx] as Dictionary).get("id", "")))


## Live weapon switch while a drill is running. The bridge swaps the active drill's weapon
## in place (recoil pattern, fire mode, damage, magazine and recoil-reset physics all follow
## the new weapon) while the run's timer, score and targets keep going. The choice becomes
## the saved loadout so the next drill starts with it, and the HUD bar updates.
func _swap_weapon(weapon_id: String) -> void:
	var id: String = weapon_id.strip_edges()
	if runner == null or id.is_empty():
		return
	if id == str(_meta.get("weapon", "")).strip_edges():
		return
	runner.call("set_weapon", id)
	var new_meta: Dictionary = _parse_json(str(runner.call("get_drill_meta")))
	if str(new_meta.get("weapon", "")) != id:
		# Unknown id: the bridge rejected it and kept the previous weapon.
		return
	_meta = new_meta
	_weapon_override = id
	_save_weapon_override()
	if _hud != null:
		_hud.call("set_weapon", id)
	if _shell != null and _shell.has_method("sync_weapon_selection"):
		_shell.call("sync_weapon_selection", id)


## Read the `[graphics]` section: {preset, low_latency, background}. A null cfg yields the
## defaults. Unknown background keys fall back to the default backdrop (dusk).
func _read_graphics(cfg: ConfigFile) -> Dictionary:
	var preset := DEFAULT_GFX_PRESET
	var low_latency := false
	var background := OTLWorldEnv.DEFAULT_BACKDROP
	if cfg != null:
		var raw: String = str(cfg.get_value("graphics", "preset", preset)).strip_edges().to_lower()
		if GFX_PRESETS.has(raw):
			preset = raw
		low_latency = bool(cfg.get_value("graphics", "low_latency", false))
		var raw_bg: String = str(cfg.get_value("graphics", "background", background)).strip_edges().to_lower()
		if OTLWorldEnv.BACKDROPS.has(raw_bg):
			background = raw_bg
	return {"preset": preset, "low_latency": low_latency, "background": background}


## Apply a graphics preset + backdrop to the 3D viewport, lighting rig and world environment
## (idempotent; cheap). The backdrop only changes sky / haze / light colour + energy; the sun
## direction and the arena fog profile (density = profile * backdrop fog scale) are preserved.
func _apply_graphics(cfg: Dictionary) -> void:
	var preset: String = str(cfg.get("preset", DEFAULT_GFX_PRESET))
	if not GFX_PRESETS.has(preset):
		preset = DEFAULT_GFX_PRESET
	var p: Dictionary = GFX_PRESETS[preset]
	var low_latency: bool = bool(cfg.get("low_latency", false))
	var background: String = str(cfg.get("background", OTLWorldEnv.DEFAULT_BACKDROP)).strip_edges().to_lower()
	if not OTLWorldEnv.BACKDROPS.has(background):
		background = OTLWorldEnv.DEFAULT_BACKDROP
	var vp: Viewport = get_viewport()
	if vp != null:
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		vp.scaling_3d_scale = float(p["scale"])
		var msaa_key: String = str(p["msaa"])
		if msaa_key == "2x":
			vp.msaa_3d = Viewport.MSAA_2X
		elif msaa_key == "off":
			vp.msaa_3d = Viewport.MSAA_DISABLED
		else:
			vp.msaa_3d = Viewport.MSAA_4X
		vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if bool(p["fxaa"]) else Viewport.SCREEN_SPACE_AA_DISABLED
		vp.use_taa = bool(p["taa"])
		vp.use_debanding = true
	if _rig != null and is_instance_valid(_rig):
		_rig.apply_backdrop(background)
		_rig.set_reflections_enabled(bool(p.get("reflection", true)))
		_rig.set_shadow_splits(int(p.get("shadow_splits", OTLLightingRig.KEY_SHADOW_SPLITS)))
		var env: OTLWorldEnv = _rig.get_world_env()
		if env != null:
			env.set_ssil(bool(p["ssil"]))
			env.set_ssr(bool(p.get("ssr", true)))
			env.set_volumetric_fog(bool(p.get("volumetric", true)))
			env.set_color_grade(str(p.get("grade", "default")))
		var pom_layers: int = int(p.get("pom", OTLMapMaterials.SURFACE_POM_LAYERS_DEFAULT))
		OTLMapMaterials.set_pom_quality(pom_layers, 1.0 if pom_layers > 1 else 0.0)
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED if low_latency else DisplayServer.VSYNC_ENABLED)
	_graphics = {"preset": preset, "low_latency": low_latency, "background": background}


## Settings "Graphics" changed: apply live (the view already persisted [graphics]).
func _on_graphics_changed(cfg: Dictionary) -> void:
	_apply_graphics(cfg)


## Read the [hud] section: {realistic_mag_cap, recoil_ghost}. Both default to false
## (bottomless magazines, no recoil ghost trace). A null cfg yields the defaults.
func _read_hud_settings(cfg: ConfigFile) -> Dictionary:
	var realistic := false
	var ghost := false
	if cfg != null:
		realistic = bool(cfg.get_value("hud", "realistic_mag_cap", false))
		ghost = bool(cfg.get_value("hud", "recoil_ghost", false))
	return {"realistic_mag_cap": realistic, "recoil_ghost": ghost}


## Apply the HUD & firing options: the realistic magazine cap on the runner (off = bottomless)
## and the recoil ghost overlay flag on the HUD. Safe while the bridge is offline.
func _apply_hud_settings() -> void:
	var realistic: bool = bool(_hud_settings.get("realistic_mag_cap", false))
	if runner != null and runner.has_method("set_realistic_mag_cap"):
		runner.call("set_realistic_mag_cap", realistic)
	if _hud != null and _hud.has_method("set_recoil_ghost"):
		_hud.call("set_recoil_ghost", bool(_hud_settings.get("recoil_ghost", false)))


## Settings "HUD & Firing" changed: apply live (the view already persisted [hud]).
func _on_hud_settings_changed(cfg: Dictionary) -> void:
	_hud_settings = {
		"realistic_mag_cap": bool(cfg.get("realistic_mag_cap", false)),
		"recoil_ghost": bool(cfg.get("recoil_ghost", false)),
	}
	_apply_hud_settings()


## Persist one [hud] flag (G toggles the recoil ghost mid-drill) without disturbing any
## other key in user://settings.cfg.
func _save_hud_setting(key: String, value: bool) -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	cfg.set_value("hud", key, value)
	cfg.save(SETTINGS_PATH)


## Settings "Aim & Sensitivity" changed: apply to the live runner right away (set_aim_model)
## and remember it in memory so the next drill start uses it without re-reading the file.
func _on_aim_changed(cfg: Dictionary) -> void:
	var game_id: String = str(cfg.get("game_id", _aim_game_id)).strip_edges()
	var sens: float = float(cfg.get("sens", _aim_sens))
	var dpi: float = float(cfg.get("dpi", _aim_dpi))
	if not game_id.is_empty():
		_aim_game_id = game_id
	if sens > 0.0:
		_aim_sens = sens
	if dpi > 0.0:
		_aim_dpi = dpi
	if runner != null:
		runner.call("set_aim_model", _deg_per_count_for(_aim_game_id, _aim_sens, _aim_dpi))


## Read the `[aim]` section written by the Calibrator ("Use as aim profile") or the Settings
## Aim & Sensitivity card. `cfg == null` reloads the file from disk (used before each drill so
## an edit applies without a restart).
func _load_aim_profile(cfg: ConfigFile) -> void:
	var source: ConfigFile = cfg
	if source == null:
		source = ConfigFile.new()
		if source.load(SETTINGS_PATH) != OK:
			source = null
	_aim_game_id = AIM_REFERENCE_GAME
	_aim_sens = AIM_DEFAULT_SENS
	_aim_dpi = AIM_DEFAULT_DPI
	if source == null:
		return
	var game_id: String = str(source.get_value("aim", "game_id", AIM_REFERENCE_GAME)).strip_edges()
	var sens: float = float(source.get_value("aim", "sens", AIM_DEFAULT_SENS))
	var dpi: float = float(source.get_value("aim", "dpi", AIM_DEFAULT_DPI))
	if not game_id.is_empty():
		_aim_game_id = game_id
	if sens > 0.0:
		_aim_sens = sens
	if dpi > 0.0:
		_aim_dpi = dpi


## Database path: env override (tests) > settings "data/db_path" > default.
func _saved_db_path() -> String:
	var env_path: String = str(OS.get_environment(ENV_DB_PATH)).strip_edges()
	if not env_path.is_empty():
		return env_path
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return DEFAULT_DB_PATH
	var path: String = str(cfg.get_value("data", "db_path", DEFAULT_DB_PATH)).strip_edges()
	return path if not path.is_empty() else DEFAULT_DB_PATH


## Shadow reach + haze for the arena being loaded ("" restores the defaults).
func _apply_arena_lighting(map_id: String) -> void:
	if _rig == null or not is_instance_valid(_rig):
		return
	_rig.apply_arena_profile(map_id)


# ---------------------------------------------------------------------------
# Crosshair + display
# ---------------------------------------------------------------------------

func _apply_crosshair(cfg: Dictionary) -> void:
	_crosshair = cfg.duplicate(true)
	if _hud != null and _hud.has_method("set_crosshair"):
		_hud.call("set_crosshair", _crosshair)


## Target silhouette outline preset: cyan | magenta | yellow | red | off (shared by every target).
func _apply_outline_preset(preset: String) -> void:
	OTLTargetVisual.set_outline_preset(preset)


func _apply_display(cfg: Dictionary) -> void:
	_display = cfg.duplicate(true)
	_hfov_deg = clampf(float(cfg.get("fov", DEFAULT_HFOV_DEG)), 60.0, 140.0)
	if cfg.has("target_outline"):
		_apply_outline_preset(str(cfg.get("target_outline", OTLTargetVisual.OUTLINE_DEFAULT)))
	if _camera == null:
		return
	# Every aspect preset keeps vertical-FOV parity: the camera uses KEEP_HEIGHT and `fov` is
	# the vertical FOV derived from the reference HFOV for the preset's aspect ratio.
	# NOTE: "stretch_4_3" matches the vertical FOV of a 4:3-stretched game; no horizontal 3-D
	# stretch is applied to the rendered image (the window keeps its own aspect).
	var aspect_key: String = str(cfg.get("aspect", "native_16_9"))
	var ratio: Array = ASPECT_RATIOS.get(aspect_key, ASPECT_RATIOS["native_16_9"])
	var aw: float = float(ratio[0])
	var ah: float = float(ratio[1])
	_camera.keep_aspect = Camera3D.KEEP_HEIGHT
	_camera.fov = clampf(_vfov_for_hfov(_hfov_deg, aw, ah), 1.0, 179.0)


## Vertical FOV for a horizontal FOV at aspect `aw:ah` — from input_cal when the bridge is
## loaded, otherwise the same formula offline.
func _vfov_for_hfov(hfov_deg: float, aw: float, ah: float) -> float:
	if input_cal != null:
		var raw: Variant = input_cal.call("fov_vfov", hfov_deg, aw, ah)
		if typeof(raw) == TYPE_FLOAT or typeof(raw) == TYPE_INT:
			var v: float = float(raw)
			if v > 0.0 and v < 179.0:
				return v
	if aw <= 0.0 or ah <= 0.0:
		return hfov_deg
	return rad_to_deg(2.0 * atan(tan(deg_to_rad(hfov_deg) * 0.5) * (ah / aw)))


# ---------------------------------------------------------------------------
# Input
# ---------------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	if not _active:
		return

	if event is InputEventMouseMotion:
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			var mm: InputEventMouseMotion = event as InputEventMouseMotion
			# screen_relative is unscaled by the canvas stretch mode; mouse right = +yaw,
			# mouse up (negative Y) = +pitch (positive pitch looks up in sim_core).
			_pending_dx += mm.screen_relative.x
			_pending_dy -= mm.screen_relative.y
		return

	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb.pressed and (mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			# Mouse wheel cycles the weapon mid-drill (recoil + physics swap live). While the
			# searchable picker is open the wheel moves its highlight instead.
			if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
				if _picker_open():
					_hud.call("weapon_picker_key", KEY_UP if mb.button_index == MOUSE_BUTTON_WHEEL_UP else KEY_DOWN, 0)
				else:
					_cycle_weapon(-1 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1)
			return
		if mb.pressed and _cover_mod != null and is_instance_valid(_cover_mod):
			# Drill #12 (grid_cover mod): LMB places, RMB undoes while the mod is loaded.
			if mb.button_index == MOUSE_BUTTON_LEFT:
				if bool(_cover_mod.call("get_edit_mode")):
					_cover_mod.call("place_at_aim", _camera)
			elif mb.button_index == MOUSE_BUTTON_RIGHT:
				_cover_mod.call("undo_last")
		return

	if event is InputEventKey:
		var key: InputEventKey = event as InputEventKey
		if not key.pressed or key.echo:
			return
		# In-drill weapon picker (B): while open it owns the keyboard — type to search,
		# Up/Down to move, Enter to equip, Esc / B to close.
		if _picker_open():
			_picker_key(key)
			return
		if key.keycode == KEY_ESCAPE:
			_exit_drill()
		elif key.keycode == KEY_R:
			# R = instant restart. While the grid_cover mod (Drill #12) is in edit mode the same
			# key keeps its mod meaning: remove every placed piece.
			if _cover_editing():
				_cover_mod.call("reset_edits")
			else:
				_restart_drill()
		elif key.keycode == KEY_TAB and _cover_mod != null and is_instance_valid(_cover_mod):
			_cover_mod.call("toggle_edit")
		elif key.keycode == KEY_B:
			_toggle_weapon_picker()
		elif key.keycode == KEY_G:
			_toggle_recoil_ghost()


func _restart_drill() -> void:
	if not _active or runner == null:
		return
	runner.call("reset")
	if _cover_mod != null and is_instance_valid(_cover_mod):
		_cover_mod.call("reset_edits")
	_pending_dx = 0.0
	_pending_dy = 0.0
	_finish_handled = false
	_started_ms = int(Time.get_unix_time_from_system() * 1000.0)
	if _targets != null:
		_targets.clear_all()
	_reset_vfx()
	_update_camera_from_snapshot()


func _picker_open() -> bool:
	return _hud != null and _hud.has_method("is_weapon_picker_open") and bool(_hud.call("is_weapon_picker_open"))


func _toggle_weapon_picker() -> void:
	if _hud == null or not _hud.has_method("toggle_weapon_picker"):
		return
	_hud.call("toggle_weapon_picker")
	_pending_dx = 0.0
	_pending_dy = 0.0


## Forward one key press to the open weapon picker. The HUD owns the filter text and the
## highlighted row; an "apply" answer (1) equips the highlighted weapon live.
func _picker_key(key: InputEventKey) -> void:
	if _hud == null:
		return
	var action: int = int(_hud.call("weapon_picker_key", int(key.keycode), int(key.unicode)))
	if action == 1:
		var weapon_id: String = str(_hud.call("weapon_picker_selected"))
		_hud.call("close_weapon_picker")
		if not weapon_id.is_empty():
			_swap_weapon(weapon_id)


## G mid-drill: toggle the recoil ghost overlay, persist [hud] recoil_ghost and keep the
## Settings toggle in sync.
func _toggle_recoil_ghost() -> void:
	if _hud == null or not _hud.has_method("toggle_recoil_ghost"):
		return
	var enabled: bool = bool(_hud.call("toggle_recoil_ghost"))
	_hud_settings["recoil_ghost"] = enabled
	_save_hud_setting("recoil_ghost", enabled)
	if _shell != null and _shell.has_method("sync_hud_settings"):
		_shell.call("sync_hud_settings", _hud_settings.duplicate())


func _cover_editing() -> bool:
	return _cover_mod != null and is_instance_valid(_cover_mod) and bool(_cover_mod.call("get_edit_mode"))


func _buttons_mask() -> int:
	var bits: int = 0
	var editing_cover: bool = _cover_mod != null and is_instance_valid(_cover_mod) and bool(_cover_mod.call("get_edit_mode"))
	if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and not editing_cover:
		bits |= BTN_FIRE
	if Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT) and not (_cover_mod != null and is_instance_valid(_cover_mod)):
		bits |= BTN_ALT_FIRE
	if Input.is_physical_key_pressed(KEY_SPACE):
		bits |= BTN_JUMP
	if Input.is_physical_key_pressed(KEY_CTRL) or Input.is_physical_key_pressed(KEY_C):
		bits |= BTN_CROUCH
	if Input.is_physical_key_pressed(KEY_R) and not (_cover_mod != null and is_instance_valid(_cover_mod)):
		bits |= BTN_RELOAD
	if Input.is_physical_key_pressed(KEY_F) and not editing_cover:
		bits |= BTN_WEAPON_ALT
	return bits


# ---------------------------------------------------------------------------
# Drill lifecycle
# ---------------------------------------------------------------------------

## Blind A/B round requested by the ML Sens Optimizer view. The round runs on the candidate
## or current cm/360 (deg_per_count precomputed by the view) instead of the [aim] profile;
## the candidate sens is never shown in the drill UI so the comparison stays blind.
func _on_ab_round_requested(meta: Dictionary) -> void:
	if meta.is_empty():
		return
	if _active:
		return
	_ab_round = meta.duplicate(true)
	var drill_id: String = str(_ab_round.get("drill_id", "01_static_grid_acquisition"))
	var preset: String = str(_ab_round.get("preset", DEFAULT_PRESET))
	if preset.is_empty():
		preset = DEFAULT_PRESET
	_on_drill_requested(drill_id, preset)
	if not _active:
		_ab_round = {}


func _on_drill_requested(drill_id: String, preset: String) -> void:
	if runner == null:
		push_warning("Sightline: DrillRunnerNode is offline - cannot start '%s'." % drill_id)
		return
	var preset_key: String = preset
	if preset_key.is_empty():
		if _services != null:
			preset_key = str(_services.get("preset"))
		if preset_key.is_empty():
			preset_key = DEFAULT_PRESET

	if not bool(runner.call("configure", drill_id, preset_key)):
		push_warning("Sightline: configure('%s', '%s') failed." % [drill_id, preset_key])
		return

	var meta: Dictionary = _parse_json(str(runner.call("get_drill_meta")))
	if meta.is_empty():
		push_warning("Sightline: get_drill_meta() returned no data after configure().")
		return

	_meta = meta
	var dpc: float = _aim_deg_per_count()
	var ab_dpc: float = float(_ab_round.get("deg_per_count", 0.0))
	if not _ab_round.is_empty() and ab_dpc > 0.0:
		dpc = ab_dpc
	runner.call("set_aim_model", dpc)
	runner.call("reset")
	_load_arena(meta)

	if _targets != null:
		_targets.clear_all()
	_reset_vfx()

	_pending_dx = 0.0
	_pending_dy = 0.0
	_finish_handled = false
	_active = true
	_started_ms = int(Time.get_unix_time_from_system() * 1000.0)

	_update_camera_from_snapshot()

	if _hud != null:
		_hud.call("bind", runner)
	if _shell != null:
		_shell.call("on_drill_started", meta)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## Degrees of yaw per raw mouse count for the ACTIVE aim profile: `yaw(aim_game) * sens / dpi`
## as returned by input_cal.to_cm360 (not a hardcoded reference). Re-read from settings each
## time so a profile saved by the Calibrator applies on the next drill start.
func _aim_deg_per_count() -> float:
	_load_aim_profile(null)
	return _deg_per_count_for(_aim_game_id, _aim_sens, _aim_dpi)


## Degrees per count for an explicit profile (used live by the Settings card via
## _on_aim_changed, which already holds the values in memory).
func _deg_per_count_for(game_id: String, sens: float, dpi: float) -> float:
	if input_cal != null:
		var info: Dictionary = _parse_json(str(input_cal.call("to_cm360", game_id, sens, dpi, 1.0)))
		var dpc: float = float(info.get("deg_per_count", 0.0))
		if dpc > 0.0:
			return dpc
	return DEFAULT_DEG_PER_COUNT


## cm/360 of an aim profile (via input_cal.to_cm360, with an analytic fallback). Re-read from
## settings each time by callers that need the *active* profile. Used for `sessions.sens_cm360`
## and by the ML Sens Optimizer view.
func _cm360_for(game_id: String, sens: float, dpi: float) -> float:
	if input_cal != null and sens > 0.0 and dpi > 0.0:
		var info: Dictionary = _parse_json(str(input_cal.call("to_cm360", game_id, sens, dpi, 1.0)))
		var cm: float = float(info.get("cm360", 0.0))
		if cm > 0.0:
			return cm
	var dpc: float = _deg_per_count_for(game_id, sens, dpi)
	if dpc > 0.0 and dpi > 0.0:
		return (360.0 / dpc) * 2.54 / dpi
	return 0.0


func _load_arena(meta: Dictionary) -> void:
	if OTLModLoader.is_loaded("grid_cover"):
		OTLModLoader.unload_mod("grid_cover")
	_cover_mod = null

	if _arena != null and is_instance_valid(_arena):
		_world.remove_child(_arena)
		_arena.queue_free()
		_arena = null

	var map_id: String = str(meta.get("map", ""))
	_apply_arena_lighting(map_id)
	_arena = OTLMapLoader.load_map(map_id)
	_arena.name = "Arena"
	_world.add_child(_arena)
	# Box-projected reflection probe fitted to this arena, captured from the player's eye.
	if _rig != null and is_instance_valid(_rig) and _arena.has_method("get_spawn_transform"):
		var spawn_xf: Transform3D = _arena.get_spawn_transform()
		_rig.fit_reflection_probe(_arena, spawn_xf.origin + Vector3(0.0, 1.65, 0.0))

	# Lazy mod: only touched when the configured drill asks for it (Drill #12).
	if str(meta.get("mod_required", "")) == "grid_cover":
		_cover_mod = OTLModLoader.load_mod("grid_cover", _arena)
		if _cover_mod != null:
			_cover_mod.call("set_edit_mode", true)


func _exit_drill() -> void:
	if not _active:
		return
	_active = false
	_finish_handled = true
	_ab_round = {}
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if _targets != null:
		_targets.clear_all()
	_reset_vfx()
	if _hud != null:
		_hud.call("bind", null)
	if _cover_mod != null and is_instance_valid(_cover_mod):
		# The grid_cover mod lives only as long as Drill #12 is loaded.
		OTLModLoader.unload_mod("grid_cover")
	_cover_mod = null
	if runner != null:
		runner.call("reset")
	if _shell != null:
		_shell.set("visible", true)
		_shell.call("show_screen", "hub")


func _process(delta: float) -> void:
	if not _active or runner == null:
		return

	var step: float = clampf(delta, 0.0, MAX_FRAME_STEP_S)
	var dx: float = _pending_dx
	var dy: float = _pending_dy
	_pending_dx = 0.0
	_pending_dy = 0.0

	var move_fwd: float = 0.0
	if Input.is_physical_key_pressed(KEY_W):
		move_fwd += 1.0
	if Input.is_physical_key_pressed(KEY_S):
		move_fwd -= 1.0
	var move_strafe: float = 0.0
	if Input.is_physical_key_pressed(KEY_D):
		move_strafe += 1.0
	if Input.is_physical_key_pressed(KEY_A):
		move_strafe -= 1.0

	# One bridge call per frame: the runner splits the frame into fixed 1/240 s ticks internally.
	runner.call("advance", step, dx, dy, move_fwd, move_strafe, _buttons_mask())

	var snap: PackedFloat32Array = _update_camera_from_snapshot()

	var flat: PackedFloat32Array = PackedFloat32Array()
	if _targets != null:
		var flat_raw: Variant = runner.call("get_targets")
		if flat_raw is PackedFloat32Array:
			flat = flat_raw as PackedFloat32Array
			_targets.sync(flat, step)

	if not snap.is_empty():
		_update_shot_vfx(snap, flat)

	# Finish detection is polled AFTER advance() returns: calling back into the runner from
	# inside its own signal emission would re-enter the native object while it is borrowed.
	if not _finish_handled and bool(runner.call("is_finished")):
		_finish_handled = true
		_finish_drill()


# Moves the camera from the runner's current snapshot and returns that snapshot (empty when
# the bridge is offline or returns an unexpected shape).
func _update_camera_from_snapshot() -> PackedFloat32Array:
	if _camera == null or runner == null:
		return PackedFloat32Array()
	var snap_raw: Variant = runner.call("get_snapshot")
	if not (snap_raw is PackedFloat32Array):
		return PackedFloat32Array()
	var s: PackedFloat32Array = snap_raw as PackedFloat32Array
	if s.size() < 46:
		return PackedFloat32Array()
	# sim_core aim_basis(): forward = (sin(yaw)cos(pitch), sin(pitch), -cos(yaw)cos(pitch)),
	# right = (cos(yaw), 0, sin(yaw)); the camera looks down local -Z. Recoil kick is added to
	# the view like the shot direction in the engine.
	var yaw: float = deg_to_rad(s[SNAP_YAW_DEG] + s[SNAP_RECOIL_YAW_DEG])
	var pitch: float = deg_to_rad(s[SNAP_PITCH_DEG] + s[SNAP_RECOIL_PITCH_DEG])
	var fwd: Vector3 = Vector3(sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch))
	var right: Vector3 = Vector3(cos(yaw), 0.0, sin(yaw))
	var up: Vector3 = right.cross(fwd).normalized()
	_camera.global_transform = Transform3D(
		Basis(right, up, -fwd),
		Vector3(s[SNAP_EYE_X], s[SNAP_EYE_Y], s[SNAP_EYE_Z])
	)
	return s


# Clears the shot counter baseline and every live VFX (drill start / restart / exit / finish).
func _reset_vfx() -> void:
	_last_shots_fired = -1
	if _vfx != null and is_instance_valid(_vfx):
		_vfx.reset()


# Event-driven shot feedback: the snapshot's shots_fired counter going up means a round left
# the barrel this frame. A first sighting (baseline < 0) only records the counter, so a
# restart never fires a phantom tracer.
func _update_shot_vfx(snap: PackedFloat32Array, flat: PackedFloat32Array) -> void:
	var fired: int = int(round(snap[SNAP_SHOTS_FIRED]))
	if _last_shots_fired < 0:
		_last_shots_fired = fired
		return
	if fired <= _last_shots_fired:
		_last_shots_fired = fired
		return
	_last_shots_fired = fired
	if _vfx == null or not is_instance_valid(_vfx) or _camera == null:
		return

	var xf: Transform3D = _camera.global_transform
	var origin: Vector3 = xf.origin
	var fwd: Vector3 = -xf.basis.z
	var right: Vector3 = xf.basis.x
	var up: Vector3 = xf.basis.y
	var muzzle: Vector3 = origin + right * MUZZLE_RIGHT + up * MUZZLE_UP + fwd * MUZZLE_FWD
	var hit: bool = snap[SNAP_LAST_HIT] > 0.5
	var head: bool = hit and snap[SNAP_LAST_HEAD] > 0.5

	# Which target did the shot land on? Nearest visible target sphere along the ray; on a
	# reported miss with no sphere in the way, the ray falls through to the world raycast.
	var target_hit: bool = false
	var target_center: Vector3 = origin + fwd * 30.0
	var target_t: float = SHOT_RAY_LENGTH
	if hit:
		var best_t: float = SHOT_RAY_LENGTH
		var count: int = int(flat.size() / TARGET_STRIDE)
		for i in count:
			var b: int = i * TARGET_STRIDE
			if flat[b + TARGET_FIELD_VISIBLE] <= 0.5:
				continue
			var c := Vector3(flat[b + 1], flat[b + 2], flat[b + 3])
			var r: float = flat[b + 4] * 1.35
			var oc: Vector3 = c - origin
			var proj: float = oc.dot(fwd)
			if proj <= 0.0 or proj > best_t:
				continue
			var perp2: float = oc.length_squared() - proj * proj
			if perp2 > r * r:
				continue
			best_t = proj
			target_t = proj
			target_center = c
			target_hit = true

	var end_point: Vector3 = origin + fwd * target_t
	var normal: Vector3 = -fwd
	if not target_hit:
		var space: PhysicsDirectSpaceState3D = null
		var vp: Viewport = get_viewport()
		if vp != null:
			var world3d: World3D = vp.find_world_3d()
			if world3d != null:
				space = world3d.direct_space_state
		if space != null:
			var from: Vector3 = origin + fwd * 0.25
			var to: Vector3 = origin + fwd * SHOT_RAY_LENGTH
			var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from, to)
			var res: Dictionary = space.intersect_ray(query)
			if not res.is_empty():
				end_point = res.get("position", to)
				normal = res.get("normal", -fwd)
		if hit:
			# A hit without a sphere match (e.g. target already removed): place the ring along
			# the ray so the player still gets the confirmation.
			target_center = end_point

	_vfx.spawn_shot(muzzle, end_point, head, hit, target_center, normal, fwd)


func _finish_drill() -> void:
	_active = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

	var result: Dictionary = _parse_json(str(runner.call("get_result_json")))
	if result.is_empty():
		result = _meta.duplicate(true)

	if _targets != null:
		_targets.clear_all()
	_reset_vfx()
	if _hud != null:
		_hud.call("bind", null)

	# ---- telemetry session (keys = telemetry::SessionInput) ----
	var now_ms: int = int(Time.get_unix_time_from_system() * 1000.0)
	var shots_fired: int = int(result.get("shots_fired", 0))
	var shots_hit: int = int(result.get("shots_hit", 0))
	var accuracy_pct: float = 0.0
	if shots_fired > 0:
		accuracy_pct = clampf(float(shots_hit) / float(shots_fired) * 100.0, 0.0, 100.0)
	var duration_ms: int = int(result.get("duration_ms", 0.0))
	if duration_ms <= 0:
		duration_ms = maxi(0, now_ms - _started_ms)
	var axis_value: Variant = result.get("axis_scores", [])
	var axis_scores: Array = axis_value if axis_value is Array else []
	var angle_clearing: float = 0.0
	if axis_scores.size() > 5:
		angle_clearing = float(axis_scores[5])
	var overshoot_bias: float = float(result.get("overshoot_bias_deg", 0.0))
	# cm/360 of the aim profile that was active while this drill ran (ML Sens Optimizer input).
	# Blind A/B rounds run on the candidate/current cm/360 chosen by the optimizer, not [aim].
	_load_aim_profile(null)
	var sens_cm360: float = _cm360_for(_aim_game_id, _aim_sens, _aim_dpi)
	var ab_cm360: float = float(_ab_round.get("cm360", 0.0))
	if not _ab_round.is_empty() and ab_cm360 > 0.0:
		sens_cm360 = ab_cm360

	var session := {
		"drill_id": str(result.get("drill_id", _meta.get("id", ""))),
		"drill_number": int(result.get("number", _meta.get("number", 0))),
		"title": str(result.get("title", _meta.get("title", ""))),
		"preset": str(result.get("preset", _meta.get("preset", DEFAULT_PRESET))),
		"started_at_unix_ms": _started_ms,
		"duration_ms": duration_ms,
		"score": int(round(float(result.get("score", 0.0)))),
		"accuracy": accuracy_pct,
		"ttk_ms": float(result.get("avg_reaction_ms", 0.0)),
		"avg_reaction_ms": float(result.get("avg_reaction_ms", 0.0)),
		"overshoot_bias_deg": overshoot_bias,
		"counter_strafe_deadzone_pct": float(result.get("counter_strafe_pct", 0.0)),
		"recoil_reset_discipline_pct": float(result.get("reset_discipline_pct", 0.0)),
		"angle_clearing_score": angle_clearing,
		"tap_cadence_rpm": float(result.get("tap_cadence_rpm", 0.0)),
		"shots_fired": shots_fired,
		"shots_hit": shots_hit,
		"heads_hit": int(result.get("heads_hit", 0)),
		"kills": int(result.get("kills", 0)),
		"best_combo": int(result.get("best_combo", 0)),
		"sens_cm360": sens_cm360,
		"axis_scores": axis_scores,
	}

	# Per-shot log (target_id, hit, reaction_ms, error_deg, overshoot_deg, ...) for the Analytics
	# view and the telemetry `shots` table. JSON.parse_string turns every number into a float,
	# and the telemetry Shot struct types `index` / `target_id` as u32 (serde rejects 3.0), so
	# those two are re-typed as ints before logging and before handing the array to Analytics.
	var shots_value: Variant = JSON.parse_string(str(runner.call("shots_json")))
	if shots_value is Array:
		var shots_for_log: Array = []
		for entry in (shots_value as Array):
			if entry is Dictionary:
				var sh: Dictionary = (entry as Dictionary).duplicate()
				sh["index"] = int(sh.get("index", 0))
				sh["target_id"] = int(sh.get("target_id", 0))
				shots_for_log.append(sh)
		session["shots"] = shots_for_log
		result["shots"] = shots_value

	# Extra fields for the Analytics view (ignored by log_session).
	result["accuracy"] = accuracy_pct
	result["overshoot_bias_deg"] = overshoot_bias
	result["session_id"] = -1
	if _shell != null:
		result["preset"] = str(session["preset"])

	if telemetry != null:
		var sid: int = int(telemetry.call("log_session", JSON.stringify(session)))
		result["session_id"] = sid

	if not _ab_round.is_empty():
		result["ab_round"] = _ab_round.duplicate(true)
		_ab_round = {}

	if _shell != null:
		_shell.call("on_drill_finished", result)


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _parse_json(text: String) -> Dictionary:
	if text.is_empty():
		return {}
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		return parsed as Dictionary
	return {}
