# Sightline v1.0.0-rc1 - release notes

Release candidate 1 of **Sightline** (formerly Open Tactical Lab). MIT licensed. Not affiliated
with Riot Games, Valve, or Epic Games.

## Highlights

- **Rebrand to Sightline.** Application name, window title, rail wordmark (`SIGHTLINE / AIM
  TRAINER / v1.0.0-rc1`), emblem (`godot/assets/branding/sightline_logo.png`, `.ico` with
  16/24/32/48/64/128/256 px frames, splash `sightline_splash.png`), executable metadata
  (`Sightline.exe`, product `Sightline 1.0.0.0`, company `Sightline Open-Source`, MIT) and
  the installer all use the Sightline identity.
- **Tactile UI component library** (`godot/ui/components/`) replaces the stock controls:
  - `OTLTactileButton` - primary / secondary / ghost variants with hover lift and press squash.
  - `OTLSegmentedPillGroup` - segmented choice chips with a sliding indicator under the
    selected chip (replaces the old `OTLToggleGroup` in the rail, Hub, Settings, Calibrator
    and smoke harness).
  - `OTLSquashToggle` - hand-drawn pill switch with a stretching thumb (replaces every
    `CheckButton`: crosshair dot/outline, low-latency mode, realistic magazines, recoil ghost).
  - `OTLPrecisionSlider` - glowing fill, expanding thumb, value badge and double-click exact
    entry (replaces every `HSlider` in Settings).
  - `OTLAnimatedToast` - bottom-right toast host (info / success / warn / error) wired to
    Settings imports, theme changes, loadout changes and "Settings saved".
- **Valorant-style crosshair profile codes.** Settings -> Crosshair -> Import now accepts
  profile codes such as `0;s;1;P;c;5;h;0;m;1;0l;4;0o;2;0a;1;0f;0;1b;0;S;c;4;o;1` in
  addition to Sightline's own `OTL1-...` share codes. The decoder maps primary inner lines,
  gap, thickness, dot, outlines and colour presets to Sightline's crosshair controls and
  lists anything it cannot represent (outer lines, movement/firing error, ADS/sniper
  sections, non-default line/dot opacity or thickness) as "skipped". Invalid codes are
  rejected with a readable reason and change nothing. Plain-text parsing only - no game
  interaction of any kind.
- **User data folder.** `user://` is now `%APPDATA%\Sightline` on Windows
  (`~/.local/share/Sightline` on Linux) through Godot's custom user dir. On first launch, if
  `settings.cfg` is missing in the new folder, an existing pre-1.0 folder
  (`%APPDATA%\Godot\app_userdata\Open Tactical Lab`, or
  `~/.local/share/godot/app_userdata/Open Tactical Lab`) is copied over once (settings,
  telemetry.db and its WAL/SHM sidecars). Copy only: the old folder is never changed or
  deleted and existing files in the new folder are never overwritten.
- **Windows installer.** `dist/Sightline-Setup-v1.0.0.exe` (Inno Setup 6): per-user install
  by default with an optional all-users dialog, MIT licence page, Start Menu shortcut
  (Desktop optional), post-install "Launch Sightline" checkbox, uninstaller that never touches
  `%APPDATA%\Sightline`.
- **Cinematic render pass (Godot Forward+).**
  - PBR surfaces and targets with clearcoat and sparse flake lacquer; steep parallax occlusion
    mapping on textured surfaces (6 layers on Balanced, 4 on Performance, 8 on Quality/Ultra/Vibrant).
  - 4-split cascaded shadow maps (2 splits on Performance).
  - Dynamic reflections: 24-step screen-space reflections plus a per-arena eye-level reflection
    probe (reflection atlas pool trimmed from 64 to 2 slots; probe memory +19 MB instead of +504 MB).
  - Volumetric fog lit by the key light (real light shafts through gates and cover), analytic
    crepuscular rays in the sky shader per backdrop, stronger multi-level bloom and a warm
    rim/kicker directional light.
  - The target silhouette outline now defaults to `off` - the clean PBR ball is the default look;
    cyan / magenta / yellow / red remain selectable under Settings -> Targets -> Outline.
  - NVIDIA App / overlay onboarding in the README (exe metadata, Direct3D 12 renderer, manual add).
