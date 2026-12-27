# Contributing to Sightline

(Formerly Open Tactical Lab - crate names, `OTL*` class names and `OTL_DB_PATH` keep their
historical names; user-facing branding is **Sightline**.)

Thanks for helping build an open, fair-play aim trainer. Please read the clean-room rules first —
they are what keep this project safe to use alongside any game.

## Clean-room rules

1. **No game assets.** Do not commit textures, models, sounds, fonts, map geometry or UI art copied
   from, traced from, or "recreated as closely as possible to" any commercial game.
2. **No trademarked names in code or assets.** Weapons, maps, drills, shaders and files use
   descriptive names (`long_lane_rifle`, `tac_site_a`, `cqb_box_arena`). Game names are allowed only
   as data rows in `content/games.toml` (sensitivity reference values) and in documentation.
3. **No process interaction.** Nothing in this repository may read another process's memory, inject
   code, install hooks, overlay another window, or synthesise input for another application.
   This covers the ML sensitivity optimizer too: it learns only from this trainer's own
   `telemetry.db` sessions and exports a sensitivity value or config snippet - it never reads,
   queries or attaches to a game client (Vanguard / VAC / EAC safe by construction).
4. **License:** contributions are accepted under MIT (code) and CC0-1.0 (procedural assets,
   shaders, textures).

## What you need (most contributors need no Rust)

| You want to change… | Needs Rust? | Needs Godot 4.8? |
| --- | --- | --- |
| A drill (`content/drills/NN_*.toml`) | no | only to play-test |
| A game preset (`content/games.toml`) | no | only to play-test |
| An arena (`godot/maps/`) | no | yes |
| UI (`godot/ui/`) | no | yes |
| `crates/*` (simulation, calibration, telemetry, ML optimizer, bridge) | yes (Rust 1.87+) | to test the bridge |

**Without Rust, get the prebuilt bridge library:**

- Run `tools/setup.ps1` (Windows) or `tools/setup.sh` (Linux/macOS): it installs
  `godot/bin/gdext_bridge.dll` or `godot/bin/libgdext_bridge.so`, downloading the CI artifact
  and only falling back to `cargo build` if the download fails.
- Or download the `gdext_bridge-windows-x64` / `gdext_bridge-linux-x64` artifact from the latest
  GitHub Actions run and drop the library into `godot/bin/`.

Run the game with `godot --path godot` (Godot **4.8-stable**, standard build, .NET not required).
On Windows PowerShell, use `py -3` instead of `python` if `python` is a broken alias.

## Contracts are locked first

`content/schemas/` and the public types in `crates/sim_core/src/traits.rs`,
`crates/input_cal/src/lib.rs` and `crates/telemetry/src/lib.rs` are **shared contracts**. Changing
one is a cross-cutting change: update the schema doc, the Rust type, the TOML data and the tests in
the same pull request, and call it out in the description.

Folder ownership (keeps parallel work conflict-free):

| Area | Paths |
| --- | --- |
| Input calibration | `crates/input_cal/`, `content/games.toml` |
| Simulation & drills | `crates/sim_core/`, `content/weapons.toml`, `content/drills/` |
| Telemetry | `crates/telemetry/` |
| ML sensitivity optimizer | `crates/sens_ml/` |
| Godot bridge | `crates/gdext_bridge/` |
| Graphics, maps, mods | `godot/renderer/`, `godot/maps/`, `godot/mods/grid_cover/` |
| UI, CI, test harness | `godot/ui/`, `.github/workflows/`, `tests/`, `tools/` |

## Definition of done for a PR

```bash
# Always (no Rust needed):
py -3 tools/validate_content.py content     # 42 checks: 32 drills, games/difficulty metadata, weapon schema v2, cross-references
py -3 tests/check_bridge_usage.py           # every bridge call / res:// path resolves
py -3 tools/size_gate.py                    # repo base <= 350 MB, full <= 500 MB

# If you touched GDScript (gdtoolkit 4.8.0: pip install gdtoolkit==4.8.0):
python -m gdtoolkit.parser godot/ui/views/play_hub.gd

# If you touched crates/ (Rust 1.87+):
cargo test --workspace                      # 146 tests
cargo clippy -p input_cal -p sim_core -p telemetry -p sens_ml --all-targets -- -D warnings
cargo clippy -p gdext_bridge --all-targets
cargo build --release -p gdext_bridge       # then copy target/release/gdext_bridge.dll to godot/bin/

# With Godot 4.8 on PATH:
godot --headless --path godot --import
godot --headless --path godot --quit        # must log "Initialize godot-rust" and "shader warm-up finished"
```

The same gates run in `.github/workflows/ci.yml` (`rust-tests`, `gdparse`, `build-gdext`,
`godot-headless`, `size-gate`, `release-export`). You can also run the in-engine smoke harness
while playing: `godot --path godot res://tests/runtime_smoke.tscn` (windowed, ~1 min; it isolates
its own telemetry DB and restores your `settings.cfg`).

## Adding a drill (no Rust)

1. Copy the nearest existing `content/drills/NN_*.toml`, renumber it (the file name must be
   `NN_<id>.toml` with a two-digit number, and `number` inside must match), keep
   `schema_version = 1`. The field reference is `content/schemas/drills.schema.md`.
2. Pick `archetype` from an existing behaviour in `crates/sim_core/src/traits.rs` (`DrillArchetype`)
   and set `params.*` to tune it. The archetype for each drill number is listed in
   `content/schemas/drills.schema.md`; reusing an existing archetype needs no code change.
   Adding a brand-new archetype means adding a behaviour module, a test, and a row in the schema
   doc (that part needs Rust).
