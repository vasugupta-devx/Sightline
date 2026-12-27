# Sightline - `godot/ui/` (glassmorphic design system, six colour themes, tactile components)

Pure Control-node UI for Sightline: **no images or icon assets** in the UI itself (the only
branding image is the rail emblem `res://assets/branding/sightline_logo.png`) - icons are
`_draw()` vector drawing and everything is built in GDScript from `StyleBoxFlat`,
`FontVariation` and two bundled SIL OFL variable fonts in `godot/assets/fonts/`
(`InterVariable.ttf` for UI text, `JetBrainsMonoVariable.ttf` for codes and numeric
readouts). The `godot/ui/` folder itself stays plain text; a `SystemFont` chain is the
fallback when a font file is absent.

Target: **Godot 4.8** (Forward+), `res://` = this `godot/` folder, **1920×1080** base
resolution with `window/stretch/mode="disabled"` so the UI draws at native pixels (1:1, no
content-scale blur). Every `class_name` starts with `OTL`.

```
ui/
  theme/tokens.gd            OTLTokens      colour themes (set_theme), type scale, spacing, radii, durations, fonts
  crosshair_code.gd          OTLCrosshairCode  OTL1-... share-code codec + crosshair profile-code decoder (import only)
  theme/theme_builder.gd     OTLTheme       static build() -> Theme, panel_style(...), card_style(...)
  ui_utils.gd                OTLUiUtils     control factories, formatters, bridge() guard, JSON/dict helpers
  components/tactile_button.gd       OTLTactileButton       primary / secondary / ghost buttons
  components/segmented_pill_group.gd OTLSegmentedPillGroup  segmented chips with sliding indicator
  components/squash_toggle.gd        OTLSquashToggle        pill switch (replaces CheckButton)
  components/precision_slider.gd     OTLPrecisionSlider     slider with value badge + double-click exact entry
  components/animated_toast.gd       OTLAnimatedToast       bottom-right toast host
  widgets/vector_icon.gd     OTLVectorIcon  _draw() icons (crosshair, target, gauge, chart, settings, copy, play, check, warning, arrow)
  widgets/toggle_group.gd    OTLToggleGroup pill / chip selector replacing short dropdowns, signal item_selected(index)
  widgets/ambient_backdrop.gd OTLAmbientBackdrop  vector accent-glow backdrop behind the glass surfaces
  widgets/stat_bar.gd        OTLStatBar     labelled meter with eased fill, optional marker + disabled state
  widgets/heatmap.gd         OTLHeatmap     overshoot heatmap, -3 deg undershoot .. +3 deg overshoot
  widgets/crosshair_preview.gd OTLCrosshairPreview  live settings crosshair preview
  widgets/drill_card.gd      OTLDrillCard   clickable drill card, emits selected(drill_id)
  widgets/recoil_preview.gd  OTLRecoilPreview  real recoil-pattern graph for the selected weapon
  views/play_hub.gd          OTLPlayHub     Instant Play Hub + weapon loadout bar
  views/calibrator_view.gd   OTLCalibratorView  DPI Calibrator + Cross-Game Converter tabs
  views/analytics_view.gd    OTLAnalyticsView   result screen + history + recommendations
  views/settings_view.gd     OTLSettingsView    aim & sensitivity, crosshair, display, graphics, audio, telemetry DB
  app_shell.gd / .tscn       OTLAppShell    nav rail + the four views + preset selector
  hud.gd / .tscn             OTLHud         in-drill overlay: timer, score, crosshair, reset timing, cues, weapon bar + wheel picker
```

Every script preloads its collaborators with `preload("res://ui/...")` constants, so the
scripts do not depend on the global class cache being populated in a particular order.

---

## Tokens — `theme/tokens.gd` (`OTLTokens`)

The palette lives in `static var`s (`Tokens.BG`, `Tokens.ACCENT`, …) and is rewritten in
place by `OTLTokens.set_theme(key)`; the shell calls it, rebuilds the `Theme` and restyles
the chrome when the user picks another theme. Type scale, spacing, radii, durations and the
`HUD_*` colours are `const`s.

| Group | Tokens |
|---|---|
| Surfaces & lines | `BG` (opaque base), `SURFACE_1` (glass cards, alpha ≈ 0.62), `SURFACE_2` (raised controls / chips, alpha ≈ 0.74), `SURFACE_3` (hover / pressed, alpha ≈ 0.84), `BORDER` (hairline glass edge), `BORDER_STRONG`, `SHADOW` |
| Text | `TEXT`, `TEXT_MUTED` |
| Semantic | `ACCENT` (primary / flagship), `ACCENT_2` (secondary highlight), `GOOD`, `WARN`, `BAD` |
| In-drill HUD | `HUD_BG`, `HUD_SURFACE_1..3`, `HUD_BORDER`, `HUD_BORDER_STRONG`, `HUD_TEXT #EEF1F6`, `HUD_TEXT_MUTED`, `HUD_ACCENT`, `HUD_ACCENT_2`, `HUD_GOOD`, `HUD_WARN`, `HUD_BAD` — fixed dark-palette `const`s, identical in every theme (`hud.gd` uses only these, never the themed tokens, so the overlay stays legible over the arena and in Daylight Frost) |
| Type scale | `TYPE_XS 12`, `TYPE_SM 14`, `TYPE_MD 17`, `TYPE_LG 22`, `TYPE_XL 36` |
| Spacing | `SPACE_1 4`, `SPACE_2 8`, `SPACE_3 12`, `SPACE_4 16`, `SPACE_5 24`, `SPACE_6 32` |
| Radii | `RADIUS_SM 6`, `RADIUS_MD 10`, `RADIUS_LG 14` |
| Durations | `DUR_FAST_MS 120`, `DUR_BASE_MS 220` |

Helpers:

- `OTLTokens.ease_out_cubic(t: float) -> float` — the shared easing curve (0..1 in, 0..1 out, clamped).
- `OTLTokens.font_variation(size: int, weight: float, tracking: float = 0.0) -> Font` — cached
  `FontVariation` over `InterVariable.ttf` (wght + opsz axes) with a `SystemFont` fallback.
- `OTLTokens.font(size: int, bold: bool = false) -> Font` — regular (460) or bold (720);
  headings `>= 24` px get a hair of negative tracking.
- `OTLTokens.semibold(size: int) -> Font` — weight 640 for compact labels, caps, chips.
- `OTLTokens.mono(size: int, weight: float = 520.0) -> Font` — cached `FontVariation` over
  `JetBrainsMonoVariable.ttf` for numbers, codes and telemetry readouts (`FONT_MONO_NAMES`
  fallback).
- `OTLTokens.with_alpha(color, alpha) -> Color`, `OTLTokens.mix(a, b, weight = 0.5) -> Color`.

## Theme — `theme/theme_builder.gd` (`OTLTheme`)

