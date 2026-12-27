# Bridge data layout (v2, locked)

Companion to [`godot/bridge_api.txt`](../godot/bridge_api.txt) (method manifest). This file pins the
exact payload shapes that `crates/gdext_bridge` emits and `godot/` consumes. Bump both together.

> **v2 (v0.4.0):** `get_snapshot()` grew from 43 to **46** floats (`s[43]` magazine cap, `s[44]`
> pellets in the last shot, `s[45]` pellet hits in the last shot); `advance()` gained button bit
> **32** (`weapon_alt`, alt-fire); `list_weapons()` gained `game_ref, archetype, recoil_model, ads,
> falloff, pellets, alt_fire, rpm_ramp` and lists 66 weapons; `list_drills()` reports 32 drills and
> version `0.4.0`; new methods `set_realistic_mag_cap(enabled)` and `get_pellet_marks()`
> (per-pellet spread markers of the last shot; 46 methods total); `set_weapon()` still swaps live.

## `DrillRunnerNode`

### `list_drills() -> String` (JSON)

```json
{
  "drills": [{
    "id": "21_long_range_tap_reset", "number": 21, "title": "Long-Range Tap & Reset",
    "summary": "…", "archetype": "long_range_tap_reset", "tags": ["flagship", "tapping"],
    "flagship": true, "duration_s": 60.0, "map": "long_lane_arena", "weapon": "long_range_tap_rifle",
    "mod_required": "", "axis": "tap_cadence",
    "games": ["valorant", "cs2"], "difficulty": "pro",
    "presets": ["tac_fps", "hero_arena", "battle_royale", "extraction"],
    "sub_modes": ["one_tap_50m", "two_round_burst", "long_lane_duel", "tap_cadence"]
  }],
  "presets": [{"key": "tac_fps", "label": "Tactical FPS"}, "…4 total…"],
  "flagship_id": "21_long_range_tap_reset",
  "version": "0.4.0"
}
```

`sub_modes` is `[]` for every drill except #21. Drills are sorted by `number`; there are 32 (#29-#32 are the v0.4.0 shotgun drills: `close_quarters_pellet_snap`, `tight_angle_ambush_punish`, `multi_entry_choke_hold`, `vertical_drop_shotgun_duel`).
`games` (non-empty, ids `valorant` / `cs2` only as data) and `difficulty` (`warmup` |
`competitive` | `pro`) come straight from the drill TOML and drive the Play hub game-focus pills,
the drill-card badge, drill previews and the optimizer's per-game targets.

### `list_weapons() -> String` (JSON)

```json
{
  "weapons": [{
    "id": "ar_standard", "name": "Standard Rifle", "class": "rifle", "fire_mode": "auto",
    "rpm": 600.0, "damage": 30.0, "headshot_multiplier": 4.0, "magazine": 30, "burst_count": 1,
    "game_ref": "otl_original", "archetype": "balanced_auto_rifle", "recoil_model": "legacy",
    "recoil": {
      "per_shot_pitch_deg": 0.9, "per_shot_yaw_deg": 0.35, "max_shots": 12,
      "pattern_seed": 7, "yaw_frequency": 0.55, "reset_delay_s": 0.18,
      "reset_speed": 14.0, "reset_ready_ms": 251.42857
    },
    "ads": {"zoom": 1.0, "fire_rate_multiplier": 1.0, "recoil_multiplier": 1.0, "spread_multiplier": 1.0},
    "falloff": null, "pellets": null, "alt_fire": null, "rpm_ramp": null,
    "pattern": [[0.66, 0.242], "…one [pitch_deg, yaw_deg] row per shot…"]
  }]
}
```

`pattern` is the real, deterministic recoil curve the simulation applies: each row is the
`[pitch_deg, yaw_deg]` kick of one shot, produced by `sim_core::ballistics::build_weapon_pattern`
(same function the drill engine calls). The 66 weapons are original clean-room designs
(`game_ref` is a data tag only: `otl_original` 19, `cs2` 29, `valorant` 18; `archetype` is a unique
clean-room id). `pattern` is cumulative-plotted by `ui/widgets/recoil_preview.gd`.

- `recoil_model`: `legacy` (19 weapons - procedural curve from `[weapons.recoil]`, rows =
  `max_shots`), `fixed_pattern` (17 - hand-authored per-bullet spray, `spray = [[yaw_deg, pitch_deg], ...]`) or `seeded_sway`
  (30 - deterministic seeded climb + sway, `[weapons.sway]`). Every model still answers with
  `[pitch_deg, yaw_deg]` rows, never empty, first row always climbs.
