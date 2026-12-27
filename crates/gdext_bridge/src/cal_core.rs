//! Engine-free core behind `InputCalNode`.
//!
//! Wraps [`input_cal::Calibrator`], the guided [`DpiWizard`] and the [`RawInputAccumulator`] and
//! renders the JSON payloads pinned in `docs/bridge_layout.md`. Every method is total: invalid
//! input yields `"{}"`, `0.0`, `false` or a state object carrying an `error`-style message, never
//! a panic, so a mistake in GDScript can not take the engine down.

use std::path::Path;

use input_cal::{
    ads_multiplier_percent, hfov_from_vfov, vfov_from_hfov, Calibrator, DpiWizard, DpiWizardState, Game, RawInputAccumulator,
};
use serde_json::{json, Value};

/// Default nominal DPI used by [`CalCore::effective_dpi`] before any wizard run.
pub const DEFAULT_NOMINAL_DPI: f64 = 800.0;
/// Capacity of the raw accumulator (samples buffered between two drains).
pub const RAW_MAX_PENDING: u32 = 65_536;

/// State of `InputCalNode` without any Godot types.
pub struct CalCore {
    cal: Calibrator,
    wizard: DpiWizard,
    raw: RawInputAccumulator,
    last_nominal_dpi: f64,
}

impl CalCore {
    /// Wrap a loaded [`Calibrator`].
    pub fn new(cal: Calibrator) -> Self {
        Self {
            cal,
            wizard: DpiWizard::new(),
            raw: RawInputAccumulator::new(RAW_MAX_PENDING),
            last_nominal_dpi: DEFAULT_NOMINAL_DPI,
        }
    }

    /// Load `games.toml` from disk.
    pub fn from_games_path(path: impl AsRef<Path>) -> Result<Self, String> {
        Calibrator::from_path(path).map(Self::new).map_err(|e| e.to_string())
    }

    /// The wrapped calibrator.
    pub fn calibrator(&self) -> &Calibrator {
        &self.cal
    }

    /// Number of games in the database.
    pub fn game_count(&self) -> usize {
        self.cal.db().games.len()
    }

    // ------------------------------------------------------------------ games / conversion

    /// `list_games()` JSON: `{schema_version, games:[{…, scopes:[…]}]}` with user overrides
    /// (custom `m_yaw`) applied.
    pub fn list_games_json(&self) -> String {
        let games: Vec<Value> = self
            .cal
            .db()
            .games
            .iter()
            .map(|g| match self.cal.game(&g.id) {
                Ok(resolved) => game_json(&resolved),
                Err(_) => game_json(g),
            })
            .collect();
        json!({
            "schema_version": self.cal.db().schema_version,
            "games": games,
        })
        .to_string()
    }

    /// `get_game(game_id)` JSON: one game object, `"{}"` for an unknown id.
    pub fn get_game_json(&self, game_id: &str) -> String {
        match self.cal.game(game_id) {
            Ok(g) => game_json(&g).to_string(),
            Err(_) => "{}".to_string(),
        }
    }

    /// `convert_sens(game_from, sens_from, game_to)` — hipfire sensitivity in the target game
    /// (raw `m_yaw` value for `m_yaw` targets). `0.0` on error.
    pub fn convert_sens(&self, from: &str, sens: f64, to: &str) -> f64 {
        finite_or_zero(self.cal.convert_sens(from, sens, to).unwrap_or(0.0))
    }

    /// `to_cm360(game_id, sens, dpi, zoom)` JSON (`"{}"` on error). `zoom` is a FOV divisor
    /// (`1.0` = hipfire).
    pub fn to_cm360_json(&self, game_id: &str, sens: f64, dpi: f64, zoom: f64) -> String {
        let Ok(p) = self.cal.profile(game_id, sens, dpi, zoom) else {
            return "{}".to_string();
        };
        json!({
            "game_id": game_id,
            "sens": p.sens,
            "dpi": p.dpi,
            "zoom": p.zoom,
            "yaw_deg": p.yaw_deg,
            "deg_per_count": p.deg_per_count,
            "cm360": p.cm360,
            "in360": p.in360,
            "edpi": p.edpi,
            "counts360": p.counts360,
        })
        .to_string()
    }

    /// `from_cm360(game_id, cm360, dpi)` — hipfire sensitivity for a target cm/360. `0.0` on
    /// error.
    pub fn from_cm360(&self, game_id: &str, cm360: f64, dpi: f64) -> f64 {
        finite_or_zero(self.cal.sens_for_cm360(game_id, cm360, dpi).unwrap_or(0.0))
    }

    /// `ads_multiplier(hip_hfov_deg, zoom, mdm_percent)` — ADS multiplier relative to hipfire
    /// (`1.0` for 360° matching, `1 / zoom` at MDM 0 %). `0.0` on error.
    pub fn ads_multiplier(&self, hip_hfov_deg: f64, zoom: f64, mdm_percent: f64) -> f64 {
        if !(hip_hfov_deg.is_finite() && zoom.is_finite() && mdm_percent.is_finite() && hip_hfov_deg > 1.0 && hip_hfov_deg < 179.0 && zoom > 0.0) {
            return 0.0;
        }
        finite_or_zero(ads_multiplier_percent(hip_hfov_deg, zoom, mdm_percent))
    }

