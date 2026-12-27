//! `content/weapons.toml` — original game-design weapon stats (schema: `weapons.schema.md`).
//!
//! Schema 2 adds a recoil-model switch (legacy procedural curve, Mode A hand-authored
//! `fixed_pattern` sprays, Mode B `seeded_sway` curves), ADS modifiers, damage falloff,
//! multi-pellet shotgun cones, an optional alt-fire and an RPM ramp. Every new field is
//! serde-defaulted to the schema-1 behaviour, so schema 1 files keep loading unchanged.

use crate::config::ContentError;
use serde::{Deserialize, Serialize};
use std::path::Path;

/// Current schema version written in `content/weapons.toml`. Schema 1 is still accepted.
pub const WEAPON_SCHEMA_VERSION: u32 = 2;

/// How a weapon fires while the trigger is held.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum FireMode {
    /// Keeps firing at `rpm` while held.
    Auto,
    /// Fires `burst_count` rounds per trigger pull.
    Burst,
    /// One round per trigger pull.
    Single,
    /// One round per trigger pull with a long cycle (bolt action).
    Bolt,
}

impl FireMode {
    pub const fn key(self) -> &'static str {
        match self {
            FireMode::Auto => "auto",
            FireMode::Burst => "burst",
            FireMode::Single => "single",
            FireMode::Bolt => "bolt",
        }
    }
}

/// Deterministic recoil pattern parameters (`[weapons.recoil]`).
#[derive(Debug, Clone, Deserialize, Serialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct RecoilSpec {
    pub per_shot_pitch_deg: f32,
    pub per_shot_yaw_deg: f32,
    pub max_shots: u32,
    pub pattern_seed: u32,
    pub yaw_frequency: f32,
    pub reset_delay_s: f32,
    pub reset_speed: f32,
}

impl Default for RecoilSpec {
    fn default() -> Self {
        Self {
            per_shot_pitch_deg: 0.0,
            per_shot_yaw_deg: 0.0,
            max_shots: 1,
            pattern_seed: 0,
            yaw_frequency: 0.0,
            reset_delay_s: 0.15,
            reset_speed: 10.0,
        }
    }
}

/// Which recoil generator produces the spray pattern for a weapon.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Deserialize, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum RecoilModel {
    /// Schema-1 procedural curve built from `[weapons.recoil]`.
    #[default]
    Legacy,
    /// Mode A — a hand-authored per-bullet spray (`spray = [[yaw_deg, pitch_deg], ...]`).
    FixedPattern,
    /// Mode B — a reproducible seeded climb + sway curve (`[weapons.sway]`).
    SeededSway,
}

fn d_one() -> f32 {
    1.0
}
fn d_climb_shots() -> u32 {
    4
}
fn d_sway_shots() -> u32 {
    30
}

/// Mode B — seeded sway parameters (`[weapons.sway]`).
#[derive(Debug, Clone, Copy, Deserialize, Serialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct SwaySpec {
    /// Seed of the deterministic PRNG (identical on every platform).
    pub seed: u32,
    /// Vertical kick per shot during the opening climb.
    pub climb_pitch: f32,
    /// Number of opening shots that climb before settling into the sustain kick.
    #[serde(default = "d_climb_shots")]
    pub climb_shots: u32,
    /// Vertical kick per shot after the climb.
    pub sustain_pitch: f32,
    /// Peak horizontal kick per shot.
    pub sway_yaw: f32,
    /// Horizontal oscillation frequency (cycles per shot).
    pub sway_frequency: f32,
    /// Shots in the first sway direction before the direction flips.
    pub flip_after_shots: u32,
    /// Extra random shots added to each flip window (`0..=flip_jitter`).
    #[serde(default)]
    pub flip_jitter: u32,
    /// Pattern length in shots.
    #[serde(default = "d_sway_shots")]
    pub shots: u32,
}

