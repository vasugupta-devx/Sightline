//! True hardware DPI / CPI deviation calibrator.
//!
//! The user physically moves the mouse along a ruler by a known distance (10 cm, 20 cm and 30 cm
//! presets) while the raw accumulator records the counts. Because a count is a fixed fraction of
//! an inch in the sensor firmware, `measured_dpi = counts / (distance_cm / 2.54)`. Comparing that
//! with the DPI configured in the mouse software exposes the real sensor deviation (typically
//! ±1–5 % on 800/1600 DPI steps), and `compensation_multiplier = nominal / measured` is the factor
//! that makes cross-game cm/360 numbers physically true.
//!
//! Outlier handling is robust for small samples:
//!
//! 1. **Tukey IQR fences** — keep passes inside `[Q1 − 1.5·IQR, Q3 + 1.5·IQR]`.
//! 2. **Median + MAD** — also reject passes whose robust z-score
//!    `0.6745 · |x − median| / MAD` exceeds `3.5` (this is what catches a single bad pass in a
//!    3-pass run, where plain IQR cannot see an outlier yet).
//! 3. If that would leave fewer than two passes, the two passes closest to the median are kept and
//!    a warning is recorded.
//!
//! `measured_dpi` is the **median of the kept passes**. Any pass whose straight-line lateral drift
//! exceeds 3 % of its travel distance sets `needs_retry`.

use crate::sensitivity::CM_PER_INCH;
use crate::InputCalError;

/// Maximum tolerated perpendicular drift as a percentage of the travel distance.
pub const DRIFT_RETRY_THRESHOLD_PCT: f64 = 3.0;
/// Minimum number of physical passes required for a calibration.
pub const MIN_PASSES: usize = 3;

/// One physical ruler pass.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PassSample {
    /// Ruler distance the user moved the mouse along (cm). Must be > 0.
    pub distance_cm: f64,
    /// Raw counts recorded along the ruler axis (sign ignored).
    pub counts: f64,
    /// Perpendicular (vertical / diagonal) offset from the straight line (cm, ≥ 0).
    pub lateral_drift_cm: f64,
}

/// Per-pass outcome after outlier analysis.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PassOutcome {
    pub distance_cm: f64,
    pub counts: f64,
    pub measured_dpi: f64,
    pub drift_pct: f64,
    /// `false` when the pass was rejected as an outlier.
    pub kept: bool,
}

/// Result of a completed calibration.
#[derive(Debug, Clone, PartialEq)]
pub struct DpiReport {
    pub nominal_dpi: f64,
    /// Median of the kept passes (counts per inch).
    pub measured_dpi: f64,
    /// `(measured − nominal) / nominal × 100`. Positive = mouse is faster than configured.
    pub deviation_pct: f64,
    /// Ratio `nominal / measured`. Effective DPI is `nominal / compensation_multiplier`; if you
    /// keep the nominal DPI instead, multiply in-game sensitivity by `1 / compensation_multiplier`
    /// (`measured / nominal`).
    pub compensation_multiplier: f64,
    /// Calibrated DPI to feed into cm/360 and converter math: equals `measured_dpi`
    /// (`nominal / compensation_multiplier`). Alternatively keep the nominal DPI and multiply
    /// in-game sensitivity by `measured / nominal = 1 / compensation_multiplier` — both give the
    /// same physical cm/360.
    pub effective_dpi: f64,
    pub used_passes: usize,
    pub rejected_passes: usize,
    pub median_drift_pct: f64,
    pub max_drift_pct: f64,
    /// `true` when drift exceeded 3 % on any pass or passes were rejected.
    pub needs_retry: bool,
    pub warnings: Vec<String>,
    pub passes: Vec<PassOutcome>,
}