- `OTLTheme.build() -> Theme` — builds the whole Theme for the **currently active token
  palette**, so it must be called again after `OTLTokens.set_theme()` (the shell does this in
  `apply_ui_theme()`): `Button` (normal / hover / pressed / focus / disabled), type
  variations **`PrimaryButton`**, **`GhostButton`** and **`ToggleChip`** /
  **`ToggleChipCompact`** (the toggle chips used by `OTLToggleGroup`), `LineEdit`,
  `ItemList` (the hub weapon list: frosted field background, accent-tinted selection, theme
  text colours), `OptionButton`, `PopupMenu`, `PanelContainer`, `TabContainer` / `TabBar`,
  `HSlider`, `CheckButton`, `ScrollContainer` / scrollbars, `Label`, plus
  `SpinBox`/`TextEdit` coverage where needed.
- `OTLTheme.panel_style(surface, radius = 10, border = null, shadow = true) -> StyleBoxFlat` —
  translucent glass panel with a 1 px hairline edge and a soft drop shadow; `border = null`
  uses `OTLTokens.BORDER` at call time.
  `OTLTheme.card_style(surface = null, radius = RADIUS_LG, border = null)` is the elevated
  frosted card (wide 24 px soft shadow) used by `PanelContainer` and `OTLUiUtils.card()`;
  `OTLTheme.field_style(surface, radius = 10, border = null)` is the flat inner field / track
  tint (no shadow) for inputs.

Use as `theme = OTLTheme.build()` on the shell root (the shell does this itself). Add
`theme_type_variation = "PrimaryButton"` or `"GhostButton"` to opt a `Button` into the
accent primary or transparent ghost style. The glass surfaces only read as frosted because
they sit on `OTLAmbientBackdrop` (opaque `BG` fill plus soft accent glows) — there is no
real backdrop blur pass.

## Colour themes — `theme/tokens.gd`

| Key | Label | Accent / accent 2 | Notes |
|---|---|---|---|
| `midnight` (default) | Midnight Amber | `#FFB224` / `#45D6F5` | dark glass, amber glow |
| `aurora` | Aurora Violet | `#B993FF` / `#FF8AD8` | dark glass, violet glow |
| `ocean` | Deep Ocean | `#3FD2FF` / `#62F0C6` | dark glass, cyan glow |
| `ember` | Ember Dusk | `#FF7D5C` / `#FFCF5C` | dark glass, warm glow |
| `forest` | Forest Glass | `#47E3A2` / `#7CD9FF` | dark glass, green glow |
| `daylight` | Daylight Frost | `#1C5FD6` / `#0A86A6` | light frosted theme: pale `BG #E8EDF5`, dark text `#131A28` |

- `OTLTokens.set_theme(key) -> String` rewrites `BG`, `SURFACE_1..3`, `BORDER`,
  `BORDER_STRONG`, `TEXT`, `TEXT_MUTED`, `ACCENT`, `ACCENT_2`, `GOOD`, `WARN`, `BAD`,
  `SHADOW` and the two glow colours in place; returns the normalised key.
- `normalize_theme(key)` (unknown → `midnight`), `theme_key()`, `theme_label(key)`,
  `theme_hint(key)`, `theme_swatch(key) -> Array[Color]` (preview swatches),
  `theme_from_config(cfg) -> String` (reads `[ui] theme` from a `ConfigFile`; missing or
  invalid → `midnight`), `THEME_ORDER`, `THEME_DEFAULT`.

## Utilities — `ui_utils.gd` (`OTLUiUtils`)

| Helper | Purpose |
|---|---|
| `label(text, size = 13, color = TEXT, bold = false)` | styled `Label` |
| `button(text, primary = false)` / `ghost_button(text)` | button with `PrimaryButton` / `GhostButton` variation |
| `hbox(sep = 8)` / `vbox(sep = 8)` | containers |
| `spacer()` | expanding spacer (both axes) |
| `card()` | `PanelContainer` with `ThemeBuilder.card_style` |
| `chip(text, accent = false)` | small rounded tag chip |
| `stat_tile(caption)` | `{root, value_label}` KPI tile |
| `banner(text, tint = WARN, icon_kind = "warning")` | info / warning banner strip |
| `fmt_pct(x, digits = 1)` / `fmt_num(x, digits = 0)` | number formatting (guards non-finite input) |
| `fmt_clock(ms, ceil_seconds = false)` | `mm:ss` from milliseconds |
| `parse_float(text, fallback = 0.0)` | tolerant text → float |
| `parse_dict(raw)` | `JSON.parse_string(raw)` + type check → `Dictionary` (`{}` on failure) |
| `clear_children(node)` | removes and frees all children |
| **`bridge(svc, property_name)`** | **returns `svc.get(property_name)` when it is a `Node`, otherwise `null`** |

### Bridge usage rules (important)

The UI never calls a bridge method directly. Every call goes through `Object.call(name, ...)`
on a guarded property of the `Services` autoload:

```gdscript
func _services() -> Node:
	return get_node_or_null("/root/Services")

func _input_cal() -> Node:
	return Ui.bridge(_services(), "input_cal")
```

- `Services` itself, `Services.input_cal`, `Services.runner` and `Services.telemetry` may
  all be `null` (scene run standalone, or the native `gdext_bridge` library is missing).
  Every view checks for `null` and shows a placeholder instead of crashing.
- Methods are **always** called dynamically: `ic.call("convert_sens", a, b, c)`.
- JSON-returning methods (`list_games`, `list_drills`, `get_drill_meta`, `to_cm360`,
  `export_config`, `dpi_state`, `dpi_submit_pass`, `query_recent`, `recommend`) are parsed
  with `Ui.parse_dict(raw)` (`JSON.parse_string` + type check; `{}` when the bridge returns
  null, an error string, or malformed JSON).
- Every method name used this way is listed in `godot/bridge_api.txt`; `tests/check_bridge_usage.py`
  enforces that. The UI touches only these manifest members:

| Bridge node | Methods used by `godot/ui/` |
|---|---|
| `Services.input_cal` (`InputCalNode`) | `list_games`, `convert_sens`, `to_cm360`, `fov_vfov`, `ads_multiplier`, `export_config`, `dpi_start`, `dpi_submit_pass`, `dpi_cancel`, `dpi_state` |
| `Services.runner` (`DrillRunnerNode`) | `list_drills`, `list_weapons`, `set_weapon`, `get_drill_meta`, `get_snapshot`, `current_drill_id` |
| `Services.telemetry` (`TelemetryNode`) | `recommend`, `query_recent`, `open`, `close`, `is_open` |

Offline placeholders: `"Bridge offline - build gdext_bridge (tools/setup)"` (Play hub,
Calibrator, Settings) and `"Telemetry bridge offline - build gdext_bridge (tools/setup)"`
(Analytics, Settings data section). Run `tools/setup.ps1` / `tools/setup.sh` to install the
native library into `godot/bin/`.

