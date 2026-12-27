# `content/weapons.toml` — schema (v2, locked)

Owned by `crates/sim_core` (`sim_core::weapons::WeaponDb`, `WEAPON_SCHEMA_VERSION = 2`).
Values are **original game-design numbers** tuned for training, not copies of any commercial
weapon's data. Schema-1 files still load unchanged: every field added in v2 is defaulted.
Unknown fields are rejected (`deny_unknown_fields`).

## Base fields (schema 1, unchanged)

```toml
schema_version = 2

[[weapons]]
id = "ar_standard"             # snake_case, unique; referenced by drills as `weapon = "..."`
name = "Standard Rifle"        # descriptive display name (never a trademarked weapon name)
class = "rifle"                # rifle | smg | dmr | sniper | lmg | pistol | marksman | shotgun
fire_mode = "auto"             # auto | burst | single | bolt
rpm = 600.0                    # rounds per minute; shot interval = 60 / rpm
burst_count = 1                # rounds per trigger pull (1 for auto/single; 2–3 for burst)
burst_delay_s = 0.0            # delay between rounds inside a burst (ignored when burst_count == 1)
damage = 30.0                  # body damage per hit (per pellet for pellet weapons)
headshot_multiplier = 4.0      # damage multiplier for a head hit (30 × 4 = 120)
leg_multiplier = 0.75          # damage multiplier for a lower-body/limb hit
magazine = 30                  # rounds per magazine
reserve = 90                   # spare rounds
reload_s = 2.2                 # reload duration
first_shot_spread_deg = 0.10   # extra cone half-angle added to the FIRST round of a burst (hitscan randomness)
bloom_per_shot_deg = 0.18      # cone added per consecutive shot (grows the spray cone)
bloom_max_deg = 2.4            # cap on accumulated bloom
bloom_recovery_per_s = 3.0     # cone decay per second once firing stops
moving_spread_multiplier = 6.0 # cone multiplier when above the velocity deadzone
air_spread_multiplier = 4.0    # cone multiplier while airborne

[weapons.recoil]               # deterministic, seed-driven spray pattern (all models)
per_shot_pitch_deg = 0.90      # vertical kick recorded into the recoil curve (camera rises)
per_shot_yaw_deg = 0.35        # horizontal amplitude; sign follows the deterministic pattern
max_shots = 12                 # shots to reach full pattern
pattern_seed = 7               # RNG seed for the horizontal pattern (same seed = same pattern)
yaw_frequency = 0.55           # 0..1 — how often the pattern alternates side (0 = always right)
reset_delay_s = 0.18           # pause after the last shot before the recoil starts to reset
reset_speed = 14.0             # recovery rate (progress per second of "reset progress", 0..1)
```

## Schema 2 additions (v0.4.0 recoil & ballistics library)

All of these are optional; the defaults are noted. A weapon may use any subset.

```toml
game_ref = "otl_original"          # data tag only: otl_original | cs2 | valorant ("" default = otl_original group)
archetype = "balanced_auto_rifle"  # unique clean-room snake_case id (never a commercial name)
recoil_model = "legacy"            # legacy | fixed_pattern | seeded_sway
recoil_scale = 1.0                 # multiplier applied to every generated pattern row
crouching_spread_multiplier = 0.7  # cone multiplier while crouching (default 1.0)

# Mode A — fixed_pattern: hand-authored per-bullet spray, one [yaw_deg, pitch_deg] row per bullet.
spray = [
    [0.05, 1.00],
    [-0.11, 1.09],
    # ... repeated spray.len() times (>= 2)
]

# Mode B — seeded_sway: deterministic seeded climb + sway window.
[weapons.sway]
seed = 461                # PRNG seed (identical on every platform)
climb_pitch = 1.6         # vertical kick per shot during the opening climb
climb_shots = 2           # opening shots that climb (default 4)
sustain_pitch = 1.0       # vertical kick per shot after the climb
sway_yaw = 0.45           # peak horizontal kick per shot
sway_frequency = 0.4      # horizontal oscillation frequency (cycles per shot)
flip_after_shots = 2      # shots in the first sway direction before the direction flips
flip_jitter = 0           # extra random shots added to each flip window (0..=flip_jitter), default 0
shots = 8                 # pattern length in shots (default 30)

# Aim-down-sights modifiers (all default 1.0 = no change).
[weapons.ads]
zoom = 1.15
fire_rate_multiplier = 0.95
recoil_multiplier = 0.9
spread_multiplier = 0.8

# Distance damage falloff: full damage up to start_m, linear down to min_multiplier at end_m.
[weapons.falloff]
start_m = 5.0
end_m = 16.0
min_multiplier = 0.25

# Multi-pellet trigger pull (shotguns and pellet pistols).
[weapons.pellets]
count = 8                 # pellets per trigger pull (2..=32)
cone_deg = 2.4            # extra cone half-angle (degrees) contributed by the pellet spread
center_bias = 0.2         # 0 = uniform over the cone area, 1 = linear in angle, 2 = strongly central (default 0)
headshot_multiplier = 2.0 # headshot multiplier for a pellet that lands in the head zone (default 1.0)
damage_multiplier = 1.0   # per-pellet damage multiplier (1.0 = full weapon damage per pellet, default 1.0)

# Secondary trigger (button bit 32 / key F). Two kinds, tagged by kind:
[weapons.alt_fire]
kind = "blast"            # one alternative blast; consumes one round
pellets = 8
cone_deg = 1.9
damage_multiplier = 1.15
center_bias = 0.9         # default 0

# [weapons.alt_fire]
# kind = "burst"          # rounds rapid blasts, one round each, interval_s apart (0 = same tick)
# rounds = 3
# pellets = 7
# cone_deg = 3.0
# damage_multiplier = 1.15
# interval_s = 0.05       # default 0

# Sustained-fire rate ramp: rpm climbs from start_rpm to end_rpm over ramp_shots shots.
[weapons.rpm_ramp]
start_rpm = 600.0
end_rpm = 760.0
ramp_shots = 10
```