/// Calibrate from a complete set of passes (out-of-order passes are fine).
pub fn calibrate(nominal_dpi: f64, passes: &[PassSample]) -> Result<DpiReport, InputCalError> {
    if !(nominal_dpi.is_finite() && nominal_dpi > 0.0) {
        return Err(InputCalError::Invalid("nominal_dpi must be > 0".into()));
    }
    if passes.len() < MIN_PASSES {
        return Err(InputCalError::Invalid(format!(
            "at least {MIN_PASSES} passes are required (got {})",
            passes.len()
        )));
    }

    let mut dpis = Vec::with_capacity(passes.len());
    let mut drifts = Vec::with_capacity(passes.len());
    for (i, p) in passes.iter().enumerate() {
        if !(p.distance_cm.is_finite() && p.distance_cm > 0.0) {
            return Err(InputCalError::Invalid(format!("pass {i}: distance_cm must be > 0")));
        }
        if !(p.counts.is_finite() && p.counts.abs() > 0.0) {
            return Err(InputCalError::Invalid(format!("pass {i}: counts must be non-zero")));
        }
        if !(p.lateral_drift_cm.is_finite() && p.lateral_drift_cm >= 0.0) {
            return Err(InputCalError::Invalid(format!("pass {i}: lateral_drift_cm must be ≥ 0")));
        }
        let dpi = p.counts.abs() / (p.distance_cm / CM_PER_INCH);
        let drift = p.lateral_drift_cm / p.distance_cm * 100.0;
        dpis.push(dpi);
        drifts.push(drift);
    }

    let mut sorted = dpis.clone();
    sorted.sort_by(|a, b| a.total_cmp(b));
    let n = sorted.len();
    let (q1, q3) = (quartile(&sorted, 0.25), quartile(&sorted, 0.75));
    let iqr = q3 - q1;
    let lower_fence = q1 - 1.5 * iqr;
    let upper_fence = q3 + 1.5 * iqr;

    let median = median_sorted(&sorted);
    let deviations: Vec<f64> = dpis.iter().map(|d| (d - median).abs()).collect();
    let mut dev_sorted = deviations.clone();
    dev_sorted.sort_by(|a, b| a.total_cmp(b));
    let mad = median_sorted(&dev_sorted);

    let mut keep: Vec<bool> = dpis
        .iter()
        .enumerate()
        .map(|(i, &d)| {
            let in_fence = d >= lower_fence - 1e-12 && d <= upper_fence + 1e-12;
            let robust_ok = if mad > 1e-12 {
                0.6745 * deviations[i] / mad <= 3.5 + 1e-12
            } else {
                // All non-outliers identical: any deviation from the median is suspicious, but
                // tiny floating-point differences are fine.
                deviations[i] <= median * 1e-6
            };
            in_fence && robust_ok
        })
        .collect();

    let mut warnings = Vec::new();
    let kept_count = keep.iter().filter(|&&k| k).count();
    if kept_count < 2 {
        // Fall back to the two passes closest to the median so the report is still usable.
        let mut order: Vec<usize> = (0..n).collect();
        order.sort_by(|&a, &b| deviations[a].total_cmp(&deviations[b]));
        keep = vec![false; n];
        for &i in order.iter().take(2) {
            keep[i] = true;
        }
        warnings.push(format!(
            "Outlier rejection left fewer than two passes; kept the two closest to the median ({kept_count} would have remained)."
        ));
    }

    let kept_dpis: Vec<f64> = dpis.iter().zip(&keep).filter(|(_, k)| **k).map(|(d, _)| *d).collect();
    let kept_drifts: Vec<f64> = drifts.iter().zip(&keep).filter(|(_, k)| **k).map(|(d, _)| *d).collect();
    let mut kept_sorted = kept_dpis.clone();
    kept_sorted.sort_by(|a, b| a.total_cmp(b));
    let measured_dpi = median_sorted(&kept_sorted);
    let mut drift_sorted = kept_drifts.clone();
    drift_sorted.sort_by(|a, b| a.total_cmp(b));
    let median_drift_pct = median_sorted(&drift_sorted);
    let max_drift_pct = drifts.iter().copied().fold(0.0_f64, f64::max);

    let rejected = n - kept_dpis.len();
    if rejected > 0 {
        warnings.push(format!(
            "{rejected} pass(es) rejected as outliers by median + IQR analysis — repeat the calibration for a cleaner result."
        ));
    }
    if max_drift_pct > DRIFT_RETRY_THRESHOLD_PCT {
        warnings.push(format!(
            "Straight-line drift was {max_drift_pct:.1}% (limit {DRIFT_RETRY_THRESHOLD_PCT:.0}%) — move the mouse slower and straighter, then retry."
        ));
    }

    let deviation_pct = (measured_dpi - nominal_dpi) / nominal_dpi * 100.0;
    let compensation_multiplier = nominal_dpi / measured_dpi;

    let outcomes = (0..n)
        .map(|i| PassOutcome {
            distance_cm: passes[i].distance_cm,
            counts: passes[i].counts,
            measured_dpi: dpis[i],
            drift_pct: drifts[i],
            kept: keep[i],
        })
        .collect();

    Ok(DpiReport {
        nominal_dpi,
        measured_dpi,
        deviation_pct,
        compensation_multiplier,
        effective_dpi: measured_dpi,
        used_passes: kept_dpis.len(),
        rejected_passes: rejected,
        median_drift_pct,
        max_drift_pct,
        needs_retry: max_drift_pct > DRIFT_RETRY_THRESHOLD_PCT || rejected > 0,
        warnings,
        passes: outcomes,
    })
}