### `Services` contract the shell relies on

```gdscript
# godot/autoload/services.gd (owned by the orchestrator)
var input_cal: Node
var runner: Node
var telemetry: Node
var preset: String = "tac_fps"        # "tac_fps" | "hero_arena" | "battle_royale" | "extraction"
signal preset_changed(key: String)
```

Preset changes are written back with `svc.set("preset", key)` and announced with
`svc.emit_signal("preset_changed", key)`; the Play hub and the shell both listen to
`preset_changed` (connected only when `svc.has_signal("preset_changed")`) so the filter
chip group (`OTLToggleGroup`) and the nav-rail selector stay in sync. A preset selection in the hub does
**not** start a drill; only clicking a card / recommendation / gauntlet shortcut emits
`drill_selected`.

---

## Tactile components (v1.0.0-rc1) - `ui/components/`

The v1.0.0-rc1 views use these components instead of stock `CheckButton` / `HSlider` /
`OTLToggleGroup`. The pre-1.0 widget notes further down are kept for history; `OTLToggleGroup`
(`widgets/toggle_group.gd`) still exists but no view instantiates it.

- **`OTLTactileButton extends Button`** (`components/tactile_button.gd`) - `var variant: String`
  (`"primary"` / `"secondary"` / `"ghost"`, consts `VARIANT_PRIMARY` / `VARIANT_SECONDARY` /
  `VARIANT_GHOST`); hover lifts to 1.03 and a press squashes to 0.96 (skipped when
  `OTLTokens.motion_enabled` is false). Created through `Ui.button(text, primary)` /
  `Ui.ghost_button(text)`.
- **`OTLSegmentedPillGroup extends HFlowContainer`** (`components/segmented_pill_group.gd`) -
  same API as `OTLToggleGroup` (`item_selected(index)`, `add_item`, `clear`, `set_items`,
  `select`, `selected`, `item_count`, `get_item_text`, `set_item_disabled`, `compact`) with a drawn indicator pill that slides under the selected chip
  (`_indicator_rect`, `_indicator_shown`). Views preload it under the alias `ToggleGroup`.
- **`OTLSquashToggle extends Button`** (`components/squash_toggle.gd`) - toggle button drawn as
  a pill track + stretching thumb. Same `toggle_mode` / `button_pressed` / `toggled` surface as
  `CheckButton`; `set_on(on: bool, animate := false)` sets the state silently; `_thumb_t` is
  0 (off) .. 1 (on). Used for crosshair dot / outline, low-latency mode, realistic magazines and
  the recoil ghost trace (5 in Settings).
- **`OTLPrecisionSlider extends Control`** (`components/precision_slider.gd`) - `min_value`,
  `max_value`, `step`, `suffix`, `value` (snaps to the step grid, clamps, emits
  `value_changed(value)` only on a real change); `set_value_no_signal(v)`; double-click opens
  an inline `LineEdit` for exact entry (Enter / focus loss commits, Esc cancels); Left/Right
  (Shift = 5x) step from the keyboard; `static format_number(v)`. Used for every Settings
  slider (8 instances).
- **`OTLAnimatedToast extends Control`** (`components/animated_toast.gd`) - full-rect,
  mouse-ignoring host added last to the shell (`_toasts`, name `"Toasts"`);
  `show_toast(text, kind = "info", duration = 2.4) -> Control` (`info` / `success` / `warn` /
  `error`), `clear_toasts()`, `toast_count()`, `newest_text()`; bottom-right, at most 3 visible.
  Shell API: `toast(text, kind)` / `toast_host()`; views emit `toast_requested(text, kind)`.

**Crosshair profile codes.** `OTLCrosshairCode.decode(raw)` now returns `{ok, cfg, error,
format, skipped}` where `format` is `"otl1"` (Sightline share code) or `"valorant"` (profile
code such as `0;s;1;P;c;5;h;0;m;1;0l;4;0o;2;0a;1;0f;0;1b;0;S;c;4;o;1`). `is_profile_code(raw)`
detects the latter; the profile decoder maps colour preset (`c`), inner lines (`0l`, `0o`,
`0t`, `0g`), dot (`d`, `0z`, `0a`), outlines (`o`, `0f`, `0o`+`0a`) etc. into
Sightline's `{length, gap, thickness, dot, outline, color}` config and lists unrepresentable
features in `skipped` (outer lines, line opacity < 1, vertical length != horizontal length,
movement / firing error, non-default outline or dot thickness / opacity, ADS crosshair, sniper
scope crosshair). ADS and sniper sections are parsed and ignored. Encode still emits `OTL1-`
codes only.

## Widgets

- **`OTLToggleGroup extends HFlowContainer`** (`widgets/toggle_group.gd`, `class_name
  OTLToggleGroup`) — segmented pill selector built from toggle `Button`s in a `ButtonGroup`;
  the replacement for short `OptionButton` dropdowns. API: `signal item_selected(index: int)`,
  `add_item(label, tooltip = "")`, `clear()`, `set_items(labels, tooltips = [],
  keep_index = -1)`, `select(index)` (silent), `selected` property (assigning is silent),
  `item_count`, `get_item_text(i)`, `set_item_disabled(i, disabled)`, `var compact: bool`
  (uses the smaller `ToggleChipCompact` variation). Clicking the already-selected chip is a
  no-op; `item_selected` fires only when the user picks a different chip. Used for the rail
  preset (compact), the hub preset filter (compact), Settings theme / aim game / aspect /
  graphics preset / background, and the Calibrator ruler preset, aspect and aim mode.
- **`OTLAmbientBackdrop extends Control`** (`widgets/ambient_backdrop.gd`, `class_name
  OTLAmbientBackdrop`) — fills the shell with `Tokens.BG` and draws three large soft accent
  glows (accent top-right, accent 2 bottom-left, faint accent bloom mid-left) as stacked
  translucent vector circles (`GLOW_STEPS = 24` per glow, quadratic falloff; **no textures**
  — a `GradientTexture2D` created inside `_draw()` is generated on a worker thread and
  renders as an opaque white placeholder on its first frame). Redraws on resize; call
  `queue_redraw()` after `OTLTokens.set_theme()`.
- **`OTLVectorIcon extends Control`** — `var kind: String` (`crosshair`, `target`, `gauge`,
  `chart`, `settings`, `copy`, `play`, `check`, `warning`, `arrow`, `spark`), `var color: Color`,
  `var size_px: float = 20.0`. Drawn in `_draw()` on a 24-unit design grid.
- **`OTLStatBar extends Control`** — `setup(title, value01, color)`, `set_value(v01)` (animates
  toward the target with ease-out cubic in `_process`), `set_value_text(text)`,
  `set_marker(value01, tick_color)` (e.g. the 3 % drift threshold or reset-discipline marker),
  `set_disabled(reason = "No data")`.