    /// `fov_vfov(hfov_deg, aspect_w, aspect_h)` — vertical FOV for a horizontal FOV. `0.0` on
    /// error.
    pub fn fov_vfov(&self, hfov_deg: f64, aspect_w: f64, aspect_h: f64) -> f64 {
        finite_or_zero(vfov_from_hfov(hfov_deg, aspect_w, aspect_h))
    }

    /// `fov_hfov(vfov_deg, aspect_w, aspect_h)` — horizontal FOV for a vertical FOV. `0.0` on
    /// error.
    pub fn fov_hfov(&self, vfov_deg: f64, aspect_w: f64, aspect_h: f64) -> f64 {
        finite_or_zero(hfov_from_vfov(vfov_deg, aspect_w, aspect_h))
    }

    /// `export_config(game_id, sens, dpi, zoom, mdm_percent, hip_hfov_deg)` JSON
    /// `{game_id,label,template,text,sens,ads_multiplier,dpi,yaw_deg}`. A non-positive or
    /// non-finite `hip_hfov_deg` means "use the game's own hipfire FOV". `"{}"` on error.
    pub fn export_config_json(&self, game_id: &str, sens: f64, dpi: f64, zoom: f64, mdm_percent: f64, hip_hfov_deg: f64) -> String {
        let Ok(g) = self.cal.game(game_id) else {
            return "{}".to_string();
        };
        if !(sens.is_finite() && sens > 0.0 && dpi.is_finite() && dpi > 0.0 && zoom.is_finite() && zoom > 0.0 && mdm_percent.is_finite()) {
            return "{}".to_string();
        }
        let hip_override = if hip_hfov_deg.is_finite() && hip_hfov_deg > 0.0 { Some(hip_hfov_deg) } else { None };
        let Ok((text, values)) = self.cal.export_config(game_id, sens, dpi, zoom, mdm_percent, hip_override) else {
            return "{}".to_string();
        };
        if !(values.ads_mult.is_finite() && values.ads_mult > 0.0) || !values.fov.is_finite() {
            return "{}".to_string();
        }
        json!({
            "game_id": game_id,
            "label": g.export.label,
            "template": g.export.template,
            "text": text,
            "sens": values.sens,
            "ads_multiplier": values.ads_mult,
            "dpi": values.dpi,
            "yaw_deg": values.yaw,
        })
        .to_string()
    }

    /// `set_custom_m_yaw(m_yaw)` — override the `custom` game's yaw (0.001..=0.5). Invalid values
    /// leave the previous yaw untouched.
    pub fn set_custom_m_yaw(&mut self, m_yaw: f64) -> Result<(), String> {
        self.cal.set_custom_m_yaw(m_yaw).map_err(|e| e.to_string())
    }

    // ------------------------------------------------------------------ DPI wizard

    /// `get_effective_dpi()` — DPI to use for cm/360 math: the measured DPI of the last completed
    /// calibration (`nominal / compensation_multiplier`), or the last nominal DPI when there is
    /// none.
    pub fn effective_dpi(&self) -> f64 {
        zero_if_nan(self.cal.effective_dpi(self.last_nominal_dpi))
    }

    /// The nominal DPI most recently started with the wizard.
    pub fn last_nominal_dpi(&self) -> f64 {
        self.last_nominal_dpi
    }

    /// Begin a guided run. On error an idle state object carrying the error message is returned
    /// and any state from an earlier run is left alone.
    pub fn dpi_start(&mut self, nominal_dpi: f64, pass_distances_cm: &[f32]) -> String {
        let distances: Vec<f64> = pass_distances_cm.iter().map(|d| *d as f64).collect();
        match self.wizard.start(nominal_dpi, &distances) {
            Ok(state) => {
                self.last_nominal_dpi = nominal_dpi;
                dpi_state_json(&state)
            }
            Err(e) => error_state_json(&self.wizard.state(), &e.to_string()),
        }
    }

    /// Submit the counts of the pass in progress. Forward travel is `counts_x` (sign ignored);
    /// when `counts_x` is zero the vertical axis `counts_y` is used instead. On the final pass the
    /// completed report is applied to the calibrator and becomes the effective DPI.
    pub fn dpi_submit_pass(&mut self, counts_x: f64, counts_y: f64, lateral_drift_cm: f64) -> String {
        let counts = if counts_x.is_finite() && counts_x != 0.0 {
            counts_x.abs()
        } else if counts_y.is_finite() {
            counts_y.abs()
        } else {
            0.0
        };
        match self.wizard.submit_pass(counts, lateral_drift_cm) {
            Ok(state) => {
                if state.done {
                    self.cal.set_last_dpi(state.report.clone());
                }
                dpi_state_json(&state)
            }
            Err(e) => {
                // The wizard state is unchanged on error; report it with the error message.
                let mut state = self.wizard.state();
                state.message = e.to_string();
                dpi_state_json(&state)
            }
        }
    }

