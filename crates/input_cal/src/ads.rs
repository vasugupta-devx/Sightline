//! Aim-down-sights / scope sensitivity matching.
//!
//! Two families are supported:
//!
//! * **360° matching** — the same angular rotation per count in hipfire and in the scope
//!   (multiplier = 1.0). Simple, but the crosshair feels faster when zoomed in.
//! * **Monitor Distance Matching (MDM)** — the mouse distance needed to reach the same
//!   *fraction `f` of the half-screen* is identical in hipfire and in the scope. `f = 0` matches
//!   only the pixel at the centre of the screen (pure zoom compensation), `f = 1` matches the
//!   screen edge. Typical values: 0 %, 56.25 %, 75 %, 100 %.
//!
//! Derivation (horizontal FOV, same aspect for both):
//!
//! ```text
//! θ_hip(f) = atan(f · tan(hip/2))          θ_ads(f) = atan(f · tan(ads/2))
//! m(f)     = θ_ads(f) / θ_hip(f)           (monitor-distance matched ADS multiplier)
//! ```
//!
//! with `tan(ads/2) = tan(hip/2) / zoom`, so `m(0) = 1 / zoom` and `m(1) = ads / hip`.

/// How ADS sensitivity is matched to hipfire.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum AimMode {
    /// Same degrees per count in every aim state (multiplier = 1.0).
    Match360,
    /// Monitor distance fraction in `0.0..=1.0` (0 % = centre, 1.0 = 100 %).
    MonitorDistance(f64),
}

impl AimMode {
    /// Parse the UI convention: `360` (or anything ≥ 100 excluded…) → 360° matching, otherwise
    /// the value is a monitor-distance percentage clamped to `0..=100`.
    pub fn from_percent(percent: f64) -> Self {
        if percent.is_finite() && percent >= 359.5 {
            AimMode::Match360
        } else if percent.is_finite() {
            AimMode::MonitorDistance((percent / 100.0).clamp(0.0, 1.0))
        } else {
            AimMode::Match360
        }
    }
}

/// Half-FOV (radians) of a scope whose zoom divisor is `zoom` at hipfire half-FOV `hip_half`.
pub fn scoped_half_fov(hip_hfov_deg: f64, zoom: f64) -> f64 {
    let hip = (hip_hfov_deg * 0.5).to_radians();
    (hip.tan() / zoom.max(1e-6)).atan()
}

/// ADS sensitivity multiplier relative to hipfire.
///
/// Multiply the hipfire in-game sensitivity by this value (or configure the game's ADS
/// sensitivity field with it when the game expresses ADS as a multiplier).
pub fn ads_multiplier(hip_hfov_deg: f64, zoom: f64, mode: AimMode) -> f64 {
    if hip_hfov_deg.is_nan() || hip_hfov_deg <= 1.0 || hip_hfov_deg >= 179.0 || zoom.is_nan() || zoom <= 0.0 {
        return f64::NAN;
    }
    let hip_half = (hip_hfov_deg * 0.5).to_radians();
    let ads_half = scoped_half_fov(hip_hfov_deg, zoom);
    match mode {
        AimMode::Match360 => 1.0,
        AimMode::MonitorDistance(f) => {
            let f = f.clamp(0.0, 1.0);
            if f < 1e-9 {
                // Limit f → 0: tan(ads/2) / tan(hip/2) = 1 / zoom.
                ads_half.tan() / hip_half.tan()
            } else {
                (f * ads_half.tan()).atan() / (f * hip_half.tan()).atan()
            }
        }
    }
}

/// Convenience wrapper using the UI percentage convention (`mdm_percent >= 359.5` → 360° matching).
pub fn ads_multiplier_percent(hip_hfov_deg: f64, zoom: f64, mdm_percent: f64) -> f64 {
    ads_multiplier(hip_hfov_deg, zoom, AimMode::from_percent(mdm_percent))
}

/// Hipfire sensitivity for an ADS sensitivity so that the aim state matches under `mode`.
/// (In games where the ADS field is a multiplier, this is simply `1 / ads_multiplier`; in games
/// where the ADS field is an absolute sensitivity, it is `hip_sens * ads_multiplier`.)
pub fn ads_absolute_sensitivity(hip_sens: f64, hip_hfov_deg: f64, zoom: f64, mode: AimMode) -> f64 {
    hip_sens * ads_multiplier(hip_hfov_deg, zoom, mode)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn zero_percent_is_pure_zoom_compensation() {
        for zoom in [1.15_f64, 1.25, 2.0, 3.5, 4.0] {
            let m = ads_multiplier(103.0, zoom, AimMode::MonitorDistance(0.0));
            assert!((m - 1.0 / zoom).abs() < 1e-9, "zoom {zoom}: m = {m}");
        }
    }

    #[test]
    fn three_sixty_matching_is_one() {
        assert_eq!(ads_multiplier(103.0, 2.0, AimMode::Match360), 1.0);
        assert_eq!(ads_multiplier_percent(103.0, 4.0, 360.0), 1.0);
    }

    #[test]
    fn hundred_percent_is_half_fov_ratio() {
        // zoom 2.0 at 103° hip: ads_half = atan(tan(51.5°)/2).
        let hip_half = 51.5_f64.to_radians();
        let ads_half = (hip_half.tan() / 2.0).atan();
        let m = ads_multiplier(103.0, 2.0, AimMode::MonitorDistance(1.0));
        assert!((m - ads_half / hip_half).abs() < 1e-9, "m = {m}");
    }

    #[test]
    fn monotonic_in_monitor_distance_and_below_one_when_zoomed() {
        let hip = 103.0;
        let zoom = 3.5;
        let mut prev = 0.0;
        for pct in [0.0, 25.0, 56.25, 75.0, 100.0, 360.0] {
            let m = ads_multiplier_percent(hip, zoom, pct);
            assert!(m >= prev - 1e-12, "not monotonic at {pct}%: {m} < {prev}");
            assert!(m <= 1.0 + 1e-12, "{pct}%: {m} > 1");
            prev = m;
        }
        // 56.25% is strictly between 0% and 100% for a real zoom.
        let m0 = ads_multiplier_percent(hip, zoom, 0.0);
        let m56 = ads_multiplier_percent(hip, zoom, 56.25);
        let m100 = ads_multiplier_percent(hip, zoom, 100.0);
        assert!(m0 < m56 && m56 < m100, "{m0} {m56} {m100}");
    }

    #[test]
    fn documented_reference_value() {
        // 103° HFOV hipfire, 2× scope, 100 % MDM: ads_half = atan(tan(51.5°) / 2) ≈ 32.148°,
        // m = 32.148 / 51.5 ≈ 0.6243.
        let m = ads_multiplier_percent(103.0, 2.0, 100.0);
        let expected = (51.5_f64.to_radians().tan() / 2.0).atan().to_degrees() / 51.5;
        assert!((m - expected).abs() < 1e-9, "{m} vs {expected}");
        assert!((m - 0.624_3).abs() < 5e-4, "{m}");
    }

    #[test]
    fn nan_guards() {
        assert!(ads_multiplier(0.0, 2.0, AimMode::Match360).is_nan());
        assert!(ads_multiplier(103.0, 0.0, AimMode::Match360).is_nan());
    }
}
