//! Thin Godot node classes over the pure-Rust cores.
//!
//! Each class holds an `Option<Core>` (or a `Core` that starts closed) and forwards every
//! GDScript call unchanged. The method and signal names here are the ones listed in
//! `godot/bridge_api.txt`; `contract.rs` asserts that file against the canonical manifest, and
//! `tests/check_bridge_usage.py` asserts the GDScript callers against the same file.
//!
//! If the `content/` directory can not be found or fails to load, the nodes stay instantiable and
//! answer with empty / zero payloads (plus a warning in the Godot log) instead of crashing.

use std::path::PathBuf;

use godot::classes::{INode, Node, Os, ProjectSettings};
use godot::prelude::*;
use serde_json::json;

use crate::cal_core::{CalCore, DEFAULT_NOMINAL_DPI};
use crate::runner_core::{EmittedEvent, RunnerCore, SNAPSHOT_LEN};
use crate::telemetry_core::TelemetryCore;

/// Environment variable that overrides the content directory (highest priority).
const CONTENT_ENV: &str = "OTL_CONTENT_DIR";

/// Locate `content/` (the folder holding `games.toml` and `drills/`).
///
/// Search order:
/// 1. `OTL_CONTENT_DIR`
/// 2. relative to `res://` (`../content` for a repo checkout where the Godot project lives in
///    `godot/`, then `content` for an exported layout that ships `content/` beside the project)
/// 3. relative to the executable (`content`, `../content`, `../../content`, `../../../content`)
fn content_root() -> Option<PathBuf> {
    let mut candidates: Vec<PathBuf> = Vec::new();
    if let Ok(dir) = std::env::var(CONTENT_ENV) {
        let dir = dir.trim();
        if !dir.is_empty() {
            candidates.push(PathBuf::from(dir));
        }
    }
    let res_dir = ProjectSettings::singleton().globalize_path("res://").to_string();
    if !res_dir.is_empty() {
        let res = PathBuf::from(res_dir);
        candidates.push(res.join("..").join("content"));
        candidates.push(res.join("content"));
    }
    let exe = Os::singleton().get_executable_path().to_string();
    if !exe.is_empty() {
        if let Some(exe_dir) = PathBuf::from(exe).parent() {
            for rel in ["content", "../content", "../../content", "../../../content"] {
                candidates.push(exe_dir.join(rel));
            }
        }
    }
    candidates.into_iter().find(|p| p.join("games.toml").is_file() || p.join("drills").is_dir())
}