    /// Abort the run and clear the applied calibration.
    pub fn dpi_cancel(&mut self) {
        self.wizard.cancel();
        self.cal.set_last_dpi(None);
    }

    /// Current wizard state as JSON (`dpi_state`).
    pub fn dpi_state_json(&self) -> String {
        dpi_state_json(&self.wizard.state())
    }

    // ------------------------------------------------------------------ raw accumulator

    /// Feed one raw mouse sample (counts, µs timestamp). Returns `false` when the sample was
    /// rejected (non-finite delta, timestamp going backwards, or buffer full).
    pub fn raw_push(&mut self, dx: f64, dy: f64, timestamp_us: i64) -> bool {
        if !dx.is_finite() || !dy.is_finite() {
            return false;
        }
        let ts = u64::try_from(timestamp_us).unwrap_or(0);
        self.raw.push(dx, dy, ts)
    }

    /// Drain `[dx, dy, samples, sample_span_us, hz_estimate]`.
    pub fn raw_drain(&mut self, now_us: i64) -> [f32; 5] {
        let ts = u64::try_from(now_us).unwrap_or(0);
        let d = self.raw.drain(ts);
        [
            d.dx as f32,
            d.dy as f32,
            d.samples as f32,
            d.sample_span_us as f32,
            zero_if_nan(d.hz_estimate) as f32,
        ]
    }

    /// Discard buffered samples and timing history.
    pub fn raw_reset(&mut self) {
        self.raw.reset();
    }

    /// Number of buffered raw samples.
    pub fn raw_pending(&self) -> u32 {
        self.raw.pending_samples()
    }
}

/// One game object as consumed by `calibrator_view.gd`.
fn game_json(g: &Game) -> Value {
    let scopes: Vec<Value> = g
        .scopes
        .iter()
        .map(|s| json!({ "id": s.id, "label": s.label, "zoom": s.zoom }))
        .collect();
    json!({
        "id": g.id,
        "name": g.name,
        "family": g.family,
        "yaw_deg": g.yaw_deg,
        "sens_unit": g.sens_unit,
        "sens_min": g.sens_min,
        "sens_max": g.sens_max,
        "yaw_confidence": g.yaw_confidence,
        "source_note": g.source_note,
        "hip_hfov_deg": g.hip_hfov_deg,
        "export_label": g.export.label,
        "export_template": g.export.template,
        "uses_custom_m_yaw": g.uses_custom_m_yaw,
        "scopes": scopes,
    })
}

/// `dpi_state()` shape pinned in `docs/bridge_layout.md`.
fn dpi_state_json(state: &DpiWizardState) -> String {
    let (measured, deviation, comp, used, rejected, median_drift, needs_retry) = match &state.report {
        Some(r) => (r.measured_dpi, r.deviation_pct, r.compensation_multiplier, r.used_passes, r.rejected_passes, r.median_drift_pct, r.needs_retry),
        None => (0.0, 0.0, 1.0, 0, 0, 0.0, false),
    };
    json!({
        "active": state.active,
        "done": state.done,
        "nominal_dpi": state.nominal_dpi,
        "pass_index": state.pass_index,
        "total_passes": state.total_passes,
        "distance_cm": state.distance_cm,
        "measured_dpi": measured,
        "deviation_pct": deviation,
        "compensation_multiplier": comp,
        "used_passes": used,
        "rejected_passes": rejected,
        "median_drift_pct": median_drift,
        "needs_retry": needs_retry,
        "message": state.message,
    })
    .to_string()
}

/// Idle-shaped state carrying an error message (used when `dpi_start` fails).
fn error_state_json(base: &DpiWizardState, message: &str) -> String {
    json!({
        "active": false,
        "done": false,
        "nominal_dpi": base.nominal_dpi,
        "pass_index": 0,
        "total_passes": base.total_passes,
        "distance_cm": 0.0,
        "measured_dpi": 0.0,
        "deviation_pct": 0.0,
        "compensation_multiplier": 1.0,
        "used_passes": 0,
        "rejected_passes": 0,
        "median_drift_pct": 0.0,
        "needs_retry": false,
        "message": message,
    })
    .to_string()
}

fn zero_if_nan(v: f64) -> f64 {
    if v.is_finite() { v } else { 0.0 }
}

