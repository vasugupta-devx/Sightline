# Open Tactical Lab v0.2.0-beta - Release Notes (draft)

**Release date:** 2026-12-25 · **License:** MIT (code) / CC0-1.0 (procedural assets) ·
**Tag:** `v0.2.0-beta` (first beta with a standalone Windows build)

Open Tactical Lab is a clean-room, fair-play FPS aim and game-sense trainer: 21 drills, 19
original weapons, 4 arenas, a hardware DPI calibrator, a cross-game sensitivity converter and
local-only telemetry. This beta packages the fine-tuned visuals that landed after
v0.1.0-alpha into a real standalone Windows export and finishes the UX and contributor
onboarding.

## Highlights

- **Real standalone Windows x64 build** - `OpenTacticalLab.exe` + `.pck` +
  `gdext_bridge.dll` + `content/`, 122.80 MiB total (size budget 350 MB base / 500 MB full).
  Unzip, keep the three files and `content/` together, run the `.exe`.
- **Settings → Reset to Defaults** - one click restores crosshair, display, aim, audio,
  graphics and telemetry path to documented defaults, saves and applies live. Persistence
  verified across restarts.
- **Quick Warm-Up** on the Play hub - one click starts Drill #20 (Cold-Start Diagnostic
  Gauntlet); the flagship Drill #21 (Long-Range Tap Reset) stays pinned first.
- **DPI calibrator keyboard checklist** - raw mouse is captured while a pass is live,
  **Space** records/locks the pass, **Esc** stops capture or cancels the wizard; a retry
  banner explains the 3 % vertical-drift limit.
- **All 21 drills** respond to **R** (restart) and **Esc** (abort); the automated sweep loads
  every drill config with zero errors (21/21).
- **Visuals from the fine-tuned renderer** (unchanged from the post-v0.1.1 work): procedural
  PBR surface textures, 16× anisotropic filtering, 4× MSAA + FXAA / TAA, SSIL bounce light,
  AgX tonemapping, six selectable sky backdrops (Dusk / Dawn / Clear Day / Alpine / Night /
  Overcast) drawn at zero extra draw calls, smooth alpha-to-coverage target rims.

## Measured on RTX 4050 Laptop (1920×1055, D3D12 Forward+, Godot 4.8-stable) `[MEASURED]`

| Metric | v0.1.0-alpha | v0.2.0-beta |
| --- | --- | --- |
| Avg FPS (5 runs) | 280.9 | 155.2-184.7 (Balanced, default); 186-193 (Ultra) |
| 1 % low (min-max) | 109.1-197.9 | 44.9-153.1 (run 5 hitch burst; 131-153 in runs 1-4) |
| Draw calls peak | 312 | **51** |
| Private working set | 697.3 MB | **510.6-524.3 MB** warm (586.3 cold-shader run) |
| Boot to hub | - | 1.07-1.69 s warm; 1.86 s cold |
| Export size | not built | **122.80 MiB** (exe 99.70 + pck 8.63 + dll 14.40 + content 0.08) |
| Rust tests / gdparse / content / bridge guard | 103 / 37 / 31 / 34 (v0.1.1 tag) | **107 / 41 / 31 / 36** |

**Honest performance note:** average FPS is roughly 35-45 % lower than the v0.1.0-alpha
baseline because the fine-tuned visuals cost frame time on this laptop GPU (Balanced runs
4× MSAA + FXAA + SSIL; Ultra runs 125 % supersampling). The 240 FPS / 144 1 %-low gates are
**not met**; the Performance preset is the fallback. Draw calls fell 84 % and memory fell
25 %.

## Fixed / changed

- `list_drills` version string now reports `0.2.0` (bridge rebuilt; stale test updated).
- `tools/size_gate.py` gained `--export DIR` to measure a real exported folder.
- CI workflow rewritten: Rust tests + clippy + content validation, gdparse, per-OS bridge
  artifacts (Windows `.dll`, Linux `.so`), Godot 4.8-stable headless import + boot checks,
  release exports for Windows and Linux with `size_gate --export`, and artifact upload.
- `CONTRIBUTING.md` now documents the no-Rust workflow for drills, game presets and maps.
- `.gitignore` covers `*.uid`, `*.pck`, `*.log`; scratch logs archived to
  `docs/_archive/logs/`.

## Known gaps `[GAP]`

- Frame-rate gates (240 avg / 144 1 % low) not met on RTX 4050 Laptop with the fine-tuned
  visuals.
- Linux export: preset and CI job exist, but `libgdext_bridge.so` and a Linux host were not
  available here - Linux export exited 1 at the missing `.so`; Linux runtime unverified.
- CI workflow has not yet run on GitHub Actions.
- Exported release template reports 768-774 MB GPU VRAM vs 515.8 MB in the dev run and
  `static_memory_mb = 0.0`; unexplained, not investigated.
- First cold launch of the exported build booted in 3.5 s (over the 3 s target); warm boots
  0.96-1.30 s.
- NVIDIA DLAA, Ray Reconstruction and Reflex are unavailable in Godot 4.8; Godot-native
  equivalents (TAA + supersampling, SSIL, VSync-off) ship instead.
- One 32-frame hitch burst in benchmark run 5 (1 % low 44.9); not reproduced elsewhere.
- `godot/assets/textures/target_shell_albedo.jpg` is unused and still in the tree (deletion
  pending owner OK).
- No automated third-party licence report in CI yet.

## Verification summary

- `cargo test --workspace`: 107 passed / 0 failed. Clippy: core crates clean with
  `-D warnings`; `gdext_bridge` 2 non-fatal warnings.
- `validate_content.py`: 31/31. `check_bridge_usage.py`: 36 checks / 74 refs. gdparse:
  41 files / 0 failures. Size gate: repo 26.86 MB PASS; `dist/windows` 122.80 MB PASS.
- Exported-binary QA smoke: 86 passed / 3 failed on the cold run (boot 3.5 s + 2 FPS gates),
  87 / 2 on the warm rerun (FPS gates only).
- 21/21 drill sweep with R restart and Esc abort; no telemetry rows written by the sweep.

**Full evidence, tables and the GO/NO-GO verdict:** `docs/STATUS.md` §13.
