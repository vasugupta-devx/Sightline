//! Model layer: turns [`Features`] into an explainable, capped cm/360 recommendation.
//!
//! The score model is a transparent regularized ridge fit (when sensitivity-tagged sessions
//! exist) combined with an EWMA-weighted feature pressure; see the crate docs for the overview.

use crate::features::{
    extract_features, finite, model_window, BucketStats, Features, MlSession, DEFAULT_WINDOW_SESSIONS,
};
use crate::{MAX_DELTA_PCT, MIN_SESSIONS, MIN_SHOTS};
use serde::{Deserialize, Serialize};

/// cm per inch (exact by definition).
pub const CM_PER_INCH: f64 = 2.54;
/// A single feature-only step saturates at ±10 %; regression / A/B weights can push the
/// combined step past [`MAX_DELTA_PCT`], which is where the hard cap engages.
pub const FEATURE_GAIN_PCT: f64 = 10.0;
/// Maximum weight of the sensitivity-regression pressure.
pub const REG_WEIGHT: f64 = 0.6;
/// Maximum weight of the blind A/B posterior pressure.
pub const AB_WEIGHT: f64 = 0.8;
/// Steps below this magnitude (percent) are treated as "hold".
pub const DEADBAND_PCT: f64 = 0.4;
/// Curvature of the predicted-score curve (points per squared log-sensitivity unit).
pub const CURVE_K: f64 = 55.0;
/// Baseline for normalising bucket overshoot (degrees).
pub const BIAS_SCALE_DEG: f64 = 1.0;

fn clampf(x: f64, lo: f64, hi: f64) -> f64 {
    finite(x).clamp(lo, hi)
}

/// cm/360 for a game sensitivity: `360 * 2.54 / (cm360 * dpi * yaw * sens)` inverted.
pub fn cm360_from_sens(yaw_deg: f64, sens: f64, dpi: f64) -> f64 {
    let denom = yaw_deg * sens * dpi;
    if !(denom.is_finite() && denom > 0.0) {
        return 0.0;
    }
    360.0 * CM_PER_INCH / denom
}

/// Game sensitivity for a target cm/360 (inverse of [`cm360_from_sens`]).
pub fn sens_from_cm360(yaw_deg: f64, cm360: f64, dpi: f64) -> f64 {
    let denom = yaw_deg * cm360 * dpi;
    if !(denom.is_finite() && denom > 0.0) {
        return 0.0;
    }
    360.0 * CM_PER_INCH / denom
}

/// Round to 3 decimals (the exported precision for sensitivity values).
pub fn round3(v: f64) -> f64 {
    if v.is_finite() {
        (v * 1000.0).round() / 1000.0
    } else {
        0.0
    }
}

fn fmt_trim(v: f64, decimals: usize) -> String {
    if !v.is_finite() {
        return "0".to_string();
    }
    let s = format!("{v:.decimals$}");
    if s.contains('.') {
        let s = s.trim_end_matches('0').trim_end_matches('.');
        if s == "-0" || s.is_empty() {
            "0".to_string()
        } else {
            s.to_string()
        }
    } else {
        s
    }
}

fn render_command(template: &str, sens: f64, yaw: f64, ads_mult: f64) -> String {
    template
        .replace("{sens}", &fmt_trim(sens, 4))
        .replace("{yaw}", &fmt_trim(yaw, 6))
        .replace("{ads_mult}", &fmt_trim(ads_mult, 4))
}

/// One game the recommendation is exported to (comes from `content/games.toml` via GDScript).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct GameTarget {
    pub id: String,
    pub label: String,
    pub yaw_deg: f64,
    pub sens_min: f64,
    pub sens_max: f64,
    /// Copy-paste template with `{sens}`, `{yaw}`, `{ads_mult}` placeholders.
    pub command_template: String,
}

impl Default for GameTarget {
    fn default() -> Self {
        Self {
            id: String::new(),
            label: String::new(),
            yaw_deg: 0.022,
            sens_min: 0.1,
            sens_max: 10.0,
            command_template: String::new(),
        }
    }
}

/// Built-in fallback targets matching `content/games.toml` (used when the request carries none).
pub fn default_targets() -> Vec<GameTarget> {
    vec![
        GameTarget {
            id: "valorant".into(),
            label: "VALORANT".into(),
            yaw_deg: 0.07,
            sens_min: 0.01,
            sens_max: 5.0,
            command_template: "MouseSensitivity={sens}".into(),
        },
        GameTarget {
            id: "cs2".into(),
            label: "Counter-Strike 2".into(),
            yaw_deg: 0.022,
            sens_min: 0.1,
            sens_max: 10.0,
            command_template: "sensitivity {sens}; m_yaw 0.022; zoom_sensitivity_ratio_mouse {ads_mult}".into(),
        },
    ]
}