/// Linearly interpolated quantile (`q` in 0..=1) of a non-empty ascending slice.
fn quartile(sorted: &[f64], q: f64) -> f64 {
    debug_assert!(!sorted.is_empty());
    let pos = q * (sorted.len() - 1) as f64;
    let lo = pos.floor() as usize;
    let hi = pos.ceil() as usize;
    let frac = pos - lo as f64;
    sorted[lo] * (1.0 - frac) + sorted[hi] * frac
}

fn median_sorted(sorted: &[f64]) -> f64 {
    quartile(sorted, 0.5)
}

/// Current step of the guided 3-pass wizard, as consumed by the UI.
#[derive(Debug, Clone, PartialEq)]
pub struct DpiWizardState {
    pub active: bool,
    pub done: bool,
    pub nominal_dpi: f64,
    /// Index of the pass the user should perform next (equals `total_passes` when done/idle).
    pub pass_index: usize,
    pub total_passes: usize,
    /// Ruler distance for the next pass in cm (0 when not active).
    pub distance_cm: f64,
    pub report: Option<DpiReport>,
    pub message: String,
}

/// Guided multi-pass calibration session (the "DPI wizard" behind the UI).
#[derive(Debug, Clone, Default)]
pub struct DpiWizard {
    nominal_dpi: f64,
    distances: Vec<f64>,
    samples: Vec<PassSample>,
    active: bool,
    report: Option<DpiReport>,
    message: String,
}

impl DpiWizard {
    pub fn new() -> Self {
        Self::default()
    }

    /// Begin a guided run. `distances_cm` holds one ruler distance per pass (e.g. `[10, 20, 30]`).
    pub fn start(&mut self, nominal_dpi: f64, distances_cm: &[f64]) -> Result<DpiWizardState, InputCalError> {
        if !(nominal_dpi.is_finite() && (100.0..=32_000.0).contains(&nominal_dpi)) {
            return Err(InputCalError::Invalid("nominal_dpi must be between 100 and 32000".into()));
        }
        if distances_cm.len() < MIN_PASSES {
            return Err(InputCalError::Invalid(format!(
                "at least {MIN_PASSES} ruler passes are required"
            )));
        }
        if distances_cm.iter().any(|d| !(d.is_finite() && (5.0..=100.0).contains(d))) {
            return Err(InputCalError::Invalid("each pass distance must be between 5 and 100 cm".into()));
        }
        self.nominal_dpi = nominal_dpi;
        self.distances = distances_cm.to_vec();
        self.samples.clear();
        self.report = None;
        self.active = true;
        self.message = pass_message(0, self.samples.len(), self.distances.len(), self.distances[0]);
        Ok(self.state())
    }

    /// Record the raw counts of the pass currently in progress. `counts` is the signed travel along
    /// the ruler; `lateral_drift_cm` is the absolute perpendicular deviation.
    pub fn submit_pass(&mut self, counts: f64, lateral_drift_cm: f64) -> Result<DpiWizardState, InputCalError> {
        if !self.active {
            return Err(InputCalError::Invalid("no calibration in progress — call start() first".into()));
        }
        let idx = self.samples.len();
        let distance_cm = self.distances[idx];
        if !(counts.is_finite() && counts.abs() > 0.0) {
            return Err(InputCalError::Invalid("counts must be non-zero (no mouse movement recorded)".into()));
        }
        if !(lateral_drift_cm.is_finite() && lateral_drift_cm >= 0.0) {
            return Err(InputCalError::Invalid("lateral_drift_cm must be ≥ 0".into()));
        }
        self.samples.push(PassSample { distance_cm, counts, lateral_drift_cm });

        if self.samples.len() < self.distances.len() {
            let next = self.samples.len();
            self.message = pass_message(next, next, self.distances.len(), self.distances[next]);
            return Ok(self.state());
        }

        // All passes collected: run the robust analysis.
        let report = calibrate(self.nominal_dpi, &self.samples)?;
        self.active = false;
        self.message = if report.needs_retry {
            format!(
                "Calibration finished with warnings: measured {:.1} DPI ({:+.2}%). Drift or outliers detected — retry for a clean result.",
                report.measured_dpi, report.deviation_pct
            )
        } else {
            format!(
                "Calibration complete: measured {:.1} DPI ({:+.2}%). Compensation ×{:.4}.",
                report.measured_dpi, report.deviation_pct, report.compensation_multiplier
            )
        };
        self.report = Some(report);
        Ok(self.state())
    }

