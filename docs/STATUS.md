# Open Tactical Lab - status and verification report (v0.2.0-beta)

Date: 2026-12-25. **v0.2.0-beta:** sections 1-12 are the v0.1.1 / post-v0.1.1 record;
**section 13 is the current v0.2.0-beta verification report** (benchmark, UX polish, real
export, release prep, gaps, verdict). Labels: `[FACT]` observed directly, `[MEASURED]` produced on this machine,
`[INF]` inference (source stated), `[GAP]` missing / unverified, `[CLAIM]` reported by someone
else (nothing in this file is `[CLAIM]`).

Machine: Windows laptop (hybrid: Intel UHD + NVIDIA GeForce RTX 4050 Laptop GPU), Direct3D 12
`12_0` Forward+ (Vulkan 1.4.357 also verified).
Toolchain: Godot `4.8.stable.official.6b1d9928d` (`C:\Tools\Godot\godot.cmd`), godot-rust
(gdext) 0.5.6 (API v4.6), Rust `stable-x86_64-pc-windows-gnu`, Python 3.12.10, gdtoolkit 4.8.0.
The v0.1.0-alpha report (2026-12-24) is kept in `docs/_archive/STATUS-2026-12-24-v0.1.0-alpha.md`;
the 2026-12-22 report in `docs/_archive/STATUS-2026-12-22.md`.

> **Update, 2026-12-25 (after the v0.1.1 tag).** Four generated surface albedo textures were
> added under `godot/assets/textures/` and wired into `surface_pbr.gdshader` (section 8).
> A fifth tile (target shell), crosshair share codes, a UI typography pass and a graphics
> pass followed (section 9). Statements in sections 0–7 about "no texture files", ACES,
> half-res SSAO, 2048 shadows, MSAA 2x and 8x anisotropy describe the v0.1.1 tag as measured
> and are superseded by sections 8–9.

## 0. Verdict

**GO to tag `v0.1.1` as a source release.** All sprint gates pass: gdparse 37/37 files, content
validation 31/31, bridge guard 34/34, size gate PASS, Rust workspace **103 passed / 0 failed /
0 warnings**, and **5 of 5 consecutive windowed smoke runs passed 76/76 checks with 0 process
errors**.

Sprint targets in one table (details in sections 1–5):

| Sprint target | Result | Verdict |
| --- | --- | --- |
| Draw calls < 60 | **49** peak in-game (was 312–313); arena preview frames 20–31 | PASS |
| Average FPS well above 240 | **325.8–348.6** across 5 consecutive runs (was 244.7–287.1) | PASS |
| Stable 1 % low ≥ 200 FPS | **185.4–289.9**; ≥ 200 in 3 of 5 runs, ≥ 144 in 5 of 5 | **partly met** — not stable ≥ 200 |
| Private working set safely < 550–600 MB | **505.0–511.4 MB** peak across 5 runs (was 697.3 MB) | PASS |
| Repo < 30 MB | **15.56 MB** | PASS |
| Smoother visuals, zero heavy textures | procedural PBR, emissive strips, 3-point rig, target rim/outline, pooled VFX (section 2) | PASS (visual reviewed on preview stills only, no human walkthrough) |
| No input loss on high-FPS frames | real bug found and fixed in `RunnerCore::advance()` (section 2.4) | PASS (synthetic input) |

Not delivered: an exported binary (`[GAP]`, export templates not installed), the cold-cache
first-run D3D12 figure (one observation, section 4.4), CI on GitHub, physical-mouse testing.

## 1. Before vs After

Baseline = `v0.1.0-alpha` (2026-12-24, Vulkan 1.4.357 Forward+, `docs/_archive/STATUS-2026-12-24-v0.1.0-alpha.md`
and `docs/run-smoke-windowed.log`). After = `v0.1.1` (2026-12-25, D3D12 Forward+, MSAA 2x,
directional shadow atlas 2048, `docs/run-smoke-windowed-v0.1.1*.log`). Same harness, same drill #21
window, same machine.

| Metric | Before (v0.1.0-alpha) | After (v0.1.1) | Change |
| --- | --- | --- | --- |
| Smoke checks (windowed) | 75 | **76** | +`telemetry_isolated` |
| Rust tests | 102 | **103** | +carry regression test |
| Peak draw calls in-game | 312–313 | **49** (49 in 5/5 runs) | −84 % |
| Peak primitives in-game | 13,520–13,544 | **12,428** | −8 % |
| Arena preview frame (static still) | not recorded per arena | 20–31 draw calls, 6,528–14,448 prims | — |
| Average FPS (4 s uncapped) | 244.7–287.1 (canonical 280.9) | **325.8–348.6** (median 344.1) | +22–42 % |
| 1 % low FPS | 109.1–197.9 (≥ 144 in 4/8) | **185.4–289.9** (≥ 144 in 5/5, ≥ 200 in 3/5) | min +76 FPS |
| Peak private working set (OS counter, whole harness) | 697.3 MB | **505.0–511.4 MB** | −186 MB (−27 %) |
| Peak total working set (OS counter) | 867.8 MB | **637.0–643.4 MB** | −225 MB |
| In-engine static memory at `d21_in_drill` | 120.2 MB (peak 120.4 MB) | **117.4 MB** | −2.8 MB |
| In-engine video memory at `d21_in_drill` | not recorded in v0.1.0 logs (`[GAP]`) | **419.2 MB** (texture 196.5, buffer 32.4) | see 4.3 |
| Boot to hub, app-level (warm) | 675 ms canonical; 772–1363 ms | **567–736 ms** | — |
| Boot to hub, total incl. engine start | 1892–2558 ms | **1347–1771 ms** | — |
| Repo size (excl. `target/`, `dist/`, `.godot/`) | 14.91 MB | **15.56 MB** | +0.65 MB (probes, logs) |
| Size gate BASE / FULL | 14.81 / 14.91 MB | **14.87 / 14.97 MB** | PASS |
| Godot version / CI pin | 4.8 installed, CI pinned 4.3 | **4.8 everywhere** | — |
| Real `telemetry.db` after smoke runs | harness wrote rows into it | **untouched** (57,344 bytes, mtime 2026-12-24T18:58:21 before and after; 0 `smoke_telemetry*` leftovers) | fixed |

## 2. What changed in v0.1.1

### 2.1 Visuals `[FACT]` (by source reading) / `[MEASURED]` (preview stills)

- **Batched arenas**: `OTLMapMaterials.Batch` (`godot/maps/map_materials.gd`) merges geometry
  into one ArrayMesh per (material, cast_shadow) bucket and one `Colliders` StaticBody3D;
  `occluder_box()` adds occluders. Four arenas re-baked into
  procedural PBR surfaces (panels, concrete, metal, lane distance bands, subtle emissive strips)
  from `shaders/surface_pbr.gdshader`; no texture files added at the tag (superseded — see section 8).
- **Lighting / environment**: `OTLLightingRig.ARENA_PROFILES` tunes key/fill/rim and fog per arena
  (long_lane 90 m, tac_site 50 m, cqb 40 m, vertical 60 m); 3-point esports rig; 2-split
  directional shadows on the key light (`SHADOW_PARALLEL_2_SPLITS`, split_1 0.28 in
  `godot/renderer/lighting_rig.gd`). At the v0.1.1 tag this was ACES tonemap, low bloom,
  half-res SSAO and a 2048 shadow atlas; superseded after the tag by the graphics pass in
  section 8.6 (AgX tonemap, per-level glow, full-res SSAO quality 2, 4096 atlas + soft shadow
  quality 3, MSAA 4x, debanding, 16x anisotropic).
- **Targets**: one shared `shaders/target_rim.gdshader` material; `OTLTargetVisual` drives the
  look per part through instance uniforms — balls carry the axis colour, base disc neutral dark,
  pale head, Fresnel rim, headshot-zone separation. Outline presets **cyan / magenta / yellow /
  red / off** (default cyan; `OUTLINE_BODY_WIDTH 0.30`, `OUTLINE_HEAD 0.37`, strengths 2.9/3.7),
  selectable in Settings → "Target outline" and persisted as `[targets] outline` in
  `user://settings.cfg`.
- **Pooled VFX** (`renderer/vfx_pool.gd`, `shaders/vfx_additive.gdshader`): 12 tracers (0.09 s),
  48 sparks in a single MultiMesh, 6 billboard rings (hit 0.22 s, headshot 0.30 s); `spawn_shot()`
  is allocation-free after pre-warm, no hitstop; `reset()` on drill change. Shader pre-warm
  (`renderer/shader_prewarm.gd`) now probes the additive shader, MultiMesh and quad ring too.
- **Drill #21 recoil-reset feedback**: HUD ring (r = 34 px) with READY / RESET / SETTLE labels
  (`RECOIL_PROMPT_MS 900`, `RECOIL_DONE_THRESHOLD 0.97`), HUD StyleBoxes cached in `_ready`.
- **UI polish**: cached StyleBoxes, outline preset row in Settings.

Preview stills (after, 1920×1080, `%TEMP%\opencode\preview\after\*.png` at the time of
measurement): tac_site_a 20 draw calls / 9,828 prims; long_lane_arena 27 / 14,448; cqb_duel_box
25 / 8,532; vertical_arena 31 / 8,388; default map 20 / 6,528; static 77.8 MB, video 232 MB,
texture 194.1 MB, buffer 25.7 MB. The D3D12+MSAA 2x previews visually match the earlier v6
Vulkan previews (tac_site_a, long_lane_arena checked side by side).

### 2.2 Performance and memory

- `godot/project.godot [rendering]`: `renderer/rendering_method="forward_plus"` (also `.mobile`),
  `rendering_device/driver.windows="d3d12"`, default clear colour, ETC2/ASTC off. At the v0.1.1
  tag: `anti_aliasing/quality/msaa_3d=1` (MSAA 2x), `directional_shadow/size=2048`,
  `anisotropic_filtering_level=3` (8x); superseded by section 8.6 (msaa_3d=2, use_debanding,
  shadow 4096 + soft quality 3, full-res SSAO quality 2, anisotropic 4 = 16x).
- Arenas are freed and `grid_cover` is unloaded on drill exit (already the case; re-checked by
  the `d12_*` smoke checks).
- No runtime `instantiate() / load() / queue_free()` in the drill tick path (VFX pool, target
  pool, HUD styleboxes all pre-built).

### 2.3 Cleanup

- `.github/workflows/ci.yml` pins `4.8-stable` (`Godot_v4.8-stable_linux.x86_64.zip`) instead of
  4.3; `project.godot` is `config/version="0.1.1"`, `config/features=PackedStringArray("4.8", "Forward Plus")`.
- Smoke telemetry isolation: `runtime_smoke.gd` sets `OTL_DB_PATH=user://smoke_telemetry.db`
  before booting `main.tscn`, asserts it (`telemetry_isolated`), closes telemetry in `_finish()`,
  clears the variable and deletes `smoke_telemetry.db*`. The real `telemetry.db` is no longer
  written by smoke runs.
- `runtime_smoke.gd` `_mark()` prints `video_mem_mb`, `texture_mb`, `buffer_mb` alongside
  `static_memory_mb`.

### 2.4 Real input bug found and fixed `[FACT]` + `[MEASURED]`

The harness check `aim_profile_drives_camera` failed intermittently on D3D12 (zero yaw after a
synthetic motion event). Investigation with a new probe (`godot/tests/aim_probe.tscn`, 12 ×
"start drill → inject 100 mouse counts") showed the event reached `main._input`
(`_pending_dx = 100`), Main consumed it, and `runner.advance()` still left yaw unchanged in
**4/12 and 2/12** trials (`docs/aim-probe-after.log` shows 0/12 after the fix).

Root cause: `RunnerCore::advance()` (`crates/gdext_bridge/src/runner_core.rs`) split mouse counts
across `ticks = floor(accumulator / TICK_S)` ticks with `TICK_S = 1/240 s`. A frame shorter than
one tick (**above 240 FPS**, e.g. ~2.9 ms at 345 FPS) ran `ticks = 0` and **dropped that frame's
mouse counts**. At the new 326–349 FPS this lost a large share of aim input — a real gameplay
bug, not a harness flake.

Fix: new `pending_counts: [f32; 2]` on `RunnerCore`. `advance()` adds the frame's counts to the
pending pair; when `ticks > 0` the total is spread over those ticks and pending is cleared; when
`ticks == 0` the counts are stored and applied on the next tick batch (≤ 4.17 ms later);
`configure()` and `reset()` clear pending. Regression test
`sub_tick_frames_carry_mouse_counts_instead_of_dropping_them` (1 ms frames at 1000 FPS, a 360 FPS
stream producing 47.52°, reset clearing, and pitch-axis carry). `docs/bridge_layout.md` `advance`
section updated. `godot/bin/gdext_bridge.dll` rebuilt 2026-12-25T12:45:23 (15,083,008 bytes, the
same byte size as before).

## 3. Verification results (commands and outputs)

| Check | Command | Result |
| --- | --- | --- |
| Full workspace tests (release) | `cargo +stable-x86_64-pc-windows-gnu test --workspace --release` | **exit 0 — 103 passed, 0 failed, 0 warnings**: gdext_bridge 28, input_cal 35, sim_core 16 + 16, telemetry 2 + 6 (`docs/cargo-test-v0.1.1.log`) `[MEASURED]` |
| Bridge release build | `cargo +stable-x86_64-pc-windows-gnu build --release -p gdext_bridge` | exit 0, 0 warnings, 7.16 s; DLL copied to `godot/bin/gdext_bridge.dll` `[MEASURED]` |
| Content validation | `py -3 tools/validate_content.py content` | 31 passed, 0 failed; 21 drills; RESULT PASS `[MEASURED]` |
| Bridge boundary guard | `py -3 tests/check_bridge_usage.py` | RESULT PASS — 34 checks, 0 problems; 67 literal `res://` references resolve `[MEASURED]` |
| GDScript syntax | `py -3 -m gdtoolkit.parser godot/**/*.gd` (gdtoolkit 4.8.0) | 37 files, 37 ok, 0 fail `[MEASURED]` |
| Size gate | `py -3 tools/size_gate.py` | BASE 14.87 MB / FULL 14.97 MB, RESULT PASS (limits 350 / 500 MB) `[MEASURED]` |
| **Runtime smoke, windowed ×5 consecutive** | `godot --path godot res://tests/runtime_smoke.tscn` | **5/5 runs 76 passed, 0 failed, 0 process errors** (`docs/run-smoke-windowed-v0.1.1.log`, `-run2..5.log`, summary `docs/smoke-5runs-v0.1.1.log`) `[MEASURED]` |
| Real telemetry DB after the 5 runs | file state before/after | 57,344 bytes, mtime 2026-12-24T18:58:21 unchanged; 0 `smoke_telemetry*` leftovers `[MEASURED]` |
| Aim probe (input carry) | `godot --path godot res://tests/aim_probe.tscn` | drops **0/12** after fix (4/12 and 2/12 before) `[MEASURED]` |
| Clippy (CI runs `-D warnings` on the 3 core crates) | `cargo … clippy` | `[GAP]` — component not installed for the GNU toolchain |
| Export release | `godot --headless --path godot --export-release "Windows Desktop" …` | **exit 1** — export templates missing (`docs/run-export.log`, unchanged from v0.1.0) `[GAP]` |
| GDScript lint | `gdlint godot` | not re-run this cycle; previous result was style-only findings `[GAP]` |
| CI on GitHub | — | never run from this machine `[GAP]` |

### 3.1 Smoke coverage (76 windowed checks)

The 75 checks of v0.1.0 are unchanged (boot/services, aim profile + aspect, drill #01, Esc abort,
R restart, drill #12 + `grid_cover`, drill #21, calibrator, FPS — see the archived v0.1.0 report
section 2.1). Added: **`telemetry_isolated`** — asserts `OTL_DB_PATH=user://smoke_telemetry.db`
at boot and that the isolated database file exists.

FPS checks: `fps_avg_ge_240` (avg ≥ 240), `fps_1pct_low_ge_144` (1 % low ≥ 144; the log text
still says "target ≥ 144" even though the sprint goal is ≥ 200 — the check was not tightened),
`fps_window_sustained` (≥ 600 frames over the 4 s window).

## 4. Five consecutive windowed smoke runs (final config) `[MEASURED]`

D3D12 `12_0` Forward+, NVIDIA RTX 4050 Laptop, MSAA 2x, shadow atlas 2048, 1920×1055 window,
final DLL with the input-carry fix. Private/total working set sampled every 250 ms over the whole
harness run (PerfMon `Win32_PerfFormattedData_PerfProc_Process`).

| Run | avg FPS | p50 FPS | 1 % low | worst frame | > 8 ms | boot to hub (app / total) | private WS | total WS | checks |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 345.4 | 354.1 | 195.1 | 5.91 ms (169.2 FPS) | 0 | 736 / 1771 ms | 510.3 MB | 642.2 MB | 76/76 |
| 2 | 348.6 | 354.2 | 210.1 | 5.99 ms (167.1 FPS) | 0 | 572 / 1359 ms | 510.2 MB | 642.2 MB | 76/76 |
| 3 | 344.1 | 348.1 | 239.7 | 6.01 ms (166.4 FPS) | 0 | 573 / 1347 ms | 509.9 MB | 641.9 MB | 76/76 |
| 4 | 339.7 | 340.5 | 289.9 | 5.12 ms (195.2 FPS) | 0 | 567 / 1368 ms | 511.4 MB | 643.4 MB | 76/76 |
| 5 | 325.8 | 341.5 | 185.4 | 15.01 ms (66.6 FPS) | 1 | 608 / 1431 ms | 505.0 MB | 637.0 MB | 76/76 |

Constants in all five runs: `draw_calls_max=49`, `primitives_max=12428`, `static_memory_mb=117.4`,
`video_mem_mb=419.2`, `texture_mb=196.5`, `buffer_mb=32.4`, 0 process errors, 0 script errors.
`ready_at_ms` 774–1035.

### 4.1 Interpreting the 1 % low

- 1 % low is `1e6 / p99 frame time` over the 4 s window. 3 of 5 runs are ≥ 200; runs 1 (195.1)
  and 5 (185.4) are below 200 but well above the 144 gate.
- Run 1's tail is p99 = 5.13 ms, max 5.91 ms, no frame over 8 ms — a single isolated slow frame
  at 3979 ms, with its six neighbours at 2.7–2.9 ms.
- Run 5 has one frame of 15.01 ms at 1438 ms (`frames_over_8ms=1`), all neighbours ≈ 3 ms
  (`avg_fps_excluding_single_worst_frame=326.8`).
- This is the same laptop-scheduling noise pattern as in v0.1.0 (bursts of an isolated frame),
  now at a higher floor: the *median* 1 % low is 210.1 vs. 1 % low failed half the runs before.
  **I do not claim "stable 1 % low ≥ 200 FPS"; the measured result is 185–290.**
- Earlier D3D12 experiments on the same config: 521.3 / 509.7 MB private WS, avg 345.4 / 339.2,
  1 % low 276.5 / 253.4, 76/76.

### 4.2 Driver comparison (same project, same day)

| Config | Private WS (5 runs / experiments) | avg FPS | 1 % low FPS | notes |
| --- | --- | --- | --- | --- |
| Vulkan 1.4.357, MSAA 2x (v0.1.1 visuals, before switch) | 704–719 MB | ~306–318 | 197–264 | `exp_current.log`, `series_vulkan.log` |
| Vulkan 1.4.357, MSAA 0 + FXAA | 704 MB | 320.6 | 263.2 | `exp_msaa0_fxaa.log`; static 125.4, video 242.1, texture 114.4 |
| **D3D12 12_0, MSAA 2x, shadow 2048 (final)** | **505.0–511.4 MB** | **325.8–348.6** | **185.4–289.9** | 5/5 × 76/76 |
| D3D12, MSAA 0 + FXAA (experiment) | 503.5–514.2 MB | 356–359 (318.5 on the cold first boot) | one 131.8 cold run (`exp_d3d12.log`), others pass | the 131.8 run was the cold-cache first D3D12 boot; the `aim_profile_drives_camera` flake seen here is the dropped-delta bug fixed in 2.4 |

Why D3D12: on this machine Vulkan's process private working set sits ≈ 700 MB regardless of
MSAA/FXAA/shadow settings, while the D3D12 path lands at ≈ 505–515 MB with the same or better
average FPS and the same visual output (checked on preview stills). MSAA 2x is kept because with
D3D12 there is enough headroom and it removes FXAA edge blur on the target rim/outline.

### 4.3 Where the memory goes (`godot/tests/mem_probe.tscn`, Vulkan, MSAA 2x) `[MEASURED]`

`docs/mem-probe.log` — in-engine counters with one feature disabled at a time after pre-warm:

| Probe | texture MB | video MB | static MB |
| --- | --- | --- | --- |
| baseline (MSAA 2x, glow + SSAO + fog on) | 187.7 | 312.2 | 121.0 |
| glow off | 187.7 | 312.2 | 121.0 |
| SSAO off | 187.7 | 312.2 | 121.0 |
| fog off | 187.7 | 312.2 | 121.0 |
| sky off | 176.4 | 300.9 | 120.8 |
| shadow off | 176.4 | 300.9 | 120.8 |
| **MSAA off** | **52.3** | **176.8** | 120.8 |
| render scale 0.5 | 28.4 | 137.2 | 120.8 |
| main scene freed | 28.4 | 134.5 | 102.4 |

- MSAA 2x render targets cost ≈ 135 MB of in-engine texture memory; the sky ≈ 11 MB; glow, SSAO
  and fog do not move the counters. A 4096 → 2048 shadow atlas saved ≈ 24 MB in a separate probe.
- In-engine VRAM does **not** track process private working set on Vulkan (turning MSAA off
  saved 135 MB of texture memory but the process private WS stayed ≈ 704 MB) `[MEASURED]`; the
  Vulkan driver's own allocations dominate `[INF]` from that comparison. That is why the fix is
  the D3D12 driver switch, not a texture setting.
- Under D3D12 + MSAA 2x the in-engine counters show *more* video memory (419.2 MB vs. 340.4 MB
  under Vulkan + MSAA 2x) while the process private WS drops ≈ 200 MB — Godot accounts more of
  D3D12's allocations in `video_mem` `[INF]`.

### 4.4 Cold cache `[GAP]`

The first-ever D3D12 boot (empty pipeline cache, D3D12 + MSAA 0 + FXAA experiment config) was
sampled once: private WS 596.9 MB, avg 318.5 FPS, 1 % low 131.8 FPS (`exp_d3d12.log`). It could
not be reproduced afterwards without clearing the pipeline cache, which was not done. It still passes the smoke gates but is the
worst D3D12 number observed; treat warm-cache figures above as steady state.

## 5. Sizes `[MEASURED]`

| Item | Size |
| --- | --- |
| `godot/bin/gdext_bridge.dll` | 15,083,008 bytes (14.39 MiB), rebuilt 2026-12-25T12:45:23 |
| `content/` | 0.07 MB |
| `godot/maps/` | 0.10 MB |
| **BASE** repo mode (godot without maps + content) | **14.87 MB** (limit 350 MB) |
| **FULL** repo mode (base + maps) | **14.97 MB** (limit 500 MB) |
| Repo total excluding `target/`, `dist/`, `.godot/` | **15.56 MB** (limit 30 MB) |