/// Blind A/B Sens Finder state: paired rounds of the current sensitivity against the hidden
/// candidate (typically the last recommendation). The candidate wins a comparison when its
/// round scores higher; ties add half a win to both sides.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct AbState {
    /// Candidate sensitivity in cm/360.
    pub candidate_cm360: f64,
    /// Candidate sensitivity in the active game.
    pub candidate_sens: f64,
    pub wins_candidate: u32,
    pub wins_current: u32,
    pub ties: u32,
    pub round: u32,
}

/// Derived posterior of the blind A/B state, echoed in the report.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct AbReport {
    pub p_candidate_better: f64,
    /// Effective comparisons (ties count half).
    pub comparisons: f64,
    pub active: bool,
    /// Pressure in [-1, 1] (+ = prefer the candidate = increase cm/360).
    pub pressure: f64,
    /// Blend weight applied to [`AbReport::pressure`].
    pub weight: f64,
}

impl AbState {
    /// Beta(1 + wins, 1 + losses) posterior over "candidate is better".
    pub fn report(&self) -> AbReport {
        let wc = f64::from(self.wins_candidate) + 0.5 * f64::from(self.ties);
        let wk = f64::from(self.wins_current) + 0.5 * f64::from(self.ties);
        let comparisons = wc + wk;
        let p = if comparisons > 0.0 { (1.0 + wc) / (2.0 + comparisons) } else { 0.5 };
        let weight = AB_WEIGHT * clampf((comparisons - 2.0) / 2.0, 0.0, 1.0);
        let active = comparisons >= 3.0;
        let pressure = if active { clampf((p - 0.5) * 3.0, -1.0, 1.0) } else { 0.0 };
        AbReport { p_candidate_better: p, comparisons, active, pressure, weight }
    }
}

/// Everything the optimizer needs. GDScript sends every field except `sessions`; the bridge
/// fills `sessions` from `telemetry.db`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct OptimizeRequest {
    /// Sensitivity currently used in the active aim-profile game.
    pub current_sens: f64,
    pub dpi: f64,
    /// Aim-profile game id (used for labels and the `current` / `recommended` sens values).
    pub game_id: String,
    pub yaw_deg: f64,
    /// Optional direct cm/360 override (e.g. from the DPI-calibrated model); 0 = derive.
    pub cm360_override: f64,
    /// Model window size in sessions (0 = default 12, clamped to 1..=30).
    pub window_sessions: usize,
    /// Number of sessions echoed in `history` (0 = default 40, clamped to 1..=200).
    pub history_limit: usize,
    /// ADS zoom ratio used by `{ads_mult}` in command templates.
    pub ads_mult: f64,
    /// Export targets; empty = [`default_targets`].
    pub targets: Vec<GameTarget>,
    pub ab: Option<AbState>,
    pub sessions: Vec<MlSession>,
}

impl Default for OptimizeRequest {
    fn default() -> Self {
        Self {
            current_sens: 1.0,
            dpi: 800.0,
            game_id: "cs2".into(),
            yaw_deg: 0.022,
            cm360_override: 0.0,
            window_sessions: DEFAULT_WINDOW_SESSIONS,
            history_limit: 40,
            ads_mult: 1.0,
            targets: Vec::new(),
            ab: None,
            sessions: Vec::new(),
        }
    }
}

/// A sensitivity expressed as cm/360 and as the active game's sens value.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct SensPoint {
    pub cm360: f64,
    pub sens: f64,
    pub game_id: String,
    pub label: String,
}

/// One game's copy-paste output.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct GameOutput {
    pub id: String,
    pub label: String,
    /// Recommended sensitivity, rounded to 3 decimals and clamped to the game's range.
    pub sens: f64,
    /// Sensitivity currently equivalent to the player's cm/360 in this game.
    pub sens_current: f64,
    /// Recommended sensitivity before rounding, clamped to `[sens_min, sens_max]`.
    pub sens_exact: f64,
    pub cm360: f64,
    pub command: String,
    /// True when the rounded value hit the game's `sens_min` / `sens_max`.
    pub at_limit: bool,
    pub changed: bool,
}

/// One point of the predicted score curve.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct CurvePoint {
    pub cm360: f64,
    pub sens: f64,
    pub delta_pct: f64,
    pub score: f64,
}

/// One session of the sensitivity-tracking history.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct HistoryPoint {
    pub session_id: i64,
    pub started_at_unix_ms: i64,
    pub drill_number: u32,
    pub score: u32,
    pub accuracy_pct: f64,
    /// Composite aim score, or -1 when the session has no shots.
    pub composite: f64,
    pub overshoot_bias_deg: f64,
    pub cm360: f64,
    pub sens: f64,
    /// True when the session carried its own recorded sensitivity (not the current one).
    pub recorded_sens: bool,
}