3. Set `weapon` to an id from `content/weapons.toml` and `map` to one of `tac_site_a`,
   `long_lane_arena`, `cqb_duel_box`, `vertical_arena`. `mod_required = "grid_cover"` is only
   valid on Drill #12; `flagship = true` is only valid on Drill #21. Give `duration_s > 0`, a
   valid `axis`, a non-empty `games = [...]` list (ids from `valorant`, `cs2` only as data),
   `difficulty` = `warmup` | `competitive` | `pro`, and all four
   `[presets.tac_fps|hero_arena|battle_royale|extraction]` blocks with `label` and `notes`.
   Keep titles, summaries, tags and file names descriptive - no game or commercial weapon names.
4. Run `py -3 tools/validate_content.py content` — it must print PASS with your new file counted.
   The Rust loader test (`cargo test -p sim_core`) also picks up every `content/drills/*.toml`
   automatically if you want to be sure.
5. Play-test it from the Play hub. Every drill must respond to **R** (restart) and **Esc** (abort).

Note: the validator currently enforces **exactly 32** drill files numbered `01`..`32`.
Adding a 33rd drill is therefore a contract change: extend the per-number archetype list in
`tools/validate_content.py` and `content/schemas/drills.schema.md`, add the archetype to
`crates/sim_core`, the title table in `crates/telemetry/src/recommend.rs` and the metadata test
in `godot/tests/runtime_smoke.gd` in the same PR.

## Adding or editing a game preset / sensitivity row (no Rust)

- Edit `content/games.toml`, schema in `content/schemas/games.schema.md`. Every game row needs
  `schema_version = 1`, a unique `id`, `yaw_confidence` (`confirmed`, `community` or
  `approximate`), a non-empty `source_note`, scopes starting with `hip` (zoom `1.0`) and
  ascending zoom, `0 < sens_min < sens_max`, and an `export_template` using only the
  placeholders `{sens}`, `{ads_mult}`, `{dpi}`, `{yaw}`, `{fov}`.
- Game names are allowed **only** as data rows here and in docs — never in code, assets or file
  names.
- Round-trip conversion tests live in `crates/input_cal` and must pass to `< 0.001` relative
  error; run `cargo test -p input_cal` if Rust is installed (CI runs it regardless).
- Validate: `py -3 tools/validate_content.py content`.

## Adding or editing an arena / map (no Rust)

- Arenas are Godot scenes under `godot/maps/` (see `godot/maps/README.md` if present, and the
  existing `tac_site_a`, `long_lane_arena`, `cqb_duel_box`, `vertical_arena`). Drills reference
  them by `map = "<id>"` in their TOML and by arena bounds in `[arena]`.
- Build geometry from clean-room primitives and instanced meshes: batched arenas keep draw calls
  under 60. Do not import multi-megabyte textures; surface detail comes from the four generated
  albedo tiles in `godot/assets/textures/` and the procedural `surface_pbr.gdshader`.
- Preview an arena without playing: `godot --path godot res://tests/arena_preview.tscn` (it
  prints draw calls / primitive counts per arena and can render a screenshot per backdrop).
- If you add a new map id, add it to the allowed `map` set in `tools/validate_content.py` and
  `content/schemas/drills.schema.md`, and check the drill sweep still loads all drills.

## UI work

UI work follows the design tokens in `godot/ui/theme/tokens.gd`; no hard-coded hex colours.
Use the tactile component library in `godot/ui/components/` instead of stock controls where
one fits: `OTLTactileButton` (via `Ui.button()` / `Ui.ghost_button()`),
`OTLSegmentedPillGroup` for short choice rows (preload alias `ToggleGroup`),
`OTLSquashToggle` for on/off settings, `OTLPrecisionSlider` for numeric settings and
`OTLAnimatedToast` (the shell's `toast()` helper) for confirmations. Decorative motion must
respect `OTLTokens.motion_enabled` so drills stay still.
`godot/ui/README.md` documents each view, its signals and the bridge calls it makes. Use
`godot/tests/ui_preview.tscn --screens=hub,calibrator,settings` to render screenshots; it backs
up and restores `user://settings.cfg` and never writes the real `telemetry.db`. After UI edits
run `godot --path godot res://tests/runtime_smoke.tscn` and gdparse on the files you touched.

## Building the Windows installer

`installer/sightline.iss` packages `dist/windows/` (Sightline.exe, Sightline.pck,
gdext_bridge.dll, content/) with Inno Setup 6 (`winget install JRSoftware.InnoSetup`):

```powershell
powershell -ExecutionPolicy Bypass -File tools/build_installer.ps1     # -> dist/Sightline-Setup-v1.0.0.exe
```

The script locates ISCC.exe, passes `/DAppVersion=1.0.0` and prints the installer size and
SHA-256. Keep the `AppId` GUID stable across releases so upgrades and the uninstaller find the
same install. Never add `%APPDATA%\Sightline` (settings, telemetry, logs) to
`[UninstallDelete]` - user data survives upgrades and uninstalls.

## Commit style

Conventional commits (`feat(sim_core): …`, `fix(input_cal): …`, `docs: …`). Keep the CI size gate in
mind: procedural shaders and instanced geometry only, no multi-megabyte textures. The base install
budget is 350 MB (500 MB with all maps); `tools/size_gate.py --export dist/windows` checks a real
export folder.