/// Idle DPI state carrying `message`, used when the calibration core is unavailable.
fn unavailable_dpi_state(message: &str) -> String {
    json!({
        "active": false,
        "done": false,
        "nominal_dpi": DEFAULT_NOMINAL_DPI,
        "pass_index": 0,
        "total_passes": 0,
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

// ===========================================================================
// DrillRunnerNode
// ===========================================================================

/// Runs one drill at a time at a fixed 240 Hz tick and exposes the HUD snapshot.
#[derive(GodotClass)]
#[class(base = Node)]
pub struct DrillRunnerNode {
    base: Base<Node>,
    core: Option<RunnerCore>,
}

#[godot_api]
impl INode for DrillRunnerNode {
    fn init(base: Base<Node>) -> Self {
        let core = match content_root() {
            Some(root) => match RunnerCore::from_content_root(&root) {
                Ok(core) => Some(core),
                Err(err) => {
                    godot_warn!("Open Tactical Lab: could not load drills from {}: {err}", root.display());
                    None
                }
            },
            None => {
                godot_warn!(
                    "Open Tactical Lab: content directory not found — set OTL_CONTENT_DIR or keep content/ next to the godot project; drill runner is offline."
                );
                None
            }
        };
        Self { base, core }
    }
}

#[godot_api]
impl DrillRunnerNode {
    /// `kind, target_id, value, flags` — see `docs/bridge_layout.md` for the kind table.
    #[signal]
    fn drill_event(kind: i64, target_id: i64, value: f64, flags: i64);

    /// Emitted exactly once when a configured run finishes, with the final integer score.
    #[signal]
    fn drill_finished(score: i64);

    /// Drill catalogue JSON (`drills`, `presets`, `flagship_id`, `version`).
    #[func]
    fn list_drills(&self) -> String {
        match &self.core {
            Some(c) => c.list_drills_json(),
            None => json!({ "drills": [], "presets": [], "flagship_id": "", "version": crate::runner_core::VERSION }).to_string(),
        }
    }

    /// Weapon catalogue JSON: every weapon's stats and deterministic recoil pattern.
    #[func]
    fn list_weapons(&self) -> String {
        match &self.core {
            Some(c) => c.list_weapons_json(),
            None => json!({ "weapons": [] }).to_string(),
        }
    }

    /// Choose the weapon every drill uses from now on. Empty id = each drill's own weapon
    /// (a drill already running keeps its current weapon). A running drill swaps to the new
    /// weapon immediately, keeping its timer, score and targets. Unknown ids are ignored
    /// (the previous choice stays).
    #[func]
    fn set_weapon(&mut self, weapon_id: String) {
        if let Some(c) = self.core.as_mut() {
            if let Err(err) = c.set_weapon(&weapon_id) {
                godot_warn!("Open Tactical Lab: set_weapon({weapon_id:?}) failed: {err}");
            }
        }
    }

    /// Toggle the realistic magazine / reload cap. Off (default) = bottomless magazines.
    /// Applies to the running drill immediately and to every drill configured afterwards.
    #[func]
    fn set_realistic_mag_cap(&mut self, enabled: bool) {
        if let Some(c) = self.core.as_mut() {
            c.set_realistic_mag_cap(enabled);
        }
    }

    /// Select a drill and genre preset. Empty `drill_id` = flagship; empty `preset` = `tac_fps`.
    #[func]
    fn configure(&mut self, drill_id: String, preset: String) -> bool {
        match self.core.as_mut() {
            Some(c) => match c.configure(&drill_id, &preset) {
                Ok(()) => true,
                Err(err) => {
                    godot_warn!("Open Tactical Lab: configure({drill_id:?}, {preset:?}) failed: {err}");
                    false
                }
            },
            None => false,
        }
    }

    /// Restart the configured drill from tick 0.
    #[func]
    fn reset(&mut self) {
        if let Some(c) = self.core.as_mut() {
            c.reset();
        }
    }

    /// Aim model in degrees per mouse count (`<= 0` or non-finite values are ignored).
    #[func]
    fn set_aim_model(&mut self, deg_per_count: f64) {
        if let Some(c) = self.core.as_mut() {
            c.set_aim_model(deg_per_count as f32);
        }
    }

    /// Advance the simulation, emitting `drill_event` per event and `drill_finished` once.
    #[func]
    fn advance(&mut self, delta_s: f64, dx_counts: f64, dy_counts: f64, move_fwd: f64, move_strafe: f64, buttons: i64) {
        let Some(c) = self.core.as_mut() else {
            return;
        };
        let out = c.advance(delta_s as f32, dx_counts as f32, dy_counts as f32, move_fwd as f32, move_strafe as f32, buttons);
        for EmittedEvent { kind, target_id, value, flags } in out.events {
            self.signals().drill_event().emit(kind, target_id, value as f64, flags);
        }
        if let Some(score) = out.finished {
            self.signals().drill_finished().emit(score as i64);
        }
    }

    /// Flat 43-float HUD snapshot (all zeros when unconfigured).
    #[func]
    fn get_snapshot(&self) -> PackedFloat32Array {
        let values: Vec<f32> = match &self.core {
            Some(c) => c.snapshot().to_vec(),
            None => vec![0.0; SNAPSHOT_LEN],
        };
        PackedFloat32Array::from(values)
    }

    /// Per-pellet spread markers of the most recent shot as JSON:
    /// {"pellets": N, "hits": H, "marks": [[dx_right_deg, dy_up_deg, landed], ...]}.
    #[func]
    fn get_pellet_marks(&self) -> String {
        match &self.core {
            Some(c) => c.pellet_marks_json(),
            None => r#"{"pellets":0,"hits":0,"marks":[]}"#.to_string(),
        }
    }

    /// Flat target list, stride 10: `[id, x, y, z, radius_m, hp, max_hp, visible, axis_tag, flags]`.
    #[func]
    fn get_targets(&self) -> PackedFloat32Array {
        let values = match &self.core {
            Some(c) => c.targets(),
            None => Vec::new(),
        };
        PackedFloat32Array::from(values)
    }

    /// Ten axis scores in `Axis` enum order.
    #[func]
    fn get_axis_scores(&self) -> PackedFloat32Array {
        let values: Vec<f32> = match &self.core {
            Some(c) => c.axis_scores().to_vec(),
            None => vec![0.0; 10],
        };
        PackedFloat32Array::from(values)
    }

    /// Result JSON (`"{}"` when unconfigured).
    #[func]
    fn get_result_json(&self) -> String {
        match &self.core {
            Some(c) => c.result_json(),
            None => "{}".to_string(),
        }
    }

    /// Per-shot log of the current run as a JSON array (`"[]"` when unconfigured).
    #[func]
    fn shots_json(&self) -> String {
        match &self.core {
            Some(c) => c.shots_json().to_string(),
            None => "[]".to_string(),
        }
    }

    /// Drill meta JSON (`"{}"` when unconfigured).
    #[func]
    fn get_drill_meta(&self) -> String {
        match &self.core {
            Some(c) => c.meta_json(),
            None => "{}".to_string(),
        }
    }

    /// Id of the configured drill (`""` when none).
    #[func]
    fn current_drill_id(&self) -> String {
        self.core.as_ref().map(|c| c.current_drill_id()).unwrap_or_default()
    }

    #[func]
    fn is_configured(&self) -> bool {
        self.core.as_ref().map(|c| c.is_configured()).unwrap_or(false)
    }

    #[func]
    fn is_finished(&self) -> bool {
        self.core.as_ref().map(|c| c.is_finished()).unwrap_or(false)
    }
}

// ===========================================================================
// InputCalNode
// ===========================================================================

/// Sensitivity database, cross-game converter, DPI wizard and raw mouse accumulator.
#[derive(GodotClass)]
#[class(base = Node)]
pub struct InputCalNode {
    base: Base<Node>,
    core: Option<CalCore>,
}

#[godot_api]
impl INode for InputCalNode {
    fn init(base: Base<Node>) -> Self {
        let core = match content_root() {
            Some(root) => {
                let path = root.join("games.toml");
                match CalCore::from_games_path(&path) {
                    Ok(core) => Some(core),
                    Err(err) => {
                        godot_warn!("Open Tactical Lab: could not load {}: {err}", path.display());
                        None
                    }
                }
            }
            None => {
                godot_warn!("Open Tactical Lab: content directory not found — input calculator is offline.");
                None
            }
        };
        Self { base, core }
    }
}

#[godot_api]
impl InputCalNode {
    #[func]
    fn list_games(&self) -> String {
        match &self.core {
            Some(c) => c.list_games_json(),
            None => json!({ "schema_version": 1, "games": [] }).to_string(),
        }
    }

    #[func]
    fn get_game(&self, game_id: String) -> String {
        self.core.as_ref().map(|c| c.get_game_json(&game_id)).unwrap_or_else(|| "{}".to_string())
    }

    #[func]
    fn convert_sens(&self, game_from: String, sens_from: f64, game_to: String) -> f64 {
        self.core.as_ref().map(|c| c.convert_sens(&game_from, sens_from, &game_to)).unwrap_or(0.0)
    }

    #[func]
    fn to_cm360(&self, game_id: String, sens: f64, dpi: f64, zoom: f64) -> String {
        self.core.as_ref().map(|c| c.to_cm360_json(&game_id, sens, dpi, zoom)).unwrap_or_else(|| "{}".to_string())
    }

    #[func]
    fn from_cm360(&self, game_id: String, cm360: f64, dpi: f64) -> f64 {
        self.core.as_ref().map(|c| c.from_cm360(&game_id, cm360, dpi)).unwrap_or(0.0)
    }

    #[func]
    fn ads_multiplier(&self, hip_hfov_deg: f64, zoom: f64, mdm_percent: f64) -> f64 {
        self.core.as_ref().map(|c| c.ads_multiplier(hip_hfov_deg, zoom, mdm_percent)).unwrap_or(0.0)
    }

    #[func]
    fn fov_vfov(&self, hfov_deg: f64, aspect_w: f64, aspect_h: f64) -> f64 {
        self.core.as_ref().map(|c| c.fov_vfov(hfov_deg, aspect_w, aspect_h)).unwrap_or(0.0)
    }

    #[func]
    fn fov_hfov(&self, vfov_deg: f64, aspect_w: f64, aspect_h: f64) -> f64 {
        self.core.as_ref().map(|c| c.fov_hfov(vfov_deg, aspect_w, aspect_h)).unwrap_or(0.0)
    }

    #[func]
    fn export_config(&self, game_id: String, sens: f64, dpi: f64, zoom: f64, mdm_percent: f64, hip_hfov_deg: f64) -> String {
        self.core
            .as_ref()
            .map(|c| c.export_config_json(&game_id, sens, dpi, zoom, mdm_percent, hip_hfov_deg))
            .unwrap_or_else(|| "{}".to_string())
    }

    #[func]
    fn set_custom_m_yaw(&mut self, m_yaw: f64) {
        if let Some(c) = self.core.as_mut() {
            if let Err(err) = c.set_custom_m_yaw(m_yaw) {
                godot_warn!("Open Tactical Lab: set_custom_m_yaw({m_yaw}) rejected: {err}");
            }
        }
    }

    #[func]
    fn get_effective_dpi(&self) -> f64 {
        self.core.as_ref().map(|c| c.effective_dpi()).unwrap_or(0.0)
    }

    #[func]
    fn dpi_start(&mut self, nominal_dpi: f64, pass_distances_cm: PackedFloat32Array) -> String {
        match self.core.as_mut() {
            Some(c) => c.dpi_start(nominal_dpi, pass_distances_cm.as_slice()),
            None => unavailable_dpi_state("DPI calibrator unavailable: games.toml not found."),
        }
    }

    #[func]
    fn dpi_submit_pass(&mut self, counts_x: f64, counts_y: f64, lateral_drift_cm: f64) -> String {
        match self.core.as_mut() {
            Some(c) => c.dpi_submit_pass(counts_x, counts_y, lateral_drift_cm),
            None => unavailable_dpi_state("DPI calibrator unavailable: games.toml not found."),
        }
    }

    #[func]
    fn dpi_cancel(&mut self) {
        if let Some(c) = self.core.as_mut() {
            c.dpi_cancel();
        }
    }

    #[func]
    fn dpi_state(&self) -> String {
        match &self.core {
            Some(c) => c.dpi_state_json(),
            None => unavailable_dpi_state("DPI calibrator unavailable: games.toml not found."),
        }
    }

    #[func]
    fn raw_push(&mut self, dx: f64, dy: f64, timestamp_us: i64) {
        if let Some(c) = self.core.as_mut() {
            c.raw_push(dx, dy, timestamp_us);
        }
    }

    #[func]
    fn raw_drain(&mut self, now_us: i64) -> PackedFloat32Array {
        let values: Vec<f32> = match self.core.as_mut() {
            Some(c) => c.raw_drain(now_us).to_vec(),
            None => vec![0.0; 5],
        };
        PackedFloat32Array::from(values)
    }

    #[func]
    fn raw_reset(&mut self) {
        if let Some(c) = self.core.as_mut() {
            c.raw_reset();
        }
    }
}

// ===========================================================================
// TelemetryNode
// ===========================================================================

/// SQLite telemetry: session logging, recent history, baselines and drill recommendations.
#[derive(GodotClass)]
#[class(base = Node)]
pub struct TelemetryNode {
    base: Base<Node>,
    core: TelemetryCore,
}

#[godot_api]
impl INode for TelemetryNode {
    fn init(base: Base<Node>) -> Self {
        Self { base, core: TelemetryCore::new() }
    }
}

#[godot_api]
impl TelemetryNode {
    /// Open (creating if needed) the SQLite database. `user://` and `res://` paths are
    /// globalized; `":memory:"` opens a private in-memory database.
    #[func]
    fn open(&mut self, db_path: String) -> bool {
        let mut path = db_path.trim().to_string();
        if path.is_empty() {
            return false;
        }
        if path.starts_with("user://") || path.starts_with("res://") {
            let global = ProjectSettings::singleton().globalize_path(&path).to_string();
            if global.is_empty() {
                godot_warn!("Open Tactical Lab: could not resolve telemetry path `{path}`");
                return false;
            }
            path = global;
        }
        let ok = self.core.open(&path);
        if !ok {
            godot_warn!("Open Tactical Lab: could not open telemetry database at `{path}`");
        }
        ok
    }

    #[func]
    fn close(&mut self) {
        self.core.close();
    }

    #[func]
    fn is_open(&self) -> bool {
        self.core.is_open()
    }

    #[func]
    fn flush(&self) -> bool {
        self.core.flush()
    }

    /// Log one session JSON (plus optional `"shots": [...]`); returns the row id or `-1`.
    #[func]
    fn log_session(&self, json: String) -> i64 {
        self.core.log_session(&json)
    }

    #[func]
    fn query_recent(&self, limit: i64) -> String {
        self.core.query_recent(limit)
    }

    #[func]
    fn query_baselines(&self, days: i64) -> String {
        self.core.query_baselines(days)
    }

    #[func]
    fn recommend(&self) -> String {
        self.core.recommend()
    }

    #[func]
    fn query_session_shots(&self, session_id: i64) -> String {
        self.core.query_session_shots(session_id)
    }

    /// ML sensitivity optimizer over the logged telemetry. Takes an optimizer request JSON
    /// (current sens, dpi, game, targets, optional blind A/B state) and returns the report JSON
    /// with the stored sessions merged in. Offline analysis only — never touches a game.
    #[func]
    fn sens_report(&self, request_json: String) -> String {
        self.core.sens_report(&request_json)
    }
}