- **`OTLDrillCard extends PanelContainer`** — `setup(d: Dictionary, preset: String = "tac_fps")`
  where `d` is one drill entry from `list_drills`; shows the number badge, title, 2-line
  summary, tag chips, duration + weapon footer; amber accent border when `flagship`.
  Emits `signal selected(drill_id: String)` — a full-card overlay button handles the click.
- **`OTLHeatmap extends Control`** — `set_bias(overshoot_bias_deg: float)` / `clear()`;
  scale −3° (undershoot) to +3° (overshoot) with a marker at the bias.
- **`OTLCrosshairPreview extends Control`** — `apply(length, gap, thickness, dot_enabled,
  color, outline_enabled)`; redraws the live preview at 3× zoom.
- **`OTLDrillPreview extends Control`** (`widgets/drill_preview.gd`) — `configure(axis_key,
  archetype_key = "")` + `set_playing(on)`: a small animated glyph preview of the drill's
  axis/archetype (target dots that move/flick/respawn per axis) drawn in `_draw()`; used on the
  hub hero, the flagship card and drill cards so a drill can be recognised before starting.
- **`OTLScatterPlot extends Control`** (`widgets/scatter_plot.gd`) — `set_shots(shots: Array)`,
  `clear()`, `point_count()`, `hover_info()`; `signal hover_changed(info: Dictionary)`.
  Plots the session's shots on a reaction-time (x) vs. error-distance (y) plane, coloured
  hit / miss / headshot, with a hover read-out; used by Analytics.
- **`OTLSensCurvePlot extends Control`** (`widgets/sens_curve_plot.gd`) — `set_curve(points,
  current_cm360, rec_cm360)`, `clear()`: the optimizer's predicted-score vs. cm/360 curve with
  markers for the current and recommended sensitivity.
- **`OTLBiasHistogram extends Control`** (`widgets/bias_histogram.gd`) — `set_histogram(hist:
  Dictionary)`, `clear()`: the 12-bin overshoot histogram (−3°..+3°) from `sens_report.histogram`.
- **`OTLSensHistoryPlot extends Control`** (`widgets/history_plot.gd`) — `set_history(points:
  Array)`, `clear()`: aim-score history across sessions with the recorded cm/360 annotated.
  *(v0.3.0 note: these new `class_name`s are not yet in the Godot global class cache, so views
  load them via `preload` and type them as `Control`.)*

## Views

### `OTLPlayHub extends VBoxContainer` (`views/play_hub.gd`)