    /// Abort the run and clear the last report.
    pub fn cancel(&mut self) {
        self.active = false;
        self.samples.clear();
        self.report = None;
        self.message = "Calibration cancelled.".to_string();
    }

    /// Snapshot of the wizard for the UI.
    pub fn state(&self) -> DpiWizardState {
        let total = self.distances.len();
        let idx = self.samples.len();
        let done = self.report.is_some();
        let next_index = if self.active { idx } else { total };
        let distance_cm = if self.active && idx < total { self.distances[idx] } else { 0.0 };
        DpiWizardState {
            active: self.active,
            done,
            nominal_dpi: self.nominal_dpi,
            pass_index: next_index,
            total_passes: total,
            distance_cm,
            report: self.report.clone(),
            message: if self.message.is_empty() { "DPI calibrator idle.".to_string() } else { self.message.clone() },
        }
    }
}

fn pass_message(index: usize, _submitted: usize, total: usize, distance_cm: f64) -> String {
    format!(
        "Pass {} of {} — move the mouse exactly {:.1} cm along the ruler.",
        index + 1,
        total,
        distance_cm
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pass(distance_cm: f64, counts_per_cm: f64) -> PassSample {
        PassSample { distance_cm, counts: counts_per_cm * distance_cm, lateral_drift_cm: 0.1 }
    }

    #[test]
    fn perfect_mouse_at_nominal() {
        // True 800 DPI mouse: 800 / 2.54 = 314.9606 counts per cm.
        let cpc = 800.0 / CM_PER_INCH;
        let passes = [pass(10.0, cpc), pass(20.0, cpc), pass(30.0, cpc)];
        let r = calibrate(800.0, &passes).unwrap();
        assert!((r.measured_dpi - 800.0).abs() < 1e-9, "{}", r.measured_dpi);
        assert!(r.deviation_pct.abs() < 1e-9);
        assert!((r.compensation_multiplier - 1.0).abs() < 1e-12);
        assert_eq!(r.used_passes, 3);
        assert_eq!(r.rejected_passes, 0);
        assert!(!r.needs_retry, "{:?}", r.warnings);
        // Drift per pass: 0.1/10, 0.1/20, 0.1/30 cm → 1.0 %, 0.5 %, 0.333 %; the median is 0.5 %.
        assert!((r.median_drift_pct - 0.5).abs() < 1e-9, "{}", r.median_drift_pct);
    }

    #[test]
    fn sensor_deviation_and_compensation() {
        // Mouse configured for 800 DPI whose sensor actually reports 1600 DPI counts (2× fast).
        let cpc = 1600.0 / CM_PER_INCH;
        let passes = [pass(10.0, cpc * 1.02), pass(20.0, cpc * 1.02), pass(30.0, cpc * 1.02)];
        let r = calibrate(800.0, &passes).unwrap();
        assert!((r.measured_dpi - 800.0 * 2.0 * 1.02).abs() < 1e-6, "{}", r.measured_dpi);
        assert!((r.deviation_pct - 104.0).abs() < 1e-6);
        assert!((r.compensation_multiplier - 1.0 / 2.04).abs() < 1e-9);
        assert!((r.effective_dpi - r.measured_dpi).abs() < 1e-9);
        // Compensating restores the nominal physical speed:
        assert!((r.measured_dpi * r.compensation_multiplier - 800.0).abs() < 1e-9);
    }

    #[test]
    fn single_bad_pass_is_rejected_in_a_three_pass_run() {
        let cpc = 800.0 / CM_PER_INCH;
        let passes = [pass(10.0, cpc), pass(20.0, cpc * 1.004), pass(30.0, cpc * 1.75)];
        let r = calibrate(800.0, &passes).unwrap();
        assert_eq!(r.used_passes, 2, "outlier pass should be dropped");
        assert_eq!(r.rejected_passes, 1);
        assert!(!r.passes[2].kept);
        assert!((r.measured_dpi - 800.0 * 1.002).abs() < 0.5, "{}", r.measured_dpi);
        assert!(r.needs_retry, "rejected passes must prompt a retry");
        assert!(r.warnings.iter().any(|w| w.contains("outlier")));
    }

    #[test]
    fn iqr_fence_rejects_with_many_passes() {
        let cpc = 800.0 / CM_PER_INCH;
        // 6 passes around 800 DPI with ±0.3% noise, one pass at 860 (+7.5%).
        let passes = [
            pass(10.0, cpc * 0.997),
            pass(10.0, cpc * 1.003),
            pass(20.0, cpc * 0.999),
            pass(20.0, cpc * 1.001),
            pass(30.0, cpc * 1.002),
            pass(30.0, cpc * 1.075),
        ];
        let r = calibrate(800.0, &passes).unwrap();
        assert_eq!(r.rejected_passes, 1);
        assert!(!r.passes[5].kept);
        assert!(r.used_passes == 5);
        assert!((r.measured_dpi - 800.0).abs() < 2.0, "{}", r.measured_dpi);
    }

    #[test]
    fn drift_over_three_percent_flags_retry() {
        let cpc = 800.0 / CM_PER_INCH;
        let passes = [
            PassSample { distance_cm: 10.0, counts: cpc * 10.0, lateral_drift_cm: 0.45 }, // 4.5 %
            pass(20.0, cpc),
            pass(30.0, cpc),
        ];
        let r = calibrate(800.0, &passes).unwrap();
        assert!(r.needs_retry);
        assert!((r.max_drift_pct - 4.5).abs() < 1e-9);
        assert!((r.measured_dpi - 800.0).abs() < 1e-6);
        assert!(r.warnings.iter().any(|w| w.contains("drift")));
    }

    #[test]
    fn drift_exactly_at_threshold_is_allowed() {
        let cpc = 800.0 / CM_PER_INCH;
        let passes = [
            PassSample { distance_cm: 10.0, counts: cpc * 10.0, lateral_drift_cm: 0.30 }, // 3.0 %
            pass(20.0, cpc),
            pass(30.0, cpc),
        ];
        let r = calibrate(800.0, &passes).unwrap();
        assert!(!r.needs_retry, "{:?}", r.warnings);
    }

    #[test]
    fn sign_of_counts_is_ignored_and_validation_happens() {
        let cpc = 800.0 / CM_PER_INCH;
        let mut passes = [pass(10.0, cpc), pass(20.0, cpc), pass(30.0, cpc)];
        passes[1].counts = -passes[1].counts;
        let r = calibrate(800.0, &passes).unwrap();
        assert!((r.measured_dpi - 800.0).abs() < 1e-9);
        assert!(calibrate(800.0, &passes[..2]).is_err());
        assert!(calibrate(0.0, &passes).is_err());
        let mut bad = passes;
        bad[0].distance_cm = 0.0;
        assert!(calibrate(800.0, &bad).is_err());
    }

    #[test]
    fn wizard_three_pass_flow() {
        let cpc = 800.0 / CM_PER_INCH * 1.03;
        let mut wiz = DpiWizard::new();
        let idle = wiz.state();
        assert!(!idle.active && !idle.done);
        assert!(wiz.submit_pass(100.0, 0.0).is_err());

        let s = wiz.start(800.0, &[10.0, 20.0, 30.0]).unwrap();
        assert!(s.active && !s.done);
        assert_eq!((s.pass_index, s.total_passes), (0, 3));
        assert!((s.distance_cm - 10.0).abs() < 1e-9);
        assert!(s.message.starts_with("Pass 1 of 3"));

        let s = wiz.submit_pass(cpc * 10.0, 0.1).unwrap();
        assert!(s.active);
        assert_eq!(s.pass_index, 1);
        assert!((s.distance_cm - 20.0).abs() < 1e-9);

        wiz.submit_pass(cpc * 20.0, 0.2).unwrap();
        let s = wiz.submit_pass(cpc * 30.0, 0.3).unwrap();
        assert!(!s.active && s.done);
        let rep = s.report.expect("report");
        assert!((rep.deviation_pct - 3.0).abs() < 1e-6, "{}", rep.deviation_pct);
        assert!((rep.compensation_multiplier - 1.0 / 1.03).abs() < 1e-9);
        assert_eq!(s.pass_index, 3);
        assert_eq!(s.distance_cm, 0.0);

        wiz.cancel();
        let s = wiz.state();
        assert!(!s.active && !s.done && s.report.is_none());
    }

    #[test]
    fn wizard_validates_start_inputs() {
        let mut wiz = DpiWizard::new();
        assert!(wiz.start(50.0, &[10.0, 20.0, 30.0]).is_err());
        assert!(wiz.start(800.0, &[10.0, 20.0]).is_err());
        assert!(wiz.start(800.0, &[10.0, 20.0, 500.0]).is_err());
        assert!(wiz.start(800.0, &[10.0, 20.0, 30.0]).is_ok());
        assert!(wiz.submit_pass(0.0, 0.0).is_err());
        // A failed submit does not advance the pass index.
        assert_eq!(wiz.state().pass_index, 0);
    }
}
