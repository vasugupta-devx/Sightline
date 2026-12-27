//! Per-shot feature extraction for the sensitivity optimizer.

use serde::{Deserialize, Serialize};

/// Default number of most-recent sessions with shots used by the model window.
pub const DEFAULT_WINDOW_SESSIONS: usize = 12;
/// EWMA weight decay per session of age (newest session weight = 1.0).
pub const EWMA_DECAY: f64 = 0.85;
/// Flick magnitude upper bound (degrees) of the micro bucket (`< 3°`).
pub const MICRO_MAX_DEG: f64 = 3.0;
/// Flick magnitude lower bound (degrees) of the wide bucket (`> 15°`).
pub const WIDE_MIN_DEG: f64 = 15.0;
/// Extra shots per hit considered a clean baseline (denominator of the correction ratio).
pub const REFERENCE_CORRECTIONS: f64 = 0.5;
/// Signed overshoot below this magnitude (degrees) counts as centred.
pub const CENTRE_BAND_DEG: f64 = 0.05;
/// Drill numbers of the dedicated multi-pellet shotgun drills (#29-#32).
pub const SHOTGUN_DRILL_NUMBERS: [u32; 4] = [29, 30, 31, 32];

/// True when [drill_number] is one of the multi-pellet shotgun drills (#29-#32). Their weapons
/// fire a cone of pellets, so per-shot overshoot and flick numbers on these drills carry
/// pellet-cone variance rather than aim error. The sensitivity model drops them so shotgun
/// drills can never pollute rifle sensitivity recommendations.
pub fn is_shotgun_drill(drill_number: u32) -> bool {
    SHOTGUN_DRILL_NUMBERS.contains(&drill_number)
}

/// Replace non-finite numbers with zero so bad input can never propagate NaN.
pub fn finite(x: f64) -> f64 {
    if x.is_finite() {
        x
    } else {
        0.0
    }
}

fn clampf(x: f64, lo: f64, hi: f64) -> f64 {
    finite(x).clamp(lo, hi)
}

/// One shot row of the trainer's `shots` table (plus `flick_deg`, the horizontal look travel
/// since the previous shot). Unknown fields are ignored, missing fields default to zero/false.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct MlShot {
    pub hit: bool,
    pub headshot: bool,
    pub reaction_ms: f32,
    pub error_deg: f32,
    pub reset_ms: f32,
    pub distance_m: f32,
    pub moving: bool,
    pub on_target: bool,
    /// Signed horizontal yaw overshoot in degrees (+ = past the target). 0 = not measured.
    pub overshoot_deg: f32,
    /// Horizontal look travel since the previous shot, in degrees (0 = unknown / legacy row).
    pub flick_deg: f32,
}

/// One session row of the trainer's `sessions` table merged with its shots and the
/// sensitivity (cm/360) that was active when it was played (`0` = not recorded).
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct MlSession {
    pub id: i64,
    pub drill_number: u32,
    pub started_at_unix_ms: i64,
    pub duration_ms: u32,
    pub score: u32,
    pub accuracy: f32,
    pub ttk_ms: f32,
    pub avg_reaction_ms: f32,
    pub overshoot_bias_deg: f32,
    pub recoil_reset_discipline_pct: f32,
    pub counter_strafe_deadzone_pct: f32,
    pub angle_clearing_score: f32,
    pub tap_cadence_rpm: f32,
    pub shots_fired: u32,
    pub shots_hit: u32,
    pub heads_hit: u32,
    pub kills: u32,
    /// cm/360 active when the session was logged (0 = unknown, e.g. pre-0.3 rows).
    pub sens_cm360: f64,
    pub shots: Vec<MlShot>,
}