/// Overshoot bias histogram over the model window (-3° … +3°, 0.5° bins).
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Histogram {
    pub lo_deg: f64,
    pub hi_deg: f64,
    pub bin_deg: f64,
    pub bins: Vec<u32>,
    pub under: u32,
    pub centred: u32,
    pub over: u32,
    pub mean_deg: f64,
    pub samples: u32,
}

/// Pressure breakdown of the three model signals (all in [-1, 1] before weighting).
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct PressureBreakdown {
    pub feature: f64,
    pub regression: f64,
    pub regression_weight: f64,
    pub ab: f64,
    pub ab_weight: f64,
    pub combined: f64,
    /// Score-vs-sensitivity slope at the current cm/360 (points per unit ln cm/360).
    pub regression_slope: f64,
    /// Ridge-fit preferred cm/360 as a percentage change from the current value (0 = none).
    pub regression_vertex_pct: f64,
    pub regression_sessions: u32,
}

/// Complete optimizer report (also the JSON payload of `TelemetryNode.sens_report`).
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct OptimizeReport {
    /// `collecting` (< 3 sessions or < 12 shots), `ready` or `invalid`.
    pub status: String,
    pub drills_needed: u32,
    pub sessions_used: u32,
    pub sessions_available: u32,
    pub shots_used: u32,
    pub confidence: u8,
    pub current: SensPoint,
    pub recommended: SensPoint,
    /// cm/360 change in percent (+ = more cm/360 = lower sensitivity).
    pub delta_pct: f64,
    /// Game-sens change in percent (+ = higher sensitivity value).
    pub sens_delta_pct: f64,
    pub raw_delta_pct: f64,
    pub cap_pct: f64,
    pub capped: bool,
    pub predicted_gain: f64,
    pub headline: String,
    pub reasoning: String,
    pub reasons: Vec<String>,
    pub pressure: PressureBreakdown,
    pub features: Features,
    pub outputs: Vec<GameOutput>,
    pub history: Vec<HistoryPoint>,
    pub curve: Vec<CurvePoint>,
    pub histogram: Histogram,
    pub ab: Option<AbReport>,
    pub ab_state: Option<AbState>,
    pub model: String,
    pub version: String,
}

// ---------------------------------------------------------------------------
// Pressure signals
// ---------------------------------------------------------------------------

fn bucket_signal(b: &BucketStats) -> Option<f64> {
    if b.signed < 1.0 {
        return None;
    }
    let raw = clampf(b.mean_overshoot_deg / BIAS_SCALE_DEG, -1.0, 1.0);
    // Low hit-rate buckets are less trustworthy: damp the signal by 0.5..1.0.
    let reliability = 0.5 + 0.5 * clampf(b.hit_rate_pct / 100.0, 0.0, 1.0);
    Some(raw * reliability)
}

/// Feature pressure in [-1, 1]: positive = lower sensitivity (more cm/360).
pub fn feature_pressure(f: &Features) -> f64 {
    let mut acc = 0.0;
    let mut weights = 0.0;
    for (b, w) in [(&f.micro, 0.50), (&f.mid, 0.30), (&f.wide, 0.20)] {
        if b.signed >= 3.0 {
            if let Some(sig) = bucket_signal(b) {
                acc += w * sig;
                weights += w;
            }
        }
    }
    let bias_signal = if weights > 0.0 {
        acc / weights
    } else {
        // Session-level `overshoot_bias_deg` fallback (legacy rows without per-shot data).
        clampf(f.overshoot_bias_deg / BIAS_SCALE_DEG, -1.0, 1.0) * 0.6
    };

    // Extra micro-corrections amplify the direction of the measured bias.
    let corr_excess = clampf((f.micro_corrections_per_hit - 0.5) / 1.0, 0.0, 1.5);
    let corr_gate = clampf(bias_signal.abs() / 0.3, 0.0, 1.0);
    let corr_term = 0.30 * corr_excess * bias_signal.signum() * corr_gate;

    // Struggling on moving targets (lag) is the one signal that argues for a higher sens.
    let lag_excess = clampf(f.tracking_lag_ratio - 1.0, 0.0, 1.5);
    let tracking_term = -0.40 * lag_excess;

    ((bias_signal + corr_term + tracking_term) / 0.9).tanh()
}

struct RegFit {
    pressure: f64,
    weight: f64,
    slope: f64,
    vertex_pct: f64,
    sessions: u32,
}

