//! # input_cal
//!
//! Raw mouse accumulation, hardware DPI/CPI deviation calibration and the universal
//! sensitivity / FOV / ADS engine for Open Tactical Lab. Zero engine dependencies: everything in
//! this crate is pure Rust and runs headless.
//!
//! | Module | Responsibility |
//! | --- | --- |
//! | [`raw_input`] | Polling-rate-independent raw mouse accumulator (1000–8000 Hz, µs timestamps) |
//! | [`dpi`] | 3-pass ruler calibrator: median + IQR outlier rejection, drift gate, compensation |
//! | [`games`] | `content/games.toml` database loader |
//! | [`sensitivity`] | cm/360 · in/360 · eDPI · counts/360 and cross-game conversion |
//! | [`fov`] | HFOV ↔ VFOV and aspect/stretch modes |
//! | [`ads`] | Monitor-distance matching (0 / 56.25 / 75 / 100 %) and 360° matching |
//! | [`export`] | copy-paste config / console template expansion |

pub mod ads;
pub mod dpi;
pub mod error;
pub mod export;
pub mod fov;
pub mod games;
pub mod raw_input;
pub mod sensitivity;

pub use ads::{ads_absolute_sensitivity, ads_multiplier, ads_multiplier_percent, AimMode};
pub use dpi::{
    calibrate, DpiReport, DpiWizard, DpiWizardState, PassOutcome, PassSample, DRIFT_RETRY_THRESHOLD_PCT,
    MIN_PASSES,
};
pub use error::InputCalError;
pub use export::{render_template, ExportValues};
pub use fov::{effective_hfov, hfov_from_vfov, horizontal_stretch, vfov_from_hfov, AspectMode};
pub use games::{ExportSpec, Game, GameDb, Scope};
pub use raw_input::{RawDelta, RawInputAccumulator};
pub use sensitivity::{
    cm_per_360, convert_sensitivity, counts_per_360, deg_per_count, edpi, in_per_360, profile,
    sens_for_cm360, SensProfile, CM_PER_INCH,
};

/// High-level convenience wrapper around the sensitivity database, used by the Godot bridge.
#[derive(Debug, Clone)]
pub struct Calibrator {
    db: GameDb,
    /// User override for the `custom` game's m_yaw (also used as its sensitivity).
    custom_m_yaw: f64,
    /// Latest completed DPI report, if any.
    last_dpi: Option<DpiReport>,
}

impl Calibrator {
    /// Build a calibrator over a loaded database.
    pub fn new(db: GameDb) -> Self {
        let custom_m_yaw = db.game("custom").map(|g| g.yaw_deg).unwrap_or(0.022);
        Self { db, custom_m_yaw, last_dpi: None }
    }

    /// Load `games.toml` from disk and wrap it.
    pub fn from_path(path: impl AsRef<std::path::Path>) -> Result<Self, InputCalError> {
        Ok(Self::new(GameDb::from_path(path)?))
    }

    pub fn db(&self) -> &GameDb {
        &self.db
    }

    /// Override the `custom` game's m_yaw (clamped to 0.001..=0.5).
    pub fn set_custom_m_yaw(&mut self, m_yaw: f64) -> Result<(), InputCalError> {
        if !(m_yaw.is_finite() && (0.001..=0.5).contains(&m_yaw)) {
            return Err(InputCalError::Invalid("m_yaw must be between 0.001 and 0.5".into()));
        }
        self.custom_m_yaw = m_yaw;
        if let Some(g) = self.db.games.iter_mut().find(|g| g.id == "custom") {
            g.yaw_deg = m_yaw;
        }
        Ok(())
    }

    /// Resolve a game with user overrides applied (cloned, cheap).
    pub fn game(&self, id: &str) -> Result<Game, InputCalError> {
        let mut g = self.db.game(id)?.clone();
        if g.uses_custom_m_yaw {
            g.yaw_deg = self.custom_m_yaw;
        }
        Ok(g)
    }

    /// Convert a hipfire sensitivity between two games.
    pub fn convert_sens(&self, from: &str, sens: f64, to: &str) -> Result<f64, InputCalError> {
        let (a, b) = (self.game(from)?, self.game(to)?);
        if !(sens.is_finite() && sens > 0.0) {
            return Err(InputCalError::Invalid("sensitivity must be > 0".into()));
        }
        Ok(convert_sensitivity(
            (a.yaw_deg, a.sens_unit == "m_yaw"),
            sens,
            (b.yaw_deg, b.sens_unit == "m_yaw"),
        ))
    }