fn finite_or_zero(v: f64) -> f64 {
    if v.is_finite() && v > 0.0 { v } else { 0.0 }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    fn games_path() -> PathBuf {
        PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../content/games.toml")
    }

    fn core() -> CalCore {
        CalCore::from_games_path(games_path()).expect("games.toml loads")
    }

    fn cm_to_counts(dpi: f64, distance_cm: f64) -> f64 {
        distance_cm / 2.54 * dpi
    }

    #[test]
    fn list_games_json_matches_layout() {
        let c = core();
        let v: Value = serde_json::from_str(&c.list_games_json()).unwrap();
        assert_eq!(v["schema_version"], 1);
        let games = v["games"].as_array().unwrap();
        assert_eq!(games.len(), c.game_count());
        assert!(games.len() >= 13, "brief requires 13+ games, got {}", games.len());
        for g in games {
            for key in [
                "id", "name", "family", "yaw_deg", "sens_unit", "sens_min", "sens_max", "yaw_confidence", "source_note",
                "hip_hfov_deg", "export_label", "export_template", "uses_custom_m_yaw", "scopes",
            ] {
                assert!(g.get(key).is_some(), "game missing `{key}`: {g}");
            }
            let scopes = g["scopes"].as_array().unwrap();
            assert!(!scopes.is_empty(), "{} has no scopes", g["id"]);
            assert_eq!(scopes[0]["id"], "hip");
            assert_eq!(scopes[0]["zoom"], 1.0);
            for s in scopes {
                assert!(s.get("id").is_some() && s.get("label").is_some() && s.get("zoom").is_some());
            }
            assert!(g["export_label"].as_str().unwrap().len() > 0);
            assert!(g["export_template"].as_str().unwrap().contains('{'));
        }
        let ids: Vec<&str> = games.iter().map(|g| g["id"].as_str().unwrap()).collect();
        for required in ["valorant", "cs2", "fortnite", "custom"] {
            assert!(ids.contains(&required), "missing game `{required}` in {ids:?}");
        }
        let fortnite: Vec<&Value> = games.iter().filter(|g| g["id"].as_str().unwrap().starts_with("fortnite")).collect();
        assert!(fortnite.len() >= 2, "Fortnite legacy + percent entries expected: {ids:?}");

        // get_game returns the same object; unknown ids are `{}`.
        let one: Value = serde_json::from_str(&c.get_game_json("valorant")).unwrap();
        assert_eq!(one["id"], "valorant");
        assert_eq!(c.get_game_json("nope"), "{}");
    }

    #[test]
    fn cm360_conversion_and_round_trip() {
        let c = core();
        // VALORANT 0.35 @ 800 DPI: 0.07 * 0.35 = 0.0245 deg/count → 360 / 0.0245 / 800 * 2.54.
        let v: Value = serde_json::from_str(&c.to_cm360_json("valorant", 0.35, 800.0, 1.0)).unwrap();
        for key in ["game_id", "sens", "dpi", "zoom", "yaw_deg", "deg_per_count", "cm360", "in360", "edpi", "counts360"] {
            assert!(v.get(key).is_some(), "to_cm360 missing `{key}`");
        }
        assert_eq!(v["game_id"], "valorant");
        assert_eq!(v["yaw_deg"], 0.07);
        assert!((v["deg_per_count"].as_f64().unwrap() - 0.0245).abs() < 1e-12);
        assert!((v["cm360"].as_f64().unwrap() - 46.6531).abs() < 0.01, "cm360 {}", v["cm360"]);
        assert!((v["in360"].as_f64().unwrap() - 18.3673).abs() < 0.01);
        assert!((v["edpi"].as_f64().unwrap() - 280.0).abs() < 1e-9);
        assert!((v["counts360"].as_f64().unwrap() - 14693.8776).abs() < 0.05);

        // Scoped profile divides deg/count by zoom.
        let z: Value = serde_json::from_str(&c.to_cm360_json("valorant", 0.35, 800.0, 2.5)).unwrap();
        assert!((z["deg_per_count"].as_f64().unwrap() - 0.0245 / 2.5).abs() < 1e-12);
        assert!((z["cm360"].as_f64().unwrap() - 46.6531 * 2.5).abs() < 0.02);

        // from_cm360 is the inverse of to_cm360.
        let sens = c.from_cm360("valorant", v["cm360"].as_f64().unwrap(), 800.0);
        assert!((sens - 0.35).abs() < 1e-9, "round trip {sens}");

        // convert_sens: VALORANT 0.35 → CS2 (0.022 yaw): 0.0245 / 0.022.
        let to_cs2 = c.convert_sens("valorant", 0.35, "cs2");
        assert!((to_cs2 - 0.0245 / 0.022).abs() < 1e-9, "cs2 sens {to_cs2}");
        let back = c.convert_sens("cs2", to_cs2, "valorant");
        assert!((back - 0.35).abs() < 1e-9);
        assert_eq!(c.convert_sens("valorant", 0.0, "cs2"), 0.0, "sens 0 is invalid → 0.0");
        assert_eq!(c.convert_sens("valorant", 0.35, "nope"), 0.0);
        assert_eq!(c.convert_sens("nope", 0.35, "cs2"), 0.0);
        assert_eq!(c.convert_sens("valorant", f64::NAN, "cs2"), 0.0);

        // Errors yield `{}` and never NaN.
        assert_eq!(c.to_cm360_json("nope", 0.35, 800.0, 1.0), "{}");
        assert_eq!(c.to_cm360_json("valorant", -1.0, 800.0, 1.0), "{}");
        assert_eq!(c.to_cm360_json("valorant", 0.35, 0.0, 1.0), "{}");
        assert_eq!(c.to_cm360_json("valorant", 0.35, 800.0, 0.0), "{}");
        assert_eq!(c.from_cm360("nope", 46.0, 800.0), 0.0);
        assert_eq!(c.from_cm360("valorant", -5.0, 800.0), 0.0);
        assert_eq!(c.from_cm360("valorant", 46.0, 0.0), 0.0);
    }

    #[test]
    fn custom_m_yaw_override_is_applied_everywhere() {
        let mut c = core();
        let before: Value = serde_json::from_str(&c.list_games_json()).unwrap();
        let default_yaw = before["games"].as_array().unwrap().iter().find(|g| g["id"] == "custom").unwrap()["yaw_deg"]
            .as_f64()
            .unwrap();
        assert!(c.set_custom_m_yaw(0.03).is_ok());
        let after: Value = serde_json::from_str(&c.list_games_json()).unwrap();
        let yaw = after["games"].as_array().unwrap().iter().find(|g| g["id"] == "custom").unwrap()["yaw_deg"]
            .as_f64()
            .unwrap();
        assert_eq!(yaw, 0.03);
        assert_ne!(yaw, default_yaw);
        let got: Value = serde_json::from_str(&c.get_game_json("custom")).unwrap();
        assert_eq!(got["yaw_deg"], 0.03);

        // custom has sens_unit m_yaw → its sens IS deg/count: 0.03 → CS2 = 0.03 / 0.022.
        let cs2 = c.convert_sens("custom", 0.03, "cs2");
        assert!((cs2 - 0.03 / 0.022).abs() < 1e-12, "custom → cs2 {cs2}");
        let prof: Value = serde_json::from_str(&c.to_cm360_json("custom", 0.03, 800.0, 1.0)).unwrap();
        assert_eq!(prof["yaw_deg"], 0.03);
        assert_eq!(prof["deg_per_count"], 0.03);

        // Invalid overrides are rejected and leave the previous value in place.
        assert!(c.set_custom_m_yaw(0.0).is_err());
        assert!(c.set_custom_m_yaw(1.0).is_err());
        assert!(c.set_custom_m_yaw(f64::NAN).is_err());
        let still: Value = serde_json::from_str(&c.get_game_json("custom")).unwrap();
        assert_eq!(still["yaw_deg"], 0.03);
    }

    #[test]
    fn fov_ads_and_export_config() {
        let c = core();
        // 16:9 HFOV 103° → VFOV ≈ 70.53°.
        let v = c.fov_vfov(103.0, 16.0, 9.0);
        assert!((v - 70.5328).abs() < 0.01, "vfov {v}");
        let h = c.fov_hfov(v, 16.0, 9.0);
        assert!((h - 103.0).abs() < 1e-9, "hfov round trip {h}");
        assert_eq!(c.fov_vfov(103.0, 0.0, 9.0), 0.0);
        assert_eq!(c.fov_hfov(f64::NAN, 16.0, 9.0), 0.0);
        assert_eq!(c.fov_vfov(-10.0, 16.0, 9.0), 0.0);

        // ADS multiplier: 360° matching → 1.0; MDM 0 % → 1 / zoom; between → between.
        assert!((c.ads_multiplier(103.0, 4.0, 360.0) - 1.0).abs() < 1e-9);
        assert!((c.ads_multiplier(103.0, 4.0, 0.0) - 0.25).abs() < 1e-9);
        let m50 = c.ads_multiplier(103.0, 4.0, 56.25);
        assert!(m50 > 0.25 && m50 < 1.0, "56.25 % multiplier {m50}");
        assert!((m50 - ads_multiplier_percent(103.0, 4.0, 56.25)).abs() < 1e-12);
        assert_eq!(c.ads_multiplier(103.0, 0.0, 50.0), 0.0);
        assert_eq!(c.ads_multiplier(0.0, 4.0, 50.0), 0.0);
        assert_eq!(c.ads_multiplier(f64::NAN, 4.0, 50.0), 0.0);

        // Export for CS2: text is the rendered template, ads multiplier follows zoom + MDM.
        let ex: Value = serde_json::from_str(&c.export_config_json("cs2", 2.0, 800.0, 2.0, 0.0, 0.0)).unwrap();
        for key in ["game_id", "label", "template", "text", "sens", "ads_multiplier", "dpi", "yaw_deg"] {
            assert!(ex.get(key).is_some(), "export_config missing `{key}`");
        }
        assert_eq!(ex["game_id"], "cs2");
        assert!(!ex["label"].as_str().unwrap().is_empty());
        let text = ex["text"].as_str().unwrap();
        let template = ex["template"].as_str().unwrap();
        assert_ne!(text, template, "placeholders must be substituted");
        assert!(!text.contains('{'), "unsubstituted placeholder in `{text}`");
        assert!((ex["ads_multiplier"].as_f64().unwrap() - 0.5).abs() < 1e-9, "ads at 2x zoom, MDM 0 %: {}", ex["ads_multiplier"]);
        assert_eq!(ex["dpi"], 800.0);
        assert!((ex["yaw_deg"].as_f64().unwrap() - 0.022).abs() < 1e-12);
        assert_eq!(ex["sens"], 2.0);

        // hip_hfov override 0/negative → game default; 360° matching → 1.0; explicit override applies.
        let ex360: Value = serde_json::from_str(&c.export_config_json("cs2", 2.0, 800.0, 2.0, 360.0, -1.0)).unwrap();
        assert!((ex360["ads_multiplier"].as_f64().unwrap() - 1.0).abs() < 1e-9);
        let ex_ov: Value = serde_json::from_str(&c.export_config_json("cs2", 2.0, 800.0, 2.0, 0.0, 90.0)).unwrap();
        assert!((ex_ov["ads_multiplier"].as_f64().unwrap() - 0.5).abs() < 1e-9, "MDM 0 % is 1/zoom regardless of FOV");
        let ex_ov50: Value = serde_json::from_str(&c.export_config_json("cs2", 2.0, 800.0, 2.0, 56.25, 90.0)).unwrap();
        let def50: Value = serde_json::from_str(&c.export_config_json("cs2", 2.0, 800.0, 2.0, 56.25, 0.0)).unwrap();
        assert_ne!(ex_ov50["ads_multiplier"], def50["ads_multiplier"], "hip FOV override changes the MDM multiplier");
        assert!((ex_ov50["ads_multiplier"].as_f64().unwrap() - ads_multiplier_percent(90.0, 2.0, 56.25)).abs() < 1e-12);

        // Errors.
        assert_eq!(c.export_config_json("nope", 2.0, 800.0, 1.0, 0.0, 0.0), "{}");
        assert_eq!(c.export_config_json("cs2", 0.0, 800.0, 1.0, 0.0, 0.0), "{}");
        assert_eq!(c.export_config_json("cs2", 2.0, 800.0, 0.0, 0.0, 0.0), "{}");
    }

    fn report_of(json_text: &str) -> Value {
        serde_json::from_str(json_text).expect("state JSON parses")
    }

    #[test]
    fn dpi_idle_state_and_start_errors() {
        let mut c = core();
        let idle = report_of(&c.dpi_state_json());
        assert_eq!(idle["active"], false);
        assert_eq!(idle["done"], false);
        assert_eq!(idle["message"], "DPI calibrator idle.");
        for key in [
            "active", "done", "nominal_dpi", "pass_index", "total_passes", "distance_cm", "measured_dpi", "deviation_pct",
            "compensation_multiplier", "used_passes", "rejected_passes", "median_drift_pct", "needs_retry", "message",
        ] {
            assert!(idle.get(key).is_some(), "dpi_state missing `{key}`");
        }
        assert_eq!(idle["compensation_multiplier"], 1.0);
        assert_eq!(idle["needs_retry"], false);
        assert_eq!(c.effective_dpi(), DEFAULT_NOMINAL_DPI);

        // Bad nominal DPI / too few passes / out-of-range distances → idle state carrying the error.
        for (nominal, dist) in [(50.0, vec![10.0f32, 20.0, 30.0]), (800.0, vec![10.0, 20.0]), (800.0, vec![1.0, 20.0, 30.0]), (f64::NAN, vec![10.0, 20.0, 30.0])] {
            let s = report_of(&c.dpi_start(nominal, &dist));
            assert_eq!(s["active"], false, "start({nominal}, {dist:?}) must not activate");
            assert_eq!(s["done"], false);
            let msg = s["message"].as_str().unwrap();
            assert!(!msg.is_empty() && msg != "DPI calibrator idle.", "error message expected, got `{msg}`");
            assert_eq!(c.last_nominal_dpi(), DEFAULT_NOMINAL_DPI, "failed start must not change the nominal DPI");
        }

        // Submitting before start is an error too, and breaks nothing.
        let s = report_of(&c.dpi_submit_pass(100.0, 0.0, 0.0));
        assert_eq!(s["active"], false);
        assert!(s["message"].as_str().unwrap().to_lowercase().contains("start") || s["message"].as_str().unwrap().contains("no calibration"));
        assert_eq!(c.effective_dpi(), DEFAULT_NOMINAL_DPI);
    }

    #[test]
    fn dpi_three_pass_happy_path_applies_report() {
        let mut c = core();
        let nominal = 800.0;
        let dists = [10.0f32, 20.0, 30.0];
        let s = report_of(&c.dpi_start(nominal, &dists));
        assert_eq!(s["active"], true);
        assert_eq!(s["done"], false);
        assert_eq!(s["nominal_dpi"], 800.0);
        assert_eq!(s["pass_index"], 0);
        assert_eq!(s["total_passes"], 3);
        assert_eq!(s["distance_cm"], 10.0);
        assert_eq!(s["measured_dpi"], 0.0);
        assert_eq!(s["compensation_multiplier"], 1.0);
        assert!(!s["message"].as_str().unwrap().is_empty());
        assert_eq!(c.effective_dpi(), 800.0, "no completed report → still nominal");

        // Pass 1 (10 cm) with counts_x negative (leftward travel): sign is ignored.
        let p1 = report_of(&c.dpi_submit_pass(-cm_to_counts(nominal, 10.0), 0.0, 0.1));
        assert_eq!(p1["active"], true);
        assert_eq!(p1["done"], false);
        assert_eq!(p1["pass_index"], 1);
        assert_eq!(p1["distance_cm"], 20.0);
        assert_eq!(p1["measured_dpi"], 0.0);

        // Pass 2 (20 cm) supplied only on counts_y → vertical axis fallback.
        let p2 = report_of(&c.dpi_submit_pass(0.0, cm_to_counts(nominal, 20.0), 0.2));
        assert_eq!(p2["active"], true);
        assert_eq!(p2["done"], false);
        assert_eq!(p2["pass_index"], 2);
        assert_eq!(p2["distance_cm"], 30.0);
        assert_eq!(c.effective_dpi(), 800.0, "report only applies after the last pass");

        // Pass 3 (30 cm): all counts land on the ruler → 800 DPI nominal, 800.0 measured.
        let p3 = report_of(&c.dpi_submit_pass(cm_to_counts(nominal, 30.0), 0.0, 0.3));
        assert_eq!(p3["active"], false);
        assert_eq!(p3["done"], true);
        assert_eq!(p3["pass_index"], 3);
        assert_eq!(p3["distance_cm"], 0.0);
        assert!((p3["measured_dpi"].as_f64().unwrap() - nominal).abs() < 1e-6, "measured {}", p3["measured_dpi"]);
        assert!(p3["deviation_pct"].as_f64().unwrap().abs() < 1e-6);
        assert!((p3["compensation_multiplier"].as_f64().unwrap() - 1.0).abs() < 1e-9);
        assert_eq!(p3["used_passes"], 3);
        assert_eq!(p3["rejected_passes"], 0);
        assert!((p3["median_drift_pct"].as_f64().unwrap() - 0.2 / 20.0 * 100.0).abs() < 1e-9, "median drift {}", p3["median_drift_pct"]);
        assert_eq!(p3["needs_retry"], false);
        assert!(p3["message"].as_str().unwrap().contains("complete"));
        assert!((c.effective_dpi() - nominal).abs() < 1e-6);

        // dpi_state() reports the same completed state.
        let again = report_of(&c.dpi_state_json());
        assert_eq!(again["done"], true);
        assert_eq!(again["measured_dpi"], p3["measured_dpi"]);

        // Submitting again after completion is an error and keeps the applied report.
        let extra = report_of(&c.dpi_submit_pass(cm_to_counts(nominal, 10.0), 0.0, 0.0));
        assert_eq!(extra["done"], true, "completed state is preserved on a rejected submit");
        assert_ne!(extra["message"], p3["message"], "message carries the error");
        assert!((c.effective_dpi() - nominal).abs() < 1e-6);
    }

    #[test]
    fn dpi_measured_offset_changes_effective_dpi_and_compensation() {
        // A mouse that reports 10 % more counts than nominal: measured 880 DPI at nominal 800.
        let mut c = core();
        let measured = 880.0;
        let nominal = 800.0;
        let dists = [10.0f32, 20.0, 30.0];
        let _ = c.dpi_start(nominal, &dists);
        let _ = c.dpi_submit_pass(cm_to_counts(measured, 10.0), 0.0, 0.0);
        let _ = c.dpi_submit_pass(cm_to_counts(measured, 20.0), 0.0, 0.0);
        let s = report_of(&c.dpi_submit_pass(cm_to_counts(measured, 30.0), 0.0, 0.0));
        assert_eq!(s["done"], true);
        assert_eq!(s["needs_retry"], false);
        assert!((s["measured_dpi"].as_f64().unwrap() - measured).abs() < 1e-6);
        assert!((s["deviation_pct"].as_f64().unwrap() - 10.0).abs() < 1e-6, "deviation {}", s["deviation_pct"]);
        let comp = s["compensation_multiplier"].as_f64().unwrap();
        assert!((comp - nominal / measured).abs() < 1e-9, "comp {comp}");
        // effective DPI = nominal / comp = measured.
        assert!((c.effective_dpi() - measured).abs() < 1e-6, "effective {}", c.effective_dpi());

        // The applied report feeds to_cm360 through the UI's DPI field by way of effective_dpi().
        let v: Value = serde_json::from_str(&c.to_cm360_json("valorant", 0.35, c.effective_dpi(), 1.0)).unwrap();
        let expected = 360.0 / 0.0245 / measured * 2.54;
        assert!((v["cm360"].as_f64().unwrap() - expected).abs() < 0.01);

        // Cancel clears the applied report: effective DPI falls back to the last nominal DPI.
        c.dpi_cancel();
        assert_eq!(c.effective_dpi(), nominal);
        let idle = report_of(&c.dpi_state_json());
        assert_eq!(idle["active"], false);
        assert_eq!(idle["done"], false);
        assert_eq!(idle["message"], "Calibration cancelled.");
    }

    #[test]
    fn dpi_outlier_and_drift_require_retry() {
        let nominal = 800.0;
        let dists = [10.0f32, 20.0, 30.0];

        // One wild pass (30 cm recorded as 35 433 counts → 3000 DPI) is rejected as an outlier.
        let mut c = core();
        let _ = c.dpi_start(nominal, &dists);
        let _ = c.dpi_submit_pass(cm_to_counts(nominal, 10.0), 0.0, 0.0);
        let _ = c.dpi_submit_pass(cm_to_counts(nominal, 20.0), 0.0, 0.0);
        let s = report_of(&c.dpi_submit_pass(cm_to_counts(3000.0, 30.0), 0.0, 0.0));
        assert_eq!(s["done"], true);
        assert_eq!(s["used_passes"], 2, "two consistent passes kept: {s}");
        assert_eq!(s["rejected_passes"], 1);
        assert_eq!(s["needs_retry"], true, "outlier rejection forces a retry");
        assert!((s["measured_dpi"].as_f64().unwrap() - nominal).abs() < 1e-6, "median of kept passes is nominal: {}", s["measured_dpi"]);
        assert!((c.effective_dpi() - nominal).abs() < 1e-6, "report still applied");

        // All passes consistent, but pass 1 drifts 0.5 cm sideways over 10 cm = 5 % > 3 %.
        let mut c = core();
        let _ = c.dpi_start(nominal, &dists);
        let _ = c.dpi_submit_pass(cm_to_counts(nominal, 10.0), 0.0, 0.5);
        let _ = c.dpi_submit_pass(cm_to_counts(nominal, 20.0), 0.0, 0.2);
        let s = report_of(&c.dpi_submit_pass(cm_to_counts(nominal, 30.0), 0.0, 0.3));
        assert_eq!(s["done"], true);
        assert_eq!(s["used_passes"], 3);
        assert_eq!(s["rejected_passes"], 0);
        assert_eq!(s["needs_retry"], true, "drift above 3 % forces a retry");
        assert!((s["median_drift_pct"].as_f64().unwrap() - 1.0).abs() < 1e-9, "median drift {}", s["median_drift_pct"]);
        assert!(s["message"].as_str().unwrap().to_lowercase().contains("retry"));
    }

    #[test]
    fn raw_accumulator_drains_and_resets() {
        let mut c = core();
        assert!(c.raw_push(1.5, -0.5, 0));
        assert!(c.raw_push(1.5, 0.5, 1000));
        assert!(c.raw_push(2.0, 0.0, 2000));
        assert_eq!(c.raw_pending(), 3);
        let d = c.raw_drain(3000);
        assert_eq!(d.len(), 5);
        assert!((d[0] - 5.0).abs() < 1e-6, "dx {}", d[0]);
        assert!((d[1] - 0.0).abs() < 1e-6, "dy {}", d[1]);
        assert_eq!(d[2], 3.0, "samples");
        assert!((d[3] - 2000.0).abs() < 1e-3, "sample span µs {}", d[3]);
        // 2 intervals over 2000 µs → 1000 Hz.
        assert!((d[4] - 1000.0).abs() < 0.5, "hz {}", d[4]);
        assert_eq!(c.raw_pending(), 0);

        // Empty drain is all zeros.
        let e = c.raw_drain(4000);
        assert!(e.iter().all(|v| *v == 0.0), "{e:?}");

        // Backwards timestamps are dropped, not summed; NaN/inf deltas are rejected.
        assert!(!c.raw_push(f64::NAN, 0.0, 5000));
        assert!(!c.raw_push(0.0, f64::INFINITY, 5000));
        assert!(c.raw_push(1.0, 0.0, 5000));
        assert!(!c.raw_push(9.0, 0.0, 4000));
        let r = c.raw_drain(6000);
        assert_eq!(r[0], 1.0);
        assert_eq!(r[2], 1.0);
        assert_eq!(r[4], 0.0, "single sample has no Hz estimate");

        // reset discards buffered data and timing history …
        let _ = c.raw_push(7.0, 0.0, 1);
        c.raw_reset();
        assert_eq!(c.raw_pending(), 0);
        let z = c.raw_drain(10);
        assert!(z.iter().all(|v| *v == 0.0));

        // … and a negative timestamp on a fresh accumulator clamps to 0 instead of being dropped.
        assert!(c.raw_push(3.0, 4.0, -50));
        let s = c.raw_drain(10);
        assert_eq!(s[0], 3.0);
        assert_eq!(s[1], 4.0);
        assert_eq!(s[2], 1.0);
        assert_eq!(s[3], 0.0);
        assert_eq!(s[4], 0.0);
    }
}
