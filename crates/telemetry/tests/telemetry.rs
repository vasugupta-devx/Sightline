//! Integration tests for the public `Telemetry` handle (worker thread + SQLite).

use telemetry::{
    BaselinesResponse, RecentResponse, RecommendResponse, ShotsResponse, Telemetry, TelemetryError,
    AXIS_COUNT, DRILL_TITLES,
};

fn session_json(drill_id: &str, title: &str, started: i64, score: u32, acc: f32, axes: [f32; 10]) -> String {
    serde_json::json!({
        "drill_id": drill_id,
        "drill_number": 1,
        "title": title,
        "preset": "tac_fps",
        "started_at_unix_ms": started,
        "duration_ms": 60000,
        "score": score,
        "accuracy": acc,
        "ttk_ms": 412.5,
        "avg_reaction_ms": 310.0,
        "overshoot_bias_deg": 0.4,
        "counter_strafe_deadzone_pct": 72.5,
        "recoil_reset_discipline_pct": 81.0,
        "angle_clearing_score": 66.0,
        "tap_cadence_rpm": 48.0,
        "axis_scores": axes,
        "unknown_extra_field": {"ignored": true}
    })
    .to_string()
}

#[test]
fn open_memory_log_query_recent_order_and_limit() {
    let mut t = Telemetry::new();
    assert!(!t.is_open());
    assert_eq!(t.query_recent(5).unwrap_err(), TelemetryError::Closed);

    t.open(":memory:").unwrap();
    assert!(t.is_open());

    // Empty database: well-formed empty responses.
    let recent: RecentResponse = serde_json::from_str(&t.query_recent(10).unwrap()).unwrap();
    assert!(recent.sessions.is_empty());

    let axes_a = [50.0, 10.0, 20.0, 30.0, 40.0, 60.0, 70.0, 80.0, 90.0, 100.0];
    let axes_b = [60.0; 10];
    let id1 = t.log_session(&session_json("01_static_grid_acquisition", "Static Grid Acquisition", 1_000, 120, 55.5, axes_a)).unwrap();
    assert_eq!(id1, 1);
    let id2 = t.log_session(&session_json("02_micro_flick_head_line", "Micro-Flick Head-Line", 3_000, 240, 71.0, axes_b)).unwrap();
    assert_eq!(id2, 2);
    let id3 = t.log_session(&session_json("03_smooth_linear_tracking", "Smooth Linear Tracking", 2_000, 180, 64.0, axes_b)).unwrap();
    assert_eq!(id3, 3);

    let recent: RecentResponse = serde_json::from_str(&t.query_recent(10).unwrap()).unwrap();
    let ids: Vec<i64> = recent.sessions.iter().map(|s| s.id).collect();
    assert_eq!(ids, vec![2, 3, 1], "newest started_at first");
    let first = &recent.sessions[0];
    assert_eq!(first.drill_id, "02_micro_flick_head_line");
    assert_eq!(first.drill_number, 1);
    assert_eq!(first.title, "Micro-Flick Head-Line");
    assert_eq!(first.preset, "tac_fps");
    assert_eq!(first.started_at_unix_ms, 3_000);
    assert_eq!(first.duration_ms, 60_000);
    assert_eq!(first.score, 240);
    assert!((first.accuracy - 71.0).abs() < 1e-4);
    assert!((first.ttk_ms - 412.5).abs() < 1e-3);
    assert_eq!(first.axis_scores.len(), AXIS_COUNT);
    assert!((first.axis_scores[0] - 60.0).abs() < 1e-4);

    let recent: RecentResponse = serde_json::from_str(&t.query_recent(2).unwrap()).unwrap();
    let ids: Vec<i64> = recent.sessions.iter().map(|s| s.id).collect();
    assert_eq!(ids, vec![2, 3]);
    let recent: RecentResponse = serde_json::from_str(&t.query_recent(1).unwrap()).unwrap();
    assert_eq!(recent.sessions[0].id, 2);
    assert_eq!(recent.sessions[0].axis_scores.len(), AXIS_COUNT);

    // Axis order round-trips in enum order.
    let recent: RecentResponse = serde_json::from_str(&t.query_recent(10).unwrap()).unwrap();
    assert_eq!(recent.sessions[2].axis_scores, axes_a.to_vec());
}