/// Aim-down-sights modifiers (`[weapons.ads]`). All default to `1.0` (no change).
#[derive(Debug, Clone, Copy, Deserialize, Serialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct AdsSpec {
    /// Extra zoom multiplier on top of the drill's `ads_zoom`.
    #[serde(default = "d_one")]
    pub zoom: f32,
    /// Fire-rate multiplier while aiming.
    #[serde(default = "d_one")]
    pub fire_rate_multiplier: f32,
    /// Recoil multiplier while aiming.
    #[serde(default = "d_one")]
    pub recoil_multiplier: f32,
    /// Spread multiplier while aiming.
    #[serde(default = "d_one")]
    pub spread_multiplier: f32,
}

impl Default for AdsSpec {
    fn default() -> Self {
        Self { zoom: 1.0, fire_rate_multiplier: 1.0, recoil_multiplier: 1.0, spread_multiplier: 1.0 }
    }
}

/// Damage falloff over distance (`[weapons.falloff]`).
#[derive(Debug, Clone, Copy, Deserialize, Serialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct FalloffSpec {
    /// Distance (m) up to which full damage applies.
    pub start_m: f32,
    /// Distance (m) at which damage bottoms out at `min_multiplier`.
    pub end_m: f32,
    /// Damage multiplier at `end_m` (and beyond).
    pub min_multiplier: f32,
}

/// Multi-pellet shot configuration (`[weapons.pellets]`).
#[derive(Debug, Clone, Copy, Deserialize, Serialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct PelletsSpec {
    /// Pellets per trigger pull (1..=32).
    pub count: u32,
    /// Extra cone half-angle (degrees) contributed by the pellet spread.
    pub cone_deg: f32,
    /// Centre bias: 0 = uniform over the cone area, 1 = linear in angle, 2 = strongly central.
    #[serde(default)]
    pub center_bias: f32,
    /// Headshot multiplier applied to a pellet that lands in the head zone.
    #[serde(default = "d_one")]
    pub headshot_multiplier: f32,
    /// Per-pellet damage multiplier (1.0 = full weapon damage per pellet).
    #[serde(default = "d_one")]
    pub damage_multiplier: f32,
}

/// Alternative fire bound to the alt-fire input (`[weapons.alt_fire]`).
#[derive(Debug, Clone, Copy, Deserialize, Serialize, PartialEq)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
pub enum AltFireSpec {
    /// One alternative blast: `pellets` pellets inside a `cone_deg` cone at
    /// `damage_multiplier` each. Consumes one round.
    Blast {
        pellets: u32,
        cone_deg: f32,
        damage_multiplier: f32,
        #[serde(default)]
        center_bias: f32,
    },
    /// `rounds` rapid blasts (one round each) spaced `interval_s` apart; `interval_s = 0`
    /// releases them in the same tick.
    Burst {
        rounds: u32,
        pellets: u32,
        cone_deg: f32,
        damage_multiplier: f32,
        #[serde(default)]
        interval_s: f32,
    },
}

impl AltFireSpec {
    /// Pellets per trigger pull for this alt-fire.
    pub const fn pellets(&self) -> u32 {
        match self {
            AltFireSpec::Blast { pellets, .. } | AltFireSpec::Burst { pellets, .. } => *pellets,
        }
    }
    /// Cone half-angle in degrees.
    pub const fn cone_deg(&self) -> f32 {
        match self {
            AltFireSpec::Blast { cone_deg, .. } | AltFireSpec::Burst { cone_deg, .. } => *cone_deg,
        }
    }
    /// Per-pellet damage multiplier.
    pub const fn damage_multiplier(&self) -> f32 {
        match self {
            AltFireSpec::Blast { damage_multiplier, .. } | AltFireSpec::Burst { damage_multiplier, .. } => *damage_multiplier,
        }
    }
    /// Centre-bias exponent (0 for bursts).
    pub const fn center_bias(&self) -> f32 {
        match self {
            AltFireSpec::Blast { center_bias, .. } => *center_bias,
            AltFireSpec::Burst { .. } => 0.0,
        }
    }
}

/// RPM ramp for sustained fire (`[weapons.rpm_ramp]`).
#[derive(Debug, Clone, Copy, Deserialize, Serialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct RpmRampSpec {
    pub start_rpm: f32,
    pub end_rpm: f32,
    /// Shots over which the rate climbs from `start_rpm` to `end_rpm`.
    pub ramp_shots: u32,
}