fn solve3(mut a: [[f64; 3]; 3], mut b: [f64; 3]) -> Option<[f64; 3]> {
    for i in 0..3 {
        let mut piv = i;
        for r in (i + 1)..3 {
            if a[r][i].abs() > a[piv][i].abs() {
                piv = r;
            }
        }
        if a[piv][i].abs() < 1e-12 {
            return None;
        }
        a.swap(i, piv);
        b.swap(i, piv);
        for r in (i + 1)..3 {
            let factor = a[r][i] / a[i][i];
            for c in i..3 {
                a[r][c] -= factor * a[i][c];
            }
            b[r] -= factor * b[i];
        }
    }
    let mut x = [0.0_f64; 3];
    for i in (0..3).rev() {
        let mut s = b[i];
        for c in (i + 1)..3 {
            s -= a[i][c] * x[c];
        }
        x[i] = s / a[i][i];
    }
    if x.iter().all(|v| v.is_finite()) {
        Some(x)
    } else {
        None
    }
}

/// Regularized (ridge) quadratic fit of the composite score against `ln(cm360)`, centred on
/// the current sensitivity. Returns `None` with fewer than 4 tagged sessions or too little
/// sensitivity spread.
fn regression_fit(sessions: &[MlSession], cm360_current: f64) -> Option<RegFit> {
    // Shotgun drills (#29-#32) are excluded: pellet-cone variance is not aim score.
    let mut rows: Vec<(i64, i64, f64, f64)> = sessions
        .iter()
        .filter(|s| !crate::features::is_shotgun_drill(s.drill_number))
        .filter(|s| s.sens_cm360.is_finite() && s.sens_cm360 > 0.0 && !s.shots.is_empty())
        .filter_map(|s| {
            crate::features::composite_aim_score(&s.shots, finite(f64::from(s.avg_reaction_ms)))
                .map(|y| (s.started_at_unix_ms, s.id, s.sens_cm360, y))
        })
        .collect();
    rows.sort_by_key(|r| (r.0, r.1));
    let n = rows.len();
    if n < 4 || !(cm360_current > 0.0) {
        return None;
    }
    let ws: Vec<f64> = (0..n).map(|i| 0.85_f64.powi((n - 1 - i) as i32)).collect();
    let zs: Vec<f64> = rows.iter().map(|r| (r.2 / cm360_current).ln().clamp(-0.40, 0.40)).collect();
    let zmin = zs.iter().cloned().fold(f64::INFINITY, f64::min);
    let zmax = zs.iter().cloned().fold(f64::NEG_INFINITY, f64::max);
    let spread = zmax - zmin;
    if !spread.is_finite() || spread < 0.03 {
        return None;
    }
    let lambda = 1.0;
    let mut m = [[0.0_f64; 3]; 3];
    let mut rhs = [0.0_f64; 3];
    for i in 0..n {
        let phi = [1.0, zs[i], zs[i] * zs[i]];
        let w = ws[i];
        let y = rows[i].3;
        for r in 0..3 {
            rhs[r] += w * phi[r] * y;
            for c in 0..3 {
                m[r][c] += w * phi[r] * phi[c];
            }
        }
    }
    m[1][1] += lambda;
    m[2][2] += lambda;
    let beta = solve3(m, rhs)?;
    let (b1, b2) = (beta[1], beta[2]);
    let (pressure, vertex_pct) = if b2 < -2.0 {
        let z_star = clampf(-b1 / (2.0 * b2), -0.30, 0.30);
        (clampf(z_star / 0.15, -1.0, 1.0), (z_star.exp() - 1.0) * 100.0)
    } else {
        (clampf(b1 / 6.0, -1.0, 1.0), 0.0)
    };
    let weight = REG_WEIGHT
        * clampf((n as f64 - 3.0) / 4.0, 0.0, 1.0)
        * clampf(spread / 0.08, 0.0, 1.0);
    Some(RegFit { pressure, weight, slope: b1, vertex_pct, sessions: n as u32 })
}

// ---------------------------------------------------------------------------
// Report pieces
// ---------------------------------------------------------------------------

fn build_histogram(sessions: &[MlSession], window: usize, fallback_bias: f64) -> Histogram {
    let mut h = Histogram { lo_deg: -3.0, hi_deg: 3.0, bin_deg: 0.5, bins: vec![0; 12], ..Histogram::default() };
    let mut sum = 0.0;
    for (_, s) in model_window(sessions, window) {
        for shot in &s.shots {
            let v = finite(f64::from(shot.overshoot_deg));
            if !(shot.hit && v != 0.0) {
                continue;
            }
            h.samples += 1;
            sum += v;
            if v > 0.05 {
                h.over += 1;
            } else if v < -0.05 {
                h.under += 1;
            } else {
                h.centred += 1;
            }
            if v >= h.lo_deg && v < h.hi_deg {
                let idx = (((v - h.lo_deg) / h.bin_deg).floor() as usize).min(h.bins.len() - 1);
                h.bins[idx] += 1;
            }
        }
    }
    h.mean_deg = if h.samples > 0 { sum / f64::from(h.samples) } else { fallback_bias };
    h
}

