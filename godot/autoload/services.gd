extends Node
## Autoload `Services` (available at `/root/Services`).
##
## Holds the three native bridge nodes and the active genre preset. `main.gd` fills the
## bridge references in `_ready()`; they stay `null` when the gdextension is missing, and
## every caller is expected to go through `OTLUiUtils.bridge(svc, "runner")` (null-safe).
##
## Preset changes are written with `svc.set("preset", key)` and announced with
## `svc.emit_signal("preset_changed", key)` by `OTLAppShell`.

signal preset_changed(key: String)

var input_cal: Node = null
var runner: Node = null
var telemetry: Node = null

## "tac_fps" | "hero_arena" | "battle_royale" | "extraction"
var preset: String = "tac_fps"
