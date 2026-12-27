# Tests

Python stdlib only, no third-party packages. Run from the repository root with `py -3`
(Windows) or `python3` (Linux/macOS):

```powershell
py -3 tests/check_bridge_usage.py
py -3 tools/validate_content.py content
py -3 tools/size_gate.py
```

## `check_bridge_usage.py`

Static guard for the GDScript ↔ `gdext_bridge` boundary. It does **not** run Godot; it is
the check CI can run before the engine is ever installed.

### 1. Bridge method usage

Scans every `godot/**/*.gd` for dynamic bridge calls and verifies that each method name
exists for the matching class in `godot/bridge_api.txt`:

| Property | Bridge class |
|---|---|
| `input_cal` | `InputCalNode` |
| `runner` | `DrillRunnerNode` |
| `telemetry` | `TelemetryNode` |

Detected forms:

- `input_cal.call("name", ...)`, `runner.call("name")`, `telemetry.call("name")` — also via
  `Services.input_cal.call("name", ...)` and single-quoted names.
- `input_cal.name(...)`, `runner.name(...)`, `telemetry.name(...)` (any name that is not a
  built-in `Node`/`Object` method).
- The same two forms through a local alias, for example:
  - `var telemetry: Node = Ui.bridge(svc, "telemetry")`
  - `var ic: Node = _input_cal()` where `_input_cal()` is a helper that returns
    `Ui.bridge(..., "input_cal")`
  - `_runner = runner` followed by `_runner.call("get_snapshot")`
  - `_input_cal().call("dpi_state")` directly.

Comments are stripped before matching (string literals are respected), and method names
inside string literals are not treated as direct calls.

### 2. Resource references

Every literal

- `preload("res://...")` / `load("res://...")` in `godot/**/*.gd`, and
- `path="res://..."` in `godot/**/*.tscn`

must resolve to an existing file under `godot/`. References containing `%s` are format
templates and are skipped.

### Output and exit code

```
INFO manifest: 3 classes, 46 methods (godot/bridge_api.txt)
INFO scanned: 48 .gd file(s), 12 .tscn file(s) under godot/
INFO 121 bridge call site(s) across 38 manifest method(s) checked
INFO 91 literal res:// reference(s) checked
PASS InputCalNode.convert_sens  <-  godot/ui/views/calibrator_view.gd:1193
...
PASS 91 literal res:// reference(s) resolve under godot/
RESULT PASS - 39 check(s), 0 problems
```

- Exit code `0` on success, `1` on any failure.
- Each `FAIL` line names the file, line, call and the class/method that is not in the
  manifest (or the missing `res://` target).
- Pass `--godot=<dir>` to point the checker at a different Godot project folder.

### When it fails

- **`X.y() is NOT in godot/bridge_api.txt`** — either fix the call to use a manifest method,
  or, if the bridge really needs a new member, add it to `godot/bridge_api.txt` **and** to
  `crates/gdext_bridge` (the Rust contract test asserts the manifest matches
  `gdext_bridge::contract::manifest()`; both must change together).
- **`res://… does not resolve to a file under godot/`** — fix the path or restore the file.
  Paths are relative to `godot/` (the Godot project root).

## Related checks (not in this folder)

- `tools/validate_content.py content` — validates `content/games.toml`,
  `content/weapons.toml` and the 32 `content/drills/NN_*.toml` files against the schema
  rules (schema versions, required ids, archetype per drill number, weapons, maps, presets,
  arena bounds, …). Prints `PASS`/`FAIL` per check and exits non-zero on failure.
- `godot/tests/runtime_smoke.tscn` — in-engine smoke (windowed, needs Godot 4.8 + the
  built bridge): boots `main.tscn`, sweeps all 32 drills, checks the optimizer / settings /
  UI-theme features, the v1.0.0 Sightline branding / component library / toast / profile-code
  checks (`_test_v100_components()`) and the FPS budget, restores the user's `settings.cfg` byte-for-byte and
  prints `SMOKE SUMMARY passed=N failed=M`; the process exit code is the failed count. Run it
  with `OTL_DB_PATH=user://smoke_telemetry.db` so the real `telemetry.db` is never touched.
- `tools/size_gate.py` — download-size budget (base ≤ 350 MB, full ≤ 500 MB); exit `1` when
  over budget.
- `.github/workflows/ci.yml` — runs `check_bridge_usage.py`, then imports and boots the
  project headlessly in Godot 4.8-stable on `ubuntu-latest`
  (`godot --headless --path godot --editor --quit`, then `--quit`).

There are no GDScript unit tests in this folder: engine execution requires Godot 4.3 and the
native `gdext_bridge` library, both of which are set up in CI rather than on contributor
machines.