fn build_history(sessions: &[MlSession], limit: usize, cm360_current: f64, yaw: f64, dpi: f64) -> Vec<HistoryPoint> {
    // Shotgun drills (#29-#32) stay out of the sensitivity history curve as well.
    let mut all: Vec<&MlSession> =
        sessions.iter().filter(|s| !crate::features::is_shotgun_drill(s.drill_number)).collect();
    all.sort_by_key(|s| (s.started_at_unix_ms, s.id));
    let limit = limit.clamp(1, 200);
    if all.len() > limit {
        all = all[all.len() - limit..].to_vec();
    }
    all.into_iter()
        .map(|s| {
            let r = finite(f64::from(s.avg_reaction_ms));
            let composite = crate::features::composite_aim_score(&s.shots, r).unwrap_or(-1.0);
            let acc = if !s.shots.is_empty() {
                let hits = s.shots.iter().filter(|x| x.hit).count() as f64;
                100.0 * hits / s.shots.len() as f64
            } else {
                clampf(f64::from(s.accuracy), 0.0, 100.0)
            };
            let recorded = s.sens_cm360.is_finite() && s.sens_cm360 > 0.0;
            let cm = if recorded { s.sens_cm360 } else { cm360_current };
            HistoryPoint {
                session_id: s.id,
                started_at_unix_ms: s.started_at_unix_ms,
                drill_number: s.drill_number,
                score: s.score,
                accuracy_pct: acc,
                composite,
                overshoot_bias_deg: finite(f64::from(s.overshoot_bias_deg)),
                cm360: (cm * 10000.0).round() / 10000.0,
                sens: (sens_from_cm360(yaw, cm, dpi) * 10000.0).round() / 10000.0,
                recorded_sens: recorded,
            }
        })
        .collect()
}

fn build_curve(c0: f64, c_rec: f64, base: f64, gain: f64, yaw: f64, dpi: f64) -> Vec<CurvePoint> {
    let peak = base + gain;
    let ln_target = (c_rec / c0).ln();
    (0..25)
        .map(|i| {
            let t = -0.18 + 0.36 * (i as f64 / 24.0);
            let c = c0 * (1.0 + t);
            let d = (c / c0).ln() - ln_target;
            let score = peak - CURVE_K * d * d;
            // Display values are rounded (3-4 decimals) so the report survives a JSON round-trip
            // bit-for-bit.
            CurvePoint {
                cm360: c,
                sens: (sens_from_cm360(yaw, c, dpi) * 10000.0).round() / 10000.0,
                delta_pct: (t * 100_000.0).round() / 1000.0,
                score: (clampf(score, 0.0, 100.0) * 1000.0).round() / 1000.0,
            }
        })
        .collect()
}

fn f_has_bias(f: &Features) -> bool {
    f.micro.signed >= 3.0 || f.mid.signed >= 3.0 || f.wide.signed >= 3.0 || f.overshoot_bias_deg.abs() > 0.05
}

fn game_label(req: &OptimizeRequest, targets: &[GameTarget]) -> String {
    if let Some(t) = targets.iter().find(|t| t.id == req.game_id) {
        return t.label.clone();
    }
    if req.game_id.trim().is_empty() {
        "your game".to_string()
    } else {
        req.game_id.to_uppercase()
    }
}

fn bucket_phrase(name: &str, range: &str, b: &BucketStats) -> String {
    if b.signed >= 1.0 {
        let dir = if b.mean_overshoot_deg > 0.0 { "overshoot" } else { "undershoot" };
        let share = if b.mean_overshoot_deg > 0.0 { b.overshoot_share } else { b.undershoot_share } * 100.0;
        format!(
            "{} ({}): {} signed hits, mean {} {:+.2} deg, {:.0}% of signed hits {}, mean abs error {:.2} deg, hit rate {:.0}%.",
            name, range, b.signed.round() as i64, dir, b.mean_overshoot_deg, share, dir, b.mean_abs_error_deg, b.hit_rate_pct
        )
    } else {
        format!("{} ({}): no signed overshoot samples yet ({} shots, hit rate {:.0}%).", name, range, b.shots.round() as i64, b.hit_rate_pct)
    }
}

// ---------------------------------------------------------------------------
// Main entry point
// ---------------------------------------------------------------------------