- `ads` is always an object; `falloff`, `pellets`, `alt_fire` and `rpm_ramp` are **`null`** when the
  weapon does not define that section:
  - `falloff` `{start_m, end_m, min_multiplier}` - full damage up to `start_m`, linear down to
    `min_multiplier` at `end_m` (30 weapons).
  - `pellets` `{count, cone_deg, center_bias, headshot_multiplier, damage_multiplier}` -
    multi-pellet trigger pull (7 weapons; `count` 2..=32).
  - `alt_fire` `{kind: "blast", pellets, cone_deg, damage_multiplier, center_bias}` or
    `{kind: "burst", rounds, pellets, cone_deg, damage_multiplier, interval_s}` - secondary trigger
    on button bit 32 (5 weapons).
  - `rpm_ramp` `{start_rpm, end_rpm, ramp_shots}` - sustained-fire rate ramp (2 weapons).

Returns `{"weapons": []}` if the weapon catalogue cannot be loaded.

### `set_weapon(weapon_id: String) -> void`

Sets the weapon override: every drill then runs with `weapon_id` instead of the weapon named in
its drill TOML.

- **While a drill is running** the swap is live and in place (`RunnerCore::set_weapon` ->
  `Drill::swap_weapon`): the recoil pattern, fire mode, damage, magazine/reserve, reload and
  recoil-reset physics of the new weapon take effect immediately, the run's clock, score,
  stats, targets and position are kept, and `shot_index` restarts at 0. A trigger that is
  already held through the swap does not fire a semi/bolt weapon until it is released and
  pulled again (auto weapons keep firing at the new rate). The caller sees the new weapon via
  `get_drill_meta().weapon`.
- **While no drill is configured** the override is used by the next `configure()`.
- An empty string clears the override only; a drill that is already running keeps its weapon
  (each new drill uses its drill TOML weapon again).
- An unknown id logs a warning and changes nothing (the previous override or running weapon is
  kept).

`get_drill_meta().weapon` always reports the weapon actually configured. The Godot client
cycles the 66-weapon catalogue with the mouse wheel during a drill (when the picker is closed)
and mirrors the choice into the Play hub loadout (`[weapon] id` in `user://settings.cfg`).

### `set_realistic_mag_cap(enabled: bool) -> void`

Realistic magazine cap / reload flow. **Off by default (bottomless magazines)**:

- `false` (default): firing never spends ammo and `BTN_RELOAD` never starts a reload; a running
  drill is refilled. The snapshot reports `s[43] mag_cap = 0`. The HUD hides the ammo / reload
  readouts and shows the firing + reset rhythm indicator instead.
- `true`: the weapon's `magazine` / `reserve` / `reload_s` apply as authored (`s[43]` = magazine
  size, `s[22]` ammo and `s[23]` reserve drain, `s[24]` reloading = 1 while reloading) and
  `drill_event` kind 8 (`Reload`) fires.
- The setting applies to the configured drill **immediately** (turning it on mid-drill refills
  the magazine) and is remembered by the runner for later `configure()` calls. The Godot
  client persists it as `[hud] realistic_mag_cap` in `user://settings.cfg` (Settings > HUD &
  Firing).

### `get_snapshot() -> PackedFloat32Array` (length **46**)

| idx | field | idx | field |
| --- | --- | --- | --- |
| 0 | tick | 22 | ammo |
| 1 | elapsed_ms | 23 | ammo_reserve |
| 2 | time_remaining_ms | 24 | reloading |
| 3 | finished | 25 | recoil_pitch_deg |
| 4 | score | 26 | recoil_yaw_deg |
| 5 | shots_fired | 27 | recoil_reset (0..1) |
| 6 | shots_hit | 28 | reset_timing_ms |
| 7 | heads_hit | 29 | reset_ready_ms |
| 8 | targets_killed | 30 | reset_window_ok |
| 9 | targets_alive | 31 | tap_cadence_rpm |
| 10 | combo | 32 | last_shot_hit |
| 11 | best_combo | 33 | last_hit_head |
| 12 | yaw_deg | 34 | last_reaction_ms |
| 13 | pitch_deg | 35 | last_damage |
| 14 | eye_x | 36 | on_target |
| 15 | eye_y | 37 | sub_round |
| 16 | eye_z | 38 | sub_rounds_total |
| 17 | player_speed_mps | 39 | has_cue |
| 18 | speed_gate_ok | 40 | cue_azimuth_deg |
| 19 | bloom_deg | 41 | zone_index |
| 20 | spread_deg | 42 | flashed |
| 21 | aiming | | |