/// One weapon row.
#[derive(Debug, Clone, Deserialize, Serialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct Weapon {
    pub id: String,
    pub name: String,
    pub class: String,
    pub fire_mode: FireMode,
    pub rpm: f32,
    pub burst_count: u32,
    pub burst_delay_s: f32,
    pub damage: f32,
    pub headshot_multiplier: f32,
    pub leg_multiplier: f32,
    pub magazine: u16,
    pub reserve: u16,
    pub reload_s: f32,
    pub first_shot_spread_deg: f32,
    pub bloom_per_shot_deg: f32,
    pub bloom_max_deg: f32,
    pub bloom_recovery_per_s: f32,
    pub moving_spread_multiplier: f32,
    pub air_spread_multiplier: f32,
    #[serde(default)]
    pub recoil: RecoilSpec,

    // --- schema 2 (all defaulted so schema 1 files load unchanged) ---
    /// Reference-archetype tag (snake_case data tag, never shown as a commercial name).
    #[serde(default)]
    pub game_ref: String,
    /// Unique clean-room archetype id (snake_case).
    #[serde(default)]
    pub archetype: String,
    #[serde(default)]
    pub recoil_model: RecoilModel,
    /// Global multiplier applied to every row of the generated pattern.
    #[serde(default = "d_one")]
    pub recoil_scale: f32,
    /// Mode A rows: `[yaw_deg, pitch_deg]` per bullet.
    #[serde(default)]
    pub spray: Vec<[f32; 2]>,
    /// Mode B parameters.
    #[serde(default)]
    pub sway: Option<SwaySpec>,
    #[serde(default)]
    pub ads: AdsSpec,
    #[serde(default)]
    pub falloff: Option<FalloffSpec>,
    #[serde(default)]
    pub pellets: Option<PelletsSpec>,
    #[serde(default)]
    pub alt_fire: Option<AltFireSpec>,
    #[serde(default)]
    pub rpm_ramp: Option<RpmRampSpec>,
    /// Spread multiplier while crouching.
    #[serde(default = "d_one")]
    pub crouching_spread_multiplier: f32,
}

impl Weapon {
    /// Seconds between rounds.
    pub fn shot_interval_s(&self) -> f32 {
        60.0 / self.rpm.max(1.0)
    }

    /// Seconds the recoil takes to fully reset after the delay elapses.
    pub fn reset_time_s(&self) -> f32 {
        1.0 / self.recoil.reset_speed.max(0.01)
    }

    /// Milliseconds after the last shot at which a single-fire weapon is "reset ready".
    pub fn reset_ready_ms(&self) -> f32 {
        (self.recoil.reset_delay_s + self.reset_time_s()) * 1000.0
    }

    /// Ideal taps-per-minute when firing exactly on the reset rhythm.
    pub fn ideal_tap_rpm(&self) -> f32 {
        let cycle = self.shot_interval_s().max(self.recoil.reset_delay_s + self.reset_time_s());
        60.0 / cycle.max(0.05)
    }

    /// Rounds per minute for the shot at `shot_index` (ignores ADS; accounts for `rpm_ramp`).
    pub fn rpm_at(&self, shot_index: usize) -> f32 {
        let Some(r) = &self.rpm_ramp else {
            return self.rpm.max(1.0);
        };
        let steps = r.ramp_shots.max(1) as f32;
        let k = ((shot_index as f32 + 1.0) / steps).clamp(0.0, 1.0);
        (r.start_rpm + (r.end_rpm - r.start_rpm) * k).max(1.0)
    }

    /// Damage multiplier at `distance_m`: 1.0 up to `falloff.start_m`, lerping to
    /// `falloff.min_multiplier` at `falloff.end_m`.
    pub fn falloff_multiplier(&self, distance_m: f32) -> f32 {
        let Some(f) = &self.falloff else {
            return 1.0;
        };
        if distance_m <= f.start_m {
            return 1.0;
        }
        if distance_m >= f.end_m {
            return f.min_multiplier;
        }
        let t = (distance_m - f.start_m) / (f.end_m - f.start_m).max(1e-3);
        1.0 + (f.min_multiplier - 1.0) * t
    }