    /// Full profile for a game / sens / DPI / scope zoom.
    pub fn profile(&self, id: &str, sens: f64, dpi: f64, zoom: f64) -> Result<SensProfile, InputCalError> {
        let g = self.game(id)?;
        profile(g.yaw_deg, g.sens_unit == "m_yaw", sens, dpi, zoom)
    }

    /// Game sensitivity for a target hipfire cm/360.
    pub fn sens_for_cm360(&self, id: &str, cm360: f64, dpi: f64) -> Result<f64, InputCalError> {
        let g = self.game(id)?;
        Ok(sens_for_cm360(g.yaw_deg, cm360, dpi, g.sens_unit == "m_yaw"))
    }

    /// ADS multiplier for a scope in the given game (360° matching when `mdm_percent >= 359.5`).
    pub fn ads_multiplier(&self, id: &str, zoom: f64, mdm_percent: f64, hip_hfov_override: Option<f64>) -> Result<f64, InputCalError> {
        let g = self.game(id)?;
        let hip = hip_hfov_override.unwrap_or(g.hip_hfov_deg);
        Ok(ads_multiplier_percent(hip, zoom, mdm_percent))
    }

    /// 1-click copy-paste export text plus the values that produced it.
    pub fn export_config(
        &self,
        id: &str,
        sens: f64,
        dpi: f64,
        zoom: f64,
        mdm_percent: f64,
        hip_hfov_override: Option<f64>,
    ) -> Result<(String, ExportValues), InputCalError> {
        let g = self.game(id)?;
        if !(sens.is_finite() && sens > 0.0) {
            return Err(InputCalError::Invalid("sensitivity must be > 0".into()));
        }
        let hip = hip_hfov_override.unwrap_or(g.hip_hfov_deg);
        let ads = ads_multiplier_percent(hip, zoom, mdm_percent);
        let values = ExportValues { sens, ads_mult: ads, dpi, yaw: g.yaw_deg, fov: hip };
        Ok((render_template(&g.export.template, &values), values))
    }

    /// Store the latest completed DPI report.
    pub fn set_last_dpi(&mut self, report: Option<DpiReport>) {
        self.last_dpi = report;
    }

    pub fn last_dpi(&self) -> Option<&DpiReport> {
        self.last_dpi.as_ref()
    }