`dist/` is a gitignored CI-style assembly for the size gate and is not an export. New dev-only
files excluded from export by `exclude_filter="tests/*"`: `godot/tests/{mem_probe,aim_probe,vfx_probe,outline_probe}.{gd,tscn}`,
`arena_preview.{gd,tscn}`.

## 6. Not verified / limitations (honest gap list)

1. **Export `[GAP]`**: Godot 4.8 export templates are still absent; no exported `.exe` exists.
   First task before a binary release (≈ 1 GB download was not performed).
2. **1 % low ≥ 200 is not stable** (3/5 runs; 185.4 and 195.1 in the other two). Average FPS and
   the 144 gate pass 5/5. The outliers are single frames on a laptop; no further mitigation was
   attempted.
3. **Cold-cache D3D12 boot** measured once (596.9 MB, 1 % low 131.8), not reproduced.
4. **Physical input**: the input-carry fix and all aim/capture checks are exercised with
   synthetic `InputEventMouseMotion`; no physical >240 FPS mouse stream was tested. Kernel-level
   mouse coalescing is unchanged by this fix.
5. **Visual review**: previews were compared as still images against the earlier Vulkan preview
   set and the palette/outline logic was driven by `outline_probe` / `vfx_probe`; no human
   walkthrough of the live game was done.
6. **CI** has never run on GitHub; **clippy** is not installed for the GNU toolchain (local
   `[GAP]`).
7. **Clipping / scoping in `gdext_bridge`**: the shipped DLL in `godot/bin/` is built on this
   machine with `stable-x86_64-pc-windows-gnu`; the CI rebuilds it per OS.
8. `d01` double-shot synthetic-input flake on a long frame (~1 in 10 runs under Vulkan) was not
   re-observed in the 5 final D3D12 runs; the two-frame LMB hold in the harness was left as-is.
9. GDScript lint style findings (line length, file length) were not re-run or fixed this cycle.
10. Style note: `godot/.godot/global_script_class_cache.cfg` must be regenerated (`godot --headless
    --path godot --import`) after adding a `class_name`; this is normal Godot behaviour.

## 7. Next steps after the tag

1. Install Godot 4.8 export templates, export "Windows Desktop", launch the `.exe`, rerun the
   size gate on the export, attach the binary.
2. Push to GitHub and let CI run once (Godot 4.8 pin, clippy, per-OS bridge builds).
3. Human walkthrough of every screen with a physical mouse, including one drill per archetype
   and a >240 FPS mouse check of the input-carry fix.
4. Decide the 1 % low budget: profile the single-frame spikes (present/OS scheduling) or
   re-baseline the check to the measured 185–290 range.
5. Optional: revisit a 1-2 % win from render scale or shadow atlas, given the private WS
   headroom (≈ 40 MB below the 550 MB target already).

## 8. Post-v0.1.1 update — generated surface textures (2026-12-25, later same day)

This section supersedes the "procedural only / no texture files" statements of sections 0–7.
Everything else in sections 0–7 still stands.

### 8.1 Model choice `[FACT]` (web-searched) and files

**Z-Image Turbo 6B** (Tongyi-MAI / Alibaba, Apache-2.0): 8-step distilled text-to-image model that
fits the 6 GB RTX 4050 Laptop GPU through GGUF quantisation. Rejected: FLUX.1-dev (non-commercial,
12B), FLUX.2 Klein 4B (≈ 8 GB), SDXL (≈ 8 GB and weaker prompt following), Qwen-Image 20B (too heavy).

| File | Source (Hugging Face) | Bytes | ComfyUI destination |
| --- | --- | --- | --- |
| `z-image-turbo-Q4_K_M.gguf` | `unsloth/Z-Image-Turbo-GGUF` | 3,850,130,496 | `models/unet/` |
| `Qwen3-4B-Q4_K_M.gguf` | `unsloth/Qwen3-4B-GGUF` | 2,497,281,312 | `models/text_encoders/` |
| `ae.safetensors` | `Comfy-Org/z_image_turbo` | 335,304,388 | `models/vae/` |

≈ 6.7 GB total, each verified by byte size on disk. They live in the ComfyUI install
(`C:\Tools\ComfyUI\models`, outside the repo) and are not needed to run the game.
ComfyUI 0.49.0 (`C:\Tools\ComfyUI`, torch 2.14.1+cu130, 15.7 GB RAM).

Graph submitted through ComfyUI's HTTP API (`/prompt`, `/history`, `/view`):
`UnetLoaderGGUF → ModelSamplingAuraFlow (shift 3.0) → SeamlessTiling (tile_x, tile_y) → KSampler
(8 steps, cfg 1.0, res_multistep, simple, denoise 1.0)`; `CLIPLoaderGGUF (type lumina2) →
CLIPTextEncode` as positive, `ConditioningZeroOut` as negative; `EmptySD3LatentImage 1024²`;
`VAELoader (ae) → SeamlessTilingVAE → VAEDecode → SaveImage`.

### 8.2 Generation and post-processing `[MEASURED]`

- **20 candidate 1024² PNGs**: 12 in batch 1, then 8 more with stronger prompts for weathered
  concrete, worn floor plate and scratched steel (batch 1 came out too clean for concrete/floor).
- **Timing**: the first job ever (cold model load, dynamic-VRAM weight streaming) took **801 s**;
  all warm jobs took **34.7–52.1 s** each (one cached repeat 0.5 s). Server stdout is buffered, the
  per-step progress is in `comfyui_server.err`.
- **Seamlessness** came from the `SeamlessTiling` / `SeamlessTilingVAE` nodes — raw outputs have
  border-step / interior-step ratios of 0.67–1.43 (typically 0.9–1.0), so no Python seam fix was used.
- **Post-processing** (temp tool, not in repo): optional wrap-aware low-pass "flatten" (σ 26–30 px)
  for metal/floor/trim — without it their faint lighting gradients amplified into repeated vertical
  bands / blotch clouds once contrast was raised; luminance mean 0.5; contrast scaled to std
  0.10–0.12; 25 % of the colour cast removed so `base_color` still drives the palette; wrap-aware
  unsharp 0.3–0.45; JPEG q90 4:4:4.
- **Final four tiles** (2.0 MB total):

| File (`godot/assets/textures/`) | Raw pick (seed) | World tile | Final luma std | Seam ratio x / y |
| --- | --- | --- | --- | --- |
| `concrete_albedo.jpg` | `concrete_f` (3603) | 3.2 m | 0.115 | 0.78 / 0.94 |
| `metal_albedo.jpg` | `metal_c` (6303) | 1.6 m | 0.126 | 0.85 / 0.92 |
| `floor_albedo.jpg` | `floor_d` (7401) | 2.0 m | 0.097 | 0.95 / 0.88 |
| `trim_albedo.jpg` | `trim_c` (5303) | 1.0 m | 0.106 | 0.90 / 0.72 |

(`concrete_f`: weathered concrete with rust streaks and damp patches; `metal_c`: even horizontal
brush grain; `floor_d`: dark worn plate with scuffs, scratches, paint chips; `trim_c`: uniform fine
dark anodised grain.)

### 8.3 Renderer changes `[FACT]`

- `godot/renderer/shaders/surface_pbr.gdshader`: one `surface_tex` sampler (`source_color,
  filter_linear_mipmap_anisotropic, repeat_enable, hint_default_white`) sampled in world space
  (`uv / tex_tile_m`). `albedo = base_color * mix(vec3(1), tx * 2, tex_strength)`; the tile's
  luminance deviation from 0.5 also drives micro-height (screen-space derivative normal) and
  roughness breakup. Both relief and roughness contributions fade with the pixel footprint
  (`clamp(1 - foot * 200, 0, 1)`) so 2–4 mm texels cannot alias into distant glitter. Procedural
  structure kept: concrete macro fbm3 clouds, mid mottling, wall streaks, form seams, lips, tie
  holes; metal rolling bands, patina drift, long scratches, panel seams/lips/rivets; floor plate
  tone, traffic wear, anti-aliased grid + major lines, lips, grooves (texture relief is zeroed
  inside grooves); trim fbm2, groove, bevel, corner screws; contact shading on vertical faces.
  With `tex_strength = 0` the shader degrades to the previous low-frequency procedural look.
- `godot/maps/map_materials.gd`: `SURFACE_TEXTURES`, `SURFACE_TEX_TILE_M [3.2, 1.6, 2.0, 1.0]`,
  `SURFACE_TEX_STRENGTH [1.0, 0.9, 0.85, 0.85]`, `SURFACE_TEX_RELIEF [1.0, 0.5, 0.7, 0.45]`,
  `SURFACE_TEX_ROUGH [0.5, 0.22, 0.4, 0.3]`, `surface_texture()`, `apply_surface_texture()`;
  cache reset in `clear_cache()`.
- `godot/renderer/shader_prewarm.gd`: `_surface_material()` calls `apply_surface_texture()` so the
  warm-up probes sample the same tiles.
- `godot/project.godot`: `textures/default_filters/anisotropic_filtering_level=3` (8×; raised
  to 4 = 16× by the graphics pass, section 8.6).
- First render pass (no footprint fade, relief 0.8–0.9 on the metallic patterns) produced white
  speckle "glitter" on the metallic boxes at >3 m in `vertical_arena` / `long_lane_arena`; fixed by
  the footprint fade and the lower metallic relief/roughness weights. The re-render is clean.

### 8.4 Verification `[MEASURED]`

Static gates: content 31/31 PASS; bridge guard 34 checks, 0 problems, 67 literal `res://` refs
resolve; size gate BASE **21.68 MB** / FULL **21.78 MB** (limits 350 / 500) PASS (the imported
`.ctex` files add ≈ 5 MB under `godot/.godot/imported/`, the four JPGs are 2.0 MB); gdparse 37/37;
repo excluding `target/`, `.godot/`, `dist/` **17.65 MB** (< 30 MB).

Arena preview stills (`arena_preview`, 1920×1080, D3D12 Forward+, no `SHADER ERROR`):

| Arena | Draw calls | Primitives | Avg FPS | 1 % low FPS |
| --- | --- | --- | --- | --- |
| tac_site_a | 9 | 5,420 | 333.5 | 271.8 |
| long_lane_arena | 15 | 8,938 | 303.9 | 260.3 |
| cqb_duel_box | 14 | 4,124 | 311.7 | 261.5 |
| vertical_arena | 20 | 3,980 | 282.4 | 222.1 |

Static 77.8 MB, texture 210.1 MB (was 196.5 MB), buffer 25.6 MB in every arena.

Windowed smoke (`runtime_smoke.tscn`, 76 checks), warm runs:

| Run | Checks | Avg FPS | 1 % low | Peak private WS | Draw calls max | Prims max | Static / Video / Texture MB | Total boot |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| texB | 76/76 | 283.6 | 194.2 | 504.3 MB | 47 | 11,326 | 116.4 / 411.8 / 212.5 | 2604 ms |
| texC | 76/76 | 263.1 | 190.1 | 511.8 MB | 47 | 11,326 | 116.4 / 411.8 / 212.5 | 1855 ms |
| clk 1 | 76/76 | 282.5 | 185.7 | — | 47 | 11,326 | 116.4 / 411.8 / 212.5 | — |
| clk 2 | 76/76 | 285.9 | 204.2 | — | 47 | 11,326 | 116.4 / 411.8 / 212.5 | — |
| clk 3 | 76/76 | 278.3 | 218.2 | — | 47 | 11,326 | 116.4 / 411.8 / 212.5 | — |
| clk 4 | 76/76 | 275.1 | 208.6 | — | 47 | 11,326 | 116.4 / 411.8 / 212.5 | — |
| clk 5 | 76/76 | 270.1 | 211.3 | — | 47 | 11,326 | 116.4 / 411.8 / 212.5 | — |

**5 of 5 consecutive runs passed 76/76** with 0 process errors, GPU 1665–2670 MHz under load, and
the real `telemetry.db` untouched (57,344 bytes, mtime 2026-12-24T18:58:21; 0 `smoke_telemetry*`
leftovers). Logs: `docs/run-smoke-windowed-textures.log`.

Honest note on one discarded batch: an earlier 5-run batch in the same session had runs 2–4 at
167.7–215.9 avg FPS (runs 1 and 5 at 231.7 and 268.2, 1 % low 76.6–180.9) with bimodal frame times.
During that window an unrelated `python -m lumina.probes.p19_fix prefill` process held the GPU at
75–97 % and the dGPU idled at 210–525 MHz between runs; the batch was re-run once the GPU was idle
and the clean 5/5 result above is what is recorded. The first run of this build (`texA`, 74/76,
avg 158.9, measured while that process was at ≈ 82 % GPU) is not a valid measurement, so a
**cold-cache first-run figure for the textured build is `[GAP]`**.

### 8.5 Not verified / limitations

1. Visual review is still preview stills, 2×2 tiling previews and 1:1 crops — no human walkthrough
   and no in-motion check of texture shimmer.
2. Textures are albedo-only (no normal/roughness maps); relief is derived from albedo luminance.
3. The concrete tile still shows its distinctive rust streaks repeating on long walls (3.2 m tile
   with macro tone clouds on top); judged acceptable on stills only.
4. Generation and smoke runs share the same laptop GPU, so timings are single-machine numbers.
5. The model files (≈ 6.7 GB) are not in the repo; regenerating the tiles needs ComfyUI plus those
   three files, while the game only needs the four JPGs (and their `.import` files).

## 9. Post-v0.1.1 update — target shell texture, crosshair share codes, UI typography, graphics pass

Date: 2026-12-25 (later the same day, after section 8). Nothing here changes the v0.1.1 tag
measurements in sections 0–7; it records what was done after the tag.

### 9.1 Target shell texture `[FACT]` / `[MEASURED]`

- `godot/assets/textures/target_shell_albedo.jpg` (537,937 B + `.import`) is a fifth generated
  seamless tile, shared by every target orb.
- `godot/renderer/shaders/target_rim.gdshader` samples `target_tex` triplanar from the world-space
  normal in target-local, world-axis space (no equirect poles or seams on the analytic sphere),
  tinted by the per-target `body_color`. Tile luminance mean is 0.5, so `tex_strength = 0` (or a
  fully mip-averaged distance pixel) gives exactly the pre-texture orb. Bright tile features add
  a rim-coloured emissive highlight and raise metallic / lower roughness slightly.
- `godot/maps/map_materials.gd`: `TARGET_TEXTURE`, `TARGET_TEX_REPEAT 2.0` (one tile = 0.5 m of orb
  surface), `TARGET_TEX_STRENGTH 0.85`, `TARGET_TEX_GLOW 0.30`, `TARGET_TEX_METALLIC 0.30`;
  `target_texture()` caches the texel resource and `apply_target_texture()` sets the uniforms on
  the shared target material; `shader_prewarm.gd` calls it too so warm-up samples the same tile.
- Seen in the arena stills: target shells read as fine speckled material with a rim highlight; no
  script or shader errors. A dedicated before/after FPS figure for this tile alone is `[GAP]` (it
  is included in the totals below); human motion review is `[GAP]`.

### 9.2 Crosshair share codes `[FACT]` / `[MEASURED]`

