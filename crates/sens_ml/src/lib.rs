//! # sens_ml — explainable, offline sensitivity optimizer
//!
//! Pure Rust, zero Python, no network and **no game integration of any kind**: nothing in this
//! crate reads game memory, injects code, hooks processes or touches a running game. It only
//! looks at the trainer's own per-shot telemetry (`telemetry.db`) and returns a *suggestion*
//! that the player copies into the game by hand (see the `command` strings in the report).
//!
//! ## Pipeline
//!
//! 1. [`features::extract_features`] turns the most recent sessions + per-shot rows into an
//!    EWMA-weighted [`Features`] record: signed overshoot / undershoot split into micro
//!    (`< 3°`), mid (`3°–15°`) and wide (`> 15°`) flicks, first-shot accuracy, micro-corrections
//!    per hit, tracking lag ratio, recoil-reset discipline and a composite aim score.
//! 2. [`model::optimize`] combines three pressures into a cm/360 step: the feature pressure
//!    (overshoot/undershoot + corrections + tracking lag), an optional regularized ridge fit of
//!    the composite score against recorded sensitivities, and an optional blind A/B posterior.
//!    The single-step change is hard-capped at [`MAX_DELTA_PCT`] (±12 %).
//! 3. The [`OptimizeReport`] carries the recommendation in cm/360 and in VALORANT / CS2
//!    sensitivity, a 0–100 confidence, plain-language reasoning, the history curve, the
//!    overshoot histogram and the model's predicted score curve.
//!
//! The model is a transparent heuristic fitted to the player's own data — not a claim of
//! scientific optimality. Every number it uses is echoed back in `features`.

pub mod features;
pub mod model;

pub use features::{
    extract_features, is_shotgun_drill, shotgun_excluded_counts, BucketStats, Features, MlSession,
    MlShot, DEFAULT_WINDOW_SESSIONS, SHOTGUN_DRILL_NUMBERS,
};
pub use model::{
    cm360_from_sens, default_targets, optimize, optimize_json, sens_from_cm360, AbState,
    CurvePoint, GameOutput, GameTarget, Histogram, HistoryPoint, OptimizeReport, OptimizeRequest,
    SensPoint,
};

/// Crate version (matches the workspace version).
pub const VERSION: &str = env!("CARGO_PKG_VERSION");

/// Hard cap on a single recommendation step, in percent of the current cm/360.
pub const MAX_DELTA_PCT: f64 = 12.0;

/// Minimum number of sessions with shots before a recommendation is issued.
pub const MIN_SESSIONS: u32 = 3;

/// Minimum number of shots in the model window before a recommendation is issued.
pub const MIN_SHOTS: u32 = 12;