/// Run the full optimizer on a request. Never panics: invalid numbers fall back to safe
/// defaults and NaN/Inf can not leak into the report.
pub fn optimize(req: &OptimizeRequest) -> OptimizeReport {
    let mut report = OptimizeReport {
        status: "invalid".into(),
        cap_pct: MAX_DELTA_PCT,
        model: "ridge-ewma-v1".into(),
        version: crate::VERSION.into(),
        ..OptimizeReport::default()
    };

    let dpi = if req.dpi.is_finite() && req.dpi > 0.0 { req.dpi } else { 800.0 };
    let yaw = if req.yaw_deg.is_finite() && req.yaw_deg > 0.0 { req.yaw_deg } else { 0.022 };
    let mut sens_cur = if req.current_sens.is_finite() && req.current_sens > 0.0 { req.current_sens } else { 1.0 };
    let mut c0 = if req.cm360_override.is_finite() && req.cm360_override > 0.0 {
        req.cm360_override
    } else {
        cm360_from_sens(yaw, sens_cur, dpi)
    };
    if !(c0.is_finite() && c0 > 0.0) {
        sens_cur = 1.0;
        c0 = cm360_from_sens(yaw, sens_cur, dpi);
    }
    if !(c0.is_finite() && c0 > 0.0) {
        return report;
    }
    report.status = "collecting".into();

    let window = if req.window_sessions == 0 { DEFAULT_WINDOW_SESSIONS } else { req.window_sessions.clamp(1, 30) };
    let history_limit = if req.history_limit == 0 { 40 } else { req.history_limit.clamp(1, 200) };
    let targets: Vec<GameTarget> = if req.targets.is_empty() { default_targets() } else { req.targets.clone() };
    let ads_mult = if req.ads_mult.is_finite() && req.ads_mult > 0.0 { req.ads_mult } else { 1.0 };
    let label_cur = game_label(req, &targets);

    let features = extract_features(&req.sessions, window);
    let ready = features.sessions_used >= MIN_SESSIONS && features.shots_used >= MIN_SHOTS;

    let p_feat = feature_pressure(&features);
    let reg = if ready { regression_fit(&req.sessions, c0) } else { None };
    let ab_state = req.ab.clone();
    let ab_report = ab_state.as_ref().map(|a| a.report());

    let reg_p = reg.as_ref().map(|r| r.pressure).unwrap_or(0.0);
    let reg_w = reg.as_ref().map(|r| r.weight).unwrap_or(0.0);
    // `AbReport::pressure` is "+ = prefer the candidate". Orient it along the cm/360 axis:
    // a preferred candidate below the current value pushes towards *lower* cm/360.
    let ab_sign = match ab_state.as_ref() {
        Some(a) if a.candidate_cm360.is_finite() && a.candidate_cm360 > 0.0 && a.candidate_cm360 < c0 => -1.0,
        _ => 1.0,
    };
    let ab_p = ab_sign * ab_report.as_ref().map(|a| if a.active { a.pressure } else { 0.0 }).unwrap_or(0.0);
    let ab_w = ab_report.as_ref().map(|a| if a.active { a.weight } else { 0.0 }).unwrap_or(0.0);
    let combined = if ready { clampf(p_feat + reg_w * reg_p + ab_w * ab_p, -1.5, 1.5) } else { 0.0 };
    let raw_pct = combined * FEATURE_GAIN_PCT;
    let mut delta_pct = clampf(raw_pct, -MAX_DELTA_PCT, MAX_DELTA_PCT);
    if !ready || raw_pct.abs() < DEADBAND_PCT {
        delta_pct = 0.0;
    }
    let capped = ready && raw_pct.abs() > MAX_DELTA_PCT + 1e-9;
    let c_rec = c0 * (1.0 + delta_pct / 100.0);
    let sens_rec = sens_from_cm360(yaw, c_rec, dpi);

    // --- confidence ---
    let n = f64::from(features.sessions_used);
    let data_c = if features.sessions_used == 0 { 0.0 } else { clampf(0.45 + 0.11 * (n - 3.0), 0.0, 1.0) };
    let shots_c = clampf(f64::from(features.shots_used) / 150.0, 0.0, 1.0);
    let agreement = if reg_w > 0.0 {
        if p_feat * reg_p >= 0.0 { 1.0 } else { 0.35 }
    } else if ab_w > 0.0 {
        if p_feat * ab_p >= 0.0 { 1.0 } else { 0.4 }
    } else if f_has_bias(&features) || features.tracking_lag_ratio > 1.05 {
        0.8
    } else {
        0.5
    };
    let strength = clampf(p_feat.abs() / 0.6, 0.0, 1.0);
    let confidence_raw = if ready { 100.0 * (0.42 * data_c + 0.24 * shots_c + 0.20 * agreement + 0.14 * strength) } else { 100.0 * (0.42 * data_c + 0.24 * shots_c) };
    let confidence = confidence_raw.round().clamp(0.0, 100.0) as u8;

    report.status = if ready { "ready".into() } else { "collecting".into() };
    report.drills_needed = MIN_SESSIONS.saturating_sub(features.sessions_used);
    report.sessions_used = features.sessions_used;
    report.sessions_available = features.sessions_available;
    report.shots_used = features.shots_used;
    report.confidence = confidence;
    report.current = SensPoint { cm360: c0, sens: sens_cur, game_id: req.game_id.clone(), label: label_cur.clone() };
    report.recommended = SensPoint { cm360: c_rec, sens: sens_rec, game_id: req.game_id.clone(), label: label_cur.clone() };
    report.delta_pct = delta_pct;
    report.raw_delta_pct = raw_pct;
    report.capped = capped;
    let gain = 4.0 * clampf(delta_pct.abs() / MAX_DELTA_PCT, 0.0, 1.0) * (f64::from(confidence) / 100.0);
    report.predicted_gain = gain;
    report.pressure = PressureBreakdown {
        feature: p_feat,
        regression: reg_p,
        regression_weight: reg_w,
        ab: ab_p,
        ab_weight: ab_w,
        combined,
        regression_slope: reg.as_ref().map(|r| r.slope).unwrap_or(0.0),
        regression_vertex_pct: reg.as_ref().map(|r| r.vertex_pct).unwrap_or(0.0),
        regression_sessions: reg.as_ref().map(|r| r.sessions).unwrap_or(0),
    };

    // --- outputs (Valorant / CS2 side by side) ---
    let show_old = round3(sens_cur);
    let show_new = round3(sens_rec);
    report.sens_delta_pct = if show_old > 0.0 { (show_new - show_old) / show_old * 100.0 } else { 0.0 };
    report.outputs = targets
        .iter()
        .filter(|t| t.yaw_deg.is_finite() && t.yaw_deg > 0.0)
        .map(|t| {
            let lo = if t.sens_min.is_finite() && t.sens_min > 0.0 { t.sens_min } else { 0.0001 };
            let hi = if t.sens_max.is_finite() && t.sens_max > lo { t.sens_max } else { 100.0 };
            let exact = clampf(sens_from_cm360(t.yaw_deg, c_rec, dpi), lo, hi);
            let rounded = round3(exact).clamp(lo, hi);
            let cur = round3(sens_from_cm360(t.yaw_deg, c0, dpi)).clamp(lo, hi);
            let template = if t.command_template.trim().is_empty() {
                default_targets().into_iter().find(|d| d.id == t.id).map(|d| d.command_template).unwrap_or_else(|| "{sens}".into())
            } else {
                t.command_template.clone()
            };
            GameOutput {
                id: t.id.clone(),
                label: t.label.clone(),
                sens: rounded,
                sens_current: cur,
                sens_exact: exact,
                cm360: c_rec,
                command: render_command(&template, rounded, t.yaw_deg, ads_mult),
                at_limit: (exact <= lo + 1e-9) || (exact >= hi - 1e-9),
                changed: (rounded - cur).abs() > 1e-9,
            }
        })
        .collect();

    // --- history, curve, histogram ---
    report.history = build_history(&req.sessions, history_limit, c0, yaw, dpi);
    report.curve = build_curve(c0, c_rec, features.composite_score, gain, yaw, dpi);
    report.histogram = build_histogram(&req.sessions, window, features.overshoot_bias_deg);
    report.features = features.clone();
    report.ab = ab_report.clone();
    report.ab_state = ab_state.clone();

    // --- reasoning ---
    let f = &features;
    let mut reasons: Vec<String> = Vec::new();
    reasons.push(bucket_phrase("Micro-flicks", "<3 deg", &f.micro));
    reasons.push(bucket_phrase("Mid-flicks", "3-15 deg", &f.mid));
    reasons.push(bucket_phrase("Wide flicks", ">15 deg", &f.wide));
    reasons.push(format!(
        "Micro-corrections: {:.2} extra shots per hit ({:.1}x the 0.5 clean baseline).",
        f.micro_corrections_per_hit, f.micro_correction_ratio
    ));
    if (f.tracking_lag_ratio - 1.0).abs() > 1e-6 {
        reasons.push(format!(
            "Tracking: moving-target miss rate is {:.2}x the static miss rate (lag ratio; >1.0 = lagging behind strafes).",
            f.tracking_lag_ratio
        ));
    }
    reasons.push(format!(
        "Window: {} session(s), {} shot(s), accuracy {:.1}%, first-shot accuracy {:.1}%, avg reaction {:.0} ms, composite aim score {:.1}.",
        f.sessions_used, f.shots_used, f.accuracy_pct, f.first_shot_accuracy_pct, f.avg_reaction_ms, f.composite_score
    ));
    if f.recoil_reset_discipline_pct > 0.0 {
        reasons.push(format!("Recoil-reset discipline: {:.0}% (a steady reset rhythm supports the new value).", f.recoil_reset_discipline_pct));
    }
    if let Some(r) = &reg {
        reasons.push(format!(
            "Sensitivity regression: {} sensitivity-tagged session(s), score-vs-ln(cm/360) slope {:+.2} pts, preferred cm/360 {:+.1}% from current (ridge fit, weight {:.2}).",
            r.sessions, r.slope, r.vertex_pct, r.weight
        ));
    }
    if let Some((a, rep)) = ab_state.as_ref().zip(ab_report.as_ref()) {
        reasons.push(format!(
            "Blind A/B: candidate preferred in {} of {} comparisons ({} ties, posterior {:.0}% candidate better).",
            a.wins_candidate, a.wins_candidate + a.wins_current + a.ties, a.ties, rep.p_candidate_better * 100.0
        ));
    }
    if capped {
        reasons.push(format!(
            "Step capped at +-{:.0}%: the uncapped estimate was {:+.1}% on cm/360.",
            MAX_DELTA_PCT, raw_pct
        ));
    }
    if f.shotgun_sessions_excluded > 0 {
        reasons.push(format!(
            "Excluded {} shotgun-drill session(s) ({} shots): pellet-cone spread is not aim error, so drills 29-32 stay out of the sensitivity model.",
            f.shotgun_sessions_excluded, f.shotgun_shots_excluded
        ));
    }
    if f.overshoot_bias_source == "session" {
        reasons.push("Per-shot overshoot was not recorded for these sessions; the session-level overshoot bias was used instead.".into());
    }

    // Headline + main clause.
    let pct = if show_old > 0.0 { (show_new - show_old) / show_old * 100.0 } else { 0.0 };
    if !ready {
        report.reasoning = format!(
            "Collecting data: {} of {} drills logged ({} shots). Finish {} more drill(s) to unlock the sensitivity recommendation.",
            features.sessions_used, MIN_SESSIONS, features.shots_used, report.drills_needed
        );
        report.headline = format!("Collecting data: {}/{} drills", features.sessions_used, MIN_SESSIONS);
    } else if delta_pct == 0.0 {
        report.reasoning = format!(
            "Hold {} sens ({:.1} cm/360): no consistent directional bias in the last {} drills (confidence {}%).",
            label_cur, f64::from(confidence), f.sessions_used, confidence
        );
        report.headline = format!("Hold {} sens {:.3} ({:.1} cm/360) - confidence {}%", label_cur, show_old, c0, confidence);
    } else {
        let dir = if delta_pct > 0.0 { "overshoot" } else { "undershoot" };
        let mut clause = String::new();
        let best_bucket = [("micro-flicks", &f.micro), ("mid-flicks", &f.mid), ("wide flicks", &f.wide)]
            .into_iter()
            .filter(|(_, b)| b.signed >= 1.0)
            .max_by(|a, b| a.1.abs_mean_overshoot_deg.partial_cmp(&b.1.abs_mean_overshoot_deg).unwrap_or(std::cmp::Ordering::Equal));
        if let Some((name, b)) = best_bucket {
            let agree = (b.mean_overshoot_deg > 0.0) == (delta_pct > 0.0);
            clause.push_str(&format!(
                "{}{:.1} deg {} on {}",
                if agree { "consistent " } else { "mixed " },
                b.mean_overshoot_deg.abs(),
                if b.mean_overshoot_deg > 0.0 { "overshoot" } else { "undershoot" },
                name
            ));
            if f.micro_corrections_per_hit > 0.5 {
                clause.push_str(&format!(" and {:.1}x extra micro-corrections", f.micro_correction_ratio));
            }
            let _ = dir;
        } else if let Some(r) = &reg {
            clause.push_str(&format!("composite aim score rises toward {:.1}% cm/360", r.vertex_pct));
        } else if f.tracking_lag_ratio > 1.05 && delta_pct < 0.0 {
            clause.push_str(&format!("{:.1}x higher miss rate on moving targets", f.tracking_lag_ratio));
        } else if ab_report.as_ref().map(|a| a.active).unwrap_or(false) {
            clause.push_str("the blind A/B rounds favour the candidate");
        } else {
            clause.push_str("the combined error and tracking signals");
        }
        report.reasoning = format!(
            "Recommended {} sens: {} (was {}, {}{:.1}%) - confidence {}%: {}.",
            label_cur,
            fmt_trim(show_new, 3),
            fmt_trim(show_old, 3),
            if pct >= 0.0 { "+" } else { "" },
            pct,
            confidence,
            clause
        );
        report.headline = format!(
            "Recommended {} sens: {} (was {}, {}{:.1}%) - confidence {}%",
            label_cur,
            fmt_trim(show_new, 3),
            fmt_trim(show_old, 3),
            if pct >= 0.0 { "+" } else { "" },
            pct,
            confidence
        );
    }
    report.reasons = reasons;
    report
}

/// Parse a request JSON and run [`optimize`]. Invalid JSON returns a minimal report with
/// `status = "error"`, never a panic.
pub fn optimize_json(request_json: &str) -> String {
    match serde_json::from_str::<OptimizeRequest>(request_json) {
        Ok(req) => match serde_json::to_string(&optimize(&req)) {
            Ok(s) => s,
            Err(_) => "{\"status\":\"error\",\"error\":\"serialize failed\"}".to_string(),
        },
        Err(e) => serde_json::json!({ "status": "error", "error": format!("invalid request: {e}") }).to_string(),
    }
}
