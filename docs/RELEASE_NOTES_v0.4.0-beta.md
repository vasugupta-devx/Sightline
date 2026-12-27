# Open Tactical Lab v0.4.0-beta - Release Notes (draft)

**Release date:** 2026-12-26 · **License:** MIT (code) / CC0-1.0 (procedural assets) ·
**Tag:** `v0.4.0-beta` ("Open Tactical Lab v0.4.0 — No-Reload Flow, Full Weapon Recoil
Library & Shotgun Suite")

Open Tactical Lab is a clean-room, fair-play FPS aim and game-sense trainer. This release
removes reload downtime from training by default, expands the weapon catalogue from 19 to
**66** models with two new deterministic recoil generators, adds a full **multi-pellet shotgun
suite** with four new shotgun drills (32 drills in total), and adds two quality-of-life
overlays: a **searchable weapon picker** (Play hub and in-drill) and an optional **recoil ghost
trace**.

## UI refresh (same build, added after the sections below were drafted)

- **Toggle chips instead of dropdowns.** The rail's active preset, Settings' theme / aim game /
  aspect / graphics preset / background, the Play hub's preset filter and the Calibrator's
  ruler preset, aspect and aim mode are now pill toggle chips (`OTLToggleGroup`) instead of
  dropdowns. Only the Calibrator's from/to game and scope pickers stay dropdowns.
- **Glassmorphism.** Translucent cards and fields with a hairline light edge and a wide soft
  shadow sit on an ambient backdrop of soft accent glows. The in-drill HUD keeps its fixed
  dark palette in every theme.
- **Six themes.** Settings > **Appearance** switches between Midnight Amber (default), Aurora
  Violet, Deep Ocean, Ember Dusk, Forest Glass and the light Daylight Frost, applies live, and
  is saved as `[ui] theme`. Existing `settings.cfg` files without the key start on Midnight
  Amber.
- **Review fixes.** The accent-glow backdrop first drew as an opaque white placeholder in
  dark themes (a `GradientTexture2D` generated inside `_draw()`); it is now drawn with vector
  circles. The hub weapon list now follows the theme, so it is light in Daylight Frost.

## Highlights

- **Bottomless magazines by default - no reload flow.** Every drill now runs with
  `realistic_mag_cap = false`: firing never spends ammo and reloads never start. The HUD
  hides the ammo / reload readouts and shows a **firing + reset rhythm indicator** instead
  (`BOTTOMLESS · N RPM` on the ammo line; `RESET READY` / `RECOIL RESET n%` on the
  reload line). The old behaviour is one checkbox away: **Settings > HUD & Firing > Realistic
  magazine caps & reloads** (`[hud] realistic_mag_cap` in `settings.cfg`, default
  `false`). It applies live through the new bridge method
  `DrillRunnerNode.set_realistic_mag_cap(enabled)` - turning it on mid-drill refills the
  magazine and brings back `ammo / reserve`, the reload bar and `drill_event Reload` (kind 8).
- **Full recoil & ballistics library - 66 weapons (was 19).**
  - Recoil models: `legacy` (19 original v0.1-v0.3 weapons, `game_ref = "otl_original"`),
    `fixed_pattern` (Mode A - hand-authored per-bullet spray table
    `spray = [[yaw_deg, pitch_deg], ...]`, 17 weapons) and `seeded_sway` (Mode B -
    deterministic seeded climb + sway window via `[weapons.sway]`, 30 weapons).
  - `game_ref` tallies: `otl_original` 19, `cs2` 29, `valorant` 18. Every weapon also
    carries a clean-room `archetype` id; names are descriptive only and no commercial
    weapon or game title appears in a name, id, title, tag or summary.
  - New per-weapon sections: `[weapons.ads]` (zoom, fire-rate, recoil and spread multipliers
    while aiming - 47 weapons), `[weapons.falloff]` (damage start/end distance + floor - 30
    weapons), `[weapons.rpm_ramp]` (sustained-fire RPM ramp `start_rpm` -> `end_rpm` over
    `ramp_shots` - 2 LMGs), plus `recoil_scale` and `crouching_spread_multiplier`.
  - `list_weapons()` JSON now also emits `game_ref, archetype, recoil_model, ads, falloff,
    pellets, alt_fire, rpm_ramp`; `pattern` stays a deterministic `[pitch_deg, yaw_deg]`
    row per shot for every model. `WEAPON_SCHEMA_VERSION = 2`.
- **Multi-pellet shotgun suite - 7 pellet weapons** (6 shotguns + the shorty pistol).
  `[weapons.pellets]` sets pellet `count`, extra `cone_deg`, `center_bias` (0 = uniform
  over the cone, 2 = strongly central), per-pellet `headshot_multiplier` and
  `damage_multiplier`; distance falloff applies per pellet. The HUD shows a per-pellet
  readout after each shot - **"8/12 pellets — 148 dmg"** - for 700 ms. The snapshot carries
  `pellets_last` and `pellet_hits_last`.
- **Shotgun pellet impact markers.** Every pellet of the last shell leaves a diegetic marker
  around the crosshair at its spread offset (solid accent dot = landed, hollow ring = miss),
  fading with the pellet readout (700 ms). New bridge method
  `DrillRunnerNode.get_pellet_marks() -> String` returns
  `{"pellets":8,"hits":H,"marks":[[dx_right_deg, dy_up_deg, landed], ...]}` (0.01 deg steps,
  one entry per pellet).
- **Alt-fire (key F) - 5 weapons.** `[weapons.alt_fire]` adds a second trigger: `kind =
  "blast"` (one tighter, harder-hitting blast, 3 weapons) or `kind = "burst"` (a rapid
  multi-round pellet burst, 2 weapons). Input bit `BTN_WEAPON_ALT = 32`; right mouse button
  stays aim-down-sights.
- **Four new shotgun drills (#29-#32) - 32 drills in total.** See the table below.
- **Searchable weapon picker.** The Play hub's weapon dropdown is now a **search box + list**
  (filter by name, class, archetype or fire mode; a leading "Drill default" row keeps each
  drill's own weapon). The same picker opens **in-drill with B**: type to filter, Up/Down to
  move, Enter to equip, Esc to close without changing anything; the mouse wheel moves the
  highlight while it is open. The choice is saved to `[weapon] id` as before.
- **Recoil ghost trace (key G).** Optional overlay beside the crosshair: the weapon's recoil
  trace with the fired dots highlighted and a live ring at the current recoil offset; for
  `fixed_pattern` weapons the exact **opposite pull path** (mirrored through the crosshair,
  with a "PULL" end dot) and for `seeded_sway` weapons the shaded horizontal **sway window**
  (min..max cumulative yaw), scaled adaptively to fit the panel. Toggle with **G** in a drill
  or with **Settings > HUD & Firing > Recoil ghost trace**; persisted as `[hud] recoil_ghost`
  (default `false`).
- **Vibrant graphics preset (new, fifth option).** Native resolution, 4x MSAA + FXAA + SSIL
  with a rich colour grade layered over whichever backdrop is active
  (`OTLWorldEnv.set_color_grade("vibrant")`): saturation 1.42 (base 1.12), contrast 1.22
  (base 1.10), brightness 1.04, glow intensity 0.58 (base 0.42), bloom 0.07, HDR threshold
  1.18 (base 1.35). Performance / Balanced / Quality / Ultra keep the tuned baseline grade
  and are untouched; switching away from Vibrant restores it.
- **Version 0.4.0-beta** in the window title, Settings footer, `Cargo.toml` workspace (0.4.0),
  `godot/project.godot` and `list_drills()` JSON.

### Drills #29-#32

| # | Title | Archetype | Map | Weapon | Difficulty | Axis |
| --- | --- | --- | --- | --- | --- | --- |
| 29 | Close-Quarters Pellet Snap | `close_quarters_pellet_snap` | `cqb_duel_box` | `cs_shotgun_pump` | competitive | accuracy |
| 30 | Tight-Angle Ambush & Punish | `tight_angle_ambush_punish` | `tac_site_a` | `cs_shotgun_compact` | pro | reaction |
| 31 | Multi-Entry Choke Hold | `multi_entry_choke_hold` | `tac_site_a` | `vl_shotgun_auto` | competitive | switching |
| 32 | Vertical / Drop-Shot Shotgun Duel | `vertical_drop_shotgun_duel` | `vertical_arena` | `vl_shotgun_pump` | pro | movement |

All four use `games = ["valorant", "cs2"]`, `duration_s = 60.0` and the standard four
presets (`tac_fps`, `hero_arena`, `battle_royale`, `extraction`).

### Note on the v0.4.0 brief

The first half of this sprint ran against a v0.4.0 brief that had been received **truncated
in the middle of section 4** (the recoil ghost overlay). The full brief later arrived and a
brief-completion pass implemented the rest (all measured numbers below are from the final
build):

- **Shotgun impact markers** - per-pellet dots around the crosshair (see Highlights), backed
  by `DrillSnapshot.pellet_marks` in `sim_core` and `get_pellet_marks()` in the bridge.
- **Recoil ghost overlay** - the shaped version described above: mirrored opposite pull path
  for `fixed_pattern`, shaded horizontal sway window for `seeded_sway`, adaptive degrees to
  pixels scale, subtitles `MODEL - OPPOSITE PULL` / `MODEL - SWAY WINDOW`.
- **Sensitivity model excludes shotgun drills (#29-#32).** Pellet-cone spread is not aim
  error, so `sens_ml` drops sessions with `drill_number` 29-32 from `sessions_with_shots`,
  the model window, the regression fit and the history curve; `features` reports
  `shotgun_sessions_excluded` / `shotgun_shots_excluded` and `report.reasons` gains
  "Excluded N shotgun-drill session(s) (M shots): ...". Limitation: the telemetry DB has no
  weapon column, so a shotgun equipped as a manual override inside a non-shotgun drill cannot
  be identified and is still counted.
- **Pause menu** - the app has no pause state (Esc ends the drill and returns to the hub); the
  in-drill panel the brief refers to is the **B** weapon-picker overlay.
- **Vibrant graphics preset** - the fifth preset described in Highlights, added without
  changing the owner's tuned visuals, Balanced/Ultra or any backdrop.

## Safety (non-negotiable)

Standalone application only. **No live game hooking, memory reading, DLL injection or process
overlay for Valorant, CS2 or any other game.** The trainer reads only its own
`telemetry.db` and input devices.

## Measured on RTX 4050 Laptop (1920×1055, D3D12 Forward+, Godot 4.8-stable) `[MEASURED]`

| Metric | v0.3.0-beta | v0.4.0-beta |
| --- | --- | --- |
| Rust tests (workspace, release) | 129 | **146** - gdext_bridge 35, input_cal 35, sens_ml 19, sim_core 22 + 25, telemetry 4 + 6 |
| Content validator / bridge guard / gdparse | 38 / 37 / 48 | **42 / 39 / 48** |
| Weapons / drills | 19 / 28 | **66 / 32** |
| Windowed smoke (dev harness) | 107 / 108 | **122 / 125** - the 3 failures are all FPS gates (see note) |
| Exported-binary QA (release template) | 108 / 108, avg 257.7, 1 % low 230.8 | **121 / 125** - the 4 failures are the 3 FPS gates under foreign GPU load plus `boot_under_3s` (4373 ms) on the cold launch |
| Exported Windows folder | 123.08 MiB | **123.32 MiB** (129,313,521 B, 40 files; `.pck` 9,152,704 B) - size gate PASS |
| `gdext_bridge.dll` | 15,283,200 B | 15,447,552 B (SHA-256 `50246FBEC96CFB1C…`) |
| `content/` in the export | 33 files, 28 drills | 37 files, 32 drills (161,702 B) |

`[MEASURED]` **Smoke detail (dev, 122 passed / 3 failed, zero script errors):** all 17
`v040_*` checks pass (46-float snapshot, bottomless HUD default and no ammo spend, `B`
picker open/filter/backspace/Down/Enter/Esc, `G` ghost toggle persisted + Settings checkbox
synced, realistic-cap toggle on/off with `15 / 60` and back to `BOTTOMLESS · 400 RPM`, drill
#29 `pellets_last = 8` and HUD readout `0/8 pellets — 0 dmg`, pellet markers 8 marks /
`hits == pellet_hits_last` / 8 HUD marks, Vibrant preset listed + grade applied
(sat 1.42, contrast 1.22, glow 0.58, SSIL) and baseline restored (sat 1.12, glow 0.42), no
telemetry rows written); 32/32 drill sweep; `settings_reset_*` pass with the new `[hud]`
keys reset to `false` and the `hud` signal firing once. The exported QA run passed the same
17 `v040_*` checks and the 32/32 sweep (121 / 125).

**FPS gates were not measurable under clean conditions this sprint `[GAP]`:** another
program on this machine (a non-Godot `python.exe`, ~5 GB VRAM, GPU 40-71 % before and after
every run) was using the GPU throughout the dev smoke and both exported QA runs. Recorded
numbers: dev smoke avg 126.6 / 1 %-low 68.0; exported cold avg 120.1 / p50 137.8 / 1 %-low
55.8 / worst 42.3; exported warm avg 124.4 / 1 %-low 48.4; final brief-completion build: dev avg
145.1 / 1 %-low 135.5, exported QA avg 69.0 / 1 %-low 27.6 (cold boot 4373 ms). The harness's half-window
diagnostic (960×527) reached 206.0, 298.9 and 424.4 FPS in those same runs, i.e. the renderer
is not the bottleneck at full size - the shared GPU is. No foreign process was killed or
touched. The v0.3.0 exported QA on an idle GPU measured 257.7 avg / 230.8 1 %-low on the same
preset; a clean-GPU re-measure of v0.4.0 is still owed. Boot to hub is unaffected once the
pck cache is warm: 1479 ms (warm) vs 6186 ms cold first launch.

## Known gaps `[GAP]`

- FPS gates (`fps_avg_ge_240`, `fps_1pct_low_ge_144`, `fps_window_sustained`) failed in
  every v0.4.0 run because of the foreign GPU workload; the clean-GPU figure for v0.4.0 is
  unknown. `boot_under_3s` fails only on the cold first launch of a fresh export.
- The app has no pause state, so the brief's "pause menu" media is the in-drill **B** weapon
  picker overlay.
- `sens_ml` excludes shotgun drills by `drill_number` 29-#32 only; a shotgun equipped as a
  manual override inside another drill cannot be detected (no weapon column in telemetry.db).
- Linux export and runtime unverified (no `.so` / Linux host here); CI workflow still not
  run on GitHub Actions.
- NVIDIA DLAA / Ray Reconstruction / Reflex unavailable in Godot 4.8 (Godot-native
  equivalents ship).
- `godot/assets/textures/target_shell_albedo.jpg` (unused) still awaiting owner OK to delete.
- Pre-existing `content/games.toml` scope labels ("AWP / SSG") and the `awp` negative test in
  `crates/input_cal` were left as they were.
- No automated third-party licence report in CI; no git commit/tag (not a git repo).

## Verification summary

- `cargo test --workspace --release`: **146 passed / 0 failed** (gdext_bridge 35,
  input_cal 35, sens_ml 19, sim_core 22 + 25, telemetry 4 + 6).
- `validate_content.py`: **42/42**. `check_bridge_usage.py`: **39 checks / 121 call sites /
  38 methods / 46 manifest methods / 91 res:// refs**, 0 problems. gdparse: **48 files / 0
  failures**; Godot `--check-only` clean on the changed scripts (`hud.gd`, `world_env.gd`,
  `main.gd`, `settings_view.gd`, `runtime_smoke.gd`).
- Windowed smoke (dev, `smoke_v040b.log`): **122 / 125**, the 3 failures being the FPS gates
  under foreign GPU load (see above: avg 145.1, 1 % low 135.5); 32/32 drill sweep; all 17
  `v040_*` checks PASS; `[hud]` settings reset checks PASS.
- Exported-binary QA (QA export with `runtime_smoke.tscn` as main scene, then both project
  files restored byte-identical, hashes `84452E56C70D342B…` / `D34FD288DE51AE0A…`):
  **121 / 125** - all 32 drills, all 17 `v040_*` checks, calibrator, optimizer, A/B and
  telemetry checks PASS; only the 3 FPS gates (avg 69.0, 1 % low 27.6) and cold
  `boot_under_3s` (4373 ms) fail.
- Size gate: repo **27.47 MB** base / **27.56 MB** full; export **123.32 MiB** (129,313,521 B,
  40 files) - PASS vs 350 / 500 MB.
- Bridge rebuilt: `gdext_bridge.dll` 15,447,552 B, SHA-256
  `50246FBEC96CFB1CF367C4358B7D53F62486FCF56DFC5D4EFF05B40E53C6C29B`, in both `godot/bin/`
  and `dist/windows/`.
- The owner's `settings.cfg` is a live file the owner edits through the app (this pass ended
  with 406 B, SHA-256 `466415B3B507B80C…`, preset ultra, low-latency on, weapon ar_standard,
  hub filter "valorant") and is preserved/restored by the smoke harness byte-for-byte; real
  `telemetry.db` (81,920 B, SHA-256 `E2020E1F22F5F4A9…`) unchanged. The new `[hud]` keys
  default to `false` when absent.

**Full evidence, tables and the verdict:** `docs/STATUS.md` §15.
