//! # sim_core
//!
//! Deterministic, engine-free FPS aim-training simulation and the 32 drill archetypes.
//!
//! | Module | Responsibility |
//! | --- | --- |
//! | [`traits`] | Locked shared contracts: `DrillTrait`, `InputFrame`, `TargetView`, `DrillEvent`, `DrillSnapshot`, `DrillArchetype`, `Axis` |
//! | [`config`] | `content/drills/NN_*.toml` loading, validation and the genre-preset merge rule |
//! | [`weapons`] | `content/weapons.toml` loading and validation |
//! | [`rng`] | Deterministic xorshift64* generator |
//! | [`ballistics`] | Recoil curves, cone spread sampling, ray-sphere hits |
//! | [`engine`] | [`engine::Drill`] — one deterministic engine implementing all 32 archetypes |
//!
//! Nothing here depends on Godot, so the whole simulation runs headless in `cargo test`.

pub mod ballistics;
pub mod config;
pub mod engine;
pub mod rng;
pub mod traits;
pub mod weapons;

pub use config::{ArenaConfig, ContentError, DrillConfig, DrillLibrary, EffectiveConfig, Params, PresetOverride, Presets, ScoringConfig};
pub use engine::{
    drill_for_axis, Drill, DrillResult, MiniKind, ShotRecord, WeakAxis, DEFAULT_DEG_PER_COUNT,
    EYE_HEIGHT_CROUCH, EYE_HEIGHT_STAND, LONG_RANGE_SUB_MODES, RESET_DISCIPLINE_THRESHOLD,
    RESET_WINDOW_GRACE_MS,
};
pub use rng::Rng;
pub use traits::{
    Axis, DrillArchetype, DrillEvent, DrillSnapshot, DrillTrait, EntityId, EventKind, GenrePreset, InputFrame,
    TargetView, AXIS_COUNT,
};
pub use weapons::{
    AdsSpec, AltFireSpec, FalloffSpec, FireMode, PelletsSpec, RecoilModel, RecoilSpec, RpmRampSpec, SwaySpec, Weapon,
    WeaponDb, WEAPON_SCHEMA_VERSION,
};

/// Load the weapon database referenced by a drill library.
pub fn load_weapons(lib: &DrillLibrary) -> Result<WeaponDb, ContentError> {
    WeaponDb::from_path(lib.content_root().join("weapons.toml"))
}

/// Build a ready-to-run [`Drill`] for `drill_id` at `preset` from a loaded library.
pub fn build_drill(lib: &DrillLibrary, drill_id: &str, preset: GenrePreset) -> Result<Drill, ContentError> {
    build_drill_with_weapon(lib, drill_id, preset, None)
}

/// Like [`build_drill`], but `weapon_override` (when `Some` and non-empty) replaces the
/// weapon the drill config names. An unknown override id is an error; `None` / empty / blank
/// keeps the drill's own weapon.
pub fn build_drill_with_weapon(
    lib: &DrillLibrary,
    drill_id: &str,
    preset: GenrePreset,
    weapon_override: Option<&str>,
) -> Result<Drill, ContentError> {
    let cfg = lib
        .get(drill_id)
        .ok_or_else(|| ContentError::Invalid(format!("unknown drill `{drill_id}`")))?;
    let db = load_weapons(lib)?;
    let override_id = weapon_override.map(str::trim).filter(|s| !s.is_empty());
    let weapon = db.weapon(override_id.unwrap_or(cfg.weapon.as_str()))?.clone();
    Ok(Drill::new(cfg.clone(), &weapon, preset))
}
