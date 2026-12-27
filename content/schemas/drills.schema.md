# `content/drills/NN_*.toml` — schema (v1, locked)

Owned by `crates/sim_core` (`sim_core::config::DrillConfig`). One file per drill, `NN` = 01…32.
Parsed with `deny_unknown_fields`; every field in `[params]` / `[scoring]` / `[presets.*]` is
optional and falls back to the defaults listed below. `crates/sim_core` also ships
`content/weapons.toml`; drills reference weapons by `weapon = "<id>"`.

```toml
schema_version = 1
id = "21_long_range_tap_reset"      # snake_case, unique; file stem should match
number = 21                         # 1..=32
title = "Long-Range Tap & Reset"
archetype = "long_range_tap_reset"  # snake_case DrillArchetype (table below)
summary = "One sentence for the drill card."
tags = ["flagship", "tapping"]
flagship = true                     # pinned at the top of the Instant Play Hub
games = ["valorant", "cs2"]         # non-empty subset of valorant | cs2 (Play hub game-focus pills, optimizer targets)
difficulty = "pro"                  # warmup | competitive | pro (Play hub card badge; 01-06 warmup, 07-20 competitive, 21-28 pro; 29 & 31 competitive, 30 & 32 pro)
duration_s = 60.0                   # drill length in seconds
weapon = "long_range_tap_rifle"     # id in content/weapons.toml
mod_required = ""                   # "" or "grid_cover" (lazy-loaded mod; only Drill #12)
axis = "tap_cadence"                # primary telemetry axis (table below)

[arena]
map = "long_lane_arena"             # tac_site_a | long_lane_arena | cqb_duel_box | vertical_arena
player_spawn = [0.0, 0.0, 0.0]      # meters; +Y up, -Z forward at yaw 0
player_yaw_deg = 0.0
player_pitch_deg = 0.0
bounds_min = [-14.0, 0.0, -70.0]    # player movement clamp
bounds_max = [14.0, 8.0, 6.0]

[params]                            # all optional — defaults in parentheses
target_count = 1                    # (1) simultaneous hittable targets
grid_cols = 3                       # (3) grid layout columns
grid_rows = 3                       # (3) grid layout rows
grid_spacing_m = 1.6                # (1.6) grid pitch
grid_center = [0.0, 1.6, -8.0]      # ([0,1.6,-8]) grid centre offset from player spawn
line_half_width_m = 6.0             # (6.0) horizontal half-width for head-line layouts
target_radius_m = 0.35              # (0.35) body hit-sphere radius
head_radius_m = 0.13                # (0.13) head hit-sphere radius; 0 disables head shots
head_offset_m = 0.32                # (0.32) head centre above body centre
target_hp = 0.0                     # (0.0) 0 = weapon damage only; > 0 overrides target HP
spawn_min = [-5.0, 1.2, -14.0]      # ([-5,1.2,-14]) random-spawn box, relative to player spawn
spawn_max = [5.0, 2.4, -8.0]        # ([5,2.4,-8])
min_spacing_m = 1.2                 # (1.2) minimum distance between simultaneous targets
respawn_delay_s = 0.15              # (0.15) delay before a killed/hidden target is replaced
strafe_amplitude_m = 0.0            # (0.0) lateral oscillation amplitude (0 = static)
strafe_period_s = 2.0               # (2.0) oscillation period
approach_speed_mps = 0.0            # (0.0) > 0: target advances along +Z toward the player
target_speed_mps = 0.0              # (0.0) constant lateral speed (tracking / projectile lead)
bot_peek_ms = 0                     # (0) > 0: exposed window; targets hide afterwards
bot_hidden_ms = 600                 # (600) hidden time between exposures
initial_delay_ms = 0                # (0) delay before the first exposure
ads_zoom = 1.0                      # (1.0) scope FOV divisor used for this drill (1.0 = hipfire)
reaction_window_ms = 700            # (700) hits later than this are "late" (multiplied by late_hit_multiplier)
deadzone_speed_mps = 0.35           # (0.35) counter-strafe deadzone; shots above it are inaccurate
projectile_speed_mps = 0.0          # (0.0) 0 = hitscan; > 0 = travelling projectile (lead required)
preaim_steps = 6                    # (6) angles on the crosshair-placement path (Drill 7)
preaim_step_ms = 900                # (900) time budget per angle
audio_cues = 0                      # (0) > 0: targets are cued by 3-D audio only (Drill 9)
peek_style = "alternate"            # ("alternate") jiggle | shoulder | wide | alternate (Drill 8)
sub_mode = ""                       # ("") Drill 21: one_tap_50m | two_round_burst | long_lane_duel | tap_cadence
sequence_len = 6                    # (6) gauntlet mini-rounds (Drill 20)
zone_count = 3                      # (3) zones in the rotation (Drill 16)
script_speed_scale = 1.0            # (1.0) scales scripted bot timing (double-peeks, flash turns)

[scoring]
points_per_hit = 10.0               # (10.0)
points_per_kill = 100.0             # (100.0)
combo_bonus_per_stack = 0.05        # (0.05) +5% score per combo stack, capped at +100%
miss_time_penalty_ms = 0            # (0) ms removed from the clock per missed shot
late_hit_multiplier = 0.5           # (0.5) hit score multiplier when slower than reaction_window_ms

[presets.tac_fps]                   # any subset of tac_fps | hero_arena | battle_royale | extraction
label = "Tactical FPS"
duration_s = 60.0                   # optional override
target_hp_scale = 1.0
target_radius_scale = 0.85          # smaller targets
target_speed_scale = 0.8            # slower bots (faster if > 1)
exposure_scale = 0.9                # shorter bot_peek_ms
reaction_window_scale = 0.9
score_multiplier = 1.0
notes = "Shown in the UI as the preset description."
```