- Header "Instant Play Hub" + subtitle.
- **Loadout bar** ("LOADOUT · WEAPON & RECOIL"): weapon search `LineEdit` + `ItemList` with
  "Drill default — each drill's own weapon" as row 0 followed by every entry of
  `Services.runner.call("list_weapons")` as `"<Name> · <CLASS>"` (filtered live by the search
  text; styled by the theme's `ItemList` entries so it follows light and dark themes);
  an info line with the
  selected weapon's mode (incl. burst count), RPM, damage, headshot multiplier, magazine,
  per-shot pitch/yaw, full-spray climb and reset time; and an `OTLRecoilPreview` graph of
  the real recoil pattern. The selection is persisted to `[weapon] id` in
  `user://settings.cfg` (main.gd also pushes it to `runner.set_weapon`). Choosing
  "Drill default" writes `id = ""`. The bar is hidden while the runner is offline or
  returns no weapons.
- Toolbar: search `LineEdit` (matches title / summary / tags, case-insensitive), preset
  filter chip group `OTLToggleGroup` (`compact`; "All presets" + Tac FPS / Hero Arena /
  Battle Royale / Extraction, synced with `Services.preset` and writing back + emitting
  `preset_changed`), and a
  primary-amber **"Quick Warm-Up"** shortcut button (`_quick_warmup_btn`) that starts
  `20_cold_start_diagnostic_gauntlet` ("Cold-Start Diagnostic Gauntlet") in one click with
  the active preset (`_on_gauntlet_pressed` → `drill_selected`).
- "Recommended next" strip: up to 3 items from `Services.telemetry.call("recommend")` when
  telemetry is available; hidden otherwise.
- **Game-focus pills** (`_game_pill_btns`, value in `_game_filter`): All / VALORANT / CS2,
  filtering the drill list on each drill's `games` metadata; the choice is persisted to
  `[hub] filter` in `user://settings.cfg`.
- **ML Sens Optimizer hero card** (`_build_ml_hero_card`, `_sens_report`): a compact card above
  the drill list showing the optimizer's `sens_report` headline/confidence for the active aim
  profile ("collecting - n more drills" while `status == "collecting"`), with an **Open
  Optimizer** button (`_on_optimizer_pressed` -> `optimizer_requested`). Hidden when the
  telemetry bridge is offline.
- Flagship card pinned first ("FLAGSHIP · Drill 21" + 4 sub-mode chips), then a 3-column
  grid of `OTLDrillCard` for the remaining 27 drills. Cards show the drill's `difficulty`
  badge (WARMUP / COMPETITIVE / PRO) and an `OTLDrillPreview`.
- Signals: `drill_selected(drill_id: String, preset: String)`, `weapon_changed(weapon_id:
  String)` (empty = drill default) and `optimizer_requested` (open the optimizer screen).
- `refresh()` re-queries `list_drills`, `list_weapons` + `recommend` and rebuilds the list
  (keeps search text, filter and weapon selection).
- `set_weapon_selection(weapon_id)` syncs the weapon list + preview without emitting (unknown
  ids fall back to "Drill default"); `_saved_weapon_id()` reads `[weapon] id`.
- Offline: `"Bridge offline - build gdext_bridge (tools/setup)"` with a retry button (the
  loadout bar is hidden too).

### `OTLCalibratorView extends VBoxContainer` (`views/calibrator_view.gd`)

A `TabContainer` with two tabs:

1. **DPI Calibrator** — nominal DPI `SpinBox` (100..32000, default 800), ruler preset
   chip group `OTLToggleGroup` ("10 / 20 / 30 cm (3-pass)" default, "10 cm", "20 cm", "30 cm"),
   Start
   (`dpi_start(nominal, PackedFloat32Array(distances))`), per-pass prompt ("Pass 1 of 3 — move
   the mouse exactly 10.0 cm along the ruler"), raw-capture inputs `counts_x`, `counts_y`,
   `lateral_drift_cm`, "Record pass (Space)" (`dpi_submit_pass(...)`, arguments `counts_x,
   counts_y, lateral_drift_cm` as numbers), "Cancel (Esc)" (`dpi_cancel()`, also enabled while
   a run is active), results (measured DPI, deviation %, compensation multiplier, straight-line
   drift %, retry banner when `needs_retry`), and a drift meter with a 3 % threshold tick. State
   is re-synced from `dpi_state()` when the tab becomes visible and after every call.
   **Keyboard checklist (`_input`):** while a pass is live the raw mouse is captured
   (`_dpi_capturing`); **Esc** stops capture (and fills the captured counts) or cancels the
   wizard when a pass is waiting; **Space** records/locks the pass (ignored while a `LineEdit`
   has focus, and only while a pass is active). A retry banner appears when the vertical drift
   exceeds `DRIFT_LIMIT_PCT` (3 %).
2. **Cross-Game Converter** — from-game / to-game `OptionButton`s and scope `OptionButton`s
   from `list_games` (kept as dropdowns on purpose: 13 games and their scope lists),
   sensitivity + DPI inputs, live outputs (cm/360, in/360, eDPI, converted sens, yaw) via
   `to_cm360` / `convert_sens`; FOV block (HFOV, aspect chips "16:9" / "16:10" / "4:3
   stretched" / "21:9", VFOV via `fov_vfov`); ADS block (aim-mode chips "360° matching" /
   "Monitor 0%" / "Monitor 56.25%" / "Monitor 75%" / "Monitor 100%" → `ads_multiplier`);
   export block — read-only `TextEdit` filled from `export_config(...)["text"]`, label,
   "Copy" (`DisplayServer.clipboard_set`). Recomputes live on every signal. Shows the
   from-game's `yaw_confidence` and `source_note`.

No signals; it is self-contained. Offline: placeholder banner + retry, inputs disabled.

### `OTLAnalyticsView extends VBoxContainer` (`views/analytics_view.gd`)

- Signals: `drill_selected(drill_id: String, preset: String)` (from the "Recommended next"
  buttons) and `aim_change_requested(cfg: Dictionary)` (`{game_id, sens, dpi}` from an optimizer
  apply row; the shell persists it as the active aim profile).
- `show_result(result: Dictionary)` — renders the `drill_finished` result JSON (see
  `docs/bridge_layout.md`): drill title + preset + big score; KPI row (Accuracy %, Headshot
  %, Kills, Avg reaction ms, Best combo, Time); "Axis profile" with 10 `OTLStatBar`s in
  enum order (Accuracy, Reaction, Tracking, Flick Precision, Switching, Angle Clearing,
  Counter-Strafe, Recoil Reset, Tap Cadence, Movement) from `axis_scores[10]`; "Recoil /
  reset timing" bar with a `reset_discipline_pct` marker (plus tap cadence / counter-strafe
  read-outs when present); "Overshoot heatmap" at `overshoot_bias_deg`; then reloads history
  and recommendations. Missing/zeroed fields show a neutral placeholder rather than an error.
- `set_preset(preset: String)` — preferred preset for recommendations/filtering.
- "Shot pattern (scatter)" card: an `OTLScatterPlot` of the just-finished session's shots
  (reaction ms vs. miss/flick error, hover read-out); reads `shots` from the result JSON when
  present and shows a placeholder otherwise.
- "Sensitivity recommendation" card (`_build_sens_card`, `refresh_sens_card()`): the same
  `sens_report` as the optimizer, one row per export game (VALORANT / CS2) with the recommended
  sens, a **Copy** button (`command` -> `DisplayServer.clipboard_set`, 1-click config export)
  and an **Apply to aim profile** button (`_on_sens_apply_pressed` -> `aim_change_requested`).
  Placeholder while the report is `collecting`.
- `refresh_history()` — last 10 sessions from `Services.telemetry.call("query_recent", 10)`.
- Fields read from `result`: `title`, `number`, `preset`, `score`, `shots_fired`, `shots_hit`,
  `heads_hit`, `kills`, `avg_reaction_ms`, `best_combo`, `elapsed_ms` (fallback `duration_ms`),
  `axis_scores`, `reset_discipline_pct`, `tap_cadence_rpm`, `counter_strafe_pct`,
  `overshoot_bias_deg`.
- History timestamps are unix seconds → displayed in UTC (`Time.get_datetime_dict_from_unix_time`).
  Session `accuracy` is accepted on either scale: values ≤ 1.0 are treated as 0..1 and
  multiplied by 100 for display.

### `OTLSensOptimizerView extends VBoxContainer` (`views/sens_optimizer_view.gd`)

The ML Sensitivity Optimizer screen (v0.3.0). Loaded via `preload` in the shell and typed as
`Control` (its `class_name` is not in the Godot global class cache). It builds the request with
**`OTLSensRequest`** (`ui/sens_request.gd`, `class_name OTLSensRequest`) and calls
`TelemetryNode.sens_report` - trainer telemetry only, no game hooking, memory reading or
overlay of any kind.

- `OTLSensRequest`: `aim_profile() -> {game_id, sens, dpi}` (reads `[aim]` from
  `user://settings.cfg`), `targets(input_cal)` (VALORANT + CS2 rows derived from
  `input_cal.list_games()` / `content/games.toml`), `yaw_for(game_id)`,
  `build(input_cal, ab_state = null, …) -> Dictionary`, `fetch(telemetry, input_cal, ab_state =
  null) -> Dictionary`, `display_name(game_id, fallback)`.
- Signals: `ab_round_requested(meta: Dictionary)` and `aim_change_requested(cfg: Dictionary)`.
- Methods: `refresh()` (re-fetch + re-render; re-seeds the A/B candidate when the
  recommendation moves and no pair is pending), `on_ab_round_finished(result: Dictionary)`
  (called by the shell when a drill result carries `ab_round`), `current_report() -> Dictionary`,
  `ab_state() -> Dictionary`.
- Sections rendered from the report: status/confidence bar (`collecting` shows "n more drills"),
  per-game output cards (`_outputs_row` - recommended sens, cm/360, delta, **Copy** command,
  **Apply** -> `aim_change_requested`), predicted-score curve (`_curve_plot`, `OTLSensCurvePlot`),
  overshoot histogram (`_hist_plot`, `OTLBiasHistogram`), history plot (`_history_plot`,
  `OTLSensHistoryPlot`), history rows (`_history_list`), reasons list (`_reasons_list`).
- **Blind A/B loop** (`_ab_run_btn` -> `_on_ab_run_pressed`): pins the candidate at the current
  recommendation, randomises which of the two halves runs first, and emits
  `ab_round_requested({drill_id: "01_static_grid_acquisition", preset: "tac_fps", is_candidate,
  cm360, deg_per_count, round_index, pair})`. `main.gd` starts that drill with the override
  aim model (degrees per count derived from `cm360` and the profile DPI), and on finish the
  shell hands the result back. Two finished halves are judged as a pair (higher score wins,
  equal scores tie), the verdict is revealed in `_ab_reveal_label`, and the wins/ties are sent
  back to `sens_report` as `ab` (the model only uses it after >= 3 comparisons).
- A/B state is persisted in `user://settings.cfg` under `[sens_ab]`: `candidate_cm360`,
  `candidate_sens`, `wins_candidate`, `wins_current`, `ties`, `round`, `pending` (list of
  `{is_candidate, score}`) and `order`.
- `deg_per_count_for_cm360(cm360, dpi) = 360 / ((cm360 / 2.54) * dpi)`.

### `OTLSettingsView extends VBoxContainer` (`views/settings_view.gd`)

Persists to `user://settings.cfg` with `ConfigFile` on every change.

- Signals:
  - `ui_theme_changed(key: String)` → one of `OTLTokens.THEME_ORDER`, already saved to `[ui] theme`
  - `aim_changed(cfg: Dictionary)` → `{game_id, game_name, sens, dpi, deg_per_count}`
  - `crosshair_changed(cfg: Dictionary)` → `{length, gap, thickness, dot, color, outline}`
  - `display_settings_changed(cfg: Dictionary)` → `{aspect, aspect_label, aspect_w,
    aspect_h, enemy_outline_color, fov}`
  - `graphics_changed(cfg: Dictionary)` → `{preset, low_latency, background}`
- `aim_config()`, `crosshair_config() -> Dictionary`, `display_config() -> Dictionary` and
  `graphics_config() -> Dictionary` return the current values at any time (e.g. for the
  HUD/adrenaline wiring after a scene loads). `sync_aim_profile()` re-reads `[aim]` from disk (called by the shell whenever
  Settings is shown, because the Calibrator's "Use as aim profile" also writes it).
- Sections:
  - **Appearance** (first card) — theme chip group `OTLToggleGroup` (`_theme_group`) with the
    six `OTLTokens.THEME_ORDER` entries (label + hint tooltip), a description line
    (`"<Label> — <hint>"`), `OTLTokens.theme_swatch(key)` preview swatches and a small live
    card preview built with the selected theme's `OTLTheme.build()`. Picking a chip saves
    `[ui] theme` and emits `ui_theme_changed(key)`; the shell applies it live.
  - **Aim & Sensitivity** — aim-game chip group `OTLToggleGroup` filled from
    `Services.input_cal.call("list_games")` (falls back to the saved id when offline),
    sensitivity and DPI `LineEdit`s (validated live: sens 0.001–100, DPI 100–12800; fields
    are tidied to the canonical number on commit), a live readout of cm/360, in/360, eDPI and
    degrees-per-count from `input_cal.call("to_cm360", game_id, sens, dpi, 1.0)` (offline
    fallback `deg_per_count = 0.022 * sens`), and a status line ("Active aim model: …" in
    green, or an amber offline note). Every change saves `[aim] game_id / sens / dpi` and
    emits `aim_changed`; main.gd applies it immediately with `runner.set_aim_model`.
  - **Crosshair builder** — length, gap, thickness sliders, dot toggle, colour swatches
    (amber, cyan, white, green, pink, red), outline toggle, live `OTLCrosshairPreview`.
  - **Share code** rows in the crosshair card:
    - **Import code** — mono 14 px `LineEdit` ("Paste an OTL1-… crosshair code") + **Import**
      primary button; Enter (`text_submitted`) or the button runs `OTLCrosshairCode.decode()`,
      applies the crosshair and saves it through the normal settings path. Errors show in the
      status line and nothing is applied.
    - **Your code** — read-only mono 14 px field refreshed on every crosshair change
      (`OTLCrosshairCode.encode()`) + **Copy** ghost button (`DisplayServer.clipboard_set`).
    - Status label below the rows reports the import result or a short share hint.
    - Code format: own `OTL1-<payload>-<check>` (base64url of
      `length|gap|thickness|dot|rrggbb|outline` + 4-hex SHA-256 check), clean-room and **not**
      compatible with any commercial game's share codes. No `settings.cfg` schema change beyond
      the existing `[crosshair]` keys.
  - **Share code** rows in the crosshair card:
    - **Import code** — mono 14 px `LineEdit` ("Paste an OTL1-… crosshair code") + **Import**
      primary button; Enter (`text_submitted`) or the button runs `OTLCrosshairCode.decode()`,
      applies the crosshair and saves through the normal settings path. Errors show in the
      status line and nothing is applied.
    - **Your code** — read-only mono 14 px field refreshed on every crosshair change
      (`OTLCrosshairCode.encode()`) + **Copy** ghost button (`DisplayServer.clipboard_set`).
    - Status label below the rows reports the import result or a short share hint.
    - Code format: own `OTL1-<payload>-<check>` (base64url of
      `length|gap|thickness|dot|rrggbb|outline` + 4-hex SHA-256 check), clean-room and not
      compatible with any commercial game's share codes. No `settings.cfg` schema change
      beyond the existing `[crosshair]` keys.
  - **Display** — aspect / stretch chip group `OTLToggleGroup` (`ASPECT_LABELS`: "Native
    16:9", "4:3 stretched", "16:10", "21:9"; tooltips from `_aspect_tip`) → `ASPECT_KEYS` =
    `native_16_9`, `stretch_4_3`, `aspect_16_10`, `aspect_21_9`;
    enemy outline colour swatches (amber / cyan / magenta / lime); FOV `HSlider` 80..120.
  - **Graphics** — preset chip group `OTLToggleGroup` (short labels `GRAPHICS_PRESET_SHORT`:
    Performance / Balanced [default] / Quality / Ultra / Vibrant, full names as tooltips; see
    the table in `docs/STATUS.md` §11.2 — 3D scale 0.85–1.25, MSAA 2×/4×, FXAA / TAA, SSIL
    bounce light; Balanced is native + 2× MSAA only, no FXAA/TAA/SSIL), "Low-latency mode
    (VSync off)" `CheckButton`, a **Background** chip group `OTLToggleGroup` (short names
    from `_backdrop_short_name`, e.g. "Dusk"; items come from `OTLWorldEnv.BACKDROP_ORDER` +
    `BACKDROP_LABELS`, see `docs/STATUS.md` §12.2), a status line naming the active mode and
    backdrop, and a note
    that NVIDIA DLAA / Ray Reconstruction / Reflex
    are not available in Godot 4.8 (TAA + 125 % supersampling, SSIL and VSync-off are the
    native equivalents). Every change saves `[graphics]` and emits `graphics_changed`;
    `main.gd` applies it live through `_apply_graphics()`.
  - **Audio** — 4 `HSlider`s: Master, SFX, UI, Cues (0..100).
  - **Data** — DB path `LineEdit` (default `user://telemetry.db`), Open / Close buttons →
    `telemetry.call("open", path)` / `telemetry.call("close")`, status label refreshed from
    `telemetry.call("is_open")`.
- **Reset to Defaults** (`_build_reset_section`, button `_reset_btn`, status `_reset_status`) —
  `_on_reset_defaults()` resets the whole in-memory state with `_reset_state_to_defaults()`
  (crosshair `CH_DEFAULT_*`, display `DISPLAY_DEFAULT_ASPECT/FOV`, outline `TARGET_DEFAULT_OUTLINE`,
  audio `AUDIO_DEFAULTS`, aim `valorant / 0.4 / 800`, graphics `balanced` / low-latency off /
  `dusk`, default DB path), saves through `_save_settings()`, rebuilds the widgets from state
  (`_sync_controls_to_state()`), refreshes the previews and status line, and emits each change
  signal once (`aim_changed`, `crosshair_changed`, `display_settings_changed`,
  `graphics_changed`). `_load_settings()` starts from `_reset_state_to_defaults()`, so missing
  keys always fall back to the same defaults.
- `user://settings.cfg` sections: `[aim]` (`game_id`, `sens`, `dpi` — shared
  with the Calibrator), `[crosshair]`, `[display]`, `[graphics]` (`preset`, `low_latency`,
  `background` — one of `OTLWorldEnv.BACKDROP_ORDER`, default `dusk`),
  `[audio]`, `[data]`, `[ui]` (`theme` — one of `OTLTokens.THEME_ORDER`, missing or
  invalid → `midnight`). (`[weapon] id` is written by main.gd from the hub loadout and from
  in-drill mouse-wheel switches.)

## App shell — `app_shell.tscn` → `OTLAppShell extends Control` (`app_shell.gd`)

Minimal scene: one root `Control` with the script attached; everything is built in `_ready()`
with `theme = OTLTheme.build()`.

- Behind everything: `_backdrop` (`OTLAmbientBackdrop`, full-rect, `mouse_filter = IGNORE`)
  filling with `Tokens.BG` plus the soft accent glows; the rail and views are translucent glass
  on top of it.
- Left nav rail: "OTL" wordmark, "Open Tactical Lab", `VERSION_TEXT`, nav buttons with icons
  (Play / Optimizer / Calibrate / Analytics / Settings; the Optimizer uses the `spark` icon)
  that switch the content area in one click, and a compact preset chip group
  (`OTLToggleGroup`, `_preset_option`) at the bottom synced with `Services.preset`.
- Signals:
  - `drill_requested(drill_id: String, preset: String)` — re-emitted from the Play hub and
    Analytics `drill_selected`.
  - `crosshair_changed(cfg: Dictionary)` — forwarded from Settings.
  - `display_settings_changed(cfg: Dictionary)` — forwarded from Settings.
  - `aim_changed(cfg: Dictionary)` — forwarded from Settings.
  - `weapon_changed(weapon_id: String)` — forwarded from the Play hub loadout.
  - `graphics_changed(cfg: Dictionary)` — forwarded from the Settings Graphics card.
  - `ab_round_requested(meta: Dictionary)` — forwarded from the Optimizer; `main.gd` starts
    the blind A/B round with the override aim model.
- Methods:
  - `show_screen(screen: String)` — `"hub"` | `"optimizer"` | `"calibrator"` | `"analytics"` |
    `"settings"` (`SCREENS`, unknown values fall back to `"hub"`); refreshes the hub/optimizer,
    re-targets analytics, or syncs the Settings aim profile on entry; then plays a 0.18 s
    ease-out fade on the incoming view.
  - `sync_weapon_selection(weapon_id: String)` — mirrors the persisted loadout into the hub
    weapon list without emitting.
  - `set_preset(key: String)` — updates the rail selector, the hub filter chips, analytics and
    `Services.preset` (+ emits `preset_changed` when the value actually changed).
  - `current_preset() -> String`.
  - `ui_theme() -> String` — the applied theme key (`midnight` / `aurora` / `ocean` /
    `ember` / `forest` / `daylight`).
  - `apply_ui_theme(key: String) -> bool` — switch the colour theme live: `OTLTokens.set_theme`,
    rebuild `Theme`, redraw `_backdrop`, restyle the rail (`_restyle_chrome`) and rebuild every
    view (`_rebuild_views`). Returns `false` without doing anything when the normalised key is
    already active. Called by `_on_settings_ui_theme_changed` when Settings emits
    `ui_theme_changed`.
  - `on_drill_started(meta: Dictionary)` — hides the shell so the 3D arena + HUD show.
  - `on_drill_finished(result: Dictionary)` — shows the shell; a result carrying `ab_round`
    (blind A/B half) goes back to the Optimizer (`on_ab_round_finished(result)`), anything
    else switches to Analytics and calls `show_result(result)`.
  - `refresh_hub()`, `refresh_optimizer()`, `optimizer_view() -> Control`,
    `analytics_view() -> OTLAnalyticsView`.
  - Applying a sensitivity from the Optimizer or the Analytics card persists `[aim]`
    (game_id, sens, dpi), emits `aim_changed` and refreshes the optimizer and the analytics
    card.

### Expected `main.gd` glue (owned by the orchestrator)

```gdscript
var shell: OTLAppShell                 # app_shell.tscn instance
var hud: OTLHud                        # hud.tscn instance

shell.drill_requested.connect(_on_drill_requested)   # start drill (drill_id, preset)
shell.crosshair_changed.connect(_apply_crosshair)    # cfg dict
shell.display_settings_changed.connect(_apply_display)  # cfg dict
shell.ab_round_requested.connect(_on_ab_round_requested)  # blind A/B half: start drill with override aim model

# while a drill is running
shell.on_drill_started(meta)           # or just shell.visible = false
hud.bind(Services.runner)
# when the runner emits drill_finished(result_json)
hud.bind(null)
result["ab_round"] = my_ab_round_meta  # present only for a blind A/B half -> shell routes it to the Optimizer
shell.on_drill_finished(result)        # result = parsed JSON Dictionary
```

The shell has no hard dependency on `Services` being present: without it, the hub shows
its offline placeholder, the preset defaults to `"tac_fps"`, and Analytics/Settings degrade
to their offline states.

## HUD — `hud.tscn` → `OTLHud extends Control` (`hud.gd`)

`_ready()` sets `mouse_filter = MOUSE_FILTER_IGNORE` and full-rect anchors. `bind(runner: Node)`
attaches (or detaches with `null`) the `DrillRunnerNode`. Each frame `_process` reads
`runner.call("get_snapshot")` and caches `runner.call("get_drill_meta")` JSON, refetching it
only when `runner.call("current_drill_id")` changes. With a null runner (or a snapshot that
is not a `PackedFloat32Array` of at least 43 floats) the HUD hides its labels and clears the
overlay.

Snapshot indices (from `docs/bridge_layout.md`):

| Idx | Meaning | Idx | Meaning |
|---|---|---|---|
| 2 | time remaining ms | 27 | `recoil_reset` |
| 3 | finished | 28 | `reset_timing_ms` |
| 4 | score | 29 | `reset_ready_ms` |
| 5 | shots fired | 30 | `reset_window_ok` |
| 6 | shots hit | 31 | `tap_cadence_rpm` |
| 10 | combo | 33 | `last_hit_head` |
| 18 | `speed_gate_ok` | 34 | `last_reaction_ms` |
| 20 | `spread_deg` | 36 | `on_target` |
| 22 | ammo | 37 | sub-round index |
| 23 | ammo reserve | 38 | sub-rounds total |
| 24 | reloading | 39 | has cue |
|  |  | 40 | cue azimuth deg |
|  |  | 42 | flashed |

Drawn in `_draw()` plus code-created `Label`s:

- top-centre timer `mm:ss` (idx 2); top-left drill title + preset; top-right score (4) and
  combo (10, "×1.05 per stack" hint); bottom-left ammo `ammo / reserve` (22/23) with
  "RELOADING" (24); bottom-right accuracy % (`shots_hit / shots_fired`, 6/5) and last
  reaction ms (34).
- **Drill #21 block** (when the cached meta `number == 21`): "RESET TIMING" meter from
  `reset_timing_ms` (28) against `reset_ready_ms` (29) coloured by `reset_window_ok` (30) /
  `recoil_reset` (27), tap cadence (31) in "taps/min", and "Sub-mode n/4" (37/38).
- **Crosshair** at the viewport centre: gap scales with `spread_deg` (20) as
  `gap_px = tan(deg_to_rad(spread)) * (vh * 0.5) / tan(deg_to_rad(45.0))` clamped to 0..40 px;
  4 lines + dot; `ACCENT` when `on_target` (36), otherwise `TEXT`.
- **Transients**: red miss flash for 80 ms when `shots_fired` rises but `shots_hit` does not;
  hit-marker X for 120 ms when `shots_hit` rises (amber when `last_hit_head` (33)). When the
  same drill restarts (counters drop back), the edge detectors re-arm without firing a stale
  marker.
- **Cue** (39): pulsing chevron rotated by `cue_azimuth_deg` (40) around the centre.
- **Flashed** (42): white overlay at alpha 0.6 drawn above everything else.
- **"STRAFE GATE"** pill bottom-centre: green when `speed_gate_ok` (18), red otherwise.
- **Rhythm cues** (v0.3.0, `_draw_rhythm_cues(centre)`, rising edges only so a held state never
  re-triggers): when `speed_gate_ok` (18) turns true the pill pops and a `GOOD` ring expands
  around it for `GATE_PULSE_MS` (220 ms); when `reset_window_ok` (30) turns true a ring expands
  around the crosshair for `RESET_PULSE_MS` (260 ms, radius 24 → 46 px); when combo (10) rises
  above 1 the combo label brightens toward `ACCENT` and pops 1.16× for `COMBO_PULSE_MS`
  (240 ms). A drill restart clears all three timers and the previous-state flags.
- **Weapon bar** bottom-centre, 40 px above the strafe-gate pill (360 px wide): weapon
  name, "CLASS · MODE · RPM", "N / 19" and "Wheel · switch weapon". `bind(runner)` caches
  the catalogue from `runner.call("list_weapons")` and seeds the id from
  `get_drill_meta().weapon`; `set_weapon(id)` (called by `main.gd` after a live swap)
  updates it.
- **Weapon picker** (transient, 1.6 s then a 300 ms fade): ±4 rows around the current
  weapon, centred row highlighted (`_sb_row_hi`), shown after each wheel switch.

The scene file `hud.tscn` is minimal (`[gd_scene load_steps=2 format=3]`, ext_resource
script, root `Control` named `HUD` with full-rect anchors and `mouse_filter = 2`).

---

## Verification status

> v1.0.0-rc1 (Sightline) status is tracked in `docs/STATUS.md` §16: runtime smoke 140 passed /
> 2 failed under machine load (FPS gates only), exported QA smoke 138 / 4 (boot-time and FPS
> gates only), plus 10 new `v100_*` checks covering branding, component inventory, pill
> indicator alignment, squash toggle, precision slider, toast host, transitions/motion and
> profile-code import. The v0.3.0 numbers below are historical.

Executed on **Godot 4.8.stable** (D3D12 Forward+, 1920×1055 window) and checked headless:

- `gdparse`: all `godot/**/*.gd` parse (48 files at the last pass, 0 failures).
- `tests/check_bridge_usage.py`: every bridge call names a manifest method and every
  literal `res://` reference resolves (37 checks, 110 bridge call sites across 36 manifest
  methods, 91 literal `res://` references, 0 problems).
- `tests/runtime_smoke.tscn` (windowed, self-isolated DB; restores the user's
  `settings.cfg`): 107 of 108 checks pass at v0.3.0 — the only failure is the open
  `fps_avg_ge_240` gate (avg ≈ 219 FPS on Balanced, RTX 4050 Laptop); all 28 drills sweep,
  the metadata checks, the optimizer/A-B/apply checks, the hub filter/hero checks and the
  FPS rhythm/1 %-low checks pass.
- `tests/crosshair_code_test.gd` (headless SceneTree script):
  `godot --headless --path godot --script res://tests/crosshair_code_test.gd` →
  `CROSSHAIR CODE TEST PASS checks=199` (encode/decode round-trips, snapping/clamping,
  whitespace and lowercase tag, tamper/checksum/bad-payload rejection).
- `tests/ui_preview.tscn`: renders hub / calibrator / analytics / settings screenshots;
  used to verify the typography pass and the share-code rows on stills
  (`--out=DIR --tag=NAME [--screens=a,b] [--frames=N] [--code=OTL1-…]`). The run backs up
  and restores `user://settings.cfg` and never writes the real `telemetry.db`.

Not verified: a human walkthrough / motion review, and external rendering on Linux or macOS
(`[GAP]`).

Notes for future edits:

- `get_snapshot()` must return a `PackedFloat32Array` with at least 43 entries; shorter or
  non-array returns are treated as "no data".
- `dpi_submit_pass` on the final pass returns `done: true` (handled before checking
  `active`).
- Telemetry `query_recent` `accuracy` scale (0..1 vs 0..100) is normalised heuristically
  (≤ 1.0 is multiplied by 100).
- `OTLCalibratorView` connects the aspect chip group's `item_selected(int)` to a handler
  typed `value: float`; GDScript converts int → float implicitly.
- The theme can only change through the shell: `apply_ui_theme(key)` rewrites the tokens,
  rebuilds `Theme`, restyles the chrome and rebuilds the views (views capture token colours at
  build time). It is a no-op returning `false` when the normalised key is already active.
  `ui_theme()` returns the applied key. The smoke test uses this to switch to `aurora`,
  check the rebuilt view/theme objects and `[ui] theme`, then switch back to `midnight`.