## Compatibility

- `settings.cfg` keys, `telemetry.db` schema and the Rust crates / bridge API are unchanged.
- `OTL_DB_PATH` still overrides the telemetry database path for tests.
- Gameplay, content (32 drills, 66 weapons), backdrops and themes are unchanged from
  v0.4.0-beta plus the UI refresh pass. The five graphics preset names are unchanged; each preset
  now also sets SSR / reflection probe / volumetric fog, POM layer count and shadow split count
  (Performance turns reflections and volumetric fog off).
- An existing `settings.cfg` with `[targets] outline="cyan"` keeps rendering that outline until
  the user picks **Off** (fresh and reset settings default to `off`).

## Verification summary

| Gate | Result |
| --- | --- |
| `cargo +stable-x86_64-pc-windows-gnu test --workspace --release` | 146 passed, 0 failed |
| `py -3 tools/validate_content.py content` | 42 passed, 0 failed |
| `py -3 tests/check_bridge_usage.py` | PASS - 39 checks, 0 problems |
| gdtoolkit parse + Godot `--check-only` on touched scripts | clean |
| gdtoolkit parse / headless import + boot / rebuilt export launch | clean (0 errors, window `Sightline` responding) |
| visual pass: `arena_preview` back-to-back (tac_site_a) | full stack 149.7 / 146.5 fps avg vs 186.4 / 187.5 with reflections + volumetric off (-21 %); SSR 24 steps mean pixel diff 0.01-0.05 |
| dev runtime smoke, pre-visual-pass build (windowed, isolated DB) | 140 passed / 2 failed - FPS gates only under machine load |
| dev runtime smoke, visual-pass build | 137 passed / 5 failed - 3 FPS gates under machine load + 2 checks that assume Balanced/CS2 defaults while the saved profile is `vibrant` / `valorant` |
| exported-build QA smoke, cleaned v1.0.0-rc1 export (final tree) | 136 passed / 6 failed - `boot_under_3s` (5150 ms cold launch), 2 checks that assume Balanced/CS2 defaults while the saved profile is `vibrant`/`valorant`, and the 3 FPS gates (44.5 avg / 39.2 1 % low) under foreign GPU load (97 %) |
| exported-build QA smoke (pre-visual-pass build, historical) | 138 passed / 4 failed - boot-time and FPS gates only under machine load; all v1.0.0 feature checks pass |
| `py -3 tools/size_gate.py --export dist/windows` | PASS - cleaned rebuild: BASE/FULL 123.34 MB (limits 350 / 500 MB); was 233.01 MB with stale files |
| installer silent install -> launch -> uninstall | pass on the final clean build (40,292,588 B, SHA-256 `2837608E...F1DAB2`); installed files match `dist/windows`, shortcuts and registry cleaned, user data untouched |

## Known limitations

- `OTL1-...` share codes remain Sightline's native round-trip format; profile codes are
  import-only and lossy where the profile has features Sightline's crosshair does not model
  (see "skipped" in the import status line).
- Only the primary crosshair is imported; ADS and sniper-scope sections are ignored.
- The FPS gates in the smoke harness are sensitive to background load on the test laptop.
- NVIDIA App listing and the NVIDIA Overlay (Alt+Z) inside Sightline were not observed on the
  author's machine; the README gives the manual "add program" steps `[GAP]`.
- Clean-GPU frame rate for the full cinematic stack was not measured; back-to-back preview runs
  on a busy machine put it at ~150-170 FPS avg on `tac_site_a` `[GAP]`.