    /// DPI a game should use for cm/360 math after calibration: the measured DPI
    /// (`nominal / compensation_multiplier`). Without a calibration it is the nominal DPI.
    pub fn effective_dpi(&self, nominal_dpi: f64) -> f64 {
        match &self.last_dpi {
            Some(r) if r.compensation_multiplier > 0.0 => nominal_dpi / r.compensation_multiplier,
            _ => nominal_dpi,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    /// Locate `content/games.toml` relative to this crate, whether run from the workspace root or
    /// from `crates/input_cal`.
    pub(crate) fn games_path() -> PathBuf {
        let here = PathBuf::from(env!("CARGO_MANIFEST_DIR"));
        let candidate = here.join("../../content/games.toml");
        candidate.canonicalize().unwrap_or(candidate)
    }

    fn cal() -> Calibrator {
        Calibrator::from_path(games_path()).unwrap()
    }

    #[test]
    fn database_loads_and_covers_required_games() {
        let db = GameDb::from_path(games_path()).unwrap();
        for id in [
            "valorant", "cs2", "fortnite", "fortnite_legacy", "apex_legends", "overwatch2",
            "r6_siege", "cod_warzone", "marvel_rivals", "the_finals", "tarkov", "pubg",
            "halo_infinite", "custom",
        ] {
            assert!(db.game(id).is_ok(), "missing game {id}");
        }
        assert!(db.games.len() >= 13);
        for g in &db.games {
            assert!(
                ["confirmed", "community", "approximate"].contains(&g.yaw_confidence.as_str()),
                "{}: bad confidence {}",
                g.id,
                g.yaw_confidence
            );
            assert!(!g.source_note.trim().is_empty(), "{}: empty source_note", g.id);
        }
    }

    #[test]
    fn unknown_game_is_an_error() {
        assert!(matches!(cal().game("nope"), Err(InputCalError::UnknownGame(_))));
    }

    #[test]
    fn round_trip_cm360_for_every_game_to_sub_milli() {
        let c = cal();
        for g in &c.db().games {
            for dpi in [400.0_f64, 800.0, 1600.0, 3200.0] {
                for sens in [g.sens_min * 2.0, (g.sens_min + g.sens_max) * 0.25, g.sens_max * 0.5] {
                    let p = c.profile(&g.id, sens, dpi, 1.0).unwrap();
                    let back = c.sens_for_cm360(&g.id, p.cm360, dpi).unwrap();
                    let rel = (back - sens).abs() / sens;
                    assert!(rel < 1e-9, "{}: sens {sens} -> {} -> {back} (rel {rel})", g.id, p.cm360);
                }
            }
        }
    }

    #[test]
    fn cross_game_conversion_round_trips_below_0_001() {
        let c = cal();
        for a in &c.db().games {
            for b in &c.db().games {
                if a.sens_unit == "m_yaw" || b.sens_unit == "m_yaw" {
                    continue;
                }
                for sens in [0.3_f64, 1.0, 4.0, 9.5] {
                    let to_b = c.convert_sens(&a.id, sens, &b.id).unwrap();
                    let back = c.convert_sens(&b.id, to_b, &a.id).unwrap();
                    let rel = (back - sens).abs() / sens;
                    assert!(rel < 0.001, "{} -> {}: {sens} vs {back}", a.id, b.id);
                    // Physical invariance: same cm/360 at the same DPI in both games.
                    let pa = c.profile(&a.id, sens, 800.0, 1.0).unwrap();
                    let pb = c.profile(&b.id, to_b, 800.0, 1.0).unwrap();
                    assert!((pa.cm360 - pb.cm360).abs() / pa.cm360 < 1e-9, "{} vs {}: {} vs {}", a.id, b.id, pa.cm360, pb.cm360);
                }
            }
        }
    }

    #[test]
    fn known_reference_values() {
        let c = cal();
        // Valorant 0.35 @ 800 DPI ≈ 46.653 cm/360, eDPI 280.
        // 360 / (0.35 × 0.07) = 14693.88 counts; / 800 × 2.54 = 46.653 cm.
        let v = c.profile("valorant", 0.35, 800.0, 1.0).unwrap();
        assert!((v.cm360 - 46.653_1).abs() < 1e-3, "{}", v.cm360);
        assert!((v.edpi - 280.0).abs() < 1e-9);
        assert!((v.deg_per_count - 0.0245).abs() < 1e-12);
        // CS2 1.0 @ 800 DPI ≈ 51.95 cm/360.
        let cs = c.profile("cs2", 1.0, 800.0, 1.0).unwrap();
        assert!((cs.cm360 - 51.954_5).abs() < 1e-3, "{}", cs.cm360);
        // CS2 2.0 ↔ Valorant 0.62857 (yaw ratio 0.022 / 0.07).
        let val = c.convert_sens("cs2", 2.0, "valorant").unwrap();
        assert!((val - 2.0 * 0.022 / 0.07).abs() < 1e-12, "{val}");
        // Overwatch 2 sens 5 @ 800 DPI ≈ 34.635 cm/360.
        let ow = c.profile("overwatch2", 5.0, 800.0, 1.0).unwrap();
        assert!((ow.cm360 - 34.636).abs() < 0.01, "{}", ow.cm360);
        // Fortnite percent and legacy rows describe the same physical sensitivity.
        let pct = c.profile("fortnite", 8.5, 800.0, 1.0).unwrap();
        let legacy = c.profile("fortnite_legacy", 0.085, 800.0, 1.0).unwrap();
        assert!((pct.cm360 - legacy.cm360).abs() < 1e-9, "{} vs {}", pct.cm360, legacy.cm360);
        // And Fortnite 8.5% ≈ CS2 2.1466.
        let cs_eq = c.convert_sens("fortnite", 8.5, "cs2").unwrap();
        assert!((cs_eq - 8.5 * 0.005555 / 0.022).abs() < 1e-12, "{cs_eq}");
    }

    #[test]
    fn custom_m_yaw_behaves_like_source_engine() {
        let mut c = cal();
        // The custom game's sensitivity IS its m_yaw (degrees per count): converting CS2 2.0
        // (0.022 × 2 = 0.044 deg/count) yields the m_yaw value 0.044 directly.
        assert!((c.convert_sens("cs2", 2.0, "custom").unwrap() - 0.044).abs() < 1e-12);
        // Default m_yaw 0.022 is 1:1 with CS2.
        let p = c.profile("custom", 0.022, 800.0, 1.0).unwrap();
        let cs = c.profile("cs2", 1.0, 800.0, 1.0).unwrap();
        assert!((p.cm360 - cs.cm360).abs() < 1e-9, "{} vs {}", p.cm360, cs.cm360);
        // After overriding m_yaw the converted value remains the raw deg/count (0.044) …
        c.set_custom_m_yaw(0.044).unwrap();
        assert!((c.convert_sens("cs2", 2.0, "custom").unwrap() - 0.044).abs() < 1e-12);
        // … and entering that m_yaw as sensitivity reproduces CS2 2.0 exactly.
        let p2 = c.profile("custom", 0.044, 800.0, 1.0).unwrap();
        let cs2 = c.profile("cs2", 2.0, 800.0, 1.0).unwrap();
        assert!((p2.cm360 - cs2.cm360).abs() < 1e-9, "{} vs {}", p2.cm360, cs2.cm360);
        assert!(c.set_custom_m_yaw(5.0).is_err());
        c.set_custom_m_yaw(0.022).unwrap();
    }

    #[test]
    fn scoped_profile_and_export() {
        let c = cal();
        let hip = c.profile("cs2", 2.0, 800.0, 1.0).unwrap();
        let scoped = c.profile("cs2", 2.0, 800.0, 2.0).unwrap();
        // Scoped at 0% MDM the deg/count is divided by the zoom, so counts/360 (and cm/360)
        // double: the same mouse travel turns half as far on screen.
        assert!((scoped.cm360 - hip.cm360 * 2.0).abs() < 1e-9, "{} vs {}", scoped.cm360, hip.cm360);
        assert!((scoped.deg_per_count - hip.deg_per_count / 2.0).abs() < 1e-12);
        let (text, vals) = c.export_config("cs2", 2.0, 800.0, 2.0, 56.25, None).unwrap();
        assert!(text.starts_with(r#"sensitivity "2"; zoom_sensitivity_ratio_mouse ""#), "{text}");
        assert!(vals.ads_mult > 0.5 && vals.ads_mult < 1.0, "{}", vals.ads_mult);
        let (text360, vals360) = c.export_config("cs2", 2.0, 800.0, 2.0, 360.0, None).unwrap();
        assert!((vals360.ads_mult - 1.0).abs() < 1e-12);
        assert!(text360.contains(r#"zoom_sensitivity_ratio_mouse "1""#), "{text360}");
    }

    #[test]
    fn effective_dpi_applies_calibration_compensation() {
        let mut c = cal();
        assert_eq!(c.effective_dpi(800.0), 800.0);
        let cpc = 800.0 / CM_PER_INCH * 1.05;
        let rep = calibrate(
            800.0,
            &[
                PassSample { distance_cm: 10.0, counts: cpc * 10.0, lateral_drift_cm: 0.1 },
                PassSample { distance_cm: 20.0, counts: cpc * 20.0, lateral_drift_cm: 0.1 },
                PassSample { distance_cm: 30.0, counts: cpc * 30.0, lateral_drift_cm: 0.1 },
            ],
        )
        .unwrap();
        c.set_last_dpi(Some(rep));
        // True sensor DPI is 840; feeding it into cm/360 math gives physically correct distances.
        assert!((c.effective_dpi(800.0) - 840.0).abs() < 1e-6);
        // compensation_multiplier = nominal / measured = 800 / 840 ≈ 0.95238.
        let comp = c.last_dpi().unwrap().compensation_multiplier;
        assert!((comp - 800.0 / 840.0).abs() < 1e-9, "{comp}");
        let p_nominal = c.profile("cs2", 2.0, 800.0, 1.0).unwrap();
        // (a) Keeping the nominal DPI and multiplying the in-game sensitivity by
        //     measured / nominal (= 1 / comp = 1.05) gives the same cm/360 as using the true
        //     (measured) DPI with an uncompensated sensitivity. The mouse is 5 % faster than
        //     configured, so it needs 5 % more in-game sensitivity to match real hand travel.
        let p_comp = c.profile("cs2", 2.0 * (840.0 / 800.0), 800.0, 1.0).unwrap();
        assert!((2.0 / comp - 2.0 * 840.0 / 800.0).abs() < 1e-12);
        let p_measured = c.profile("cs2", 2.0, c.effective_dpi(800.0), 1.0).unwrap();
        assert!((p_comp.cm360 - p_measured.cm360).abs() < 1e-9, "{} vs {}", p_comp.cm360, p_measured.cm360);
        // (b) Using the measured DPI WITHOUT compensating scales cm/360 by exactly
        //     nominal / measured = comp (0.95238): the raw nominal-DPI reading overstates
        //     real mouse travel by 5 %.
        assert!((p_measured.cm360 / p_nominal.cm360 - comp).abs() < 1e-9, "{} vs {}", p_measured.cm360, p_nominal.cm360);
        assert!((p_nominal.cm360 / p_measured.cm360 - 840.0 / 800.0).abs() < 1e-9);
    }
}
