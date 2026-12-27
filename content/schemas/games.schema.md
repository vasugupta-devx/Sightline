# `content/games.toml` — schema (v1, locked)

Owned by `crates/input_cal`. Parsed by `input_cal::games::GameDb`. All fields below are required
unless marked *optional*. Unknown fields are rejected (`deny_unknown_fields`) so typos fail loudly.

```toml
schema_version = 1            # integer, must be 1

[[games]]
id = "valorant"               # unique snake_case id, stable across releases (telemetry references it)
name = "VALORANT"             # display name only; never used as a code identifier
family = "tac_fps"            # default genre preset hint: tac_fps | hero_arena | battle_royale | extraction
yaw_deg = 0.07                # degrees of camera rotation per raw mouse count at sensitivity = 1.0
sens_unit = "decimal"         # decimal | percent | legacy_0_1 | m_yaw  (what the user types as "sensitivity")
sens_min = 0.01               # slider / valid range for clamping exported values
sens_max = 5.0
yaw_confidence = "confirmed"  # confirmed | community | approximate  — provenance of yaw_deg
source_note = "Riot-documented yaw; widely corroborated."   # short provenance note shown in UI tooltip
hip_hfov_deg = 103.0          # default horizontal FOV at 16:9 (input to FOV / MDM math, overridable in UI)

[games.export]                # 1-click copy-paste export
label = "VALORANT settings"   # e.g. "CS2 console", "config file"
template = 'MouseSensitivity={sens}'   # placeholders: {sens} {ads_mult} {dpi} {yaw} {fov}

[[games.scopes]]              # 1..n scopes; the first entry is the default hipfire reference
id = "hip"
label = "Hipfire"
zoom = 1.0                    # FOV divisor: tan(ads_hfov/2) = tan(hip_hfov/2) / zoom
```

## Rules

| Rule | Detail |
| --- | --- |
| Yaw | `yaw_deg` is degrees per **raw mouse count** (not per DPI-scaled count). `yaw_deg = m_yaw` for Source-family games. |
| Fortnite | The live game takes X-axis sensitivity as a **percentage** (e.g. `8.5`), so `yaw_deg = 0.005555` and `sens_unit = "percent"`. The legacy 0–1 slider is a separate row `fortnite_legacy` with `yaw_deg = 0.5555`. |
| `custom` | `yaw_deg = 0.022` is the default; the anchor flags `uses_custom_m_yaw = true` so the UI lets the user override `m_yaw` (then yaw = m_yaw, not m_yaw × sensitivity; `sens_unit = "m_yaw"`). |
| Scopes | Every game has at least `hip` (zoom 1.0). Zoom is relative to hip: 1.25 ≈ typical 1× ADS zoom-in, 2.0 ≈ 2×, 3.5–4.0 ≈ sniper. |
| Provenance | Every row carries `yaw_confidence` and `source_note`. "approximate" rows (FOV-dependent or community-measured) are labelled in the UI. |
| Export | `template` may contain `\n` for multi-line output. Unknown placeholders are left verbatim (tested). |

## Harmony checklist (validated by `input_cal` tests)

- 13 game rows minimum: Valorant, CS2, Fortnite (×2), Apex Legends, Overwatch 2, Rainbow Six Siege,
  CoD/Warzone, Marvel Rivals, The Finals, Escape from Tarkov, PUBG, Halo Infinite, custom `m_yaw`.
- Every `id` unique; every `template` only uses the five known placeholders.
- `scopes` strictly ascending zoom, first is `hip` with `zoom = 1.0`.