    /// `true` when one trigger pull fires more than one pellet.
    pub fn is_multi_pellet(&self) -> bool {
        self.pellets.is_some_and(|p| p.count > 1)
    }
}

/// Root of `content/weapons.toml`.
#[derive(Debug, Clone, Deserialize, Serialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct WeaponDb {
    pub schema_version: u32,
    pub weapons: Vec<Weapon>,
}

fn is_snake(s: &str) -> bool {
    !s.is_empty() && s.len() <= 64 && s.bytes().all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'_')
}

impl WeaponDb {
    pub fn from_toml_str(s: &str) -> Result<Self, ContentError> {
        let db: WeaponDb = toml::from_str(s).map_err(|e| ContentError::Toml(e.to_string()))?;
        db.validate()?;
        Ok(db)
    }

    pub fn from_path(path: impl AsRef<Path>) -> Result<Self, ContentError> {
        let path = path.as_ref();
        let text = std::fs::read_to_string(path).map_err(|e| ContentError::Io(format!("{}: {e}", path.display())))?;
        Self::from_toml_str(&text)
    }

    pub fn validate(&self) -> Result<(), ContentError> {
        if self.schema_version != 1 && self.schema_version != WEAPON_SCHEMA_VERSION {
            return Err(ContentError::SchemaVersion(self.schema_version));
        }
        let bad = |id: &str, msg: &str| Err(ContentError::Invalid(format!("{id}: {msg}")));
        let mut archetypes: Vec<&str> = Vec::with_capacity(self.weapons.len());
        for (i, w) in self.weapons.iter().enumerate() {
            if self.weapons[..i].iter().any(|o| o.id == w.id) {
                return Err(ContentError::Invalid(format!("duplicate weapon id `{}`", w.id)));
            }
            for (name, v) in [
                ("rpm", w.rpm),
                ("damage", w.damage),
                ("headshot_multiplier", w.headshot_multiplier),
                ("leg_multiplier", w.leg_multiplier),
                ("reload_s", w.reload_s),
                ("recoil.reset_speed", w.recoil.reset_speed),
                ("recoil_scale", w.recoil_scale),
                ("crouching_spread_multiplier", w.crouching_spread_multiplier),
            ] {
                if !(v.is_finite() && v > 0.0) {
                    return bad(&w.id, &format!("{name} must be > 0"));
                }
            }
            if w.magazine == 0 {
                return bad(&w.id, "magazine must be > 0");
            }
            if w.reserve == 0 {
                return bad(&w.id, "reserve must be > 0");
            }
            for (name, v) in [
                ("first_shot_spread_deg", w.first_shot_spread_deg),
                ("bloom_per_shot_deg", w.bloom_per_shot_deg),
                ("bloom_max_deg", w.bloom_max_deg),
                ("bloom_recovery_per_s", w.bloom_recovery_per_s),
                ("burst_delay_s", w.burst_delay_s),
                ("recoil.per_shot_pitch_deg", w.recoil.per_shot_pitch_deg),
                ("recoil.per_shot_yaw_deg", w.recoil.per_shot_yaw_deg),
                ("recoil.reset_delay_s", w.recoil.reset_delay_s),
            ] {
                if !(v.is_finite() && v >= 0.0) {
                    return bad(&w.id, &format!("{name} must be ≥ 0"));
                }
            }
            if w.class.is_empty() || w.name.is_empty() {
                return bad(&w.id, "name and class are required");
            }

            // --- schema 2 fields ---
            if !w.game_ref.is_empty() && !is_snake(&w.game_ref) {
                return bad(&w.id, "game_ref must be snake_case ascii");
            }
            if w.archetype.is_empty() {
                if self.schema_version >= 2 {
                    return bad(&w.id, "archetype is required in schema 2");
                }
            } else {
                if !is_snake(&w.archetype) {
                    return bad(&w.id, "archetype must be snake_case ascii");
                }
                if archetypes.contains(&w.archetype.as_str()) {
                    return bad(&w.id, &format!("duplicate archetype `{}`", w.archetype));
                }
                archetypes.push(w.archetype.as_str());
            }

            if let Some(s) = &w.sway {
                if s.shots == 0 || s.flip_after_shots == 0 || s.climb_shots == 0 {
                    return bad(&w.id, "sway.shots, sway.flip_after_shots and sway.climb_shots must be > 0");
                }
                for (name, v) in [
                    ("sway.climb_pitch", s.climb_pitch),
                    ("sway.sustain_pitch", s.sustain_pitch),
                    ("sway.sway_yaw", s.sway_yaw),
                    ("sway.sway_frequency", s.sway_frequency),
                ] {
                    if !(v.is_finite() && v >= 0.0) {
                        return bad(&w.id, &format!("{name} must be ≥ 0"));
                    }
                }
            }
            match w.recoil_model {
                RecoilModel::Legacy => {}
                RecoilModel::FixedPattern => {
                    if w.spray.is_empty() {
                        return bad(&w.id, "fixed_pattern requires a non-empty spray");
                    }
                    if w.spray.iter().flatten().any(|v| !v.is_finite()) {
                        return bad(&w.id, "spray contains a non-finite value");
                    }
                    if w.spray.iter().any(|r| r[1] < 0.0) {
                        return bad(&w.id, "spray pitch_deg must be ≥ 0");
                    }
                }
                RecoilModel::SeededSway => {
                    if w.sway.is_none() {
                        return bad(&w.id, "seeded_sway requires [weapons.sway]");
                    }
                }
            }
            for (name, v) in [
                ("ads.zoom", w.ads.zoom),
                ("ads.fire_rate_multiplier", w.ads.fire_rate_multiplier),
                ("ads.recoil_multiplier", w.ads.recoil_multiplier),
                ("ads.spread_multiplier", w.ads.spread_multiplier),
            ] {
                if !(v.is_finite() && v > 0.0) {
                    return bad(&w.id, &format!("{name} must be > 0"));
                }
            }
            if let Some(f) = &w.falloff {
                if !(f.start_m.is_finite() && f.start_m >= 0.0 && f.end_m.is_finite() && f.end_m > f.start_m) {
                    return bad(&w.id, "falloff requires 0 ≤ start_m < end_m");
                }
                if !(f.min_multiplier.is_finite() && f.min_multiplier > 0.0 && f.min_multiplier <= 1.0) {
                    return bad(&w.id, "falloff.min_multiplier must be in (0, 1]");
                }
            }
            if let Some(ps) = &w.pellets {
                if !(1..=32).contains(&ps.count) {
                    return bad(&w.id, "pellets.count must be in 1..=32");
                }
                if !(ps.cone_deg.is_finite() && ps.cone_deg >= 0.0) {
                    return bad(&w.id, "pellets.cone_deg must be ≥ 0");
                }
                if !(ps.center_bias.is_finite() && (0.0..=2.0).contains(&ps.center_bias)) {
                    return bad(&w.id, "pellets.center_bias must be in 0..=2");
                }
                if !(ps.headshot_multiplier.is_finite() && ps.headshot_multiplier > 0.0) {
                    return bad(&w.id, "pellets.headshot_multiplier must be > 0");
                }
                if !(ps.damage_multiplier.is_finite() && ps.damage_multiplier > 0.0) {
                    return bad(&w.id, "pellets.damage_multiplier must be > 0");
                }
            }
            if let Some(a) = &w.alt_fire {
                if !(1..=32).contains(&a.pellets()) {
                    return bad(&w.id, "alt_fire.pellets must be in 1..=32");
                }
                if !(a.cone_deg().is_finite() && a.cone_deg() >= 0.0) {
                    return bad(&w.id, "alt_fire.cone_deg must be ≥ 0");
                }
                if !(a.damage_multiplier().is_finite() && a.damage_multiplier() > 0.0) {
                    return bad(&w.id, "alt_fire.damage_multiplier must be > 0");
                }
                if !(a.center_bias().is_finite() && (0.0..=2.0).contains(&a.center_bias())) {
                    return bad(&w.id, "alt_fire.center_bias must be in 0..=2");
                }
                if let AltFireSpec::Burst { rounds, interval_s, .. } = a {
                    if !(1..=8).contains(rounds) {
                        return bad(&w.id, "alt_fire.rounds must be in 1..=8");
                    }
                    if !(interval_s.is_finite() && *interval_s >= 0.0) {
                        return bad(&w.id, "alt_fire.interval_s must be ≥ 0");
                    }
                }
            }
            if let Some(r) = &w.rpm_ramp {
                if !(r.start_rpm.is_finite() && r.start_rpm > 0.0 && r.end_rpm.is_finite() && r.end_rpm > 0.0) {
                    return bad(&w.id, "rpm_ramp start_rpm/end_rpm must be > 0");
                }
                if r.ramp_shots == 0 {
                    return bad(&w.id, "rpm_ramp.ramp_shots must be ≥ 1");
                }
            }
        }
        Ok(())
    }