- **Own format, `OTL1-<payload>-<check>`** (original, clean-room; **not** compatible with Valorant
  or any other game's crosshair codes, and no such code is accepted):
  - `payload` = URL-safe unpadded base64 of `length|gap|thickness|dot|rrggbb|outline`
    (e.g. `6.0|3.0|2.0|1|ffb020|1`);
  - `check` = first 4 hex characters of `SHA-256(payload)`, uppercase.
- `godot/ui/crosshair_code.gd` (`OTLCrosshairCode`): `encode(cfg)`, `decode(raw)` →
  `{ok, cfg:{length, gap, thickness, dot, color:Color, outline}, error}`.
  Encode snaps to the 0.5 px slider grid and clamps: length/gap 0–20, thickness 1–8; default
  colour `ffb020`. Decode strips whitespace (space, tab, CR, LF, NBSP), accepts a lowercase
  `otl1-` tag, enforces strict canonical base64url (foreign characters and non-zero padding bits
  rejected), the checksum, exactly six fields, range/flag/6-digit-hex checks; max input 256
  characters, max code length 96.
- Default code: `OTL1-Ni4wfDMuMHwyLjB8MXxmZmIwMjB8MQ-CA34` (6 / 3 / 2 px, dot on, #ffb020, outline on).
- Settings ▸ Crosshair (below the swatches):
  - **Import code** row — mono 14 px `LineEdit` (placeholder "Paste an OTL1-… crosshair code"),
    amber **Import** button, Enter also submits; a valid code applies sliders, dot/outline toggles
    and the colour swatch (if it matches) and saves through the existing `settings.cfg` schema;
    errors show in a status label in red.
  - **Your code** row — read-only mono 14 px field kept in sync with the live crosshair, plus a
    ghost **Copy** button (`DisplayServer.clipboard_set`); status turns green after import/copy.
- Demo import: `OTL1-MTB8Nnw0fDB8NDVkNmY1fDA-5012` (10 / 6 / 4 px, dot off, #45d6f5, outline off) →
  the exported code becomes `OTL1-MTAuMHw2LjB8NC4wfDB8NDVkNmY1fDA-5D55`.
- Headless test `godot/tests/crosshair_code_test.gd` (SceneTree script; run with
  `godot --headless --path godot --script res://tests/crosshair_code_test.gd` — there is no
  `.tscn`): **`CROSSHAIR CODE TEST PASS checks=199`**. Getting there fixed two real decoder
  bugs: `_is_hex_digit` accepted lowercase a–f only while `decode()` upper-cases the check
  suffix (every code whose check contained a letter was rejected as "incomplete"), and
  `_b64_encode("")` raised an engine error; the test's `_cfg` helper now takes `color: Variant`
  so the invalid-colour fallback is actually exercised.
- `ui_preview` (`--code=OTL1-…`) pastes the demo code and printed
  `PREVIEW UI CODE status=Crosshair imported — applied and saved. export=OTL1-MTAuMHw2LjB8NC4wfDB8NDVkNmY1fDA-5D55`;
  `user://settings.cfg` was backed up and restored around the run.
- Limitations: text paste only (no QR scanner, no gallery or cloud sync); a shared code is a
  crosshair shape only, not a preset.

### 9.3 UI typography and text sharpness `[FACT]` / `[MEASURED]`

- **Sharpness**: `godot/project.godot` sets `window/stretch/mode="disabled"` (was `canvas_items`,
  which upscaled the 1920×1080 canvas and softened glyphs). The app now renders 1:1 at the
  window's native pixels; the preview harness reports `content_scale=1.0000`, `oversampling=true`
  at 1920×1055 (and 1920×1080 base resolution).
- **Fonts**: two bundled SIL OFL variable fonts — `godot/assets/fonts/InterVariable.ttf`
  (876,576 B, `Inter-OFL.txt`) for UI text and `JetBrainsMonoVariable.ttf` (187,208 B,
  `JetBrainsMono-OFL.txt`) for codes and numeric readouts. `OTLTokens` wraps them in cached
  `FontVariation`s: `wght` axes regular 460 / semibold 640 / bold 720, mono 520, `opsz` for
  headings, slight negative tracking on bold ≥ 24 px; a `SystemFont` chain remains the fallback
  if a font file is absent.
- **Tokens** (`godot/ui/theme/tokens.gd`): type scale `TYPE_XS 12 / SM 14 / MD 17 / LG 22 / XL 36`;
  radii 6 / 10 / 14; palette retuned (`BG #0A0C10`, `SURFACE_1 #11141A`, `SURFACE_2 #171B23`,
  `SURFACE_3 #202634`, `BORDER #2A3140`, `BORDER_STRONG #3A4458`, `TEXT #EEF1F6`,
  `TEXT_MUTED #97A1B4`, `ACCENT #FFB224`, `ACCENT_2 #45D6F5`, `GOOD #45E0A0`, `BAD #FF6273`).
- `godot/ui/theme/theme_builder.gd`: `panel_style()` and `card_style()`; `ui_utils.gd` `card()`
  now uses `ThemeBuilder.card_style`. `app_shell.gd` shows `VERSION_TEXT "v0.1.1"`.
- Checked on preview stills (`ui_preview`, 1920×1055): `v4_settings.png`, `v4_settings_bottom.png`,
  `v4_settings_import.png` — headings, body copy and the mono code fields read crisp. User files
  untouched: `user://settings.cfg` absent after runs, real `telemetry.db` 57,344 B / mtime
  2026-12-24T18:58:21. No human walkthrough — `[GAP]`.

### 9.4 Graphics pass `[FACT]` / `[MEASURED]`

- `godot/project.godot [rendering]` (every key probed with
  `godot --headless --path godot --script …`, `has=true`, active value shown):
  `anti_aliasing/quality/msaa_3d=2` (MSAA 4x, was 1),
  `anti_aliasing/quality/use_debanding=true`, `lights_and_shadows/directional_shadow/size=4096`
  (was 2048), `lights_and_shadows/directional_shadow/soft_shadow_filter_quality=3`,
  `environment/ssao/half_size=false`, `environment/ssao/quality=2`,
  `textures/default_filters/anisotropic_filtering_level=4` (16x, was 3 = 8x).
  `rendering/environment/glow/use_high_quality` does **not** exist in Godot 4.8 (`has=false`) and
  was not added; `environment/glow/upscale_mode` stays the default 1.
- `godot/renderer/world_env.gd`: `TONEMAP_MODE Environment.TONE_MAPPER_AGX` (value 4; was ACES),
  exposure 1.25, contrast 1.1, saturation 1.12; SSAO radius 1.2, intensity 2.6, power 1.6; glow
  intensity 0.45, bloom 0.035, HDR threshold 1.05, per-level weights
  `[0.0, 0.35, 0.9, 0.65, 0.85, 0.35, 0.15]` (applied via `env.set_glow_level(i, …)`); fog sun
  scatter 0.12. `godot/renderer/shader_prewarm.gd` mirrors the same constants so warm-up compiles
  the identical pipelines. The ACES comment in `godot/main.gd` was updated.
- `godot/renderer/shaders/sky_procedural.gdshader` rewritten (same uniform names and defaults):
  deeper zenith-to-horizon gradient with a brighter horizon band, warm afterglow hugging the
  horizon on the sun's azimuth, sparse twinkling zenith stars, domain-warped 5-octave fbm clouds
  re-sampled toward the sun so sun-facing edges are warm while bodies stay cool, sun halo + disc,
  ground blend below the horizon.
- `godot/renderer/lighting_rig.gd` unchanged (same 2-split shadows, key/fill energies,
  `ARENA_PROFILES`).
- `arena_preview` before vs after (`--fps=0`, D3D12 Forward+, 1920×1055; files in
  `%TEMP%\opencode\preview\gfx\before_*.png` / `after_*.png` + logs): draw calls and primitives
  unchanged — tac_site_a 9 / 5,420; long_lane_arena 15 / 8,938; cqb_duel_box 14 / 4,124;
  vertical_arena 20 / 3,980. VRAM **354.1–355.0 MB** (was 254.6–255.4 MB), texture
  **314.9 MB** (was 215.4 MB), static 78.3–78.4 MB (was 78.2 MB), buffer 26.0 MB. No script or
  shader errors (only the known `OTLMapLoader: unknown map id 'default'` warning).
- Viewed stills: stars and layered sun-lit clouds are visible, the horizon is brighter and
  warmer toward the sun, amber lane strips glow more, floor and walls are slightly brighter with
  fuller shadows. Still stills only — in-motion look, shimmer and star twinkle are not reviewed
  — `[GAP]`.
- Not measured after this pass — **`[GAP]`**: the FPS gate (avg ≥ 240, 1 % low ≥ 144) and the
  5/5 × 76-check windowed smoke batch. During the measurement window an unrelated
  `python -m lumina.probes.p19_fix ppl --resume` process (PID 1740, started 15:16) kept the GPU
  busy (0–55 % intermittent); it was not killed and any number taken then would be invalid by
  the same rule as section 8.4. Also `[GAP]`: whether the +100 MB video memory keeps the
  whole-harness private working set in the 505.0–511.4 MB warm band (in-engine static is
  unchanged at 78.4 MB; the growth is video memory from MSAA 4x and full-res SSAO). Back-off
  levers if the gate fails: `environment/ssao/half_size=true`, `msaa_3d=1`, shadow 2048 /
  soft quality 2.

### 9.5 Static gates after section 9 `[MEASURED]`

- gdparse: 40 files, 0 failures.
- `tools/validate_content.py`: 31 passed, 0 failed — `RESULT PASS`.
- `tests/check_bridge_usage.py`: 34 checks, 0 problems, 71 literal `res://` references resolve.
- `tools/size_gate.py`: BASE **25.07 MB** / FULL **25.17 MB** (limits 350 / 500 MB) — `RESULT: PASS`.
- Repo excluding `target/`, `.godot/`, `dist/`: **19.27 MB** (< 30 MB; up from 17.65 MB in 8.4:
  two fonts 1.06 MB + target tile 0.54 MB).
- Crosshair codec test: `CROSSHAIR CODE TEST PASS checks=199`.
- Rust workspace untouched since the tag (103 tests / 0 warnings in section 0).
- Exported binary: still `[GAP]` (export templates not installed).

## 10. Post-v0.1.1 update - recoil roster, single-ball targets, aim & sensitivity card, hub loadout, menu motion (2026-12-25)

Everything below is on top of section 9 and was done in one pass after the user tried the v0.1.1 build.

### 10.1 Weapons and where recoil comes from `[FACT]`

- Roster: `content/weapons.toml` now holds **19 original clean-room weapons** (the 7 from the tag +
  12 new: heavy AR, burst carbine, quiet SMG, burst PDW, field marksman DMR, scout sniper, heavy
  sniper, belt-fed LMG, heavy-support LMG, magnum pistol, machine pistol, recon marksman). No
  commercial weapon names, stats or pattern data were copied: the file header locks the schema to
  original game-design numbers, so no Valorant / Fortnite weapon lists were imported.
- Recoil chain (unchanged in the sim, now exposed to the UI): `[weapons.recoil]`
  `per_shot_pitch_deg / per_shot_yaw_deg / max_shots / pattern_seed / yaw_frequency / reset_delay_s /
  reset_speed` -> `crates/sim_core/src/ballistics.rs::build_recoil_pattern()` (seeded xorshift
  `Rng::new(pattern_seed)`; row pitch = `per_shot_pitch_deg * ramp`, `ramp = 0.6 + 0.4 *
  min((i + 1) / 3, 1)`; yaw magnitude = `per_shot_yaw_deg * rng.range(0.45, 1.0)` with sign flips
  driven by `yaw_frequency`) -> `recoil_curve(pattern, shot_index)` -> applied to the camera in
  `crates/sim_core/src/engine.rs` (~lines 1418-1436), with decay back to zero after
  `reset_delay_s` (~lines 1940-1946).
- Bridge: `DrillRunnerNode.list_weapons() -> String` returns every weapon's stats and its real
  pattern rows `pattern: [[pitch_deg, yaw_deg], ...]` (computed by the same `build_recoil_pattern`
  call the engine uses). `DrillRunnerNode.set_weapon(weapon_id)` sets an override applied by the
  next `configure()`; `""` restores each drill's own weapon; an unknown id logs a warning and keeps
  the previous override. `RunnerCore::configure()` now calls
  `sim_core::build_drill_with_weapon(...)`; `get_drill_meta().weapon` reports the weapon actually
  configured. Manifest `godot/bridge_api.txt` + `contract.rs` updated together; payload shapes
  pinned in `docs/bridge_layout.md`.
- Measured (headless `--script` probe, temp script removed afterwards): `list_weapons` returned
  19 weapons; `ar_standard` has 12 pattern rows, first row `[0.66, 0.242]`, last `[0.90, 0.234]`,
  `reset_ready_ms = 251.42857`; `set_weapon("does_not_exist")` logged
  `set_weapon("does_not_exist") failed: ... unknown weapon` and `set_weapon("")` cleared it.

### 10.2 One smooth ball target `[FACT]` / `[MEASURED]`

- Sim: the separate head sphere is gone. `engine.rs` does one `ray_sphere(eye, dir, body_center,
  radius)`; a headshot is the upper cap `hit_y - body_center[1] >= radius * HEAD_ZONE_FRAC`
  (`pub const HEAD_ZONE_FRAC: f32 = 0.5`). `head_offset_m` / `head_radius_m` are still parsed from
  drill TOML but inert. `tests/drills.rs` head-aim case now targets `radius_m * 0.7`.
- Render: `godot/renderer/shaders/target_rim.gdshader` is a single-sphere analytic impostor (one
  quad, ray/sphere per pixel, smooth form + specular, rim, outline band, ping ring, flash, ghost;
  per-target `instance uniform`s on one shared material). Texture hooks removed from
  `maps/map_materials.gd` and `renderer/shader_prewarm.gd`.
- `godot/assets/textures/target_shell_albedo.jpg` (+ `.import`) is no longer referenced by any
  script or shader; left on disk, not deleted (ask before removing).
- Bug found and fixed while verifying with `tests/outline_probe.tscn`: the first rewrite sized the
  billboard with the on-axis `dist / sqrt(dist^2 - r^2)` inflate only, so balls off the screen axis
  were cut by a vertical edge on their outward side (clearly visible on the two outer balls of the
  probe). `vertex()` now uses the exact silhouette-cone / image-plane intersection half-extents
  `half_rad = r_out * (D * root + s * r_out) / (D^2 - r_out^2)` and
  `half_tan = r_out * root / sqrt(D^2 + s^2 - r_out^2)`, oriented along the radial/tangent
  directions (`s` = radial offset from the view axis, `D` = depth, `root = sqrt(d^2 - r_out^2)`,
  `r_out = radius * 1.04`). Probe re-shot (1920x1055): all four spheres fully round with crisp
  anti-aliased silhouettes and zoomed crops of the outer balls show no flat edge. `[MEASURED]`

### 10.3 Settings "Aim & Sensitivity" card `[FACT]` / `[MEASURED]`

- `godot/ui/views/settings_view.gd`: first card, built before the crosshair card.
  - Game dropdown from `input_cal.list_games()` (falls back to the saved id offline).
  - Sensitivity + DPI `LineEdit`s with live validation (sens 0.001-100, DPI 100-12800) and
    canonical re-format on commit (`1.0` -> `1.000`, `800.0` -> `800`).
  - 4 stat tiles: cm/360, in/360, eDPI, deg/count from `input_cal.to_cm360(game_id, sens, dpi, 1.0)`
    (offline fallback `deg_per_count = 0.022 * sens`); green status line when the bridge answered,
    amber note when offline.
  - Persists `[aim] game_id / sens / dpi` in `user://settings.cfg` (the same section the
    Calibrator's "Use as aim profile" writes) and emits `aim_changed(cfg)`; `sync_aim_profile()`
    re-reads `[aim]` whenever Settings is shown.
- `godot/ui/app_shell.gd` forwards `aim_changed`; `godot/main.gd::_on_aim_changed` updates memory
  and calls `runner.set_aim_model(...)` immediately, so the next mouse count already uses the new
  profile (and the next drill start via the existing `_aim_deg_per_count()` path).
- Bug found and fixed while verifying: `_load_aim_games()` originally ran before the Aim card was
  built, leaving the dropdown empty while the list was full and making `OptionButton.select(0)`
  error in the console during `show_screen("settings")`. Order is now build card -> load games;
  `_sync_aim_game_option()` also rebuilds the popup if its item count ever drifts.
- Preview screenshot (1920x1055): CS2 / 1.000 / 800 -> 51.95 cm, 20.45 in, eDPI 800, 0.02200
  deg/count; status "Active aim model: CS2 · 1.000 sens · 800 DPI → 0.02200° per mouse count".
  `[MEASURED]`

### 10.4 Play hub weapon loadout + real recoil preview `[FACT]` / `[MEASURED]`

- New widget `godot/ui/widgets/recoil_preview.gd` (`class_name OTLRecoilPreview extends Control`,
  typed as `Control` in the hub so a stale editor class cache cannot break compilation): plots
  the cumulative pattern rows in true degree aspect with guides, shot dots (first shot hollow,
  last shot accented), header "RECOIL PATTERN" + "RPM · fire mode", footer "° full climb · N
  shots"; hint text when "Drill default" is selected.
- `godot/ui/views/play_hub.gd`: loadout bar with the weapon dropdown ("Drill default — each
  drill's own weapon" + one entry per weapon), a stats line (mode × burst, RPM, damage, headshot
  multiplier, magazine, per-shot pitch/yaw, full-spray climb, reset ms) and the graph. Persists
  `[weapon] id`; `main.gd::_on_weapon_changed` pushes `runner.set_weapon`, saves, and
  re-configures an idle drill (never a running one) so its next start uses the new weapon.
- Preview screenshot (hub, with `[weapon] id = "ar_standard"` set temporarily): 19 weapons in the
  dropdown, "Standard Rifle · RIFLE", "AUTO · 600 RPM · 30 dmg (×4.0 headshot) · 30-round mag ·
  0.9/0.35° per shot · 10.4° full-spray climb · resets in 251 ms", graph "600 RPM · AUTO" with
  "10.4° full climb · 12 shots". `[MEASURED]`

### 10.5 Menu interactivity `[FACT]`

- `OTLAppShell.show_screen()` plays a 0.18 s ease-out alpha fade on the incoming view (previous
  tween killed) and syncs the hub loadout + Settings aim profile on entry.
- `OTLDrillCard`: hover/focus tints the title to the accent, the arrow turns accent when hovered
  or focused, and the card lifts to 1.018× over 0.10 s (tween killed and scale reset in `setup()`).

### 10.6 Verification after section 10 `[MEASURED]`

- Rust: `cargo +stable-x86_64-pc-windows-gnu test --workspace --release` - all pass
  (`gdext_bridge` lib 30 incl. new `weapon_catalogue_lists_nineteen_weapons_with_patterns` and
  `set_weapon_overrides_drill_weapon_and_empty_restores_default`, `sim_core` lib 35, integration
  suites 16/16/2/6). Release `gdext_bridge.dll` rebuilt and copied to `godot/bin/`
  (15,094,272 B).
- gdparse: 41 files, 0 failures.
- `tools/validate_content.py`: 31 passed, 0 failed - `RESULT PASS`.
- `tests/check_bridge_usage.py`: 36 checks, 0 problems, 74 literal `res://` references resolve -
  `RESULT PASS` (now covers `list_weapons` / `set_weapon`).
- `tools/size_gate.py`: BASE **25.12 MB** / FULL **25.22 MB** - `RESULT: PASS`.
- Repo excluding `target/`, `.godot/`, `dist/`: **19.34 MB** in 229 files (< 30 MB).
- Crosshair codec test: `CROSSHAIR CODE TEST PASS checks=199`.
- Headless boot (`OTL_DB_PATH` temp DB, `--headless --path godot --quit-after 120`): exit 0,
  "shader warm-up finished", zero `SCRIPT ERROR` lines. (First boot after adding the widget did
  fail with `Could not find type "OTLRecoilPreview"` because `.godot/global_script_class_cache.cfg`
  did not list it yet; `godot --headless --path godot --import` registered it, and the hub no
  longer hard-types the widget either.)
- `tests/ui_preview.tscn` (1920x1055, isolated preview DB; real `settings.cfg` backed up, a
  temporary `[weapon] id="ar_standard"` added for the hub shot, then restored - SHA-256 equal):
  hub + settings + settings_bottom screenshots in `%TEMP%/opencode/ui_after/`; log has 0
  errors/warnings after the aim-dropdown fix.
- `tests/outline_probe.tscn` (1920x1055): `probe.png` shows four smooth, fully round spheres.
- Windowed smoke after the shader fix: **75/76**, only `fps_avg_ge_240` fails -
  `avg_fps=216.6`, `p50=222.0`, `1pct_low=159.2`, `worst=59.9`, `draw_calls_max=47`,
  `primitives_max=11326`, half-window diagnostic `623.3 fps` (GPU fill-bound). An earlier run
  before the shader fix measured `avg_fps=231.7`, `1pct_low=215.9`. Geometry is lighter than the
  tag (`draw_calls_max` 49 -> 47, `primitives_max` 12428 -> 11326; the head orb is gone) and the
  gap to 240 looks environment-bound: the Freecode desktop app itself held ~12% GPU 3D during
  sampling (the heavy `lumina` process from 9.5 was already gone; the two idle
  `mcp-for-blender` helpers are not GPU users). By the standing rule the gate needs a clean
  window: **`[GAP]`** - the 5/5 × 76-check batch was not re-run.
- Exported binary: still `[GAP]` (export templates not installed). clippy: not installed `[GAP]`.


## 11. Post-v0.1.1 update — VALORANT profile, live weapon switching (hub + in-drill), graphics smoothness, Graphics settings, NVIDIA-equivalent options (2026-12-25, same day)

### 11.1 Graphics smoothness fixes `[FACT]`

- **Mipmaps on the four surface albedo textures** (`concrete`, `metal`, `floor`, `trim`):
  `.jpg.import` now sets `mipmaps/generate=true` and the textures were re-imported (ctex
  regenerated), so the 16× anisotropic filter and trilinear filtering actually have mips to
  sample — grazing-angle floors/walls no longer shimmer or crawl.
- **FXAA on by default** (`project.godot` `rendering/anti_aliasing/quality/screen_space_aa=1`),
  alongside 4× MSAA, debanding and 16× AF.
- `godot/renderer/world_env.gd`: glow softened (`GLOW_INTENSITY 0.42`, `BLOOM 0.02`,
  `HDR_THRESHOLD 1.35`, levels `[0.0, 0.45, 0.95, 0.5, 0.32, 0.1, 0.0]`) to stop the halo
  smear around bright edges; SSIL configured (`SSIL_RADIUS 4.0`, `SSIL_INTENSITY 1.25`)
  behind `set_ssil(enabled)` (off in `ensure_environment()`, mirrored by
  `shader_prewarm.gd`).
- `godot/renderer/shaders/surface_pbr.gdshader`: the procedural bump fades out with distance
  (`bump_fade = clamp(1.0 - foot * 28.0, 0.0, 1.0)`, gradient length clamped to 0.075) so
  far concrete/metal no longer sparkles.

### 11.2 Graphics card, presets and low-latency mode `[FACT]` / `[MEASURED]`

- Settings → **Graphics** card (between Display and Audio): preset `OptionButton`,
  "Low-latency mode (VSync off)" `CheckButton`, status line, NVIDIA note.
  `settings_view.gd` emits `graphics_changed(cfg)` and exposes `graphics_config()`;
  `app_shell.gd` forwards it as `graphics_changed`.
- `GFX_PRESETS` in `godot/main.gd`:

| Preset | 3D scale | MSAA | FXAA | TAA | SSIL |
| --- | --- | --- | --- | --- | --- |
| performance | 0.85 | 2× | on | off | off |
| balanced (default) | 1.0 | 4× | on | off | off |
| quality | 1.0 | 4× | off | on | on |
| ultra | 1.25 | 4× | on | off | on |

- Persisted as `[graphics] preset` and `[graphics] low_latency` in `user://settings.cfg`;
  `_apply_graphics()` sets viewport `scaling_3d_mode / scaling_3d_scale / msaa_3d /
  screen_space_aa / use_taa / use_debanding`, `world_env.set_ssil()` and
  `DisplayServer.window_set_vsync_mode(VSYNC_DISABLED if low_latency else VSYNC_ENABLED)`
  (skipped headless).
- Preview: `%TEMP%/opencode/ui_after2/after_settings.png` shows the card
  ("Balanced — native, 4× MSAA + FXAA", low-latency toggle, status line, NVIDIA note).

### 11.3 Live weapon switching — hub and in-drill `[FACT]` / `[MEASURED]`

- **Sim core**: `Drill::swap_weapon(&mut self, weapon: &Weapon)` in
  `crates/sim_core/src/engine.rs` rebuilds the recoil pattern and resets ammo/reserve,
  reload, cooldown, burst, bloom, recoil, reset progress/timing, `shot_index` and the tap
  ring; trigger edge state, position, tick, elapsed time, targets, score and stats are kept.
  A trigger still held through the swap does not fire a semi/bolt weapon until released and
  pulled again.
- **Bridge**: `RunnerCore::set_weapon(weapon_id)` validates the id, stores the override and
  swaps the active drill in place. An empty id clears the override only (a running drill
  keeps its weapon); an unknown id changes nothing. `get_drill_meta().weapon` reports the
  live weapon. `classes.rs` doc comment updated; manifest / `contract.rs` unchanged.
- **HUD** (`godot/ui/hud.gd`): bottom-centre weapon bar above the strafe-gate pill (name,
  "CLASS · MODE · RPM", "N / 19", "Wheel · switch weapon"); transient picker with ±4 rows,
  highlighted selection, visible 1.6 s and fading over the last 300 ms; `set_weapon(id)`.
- **main.gd**: mouse wheel while the mouse is captured cycles the 19-weapon catalogue
  (`_cycle_weapon(±1)` → `_swap_weapon(id)` → `runner.set_weapon` → verify
  `get_drill_meta().weapon` → save `[weapon] id` → HUD `set_weapon` → hub
  `sync_weapon_selection`). The hub loadout therefore follows an in-drill switch and the
  next drill starts with the last weapon used.
- **Tests**: new `set_weapon_swaps_active_drill_in_place_keeping_progress`
  (`crates/gdext_bridge/src/runner_core.rs`) and
  `swap_weapon_keeps_run_state_and_replaces_weapon_runtime`
  (`crates/sim_core/tests/drills.rs`).
- **Live bridge probe** (`%TEMP%/opencode/probe_bridge.gd`): 19 weapons; configure
  `01_static_grid_acquisition` → `ar_standard`; swap to `sniper_bolt` ammo 25→5, elapsed
  500→500 ms, shots 5→5, tick 120→120; swap to `lmg_suppress` ammo 5→80, elapsed 500→500.
- **HUD probe** (throwaway scene, deleted after use): `%TEMP%/opencode/hud_probe/hud_bar.png`
  (Standard Rifle, RIFLE · AUTO · 600 RPM, 1 / 19, ammo 30/90), `hud_picker.png` +
  `picker_zoom.png` (wheel down → Compact SMG 2 / 19, ammo 35/105, crisp picker with
  Compact SMG highlighted), `hud_picker2.png` (two wheel-ups wrap to Recon Carbine 19 / 19).
  Real `settings.cfg` restored byte-equivalent; no probe DBs left.

### 11.4 VALORANT support (clean-room) `[FACT]`

- The VALORANT aim model was already in `content/games.toml` (`id = "valorant"`,
  `name = "VALORANT"`, family `tac_fps`, yaw 0.07 deg/count, confidence confirmed,
  `hip_hfov = 103`, export label "VALORANT settings", template
  `MouseSensitivity={sens}`) and is the **first** entry returned by `list_games()`, so it
  is the default in Settings → Aim & Sensitivity and the Calibrator's converter source.
- Probe: `to_cm360("valorant", 0.35, 800, 1.0)` → 46.65 cm/360, 18.37 in/360, eDPI 280,
  0.0245 deg/count. Rust test `cm360_conversion_and_round_trip` covers it.
- **No Riot assets, names or weapon data ship with this project.** "VALORANT support" here
  means the VALORANT sensitivity/yaw/export profile plus the tactical-FPS drills played with
  the 19 original weapons (the catalog has rifles, SMGs, a marksman rifle, a bolt-action,
  an LMG and a pistol, each with its own recoil curve and physics). Nothing reads, writes or
  attaches to the Riot client — the app is standalone and fair-play.

### 11.5 NVIDIA DLAA / Ray Reconstruction / Reflex — not available `[GAP]`

- Godot 4.8 has no built-in DLSS/DLAA, no NGX Ray Reconstruction and no NVAPI Reflex;
  implementing them would require native engine/NGX work with the proprietary SDKs and RT
  hardware features outside this project, so none of the three is shipped.
- **Godot-native equivalents delivered instead**: quality/ultra presets enable TAA and 125 %
  supersampling (a DLAA-like temporal SSAA), SSIL adds bounce-light approximation to the
  lighting, and "Low-latency mode" disables VSync at the window level for lower input lag.
  The Settings card states this openly.

### 11.6 Verification after section 11 `[MEASURED]`

- Rust: `cargo +stable-x86_64-pc-windows-gnu test --workspace --release` all green —
  `gdext_bridge` lib 31, `sim_core` lib 35, integration suites 16 + 17 + 2 + 6 (107 tests).
  Release DLL rebuilt and installed: `godot/bin/gdext_bridge.dll` 15,094,784 B (16:21:47).
- `gdparse`: 41 files, 0 failures. `tools/validate_content.py`: 31 passed, 0 failed — PASS.
  `tests/check_bridge_usage.py`: 36 checks, 74 references, 0 problems — PASS.
  `tools/size_gate.py`: BASE 26.81 MB / FULL 26.91 MB — PASS.
- Headless boot (`OTL_DB_PATH` temp DB, `--quit-after 120`): exit 0, zero errors,
  "Open Tactical Lab: shader warm-up finished".
- Windowed `runtime_smoke.tscn` (1920×1055, three runs): **74/76**, 73/76, 74/76 — every
  non-FPS check passes and no `SCRIPT ERROR` line appears. FPS across the runs: avg
  176.4 / 148.9 / 153.8; 1 % low 120.9 / 125.5 / 136.5; p50 frame 6.49–6.90 ms;
  `draw_calls_max = 51`, `primitives_max ≈ 11.7k`; half-window diagnostic 376.0 fps at
  960×527 (fill-bound). Section 10 measured 216–231 avg on the same machine, today's runs
  are lower with uniform frame times and the GPU reported 0 % between runs; a back-to-back
  test with FXAA off measured 153.8 avg vs 148.9 with FXAA on (≈ 6 % cost), so FXAA is kept
  on by default for smoothness. `fps_avg_ge_240` and `fps_1pct_low_ge_144` stay **`[GAP]`**
  for a clean measurement window; if 240 FPS is mandatory, Balanced with FXAA off (or the
  Performance preset) is the fallback.
- Exported binary: **`[GAP]`** (export templates not installed). clippy: not installed `[GAP]`.

### 11.7 Open question

- `godot/assets/textures/target_shell_albedo.jpg` is unused (README already says so); it has
  not been deleted — awaiting confirmation before removing it.

---

## 12. Post-v0.1.1 update — smooth target edges, selectable backdrops (2026-12-25, same day)

### 12.1 Target edge "cutout" aliasing — root cause and fix `[FACT]` / `[MEASURED]`

- **Symptom:** target spheres looked pasted on, with stair-stepped edges (a jagged cutout).
- **Root cause `[FACT]`:** `target_rim.gdshader` ray-hit the ball analytically and ramped
  edge coverage with `fwidth(delta)` where `delta = t_plane - t_hit`. The hit function
  returned a `1e9` sentinel on a miss, so every 2×2 pixel quad straddling the silhouette had
  one pixel with a finite `delta` and one with `delta ≈ -1e9`. `fwidth()` sampled that jump,
  `px` exploded, `clamp(delta / px, 0, 1)` collapsed to 0 or 1, and the "analytic AA" became
  a hard binary cut along the quad grid (reproduced in the close-up probe
  `%TEMP%\opencode\outline_before\crop_left.png`).
- **Fix `[FACT]`** (`godot/renderer/shaders/target_rim.gdshader`): `hit_sphere()` removed.
  The silhouette is now a continuous signed distance that is finite in every pixel of the
  quad: `d_line = sqrt(max(oc2 - b*b, 0))`, `edge = radius - d_line` (positive inside),
  `px = max(fwidth(edge), 1e-6)`, `coverage = clamp(edge / px + 0.5, 0, 1)`, `discard`
  when `coverage <= 0`. The hit point still comes from the same quadratic
  (`t_hit = -b ∓ sqrt(max(h, 0))`). The render mode adds `alpha_to_coverage` so the
  existing 4× MSAA (2× on Performance) resolves per-sample coverage at the rim while the
  material stays in the opaque-lit path (blend + depth write, SSAO/SSIL unaffected).
- **Evidence `[MEASURED]`:** `tests/outline_probe.tscn` (4 spheres, 3 m) - before: stair
  steps on every silhouette; after (both with plain blend and with alpha-to-coverage):
  clean smooth rims, no shader compile warnings. Zoomed crops of the rendered arenas
  (`%TEMP%\opencode\backdrop_probe\crop\*_zoom.png`, 4× nearest-neighbour, long lane dusk
  and Tac Site A dusk / night) show the ball blending smoothly into the wall behind it.

### 12.2 Selectable backdrops (sky + lighting moods) `[FACT]`

- **Six backdrops** (`OTLWorldEnv.BACKDROPS` / `BACKDROP_ORDER`):

  | Key | Label | Sky / horizon scenery | Light mood |
  | --- | --- | --- | --- |
  | `dusk` (default) | Dusk — warm sun, mountain ranges | dark blue zenith, pale horizon, two mountain ranges | warm key 1.65, cool fill 0.36, exposure 1.25 |
  | `dawn` | Dawn — rose horizon, soft hills | rose/maroon horizon, rolling hills | warm key 1.6, violet fill 0.34, exposure 1.20 |
  | `day` | Clear Day — blue sky, far ridge | bright blue sky, mountain ranges | neutral key 1.9, sky fill 0.46, exposure 1.05 |
  | `alpine` | Alpine — snow peaks, crisp light | deep blue zenith, tall pale snow ranges + near blue-grey range | neutral key 1.95, fill 0.48, exposure 1.08 |
  | `night` | Night — stars, lit city skyline | 2.6× stars, 48-tower skyline silhouette with lit windows | blue key 0.82, dim fill 0.26, exposure 1.35 |
  | `overcast` | Overcast — soft grey, heavy cloud | 88 % cloud cover, low hills | soft grey key 1.32, fill 0.56, exposure 1.28 |

- **Zero geometry, zero extra draw calls:** all scenery is drawn inside
  `sky_procedural.gdshader` on the existing sky pass. New uniforms: `star_intensity`,
  `scenery_style` (0 none, 1 mountains, 2 skyline, 3 hills), `scenery_color`,
  `scenery_far_color`, `scenery_height`, `scenery_lights`. Helpers `mountain_profile()`
  (two-octave ridge noise on the unit azimuth circle, seamless behind the viewer) and
  `skyline_profile()` (periodic columns; hash-chosen tower heights, gaps, 7×96 window grid
  lit by `scenery_lights`). Mountain heights: 0.30 (dusk/day), 0.36 (alpine); hills 0.30
  (dawn) / 0.27 (overcast); skyline 0.40 (night) - tall enough to clear the ~15° perimeter
  walls of `tac_site_a` and read through the open lane of `long_lane_arena`.
- **Lighting composition:** `OTLWorldEnv.apply_backdrop(key)` sets the sky shader uniforms,
  `fog_light_color`, ambient colour/energy and `tonemap_exposure`.
  `OTLLightingRig.apply_backdrop(key)` adds the key/fill light colour + energy and re-applies
  fog as **arena profile density × backdrop `fog_scale`** (0.85–1.25). The sun direction
  (`SUN_DIR`) never changes, so shadows and lit geometry stay identical in every mood; only
  colour, energy and haze change. `apply_arena_profile()` now stores the map id and routes
  fog through the same `_apply_fog()`, so switching arena or backdrop never loses the other
  half (default 0.0022 fog density unchanged: dusk × 1.0).
- **UI + persistence:** Settings → Graphics now has a third column **Background**
  (`OptionButton`, labels from `OTLWorldEnv.BACKDROP_LABELS`). Selecting one saves
  `[graphics] background` in `user://settings.cfg`, updates the status line
  (`… · Background: Dusk`) and emits the existing `graphics_changed({preset, low_latency,
  background})` → `main._apply_graphics()` → live, no restart, no recompile
  (`world_env.apply_backdrop` only sets already-declared shader parameters). Unknown or
  missing keys fall back to `dusk`.
- `shader_prewarm.gd` mirrors the six new sky uniforms with the dusk values so the sky
  variant compiles during boot. `tests/arena_preview.gd` gained `--backdrop=<key>[,<key>]|all`
  (one screenshot + `PREVIEW` line per backdrop, file suffix `_<key>`).

### 12.3 Verification after section 12 `[MEASURED]`

- `gdparse`: 41 files, 0 failures. `tools/validate_content.py`: 31 passed, 0 failed - PASS.
  `tests/check_bridge_usage.py`: 36 checks, 74 references, 0 problems - PASS.
  `tools/size_gate.py`: BASE 26.83 MB / FULL 26.93 MB - PASS. (No Rust/bridge change.)
- `arena_preview.tscn --backdrop=all` on `long_lane_arena`, `tac_site_a`, `vertical_arena`
  and the fallback `default` arena: 18 screenshots, exit 0, zero `SHADER ERROR` lines;
  per-arena draw calls and primitive counts identical for all six backdrops
  (`long_lane_arena` 15 / 8938, `tac_site_a` 9 / 5420). Logs:
  `%TEMP%\opencode\backdrop_probe.log`, `backdrop_probe2.log`, `backdrop_probe3.log`.
- FPS neutrality, `long_lane_arena`, 1920×1055, 2.5 s each, back-to-back: dusk avg 188.2
  (1 % low 146.3), night 191.6 (144.7), overcast 189.3 (144.3) - the sky scenery costs
  nothing measurable; VRAM unchanged at 359.6 MB.
- Headless boot (`OTL_DB_PATH` temp DB, `--quit-after 120`): exit 0, zero errors,
  "Open Tactical Lab: shader warm-up finished".
- Windowed `runtime_smoke.tscn`: **73/76**, no `SCRIPT ERROR`. The three failures are the
  FPS thresholds only: `fps_avg_ge_240` (avg 110.8), `fps_1pct_low_ge_144` (93.2),
  `fps_window_sustained`. `draw_calls_max = 51`, `primitives_max = 11788`,
  half-window diagnostic 194.1 fps at 960×527. This run measured the **player's saved
  `[graphics] preset = "ultra", low_latency = true`** (125 % supersampling = 1.56× the
  pixels), which explains the lower avg than the 149–176 measured at Balanced in 11.6.
  `fps_avg_ge_240` / `fps_1pct_low_ge_144` remain **`[GAP]`** on this RTX 4050 Laptop.
- `ui_preview.tscn --screens=settings`: Graphics card renders as three columns (Quality
  preset / Latency / **Background** "Dusk — warm sun, mountain ranges") with the status
  line "Active: 125% supersampled (DLAA-like), 4× MSAA + FXAA, SSIL bounce light. · Low
  latency: on (VSync off) · Background: Dusk" (`%TEMP%\opencode\ui_bg\bg_settings_bottom.png`).
  The harness restored the player's `settings.cfg` afterwards (sections `[crosshair]`
  `[display]` `[targets]` `[audio]` `[data]` `[aim]` `[weapon]` `[graphics]`; no
  `background` key yet → dusk default until the player picks one).
- Exported binary `[GAP]` (export templates not installed); clippy `[GAP]`.

### 12.4 Open questions

- `godot/assets/textures/target_shell_albedo.jpg` is still unused and not deleted - awaiting
  confirmation before removing it.

---

## 13. v0.2.0-beta - final benchmark, real export & open-source release prep (2026-12-25)

Labels as in the header. All §13 numbers were produced on this machine in this sprint. The
player's saved `settings.cfg` (380 B, SHA-256 `7DC8005A…2730C95`) and `telemetry.db`
(81,920 B, SHA-256 prefix `E2020E1F22F5F4A9`, mtime 16:33:47) were guarded before every
benchmark/export run and verified byte-identical afterwards (the smoke harness rewrites
`settings.cfg` on restore, so its mtime moved to 17:25:45; content hash unchanged).
Every non-benchmark run used an isolated `OTL_DB_PATH` under `%TEMP%\opencode\`.

### 13.1 Version bump and gates `[FACT]` / `[MEASURED]`

- Version: `Cargo.toml` workspace `0.2.0` (Cargo.lock shows `sim_core 0.2.0` etc.),
  `godot/project.godot` `config/version="0.2.0-beta"`, `godot/ui/app_shell.gd`
  `VERSION_TEXT := "v0.2.0-beta"`. The stale `assert_eq!(v["version"], "0.1.0")` in
  `crates/gdext_bridge/src/runner_core.rs` `list_drills_json_matches_layout` was updated to
  `"0.2.0"`.
- `cargo +stable-x86_64-pc-windows-gnu build --release -p gdext_bridge` → rebuilt
  `godot/bin/gdext_bridge.dll` 15,094,784 B, 17:18:55; SHA-256 prefix `B662BEB14DE9A0BE`
  equals `target/release/gdext_bridge.dll`.
- `cargo test --workspace --release`: **107 passed / 0 failed** (31 gdext_bridge, 35 sim_core,
  16 input_cal, 17 telemetry, 2 + 6 in the remaining targets; 0 failed in every binary).
- Clippy: `input_cal`, `sim_core`, `telemetry` clean with `-D warnings`; `gdext_bridge` has
  2 non-fatal warnings (CI runs it without `-D warnings`).
- `tools/validate_content.py content`: 31 passed, 0 failed - PASS.
- `tests/check_bridge_usage.py`: 36 checks, 74 references, 0 problems - PASS.
- gdparse (gdtoolkit 4.8.0, local): **41 `.gd` files, 0 failures**.
- `tools/size_gate.py` (repo): BASE **26.86 MB** / FULL **26.96 MB** - PASS.
- `tools/size_gate.py --export dist/windows`: BASE **122.80 MB** / FULL **122.80 MB** - PASS.
- No throwaway probe files remain under `godot/`; 20 scratch `docs/*.log` files were moved
  to `docs/_archive/logs/` (not deleted); `.gitignore` now also ignores `*.uid`, `*.pck`,
  `*.log`.

### 13.2 Benchmark - methodology `[MEASURED]`

- Machine unchanged: RTX 4050 Laptop GPU (hybrid), D3D12 `12_0` Forward+, windowed
  1920×1055, Godot 4.8-stable, `runtime_smoke.tscn` 4 s FPS window.
- One cold-shader-cache run (`user://shader_cache`, 11 MB, moved aside and restored) and then
  **5 consecutive windowed runs** with the fresh-install default graphics written temporarily
  to `settings.cfg` (`[graphics] preset="balanced" low_latency=false`). The player's real
  `settings.cfg` was restored afterwards (hash above).
- FPS / frame percentiles come from the harness `SMOKE FPS` line; private and total working
  set and VRAM are process counters sampled externally by the throwaway benchmark script
  `%TEMP%\opencode\bench_v020.ps1`.
- Also re-measured at the player's saved **Ultra** preset (125 % supersampling): 109.2 avg
  earlier in the sprint, **193.1 avg** in the post-UX windowed dev smoke, and 186.7 / 186.4
  in the exported QA binary (next section).

| Run | avg FPS | p50 | 1 % low | worst | >8 ms frames | priv WS MB | total WS MB | static max MB | video max MB | texture max MB | ready / boot / total ms | smoke |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| cold cache | 194.2 | 204.3 | 88.7 | 70.7 | 19 | 586.3 | 724.4 | 112.3 | 515.8 | 319.1 | 3086 / 1860 / 4946 | 76 pass / 2 fail |
| run 1 | 184.7 | 191.5 | 153.1 | 127.4 | 0 | 523.0 | 655.2 | - | - | - | 1123 / 1848 / 2971 | 77 / 1 |
| run 2 | 182.3 | 189.5 | 132.8 | 126.8 | 0 | 522.2 | 663.7 | - | - | - | 1378 / 1301 / 2679 | 71 / 7 * |
| run 3 | 174.8 | 184.1 | 131.5 | 128.1 | 0 | 524.3 | 656.5 | - | - | - | 1688 / 1133 / 2821 | 76 / 2 |
| run 4 | 160.0 | 165.9 | 131.0 | 124.8 | 1 | 520.5 | 661.6 | - | - | - | 1154 / 1066 / 2220 | 76 / 2 |
| run 5 | 155.2 | 184.4 | 44.9 | 42.7 | 32 | 510.6 | 642.8 | - | - | - | 1131 / 1189 / 2320 | 76 / 2 |

\* Run 2's extra 5 failures were a harness flake: a single synthetic click frame on Drill #21.
Fixed in the same sprint by sending a 3-frame click (`_click_left(3)`); not a product bug.
The 2 recurring failures in every run are `fps_avg_ge_240` and `fps_1pct_low_ge_144`.
All runs: `draw_calls_max = 51`, `primitives_max = 11,696` (exported 11,788), zero
`SCRIPT ERROR` / `ERROR` / `SHADER ERROR` lines. Run 5's 1 % low (44.9) came from a single
32-frame hitch burst (p99 22.26 ms, max 23.44 ms); runs 1-4 held 1 % lows of 131.0-153.1.

### 13.3 Before vs after `[MEASURED]`

| Metric | v0.1.0-alpha baseline | v0.2.0-beta | Change |
| --- | --- | --- | --- |
| Avg FPS | 280.9 | 155.2-184.7 Balanced (5 runs); 186-193 Ultra | **-34 % to -45 %** vs baseline |
| 1 % low (min-max) | 109.1-197.9 | 44.9-153.1 Balanced | Run 5 hitch burst; 131-153 in runs 1-4 |
| p50 | - | 165.9-204.3 | |
| Draw calls (peak) | 312 | **51** | -84 % |
| Private working set | 697.3 MB | **510.6-524.3 MB** warm; 586.3 cold | -25 % warm (-16 % cold) |
| Total working set | - | 642.8-663.7 MB | closes under the 700 MB RAM budget |
| Static memory (in-engine) | - | 112.3 MB peak (dev build); 0.0 in release | release build does not expose static memory count |
| GPU VRAM | - | 515.8 MB peak (textures 319.1) in dev; 768-774 MB (textures 555) in exported QA | exported build reports ~+250 MB `[GAP]` (see 13.6) |
| Boot to hub | - | warm 1.07-1.69 s (cold 1.86 s); total incl. pre-warm 2.04-2.97 s warm / 4.95 s cold | passes `boot_under_3s` warm |
| Repo size | 26.9 MB | 26.86 MB base / 26.96 MB full | unchanged, PASS |
| Exported Windows folder | not built | **122.80 MiB** (128,764,345 B) | PASS vs 350 / 500 MB |

**Interpretation `[INF]`:** the FPS regression is the price of the fine-tuned visuals delivered
after v0.1.0-alpha (procedural PBR surface textures, 16× anisotropy, 4× MSAA + FXAA/TAA, SSIL
bounce light, 125 % supersampling on Ultra, six sky backdrops, AgX tonemapping) on a laptop
GPU. Nothing was reverted. The documented 240 / 144 FPS gates are **not met** and stay an
open `[GAP]`; Performance preset remains the escape hatch.

### 13.4 UX polish `[MEASURED]`

- **Settings → Reset to Defaults** (`settings_view.gd`): constants `CH_DEFAULT_*`,
  `DISPLAY_DEFAULT_ASPECT/FOV`, `TARGET_DEFAULT_OUTLINE`, `AUDIO_DEFAULTS`; `_load_settings()`
  starts from `_reset_state_to_defaults()` (missing keys = defaults); `_on_reset_defaults()`
  resets state → `_save_settings()` → `_sync_controls_to_state()` → refresh previews/status →
  emits `aim_changed`, `crosshair_changed`, `display_settings_changed`, `graphics_changed`
  once each. Verified: smoke `_test_settings_reset` passes; a throwaway three-process probe
  (deleted) saved custom values in process 1 (crosshair length 14, FOV 112, performance
  preset, low latency on, master 35), process 2 booted with them (14 / 112 / idx0 / 35 / true),
  clicked Reset (6 / 100 / idx1 / 80 / false) and process 3 booted with the defaults.
- **DPI calibrator mouse checklist** (`calibrator_view.gd`): `_input` rewritten - mouse motion is
  consumed only while `_dpi_capturing`; **Esc** stops capture and fills the counts, or (with a
  pass waiting) cancels the wizard `_on_dpi_cancel()`; **Space** (outside LineEdit focus)
  records/locks the pass `_on_dpi_record()`. Button labels are "Record pass (Space)" and
  "Cancel (Esc)"; the note explains the checklist and the retry banner states the 3 %
  vertical-drift limit (`DRIFT_LIMIT_PCT := 3.0`). Smoke: `cal_space_locks_pass`,
  `cal_record_btn_label`, `cal_esc_cancels_wizard`, `cal_drift_retry_panel` pass.
- **Play hub "Quick Warm-Up"** (`play_hub.gd`): primary amber toolbar button
  `_quick_warmup_btn` → `_on_gauntlet_pressed()` → `drill_selected` with
  `20_cold_start_diagnostic_gauntlet` and the active preset. Flagship Drill #21 Long-Range Tap
  Reset remains pinned first. Smoke: `hub_quick_warmup_button` passes
  (`text='Quick Warm-Up' active=true drill=20_cold_start_diagnostic_gauntlet`).
- **All-21-drills sweep** (`runtime_smoke.gd` `_test_all_drills_sweep`): loads every drill
  config from the bridge, starts it, verifies HUD binding, presses **R** (restart → `restarts`
  count increments), then **Esc** (abort back to hub), for all 21. Result: **21/21**, zero
  errors, no telemetry rows written (`sweep_no_rows_written` 2 → 2). The sweep also clicks the
  hub Quick Warm-Up button and checks it selects Drill #20.
- **Post-UX windowed dev smoke** (player's Ultra preset): 88 passed, 1 failed
  (`fps_avg_ge_240`, avg 193.1); sweep 21/21.

### 13.5 Real standalone export `[MEASURED]`

- `godot/export_presets.cfg`: `[preset.0]` **"Windows Desktop"** (x86_64, `embed_pck=false`,
  `export_path="../dist/windows/OpenTacticalLab.exe"`) and `[preset.1]` **"Linux"** (x86_64,
  `export_path="../dist/linux/OpenTacticalLab.x86_64"`). Both: `export_filter="all_resources"`,
  `exclude_filter="tests/*, *.uid, *.log, *.md"`, `script_export_mode=2`,
  `ssh_remote_deploy/enabled=false`. Godot's export plugin copies `gdext_bridge.dll` into the
  export root automatically.
- **Windows export** (`Godot_v4.8-stable_win64_console.exe --headless --path godot
  --export-release "Windows Desktop" dist/windows/OpenTacticalLab.exe`), exit 0:

  | File | Bytes | MiB |
  | --- | --- | --- |
  | `dist/windows/OpenTacticalLab.exe` | 104,544,768 | 99.70 |
  | `dist/windows/OpenTacticalLab.pck` | 9,044,044 | 8.63 |
  | `dist/windows/gdext_bridge.dll` | 15,094,784 | 14.40 |
  | `dist/windows/content/` (26 files) | 0.08 MB | 0.08 |
  | **Total** | **128,764,345** | **122.80** |

  `tools/size_gate.py --export dist/windows`: BASE 122.80 OK / FULL 122.80 OK - **PASS**
  (limit 350 / 500 MB). `--export DIR` is a new mode added to `size_gate.py` this sprint that
  measures every top-level entry of an exported folder (maps live inside the `.pck`, so
  maps = 0) and lists them in `--json`.
- **Release smoke boot:** `dist/windows/OpenTacticalLab.exe --headless --quit-after 400` →
  exit 0, `godot.log` has the Godot 4.8 header and "Open Tactical Lab: shader warm-up finished".
  Windowed `--quit-after 260` → exit 0, D3D12 `12_0` Forward+ on the RTX 4050, warm-up
  finished. The release template is the non-console wrapper: it prints nothing to stdout and
  logs to `%APPDATA%\Godot\app_userdata\Open Tactical Lab\logs\godot.log`. An isolated DB
  (`OTL_DB_PATH`) of 36,864 B was created, proving the DLL loads and writes telemetry in the
  exported layout.
- **Exported-binary QA:** the release template rejects scene-path overrides ("Scene path was
  specified on the command line, but this Godot binary was compiled without support for path
  overrides"), so a throwaway QA export was built into `%TEMP%\opencode\qa_export\` with
  `run/main_scene` temporarily `res://tests/runtime_smoke.tscn` and the tests no longer
  excluded (`project.godot` and `export_presets.cfg` were restored from backups right after
  the export). Running that exported `.exe` (windowed, at the player's Ultra preset):
  - cold first run: **86 passed / 3 failed** - `boot_under_3s` (boot 3504 ms on a cold release
    template; ready 935 ms), `fps_avg_ge_240` (186.7), `fps_1pct_low_ge_144` (143.9);
  - warm rerun: **87 passed / 2 failed** - only the two FPS gates (186.4 avg, p50 194.7,
    1 % low 143.6, worst 139.0, p99 6.96 ms, 0 frames > 8 ms); boot ready 1075 / boot_to_hub
    964 / total 2039 ms; `draw_calls_max = 51`, `primitives_max = 11,788`.
  - Passing inside the exported binary: content found, bridge (input_cal / runner / telemetry)
    initialised, drills list 21, Drill #01, #12 and #21 runs (shots, shots_json, one row
    persisted), calibrator three-pass, settings Reset-to-Defaults on-file defaults, 21/21
    sweep, hub Quick Warm-Up, smoke DB removed.
- **Linux export `[GAP]`:** the "Linux" preset is recognised and produced the template binary
  (75,827,976 B) and `.pck` (9,044,044 B), but the export exited 1 because
  `godot/bin/libgdext_bridge.so` does not exist on this Windows host (it is a Linux build
  artifact). `dist/linux` was removed. CI's `release-export` job builds the `.so` in the
  `build-gdext` matrix and exports on Ubuntu; that job has not run yet on GitHub Actions.
  Runtime behaviour on Linux is therefore unverified here.
- Stale hand-assembled `dist/base` removed; `dist/` holds only `windows/`.

### 13.6 Open-source release prep `[FACT]` (CI run pending `[GAP]`)

- `.github/workflows/ci.yml` rewritten (317 lines, no tabs), verified locally only as far as
  YAML structure / commands mirror local runs:
  triggers `push` (main + tags `v*`), `pull_request`, `workflow_dispatch`;
  `GODOT_VERSION: "4.8-stable"`, `GODOT_TEMPLATES_DIR: "4.8.stable"`; jobs:
  1. `rust-tests` - `cargo test --workspace`, clippy core crates `-D warnings`, clippy
     `gdext_bridge`, `python3 tools/validate_content.py content`.
  2. `gdparse` - `pip install gdtoolkit==4.8.0`, parses every `godot/**/*.gd` except `.godot`.
  3. `build-gdext` matrix - `windows-latest` → `gdext_bridge-windows-x64` (`.dll`),
     `ubuntu-latest` → `gdext_bridge-linux-x64` (`.so`), uploaded with
     `actions/upload-artifact@v4` (`if-no-files-found: error`).
  4. `godot-headless` (needs build-gdext) - `check_bridge_usage.py`, Linux bridge downloaded to
     `godot/bin`, Godot 4.8-stable Linux zip, `--headless --path godot --import`, headless
     `--quit` piped to `tee`, greps "Initialize godot-rust" and "shader warm-up finished",
     fails on `SCRIPT ERROR` / `^ERROR:`.
  5. `size-gate` (needs build-gdext) - assembles `dist/base` with repo + content + both bridge
     libs, `size_gate.py --dist dist`.
  6. `release-export` (needs build-gdext, rust-tests) - downloads both bridge libs into
     `godot/bin`, Godot 4.8-stable editor + `Godot_v4.8-stable_export_templates.tpz` unpacked
     into `~/.local/share/godot/export_templates/4.8.stable/`, `--import`, exports
     "Windows Desktop" and "Linux", copies `content/` beside each binary, asserts
     exe / pck / dll|so / content exist, runs `size_gate.py --export` on both, uploads
     `OpenTacticalLab-windows-x64` and `OpenTacticalLab-linux-x86_64`.
  - Not yet executed on GitHub Actions - `[GAP]` (first run happens on push/tag).
- `README.md`: status v0.2.0-beta, "What's new in v0.2.0-beta", player quick start,
  build-from-source quickstart (Rust **1.87+** - corrected from "1.80+", since
  `u64::is_multiple_of` needs 1.87; Godot 4.8-stable), release-export recipe with the templates
  URL, the `[MEASURED]` v0.1.0-alpha vs v0.2.0-beta table, CI job list, NVIDIA DLAA / Ray
  Reconstruction / Reflex `[GAP]` note, clean-room notice and MIT licence intact.
- `CONTRIBUTING.md`: rewritten around the **no-Rust workflow** - capability table (drill TOML,
  game preset, map, UI need no Rust), how to get the prebuilt bridge (`tools/setup.*` or the CI
  artifacts), how to add a drill TOML (including the "exactly 21 files" validator contract),
  a game preset row, a map/arena, UI conventions, and the full gate command list.
- `godot/ui/README.md` and `docs/brief_ui.md`: Quick Warm-Up button, calibrator keyboard
  checklist, Settings Reset to Defaults, version text v0.2.0-beta.
- `LICENSE`: MIT (unchanged, verified present). Clean-room notice in README (unchanged).
- Hygiene: no temp DB, scratch log or probe file inside the repo; `.gitignore` extended;
  `docs/*.log` archived to `docs/_archive/logs/` (20 files). The workspace is not a git
  repository here, so nothing was staged/committed; the working tree is ready for `git add -A`.

### 13.7 Remaining gaps `[GAP]`

1. **FPS gates not met** - `fps_avg_ge_240` (avg 155-195 vs 240) and `fps_1pct_low_ge_144`
   (1 % low 44.9-153.1) on RTX 4050 Laptop with the fine-tuned visuals; Performance preset is
   the fallback. Not a CI gate.
2. **Exported-build VRAM reporting** - the exported QA binary reports 768-774 MB video memory
   (textures 555 MB) vs 515.8 MB (textures 319.1 MB) in the dev run, and
   `static_memory_mb` reads 0.0 in the release template. Not investigated; `[GAP]`.
3. **Linux export / runtime** - preset configured, CI job written, but no `.so` or Linux host
   here: export exited 1 at the missing `godot/bin/libgdext_bridge.so`; `dist/linux` not
   produced; Linux runtime unverified.
4. **CI workflow not executed on GitHub Actions** - written and syntax-checked only.
5. **Cold boot on the exported release template** - first run boot 3504 ms (over 3 s once);
   warm 964-1301 ms. `boot_under_3s` fails on the very first cold launch.
6. **NVIDIA DLAA / Ray Reconstruction / Reflex** - unavailable in Godot 4.8; native
   equivalents shipped (TAA + 125 % supersampling, SSIL, VSync-off).
7. **1 % low hitch burst** - run 5 of the benchmark had one 32-frame burst (1 % low 44.9);
   not reproduced in runs 1-4 or in the exported build (143.6-143.9, 0 frames > 8 ms).
8. **`target_shell_albedo.jpg`** (537,937 B, unused) still not deleted - awaiting OK.
9. No automated third-party licence report in CI; no git commit/tag was created (no repo).

### 13.8 Verdict

**GO to tag `v0.2.0-beta`** as the first beta with a real Windows x64 standalone export -
with gaps 1-9 documented above and the FPS gates explicitly disclosed as not met. Every hard
gate that runs locally passes: 107 Rust tests, gdparse 41/41, content 31/31, bridge guard
36/36, size gate PASS on both repo and real export, 21/21 drill sweep, exported-binary QA
87/2 (only the FPS gates), telemetry write/persist in the exported layout.

---

## 14. v0.3.0-beta — "Open Tactical Lab v0.3.0 — Valorant/CS2 Focus, ML Sensitivity Optimizer & Interactive UX" (2026-12-25)

Built on the verified v0.2.0-beta tree. Hard constraint honoured throughout: **no live game
hooking, memory reading, DLL injection or process overlay for any game** - the sensitivity
optimizer learns only from this trainer's own `telemetry.db` and exports a value + copy-paste
config text to the clipboard (Vanguard / VAC / EAC safe by construction).

### 14.1 What shipped `[FACT]`

- **`crates/sens_ml`** (new workspace crate, 18 tests, model id `ridge-ewma-v1`): EWMA feature
  buckets (micro < 3°, mid, wide ≥ 15° overshoot), linear regression of aim score on sensitivity,
  A/B posterior; `MAX_DELTA_PCT = 12.0`, `MIN_SESSIONS = 3`, `MIN_SHOTS = 12`,
  `EWMA_DECAY = 0.85`, window 12 sessions; confidence = 0.42 data + 0.24 shots/150 + 0.20
  agreement + 0.14 strength; 25-point predicted-score curve (±18 %), 12-bin overshoot histogram
  (−3°..+3°). A/B verdict becomes active at ≥ 3 comparisons.
- **`crates/telemetry`** schema v2: `shots.overshoot_deg`, `shots.flick_deg`,
  `sessions.sens_cm360` (older DBs migrate in place); `recommend.rs` title table covers 28
  drills.
- **`crates/sim_core`**: 7 new archetypes (#22–#28) with `games` + `difficulty` metadata;
  `content/drills/22…28_*.toml`.
- **`crates/gdext_bridge`**: `list_drills` now emits `games`, `difficulty` and version
  `0.3.0`; `log_session` takes `sens_cm360` + optional `overshoot_deg` / `flick_deg`;
  new `TelemetryNode.sens_report(request_json)`.
- **UI (`godot/`)**: Play hub game-focus pills (All / VALORANT / CS2) + ML optimizer hero card;
  `OTLSensOptimizerView` + `OTLSensRequest` (optimizer screen: per-game outputs with Copy /
  Apply, predicted-score curve, overshoot histogram, session history, reasons list, blind A/B
  loop persisted in `[sens_ab]`); Analytics shot scatter plot + sensitivity recommendation card
  (`aim_change_requested`); HUD rhythm cues (strafe-gate pop/ring, clean-reset ring, combo pop;
  rising edges only); new widgets `OTLDrillPreview`, `OTLScatterPlot`, `OTLSensCurvePlot`,
  `OTLBiasHistogram`, `OTLSensHistoryPlot`; `vector_icon` `spark`; nav rail gains
  **Optimizer**; `VERSION_TEXT = "v0.3.0-beta"`; `main.gd` blind A/B override wiring.
- **Content**: 28 drills, each with `games = [...]` (non-empty, ids `valorant` / `cs2` only as
  data) and `difficulty` (`warmup` / `competitive` / `pro`).
- **Version**: root `Cargo.toml` 0.3.0, `godot/project.godot` 0.3.0-beta, bridge
  `list_drills` version 0.3.0 (test asserts it).

### 14.2 Clean-room rename of Drill #24 `[FACT]`

- `24_operator_awp_flick_rezoom.toml` → `24_bolt_sniper_flick_rezoom.toml`; id
  `bolt_sniper_flick_rezoom`, archetype `BoltSniperFlickRezoom`, title "Bolt-Sniper Flick &
  Re-Zoom". Updated in `crates/sim_core/src/traits.rs`, `crates/sim_core/src/engine.rs`,
  `crates/sim_core/tests/drills.rs`, `crates/telemetry/src/recommend.rs` and
  `tools/validate_content.py` (ARCHETYPES[24]).
- Summaries / notes / tags of drills 22–28 no longer mention game ids or commercial weapon
  names; extraction placeholders (`notes = "1.1"`) replaced with real text.
- Remaining game-id mentions are data rows only (`games = [...]` in drill TOMLs,
  `content/games.toml`, docs). Pre-existing: `content/games.toml` scope labels and the
  negative test `db.weapon("awp").is_err()` in `crates/input_cal` were left as they were.
- Because the rename touched `sim_core` / `telemetry`, `cargo test --workspace --release` was
  re-run afterwards (129/129) and `gdext_bridge.dll` rebuilt.

### 14.3 Performance — Balanced preset, keeping the look `[MEASURED]`

v0.2.0-beta "Balanced" ran native scale + 4× MSAA + FXAA. Candidate configs (native scale,
SSIL off in all three; GPU verified idle before each run; same harness, drill 21, 4 s window):

| Balanced candidate (native) | Runs | Avg FPS | p50 | 1 % low | Worst frame | Frames > 8 ms |
| --- | --- | --- | --- | --- | --- | --- |
| Before: 4× MSAA + FXAA (v0.2.0 default) | 1 | 177.3 | 181.2 | 137.2 | 133.9 | 0 |
| **Chosen: 2× MSAA only** | **5** | **187.0–218.8 (mean 201.7)** | 187.2–220.7 | **166.9–198.3 (mean 182.7)** | 133.4–192.7 | **0 in all 5** (max frame 5.19–7.50 ms) |
| B: MSAA off + FXAA | 1 | 209.5 | 211.6 | 154.2 | 136.4 | 0 (max 7.33 ms) |
| C: MSAA off + TAA | 1 | 194.5 | 195.4 | 180.6 | 157.1 | 0 (max 6.37 ms) |

- Per-run avg for the chosen config: 214.9, 197.5, 187.0, 190.5, 218.8; 1 % low: 198.3, 187.9,
  179.0, 181.2, 166.9.
- Decision: **Balanced = native + 2× MSAA, no FXAA, no TAA, no SSIL** (`GFX_PRESETS["balanced"]`
  = `{"scale": 1.0, "msaa": "2x", "fxaa": false, "taa": false, "ssil": false}`). It is the only
  candidate that raised both average and 1 % low clearly while staying crisp (MSAA is real
  geometry AA; FXAA/TAA are post-process). Settings labels/descriptions updated to match.
- **Ultra is untouched** (`{"scale": 1.25, "msaa": "4x", "fxaa": true, "taa": false, "ssil": true}`);
  Quality and Performance unchanged. PBR textures, lighting, SSAO, glow, sky and targets are
  unchanged on every preset.
- Cold-shader-cache run with the chosen config (shader cache moved aside, restored after):
  avg 205.1 / 1 % low 187.9 / worst 161.6 / max 6.19 ms / 0 frames > 8 ms; boot_to_hub 1600 ms,
  total to hub 4372 ms.
- **Smoke gates**: `fps_1pct_low_ge_144` now PASSES (166.9–198.3). `fps_avg_ge_240` still
  fails (187–219 vs 240) → final windowed smoke is **107 of 108 passed**, the only failure being
  that avg gate. This is the same open `[GAP]` as v0.2.0, narrowed.
- **Invalid runs (discarded, not reported as results):** another project on this machine ran
  GPU-heavy jobs throughout the sprint (pid 8332 `lumina` `pack_qwen4_hivq` until 18:52:52,
  pid 9732 / 11552 `lumina.probes.p20_fix prefill_hivq` from 18:58:39). Experiment A's first
  attempt (avg 54.8) and the benchmark series' warm runs 1–5 (avg 165.0 / 164.2 / 124.6 / 108.6
  / 107.7; 1 % low 53.3 / 134.3 / 44.2 / 44.1 / 44.0; 54–99 frames > 8 ms) were taken while the
  GPU was at 100 %, 5.3 GB, 86 °C under those jobs. None of those processes were killed or
  touched. All numbers in the table above were taken with `nvidia-smi` idle (0–5 %,
  ≤ 0.9 GB) before and after each run.
- **Harness hardening:** under that foreign GPU load two synthetic-input checks flaked with
  `dyaw = 0.0000` (the injected `InputEventMouseMotion` was evidently delivered more than the
  fixed 3 frames the harness waited: `aim_profile_drives_camera` on the cold run,
  `ab_round_uses_override_dpc` on bench run 4). `godot/tests/runtime_smoke.gd` now polls the
  snapshot for up to 20 frames after sending mouse motion (`_mouse_motion_until`) instead of a
  fixed wait; the drill, the aim model and the bridge are unchanged by this.

### 14.4 Verification gates `[MEASURED]`

| Gate | Result |
| --- | --- |
| `cargo test --workspace --release` (after the #24 rename) | **129 passed / 0 failed** - gdext_bridge 32, input_cal 35, sens_ml 18, sim_core 16 + 18, telemetry 4 + 6 |
| `py -3 tools/validate_content.py content` | **38 passed / 0 failed** (28 drills, games/difficulty metadata, schemas) |
| `py -3 tests/check_bridge_usage.py` | **37 checks, 0 problems** - 110 bridge call sites across 36 manifest methods, 91 literal `res://` references |
| gdparse (gdtoolkit) over `godot/**/*.gd` | **48 files, 0 failures** |
| Windowed `runtime_smoke.tscn`, clean runs (18:53–18:57 and 19:06:38–19:07:04) | **107 / 108 passed**, only `fps_avg_ge_240`; best avg 218.8, 1 % low 166.9–198.3; `quiet_1` (19:06:38–19:07:04, hardened harness): avg 197.7 / p50 198.8 / 1 % low 150.4 / worst 129.8 / max 7.71 ms / 0 frames > 8 ms, **107/108**, all input checks PASS (`aim_profile_drives_camera`, `aim_profile_drives_pitch`, `ab_round_uses_override_dpc`, `sens_report_delta_capped`); 28/28 drill sweep, metadata, optimizer, A/B, apply, hub pills/hero, scatter, rhythm checks all PASS |
| Discarded runs (not results) | Benchmark warm runs 1–5 at 18:58–19:01 (foreign GPU jobs, see 14.3); `smoke_v030_loadcheck_1.log` at 19:06:58–19:07:24, which overlapped `quiet_1` for ~6 s: two instances raced on `user://settings.cfg` and `user://smoke_telemetry.db`, producing false `aim_profile_drives_pitch` (`dpitch=0.0110`) and `sens_report_delta_capped` (`delta_pct=0.000`) failures on a settings file that was mid-reset by the other instance. Both checks PASS in every non-overlapping run. |
| User `settings.cfg` and real `telemetry.db` | The overlap left `settings.cfg` at a mid-run hash (`1A95BA61…`); restored from the pre-sprint backup to the original SHA-256 `7DC8005A…30C95` (380 B), hash re-verified after the export and the exported QA. Real `telemetry.db` never touched by the harness: 81,920 B, SHA-256 `E2020E1F22F5F4A9…`, mtime 16:33:47 throughout. |
| `gdext_bridge.dll` | rebuilt 0.3.0: 15,283,200 B, SHA-256 `89357A61E4258A67…`, copied to `godot/bin` |
| `py -3 tools/size_gate.py` (repo) | **PASS** – 27.19 MB base / 27.29 MB full (`godot/` 27.10 MB without maps, `content/` 0.09 MB, `godot/maps/` 0.10 MB) |
| `py -3 tools/size_gate.py --export dist/windows` | **PASS** – 123.08 MB base / full (limit 350 / 500 MB) |
| Exported-binary QA (release template, windowed) | **108 / 108 passed, 0 failed** – see 14.5 |

### 14.5 Export and exported-binary QA `[MEASURED]`

- **Release export:** `godot --headless --path godot --export-release "Windows Desktop"
  "../dist/windows/OpenTacticalLab.exe"` exited 0 (19:09:45–19:09:49). `dist/windows/`:
  `OpenTacticalLab.exe` 104,544,768 B (99.70 MiB, release template unchanged), `OpenTacticalLab.pck`
  9,131,040 B (8.71 MiB, tests excluded), `gdext_bridge.dll` 15,283,200 B (14.58 MiB),
  `content/` 0.09 MB (33 files, 28 drills). Total **123.08 MiB** (129,055,551 B, 36 files) vs
  122.80 MiB in v0.2.0-beta; size gate PASS.
- **Exported QA:** a throwaway QA export was built into `%TEMP%\opencode\qa_export\v030\`
  with `run/main_scene` temporarily `res://tests/runtime_smoke.tscn` and the tests no longer
  excluded; `godot/project.godot` and `godot/export_presets.cfg` were restored right after and
  their SHA-256 prefixes verified identical (`3CD61CE35095BFF7` / `D34FD288DE51AE0A`). First
  attempt failed with "Invalid export preset name" because PowerShell 5.1 `Set-Content -Encoding
  UTF8` wrote a BOM; re-done with BOM-less UTF-8 (the real release export above was unaffected).
- Running that QA `.exe` windowed at the user's saved preset (19:10, GPU idle):
  - **108 passed / 0 failed**; avg **257.7** FPS, p50 258.3, 1 % low **230.8**, worst 209.0,
    p99 4.33 ms, max frame 4.78 ms, **0 frames > 8 ms**; `draw_calls_max = 51`, `primitives_max =
    11,680`, window 1920×1055.
  - Boot ready 1648 ms, boot_to_hub 2697 ms, total to hub 4345 ms; hub VRAM 800.6 MB (textures
    554.3, buffer 47.1); `static_memory_mb` reports 0.0 in the exported build (process static
    memory is not readable there; it was also not reported in v0.2.0's exported QA).
  - Content found, bridge loaded, 28-drill sweep, optimizer/A-B/apply, hub pills/hero, scatter,
    rhythm checks, calibrator and telemetry write/persist all PASS inside the exported binary.
  - User `settings.cfg` (`7DC8005A…`) and `telemetry.db` (`E2020E1F22F5F4A9…`, 81,920 B)
    unchanged before/after; no `smoke_telemetry.db*` left behind.
- **Note on the 240 FPS gate:** the exported release template on the saved Ultra preset clears
  it (257.7 avg / 230.8 1 % low), while the dev binary with the editor instrumentation on
  Balanced measured 187–219 avg. The smoke gate in the dev harness therefore still reports
  `fps_avg_ge_240` as failed; on the shipped binary and the user's preset it passes.

### 14.6 Remaining gaps `[GAP]`

1. **`fps_avg_ge_240` in the dev harness on Balanced** – 187–219 avg; the 1 %-low gate passes.
   The exported release binary at the saved preset measured 257.7 avg / 230.8 1 % low, 0 frames
   > 8 ms.
2. **Private/total working set for v0.3.0** – only one sampled run (`quiet_1`: 542.7 MB private
   / 675.2 MB total), which overlapped ~6 s with the start of a second instance; not a clean
   five-run series like v0.2.0's 510.6–524.3 MB.
3. **Linux export and runtime** unverified (no `.so` / Linux host); CI workflow still has not
   run on GitHub Actions.
4. **NVIDIA DLAA / Ray Reconstruction / Reflex** unavailable in Godot 4.8 (native equivalents
   ship); unchanged from v0.2.0.
5. **Exported-build memory reporting** – VRAM is reported (800.6 MB, matching the Ultra preset
   in dev); `static_memory_mb` reports 0.0 in the exported template. The v0.2.0 "exported
   reports ~+250 MB VRAM" puzzle is explained as the Ultra-vs-Balanced preset difference
   `[INF]`.
6. **Concurrent GPU jobs from another project on this machine** – `lumina` jobs ran 18:58–19:06
   and produced the discarded runs listed in 14.3; none of those processes were killed or
   touched. Future benchmark sessions should check `nvidia-smi` first.
7. **Harness `settings.cfg` handling** – the smoke harness resets and restores
   `user://settings.cfg` in place, so two smoke instances must never run concurrently
   (documented here; a per-run user-data isolation was not added).
8. **`godot/assets/textures/target_shell_albedo.jpg`** (537,937 B, unused) still awaits the
   owner's OK to delete.
9. Pre-existing `content/games.toml` scope labels ("AWP / SSG") and the `awp` negative test in
   `crates/input_cal` were left as-is; no automated third-party licence report in CI; no git
   commit/tag (not a git repo).

### 14.7 Verdict

**GO to tag `v0.3.0-beta`** – with gaps 1–9 documented above and the dev-harness
`fps_avg_ge_240` gate explicitly disclosed as not met (the exported release binary at the saved
preset measured 257.7 avg / 230.8 1 % low with 108/108 checks). Every hard gate that runs
locally passes: 129 Rust tests, gdparse 48/48, content 38/38, bridge guard 37/37, size gate PASS
on both repo and real export, 28/28 drill sweep, dev windowed smoke 107/108 (only
`fps_avg_ge_240`), exported-binary QA 108/108, telemetry write/persist in the exported layout,
user `settings.cfg` and `telemetry.db` verified unchanged at the end.


## 15. v0.4.0-beta — "Open Tactical Lab v0.4.0 — No-Reload Flow, Full Weapon Recoil Library & Shotgun Suite" (2026-12-26)

Built on the verified v0.3.0-beta tree. Hard constraint honoured throughout: **no live game
hooking, memory reading, DLL injection or process overlay for any game.**

> **Brief note:** the v0.4.0 brief arrived truncated in the middle of §4 (the section that
> introduces the recoil ghost overlay). Items 1-4 of the brief (bottomless magazines, recoil
> library, shotgun suite, drills #29-#32) and the searchable picker were implemented as
> written; the recoil ghost overlay and anything after the cut are an interpretation
> (toggleable trace overlay, key **G**, persisted `[hud] recoil_ghost`, Settings checkbox).

### 15.1 What shipped `[FACT]`

- **`crates/sim_core`**: weapon schema **v2** (`WEAPON_SCHEMA_VERSION = 2`) - all new fields
  defaulted so schema-1 files load unchanged: `game_ref`, `archetype`, `recoil_model`
  (`legacy` | `fixed_pattern` | `seeded_sway`), `recoil_scale`, `spray` (Mode A
  `[yaw_deg, pitch_deg]` rows), `[weapons.sway]` (`SwaySpec`: `seed, climb_pitch,
  climb_shots, sustain_pitch, sway_yaw, sway_frequency, flip_after_shots, flip_jitter,
  shots`), `[weapons.ads]` (`zoom, fire_rate_multiplier, recoil_multiplier,
  spread_multiplier`, all default 1.0), `[weapons.falloff]` (`start_m, end_m,
  min_multiplier`), `[weapons.pellets]` (`count` 2..=32, `cone_deg, center_bias,
  headshot_multiplier, damage_multiplier`), `[weapons.alt_fire]` (`kind = "blast"`:
  `pellets, cone_deg, damage_multiplier, center_bias` | `kind = "burst"`: `rounds,
  pellets, cone_deg, damage_multiplier, interval_s`), `[weapons.rpm_ramp]` (`start_rpm,
  end_rpm, ramp_shots`) and `crouching_spread_multiplier`. `build_weapon_pattern(w)` feeds
  every model. 4 new archetypes (#29-#32). Bottomless magazines by default
  (`realistic_mag_cap = false`): firing never spends ammo, reloads never start; opt-in
  realistic cap restores magazine/reserve/reload.
- **`crates/gdext_bridge`**: `SNAPSHOT_LEN = 46` (`s[43] mag_cap` 0 = bottomless,
  `s[44] pellets_last`, `s[45] pellet_hits_last`); `BTN_WEAPON_ALT = 32` (alt-fire);
  `list_weapons_json` adds `game_ref, archetype, recoil_model, ads, falloff, pellets,
  alt_fire, rpm_ramp` (66 weapons, optional sections serialize as `null`); new
  `DrillRunnerNode.set_realistic_mag_cap(enabled: bool) -> void`; `list_drills` version
  `0.4.0` and 32 drills; `contract.rs` and `godot/bridge_api.txt` updated together.
- **Content**: `content/weapons.toml` 66 weapons (3,711 lines) and drills
  `29_close_quarters_pellet_snap.toml`, `30_tight_angle_ambush_punish.toml`,
  `31_multi_entry_choke_hold.toml`, `32_vertical_drop_shotgun_duel.toml`.
- **UI (`godot/`)**: Settings **HUD & Firing** card (`_build_hud_section`) with
  `_realistic_mag_check` ("Realistic magazine caps & reloads") and `_recoil_ghost_check`
  ("Recoil ghost trace"); state `_hud_realistic_mag_cap` / `_hud_recoil_ghost` (default
  `false`); signal `hud_settings_changed(cfg)` (relayed by `app_shell.gd` to
  `main.gd`); persisted as `[hud] realistic_mag_cap` / `[hud] recoil_ghost` (absent keys
  read as `false`). `main.gd`: `BTN_WEAPON_ALT := 32` (key **F** unless editing cover),
  key **B** toggles the picker (`_picker_key` routes all keys while it is open; Enter
  applies + equips), key **G** toggles the ghost (`_toggle_recoil_ghost` persists and syncs
  Settings), live apply via `runner.set_realistic_mag_cap` and `hud.set_recoil_ghost`.
  `hud.gd`: 46-float snapshot (silent guard `s.size() < 46`), bottomless HUD
  (`BOTTOMLESS · N RPM`, `RESET READY` / `RECOIL RESET n%` always visible) vs realistic
  (`ammo / reserve`), pellet readout `_pellet_text` "%d/%d pellets — %s dmg" (700 ms),
  `_draw_bottomless_rhythm`, `_draw_pellet_readout`, `_draw_recoil_ghost`,
  `_draw_weapon_picker_overlay`, picker API (`toggle/open/close_weapon_picker,
  weapon_picker_selected, weapon_picker_key -> 0 keep / 1 apply / 2 closed,
  is_weapon_picker_open, set/toggle_recoil_ghost, recoil_ghost_enabled`), weapon-bar hint
  "Wheel · switch · B search". `play_hub.gd`: `_weapon_option` replaced by
  `_weapon_search` (LineEdit) + `_weapon_list` (ItemList), `_refresh_weapon_list`
  (substring filter over name/id/class/archetype/fire_mode, a "Drill default" row first,
  reselect of the saved weapon, tooltip "%d of %d weapons shown…"). `app_shell.gd`
  `VERSION_TEXT := "v0.4.0-beta"`, `godot/project.godot` `config/version="0.4.0-beta"`,
  `[workspace.package] version = "0.4.0"`.
- **Harness (`godot/tests/runtime_smoke.gd`)**: 32 drills expected in `drills_listed` /
  `drills_metadata`, sweep renamed `sweep_all_32_drills`, `_test_v040_features()` with 14
  checks (below), `_test_settings_reset` extended with the `hud` signal (exactly 1 emission
  after reset), non-default `[hud]` values before `_save_settings`, and `false` defaults
  in the persisted file, reloaded state and the two CheckButtons.

### 15.2 Content: 66 weapons and drills #29-#32 `[FACT]`

Weapons (`content/weapons.toml`, counted from the file): 66 `[[weapons]]` rows - 19 `legacy`
(`game_ref = "otl_original"`), 17 `fixed_pattern`, 30 `seeded_sway`; `game_ref`: `cs2`
29, `valorant` 18, `otl_original` 19; 7 `[weapons.pellets]` (6 `class = "shotgun"` plus
`vl_pistol_shorty`), 5 `[weapons.alt_fire]` (3 `blast`, 2 `burst`), 2
`[weapons.rpm_ramp]`, 30 `[weapons.falloff]`, 47 `[weapons.ads]`, 30 `[weapons.sway]`.
Names and ids are descriptive clean-room labels; `game_ref` values stay data tags.

| # | File | Title | Archetype | Map | Weapon | Difficulty | Axis | Extras verified |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 29 | `29_close_quarters_pellet_snap.toml` (2,040 B) | Close-Quarters Pellet Snap | `close_quarters_pellet_snap` | `cqb_duel_box` | `cs_shotgun_pump` | competitive | accuracy | `target_hp = 90.0`, 4 presets |
| 30 | `30_tight_angle_ambush_punish.toml` (2,062 B) | Tight-Angle Ambush & Punish | `tight_angle_ambush_punish` | `tac_site_a` | `cs_shotgun_compact` | pro | reaction | `target_hp = 90.0`, 4 presets |
| 31 | `31_multi_entry_choke_hold.toml` (2,060 B) | Multi-Entry Choke Hold | `multi_entry_choke_hold` | `tac_site_a` | `vl_shotgun_auto` | competitive | switching | `target_hp = 90.0`, 4 presets |
| 32 | `32_vertical_drop_shotgun_duel.toml` (2,076 B) | Vertical / Drop-Shot Shotgun Duel | `vertical_drop_shotgun_duel` | `vertical_arena` | `vl_shotgun_pump` | pro | movement | `target_hp = 90.0`, 4 presets |

All four: `schema_version = 1`, `games = ["valorant", "cs2"]`, `flagship = false`,
`mod_required = ""`, `duration_s = 60.0`. Content validator: 42 passed / 0 failed.

### 15.3 Bugs found and fixed during verification `[FACT]`

1. **`hud.gd` parse error (dev smoke run 1, 15 failures).** `hud.gd` referenced
   `IDX_RECOIL_PITCH_DEG` / `IDX_RECOIL_YAW_DEG` without declaring them; gdparse is
   syntax-only and had passed 48/48. The Godot runtime error was "Identifier ... not declared
   in the current scope" → the HUD script failed to load (cascading into `d01_*`, `d12_*`,
   `d21_*`, `ab_*` failures). Fix: added `const IDX_RECOIL_PITCH_DEG := 25` and
   `const IDX_RECOIL_YAW_DEG := 26` (confirmed against `runner_core.rs` `s[25]/s[26]` and
   `docs/bridge_layout.md`). Verification now also runs
   `godot --headless --path godot --check-only --script res://<file>.gd` on every changed
   script (all six exit 0, no SCRIPT ERROR / Parse Error output).
2. **`LineEdit.set_text_no_signal` does not exist in Godot 4.8 (dev smoke run 2).**
   `play_hub.gd` called it in `_refresh_loadout` / `set_weapon_selection`; the runtime
   error aborted the hub refresh. Fix: `_weapon_search.text = ""` (2 places; `rg` finds none
   left).
3. **Smoke check ran #29 with the saved loadout override (run 2).** Drill #29 configured
   `cs_shotgun_pump` but `v040_d29_pellet_readout` observed `pellets_last = 1` (the owner's
   saved `[weapon] id = "pistol_service"` override applies to every drill). Fix: the test
   clears the override (`_on_weapon_changed("")`) before starting #29 and restores the saved
   override afterwards (it still ends on `FAD4C119…` after every run).

### 15.4 Verification gates `[MEASURED]`

| Gate | Result |
| --- | --- |
| `cargo +stable-x86_64-pc-windows-gnu test --workspace --release` | **143 passed / 0 failed** - gdext_bridge 34, input_cal 35, sens_ml 18, sim_core 22 + 24, telemetry 4 + 6 (plus three empty doc-test suites) |
| `py -3 tools/validate_content.py content` | **42 passed / 0 failed** |
| `py -3 tests/check_bridge_usage.py` | **RESULT PASS - 38 check(s), 0 problems**; manifest 3 classes / 45 methods, 119 bridge call sites across 37 manifest methods, 91 literal `res://` references |
| gdparse (gdtoolkit 4.8.0) over `godot/**/*.gd` | **48 files, 0 failures** |
| `godot --check-only` (six changed scripts) | `ui/hud.gd`, `main.gd`, `ui/app_shell.gd`, `ui/views/settings_view.gd`, `ui/views/play_hub.gd`, `tests/runtime_smoke.gd` - all clean |
| `py -3 tools/size_gate.py` (repo) | **PASS** - 27.44 MB base / 27.54 MB full (limit 350 / 500 MB) |
| `py -3 tools/size_gate.py --export dist/windows` | **PASS** - 123.31 MB base / full |
| `gdext_bridge.dll` | rebuilt 0.4.0: 15,440,896 B, SHA-256 `CD0FD6AF12D9B7A5…`, identical in `godot/bin/` and `dist/windows/` |
| `godot/project.godot` / `godot/export_presets.cfg` | `84452E56C70D342B…` / `D34FD288DE51AE0A…` before and after the QA export |

### 15.5 Smoke runs `[MEASURED]`

All runs used `OTL_DB_PATH=user://smoke_telemetry.db` (the harness asserts it), single instance,
windowed, 1920×1055. `EXIT` = failed-check count.

| Run | Log | Result | Failures |
| --- | --- | --- | --- |
| dev 1 | `smoke_v040.log` | 84 passed / **15 failed** | `hud.gd` parse error (IDX_RECOIL_* undeclared) → cascading HUD/drill/A-B failures; `fps_avg_ge_240` 126.6, `fps_window_sustained` 4008 ms / 443 frames |
| dev 2 | `smoke_v040b.log` | 118 passed / **4 failed** | `v040_d29_pellet_readout` (saved override, `pellets_last=1`); `fps_avg_ge_240` 81.3, `fps_1pct_low_ge_144` 74.8, `fps_window_sustained` 4000 ms / 324 frames; 6 SCRIPT ERRORs from `set_text_no_signal` |
| **dev 3 (final)** | `smoke_v040c.log` | **119 passed / 3 failed** | `fps_avg_ge_240` avg 126.6, `fps_1pct_low_ge_144` 68.0, `fps_window_sustained` 4004 ms / 506 frames; p50 144 FPS; half-window diagnostic 206 FPS; **0 script errors** |
| QA export, cold (1st launch) | `qa_v040_stdout.log` | 118 passed / **4 failed** | `boot_under_3s` `boot_ms=6186`; `fps_avg_ge_240` avg 120.1 (p50 137.8), `fps_1pct_low_ge_144` 55.8 (worst 42.3, max frame 23.62 ms, 135 frames > 8 ms), `fps_window_sustained` 4005 ms / 480 frames; half-window diagnostic 298.9 FPS; draw calls max 60, primitives max 12,484; 0 script errors |
| **QA export, warm (2nd launch)** | `qa_v040_stdout2.log` | **119 passed / 3 failed** | `fps_avg_ge_240` avg 124.4, `fps_1pct_low_ge_144` 48.4, `fps_window_sustained` 4001 ms / 497 frames; half-window diagnostic 424.4 FPS; `boot_to_hub_ms=1479` (ready_at 1997, total 3476); 0 script errors |

**v0.4.0 checks (all PASS in dev 3 and both QA export runs):** `v040_d01_active`,
`v040_snapshot_46`, `v040_bottomless_hud_default` (`mag_cap=0.0 ammo=15.0
lbl_ammo='BOTTOMLESS · 400 RPM' lbl_reloading='RESET READY' visible=true`),
`v040_bottomless_no_ammo_spend` (shots=1, ammo 15.0 → 15.0, reloading=0.0),
`v040_picker_opens_on_b` (open=true, catalogue=66, matches=66),
`v040_picker_esc_closes_keeps_drill`, `v040_picker_filter_type_backspace_down` (typed
'shotgun' → 7 matches → Backspace 'shotgu' → Down → highlight 1 → picked
`cs_shotgun_semi`), `v040_picker_enter_equips_weapon` (meta.weapon=cs_shotgun_semi, open=false,
drill still active), `v040_g_toggles_recoil_ghost` / `..._off` (persisted `[hud]
recoil_ghost` true → false and the Settings CheckButton synced), `v040_realistic_cap_toggle_on`
(check=true, `mag_cap=15.0`, ammo '`15 / 60`', persisted), `..._off` (`mag_cap=0.0`,
'BOTTOMLESS · 400 RPM', persisted false), `v040_d29_pellet_readout`
(drill=29_close_quarters_pellet_snap, weapon=cs_shotgun_pump, pellets_last=8, pellet_text
'0/8 pellets — 0 dmg'), `v040_no_rows_written` (telemetry rows 2 → 2, screen=hub). Also
`sweep_all_32_drills` 32/32, `settings_reset_state_defaults ... hud=false/false`,
`settings_reset_widgets_synced` mag=false ghost=false, and `hud` signal emitted once.

**GPU contention during every run `[GAP]`:** `nvidia-smi` before/after the runs showed
40-71 % GPU utilisation and ~5.0-5.1 GB / 6.1 GB VRAM used by a foreign workload (first a
non-Godot `python.exe` PID 4048, later PID 13716; NVIDIA App overlay CEF processes also
present). None of those processes were killed or touched. The harness's own half-window
diagnostic (960×527) reached 206.0 / 298.9 / 424.4 FPS in the same runs whose full-window
average was 120-127 FPS, i.e. the renderer scales and the shared GPU is the limit - but a
clean-GPU FPS measurement of v0.4.0 has **not** been taken. v0.3.0's clean exported QA on the
same preset measured 257.7 avg / 230.8 1 %-low.

### 15.6 Export and exported-binary QA `[MEASURED]`

- **Release export**: `godot --headless --path godot --export-release "Windows Desktop"
  "..\dist\windows\OpenTacticalLab.exe"` → EXIT 0 (`export_v040.log`). `dist/windows/`:
  `OpenTacticalLab.exe` 104,544,768 B (99.70 MiB), `OpenTacticalLab.pck` 9,149,392 B
  (8.73 MiB, tests excluded), `gdext_bridge.dll` 15,440,896 B (14.73 MiB), `content/`
  161,702 B in 37 files (32 drills). Total **123.31 MiB** (129,296,758 B, 40 files) vs 123.08 MiB
  in v0.3.0; size gate PASS. `dist\windows\content` mirrored with `robocopy /MIR`.
- **Exported QA recipe**: backed up `godot/project.godot` and `godot/export_presets.cfg`;
  patched `run/main_scene` to `res://tests/runtime_smoke.tscn` and dropped `tests/*` from
  `exclude_filter` in both preset blocks (BOM-less UTF-8, python); exported to
  `%TEMP%\opencode\qa_export\v040\OpenTacticalLab.exe` (EXIT 0); restored both files and
  verified hashes `84452E56C70D342B…` / `D34FD288DE51AE0A…`; copied `godot/bin/gdext_bridge.dll`
  and `content` beside the QA exe (40 files, 129,385,414 B); ran the exe windowed twice with
  `OTL_DB_PATH=user://smoke_telemetry.db` (Start-Process -Wait, stdout/stderr redirected);
  removed the QA folder afterwards.
- Results: cold **118 / 122**, warm **119 / 122** — numbers in 15.5. Content found, bridge
  loaded, 32-drill sweep, all `v040_*` checks, calibrator, optimizer, A/B, settings reset and
  telemetry write/persist all PASS inside the exported binary.
- **Note on `boot_under_3s`:** fails only on the first (cold) launch of the fresh export
  (6186 ms) and passes on the warm launch (1479 ms `boot_to_hub`).

### 15.7 User data `[FACT]`

- Real `%APPDATA%\Godot\app_userdata\Open Tactical Lab\settings.cfg`: 383 B, SHA-256
  `FAD4C119E16DEE869DF050FCEC7552ECA2253CFF4C77FAA08B1CAE03C22FFA3F` - the owner's own
  `[weapon] id = "pistol_service"` pick (15-round magazine, 60 reserve), `[graphics]
  preset="ultra" low_latency=true`, no `[hud]` section (the new keys default to `false`
  when absent). The override was already present when dev run 1 started (drill #01 reported
  ammo 15 while its TOML weapon `ar_standard` has a 30-round magazine) and was preserved
  byte-identically by the harness through all five runs (3 dev + 2 exported QA); the file was
  re-hashed after every run and matched.
- Real `telemetry.db`: 81,920 B, SHA-256 prefix `E2020E1F22F5F4A9` - untouched; the harness
  used `user://smoke_telemetry.db` and removed it.
- User's PBR visuals, presets (Balanced / Ultra values), `settings.cfg` layout and
  `telemetry.db` were not modified by this sprint's code.

### 15.8 Remaining gaps `[GAP]`

1. **FPS gates under clean conditions - not measured for v0.4.0.** `fps_avg_ge_240`,
   `fps_1pct_low_ge_144` and `fps_window_sustained` failed in all three valid runs because
   a foreign GPU workload held ~5 GB VRAM (avg 120-127, 1 %-low 48-68; half-window diagnostic
   206-424). A re-run with `nvidia-smi` idle is owed; v0.3.0's clean exported QA measured
   257.7 avg / 230.8 1 %-low.
2. **`boot_under_3s` on the cold first launch of a fresh export** failed once (6186 ms);
   warm launches pass (1479 ms).
3. **Brief truncated mid-§4** - the recoil ghost overlay (and anything after it) is an
   interpretation; revisit if the full brief differed.
4. **Process memory counters** were not sampled for v0.4.0 (no clean benchmark session).
5. Linux export and runtime unverified (no `.so` / Linux host); CI workflow still not run on
   GitHub Actions.
6. NVIDIA DLAA / Ray Reconstruction / Reflex unavailable in Godot 4.8 (native equivalents ship).
7. `godot/assets/textures/target_shell_albedo.jpg` (537,937 B, unused) still awaits the
   owner's OK to delete.
8. Pre-existing `content/games.toml` scope labels ("AWP / SSG") and the `awp` negative test
   in `crates/input_cal` were left as-is; no automated third-party licence report in CI; no
   git commit/tag (not a git repo).

### 15.9 Verdict

**GO to tag `v0.4.0-beta` with gaps 1-8 documented above.** Every functional gate passes
locally in dev and in the exported binary: 143 Rust tests, gdparse 48/48, Godot
`--check-only` clean on all six changed scripts, content 42/42, bridge guard 38 checks / 0
problems, size gate PASS on repo (27.44 / 27.54 MB) and real export (123.31 MiB), 32/32 drill
sweep, all 14 `v040_*` checks, `[hud]` settings-reset checks, exported-binary QA warm
119/122 and dev smoke 119/122. The three failing checks in every valid run are the FPS gates,
measured while a foreign GPU workload was active; they are disclosed as an open `[GAP]`, not
claimed as met. User `settings.cfg` and real `telemetry.db` verified unchanged.

### 15.10 Brief-completion pass + Vibrant preset (same build, post-ship follow-up) `[MEASURED]`

After the original sprint shipped, the full v0.4.0 brief arrived, the owner added their own
texture / day-backdrop polish, and asked for a "vibrant" graphics mode. Changes on top of the
shipped build (none touches the tuned PBR visuals, Balanced / Ultra or any backdrop):

- **sim_core** - `DrillSnapshot.pellet_marks: [(f32, f32, bool); MAX_PELLETS]` (32):
  `(dx_right_deg, dy_up_deg, landed)` per pellet relative to the pre-cone aim ray, from the
  same deterministic cone sample as the hit checks; reset on start / restart. New test
  `shotgun_pellet_marks_describe_the_cone_and_are_deterministic`.
- **gdext_bridge** - `DrillRunnerNode.get_pellet_marks() -> String`
  (`{"pellets","hits","marks"}`, marks rounded to 0.01 deg); manifest `godot/bridge_api.txt`
  now 48 lines / 46 methods (InputCal 18 + DrillRunner 20 + Telemetry 10, incl. 2 signals);
  contract test counts updated. New test `pellet_marks_json_exposes_one_marker_per_pellet`.
- **HUD** - `_fetch_pellet_marks()` / `_draw_pellet_marks()`: filled accent dots for landed
  pellets, hollow rings for misses, 5 px/deg clamped to +/-150 px, fading with the 700 ms
  readout. `_draw_recoil_ghost` rewritten: fired dots + live ring + opposite pull path
  ("PULL" end dot) for `fixed_pattern`, shaded horizontal sway window ("SWAY WINDOW") for
  `seeded_sway`, adaptive degrees-to-pixels scale in a <=300x340 panel.
- **sens_ml** - drills 29-32 excluded from `sessions_with_shots`, `model_window`,
  `regression_fit` and `build_history`; `Features.shotgun_sessions_excluded` /
  `shotgun_shots_excluded`; `report.reasons` states the exclusion. New test
  `shotgun_drills_are_excluded_from_the_sensitivity_model`. Limitation: an override shotgun
  inside a non-shotgun drill is undetectable (no weapon column in telemetry.db).
- **Vibrant preset** - `main.gd` `GFX_PRESETS["vibrant"]` (native, 4x MSAA + FXAA, SSIL,
  `grade: "vibrant"`); `OTLWorldEnv.set_color_grade()` + `COLOR_GRADES` (default: base
  constants; vibrant: sat 1.42, contrast 1.22, brightness 1.04, glow 0.58 / bloom 0.07 /
  threshold 1.18); Settings dropdown fifth entry + status line. Switching away restores the
  baseline grade. Performance / Balanced / Quality / Ultra are unchanged.
- **Interpretation** - the app has no pause state (Esc ends the drill); the brief's in-drill
  panel is the **B** weapon-picker overlay.

| Check | Result |
| --- | --- |
| `cargo test --workspace --release` | **146 passed / 0 failed** (gdext_bridge 35, input_cal 35, sens_ml 19, sim_core 22 + 25, telemetry 4 + 6; cargo exit 0) |
| `py -3 tests/check_bridge_usage.py` | **RESULT PASS - 39 check(s), 0 problems**; 46 manifest methods, 121 call sites across 38 methods, 91 res:// |
| `py -3 tools/validate_content.py content` | **42 passed, 0 failed** |
| gdparse / Godot `--check-only` | gdparse 48/48 (incl. the new smoke checks); `--check-only` exit 0 on `hud.gd`, `world_env.gd`, `main.gd`, `settings_view.gd`, `runtime_smoke.gd` |
| dev smoke (`smoke_v040b.log`) | **122 passed / 3 failed** - FPS gates only (avg 145.1, 1 % low 135.5, 4004 ms / 580 frames); 32/32 sweep, 17/17 `v040_*` |
| exported QA (`qa_v040b_out.log`) | **121 passed / 4 failed** - 3 FPS gates (avg 69.0, 1 % low 27.6) + cold `boot_under_3s` (4373 ms); 32/32 sweep, 17/17 `v040_*` |
| export `dist/windows/` | **123.32 MiB** (129,313,521 B, 40 files); `.pck` 9,152,704 B; `.exe` 104,544,768 B; `content/` 37 files |
| `gdext_bridge.dll` | 15,447,552 B, SHA-256 `50246FBEC96CFB1CF367C4358B7D53F62486FCF56DFC5D4EFF05B40E53C6C29B` (identical in `godot/bin/` and `dist/windows/`) |
| source config | `project.godot` `84452E56C70D342B...`, `export_presets.cfg` `D34FD288DE51AE0A...` restored byte-identical after the QA export |
| user data | smoke harness restores `settings.cfg` byte-for-byte; after this pass 406 B, SHA-256 `466415B3B507B80C...` (owner's own live choices: ultra, low latency, weapon ar_standard, hub filter "valorant"); real `telemetry.db` 81,920 B `E2020E1F22F5F4A9...` unchanged |

`[GAP]` The FPS gates and the cold-boot gate were still measured under foreign GPU load, not
on an idle GPU. The stale totals in 15.4 / 15.5 / 15.9 (143 tests, 38 checks, 45 methods,
119/122, 123.31 MiB) describe the pre-follow-up build; this section supersedes them.

### 15.11 UI refresh pass - toggle chips, glassmorphism, six themes (same build, post-ship follow-up) `[MEASURED]`

Owner request: replace the dropdowns with toggles, cleaner layout, glassmorphism, more themes.
`VERSION_TEXT` stays `"v0.4.0-beta"` (not bumped). No Rust, content, gameplay or graphics
changes; the only new `settings.cfg` key is `[ui] theme` (additive, missing → `midnight`).
The owner's live settings, PBR visuals, backdrops, Balanced / Ultra and Vibrant are untouched.

- **Toggle chips replace dropdowns.** New `OTLToggleGroup` (`godot/ui/widgets/toggle_group.gd`,
  `class_name`, placed on an `HFlowContainer` of toggle `Button`s in a `ButtonGroup`,
  variations `ToggleChip` / `ToggleChipCompact`). It mirrors the `OptionButton` slice the
  views used: `item_selected(index)`, `add_item(label, tooltip)`, `clear()`,
  `set_items(labels, tooltips, keep_index)`, `select(index)` (silent), `selected`,
  `item_count`, `get_item_text(i)`, `set_item_disabled(i, on)`, `compact`; clicking the
  already-selected chip is a no-op. 10 groups converted: rail preset (compact), hub preset
  filter (compact), Settings theme / aim game / aspect / graphics preset / background,
  Calibrator ruler preset / aspect / aim mode. Only the Calibrator's from-game, to-game,
  from-scope and to-scope pickers stay `OptionButton` (13 games + long scope lists).
- **Glassmorphism.** Palette tokens became translucent surfaces with a hairline edge and a
  wide soft shadow (`SURFACE_1` alpha 0.62, `SURFACE_2` 0.74, `SURFACE_3` 0.84, `BORDER`
  `ffffff1a`); new `OTLAmbientBackdrop` (`godot/ui/widgets/ambient_backdrop.gd`) fills the
  shell with `BG` and three soft accent glows behind the translucent rail and cards. No real
  backdrop blur pass. The in-drill HUD keeps fixed dark `HUD_*` `const` tokens in every theme.
- **Six themes** (`OTLTokens.set_theme`, `THEME_ORDER`): `midnight` Midnight Amber
  (`ffb224` / `45d6f5`, default), `aurora` Aurora Violet (`b993ff` / `ff8ad8`), `ocean`
  Deep Ocean (`3fd2ff` / `62f0c6`), `ember` Ember Dusk (`ff7d5c` / `ffcf5c`), `forest`
  Forest Glass (`47e3a2` / `7cd9ff`), `daylight` Daylight Frost (light frosted: `BG`
  `e8edf5`, text `131a28`, accent `1c5fd6` / `0a86a6`). Settings → **Appearance** has the
  chip row, description line, swatches and a live card preview; `ui_theme_changed(key)` →
  `OTLAppShell.apply_ui_theme(key)` rewrites the tokens, rebuilds `Theme`, redraws the
  backdrop, restyles the rail and rebuilds every view; saved as `[ui] theme`. The
  `--import` pass added `.uid` files for the two new scripts only.
- **Bugs found and fixed in this pass:**
  - *White backdrop in dark themes.* Screenshot review showed dark themes washed light grey
    with unreadable headings; a pixel probe read `ffffff` behind the hub title and an isolated
    probe reproduced it with `GradientTexture2D` created inside `_draw()` (generated on a
    worker thread, drawn as an opaque white placeholder; a plain `draw_rect` was correct).
    Replaced the texture glows with vector stacked circles (`GLOW_STEPS = 24`, alpha
    `1 - (1 - target)/(1 - prev)`). Probe after fix: top-right `3b2e10`, top-left `0a0f13`,
    centre `151a13`, bottom-left `122d34`; re-captured screenshots confirmed dark glass with
    amber / violet / cyan glow and readable headings in all dark themes.
  - *Daylight weapon list.* In the light theme the hub weapon `ItemList` fell back to Godot's
    default dark list. Added `ItemList` entries to `OTLTheme.build()` (panel = frosted field,
    `focus` empty, accent-tinted `cursor`, theme font colours and spacing); re-captured
    Daylight (light list, dark text) and Midnight (dark list, amber-tinted selected row).
  - *Test-only:* `aspect_native_16_9` depended on the live `settings.cfg` FOV (owner has 99);
    the smoke now emits `display_settings_changed {"aspect":"native_16_9","fov":100.0}` first.
- **New smoke checks** in `_test_ui_refresh()` (`godot/tests/runtime_smoke.gd`):
  `v050_ui_ready`, `v050_toggle_groups_replace_dropdowns` (10 groups),
  `v050_no_option_buttons_in_shell_hub_settings` (rail 0 / hub 0 / settings 0),
  `v050_toggle_group_items`, `v050_glass_surfaces`, `v050_theme_switch_aurora`,
  `v050_daylight_tokens_hud_fixed`, `v050_theme_back_to_midnight`; the reset test also
  asserts `[ui] theme == "midnight"`.

| Check | Result |
| --- | --- |
| `cargo test --workspace --release` | not re-run - no Rust file changed since 15.10 (146 passed / 0 failed) |
| `py -3 tests/check_bridge_usage.py` | **RESULT PASS - 39 check(s), 0 problems**; 50 `.gd` / 12 `.tscn` scanned, 121 call sites, 101 literal `res://` references |
| `py -3 tools/validate_content.py content` | **42 passed, 0 failed** |
| Godot `--check-only` | exit 0, no errors on every touched `.gd` (`tokens.gd`, `theme_builder.gd`, `toggle_group.gd`, `ambient_backdrop.gd`, `ui_utils.gd`, `app_shell.gd`, `settings_view.gd`, `play_hub.gd`, `calibrator_view.gd`, `hud.gd`); all 50 `.gd` LF |
| dev smoke `smoke_v050d.log` | **133 passed / 0 failed** (avg 242.2 FPS) |
| dev smoke `smoke_v050e.log` (after the `ItemList` theme entry) | **132 passed / 1 failed** - `fps_avg_ge_240` only (avg 234.7 FPS); all `v050_*` pass |
| exported QA `smoke_export_v050.log` / `smoke_export_v050b.log` | **133 passed / 0 failed** (boot 2715 ms / 693 ms, avg 245.2 / 254.3 FPS) - both built before the `ItemList` entry |
| exported QA `smoke_export_v050c.log` (final export) | **131 passed / 2 failed** - `fps_avg_ge_240` (157.6) and `fps_1pct_low_ge_144` (110.4) only; boot 1001 ms; all UI, sweep and feature checks pass |
| export `dist/windows/` | **123.34 MiB** (129,326,385 B, 40 files); `.pck` 9,165,568 B; `.exe` 104,544,768 B; `content/` 37 files; `.pck` has `ui/widgets/toggle_group.gd` + `ui/widgets/ambient_backdrop.gd` (compiled `.gdc`, so text scans cannot prove the source revision - the exported QA run is the evidence) and excludes `runtime_smoke` |
| `gdext_bridge.dll` | 15,447,552 B, SHA-256 `50246FBEC96CFB1CF367C4358B7D53F62486FCF56DFC5D4EFF05B40E53C6C29B` (unchanged) |
| `py -3 tools/size_gate.py --export dist/windows` | **PASS** (BASE 123.34 / 350 MB, FULL 123.34 / 500 MB) |
| source config | `project.godot` `84452e56c70d342b...`, `export_presets.cfg` `d34fd288de51ae0a...` restored byte-identical after the exported QA export |
| user data | live `settings.cfg` 482 B, SHA-256 `2F4A8E85CD030935...` (owner's own choices, no `[ui]` key yet → boots Midnight Amber); real `telemetry.db` 81,920 B, `E2020E1F22F5F4A9...` unchanged; no smoke DBs left |

`[GAP]` The FPS gates are environment-sensitive on this laptop: across the eight smoke runs
above the average FPS ranged 38.4 - 254.3 depending on machine load, and each failing gate
passed on other runs of the same build. The full `fps_1pct_low` / `window_ms` pair was green
in the `smoke_v050d` dev run and both `smoke_export_v050` / `v050b` exported runs. Not
verified: a human walkthrough of the hover / press / focus states of the chips and the motion
of the theme switch, and rendering on a GPU other than the RTX 4050 Laptop. `VERSION_TEXT`
was not bumped, so the About line still reads `v0.4.0-beta`.

---

## 16. v1.0.0-rc1 — "Sightline" rebrand, tactile component library, profile-code import, Windows installer (2026-12-27)

Owner request: rebrand Open Tactical Lab to **Sightline** (v1.0.0-rc1) with the uploaded emblem;
build a tactile UI component library replacing stock CheckButton / HSlider / Button / toggle
groups; build an Inno Setup installer; and make the crosshair importer accept Valorant-style
profile codes (`0;s;1;P;c;5;h;0;m;1;0l;4;0o;2;0a;1;0f;0;1b;0;S;c;4;o;1`). No Rust, content or
gameplay changes; `settings.cfg` keys, `telemetry.db` schema, `OTL*` class names, crate names
and `OTL_DB_PATH` are unchanged.

### 16.1 Branding `[FACT]`

- `godot/assets/branding/`: `sightline_logo.png` (= 256 px copy, 88,053 B), `sightline_logo_256.png`
  (88,053 B), `sightline_logo_512.png` (270,735 B), `_master_1024.png` (826,697 B),
  `sightline.ico` (136,457 B; 16/24/32/48/64/128/256 px), `sightline_splash.png` (82,636 B).
  Imported with `godot --headless --path godot --import` (exit 0).
- `godot/project.godot`: `config/name="Sightline"`, `config/version="1.0.0-rc1"`, description
  carries "Not affiliated with Riot Games, Valve, or Epic Games", `config/icon` → logo, boot
  splash image on (not full-size) → `sightline_splash.png`, `config/use_custom_user_dir=true`
  + `config/custom_user_dir_name="Sightline"` → `user://` = `%APPDATA%\Sightline`.
- Rail: emblem texture + wordmark `SIGHTLINE` / `AIM TRAINER` / `v1.0.0-rc1`
  (`OTLAppShell._logo`, `_wordmark`, `_version_label`).
- `godot/export_presets.cfg`: Windows `../dist/windows/Sightline.exe`, Linux
  `../dist/linux/Sightline.x86_64`, `application/modify_resources=true`, icon
  `res://assets/branding/sightline.ico`, file/product version `1.0.0.0`, company
  `Sightline Open-Source`, product `Sightline`, description `Sightline - FPS Aim Trainer`,
  copyright `MIT License`. Measured on the exported exe (VersionInfo): all six fields as set;
  `ExtractAssociatedIcon` returns the cyan emblem. `rcedit` was not pre-installed; Godot
  auto-fetched it during the export (network reachable).
- User-facing "Open Tactical Lab" strings replaced with "Sightline" in `main.gd` warnings,
  `sens_optimizer_view.gd` copy and the Settings footer. Settings now ends with an **About
  footer** ("Sightline 1.0.0-rc1 — free and open source under the MIT License. Not affiliated
  with Riot Games, Valve, or Epic Games; …"). `main.gd` `LEGACY_USER_DIR_NAME` /
  `LEGACY_DATA_FILES` and the migration comments keep the historical folder name on purpose.

### 16.2 User-data migration `[MEASURED]`

`main.gd` `_ensure_user_data()` runs at the top of `_ready()`, before `_setup_bridge()` and
`_load_settings()`: if `user://settings.cfg` does not exist and the legacy folder
(`<parent>/Godot/app_userdata/Open Tactical Lab` on Windows/macOS, `<parent>/godot/app_userdata/Open
Tactical Lab` on Linux) exists, it copies `settings.cfg`, `telemetry.db`, `telemetry.db-wal`,
`telemetry.db-shm` when the target is missing. Copy only — never overwrites or deletes.

- Legacy folder `%APPDATA%\Godot\app_userdata\Open Tactical Lab`: `settings.cfg` 514 B
  SHA-256 `6369AAB7C5DCF5E8…`, `telemetry.db` 81,920 B `E2020E1F22F5F4A9…` — unchanged before
  and after every run below.
- First dev smoke run log: `Sightline: copied user data from the previous folder (settings.cfg)`
  (the smoke had already created its isolated `user://telemetry.db` before `main.gd` ran, so
  only settings were copied there — intended skip-existing behaviour); `telemetry.db` had been
  copied by the earlier headless `--import`-triggered boot (`%APPDATA%\Sightline\telemetry.db`
  81,920 B, `E2020E1F22F5F4A9…` = legacy).

### 16.3 Tactile component library (wired) `[FACT]`

`godot/ui/components/` (all gdparse + `--check-only` clean):

| Component | File | Wired where |
| --- | --- | --- |
| `OTLTactileButton` (primary / secondary / ghost) | `tactile_button.gd` | `Ui.button()` / `Ui.ghost_button()` → all views + shell (Settings reset = ghost, Hub quick warm-up = primary, rail nav, Optimizer, Calibrator, Analytics) |
| `OTLSegmentedPillGroup` (sliding indicator) | `segmented_pill_group.gd` | preload alias `ToggleGroup` in `app_shell.gd` (rail preset), `settings_view.gd` ×5 (theme, aim game, aspect, graphics preset, background), `play_hub.gd` (preset filter), `calibrator_view.gd` (ruler, aspect, aim mode), smoke harness; 5 in Settings per inventory |
| `OTLSquashToggle` | `squash_toggle.gd` | `settings_view.gd` ×5: crosshair dot, crosshair outline, low-latency mode, realistic magazine caps, recoil ghost trace |
| `OTLPrecisionSlider` | `precision_slider.gd` | every Settings slider (8): crosshair length / gap / thickness, FOV, audio master / SFX / music / UI (mirrors `min_value/max_value/step/value/value_changed/set_value_no_signal`, `suffix`, double-click exact entry) |
| `OTLAnimatedToast` | `animated_toast.gd` | `OTLAppShell` child `_toasts` (name "Toasts", added last, mouse-ignoring, bottom-right, max 3); `toast()` / `toast_host()`; `toast_requested` from Settings (import, copy, saved), Hub (loadout), Optimizer (apply aim), shell (theme) |

Other shell work: screen fade + 10 px slide transition (0.16 s, waits in check use 0.32 s);
`OTLTokens.motion_enabled` cleared in `on_drill_started` and restored in `on_drill_finished`
(components snap instead of animate when false); drill cards get a cyan hover rim and a
flagship badge pulse. The old `widgets/toggle_group.gd` is left on disk but no view uses it.

### 16.4 Crosshair profile-code import `[MEASURED]`

`godot/ui/crosshair_code.gd`: `FORMAT_OTL1="otl1"`, `FORMAT_VALORANT="valorant"`,
`is_profile_code(raw)` (bare version tag ≤3 digits + `;`), `_decode_profile()`, defaults and the
`skipped` list documented in `godot/ui/README.md`. Decode result is always
`{ok, cfg, error, format, skipped}`. Probe (74 checks, since deleted): the owner's code →
`ok=true length=4 gap=2 thick=2 dot=false col=00ffff outline=false
skipped=["sniper scope crosshair"]`; bare `0` → defaults 6/3/2 white outline, skipped
`outer lines, line opacity, firing error, outline thickness/opacity`; `c;8;u;FF8800` → `ff8800`;
ADS values do not leak; decimals 7.5 / 3.25 → 7.5 / 3.5; clamps 99/50/40 → 20/20/8; rejects
version `1`, preset 9, missing value, bool 2, bad hex, non-numeric / nan / inf, "hello",
"OTL1-bad" with readable errors; `OTL1-` round trip unchanged. Settings reports
"Valorant profile code imported — applied and saved. Not supported here, skipped: …" and toasts
"Crosshair imported", followed by the debounced "Settings saved".

### 16.5 Bugs found and fixed during verification `[FACT]`

- *HUD & Firing row never parented.* `settings_view.gd` `_build_hud_section()` built `row`
  with the two `OTLSquashToggle`s but never called `v.add_child(row)`, so only 3 of 5 switches
  were in the tree (pre-existing layout bug). Added the missing `v.add_child(row)`; inventory
  now reads `squash=5`.
- *Test-only:* `v100_precision_slider` restore step called `len_s.set("value", orig_len)` when
  the value was already `orig_len`, which emits nothing by contract; the check now moves the
  slider to a different value through the signal first, then restores.

### 16.6 Verification gates `[MEASURED]`

| Gate | Result |
| --- | --- |
| gdparse (gdtoolkit) on the 16 touched `.gd` | all parse, 0 failures |
| Godot `--headless --check-only --script` on the same 16 | exit 0, no errors |
| `cargo +stable-x86_64-pc-windows-gnu test --workspace --release` | **146 passed / 0 failed** (35+35+19+22+25+4+6), 13 s |
| `py -3 tools/validate_content.py content` | **42 passed / 0 failed** |
| `py -3 tests/check_bridge_usage.py` | **RESULT PASS - 39 check(s), 0 problems** |
| `py -3 tools/size_gate.py --export dist/windows` | **PASS** — BASE 233.00 MB / 350 MB (includes the stale pre-rebrand files still in the folder until removed), FULL 233.00 MB / 500 MB |
| dev smoke windowed `smoke_v100b.log` | **140 passed / 2 failed** — only `fps_avg_ge_240` (153.8) and `fps_1pct_low_ge_144` (131.1); a `python` process using ≈5.6 GB RAM was running on the laptop |
| exported QA smoke `smoke_v100_export.log` | **138 passed / 4 failed** — `boot_under_3s` (3463 ms), `fps_avg_ge_240` (110.3), `fps_1pct_low_ge_144` (40.3), `fps_window_sustained` (4011 ms) only; machine load 46–66 % and the same python process running |

New smoke checks (`_test_v100_components()`, 10 checks, all PASS in both runs above):
`v100_branding_sightline` (name Sightline, version 1.0.0-rc1, logo texture, wordmark, version
label, splash + icon exist, user dir `…/Sightline`), `v100_component_inventory` (settings
squash=5 slider=8 tactile=5 pills=5 stock=0 reset ghost; hub tactile=10 quick warm-up primary),
`v100_pill_indicator_aligned` (indicator rect = selected chip rect 140×34 at 0,0),
`v100_squash_toggle` (reflects state, flip persists to cfg, thumb settles 0.000, flip back,
`set_on` snaps), `v100_precision_slider` (API, 9.3 → 9.5 snap + one emit + state, silent set,
restore, `format_number`), `v100_toast_host` (script, IGNORE, last child, 1920×1055 host,
probe pill inside host, newest text + count, clear), `v100_transition_and_motion` (fade
settled ≥ 0.995 on Analytics and Hub, `motion_enabled` off in drill / on after),
`v100_crosshair_profile_code` (OTL1 round trip `OTL1-Ny41fDIuMHwzLjB8MXxmZjg4MDB8MA-E0A6`;
owner's profile code → 4 / 2 / 2 / dot off / outline off / 00ffff, cfg saved, status text,
"Crosshair imported" then "Settings saved", skipped `sniper scope crosshair`),
`v100_crosshair_bad_profile_code` (`0;P;c;9` → `colour preset "9" isn't valid (expected 0-8)`,
length unchanged 4.0). Previous v0.4/v0.5 checks still pass with the new components.

`[GAP]` The FPS and boot-time gates were not green in these runs because the machine was busy
(a `python` process holding ≈3.5–5.6 GB and 18–66 % CPU load throughout); they are
environment-sensitive and passed on idle runs of earlier builds. A clean FPS number on an idle
GPU, and a human walkthrough of hover / press / motion feel, remain unverified.
`[GAP]` `tests/ui_preview.tscn` was not re-run for v1.0.0 stills.

### 16.7 Export and installer `[MEASURED]`

- `dist/windows/`: `Sightline.exe` 104,537,088 B (SHA-256 `C0697B7F61DCB4C5F81E823A763D7AF847EF3C65F3276DDF29F54AF212AA3A9D`),
  `Sightline.pck` 10,453,384 B (`C491FDA57AA51F74F7B5E62376B917335D4C7386CA21C5C294A7EFEF08B5C8EA`),
  `gdext_bridge.dll` 15,447,552 B (`50246FBEC96CFB1CF367C4358B7D53F62486FCF56DFC5D4EFF05B40E53C6C29B`, unchanged),
  `content/` 37 files (re-mirrored from `content/`, 0 changed). Export exit 0 in 7 s.
- Exported-build QA: patched `project.godot` (main scene → smoke) + `export_presets.cfg`
  (tests included) backed up and restored byte-identical (`project.godot` `df083b964c5af102…`,
  `export_presets.cfg` `d93a51f7347f7401…`), QA folder deleted afterwards.
- `installer/sightline.iss` + `tools/build_installer.ps1` (ISCC 6.7.3). **`dist/Sightline-Setup-v1.0.0.exe`:
  41,648,302 B (≈39.72 MiB), SHA-256 `CF778119FA4626C25E86C06C8F9516EB548A8BC4C7AEAD755C8E9675336B0C9B`** (first build; superseded by the visual-pass rebuild in 16.9: 41,658,368 B, `4B1E7D64...`);
  VersionInfo product `Sightline`, version `1.0.0.0`, company `Sightline Open-Source`.
- Installer test (silent, `/DIR=%TEMP%\opencode\sl_install_test`, per-user/HKCU): exit 0 in 9 s;
  installed `Sightline.exe`, `Sightline.pck`, `gdext_bridge.dll` (SHA-256 equal to `dist/windows`),
  `content/` 37 files, `LICENSE.txt`, `unins000.exe/.dat`; Start Menu shortcut created, Desktop
  shortcut absent (unchecked default); uninstall registry key present with DisplayName
  `Sightline`, DisplayVersion `1.0.0`, Publisher `Sightline Open-Source`.
- Installed boot: `Sightline.exe` launched with `OTL_DB_PATH=user://install_test.db`, window
  title `Sightline`, alive after 14 s; captured hub screenshot showed the Sightline rail
  (emblem, wordmark, v1.0.0-rc1), tactile rail nav, segmented game-focus pills with sliding
  indicator, tactical button, flagship card and toast-styled panels. Test instance stopped.
- Uninstall (`unins000.exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART`): exit 0 in 2 s; install dir
  removed, Start Menu shortcut removed, uninstall registry key removed; `%APPDATA%\Sightline\settings.cfg`
  (514 B, `6369AAB7C5DCF5E8…`) and `telemetry.db` (81,920 B, `E2020E1F22F5F4A9…`) still present.
  The test-only DB files were removed from `%APPDATA%\Sightline`; the legacy folder is unchanged.

`[GAP]` The stale pre-rebrand `dist/windows/OpenTacticalLab.exe` / `.pck` (from v0.5) are still
in `dist/windows/` pending the owner's OK to delete them; they are not part of the installer.
`[GAP]` The installer was tested with the per-user (HKCU) mode only; the all-users override path
was not exercised. The installer is unsigned (SmartScreen will warn).

### 16.8 Remaining gaps `[GAP]`

- Clean-GPU FPS measurement and a human motion/a11y review of the new components.
- `tests/ui_preview.tscn` stills for v1.0.0; Linux/macOS untested (no Linux export from Windows).
- Stale `OpenTacticalLab.*` files in `dist/windows/` awaiting removal approval; unused
  `target_shell_albedo.jpg` deletion still awaiting approval.
- `bridge_api.txt` and several source header comments still say "Open Tactical Lab"
  (cosmetic, not user-facing).

### 16.9 Visual pass - cinematic renderer, outline off, NVIDIA App guide `[MEASURED]`

- **PBR**: Forward+ PBR lighting already drove surfaces and targets; the pass enhances it with
  clearcoat + flake lacquer (`surface_pbr.gdshader`, `target_rim.gdshader`: `BALL_CLEARCOAT 0.85`,
  clearcoat roughness 0.07) and steep parallax occlusion mapping (6 layers default, 4/8 per
  preset; per-pattern depth/contrast table in `OTLMapMaterials`).
- **CSM**: `OTLLightingRig` 4 splits (0.08 / 0.22 / 0.50), `set_shadow_splits(2|4)` (2 on Performance).
- **Reflections**: `OTLWorldEnv` SSR 24 steps (fade 0.15 / 2.0, tolerance 0.25); `OTLLightingRig`
  reflection probe fitted per arena and captured once per arena / backdrop (`UPDATE_ONCE`,
  `AMBIENT_DISABLED`), spherical projection - box projection stretched bright floor emissives
  into a noisy cyan band on dark trim at grazing angles (see `box_grid.png`); `project.godot`
  reflection atlas pool count 64 -> 2 (size 256), probe memory +19 MB instead of +504 MB.
- **Volumetric lighting + god rays**: froxel volumetric fog (`VOLUMETRIC_FOG_DENSITY 0.011`,
  anisotropy 0.62, length 56 m, detail spread 1.6, ambient inject 0.35, sky affect 0.20,
  temporal 0.90); key light `light_volumetric_fog_energy 1.9` (fill and rim 0.0); albedo derived
  from the backdrop fog hue (`_fog_albedo`). Sky shader `ray_strength` adds drifting crepuscular
  rays per backdrop (dusk 0.42, dawn 0.48, day 0.32, alpine 0.28, night 0.24, overcast 0).
- **Bloom + lighting**: `GLOW_BLOOM 0.10`, `GLOW_HDR_THRESHOLD 1.22`, `GLOW_LEVELS
  [0.0, 0.55, 1.0, 0.65, 0.45, 0.2, 0.0]`; Vibrant keeps `glow_intensity 0.58`, saturation 1.42,
  contrast 1.22 and SSIL (the `v040_*` grade assertions still pass) with bloom 0.16 and threshold
  1.08. Warm rim light: `RIM_DIR (0.12, 0.30, -0.94)`, energy = key_energy * 0.24, specular 0.35,
  no shadows, `get_rim_light()`.
- **Outline off**: `OTLTargetVisual.OUTLINE_DEFAULT = "off"`, `settings_view.TARGET_DEFAULT_OUTLINE
  = "off"`, load fallback uses the constant; the two smoke assertions for the default outline now
  expect `off`. Existing `settings.cfg` with `outline="cyan"` keeps rendering cyan until the user
  picks Off (real user settings untouched).
- **Graphics presets** (`main.gd GFX_PRESETS`, same five names): added `ssr`, `reflection`,
  `volumetric`, `shadow_splits`, `pom` keys - Performance off/off/off/2/4, Balanced on/on/on/4/6,
  Quality / Ultra / Vibrant on/on/on/4/8. `_apply_graphics` applies them via
  `set_reflections_enabled`, `set_shadow_splits`, `set_ssr`, `set_volumetric_fog` and
  `OTLMapMaterials.set_pom_quality`; `shader_prewarm.gd::_build_environment` mirrors SSR,
  volumetric-fog and sky-ray parameters; `settings_view.gd` preset descriptions updated.
- **arena_preview dev flags**: `--yaw=DEG`, `--pitch=DEG` and `--vol=0|1` added for look-dev shots.
- **A/B FPS** (tac_site_a, 1920x1055, back-to-back 1.5 s runs while the machine was busy with
  OneDrive sync and agent processes; only the relative numbers are meaningful):
  - 48 SSR steps: vol1/ssr1/refl1 149.7 and 146.5 fps avg (1 % low 134.6 / 130.0) vs
    vol0/ssr0/refl0 186.4 / 187.5 avg (1 % low 168.4 / 164.4) -> about 21 % for the reflection
    probe + SSR + volumetric fog stack.
  - 24 SSR steps: all on 163.9 / 159.9 avg (1 % low 148.0 / 144.4) vs off 209.3 / 204.0 avg
    (1 % low 184.9 / 177.4) -> the same ~21 % share. SSR 24 steps vs off mean abs RGB diff:
    tac_site_a 0.016 / 0.012 / 0.010, long_lane_arena 0.046 / 0.031 / 0.026 (visually negligible
    on the 0.4-rough floor).
  - Probe: box projection about 12 %, spherical about 6 % (earlier back-to-back A/B).
  - Default-look preview run mid-pass: tac_site_a 170.2 avg / 153.0 1 % low, long_lane_arena
    163.4 / 145.1, draw calls 11 / 19, primitives 5612 / 9466, VRAM ~437 MB (includes editor).
- **Screenshots** in `%TEMP%\opencode\vis\after\`: `new2_tac_site_a.png`,
  `new2_long_lane_arena.png` (default dusk view - outline gone, clean trim, soft bloom),
  `sun_tac_site_a.png` / `sun_long_lane_arena.png` (yaw -128, pitch 38, looking toward the sun:
  god-ray fan clearly visible), `box_grid.png` (SSR / probe / both / off on the dark trim box).
- **Checks**: gdtoolkit parse OK on all touched `.gd` files; Godot headless `--import` exit 0;
  headless boot exit 0 with no errors; windowed dev smoke **137/142** - failures:
  `fps_avg_ge_240` (149.2), `fps_1pct_low_ge_144` (133.2), `fps_window_sustained`,
  `v040_vibrant_preset_restores_baseline` (grade=vibrant because the saved `settings.cfg` preset
  is `vibrant`) and `sens_report_outputs` (recommends `valorant` because the saved aim profile is
  valorant). The suite ran on the user's saved Vibrant preset (4x MSAA + FXAA + SSIL + full
  stack). Rust was not touched.
- **Rebuilt export / installer**: `Sightline.pck` 10,470,184 B, SHA-256
  `27F38B78C6132BAD131E01D2E20A18D6D599EE30E27A7220EE6B901B546AAB80`; `Sightline.exe` unchanged
  (`C0697B7F61DCB4C5F81E823A763D7AF847EF3C65F3276DDF29F54AF212AA3A9D`); `gdext_bridge.dll`
  unchanged; content mirror 0 changes; size gate PASS (BASE / FULL 233.01 MB).
  `dist/Sightline-Setup-v1.0.0.exe`: **41,658,368 B (≈39.73 MiB), SHA-256
  `4B1E7D649D699622604D9B2FA4774A9D130762E1E4CAFFCA9C100789BE3AC3F9`**. Exported launch:
  window title `Sightline`, responding, test DB `user://qa_visual.db` removed afterwards,
  `settings.cfg` SHA-256 `6369AAB7...` unchanged.
- **NVIDIA App / overlay**: README section added (manual "add program" path in NVIDIA App ->
  Graphics -> three-dot menu; NVIDIA Control Panel fallback; per-game Max Frame Rate / Low Latency
  Mode / V-Sync / Background Max Frame Rate; Overlay Alt+Z, stats Alt+R, record Alt+F9; Godot
  4.8 has no DLSS/DLAA/Reflex). Exe metadata verified on the rebuilt export: ProductName
  `Sightline`, FileDescription `Sightline - FPS Aim Trainer`, ProductVersion / FileVersion
  `1.0.0.0`, CompanyName `Sightline Open-Source`, OriginalFilename empty. NVIDIA App is installed
  on this machine (NVIDIA App + NVIDIA Overlay processes running) but the app listing and the
  overlay inside Sightline were **not** observed `[GAP]`.
- **Gaps**: exported QA harness not re-run after the pass; NVIDIA App listing / overlay attach
  unobserved; clean-GPU FPS unmeasured.

### 17. Publishing - GitHub repo, release v1.0.0-rc1, GitHub Pages `[MEASURED]`

- **Repository**: https://github.com/vasugupta-devx/Sightline - public, default branch `main`,
  MIT, Issues on, homepage set to `https://vasugupta-devx.github.io/Sightline/`. First push
  `53a2f54..b73cdd1 main` plus tag `v1.0.0-rc1`; follow-up commit `a9512b1` (CI fixes) pushed to
  `main`. `git ls-remote origin` verified: `refs/heads/main = a9512b1`, annotated tag object
  `17ac1ae` -> commit `b73cdd1`.
- **Release**: https://github.com/vasugupta-devx/Sightline/releases/tag/v1.0.0-rc1
  (release id 499350158, `prerelease: true`, `draft: false`, body identical to
  `docs/RELEASE_NOTES_v1.0.0-rc1.md`, 6,776 chars). Assets uploaded to `uploads.github.com`
  and verified with state `uploaded`:
  - `Sightline-Setup-v1.0.0.exe` - 41,658,368 B (asset id 951248821), GitHub digest
    `sha256:4b1e7d64...3ac3f9`; browser download `HEAD` -> 200, `Content-Length: 41658368`.
  - `SHA256SUMS.txt` - 93 B (asset id 951249160):
    `4B1E7D649D699622604D9B2FA4774A9D130762E1E4CAFFCA9C100789BE3AC3F9  Sightline-Setup-v1.0.0.exe`.
- **Pages**: `POST /repos/vasugupta-devx/Sightline/pages` with source `main` / `/docs` -> 201;
  latest build `built` for commit `b73cdd1` (2026-12-27T08:52:28Z). Live checks:
  - `https://vasugupta-devx.github.io/Sightline/` -> 200, 16,407 B, title contains Playground.
  - `playground.js` -> 200 (46,980 B), `playground.css` -> 200 (36,064 B),
    `screenshots/playground-v1.0.0-rc1.png` -> 200 (650,909 B).
- **CI on the first push** (runs 52083946613 for tag `b73cdd1` and 52083944988 for `main`
  `b73cdd1`): **failed**. `gdparse` and both `build-gdext` jobs passed; `release-export` was
  skipped because it needs `rust-tests`. Three pre-existing workflow/test issues (the workflow
  had never run before):
  - `rust-tests`: clippy with the CI toolchain (Rust 1.101.0) flagged 5 lints in
    `crates/sim_core/tests/drills.rs` (`iter_cloned_collect`, `manual_range_contains`,
    2x `explicit_counter_loop`, `type_complexity`) - test-only code not touched by the visual
    pass.
  - `size-gate`: the "Assemble dist/base" step ran `rm -rf dist artifacts` after downloading the
    bridge artifacts into `artifacts/`, then failed copying `artifacts/windows/gdext_bridge.dll`.
  - `godot-headless`: the boot step used `--quit`, which exits after the first frame, so
    `Sightline: shader warm-up finished` (6-frame prewarm) never printed and the `grep` gate
    exited 1.
- **CI fix commit `a9512b1`** (workflow + test file only, no app code): rewrote the 5 test lints
  (`(400..=460).contains(&gap_ms)`, `for t in 1..=(240u64 * N)` loops, `PelletMarkEntry` alias,
  dropped the intermediate `collect`), size-gate no longer deletes `artifacts` before copying,
  headless boot uses `--quit-after 20`. Local verification before pushing: `cargo clippy -p
  sim_core --all-targets -- -D warnings` exit 0 (local clippy 0.1.100), `cargo test -p sim_core
  --test drills` 25 passed / 0 failed, workflow YAML parses (6 jobs), `godot --headless --path
  godot --quit-after 14` prints the warm-up line and exits 0.
- **CI on `a9512b1`** (run 52084782475, 2026-12-27T09:04:42Z): **success** - all 7 jobs green:
  `gdparse`, `build-gdext` (windows-x64 + linux-x64), `rust-tests` (workspace tests, clippy core
  crates with `-D warnings`, clippy gdext_bridge, content validation), `size-gate` (repo +
  assembled base), `godot-headless` (import + boot with `--quit-after 20`), `release-export`
  (Windows + Linux exports + size gate). The tag `v1.0.0-rc1` stays on `b73cdd1`, whose CI runs
  (52083946613 / 52083944988) failed only on the three workflow/test issues fixed in `a9512b1`.

### 18. Cleanup, rebuilt export + installer, final release assets `[MEASURED]`

- **Approved cleanups (owner said "complete the open")**: recycled to the Recycle Bin
  `dist/windows/OpenTacticalLab.exe` (104,544,768 B) and `dist/windows/OpenTacticalLab.pck`
  (9,165,568 B), and deleted tracked `godot/assets/textures/target_shell_albedo.jpg` (537,937 B)
  + `.jpg.import` (1,082 B) - no code or scene references. Commit `15bd092` on `main`.
- **Re-import / export on the cleaned tree**: `godot --headless --path godot --import` exit 0;
  `--export-release "Windows Desktop" dist\windows\Sightline.exe` exit 0; `content/` re-mirrored
  (robocopy /MIR). `dist/windows/`:
  - `Sightline.exe` 104,537,088 B, SHA-256 `C0697B7F61DCB4C5F81E823A763D7AF847EF3C65F3276DDF29F54AF212AA3A9D`
    (unchanged - release template byte-identical).
  - `Sightline.pck` **9,181,432 B**, SHA-256 `9C3AE6BF4414080F6D392FC5B14F377F0E2FB8392902DC6BBF5F52366B6A662F`
    (16.9, before the cleanup: 10,470,184 B).
  - `gdext_bridge.dll` 15,447,552 B, SHA-256 `50246FBEC96CFB1CF367C4358B7D53F62486FCF56DFC5D4EFF05B40E53C6C29B` (unchanged).
- **Size gate** (`py -3 tools/size_gate.py --export dist/windows --base-limit-mb 350 --full-limit-mb 500`):
  **RESULT: PASS** - BASE 123.34 MB / 350 MB, FULL 123.34 MB / 500 MB (content 0.16 MB,
  gdext_bridge.dll 14.73 MB, Sightline.exe 99.69 MB, Sightline.pck 8.76 MB). The 233.00 MB
  reported in 16.6 included the recycled stale files; the final figure is **123.34 MB**.
- **Installer rebuilt** (`powershell -ExecutionPolicy Bypass -File tools\build_installer.ps1 -Version 1.0.0`,
  ISCC 6.7.3): `dist/Sightline-Setup-v1.0.0.exe` **40,292,588 B (38.43 MiB)**, SHA-256
  **`2837608EEB8886379EBE3D14D7643B9E7C0C934FFBE8B0C3A466838664F1DAB2`**; VersionInfo
  ProductName `Sightline`, ProductVersion `1.0.0.0`, FileDescription `Sightline Setup`,
  CompanyName `Sightline Open-Source`. `dist/SHA256SUMS.txt` regenerated (93 B, one line, same
  hash).
- **Final installer end-to-end test** (silent, `/DIR=%TEMP%\opencode\sl_install_test`, per-user
  HKCU): install exit 0 in 7.6 s; installed `Sightline.exe` / `Sightline.pck` / `gdext_bridge.dll`
  SHA-256 equal to `dist/windows`, `content/` 37 files, `LICENSE.txt`, `unins000.exe/.dat`;
  uninstall registry key `Sightline` / `1.0.0` / `Sightline Open-Source`; Start Menu shortcut
  created, Desktop shortcut absent. Installed build launched with `OTL_DB_PATH=user://install_test.db`:
  alive after 12 s, title `Sightline`, responding. Uninstall exit 0 in 2.1 s: install dir,
  Start Menu shortcut and registry key removed; test DB sidecars (3) removed.
  `%APPDATA%\Sightline\settings.cfg` SHA-256 `6369AAB7C5DCF5E8410FFEE8339E5B150F61828664E086C902BEB84786384622`
  and `telemetry.db` SHA-256 `F1FE8A3833FB15259308C0B31AD01865B9A1249EA1BA57A3ED71467D25A6DB6F`
  unchanged before/after. The shipped export was also boot-checked directly
  (`OTL_DB_PATH=user://qa_clean.db`): alive after 12 s, title `Sightline`, responding, test DB
  sidecars removed, both user-data hashes unchanged.
- **Exported QA re-run on the cleaned tree** (throwaway QA export in `%TEMP%\opencode\qa_export_rc1\`:
  `project.godot` `run/main_scene` -> `res://tests/runtime_smoke.tscn` and both
  `export_presets.cfg` `exclude_filter` tests included; backed up to `qa_rc1_backup`, export exit
  0, both files restored byte-identical - `project.godot` SHA-256
  `adc55fd344954a215f26b8f8fae69ebdfae911166bc4561ac73b74ef2c7820c1`, `export_presets.cfg` SHA-256
  `d93a51f7347f74013eb121d81bb62e9d942140664339edec5c5716c0304f7466`, `git status` clean for both;
  QA folder deleted afterwards). QA export: `Sightline.exe` 104,537,088 B, `Sightline.pck`
  9,302,280 B. Run windowed with `OTL_DB_PATH=user://qa_rc1.db`, log
  `%TEMP%\opencode\smoke_rc1_export.log`: **136 passed / 6 failed**:
  - `boot_under_3s` - boot_ms=5150, ready_at_ms=5375 (cold release-template launch of the QA export).
  - `v040_vibrant_preset_restores_baseline` - grade=vibrant sat=1.420 glow=0.580 preset=vibrant
    (was vibrant): the check assumes the Balanced baseline; the saved profile is `vibrant`.
  - `sens_report_outputs` - outputs=2 rec_game=valorant rec_sens=0.991: the check assumes the CS2
    default; the saved game is `valorant`.
  - `fps_avg_ge_240` - 44.5; `fps_1pct_low_ge_144` - 39.2; `fps_window_sustained` - window
    4003 ms, frames 177, p50 44.8. `nvidia-smi` at the time: GPU 97 % utilization, 5,332 / 6,141
    MiB used by foreign processes (including a `python` process with ~6.2 GB working set).
  - After the run `settings.cfg` and `telemetry.db` hashes unchanged (`6369AAB7...`, `F1FE8A38...`);
    test DB removed by the harness (`qa_rc1.db*` absent). The process exit code was not captured
    (PowerShell 5.1 returned null after timed `WaitForExit`); `WaitForExit` returned true (no timeout).
- **Superseded numbers**: 16.7 / 16.9 list the pre-cleanup installer (41,658,368 B, SHA-256
  `4B1E7D64...`) and pck (10,470,184 B); 17 records the release assets uploaded at that time
  (asset ids 951248821 / 951249160). They are replaced on release 499350158 by the cleaned
  installer above (40,292,588 B, `2837608E...`) and the regenerated `SHA256SUMS.txt`, the tag
  `v1.0.0-rc1` is moved to the final docs commit, and the release body is refreshed from
  `docs/RELEASE_NOTES_v1.0.0-rc1.md`.
- **Final published state (2026-12-27)** `[MEASURED]`: tag `v1.0.0-rc1` (annotated tag object
  `3ab97a8`) points at `02de273`, which was `main`'s head when the release was refreshed (this
  record is a docs-only commit on top of it).
  - Release 499350158 body == `docs/RELEASE_NOTES_v1.0.0-rc1.md` (7,255 chars), `prerelease: true`,
    `draft: false`. Assets (old 951248821 / 951249160 deleted, HTTP 204):
    `Sightline-Setup-v1.0.0.exe` 40,292,588 B (asset id 951421626, GitHub digest
    `sha256:2837608e...f1dab2`), `SHA256SUMS.txt` 93 B (asset id 951422089:
    `2837608EEB8886379EBE3D14D7643B9E7C0C934FFBE8B0C3A466838664F1DAB2  Sightline-Setup-v1.0.0.exe`).
    Unauthenticated `HEAD` on both release download URLs -> 200, `Content-Length` 40,292,588 / 93.
  - CI on `02de273`: push to `main` (run 52089071747) and tag push (run 52089080782) both
    **success** - all 7 jobs green in each. Pages build for `02de273` (run 52089070330) success;
    live index 16,407 B, `playground.js` 46,980 B, screenshot 650,909 B all 200.
- **Still `[GAP]`**: unsigned installer (no certificate); clean-GPU FPS (foreign process held the
  GPU at 97 %); NVIDIA App listing / Alt+Z overlay not observed; Linux desktop, all-users
  installer path, `tests/ui_preview.tscn` stills, human motion/a11y review.