#[test]
fn log_session_validation_and_zero_timestamp_defaults_to_now() {
    let mut t = Telemetry::new();
    t.open(":memory:").unwrap();

    let err = t.log_session("not json").unwrap_err();
    assert!(matches!(err, TelemetryError::Json(_)), "{err:?}");
    let err = t.log_session(r#"{"title":"no id"}"#).unwrap_err();
    assert!(matches!(err, TelemetryError::Invalid(_)), "{err:?}");
    let err = t.log_session(r#"{"drill_id":"   "}"#).unwrap_err();
    assert!(matches!(err, TelemetryError::Invalid(_)), "{err:?}");

    // Nothing was written by the failed calls.
    let recent: RecentResponse = serde_json::from_str(&t.query_recent(10).unwrap()).unwrap();
    assert!(recent.sessions.is_empty());

    // started_at_unix_ms == 0 → now; short axis arrays are zero-padded; unknown fields ignored.
    let before = telemetry::store::now_unix_ms();
    let id = t
        .log_session(r#"{"drill_id":"21_long_range_tap_reset","title":"Long-Range Tap & Reset","axis_scores":[88.0,77.0],"weak_axes":["x"]}"#)
        .unwrap();
    let after = telemetry::store::now_unix_ms();
    assert!(id >= 1);
    let recent: RecentResponse = serde_json::from_str(&t.query_recent(10).unwrap()).unwrap();
    let s = &recent.sessions[0];
    assert!(s.started_at_unix_ms >= before && s.started_at_unix_ms <= after, "{} not in [{before}, {after}]", s.started_at_unix_ms);
    assert_eq!(s.axis_scores.len(), AXIS_COUNT);
    assert!((s.axis_scores[0] - 88.0).abs() < 1e-4);
    assert!((s.axis_scores[1] - 77.0).abs() < 1e-4);
    assert_eq!(s.axis_scores[2], 0.0);
    assert_eq!(s.preset, "");
}

#[test]
fn shots_round_trip_and_cascade_on_session() {
    let mut t = Telemetry::new();
    t.open(":memory:").unwrap();
    let payload = serde_json::json!({
        "drill_id": "21_long_range_tap_reset",
        "title": "Long-Range Tap & Reset",
        "started_at_unix_ms": 10_000,
        "score": 900,
        "axis_scores": [90.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 77.5, 0.0],
        "shots": [
            {"index": 0, "target_id": 4, "hit": true, "headshot": true, "reaction_ms": 420.0, "error_deg": 0.12, "reset_ms": 510.0, "distance_m": 48.5, "moving": false, "on_target": true},
            {"index": 1, "target_id": 5, "hit": false, "headshot": false, "reaction_ms": 380.0, "error_deg": 1.9, "reset_ms": 360.0, "distance_m": 51.0, "moving": true, "on_target": false}
        ]
    })
    .to_string();
    let id = t.log_session(&payload).unwrap();

    let shots: ShotsResponse = serde_json::from_str(&t.query_session_shots(id).unwrap()).unwrap();
    assert_eq!(shots.shots.len(), 2);
    assert_eq!(shots.shots[0].index, 0);
    assert_eq!(shots.shots[0].target_id, 4);
    assert!(shots.shots[0].hit && shots.shots[0].headshot && shots.shots[0].on_target && !shots.shots[0].moving);
    assert!((shots.shots[0].reaction_ms - 420.0).abs() < 1e-3);
    assert!((shots.shots[0].error_deg - 0.12).abs() < 1e-5);
    assert!((shots.shots[0].reset_ms - 510.0).abs() < 1e-3);
    assert!((shots.shots[0].distance_m - 48.5).abs() < 1e-3);
    assert!(!shots.shots[1].hit && shots.shots[1].moving);

    // Counters are derived from the shot list when the caller left them at zero.
    let recent: RecentResponse = serde_json::from_str(&t.query_recent(10).unwrap()).unwrap();
    let s = &recent.sessions[0];
    assert_eq!(s.shots_fired, 2);
    assert_eq!(s.shots_hit, 1);
    assert_eq!(s.heads_hit, 1);

    // Unknown session → empty list, not an error.
    let none: ShotsResponse = serde_json::from_str(&t.query_session_shots(9_999).unwrap()).unwrap();
    assert!(none.shots.is_empty());
}

#[test]
fn baselines_and_recommender_onboarding_then_weakest_three() {
    let mut t = Telemetry::new();
    t.open(":memory:").unwrap();

    // --- No data: onboarding picks.
    let baselines: BaselinesResponse = serde_json::from_str(&t.query_baselines(7).unwrap()).unwrap();
    assert_eq!(baselines.days, 7);
    assert_eq!(baselines.session_count, 0);
    assert_eq!(baselines.axes.len(), AXIS_COUNT);
    assert_eq!(baselines.axes[0].axis, "accuracy");
    assert_eq!(baselines.axes[0].label, "Accuracy");
    assert_eq!(baselines.axes[6].axis, "counter_strafe");
    assert_eq!(baselines.axes[8].axis, "tap_cadence");
    for a in &baselines.axes {
        assert_eq!((a.avg, a.samples), (0.0, 0));
    }

    let rec: RecommendResponse = serde_json::from_str(&t.recommend().unwrap()).unwrap();
    assert_eq!(rec.baselines_days, 7);
    assert_eq!(rec.session_count, 0);
    assert_eq!(rec.axes.len(), AXIS_COUNT);
    let ids: Vec<&str> = rec.recommendations.iter().map(|r| r.drill_id.as_str()).collect();
    assert_eq!(
        ids,
        vec!["01_static_grid_acquisition", "17_velocity_gate_counter_strafe", "21_long_range_tap_reset"]
    );
    for r in &rec.recommendations {
        assert_eq!(r.weight, 1.0);
        assert!(!r.title.is_empty() && !r.reason.is_empty() && !r.axis_label.is_empty());
    }
    assert_eq!(rec.recommendations[1].title, "Velocity-Gate (Counter-Strafe Deadzone Mastery)");

    // --- With data: weakest three axes, ascending, ties broken by fewer samples then enum order.
    let now = telemetry::store::now_unix_ms();
    // accuracy 80, reaction 20, tracking 0 (no sample), precision 55, switching 0, angle 70,
    // counter_strafe 61, recoil_reset 0, tap_cadence 90, movement 0
    let axes = [80.0, 20.0, 0.0, 55.0, 0.0, 70.0, 61.0, 0.0, 90.0, 0.0];
    let mut first = serde_json::from_str::<serde_json::Value>(
        &session_json("20_cold_start_diagnostic_gauntlet", "Cold-Start Diagnostic Gauntlet", now - 1_000, 500, 66.0, axes),
    )
    .unwrap();
    // Mark the five unsampled axes as absent from this session by zeroing them through a second
    // session: unsampled axes stay at 0 samples only if the row is omitted, which log_session
    // always fills, so instead give every axis a sample except "reaction" being lowest.
    first["axis_scores"] = serde_json::json!(axes);
    t.log_session(&first.to_string()).unwrap();

    let rec: RecommendResponse = serde_json::from_str(&t.recommend().unwrap()).unwrap();
    assert_eq!(rec.session_count, 1);
    assert_eq!(rec.recommendations.len(), 3);
    // Scores ascending: the five zero axes tie → enum order picks tracking(2), then switching(4) is
    // after tracking but reaction(1, score 20) is lower than 55+; first three by (score, samples,
    // index): tracking (0), switching (0), recoil_reset (0) — all zero-score axes, enum order.
    let order: Vec<&str> = rec.axes.iter().map(|a| a.axis.as_str()).collect();
    assert_eq!(
        order,
        vec![
            "tracking", "switching", "recoil_reset", "movement", "reaction", "precision",
            "counter_strafe", "angle_clearing", "accuracy", "tap_cadence"
        ],
        "weakest first with enum-order tie-break"
    );
    let rec_ids: Vec<&str> = rec.recommendations.iter().map(|r| r.drill_id.as_str()).collect();
    assert_eq!(rec_ids, vec!["03_smooth_linear_tracking", "05_multi_target_switching", "18_recoil_trace"]);
    for r in &rec.recommendations {
        assert!((r.weight - 1.0).abs() < 1e-6, "zero score → weight {:.3}", r.weight);
    }
    assert!(DRILL_TITLES.iter().any(|(id, title)| *id == "18_recoil_trace" && *title == "Configurable Recoil Trace"));
    assert_eq!(rec.recommendations[2].title, "Configurable Recoil Trace");
    assert_eq!(rec.recommendations[0].axis_label, "Tracking");

    // A weak reaction axis: add a session where reaction is 10 and everything else is 95.
    let axes2 = [95.0, 10.0, 95.0, 95.0, 95.0, 95.0, 95.0, 95.0, 95.0, 95.0];
    t.log_session(&session_json("06_angle_hold_reaction", "Angle-Hold Reaction", now - 500, 300, 70.0, axes2)).unwrap();
    let rec: RecommendResponse = serde_json::from_str(&t.recommend().unwrap()).unwrap();
    assert_eq!(rec.session_count, 2);
    assert_eq!(rec.axes[0].axis, "reaction");
    assert!((rec.axes[0].score - 15.0).abs() < 1e-3, "{}", rec.axes[0].score); // (20 + 10) / 2
    assert_eq!(rec.axes[0].samples, 2);
    assert_eq!(rec.recommendations[0].drill_id, "06_angle_hold_reaction");
    assert_eq!(rec.recommendations[0].axis, "reaction");
    // weight = clamp(1 - 15/100, 0.05, 1) = 0.85
    assert!((rec.recommendations[0].weight - 0.85).abs() < 1e-5, "{}", rec.recommendations[0].weight);
    assert!(rec.recommendations[0].reason.contains("Reaction"));

    // Every recommended drill id must be one of the 21 known drills.
    for r in &rec.recommendations {
        assert!(DRILL_TITLES.iter().any(|(id, _)| *id == r.drill_id), "unknown drill {}", r.drill_id);
    }
}

#[test]
fn baselines_exclude_sessions_older_than_window() {
    let mut t = Telemetry::new();
    t.open(":memory:").unwrap();
    let now = telemetry::store::now_unix_ms();
    let day_ms = 86_400_000i64;
    // A 29-day-old session with accuracy 10 must not pollute the 7-day baseline.
    t.log_session(&session_json("01_static_grid_acquisition", "Static Grid Acquisition", now - 29 * day_ms, 50, 10.0, [10.0; 10]))
        .unwrap();
    t.log_session(&session_json("01_static_grid_acquisition", "Static Grid Acquisition", now - day_ms / 2, 100, 80.0, [80.0; 10]))
        .unwrap();
    let b: BaselinesResponse = serde_json::from_str(&t.query_baselines(7).unwrap()).unwrap();
    assert_eq!(b.session_count, 1);
    assert!((b.axes[0].avg - 80.0).abs() < 1e-3);
    assert_eq!(b.axes[0].samples, 1);
    // The 30-day window sees both.
    let b30: BaselinesResponse = serde_json::from_str(&t.query_baselines(30).unwrap()).unwrap();
    assert_eq!(b30.session_count, 2);
    assert!((b30.axes[0].avg - 45.0).abs() < 1e-3);
    // query_baselines never includes sessions from the future relative to the window start.
    let b1: BaselinesResponse = serde_json::from_str(&t.query_baselines(1).unwrap()).unwrap();
    assert_eq!(b1.session_count, 1);
}

#[test]
fn file_database_persists_across_reopen_and_close_errors() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("nested").join("telemetry.db");
    let path_str = path.to_string_lossy().to_string();

    let mut t = Telemetry::new();
    t.open(&path_str).unwrap();
    assert!(t.is_open());
    let id = t.log_session(&session_json("01_static_grid_acquisition", "Static Grid Acquisition", 5_000, 321, 88.0, [77.0; 10])).unwrap();
    assert_eq!(id, 1);
    t.flush().unwrap();
    // Opening again closes the previous worker cleanly.
    t.open(&path_str).unwrap();
    let recent: RecentResponse = serde_json::from_str(&t.query_recent(5).unwrap()).unwrap();
    assert_eq!(recent.sessions.len(), 1);
    assert_eq!(recent.sessions[0].score, 321);
    assert!(path.exists());

    t.close();
    assert!(!t.is_open());
    assert_eq!(t.flush().unwrap_err(), TelemetryError::Closed);
    assert_eq!(t.query_recent(5).unwrap_err(), TelemetryError::Closed);
    assert_eq!(t.query_baselines(7).unwrap_err(), TelemetryError::Closed);
    assert_eq!(t.recommend().unwrap_err(), TelemetryError::Closed);
    assert_eq!(t.query_session_shots(1).unwrap_err(), TelemetryError::Closed);
    assert_eq!(t.log_session(&session_json("x", "X", 1, 1, 1.0, [0.0; 10])).unwrap_err(), TelemetryError::Closed);

    // Reopen the same file: the row survived the close.
    t.open(&path_str).unwrap();
    let recent: RecentResponse = serde_json::from_str(&t.query_recent(5).unwrap()).unwrap();
    assert_eq!(recent.sessions.len(), 1);
    assert_eq!(recent.sessions[0].started_at_unix_ms, 5_000);
    drop(t); // Drop closes the worker; the temp dir can now be removed (WAL files released).

    let mut bad = Telemetry::new();
    assert!(matches!(bad.open(""), Err(TelemetryError::Invalid(_))));
    assert!(!bad.is_open());
}