    pub fn weapon(&self, id: &str) -> Result<&Weapon, ContentError> {
        self.weapons
            .iter()
            .find(|w| w.id == id)
            .ok_or_else(|| ContentError::Invalid(format!("unknown weapon `{id}`")))
    }

    pub fn ids(&self) -> Vec<&str> {
        self.weapons.iter().map(|w| w.id.as_str()).collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    fn weapons_path() -> PathBuf {
        PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../content/weapons.toml")
    }

    /// Minimal weapon TOML: `head` is inserted before the `[weapons.recoil]` table, `tail`
    /// after it (for extra tables such as `[weapons.sway]`).
    fn minimal_toml(ver: u32, head: &str, tail: &str) -> String {
        format!(
            r#"schema_version = {ver}

[[weapons]]
id = "test_gun"
name = "Test Gun"
class = "rifle"
fire_mode = "auto"
rpm = 600.0
burst_count = 1
burst_delay_s = 0.0
damage = 30.0
headshot_multiplier = 4.0
leg_multiplier = 1.0
magazine = 30
reserve = 90
reload_s = 2.0
first_shot_spread_deg = 0.1
bloom_per_shot_deg = 0.1
bloom_max_deg = 2.0
bloom_recovery_per_s = 3.0
moving_spread_multiplier = 2.0
air_spread_multiplier = 3.0
{head}

[weapons.recoil]
per_shot_pitch_deg = 0.9
per_shot_yaw_deg = 0.35
max_shots = 12
pattern_seed = 7
yaw_frequency = 0.55
reset_delay_s = 0.18
reset_speed = 14.0
{tail}
"#
        )
    }

    #[test]
    fn database_has_all_required_weapons() {
        let db = WeaponDb::from_path(weapons_path()).unwrap();
        for id in [
            "ar_standard",
            "smg_rush",
            "dmr_precision",
            "sniper_bolt",
            "lmg_suppress",
            "pistol_service",
            "long_range_tap_rifle",
        ] {
            let w = db.weapon(id).unwrap_or_else(|e| panic!("{e}"));
            assert!(w.damage > 0.0);
        }
        assert!(db.weapon("ak47").is_err());
        assert!(db.weapon("awp").is_err());
    }

    #[test]
    fn flagship_rifle_is_single_fire_headshot_lethal_with_slow_reset() {
        let db = WeaponDb::from_path(weapons_path()).unwrap();
        let w = db.weapon("long_range_tap_rifle").unwrap();
        assert_eq!(w.fire_mode, FireMode::Single);
        // Headshot lethal, body shot not.
        assert!(w.damage * w.headshot_multiplier >= 100.0);
        assert!(w.damage < 100.0);
        // Slow reset compared to the standard rifle.
        let ar = db.weapon("ar_standard").unwrap();
        assert!(w.recoil.reset_delay_s > ar.recoil.reset_delay_s);
        assert!(w.reset_ready_ms() > 700.0, "{}", w.reset_ready_ms());
        assert!(w.reset_ready_ms() < 1300.0, "{}", w.reset_ready_ms());
        assert!(w.ideal_tap_rpm() > 40.0 && w.ideal_tap_rpm() < 110.0);
    }

    #[test]
    fn sniper_one_shots_body() {
        let db = WeaponDb::from_path(weapons_path()).unwrap();
        let s = db.weapon("sniper_bolt").unwrap();
        assert_eq!(s.fire_mode, FireMode::Bolt);
        assert!(s.damage >= 100.0);
    }

    #[test]
    fn content_weapons_toml_is_schema_2_with_unique_archetypes() {
        let db = WeaponDb::from_path(weapons_path()).unwrap();
        assert_eq!(db.schema_version, WEAPON_SCHEMA_VERSION);
        // 19 original + 29 cs_* + 18 vl_* = 66.
        let cs = db.weapons.iter().filter(|w| w.id.starts_with("cs_")).count();
        let vl = db.weapons.iter().filter(|w| w.id.starts_with("vl_")).count();
        let otl = db.weapons.len() - cs - vl;
        assert_eq!((cs, vl, otl), (29, 18, 19), "cs/vl/original counts");
        let mut seen = std::collections::BTreeSet::new();
        for w in &db.weapons {
            assert!(!w.archetype.is_empty(), "{}: archetype", w.id);
            assert!(seen.insert(w.archetype.clone()), "{}: duplicate archetype {}", w.id, w.archetype);
            assert!(!w.game_ref.is_empty(), "{}: game_ref", w.id);
            match w.recoil_model {
                RecoilModel::FixedPattern => {
                    assert!(!w.spray.is_empty(), "{}: spray", w.id);
                    assert_eq!(w.recoil.max_shots as usize, w.spray.len(), "{}: max_shots mirrors spray length", w.id);
                }
                RecoilModel::SeededSway => {
                    let s = w.sway.as_ref().unwrap_or_else(|| panic!("{}: sway", w.id));
                    assert_eq!(w.recoil.max_shots, s.shots, "{}: max_shots mirrors sway.shots", w.id);
                }
                RecoilModel::Legacy => {}
            }
            if let Some(ps) = &w.pellets {
                assert!(ps.count > 1, "{}: pellets.count should be > 1", w.id);
                assert!(w.first_shot_spread_deg > 0.0 || ps.cone_deg > 0.0, "{}: spread", w.id);
            }
        }
        let fixed = db.weapons.iter().filter(|w| w.recoil_model == RecoilModel::FixedPattern).count();
        let sway = db.weapons.iter().filter(|w| w.recoil_model == RecoilModel::SeededSway).count();
        assert!(fixed > 10 && sway > 10, "fixed={fixed} sway={sway}");
        let shotguns = db.weapons.iter().filter(|w| w.is_multi_pellet()).count();
        assert!(shotguns >= 6, "shotguns={shotguns}");
        assert!(db.weapons.iter().any(|w| w.alt_fire.is_some()), "alt_fire present");
        assert!(db.weapons.iter().any(|w| w.rpm_ramp.is_some()), "rpm_ramp present");
    }

    #[test]
    fn schema_one_file_still_loads_with_defaults() {
        let db = WeaponDb::from_toml_str(&minimal_toml(1, "", "")).unwrap();
        let w = &db.weapons[0];
        assert_eq!(w.recoil_model, RecoilModel::Legacy);
        assert_eq!(w.recoil_scale, 1.0);
        assert!(w.spray.is_empty());
        assert!(w.sway.is_none());
        assert_eq!(w.ads, AdsSpec::default());
        assert!(w.falloff.is_none() && w.pellets.is_none() && w.alt_fire.is_none() && w.rpm_ramp.is_none());
        assert_eq!(w.crouching_spread_multiplier, 1.0);
        assert_eq!(w.archetype, "");
        assert_eq!(w.falloff_multiplier(50.0), 1.0);
        assert_eq!(w.rpm_at(10), 600.0);
    }

    #[test]
    fn schema_two_validation_rejects_bad_patterns() {
        // Missing archetype in schema 2.
        assert!(WeaponDb::from_toml_str(&minimal_toml(2, "", "")).is_err());
        // Legacy with an archetype and no new tables is valid.
        let ok = WeaponDb::from_toml_str(&minimal_toml(2, "archetype = \"test_gun\"", "")).unwrap();
        assert_eq!(ok.weapons[0].recoil_model, RecoilModel::Legacy);
        // fixed_pattern without spray.
        let bad = minimal_toml(2, "archetype = \"test_gun\"\nrecoil_model = \"fixed_pattern\"", "");
        assert!(WeaponDb::from_toml_str(&bad).is_err());
        // fixed_pattern with a non-empty spray is valid.
        let good = minimal_toml(
            2,
            "archetype = \"test_gun\"\nrecoil_model = \"fixed_pattern\"\nspray = [[0.0, 1.0], [0.2, 1.1], [-0.1, 1.2]]",
            "",
        );
        assert!(WeaponDb::from_toml_str(&good).is_ok());
        // seeded_sway without [weapons.sway].
        let bad = minimal_toml(2, "archetype = \"test_gun\"\nrecoil_model = \"seeded_sway\"", "");
        assert!(WeaponDb::from_toml_str(&bad).is_err());
        // seeded_sway with sway is valid.
        let good = minimal_toml(
            2,
            "archetype = \"test_gun\"\nrecoil_model = \"seeded_sway\"",
            "[weapons.sway]\nseed = 9\nclimb_pitch = 1.2\nsustain_pitch = 0.6\nsway_yaw = 0.5\nsway_frequency = 0.35\nflip_after_shots = 5\nshots = 20\n",
        );
        let db = WeaponDb::from_toml_str(&good).unwrap();
        assert_eq!(db.weapons[0].sway.unwrap().shots, 20);
        // Bad falloff / pellets / alt_fire / rpm_ramp / ads.
        for extra in [
            "falloff = { start_m = 20.0, end_m = 10.0, min_multiplier = 0.5 }",
            "falloff = { start_m = 5.0, end_m = 20.0, min_multiplier = 1.5 }",
            "pellets = { count = 0, cone_deg = 2.0 }",
            "pellets = { count = 9, cone_deg = 2.0, center_bias = 3.0 }",
            "[weapons.alt_fire]\nkind = \"blast\"\npellets = 0\ncone_deg = 3.0\ndamage_multiplier = 1.0",
            "[weapons.alt_fire]\nkind = \"burst\"\nrounds = 9\npellets = 1\ncone_deg = 1.0\ndamage_multiplier = 1.0\ninterval_s = 0.06",
            "[weapons.rpm_ramp]\nstart_rpm = 0.0\nend_rpm = 900.0\nramp_shots = 5",
            "[weapons.ads]\nzoom = 0.0",
        ] {
            let toml = if extra.starts_with('[') {
                minimal_toml(2, "archetype = \"test_gun\"", extra)
            } else {
                minimal_toml(2, &format!("archetype = \"test_gun\"\n{extra}"), "")
            };
            assert!(WeaponDb::from_toml_str(&toml).is_err(), "accepted invalid: {extra}");
        }
        // Schema 3 is rejected.
        assert!(WeaponDb::from_toml_str(&minimal_toml(3, "archetype = \"test_gun\"", "")).is_err());
    }

    #[test]
    fn falloff_and_rpm_ramp_curve() {
        let tail = "[weapons.falloff]\nstart_m = 10.0\nend_m = 30.0\nmin_multiplier = 0.5\n[weapons.rpm_ramp]\nstart_rpm = 300.0\nend_rpm = 600.0\nramp_shots = 4\n";
        let toml = minimal_toml(2, "archetype = \"test_gun\"", tail);
        let db = WeaponDb::from_toml_str(&toml).unwrap();
        let w = &db.weapons[0];
        assert_eq!(w.falloff_multiplier(5.0), 1.0);
        assert_eq!(w.falloff_multiplier(10.0), 1.0);
        assert!((w.falloff_multiplier(20.0) - 0.75).abs() < 1e-6);
        assert_eq!(w.falloff_multiplier(30.0), 0.5);
        assert_eq!(w.falloff_multiplier(80.0), 0.5);
        assert!((w.rpm_at(0) - 375.0).abs() < 1e-4);
        assert!((w.rpm_at(1) - 450.0).abs() < 1e-4);
        assert!((w.rpm_at(2) - 525.0).abs() < 1e-4);
        assert!((w.rpm_at(3) - 600.0).abs() < 1e-4);
        assert_eq!(w.rpm_at(40), 600.0);
    }
}