/// Signed overshoot / undershoot statistics of one flick-distance bucket.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct BucketStats {
    /// `micro` (< 3°), `mid` (3°–15°) or `wide` (> 15°).
    pub label: String,
    /// EWMA-weighted number of shots whose flick fell in this bucket.
    pub shots: f64,
    pub hits: f64,
    /// Weighted hits whose overshoot was actually measured (non-zero).
    pub signed: f64,
    pub hit_rate_pct: f64,
    /// Weighted mean signed overshoot over `signed` hits (+ = past the target).
    pub mean_overshoot_deg: f64,
    /// Weighted mean absolute overshoot over `signed` hits.
    pub abs_mean_overshoot_deg: f64,
    /// Share of `signed` hits with overshoot > +0.05° (0..1).
    pub overshoot_share: f64,
    /// Share of `signed` hits with overshoot < −0.05° (0..1).
    pub undershoot_share: f64,
    /// Weighted mean absolute angular error of every shot in the bucket.
    pub mean_abs_error_deg: f64,
}

/// EWMA-weighted feature vector of the model window. This is everything the optimizer sees.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Features {
    /// Sessions in the model window (most recent sessions that contain shots).
    pub sessions_used: u32,
    /// Total sessions available (before windowing).
    pub sessions_available: u32,
    pub shots_used: u32,
    pub signed_shots_used: u32,
    pub accuracy_pct: f64,
    pub headshot_pct: f64,
    pub first_shot_accuracy_pct: f64,
    pub avg_reaction_ms: f64,
    pub ttk_ms: f64,
    /// EWMA composite aim score of the window (0..100).
    pub composite_score: f64,
    /// Extra shots taken per successful hit (misses + hits until the next hit).
    pub micro_corrections_per_hit: f64,
    /// `micro_corrections_per_hit / 0.5` — "2.1× extra micro-corrections" in the reasoning.
    pub micro_correction_ratio: f64,
    /// Signed overshoot bias used by the model (+ = overshoot).
    pub overshoot_bias_deg: f64,
    /// `shots` (measured per shot), `session` (`overshoot_bias_deg` fallback) or `none`.
    pub overshoot_bias_source: String,
    pub micro: BucketStats,
    pub mid: BucketStats,
    pub wide: BucketStats,
    /// Miss rate on moving targets ÷ miss rate on static targets (1 = no tracking deficit).
    pub tracking_lag_ratio: f64,
    pub recoil_reset_discipline_pct: f64,
    pub error_mean_deg: f64,
    pub error_std_deg: f64,
    /// Shotgun-drill sessions (#29-#32) dropped from the model (pellet-cone variance).
    pub shotgun_sessions_excluded: u32,
    /// Shots inside those excluded shotgun sessions.
    pub shotgun_shots_excluded: u32,
}

#[derive(Default)]
struct W {
    num: f64,
    den: f64,
}

impl W {
    fn add(&mut self, w: f64, v: f64) {
        if w > 0.0 && v.is_finite() {
            self.num += w * v;
            self.den += w;
        }
    }
    fn mean(&self) -> Option<f64> {
        if self.den > 0.0 {
            Some(self.num / self.den)
        } else {
            None
        }
    }
}

#[derive(Default)]
struct BAcc {
    shots: f64,
    hits: f64,
    signed: f64,
    overshoot_sum: f64,
    abs_overshoot_sum: f64,
    positive: f64,
    negative: f64,
    error_sum: f64,
    error_n: f64,
}

