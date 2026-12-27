//! Engine-free core behind `TelemetryNode`.
//!
//! [`telemetry::Telemetry`] already owns the SQLite worker thread; this wrapper only turns its
//! `Result`s into the failure-tolerant return shapes of the GDScript contract (`false`, `-1`,
//! `"{}"`) so the node class itself stays a one-liner per method and the behaviour is unit-tested
//! without Godot.

use sens_ml::{MlSession, MlShot};
use serde_json::Value;
use telemetry::model::{RecentResponse, SessionRow, Shot, ShotsResponse};
use telemetry::Telemetry;

/// Defaults used when the request leaves the window / history sizes unset (mirrors `sens_ml`).
const DEFAULT_WINDOW: usize = 12;
const DEFAULT_HISTORY: usize = 40;

fn ml_shot(s: &Shot) -> MlShot {
    MlShot {
        hit: s.hit,
        headshot: s.headshot,
        reaction_ms: s.reaction_ms,
        error_deg: s.error_deg,
        reset_ms: s.reset_ms,
        distance_m: s.distance_m,
        moving: s.moving,
        on_target: s.on_target,
        overshoot_deg: s.overshoot_deg,
        flick_deg: s.flick_deg,
    }
}

fn ml_session(row: &SessionRow, shots: &[Shot]) -> MlSession {
    MlSession {
        id: row.id,
        drill_number: row.drill_number,
        started_at_unix_ms: row.started_at_unix_ms,
        duration_ms: row.duration_ms,
        score: row.score,
        accuracy: row.accuracy,
        ttk_ms: row.ttk_ms,
        avg_reaction_ms: row.avg_reaction_ms,
        overshoot_bias_deg: row.overshoot_bias_deg,
        recoil_reset_discipline_pct: row.recoil_reset_discipline_pct,
        counter_strafe_deadzone_pct: row.counter_strafe_deadzone_pct,
        angle_clearing_score: row.angle_clearing_score,
        tap_cadence_rpm: row.tap_cadence_rpm,
        shots_fired: row.shots_fired,
        shots_hit: row.shots_hit,
        heads_hit: row.heads_hit,
        kills: row.kills,
        sens_cm360: row.sens_cm360,
        shots: shots.iter().map(ml_shot).collect(),
    }
}

fn read_usize(v: &Value, key: &str, default: usize) -> usize {
    match v.get(key) {
        Some(n) if n.is_u64() => n.as_u64().map(|x| x as usize).unwrap_or(default),
        Some(n) if n.is_f64() => {
            let f = n.as_f64().unwrap_or(0.0);
            if f.is_finite() && f >= 0.0 {
                f as usize
            } else {
                default
            }
        }
        _ => default,
    }
}

/// State of `TelemetryNode` without any Godot types.
#[derive(Default)]
pub struct TelemetryCore {
    telemetry: Telemetry,
}

impl TelemetryCore {
    /// A closed core (no worker thread until [`open`](Self::open)).
    pub fn new() -> Self {
        Self { telemetry: Telemetry::new() }
    }

    /// Open (creating if needed) the database at `path`. Pass `":memory:"` for a private
    /// in-memory database. Returns `false` when the database can not be opened or migrated.
    pub fn open(&mut self, path: &str) -> bool {
        self.telemetry.open(path).is_ok()
    }

    /// Close the database; safe to call repeatedly.
    pub fn close(&mut self) {
        self.telemetry.close();
    }

    pub fn is_open(&self) -> bool {
        self.telemetry.is_open()
    }

    /// Checkpoint the WAL into the main database file. `false` when closed or on error.
    pub fn flush(&self) -> bool {
        self.telemetry.flush().is_ok()
    }

    /// Log one session (plus optional `"shots": [...]`); returns the row id or `-1` on error.
    pub fn log_session(&self, json: &str) -> i64 {
        self.telemetry.log_session(json).unwrap_or(-1)
    }

    /// `{"sessions":[…]}` newest first, or `"{}"` on error.
    pub fn query_recent(&self, limit: i64) -> String {
        let limit = usize::try_from(limit).unwrap_or(0);
        self.telemetry.query_recent(limit).unwrap_or_else(|_| "{}".to_string())
    }

    /// Rolling per-axis baselines, or `"{}"` on error.
    pub fn query_baselines(&self, days: i64) -> String {
        let days = u32::try_from(days).unwrap_or(0);
        self.telemetry.query_baselines(days).unwrap_or_else(|_| "{}".to_string())
    }

