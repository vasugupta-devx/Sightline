# Open Tactical Lab v0.3.0-beta - Release Notes (draft)

**Release date:** 2026-12-25 · **License:** MIT (code) / CC0-1.0 (procedural assets) ·
**Tag:** `v0.3.0-beta` ("Open Tactical Lab v0.3.0 — Valorant/CS2 Focus, ML Sensitivity
Optimizer & Interactive UX")

Open Tactical Lab is a clean-room, fair-play FPS aim and game-sense trainer. This release
sharpens it for tactical-FPS players (VALORANT / CS2), adds a local ML sensitivity optimizer
with a blind A/B test, and makes the analytics and HUD more interactive - while keeping the
fine-tuned visuals and reclaiming frame rate on the Balanced preset.

## Highlights

- **28 drills (was 21) with VALORANT / CS2 focus.** Seven new archetypes: #22 Multi-Angle Site
  Clear, #23 Pistol-Round Eco Spam, #24 Bolt-Sniper Flick & Re-Zoom, #25 Smoked Choke Spam +
  Audio Confirm, #26 Anti-Trade Multi-Peek Timing, #27 Jiggle-Peek Info + One-Tap Punish,
  #28 Live Dynamic Recoil Burst Transfer. Every drill carries `games = [...]` and
  `difficulty` (`warmup` / `competitive` / `pro`), shown as a card badge. The Play hub has
  **All / VALORANT / CS2** filter pills.
- **ML Sensitivity Optimizer** (`crates/sens_ml`, `TelemetryNode.sens_report`, model
  `ridge-ewma-v1`). Learns only from your own trainer sessions (≥ 3 sessions and ≥ 12 shots):
  EWMA micro/mid/wide overshoot buckets + regression of aim score on sensitivity + A/B
  posterior → recommended cm/360 step capped at ±12 %, confidence 0–100, predicted gain, a
  25-point predicted-score curve, a 12-bin overshoot histogram, per-session history and
  plain-language reasons. Outputs per-game sensitivity for **VALORANT** and **CS2** with a
  copy-paste config text (**Copy**) and **Apply to aim profile**.
- **Blind A/B test.** "Run blind A/B" plays Drill #01 at the current vs. recommended
  sensitivity in randomised order (the candidate is never revealed during the round), judges
  the pair by score and feeds the win/tie/loss tally back into the model (active at ≥ 3
  comparisons). State persists in `settings.cfg` under `[sens_ab]`.
- **Interactive UX.** Play hub optimizer hero card + game pills; Optimizer screen (nav rail
  gains an **Optimizer** entry); Analytics shot-pattern scatter plot (reaction ms vs. error,
  hover read-out) + sensitivity recommendation card; HUD **rhythm cues** (strafe-gate pop and
  ring, clean-recoil-reset ring around the crosshair, combo-label pop - rising edges only);
  animated drill previews on cards.
- **Leaner Balanced graphics preset.** Balanced now runs **native resolution + 2× MSAA only**
  (no FXAA, TAA or SSIL): avg FPS 187–219 (mean 201.7) and 1 % low 167–198 over 5 clean runs,
  with **zero frames over 8 ms**; the former 4× MSAA + FXAA config measured 177.3 avg /
  137.2 1 % low in the same harness. **Ultra is untouched**; PBR textures, lighting, SSAO,
  glow, sky and targets stay on every preset.
- **Clean-room rename.** Drill #24 is `bolt_sniper_flick_rezoom` ("Bolt-Sniper Flick &
  Re-Zoom"); titles, summaries, tags and file names carry no game or commercial weapon names -
  game ids appear only as data (`games = [...]`, `content/games.toml`) and in docs.
- **Schema v2 telemetry** (migrates older databases in place): `shots.overshoot_deg`,
  `shots.flick_deg`, `sessions.sens_cm360`.

## Safety (non-negotiable)

Standalone application only. **No live game hooking, memory reading, DLL injection or process
overlay for Valorant, CS2 or any other game.** The optimizer and the A/B test read only this
trainer's own `telemetry.db`; "export" means a number plus copy-paste config text on the
clipboard that you enter in the game's own settings. Vanguard / VAC / EAC safe by construction.

## Measured on RTX 4050 Laptop (1920×1055, D3D12 Forward+, Godot 4.8-stable) `[MEASURED]`

| Metric | v0.2.0-beta | v0.3.0-beta |
| --- | --- | --- |
| Avg FPS, Balanced (smoke 4 s window) | 155.2–184.7 (4× MSAA + FXAA) | **187.0–218.8**, 5 runs, mean 201.7 (native + 2× MSAA) |
| 1 % low FPS, Balanced | 44.9–153.1 (131–153 in runs 1–4) | **166.9–198.3**, mean 182.7 |
| Worst frame / frames > 8 ms | - | 133.4–192.7 FPS worst; **0 frames > 8 ms** (max 5.19–7.50 ms) |
| Draw calls peak (in drill) | 51 | 57 (primitives 12,164–12,272) |
| Static memory | 130.7 MB | 122.1 MB max |
| GPU VRAM (dev, Balanced boot) | 515.8 MB peak (textures 319.1) | 489.1 MB peak (textures 251.2) |
| Boot to hub (warm) | 1.07–1.69 s | 1.01 s (total incl. shader pre-warm 1.83 s); cold-shader 1.60 s / 4.37 s |
| Rust tests / gdparse / content / bridge guard | 107 / 41 / 31 / 36 | **129 / 48 / 38 / 37** |
| Windowed smoke (dev) | 86/3 (cold exported), 87/2 warm | **107 / 108** (only `fps_avg_ge_240` fails) |
| Exported Windows folder | 122.80 MiB | **123.08 MiB** (129,055,551 B, 36 files) - size gate PASS |
| Exported-binary QA (release template, saved Ultra preset) | 87/2 | **108 / 108** - avg 257.7, 1 % low 230.8, worst 209.0, 0 frames > 8 ms |

**Honest performance note:** the 1 %-low gate (≥ 144) now passes on Balanced; the 240 average
gate is still **not met** in the dev binary on Balanced (187–219), while the exported release
binary at the saved Ultra preset measured 257.7 avg / 230.8 1 % low with 108/108 smoke checks. FXAA-only measured 209.5 avg but a worse 1 % low (154.2,
worst frame 136.4); TAA-only measured 194.5 avg / 180.6 1 % low. The benchmark series' warm
runs were discarded because another project on the machine was running GPU jobs (GPU at 100 %,
5.3 GB) during them; see `docs/STATUS.md` §14.3.

## Known gaps `[GAP]`

- `fps_avg_ge_240` in the dev harness: avg 187–219 FPS on Balanced vs the 240 target on this
  laptop GPU (the exported release binary at the saved preset clears it: 257.7 avg).
- Linux export and runtime unverified (no `.so` / Linux host here); CI workflow still not
  run on GitHub Actions.
- NVIDIA DLAA / Ray Reconstruction / Reflex unavailable in Godot 4.8 (Godot-native
  equivalents ship).
- Exported build's VRAM reporting was unexplained in v0.2.0 (dev runs report correctly).
- `godot/assets/textures/target_shell_albedo.jpg` (unused) still awaiting owner OK to delete.
- Pre-existing `content/games.toml` scope labels ("AWP / SSG") and the `awp` negative test in
  `crates/input_cal` were not renamed.
- No automated third-party licence report in CI; no git commit/tag (not a git repo).

## Verification summary

- `cargo test --workspace --release`: **129 passed / 0 failed** (after the #24 rename).
- `validate_content.py`: **38/38**. `check_bridge_usage.py`: **37 checks / 110 call sites /
  36 methods / 91 res:// refs**, 0 problems. gdparse: **48 files / 0 failures**.
- Windowed smoke (dev): **107/108** (only `fps_avg_ge_240`); 28/28 drill sweep, metadata,
  optimizer, A/B, apply, hub pills/hero, scatter, rhythm cues all PASS.
- Size gate: repo 27.19 MB base / 27.29 MB full; export 123.08 MiB - PASS.
- Exported-binary QA: **108/108** on the Windows release template at the saved preset.
- Bridge rebuilt: `gdext_bridge.dll` 15,283,200 B, SHA-256 `89357A61E4258A67…`.
- User `settings.cfg` (original hash) and real `telemetry.db` verified unchanged at the end.

**Full evidence, tables and the GO/NO-GO verdict:** `docs/STATUS.md` §14.