Booleans are encoded as `0.0` / `1.0`.

v0.4.0 additions (indices 43-45):

| idx | field |
| --- | --- |
| 43 | mag_cap - 0 = bottomless magazines (default), otherwise the magazine size (realistic cap on) |
| 44 | pellets_last - pellets in the most recent trigger pull (1 for single-projectile weapons) |
| 45 | pellet_hits_last - pellets of that trigger pull that hit a target |

### `get_targets() -> PackedFloat32Array` (stride **10**)

`[id, x, y, z, radius_m, hp, max_hp, visible, axis_tag, flags]`
`flags`: bit0 = `from_audio_cue`, bit1 = `highlighted`.

### `get_axis_scores() -> PackedFloat32Array` (length 10)

Order = `Axis` enum: `accuracy, reaction, tracking, precision, switching, angle_clearing,
counter_strafe, recoil_reset, tap_cadence, movement`. Each value is `0..100`.

### `get_result_json() -> String`

```json
{"drill_id":"…","title":"…","number":21,"preset":"tac_fps","score":0,"shots_fired":0,"shots_hit":0,
 "heads_hit":0,"kills":0,"best_combo":0,"duration_ms":60000,"elapsed_ms":0,
 "axis_scores":[0,0,0,0,0,0,0,0,0,0],"avg_reaction_ms":0.0,"reset_discipline_pct":0.0,
 "counter_strafe_pct":0.0,"tap_cadence_rpm":0.0,"finished":false}
```

### `get_pellet_marks() -> String` (JSON)

Per-pellet spread markers of the most recent trigger pull (HUD shotgun impact markers):

```json
{"pellets":8,"hits":3,"marks":[[-2.23,-0.14,1],[1.87,2.41,0],[0.12,1.05,1]]}
```

- `marks[i] = [dx_right_deg, dy_up_deg, landed]` relative to the pre-cone aim ray, rounded to
  0.01 deg (`dx` + = right, `dy` + = up). One entry per pellet: `marks.size() == pellets`
  (`= pellets_last`), `landed = 1` when that pellet hit a target (`hits = pellet_hits_last`).
- Before the first shot, or with no drill configured:
  `{"pellets":0,"hits":0,"marks":[]}`. Single-projectile weapons report one marker.
- Markers come from the same deterministic cone sample as the hit checks, so identical inputs
  give identical markers; they are cleared on drill start / restart. Backed by
  `DrillSnapshot.pellet_marks: [(f32, f32, bool); MAX_PELLETS]` (32) in `sim_core`.

### `get_drill_meta() -> String`

```json
{"id":"…","title":"…","number":21,"archetype":"…","map":"…","weapon":"…","preset":"tac_fps",
 "flagship":true,"mod_required":"","sub_modes":["one_tap_50m","two_round_burst","long_lane_duel","tap_cadence"]}
```

`weapon` is the weapon the configured drill will actually use — the drill TOML's weapon, or the
override set with `set_weapon()` when one is active.

### Signals

- `drill_event(kind: int, target_id: int, value: float, flags: int)`
  kinds: `0 DrillStarted, 1 DrillFinished, 2 TargetSpawned, 3 TargetHidden, 4 ShotFired, 5 Hit,
  6 Kill, 7 Miss, 8 Reload, 9 AudioCue, 10 Flash, 11 ZoneChanged, 12 VelocityBlocked,
  13 ResetReady, 14 SubRoundDone`. flags: bit0 = hit, bit1 = headshot, bit2 = on_target.
- `drill_finished(score: int)`

### `advance(delta_s, dx_counts, dy_counts, move_fwd, move_strafe, buttons)`

    "`buttons` bitmask: 1 = fire, 2 = alt_fire (ADS, right mouse button), 4 = jump, 8 = crouch, 16 = reload,