## Rules

| Rule | Detail |
| --- | --- |
| Determinism | Every recoil model is generated by a seeded xorshift/PCG in `sim_core::rng`; identical inputs produce identical results on every platform. `list_weapons().pattern` is always a non-empty list of `[pitch_deg, yaw_deg]` rows and its first row always climbs. |
| `recoil_model = "legacy"` | The v0.1–v0.3 procedural curve: `pattern.len() == recoil.max_shots`; the first row is `per_shot_pitch_deg × ramp(0)`; pitch never descends. Each legacy weapon has a unique `pattern_seed`. |
| `recoil_model = "fixed_pattern"` (Mode A) | The authored `spray` rows are applied bullet by bullet (`spray.len() >= 2`; e.g. the heavy pattern rifle authors a 30-round spray), scaled by `recoil_scale`. |
| `recoil_model = "seeded_sway"` (Mode B) | The seeded climb + sway window from `[weapons.sway]`, `shots` rows, scaled by `recoil_scale`; no `spray` table. |
| Reset | After the final shot, `reset_delay_s` must elapse before `reset_progress` (0..1) rises at `reset_speed` per second; firing again during reset restarts the curve only once progress is ≥ the configured discipline threshold. `reset_ready_ms = (reset_delay_s + 1 / reset_speed) × 1000`. |
| Bloom | `cone = (first_shot_spread_deg + bloom) × position_multiplier` (standing / crouching × `crouching_spread_multiplier` / moving / air), where `bloom` accumulates `bloom_per_shot_deg` per shot up to `bloom_max_deg` and decays at `bloom_recovery_per_s`. |
| ADS | With `[weapons.ads]` the effective zoom is the drill's `ads_zoom` × `zoom`, the fire interval is divided by `fire_rate_multiplier`, recoil is multiplied by `recoil_multiplier` and spread by `spread_multiplier` while aiming. |
| Pellets | A pellet weapon fires `pellets.count` independent pellets per trigger pull inside the shot cone extended by `pellets.cone_deg`, biased towards the centre by `pellets.center_bias`. Each pellet does `damage × damage_multiplier` (× `pellets.headshot_multiplier` on a head hit, × `leg_multiplier` on a limb hit, × `falloff` by distance). The snapshot reports `pellets_last` / `pellet_hits_last` and the HUD prints `hits/count pellets — dmg` after each shot. |
| Alt-fire | Firing with `[weapons.alt_fire]` does not use the normal shot: `blast` = one alternative blast of `pellets` pellets (`damage_multiplier` each, `center_bias`), `burst` = `rounds` rapid blasts (one round each) spaced `interval_s` apart. |
| RPM ramp | While the trigger is held, the shot interval follows `start_rpm` → `end_rpm` linearly over `ramp_shots` shots. |
| Clean-room | `name`, `id`, `archetype`, `game_ref` and file names never use a commercial weapon or game name. `game_ref` is a plain data tag recording which genre archetype a profile is modelled after. |
| Flagship #21 | `long_range_tap_rifle` MUST exist: high first-shot damage, high recoil, slow reset, `fire_mode = "single"`. |

## Catalogue summary (v0.4.0)

66 weapons: **19** `legacy` (`game_ref = "otl_original"`, the original clean-room set),
**17** `fixed_pattern` and **30** `seeded_sway`. `game_ref`: `otl_original` 19, `cs2` 29,
`valorant` 18. **7** weapons carry `[weapons.pellets]` (`cs_shotgun_pump`, `cs_shotgun_semi`,
`cs_shotgun_compact`, `cs_shotgun_sawed`, `vl_pistol_shorty`, `vl_shotgun_auto`,
`vl_shotgun_pump`), **5** carry `[weapons.alt_fire]` (3 `blast`, 2 `burst`), **2** carry
`[weapons.rpm_ramp]`, **30** carry `[weapons.falloff]`, **47** carry `[weapons.ads]`.

## Required weapons

| id | Purpose |
| --- | --- |
| `ar_standard` | Balanced full-auto rifle, the default for acquisition / tracking drills. |
| `smg_rush` | Fast, low-damage SMG for CQB burst confirms (Drill 14). |
| `dmr_precision` | Semi-auto marksman rifle for mid-range taps. |
| `sniper_bolt` | Bolt-action, one-shot body, slow fire (angle-hold reactions). |
| `lmg_suppress` | High-capacity LMG for recoil trace / gauntlet variety. |
| `pistol_service` | Starter pistol for warm-ups and the gauntlet. |
| `long_range_tap_rifle` | **Flagship Drill #21**: single-tap, headshot-lethal at 30–65 m, heavy recoil, slow reset. |
| `cs_shotgun_pump` / `cs_shotgun_compact` / `vl_shotgun_auto` / `vl_shotgun_pump` | **v0.4.0 shotgun drills #29–#32**: pump, compact and auto pellet shotguns. |