    /// Weakest-3 recommendations (or onboarding picks), or `"{}"` on error.
    pub fn recommend(&self) -> String {
        self.telemetry.recommend().unwrap_or_else(|_| "{}".to_string())
    }

    /// Per-shot records of one session as `{"shots":[…]}`, or `"{}"` on error.
    pub fn query_session_shots(&self, session_id: i64) -> String {
        self.telemetry.query_session_shots(session_id).unwrap_or_else(|_| "{}".to_string())
    }

    /// ML sensitivity report. `request_json` is a `sens_ml::OptimizeRequest` (current sens, dpi,
    /// game id / yaw, optional targets and blind A/B state). The sessions are read from the
    /// telemetry database and merged in under `"sessions"` (any `sessions` sent by the caller are
    /// replaced). A closed database still returns a report, computed with zero sessions
    /// (`status = "collecting"`). Invalid request JSON returns `{"status":"error","error":…}`.
    ///
    /// Purely offline analysis of the trainer's own telemetry: no game process is touched.
    pub fn sens_report(&self, request_json: &str) -> String {
        let Ok(mut req) = serde_json::from_str::<Value>(request_json) else {
            // Let sens_ml produce the canonical error payload.
            return sens_ml::optimize_json(request_json);
        };
        if !req.is_object() {
            return serde_json::json!({ "status": "error", "error": "invalid request: expected a JSON object" }).to_string();
        }
        let window = read_usize(&req, "window_sessions", DEFAULT_WINDOW);
        let window_eff = if window == 0 { DEFAULT_WINDOW } else { window.clamp(1, 30) };
        let history = read_usize(&req, "history_limit", DEFAULT_HISTORY);
        let history_eff = if history == 0 { DEFAULT_HISTORY } else { history.clamp(1, 200) };
        let limit = window_eff.max(history_eff).max(40).min(500);

        let mut sessions: Vec<MlSession> = Vec::new();
        if self.telemetry.is_open() {
            if let Ok(recent_json) = self.telemetry.query_recent(limit) {
                if let Ok(recent) = serde_json::from_str::<RecentResponse>(&recent_json) {
                    for row in &recent.sessions {
                        let shots = self
                            .telemetry
                            .query_session_shots(row.id)
                            .ok()
                            .and_then(|j| serde_json::from_str::<ShotsResponse>(&j).ok())
                            .map(|r| r.shots)
                            .unwrap_or_default();
                        sessions.push(ml_session(row, &shots));
                    }
                }
            }
        }
        if let Ok(arr) = serde_json::to_value(&sessions) {
            if let Some(obj) = req.as_object_mut() {
                obj.insert("sessions".to_string(), arr);
            }
        }
        sens_ml::optimize_json(&req.to_string())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::{json, Value};

    fn sample_session(score: u32) -> String {
        json!({
            "drill_id": "21_long_range_tap_reset",
            "drill_number": 21,
            "title": "Long-Range Tap & Reset",
            "preset": "tac_fps",
            "started_at_unix_ms": 1_700_000_000_000i64,
            "duration_ms": 60_000,
            "score": score,
            "accuracy": 40.0,
            "ttk_ms": 420.0,
            "avg_reaction_ms": 380.0,
            "overshoot_bias_deg": 0.4,
            "counter_strafe_deadzone_pct": 0.0,
            "recoil_reset_discipline_pct": 80.0,
            "angle_clearing_score": 0.0,
            "tap_cadence_rpm": 55.0,
            "axis_scores": [40.0, 60.0, 0.0, 55.0, 0.0, 0.0, 0.0, 80.0, 55.0, 0.0],
            "shots": [
                { "index": 0, "target_id": 1, "hit": true, "headshot": false, "reaction_ms": 380.0, "error_deg": 0.1,
                  "reset_ms": 210.0, "distance_m": 38.0, "moving": false, "on_target": true }
            ],
        })
        .to_string()
    }

    #[test]
    fn closed_core_degrades_gracefully() {
        let mut c = TelemetryCore::new();
        assert!(!c.is_open());
        assert!(!c.flush());
        assert_eq!(c.log_session(&sample_session(10)), -1);
        assert_eq!(c.query_recent(10), "{}");
        assert_eq!(c.query_baselines(7), "{}");
        assert_eq!(c.recommend(), "{}");
        assert_eq!(c.query_session_shots(1), "{}");
        // Closed database: the optimizer still answers, with zero sessions.
        let rep: Value = serde_json::from_str(&c.sens_report(r#"{"current_sens":1.25,"dpi":800,"game_id":"cs2","yaw_deg":0.022}"#)).unwrap();
        assert_eq!(rep["status"], "collecting");
        assert_eq!(rep["sessions_used"], 0);
        assert_eq!(rep["drills_needed"], 3);
        assert_eq!(rep["outputs"].as_array().unwrap().len(), 2);
        let bad: Value = serde_json::from_str(&c.sens_report("not json")).unwrap();
        assert_eq!(bad["status"], "error");
        c.close(); // no-op
        assert!(!c.is_open());
    }

    fn biased_session_json(started: i64, overshoot: f64) -> String {
        let shots: Vec<Value> = (0..5)
            .map(|i| {
                if i < 2 {
                    json!({ "index": i, "hit": false, "error_deg": 1.4, "flick_deg": 2.0 })
                } else {
                    json!({ "index": i, "target_id": 1, "hit": true, "headshot": i == 3, "reaction_ms": 310.0, "error_deg": 0.25,
                            "reset_ms": 180.0, "distance_m": 18.0, "moving": false, "on_target": false,
                            "overshoot_deg": overshoot, "flick_deg": 2.0 })
                }
            })
            .collect();
        json!({
            "drill_id": "21_long_range_tap_reset",
            "drill_number": 21,
            "title": "Long-Range Tap & Reset",
            "preset": "tac_fps",
            "started_at_unix_ms": started,
            "duration_ms": 60_000,
            "score": 800,
            "accuracy": 60.0,
            "ttk_ms": 480.0,
            "avg_reaction_ms": 320.0,
            "overshoot_bias_deg": overshoot,
            "recoil_reset_discipline_pct": 82.0,
            "shots_fired": 5,
            "shots_hit": 3,
            "heads_hit": 1,
            "kills": 3,
            "sens_cm360": 41.5636,
            "shots": shots,
        })
        .to_string()
    }

    #[test]
    fn sens_report_merges_telemetry_sessions_and_recommends() {
        let mut c = TelemetryCore::new();
        assert!(c.open(":memory:"));
        for i in 0..3 {
            let id = c.log_session(&biased_session_json(1_700_000_000_000 + i * 120_000, 0.8));
            assert!(id >= 1);
        }
        // An unrelated, shot-less session must not disturb the model window.
        let id_empty = c.log_session(r#"{"drill_id":"01_static_grid_acquisition","started_at_unix_ms":1700000400000,"score":12}"#);
        assert!(id_empty >= 4);
        let _ = id_empty;

        // The caller passes no sessions: the bridge fills them from the database.
        let req = r#"{"current_sens":1.25,"dpi":800,"game_id":"cs2","yaw_deg":0.022,"ads_mult":1.0}"#;
        let rep: Value = serde_json::from_str(&c.sens_report(req)).unwrap();
        assert_eq!(rep["status"], "ready", "report: {rep}");
        assert_eq!(rep["sessions_used"], 3);
        assert_eq!(rep["sessions_available"], 3);
        assert_eq!(rep["shots_used"], 15);
        assert!(rep["delta_pct"].as_f64().unwrap() > 1.0, "delta = {}", rep["delta_pct"]);
        assert!(!rep["capped"].as_bool().unwrap());
        assert!(rep["recommended"]["cm360"].as_f64().unwrap() > rep["current"]["cm360"].as_f64().unwrap());
        assert!(rep["recommended"]["sens"].as_f64().unwrap() < 1.25);
        let outputs = rep["outputs"].as_array().unwrap();
        let cs2 = outputs.iter().find(|o| o["id"] == "cs2").unwrap();
        let valo = outputs.iter().find(|o| o["id"] == "valorant").unwrap();
        assert!(cs2["command"].as_str().unwrap().starts_with("sensitivity "), "{}", cs2["command"]);
        assert!(cs2["command"].as_str().unwrap().contains("m_yaw 0.022"), "{}", cs2["command"]);
        assert!(valo["command"].as_str().unwrap().starts_with("MouseSensitivity="), "{}", valo["command"]);
        assert!(rep["headline"].as_str().unwrap().contains("confidence"));
        assert!(rep["reasoning"].as_str().unwrap().contains("overshoot"));
        assert_eq!(rep["features"]["overshoot_bias_source"], "shots");
        assert!(rep["features"]["micro"]["mean_overshoot_deg"].as_f64().unwrap() > 0.7);
        assert_eq!(rep["history"].as_array().unwrap().len(), 4);
        assert_eq!(rep["curve"].as_array().unwrap().len(), 25);
        assert_eq!(rep["histogram"]["bins"].as_array().unwrap().len(), 12);
        assert_eq!(rep["histogram"]["samples"], 9);
        assert_eq!(rep["model"], "ridge-ewma-v1");

        // A request that tries to smuggle its own sessions has them replaced by the database.
        let forged = r#"{"current_sens":1.25,"dpi":800,"game_id":"cs2","yaw_deg":0.022,"sessions":[{"id":99,"shots_fired":5,"shots_hit":5,"started_at_unix_ms":1,"shots":[{"hit":true,"overshoot_deg":-3.0,"flick_deg":2.0}]}]}"#;
        let rep2: Value = serde_json::from_str(&c.sens_report(forged)).unwrap();
        assert_eq!(rep2["sessions_used"], 3);
        assert_eq!(rep2["sessions_available"], 3);

        // Blind A/B state is passed straight through.
        let ab = r#"{"current_sens":1.25,"dpi":800,"game_id":"cs2","yaw_deg":0.022,"ab":{"candidate_cm360":45.0,"candidate_sens":1.154,"wins_candidate":4,"wins_current":1,"ties":0,"round":5}}"#;
        let rep3: Value = serde_json::from_str(&c.sens_report(ab)).unwrap();
        assert!(rep3["ab"]["active"].as_bool().unwrap());
        assert!(rep3["ab"]["p_candidate_better"].as_f64().unwrap() > 0.7);
        assert_eq!(rep3["ab_state"]["wins_candidate"], 4);

        // Custom targets and window limits are honoured.
        let custom = r#"{"current_sens":1.25,"dpi":800,"game_id":"cs2","yaw_deg":0.022,"window_sessions":2,"targets":[{"id":"cs2","label":"CS2","yaw_deg":0.022,"sens_min":0.1,"sens_max":10.0,"command_template":"+sensitivity {sens}"}]}"#;
        let rep4: Value = serde_json::from_str(&c.sens_report(custom)).unwrap();
        assert_eq!(rep4["sessions_used"], 2);
        let outs = rep4["outputs"].as_array().unwrap();
        assert_eq!(outs.len(), 1);
        assert!(outs[0]["command"].as_str().unwrap().starts_with("+sensitivity "), "{}", outs[0]["command"]);

        // Invalid inputs never panic.
        for bad in ["", "{", "[]", r#"{"current_sens":"fast"}"#] {
            let out = c.sens_report(bad);
            let v: Value = serde_json::from_str(&out).expect("valid json");
            assert_eq!(v["status"], "error", "input {bad:?} -> {out}");
        }
        // Partial valid JSON uses defaults (cs2, 1.0 @ 800 dpi).
        let v: Value = serde_json::from_str(&c.sens_report("{}")).unwrap();
        assert_eq!(v["status"], "ready");
        assert_eq!(v["current"]["sens"], 1.0);

        // Negative bias flips the recommendation the other way.
        let mut c2 = TelemetryCore::new();
        assert!(c2.open(":memory:"));
        for i in 0..3 {
            c2.log_session(&biased_session_json(1_700_000_000_000 + i * 120_000, -0.8));
        }
        let neg: Value = serde_json::from_str(&c2.sens_report(req)).unwrap();
        assert!(neg["delta_pct"].as_f64().unwrap() < -1.0, "delta = {}", neg["delta_pct"]);
        assert!(neg["recommended"]["sens"].as_f64().unwrap() > 1.25);
        c2.close();
        // After closing, the report falls back to zero sessions.
        let after: Value = serde_json::from_str(&c2.sens_report(req)).unwrap();
        assert_eq!(after["status"], "collecting");
        assert_eq!(after["sessions_used"], 0);
        c.close();
    }

    #[test]
    fn open_log_query_recommend_and_close() {
        let mut c = TelemetryCore::new();
        assert!(c.open(":memory:"), "in-memory database opens");
        assert!(c.is_open());
        assert!(c.flush());

        // Bad input never panics and returns -1; the worker stays usable.
        assert_eq!(c.log_session("not json"), -1);
        assert_eq!(c.log_session("{}"), -1, "empty session fails validation");

        let id1 = c.log_session(&sample_session(100));
        let id2 = c.log_session(&sample_session(250));
        assert!(id1 >= 1 && id2 > id1, "row ids increase: {id1}, {id2}");

        // query_recent: newest first, session fields + id.
        let recent: Value = serde_json::from_str(&c.query_recent(10)).unwrap();
        let sessions = recent["sessions"].as_array().unwrap();
        assert_eq!(sessions.len(), 2);
        assert_eq!(sessions[0]["id"], id2);
        assert_eq!(sessions[0]["score"], 250);
        assert_eq!(sessions[0]["drill_number"], 21);
        assert_eq!(sessions[0]["title"], "Long-Range Tap & Reset");
        assert_eq!(sessions[0]["axis_scores"].as_array().unwrap().len(), 10);
        // limit is honoured; negative limit clamps to 0.
        let one: Value = serde_json::from_str(&c.query_recent(1)).unwrap();
        assert_eq!(one["sessions"].as_array().unwrap().len(), 1);
        let clamped: Value = serde_json::from_str(&c.query_recent(-3)).unwrap();
        assert_eq!(clamped["sessions"].as_array().unwrap().len(), 1, "the store clamps limits below 1 up to 1");

        // query_session_shots returns the logged shots (the fixture's started_at is old, so look
        // the row up regardless of the recommendation window).
        let shots: Value = serde_json::from_str(&c.query_session_shots(id1)).unwrap();
        let arr = shots["shots"].as_array().unwrap();
        assert_eq!(arr.len(), 1);
        assert_eq!(arr[0]["index"], 0);
        assert_eq!(arr[0]["hit"], true);
        assert_eq!(arr[0]["distance_m"], 38.0);
        for key in ["index", "target_id", "hit", "headshot", "reaction_ms", "error_deg", "reset_ms", "distance_m", "moving", "on_target"] {
            assert!(arr[0].get(key).is_some(), "shot missing `{key}`");
        }
        let none: Value = serde_json::from_str(&c.query_session_shots(999_999)).unwrap();
        assert_eq!(none["shots"].as_array().unwrap().len(), 0);

        // query_baselines: shape.
        let base: Value = serde_json::from_str(&c.query_baselines(7)).unwrap();
        assert_eq!(base["days"], 7);
        assert!(base.get("session_count").is_some());
        let axes = base["axes"].as_array().unwrap();
        assert_eq!(axes.len(), 10);
        for a in axes {
            for key in ["axis", "label", "avg", "samples"] {
                assert!(a.get(key).is_some(), "baseline axis missing `{key}`: {a}");
            }
        }
        assert_eq!(axes[0]["axis"], "accuracy");

        // recommend: shape (sessions are older than the 7-day window → onboarding picks).
        let rec: Value = serde_json::from_str(&c.recommend()).unwrap();
        assert_eq!(rec["baselines_days"], 7);
        assert!(rec.get("session_count").is_some());
        assert_eq!(rec["axes"].as_array().unwrap().len(), 10);
        let picks = rec["recommendations"].as_array().unwrap();
        assert_eq!(picks.len(), 3);
        for p in picks {
            for key in ["drill_id", "title", "axis", "axis_label", "reason", "weight"] {
                assert!(p.get(key).is_some(), "recommendation missing `{key}`: {p}");
            }
        }
        let ids: Vec<&str> = picks.iter().map(|p| p["drill_id"].as_str().unwrap()).collect();
        assert!(ids.contains(&"21_long_range_tap_reset"), "onboarding picks: {ids:?}");

        // Close → closed behaviour again; reopening works.
        c.close();
        assert!(!c.is_open());
        assert_eq!(c.log_session(&sample_session(1)), -1);
        assert!(c.open(":memory:"));
        assert!(c.is_open());
        c.close();
    }

    #[test]
    fn unopenable_path_returns_false_and_stays_closed() {
        let mut c = TelemetryCore::new();
        // A directory that does not exist is not a valid SQLite file path.
        let bad = if cfg!(windows) {
            r"Z:\opentacticallab_no_such_drive\telemetry.db"
        } else {
            "/proc/opentacticallab_no_such_dir/telemetry.db"
        };
        assert!(!c.open(bad), "opening an impossible path fails cleanly");
        assert!(!c.is_open());
        assert_eq!(c.log_session(&sample_session(1)), -1);
    }
}
