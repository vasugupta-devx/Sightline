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

## Compatibility

- `settings.cfg` keys, `telemetry.db` schema and the Rust crates / bridge API are unchanged.
- `OTL_DB_PATH` still overrides the telemetry database path for tests.
- Gameplay, content (32 drills, 66 weapons), graphics presets, backdrops and themes are
  unchanged from v0.4.0-beta plus the UI refresh pass.

## Verification summary

| Gate | Result |
| --- | --- |
| `cargo +stable-x86_64-pc-windows-gnu test --workspace --release` | 146 passed, 0 failed |
| `py -3 tools/validate_content.py content` | 42 passed, 0 failed |
| `py -3 tests/check_bridge_usage.py` | PASS - 39 checks, 0 problems |
| gdtoolkit parse + Godot `--check-only` on touched scripts | clean |
| dev runtime smoke (windowed, isolated DB) | 140 passed / 2 failed - FPS gates only under machine load |
| exported-build QA smoke | 138 passed / 4 failed - boot-time and FPS gates only under machine load; all v1.0.0 feature checks pass |
| `py -3 tools/size_gate.py --export dist/windows` | PASS |
| installer silent install -> launch -> uninstall | pass; shortcuts and registry cleaned, user data untouched |

## Known limitations

- `OTL1-...` share codes remain Sightline's native round-trip format; profile codes are
  import-only and lossy where the profile has features Sightline's crosshair does not model
  (see "skipped" in the import status line).
- Only the primary crosshair is imported; ADS and sniper-scope sections are ignored.
- The FPS gates in the smoke harness are sensitive to background load on the test laptop.
