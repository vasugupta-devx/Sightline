//! Wire and storage shapes for the telemetry crate.
//!
//! Every input struct deserialises with `#[serde(default)]` and *ignores unknown fields*, so the
//! bridge can pass a drill's result JSON straight in (extra fields such as `weak_axes` or
//! `sub_round_scores` are simply skipped).

use serde::{Deserialize, Serialize};

/// Number of tracked telemetry axes (mirrors `sim_core::AXIS_COUNT`).
pub const AXIS_COUNT: usize = 10;

/// Sliding window used by [`crate::Telemetry::recommend`].
pub const RECOMMEND_WINDOW_DAYS: u32 = 7;

/// `(axis key, display label)` in `Axis` enum order. Kept local so the crate stays free of a
/// `sim_core` dependency.
pub const AXES: [(&str, &str); AXIS_COUNT] = [
    ("accuracy", "Accuracy"),
    ("reaction", "Reaction"),
    ("tracking", "Tracking"),
    ("precision", "Flick Precision"),
    ("switching", "Target Switching"),
    ("angle_clearing", "Angle Clearing"),
    ("counter_strafe", "Counter-Strafe"),
    ("recoil_reset", "Recoil Reset"),
    ("tap_cadence", "Tap Cadence"),
    ("movement", "Movement"),
];

/// One logged shot. Used both as input (`log_session`'s `shots[]`) and output
/// (`query_session_shots`).
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct Shot {
    #[serde(default)]
    pub index: u32,
    #[serde(default)]
    pub target_id: u32,
    #[serde(default)]
    pub hit: bool,
    #[serde(default)]
    pub headshot: bool,
    #[serde(default)]
    pub reaction_ms: f32,
    #[serde(default)]
    pub error_deg: f32,
    #[serde(default)]
    pub reset_ms: f32,
    #[serde(default)]
    pub distance_m: f32,
    #[serde(default)]
    pub moving: bool,
    #[serde(default)]
    pub on_target: bool,
    /// Signed horizontal yaw overshoot at the moment of the shot, in degrees (+ = past the
    /// target). Added in schema v2; `0` means not measured.
    #[serde(default)]
    pub overshoot_deg: f32,
    /// Horizontal look travel since the previous shot, in degrees. Added in schema v2;
    /// `0` means unknown (a legacy row).
    #[serde(default)]
    pub flick_deg: f32,
}

/// Session payload accepted by `log_session(json)`.
#[derive(Debug, Clone, Default, PartialEq, Deserialize)]
#[serde(default)]
pub struct SessionInput {
    pub drill_id: String,
    pub drill_number: u32,
    pub title: String,
    pub preset: String,
    /// Unix epoch milliseconds. `0` is replaced with the current time by the store.
    pub started_at_unix_ms: i64,
    pub duration_ms: u32,
    pub score: u32,
    /// Accuracy as a percentage (`0..=100`). Stored verbatim.
    pub accuracy: f32,
    pub ttk_ms: f32,
    pub avg_reaction_ms: f32,
    pub overshoot_bias_deg: f32,
    pub counter_strafe_deadzone_pct: f32,
    pub recoil_reset_discipline_pct: f32,
    pub angle_clearing_score: f32,
    pub tap_cadence_rpm: f32,
    pub shots_fired: u32,
    pub shots_hit: u32,
    pub heads_hit: u32,
    pub kills: u32,
    pub best_combo: u32,
    /// cm/360 of the aim profile that was active while this session was played. Added in
    /// schema v2; `0` means unknown (legacy row).
    pub sens_cm360: f64,
    /// Per-axis scores in `Axis` enum order. Short arrays are zero-padded, extras ignored.
    pub axis_scores: Vec<f32>,
    /// Optional per-shot records written in the same transaction.
    pub shots: Vec<Shot>,
}

/// Session row returned by `query_recent`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SessionRow {
    pub id: i64,
    pub drill_id: String,
    pub drill_number: u32,
    pub title: String,
    pub preset: String,
    pub started_at_unix_ms: i64,
    pub duration_ms: u32,
    pub score: u32,
    pub accuracy: f32,
    pub ttk_ms: f32,
    pub avg_reaction_ms: f32,
    pub overshoot_bias_deg: f32,
    pub counter_strafe_deadzone_pct: f32,
    pub recoil_reset_discipline_pct: f32,
    pub angle_clearing_score: f32,
    pub tap_cadence_rpm: f32,
    pub shots_fired: u32,
    pub shots_hit: u32,
    pub heads_hit: u32,
    pub kills: u32,
    pub best_combo: u32,
    pub sens_cm360: f64,
    pub axis_scores: Vec<f32>,
}

/// `query_recent` response.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct RecentResponse {
    pub sessions: Vec<SessionRow>,
}

/// One axis row of `query_baselines`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct AxisBaseline {
    pub axis: String,
    pub label: String,
    pub avg: f32,
    pub samples: u32,
}

/// `query_baselines` response.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct BaselinesResponse {
    pub days: u32,
    pub session_count: u32,
    pub axes: Vec<AxisBaseline>,
}

/// One axis row of `recommend` (weakest first).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct AxisRank {
    pub axis: String,
    pub label: String,
    pub score: f32,
    pub samples: u32,
}

/// One recommended drill.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Recommendation {
    pub drill_id: String,
    pub title: String,
    pub axis: String,
    pub axis_label: String,
    pub reason: String,
    pub weight: f32,
}

/// `recommend` response.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct RecommendResponse {
    pub baselines_days: u32,
    pub session_count: u32,
    pub axes: Vec<AxisRank>,
    pub recommendations: Vec<Recommendation>,
}

/// `query_session_shots` response.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ShotsResponse {
    pub shots: Vec<Shot>,
}
