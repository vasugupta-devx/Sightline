//! Universal sensitivity math: counts → degrees → 360° distances, eDPI and cross-game transfer.

use crate::error::InputCalError;

/// Centimetres per inch (exact by definition).
pub const CM_PER_INCH: f64 = 2.54;

/// A fully resolved sensitivity profile for one game / sensitivity / DPI / scope combination.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SensProfile {
    /// Game sensitivity value as typed by the user.
    pub sens: f64,
    pub dpi: f64,
    /// Scope zoom divisor (1.0 = hipfire).
    pub zoom: f64,
    /// Base yaw of the game (deg per count at sens 1, or the m_yaw for `m_yaw` games).
    pub yaw_deg: f64,
    /// Effective degrees per raw mouse count for the requested scope.
    pub deg_per_count: f64,
    /// Raw counts for a full 360° turn.
    pub counts360: f64,
    pub in360: f64,
    pub cm360: f64,
    /// Effective DPI (sensitivity × DPI). For `m_yaw` games this is `yaw / default_yaw × dpi × sens`.
    pub edpi: f64,
}

/// Degrees per count for game sensitivity × yaw.
pub fn deg_per_count(yaw_deg: f64, sens: f64) -> f64 {
    yaw_deg * sens
}

/// Centimetres of mouse travel required for a full 360° turn.
pub fn cm_per_360(dpi: f64, deg_per_count: f64) -> f64 {
    if dpi <= 0.0 || deg_per_count <= 0.0 {
        return f64::NAN;
    }
    counts_per_360(deg_per_count) / dpi * CM_PER_INCH
}

/// Inches of mouse travel required for a full 360° turn.
pub fn in_per_360(dpi: f64, deg_per_count: f64) -> f64 {
    if dpi <= 0.0 || deg_per_count <= 0.0 {
        return f64::NAN;
    }
    counts_per_360(deg_per_count) / dpi
}

/// Raw counts required for a full 360° turn.
pub fn counts_per_360(deg_per_count: f64) -> f64 {
    360.0 / deg_per_count
}

/// eDPI = DPI × sensitivity.
pub fn edpi(dpi: f64, sens: f64) -> f64 {
    dpi * sens
}

/// Game sensitivity needed for a target hipfire cm/360 at the given DPI.
///
/// Works for `m_yaw` games too: the result is the m_yaw value itself.
pub fn sens_for_cm360(yaw_deg: f64, cm360: f64, dpi: f64, m_yaw_mode: bool) -> f64 {
    if cm360 <= 0.0 || dpi <= 0.0 {
        return f64::NAN;
    }
    let counts = cm360 / CM_PER_INCH * dpi;
    let dpc = 360.0 / counts;
    if m_yaw_mode {
        dpc
    } else {
        dpc / yaw_deg
    }
}

/// Convert a sensitivity from one game to another, preserving degrees per count (hipfire).
///
/// `from` and `to` are `(yaw_deg, m_yaw_mode)` pairs.
pub fn convert_sensitivity(from: (f64, bool), sens: f64, to: (f64, bool)) -> f64 {
    let from_dpc = if from.1 { sens } else { from.0 * sens };
    if to.1 {
        from_dpc
    } else {
        from_dpc / to.0
    }
}

/// Resolve a complete profile. `zoom` applies the 0% monitor-distance ADS multiplier
/// (pure zoom: `deg_per_count / zoom`), which is the convention used for the "what is my
/// cm/360 while scoped" readout.
pub fn profile(yaw_deg: f64, m_yaw_mode: bool, sens: f64, dpi: f64, zoom: f64) -> Result<SensProfile, InputCalError> {
    if sens.is_nan() || sens <= 0.0 || dpi.is_nan() || dpi <= 0.0 || zoom.is_nan() || zoom <= 0.0 {
        return Err(InputCalError::Invalid(format!(
            "sens ({sens}), dpi ({dpi}) and zoom ({zoom}) must all be > 0"
        )));
    }
    let base = if m_yaw_mode { sens } else { yaw_deg * sens };
    let dpc = base / zoom;
    let counts360 = counts_per_360(dpc);
    let in360 = counts360 / dpi;
    let cm360 = in360 * CM_PER_INCH;
    let edpi = if m_yaw_mode {
        // Express eDPI on the same scale as the game's default yaw so values stay comparable.
        let default_yaw = 0.022;
        dpi * (sens / default_yaw)
    } else {
        dpi * sens
    };
    Ok(SensProfile {
        sens,
        dpi,
        zoom,
        yaw_deg,
        deg_per_count: dpc,
        counts360,
        in360,
        cm360,
        edpi,
    })
}