32 = weapon_alt (the weapon's secondary trigger from `[weapons.alt_fire]`, key F). With the default
bottomless magazines (`set_realistic_mag_cap(false)`) 16 = reload is accepted but no reload starts
and firing never spends ammo.
The node splits `delta_s` into fixed 1/240 s ticks internally and distributes the mouse delta and
button state across those ticks (`buttons` edge detection: fire is "held" for the whole call; the
sim treats held fire according to the weapon's fire mode). A frame shorter than one tick (above
240 FPS) runs no tick: its mouse counts are carried into the next tick batch, never dropped, and
`configure` / `reset` clear any carried counts.

## `InputCalNode`

### `list_games() -> String`

```json
{"schema_version": 1, "games": [{
  "id": "valorant", "name": "VALORANT", "family": "tac_fps", "yaw_deg": 0.07,
  "sens_unit": "decimal", "sens_min": 0.01, "sens_max": 5.0,
  "yaw_confidence": "confirmed", "source_note": "…", "hip_hfov_deg": 103.0,
  "export_label": "VALORANT settings", "export_template": "MouseSensitivity={sens}",
  "uses_custom_m_yaw": false,
  "scopes": [{"id": "hip", "label": "Hipfire", "zoom": 1.0}]
}]}
```

### `to_cm360(game_id, sens, dpi, zoom) -> String`

```json
{"game_id":"valorant","sens":0.35,"dpi":800.0,"zoom":1.0,"yaw_deg":0.07,"deg_per_count":0.0245,
 "cm360":46.69,"in360":18.38,"edpi":280.0,"counts360":14693.9}
```

### `export_config(game_id, sens, dpi, zoom, mdm_percent, hip_hfov_deg) -> String`

```json
{"game_id":"cs2","label":"CS2 console","template":"…","text":"sensitivity \"2.14\"; zoom_sensitivity_ratio_mouse \"0.80\"",
 "sens":2.14,"ads_multiplier":0.80,"dpi":800.0,"yaw_deg":0.022}
```

Placeholders: `{sens}` `{ads_mult}` `{dpi}` `{yaw}` `{fov}`. `{ads_mult}` = ADS sensitivity multiplier
relative to hipfire for the given zoom and MDM setting (`mdm_percent = 360` → 360° matching → `1.0`).

### DPI wizard

- `dpi_start(nominal_dpi, pass_distances_cm) -> String`:
  `{"active":true,"done":false,"nominal_dpi":800.0,"pass_index":0,"total_passes":3,"distance_cm":10.0,"measured_dpi":0.0,"deviation_pct":0.0,"compensation_multiplier":1.0,"used_passes":0,"rejected_passes":0,"median_drift_pct":0.0,"needs_retry":false,"message":"Pass 1 of 3 — move the mouse exactly 10.0 cm along the ruler."}`
- `dpi_submit_pass(counts_x, counts_y, lateral_drift_cm) -> String`: same shape; `done:true` on the
  last pass with `measured_dpi`, `deviation_pct`, `compensation_multiplier`, `median_drift_pct`,
  `needs_retry` (true when drift > 3 % or passes were rejected as outliers), `message`.
- `dpi_cancel() -> void`, `dpi_state() -> String` (same shape; idle = `active:false, done:false`).
- `counts_x` is signed forward travel along the ruler (use `abs`), `lateral_drift_cm` is the
  perpendicular deviation measured from the straight line (absolute, cm).

### Raw accumulator

- `raw_push(dx, dy, timestamp_us)` — feed one raw mouse sample (counts, µs timestamp).
- `raw_drain(now_us) -> PackedFloat32Array` `[dx, dy, samples, span_us, hz_estimate]` — drains all
  samples accumulated since the last drain. `hz_estimate` is 0 with fewer than 2 samples.

## `TelemetryNode`

- `log_session(json) -> int` (row id, `-1` on error). Accepts the session object plus optional
  `"shots": [ … ]`. Session fields: `drill_id, drill_number, title, preset, started_at_unix_ms,
  duration_ms, score, accuracy, ttk_ms, avg_reaction_ms, overshoot_bias_deg,
  counter_strafe_deadzone_pct, recoil_reset_discipline_pct, angle_clearing_score,
  tap_cadence_rpm, axis_scores[10]`, plus `sens_cm360` (required number ≥ 0: the cm/360 the run
  was played at; the bridge fills it from the live aim model / A/B round override). Shot fields:
  `index, target_id, hit, headshot, reaction_ms, error_deg, reset_ms, distance_m, moving,
  on_target`, optional `overshoot_deg` and `flick_deg` (both default 0.0). The SQLite store
  migrates older databases in place (schema v2 adds `shots.overshoot_deg`, `shots.flick_deg`,
  `sessions.sens_cm360`; existing rows read as 0).
- `query_recent(limit) -> String`: `{"sessions":[ {session fields + "id"} ]}` newest first.
- `query_baselines(days) -> String`:
  `{"days":7,"session_count":n,"axes":[{"axis":"accuracy","label":"Accuracy","avg":0.0,"samples":0}, …10]}`.
- `recommend() -> String`:
  `{"baselines_days":7,"session_count":n,"axes":[{"axis","label","score","samples"}…weakest first],
  "recommendations":[{"drill_id","title","axis","axis_label","reason","weight"} ×3]}`.
  With no data, three onboarding drills are returned (`01_static_grid_acquisition`,
  `17_velocity_gate_counter_strafe`, `21_long_range_tap_reset`) with weight 1.0.
- `query_session_shots(session_id) -> String`: `{"shots":[{…shot fields…}]}`.
- `sens_report(request_json: String) -> String`: ML sensitivity optimizer report (see below).

### `sens_report(request_json) -> String`

Reads the trainer's own recent sessions (and their shots) from the open `telemetry.db`, fills
them into the request as `sessions[]`, and runs `sens_ml::optimize_json`. It never talks to a
game client, a game log, or any other process. Invalid JSON (or a non-object) returns
`{"status":"error","error":"…"}` and never panics; with the DB closed it still answers with zero
sessions (`status: "collecting"`).

Request (all fields optional with serde defaults; the Godot side always sends them):

```json
{ "current_sens": 1.0, "dpi": 800.0, "game_id": "cs2", "yaw_deg": 0.022,
  "cm360_override": 0.0, "window_sessions": 12, "history_limit": 40, "ads_mult": 1.0,
  "targets": [{"id": "cs2", "label": "Counter-Strike 2", "yaw_deg": 0.022, "sens_min": 0.1, "sens_max": 10.0, "command_template": "sensitivity \"{sens}\""}],
  "ab": {"candidate_cm360": 52.97, "candidate_sens": 0.981, "wins_candidate": 1, "wins_current": 0, "ties": 0, "round": 1} }
```

- `cm360_override > 0` pins the current cm/360 (used when testing a candidate); `window_sessions`
  `0` → 12 (clamped 1..30); `history_limit` `0` → 40; `targets` empty → a single `game_id` target;
  `ab` is optional and only counts once it has ≥ 3 comparisons.

Response (`OptimizeReport`, `model: "ridge-ewma-v1"`):

| Field | Meaning |
| --- | --- |
| `status` | `collecting` (< 3 sessions or < 12 shots), `ready`, or `invalid` |
| `drills_needed` | sessions still missing before the model can answer (0 when ready) |
| `sessions_used / sessions_available / shots_used` | window size fed to the model |
| `confidence` | 0..100 (data 0.42, shots 0.24, signal agreement 0.20, signal strength 0.14) |
| `current / recommended` | `SensPoint` `{cm360, sens, game_id, label}` for the active aim-profile game |
| `delta_pct / sens_delta_pct / raw_delta_pct / cap_pct / capped` | cm/360 change in % (+ = lower sens), game-sens change in %, unclamped value, ±12 % cap, whether it was hit |
| `predicted_gain` | predicted % aim-score gain at the recommended sens |
| `headline / reasoning / reasons[]` | one-line recommendation, paragraph, and bullet list |
| `pressure` | feature / regression / A/B signal breakdown |
| `features` | micro/mid/wide overshoot buckets, time-to-target and hit-rate stats |
| `outputs[]` | per target game: `{id, label, sens, sens_current, sens_exact, cm360, command, at_limit, changed}` (`command` = the game's copy-paste export text) |
| `history[]` | last `history_limit` sessions: `{session_id, started_at_unix_ms, drill_number, score, accuracy_pct, composite, overshoot_bias_deg, cm360, sens, recorded_sens}` |
| `curve[]` | 25 points ±18 % around the current cm/360: `{cm360, sens, delta_pct, score}` |
| `histogram` | 12 bins over −3°..+3° overshoot: `{lo_deg, hi_deg, bin_deg, bins[], under, centred, over, mean_deg, samples}` |
| `ab / ab_state` | A/B verdict `{p_candidate_better, comparisons, active, pressure, weight}` and the echoed state when `ab` was sent |
| `model / version` | `"ridge-ewma-v1"` / crate version |