impl BAcc {
    fn finish(self, label: &str) -> BucketStats {
        let signed = self.signed;
        BucketStats {
            label: label.to_string(),
            shots: self.shots,
            hits: self.hits,
            signed,
            hit_rate_pct: if self.shots > 0.0 { 100.0 * self.hits / self.shots } else { 0.0 },
            mean_overshoot_deg: if signed > 0.0 { self.overshoot_sum / signed } else { 0.0 },
            abs_mean_overshoot_deg: if signed > 0.0 { self.abs_overshoot_sum / signed } else { 0.0 },
            overshoot_share: if signed > 0.0 { self.positive / signed } else { 0.0 },
            undershoot_share: if signed > 0.0 { self.negative / signed } else { 0.0 },
            mean_abs_error_deg: if self.error_n > 0.0 { self.error_sum / self.error_n } else { 0.0 },
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Bucket {
    Micro,
    Mid,
    Wide,
}

/// Bucket a flick magnitude (degrees of horizontal travel since the previous shot).
pub fn bucket_for(flick_deg: f64) -> Bucket {
    if flick_deg < MICRO_MAX_DEG {
        Bucket::Micro
    } else if flick_deg > WIDE_MIN_DEG {
        Bucket::Wide
    } else {
        Bucket::Mid
    }
}

/// Number of non-shotgun sessions that count as "with shots" (the model's pool).
pub fn sessions_with_shots(sessions: &[MlSession]) -> usize {
    sessions
        .iter()
        .filter(|s| !is_shotgun_drill(s.drill_number) && (s.shots_fired > 0 || !s.shots.is_empty()))
        .count()
}

/// (sessions, shots) of the shotgun drills that the sensitivity model excludes.
pub fn shotgun_excluded_counts(sessions: &[MlSession]) -> (u32, u32) {
    let mut n = 0u32;
    let mut shots = 0u32;
    for s in sessions {
        if is_shotgun_drill(s.drill_number) && (s.shots_fired > 0 || !s.shots.is_empty()) {
            n = n.saturating_add(1);
            shots = shots.saturating_add(if s.shots.is_empty() { s.shots_fired } else { s.shots.len() as u32 });
        }
    }
    (n, shots)
}

/// The model window: the most recent `window` non-shotgun sessions that contain shots, sorted
/// ascending by `(started_at_unix_ms, id)`. Each entry carries its EWMA weight (newest = 1.0).
/// Shotgun drills (#29-#32) are skipped entirely so their pellet-cone spread never reaches the
/// overshoot, flick or composite-score statistics.
pub fn model_window(sessions: &[MlSession], window: usize) -> Vec<(f64, &MlSession)> {
    let mut valid: Vec<&MlSession> = sessions
        .iter()
        .filter(|s| !is_shotgun_drill(s.drill_number) && (s.shots_fired > 0 || !s.shots.is_empty()))
        .collect();
    valid.sort_by_key(|s| (s.started_at_unix_ms, s.id));
    let w = window.max(1);
    if valid.len() > w {
        valid = valid[valid.len() - w..].to_vec();
    }
    let n = valid.len();
    valid
        .into_iter()
        .enumerate()
        .map(|(i, s)| (EWMA_DECAY.powi((n - 1 - i) as i32), s))
        .collect()
}

/// Weighted mean and standard deviation of `error_deg` over the resolved shots of one session.
fn session_error_stats(shots: &[MlShot]) -> Option<(f64, f64)> {
    let mut n = 0.0;
    let mut sum = 0.0;
    let mut sum2 = 0.0;
    for s in shots {
        let e = finite(f64::from(s.error_deg));
        if s.hit || e > 0.0 {
            sum += e;
            sum2 += e * e;
            n += 1.0;
        }
    }
    if n <= 0.0 {
        return None;
    }
    let mean = sum / n;
    let var = (sum2 / n - mean * mean).max(0.0);
    Some((mean, var.sqrt()))
}

/// Composite aim score (0..100) of one session, built only from per-shot data:
/// 40 % accuracy + 12 % headshot rate + 18 % reaction + 20 % precision + 10 % stability.
pub fn composite_aim_score(shots: &[MlShot], avg_reaction_ms: f64) -> Option<f64> {
    let n = shots.len();
    if n == 0 {
        return None;
    }
    let nf = n as f64;
    let hits = shots.iter().filter(|s| s.hit).count() as f64;
    let heads = shots.iter().filter(|s| s.hit && s.headshot).count() as f64;
    let acc = 100.0 * hits / nf;
    let hs = if hits > 0.0 { 100.0 * heads / hits } else { 0.0 };
    let reaction = if avg_reaction_ms.is_finite() && avg_reaction_ms > 0.0 {
        clampf(100.0 * (1.0 - (avg_reaction_ms - 180.0) / 720.0), 0.0, 100.0)
    } else {
        50.0
    };
    let (err_mean, err_std) = session_error_stats(shots).unwrap_or((3.0, 1.0));
    let precision = clampf(100.0 * (1.0 - err_mean / 3.0), 0.0, 100.0);
    let stability = clampf(100.0 * (1.0 - err_std / 2.0), 0.0, 100.0);
    let score = 0.40 * acc + 0.12 * hs + 0.18 * reaction + 0.20 * precision + 0.10 * stability;
    Some(clampf(score, 0.0, 100.0))
}

/// Extra shots per hit: every miss increments a pending counter; the next hit collects it.
/// Returns `None` for a session without hits.
fn corrections_per_hit(shots: &[MlShot]) -> Option<f64> {
    let mut pending = 0u32;
    let mut collected = 0u32;
    let mut hits = 0u32;
    for s in shots {
        if s.hit {
            collected += pending;
            pending = 0;
            hits += 1;
        } else {
            pending = pending.saturating_add(1);
        }
    }
    if hits == 0 {
        None
    } else {
        Some(f64::from(collected) / f64::from(hits))
    }
}

/// Extract the EWMA-weighted feature vector of the model window.
pub fn extract_features(sessions: &[MlSession], window: usize) -> Features {
    let win = model_window(sessions, window);
    let (ex_sessions, ex_shots) = shotgun_excluded_counts(sessions);
    let mut f = Features {
        sessions_available: sessions_with_shots(sessions) as u32,
        shotgun_sessions_excluded: ex_sessions,
        shotgun_shots_excluded: ex_shots,
        ..Features::default()
    };
    if win.is_empty() {
        f.micro.label = "micro".into();
        f.mid.label = "mid".into();
        f.wide.label = "wide".into();
        f.tracking_lag_ratio = 1.0;
        f.overshoot_bias_source = "none".into();
        return f;
    }

    let mut acc = W::default();
    let mut head = W::default();
    let mut first = W::default();
    let mut reaction = W::default();
    let mut ttk = W::default();
    let mut comp = W::default();
    let mut corr = W::default();
    let mut reset = W::default();
    let mut bias_shots = W::default();
    let mut bias_session = W::default();
    let mut err_mean = W::default();
    let mut moving = W::default();
    let mut static_ = W::default();
    let mut micro = BAcc::default();
    let mut mid = BAcc::default();
    let mut wide = BAcc::default();
    let mut shots_used = 0u32;
    let mut signed_used = 0u32;

    for (w, s) in &win {
        let w = *w;
        let shots = &s.shots;
        shots_used = shots_used.saturating_add(shots.len() as u32);
        let hits = shots.iter().filter(|x| x.hit).count() as f64;
        let heads = shots.iter().filter(|x| x.hit && x.headshot).count() as f64;
        let n = shots.len() as f64;

        if n > 0.0 {
            acc.add(w, 100.0 * hits / n);
            if hits > 0.0 {
                head.add(w, 100.0 * heads / hits);
            }
            first.add(w, if shots[0].hit { 100.0 } else { 0.0 });
        } else {
            acc.add(w, clampf(f64::from(s.accuracy), 0.0, 100.0));
        }
        let r = finite(f64::from(s.avg_reaction_ms));
        if r > 0.0 {
            reaction.add(w, r);
        }
        let t = finite(f64::from(s.ttk_ms));
        if t > 0.0 {
            ttk.add(w, t);
        }
        if let Some(c) = composite_aim_score(shots, r) {
            comp.add(w, c);
        }
        if let Some(c) = corrections_per_hit(shots) {
            corr.add(w, c);
        }
        reset.add(w, clampf(f64::from(s.recoil_reset_discipline_pct), 0.0, 100.0));
        let session_bias = finite(f64::from(s.overshoot_bias_deg));
        if session_bias != 0.0 {
            bias_session.add(w, session_bias);
        }

        if let Some((m, _)) = session_error_stats(shots) {
            err_mean.add(w, m);
        }

        for shot in shots {
            let e = finite(f64::from(shot.error_deg));
            let signed = finite(f64::from(shot.overshoot_deg));
            let flick = finite(f64::from(shot.flick_deg));
            let measured_bias = shot.hit && signed != 0.0;
            if measured_bias {
                bias_shots.add(w, signed);
                signed_used = signed_used.saturating_add(1);
            }
            if shot.moving {
                moving.add(w, if shot.hit { 0.0 } else { 1.0 });
            } else {
                static_.add(w, if shot.hit { 0.0 } else { 1.0 });
            }
            if flick > 0.0 {
                let b = match bucket_for(flick) {
                    Bucket::Micro => &mut micro,
                    Bucket::Mid => &mut mid,
                    Bucket::Wide => &mut wide,
                };
                b.shots += w;
                if shot.hit {
                    b.hits += w;
                    if measured_bias {
                        b.signed += w;
                        b.overshoot_sum += w * signed;
                        b.abs_overshoot_sum += w * signed.abs();
                        if signed > CENTRE_BAND_DEG {
                            b.positive += w;
                        } else if signed < -CENTRE_BAND_DEG {
                            b.negative += w;
                        }
                    }
                }
                if shot.hit || e > 0.0 {
                    b.error_sum += w * e.abs();
                    b.error_n += w;
                }
            }
        }
    }

    f.sessions_used = win.len() as u32;
    f.shots_used = shots_used;
    f.signed_shots_used = signed_used;
    f.accuracy_pct = acc.mean().unwrap_or(0.0);
    f.headshot_pct = head.mean().unwrap_or(0.0);
    f.first_shot_accuracy_pct = first.mean().unwrap_or(0.0);
    f.avg_reaction_ms = reaction.mean().unwrap_or(0.0);
    f.ttk_ms = ttk.mean().unwrap_or(0.0);
    f.composite_score = comp.mean().unwrap_or(0.0);
    f.micro_corrections_per_hit = corr.mean().unwrap_or(0.0);
    f.micro_correction_ratio = finite(f.micro_corrections_per_hit / REFERENCE_CORRECTIONS).max(0.0);
    f.recoil_reset_discipline_pct = reset.mean().unwrap_or(0.0);
    f.error_mean_deg = err_mean.mean().unwrap_or(0.0);

    match bias_shots.mean() {
        Some(b) => {
            f.overshoot_bias_deg = b;
            f.overshoot_bias_source = "shots".into();
        }
        None => match bias_session.mean() {
            Some(b) => {
                f.overshoot_bias_deg = b;
                f.overshoot_bias_source = "session".into();
            }
            None => {
                f.overshoot_bias_deg = 0.0;
                f.overshoot_bias_source = "none".into();
            }
        },
    }

    let mm = moving.mean();
    let sm = static_.mean();
    f.tracking_lag_ratio = match (mm, sm) {
        (Some(m), Some(st)) if moving.den >= 3.0 && static_.den >= 3.0 => {
            clampf(m / st.max(0.05), 0.0, 4.0)
        }
        _ => 1.0,
    };

    // Weighted std of the per-shot error around the window mean.
    let em = f.error_mean_deg;
    let mut var_num = 0.0;
    let mut var_den = 0.0;
    for (w, s) in &win {
        for shot in &s.shots {
            let e = finite(f64::from(shot.error_deg));
            if shot.hit || e > 0.0 {
                let d = e - em;
                var_num += w * d * d;
                var_den += w;
            }
        }
    }
    f.error_std_deg = if var_den > 0.0 { (var_num / var_den).max(0.0).sqrt() } else { 0.0 };

    f.micro = micro.finish("micro");
    f.mid = mid.finish("mid");
    f.wide = wide.finish("wide");
    f
}