## Archetypes (`archetype` → `DrillArchetype`, snake_case)

| # | Archetype | # | Archetype |
| --- | --- | --- | --- |
| 1 | `static_grid_acquisition` | 12 | `rapid_cover_build_edit` |
| 2 | `micro_flick_head_line` | 13 | `camera_offset_peek_advantage` |
| 3 | `smooth_linear_tracking` | 14 | `close_quarters_burst_confirm` |
| 4 | `reactive_strafe_tracking` | 15 | `verticality_high_ground_retake` |
| 5 | `multi_target_switching` | 16 | `zone_third_party_rotation` |
| 6 | `angle_hold_reaction` | 17 | `velocity_gate_counter_strafe` |
| 7 | `pre_aim_pathing` | 18 | `recoil_trace` |
| 8 | `peek_cover_discipline` | 19 | `moving_target_projectile_lead` |
| 9 | `spatial_audio_to_angle` | 20 | `cold_start_diagnostic_gauntlet` |
| 10 | `outnumbered_isolation` | 21 | `long_range_tap_reset` |
| 11 | `utility_flash_turn_react` | | |

## Archetypes 22–28 (v0.3.0 Tactical Lab drills)

| # | Archetype | # | Archetype |
| --- | --- | --- | --- |
| 22 | `multi_angle_site_clear` | 26 | `anti_trade_multi_peek_timing` |
| 23 | `pistol_round_eco_spam` | 27 | `jiggle_peek_info_one_tap_punish` |
| 24 | `bolt_sniper_flick_rezoom` | 28 | `live_dynamic_recoil_burst_transfer` |
| 25 | `smoked_choke_spam_audio_confirm` | | |

## Archetypes 29–32 (v0.4.0 shotgun drills)

| # | Archetype | Map | Weapon | Difficulty | Axis |
| --- | --- | --- | --- | --- | --- |
| 29 | `close_quarters_pellet_snap` | `cqb_duel_box` | `cs_shotgun_pump` | competitive | accuracy |
| 30 | `tight_angle_ambush_punish` | `tac_site_a` | `cs_shotgun_compact` | pro | reaction |
| 31 | `multi_entry_choke_hold` | `tac_site_a` | `vl_shotgun_auto` | competitive | switching |
| 32 | `vertical_drop_shotgun_duel` | `vertical_arena` | `vl_shotgun_pump` | pro | movement |

All four are 60 s drills with `games = ["valorant", "cs2"]`, `flagship = false`, `mod_required = ""`,
`target_hp = 90.0` and all four presets; they field multi-pellet shotguns (see
`content/schemas/weapons.schema.md` → `[weapons.pellets]`).

`games` and `difficulty` are required on every drill (the validator rejects a missing or empty
`games` list, duplicates, unknown game ids and any `difficulty` outside the three allowed values).
`games` only names games as data ids — never put a game or commercial weapon name in a title,
summary, tag or file name; use descriptive names (`bolt_sniper_flick_rezoom`, not a retail
weapon name).

## Axes (`axis` → `sim_core::Axis`)

`accuracy`, `reaction`, `tracking`, `precision` (overshoot/undershoot bias), `switching`,
`angle_clearing`, `counter_strafe`, `recoil_reset`, `tap_cadence`, `movement`.

## Preset merge rule

`DrillConfig::for_preset(preset)` returns an `EffectiveConfig`:
`duration_s = preset.duration_s.unwrap_or(base)`, and in `params`:
`target_radius_m *= target_radius_scale`, `target_hp *= target_hp_scale`,
`strafe_period_s /= target_speed_scale`, `target_speed_mps *= target_speed_scale`,
`approach_speed_mps *= target_speed_scale`, `bot_peek_ms = (bot_peek_ms as f32 * exposure_scale) as u32`,
`reaction_window_ms = (reaction_window_ms as f32 * reaction_window_scale) as u32`.
Presets absent from a file fall back to the base values. All four presets must resolve for all 32 drills.
