//! Integration tests for the offline sensitivity optimizer.

use sens_ml::model::{feature_pressure, AbState, OptimizeReport, OptimizeRequest, PressureBreakdown};
use sens_ml::{
    cm360_from_sens, default_targets, extract_features, is_shotgun_drill, optimize, optimize_json,
    sens_from_cm360, MlSession, MlShot, MAX_DELTA_PCT, MIN_SHOTS, SHOTGUN_DRILL_NUMBERS,
};

const CS2_YAW: f64 = 0.022;
const VALO_YAW: f64 = 0.07;
const DPI: f64 = 800.0;

fn hit(overshoot: f32, flick: f32, error: f32, headshot: bool) -> MlShot {
    MlShot {
        hit: true,
        headshot,
        reaction_ms: 320.0,
        error_deg: error,
        reset_ms: 180.0,
        distance_m: 12.0,
        moving: false,
        on_target: false,
        overshoot_deg: overshoot,
        flick_deg: flick,
    }
}

fn miss(error: f32) -> MlShot {
    MlShot {
        hit: false,
        headshot: false,
        reaction_ms: 520.0,
        error_deg: error,
        reset_ms: 0.0,
        distance_m: 12.0,
        moving: false,
        on_target: false,
        overshoot_deg: 0.0,
        flick_deg: 0.0,
    }
}

/// Deterministic biased drill: 2 misses then 3 hits with the same overshoot on micro-flicks.
fn biased_session(id: i64, started: i64, overshoot: f32, cm360: f64) -> MlSession {
    let shots = vec![
        miss(1.4),
        miss(1.1),
        hit(overshoot, 2.0, 0.25, false),
        hit(overshoot, 2.0, 0.20, true),
        hit(overshoot, 2.0, 0.30, false),
    ];
    MlSession {
        id,
        drill_number: 21,
        started_at_unix_ms: started,
        duration_ms: 60_000,
        score: 700,
        accuracy: 60.0,
        ttk_ms: 480.0,
        avg_reaction_ms: 320.0,
        overshoot_bias_deg: overshoot,
        recoil_reset_discipline_pct: 82.0,
        counter_strafe_deadzone_pct: 0.0,
        angle_clearing_score: 0.0,
        tap_cadence_rpm: 90.0,
        shots_fired: 5,
        shots_hit: 3,
        heads_hit: 1,
        kills: 3,
        sens_cm360: cm360,
        shots,
    }
}

fn base_request(c0: f64) -> OptimizeRequest {
    let mut req = OptimizeRequest::default();
    req.current_sens = sens_from_cm360(CS2_YAW, c0, DPI);
    req.dpi = DPI;
    req.yaw_deg = CS2_YAW;
    req.game_id = "cs2".into();
    req
}

fn biased_sessions(overshoot: f32, c0: f64) -> Vec<MlSession> {
    (0..3)
        .map(|i| biased_session(i + 1, 1_700_000_000_000 + i * 120_000, overshoot, c0))
        .collect()
}

#[test]
fn cm360_and_sens_round_trip() {
    let c = cm360_from_sens(CS2_YAW, 1.25, DPI);
    assert!((c - 41.5636).abs() < 1e-3, "c = {c}");
    let s = sens_from_cm360(CS2_YAW, c, DPI);
    assert!((s - 1.25).abs() < 1e-9, "s = {s}");
    let v = cm360_from_sens(VALO_YAW, 0.393, DPI);
    assert!((v - 41.5).abs() < 0.2, "v = {v}");
    // Invalid inputs never produce NaN.
    assert_eq!(cm360_from_sens(0.0, 1.0, DPI), 0.0);
    assert_eq!(sens_from_cm360(CS2_YAW, f64::NAN, DPI), 0.0);
    assert_eq!(cm360_from_sens(f64::INFINITY, 1.0, DPI), 0.0);
}

#[test]
fn positive_micro_overshoot_lowers_sensitivity() {
    let c0 = cm360_from_sens(CS2_YAW, 1.25, DPI);
    let req = base_request(c0);
    let mut req = OptimizeRequest { sessions: biased_sessions(0.8, c0), ..req };
    let rep = optimize(&req);
    assert_eq!(rep.status, "ready", "reasoning: {}", rep.reasoning);
    assert!(!rep.capped);
    assert!(rep.delta_pct > 1.0, "delta = {}", rep.delta_pct);
    assert!(rep.delta_pct <= MAX_DELTA_PCT + 1e-9);
    // Higher cm/360 = lower sensitivity value.
    assert!(rep.recommended.cm360 > rep.current.cm360);
    assert!(rep.recommended.sens < rep.current.sens);
    assert!(rep.sens_delta_pct < 0.0);
    assert!(rep.confidence >= 40 && rep.confidence <= 100, "conf = {}", rep.confidence);
    assert!(rep.reasoning.contains("Recommended"), "{}", rep.reasoning);
    assert!(rep.reasoning.contains("overshoot"), "{}", rep.reasoning);
    assert!(rep.headline.contains("confidence"), "{}", rep.headline);

    // VALORANT and CS2 side by side, each with a copy-paste command.
    assert_eq!(rep.outputs.len(), 2);
    let valo = &rep.outputs[0];
    let cs2 = &rep.outputs[1];
    assert_eq!((valo.id.as_str(), cs2.id.as_str()), ("valorant", "cs2"));
    assert!(valo.sens < 1.0 && valo.sens > 0.01);
    assert!(valo.command.starts_with("MouseSensitivity="), "{}", valo.command);
    assert!(cs2.command.starts_with("sensitivity "), "{}", cs2.command);
    assert!(cs2.command.contains("m_yaw 0.022"), "{}", cs2.command);
    assert!(cs2.sens < 1.25, "cs2 sens = {}", cs2.sens);
    assert!((cs2.sens - rep.recommended.sens).abs() < 0.02);
    assert!(cs2.changed && valo.changed);
    assert!(!cs2.at_limit);
    // Both games agree on the same cm/360.
    let valo_cm = cm360_from_sens(VALO_YAW, valo.sens, DPI);
    let cs2_cm = cm360_from_sens(CS2_YAW, cs2.sens, DPI);
    assert!((valo_cm - cs2_cm).abs() < 0.6, "{valo_cm} vs {cs2_cm}");

    // Features echo the evidence.
    let f = &rep.features;
    assert_eq!(f.sessions_used, 3);
    assert_eq!(f.shots_used, 15);
    assert_eq!(f.overshoot_bias_source, "shots");
    assert!((f.micro.mean_overshoot_deg - 0.8).abs() < 1e-6);
    // Weighted count: 3 sessions x 3 signed hits x (0.85^2 + 0.85 + 1.0).
    assert!((f.micro.signed - 9.0 * (0.85 * 0.85 + 0.85 + 1.0) / 3.0).abs() < 1e-9, "signed = {}", f.micro.signed);
    assert_eq!(f.first_shot_accuracy_pct, 0.0);
    assert!((f.micro_corrections_per_hit - 2.0 / 3.0).abs() < 1e-6);
    assert!((f.micro_correction_ratio - 4.0 / 3.0).abs() < 1e-6);
    assert!(f.composite_score > 0.0 && f.composite_score < 100.0);
    assert!(f.error_std_deg.is_finite());
    assert_eq!(f.tracking_lag_ratio, 1.0);
    assert!(rep.reasons.len() >= 4);
    assert!(rep.pressure.feature > 0.0);
    assert_eq!(rep.model, "ridge-ewma-v1");
    assert_eq!(rep.cap_pct, MAX_DELTA_PCT);

    // Determinism.
    let again = optimize(&req);
    assert_eq!(rep, again);
    let _ = &mut req;
}

#[test]
fn negative_micro_overshoot_raises_sensitivity() {
    let c0 = cm360_from_sens(CS2_YAW, 1.25, DPI);
    let req = OptimizeRequest { sessions: biased_sessions(-0.8, c0), ..base_request(c0) };
    let rep = optimize(&req);
    assert_eq!(rep.status, "ready");
    assert!(!rep.capped);
    assert!(rep.delta_pct < -1.0, "delta = {}", rep.delta_pct);
    assert!(rep.recommended.cm360 < rep.current.cm360);
    assert!(rep.recommended.sens > rep.current.sens);
    assert!(rep.sens_delta_pct > 0.0);
    assert!(rep.reasoning.contains("undershoot"), "{}", rep.reasoning);
    let f = &rep.features;
    assert!((f.micro.mean_overshoot_deg + 0.8).abs() < 1e-6);
    assert!(f.micro.undershoot_share > 0.99);
    assert_eq!(f.micro.overshoot_share, 0.0);
}

#[test]
fn bias_direction_is_consistent_across_magnitudes() {
    let c0 = cm360_from_sens(CS2_YAW, 1.25, DPI);
    let mut last = 0.0;
    for m in [0.3_f32, 0.6, 1.0, 2.0, 4.0] {
        let pos = optimize(&OptimizeRequest { sessions: biased_sessions(m, c0), ..base_request(c0) });
        let neg = optimize(&OptimizeRequest { sessions: biased_sessions(-m, c0), ..base_request(c0) });
        assert!(pos.delta_pct > 0.0, "m={m} pos delta={}", pos.delta_pct);
        assert!(neg.delta_pct < 0.0, "m={m} neg delta={}", neg.delta_pct);
        assert!((pos.delta_pct + neg.delta_pct).abs() < 1e-9, "mirror symmetry m={m}");
        assert!(pos.delta_pct >= last - 1e-9, "monotone m={m}");
        assert!(pos.delta_pct <= MAX_DELTA_PCT + 1e-9);
        last = pos.delta_pct;
    }
}

#[test]
fn buckets_split_on_flick_distance_and_wide_flicks_are_detected() {
    // 5 hits with a 22 deg flick (wide bucket) and +1.5 deg overshoot, plus a 9 deg mid flick.
    let make = |id: i64, start: i64| {
        let mut shots = Vec::new();
        for _ in 0..3 {
            shots.push(hit(1.5, 22.0, 0.4, false));
        }
        for _ in 0..3 {
            shots.push(hit(-0.4, 9.0, 0.3, true));
        }
        MlSession {
            id,
            started_at_unix_ms: start,
            shots_fired: shots.len() as u32,
            shots_hit: shots.len() as u32,
            avg_reaction_ms: 300.0,
            ttk_ms: 420.0,
            accuracy: 100.0,
            shots,
            ..MlSession::default()
        }
    };
    let sessions: Vec<MlSession> = (0..3).map(|i| make(i + 1, 1000 + i * 10)).collect();
    let f = extract_features(&sessions, 12);
    let wsum = 3.0 * (0.85 * 0.85 + 0.85 + 1.0);
    assert!((f.wide.mean_overshoot_deg - 1.5).abs() < 1e-6);
    assert!((f.wide.signed - wsum).abs() < 1e-9, "wide signed = {}", f.wide.signed);
    assert!(f.wide.hit_rate_pct == 100.0);
    assert!((f.mid.mean_overshoot_deg + 0.4).abs() < 1e-6);
    assert!((f.mid.signed - wsum).abs() < 1e-9, "mid signed = {}", f.mid.signed);
    assert_eq!(f.micro.signed, 0.0);
    // Micro bucket with flick 1.0 goes to micro.
    let micro_only: Vec<MlSession> = (0..3)
        .map(|i| MlSession {
            id: i + 1,
            started_at_unix_ms: 1000 + i,
            shots: vec![hit(0.2, 1.0, 0.1, true); 4],
            ..MlSession::default()
        })
        .collect();
    let fm = extract_features(&micro_only, 12);
    assert!((fm.micro.shots - 4.0 * wsum / 3.0).abs() < 1e-9, "micro shots = {}", fm.micro.shots);
    assert_eq!(fm.mid.shots, 0.0);
    assert_eq!(fm.wide.shots, 0.0);
    // Middle of the mid band and the exact wide lower bound.
    assert_eq!(sens_ml::features::bucket_for(0.0), sens_ml::features::Bucket::Micro);
    assert_eq!(sens_ml::features::bucket_for(2.999), sens_ml::features::Bucket::Micro);
    assert_eq!(sens_ml::features::bucket_for(3.0), sens_ml::features::Bucket::Mid);
    assert_eq!(sens_ml::features::bucket_for(15.0), sens_ml::features::Bucket::Mid);
    assert_eq!(sens_ml::features::bucket_for(15.001), sens_ml::features::Bucket::Wide);
}

#[test]
fn cap_enforced_when_signals_stack() {
    let c0 = cm360_from_sens(CS2_YAW, 1.25, DPI);
    let sessions = biased_sessions(0.8, c0);
    let mut req = OptimizeRequest {
        sessions: sessions.clone(),
        ab: Some(AbState {
            candidate_cm360: c0 * 1.1,
            candidate_sens: sens_from_cm360(CS2_YAW, c0 * 1.1, DPI),
            wins_candidate: 6,
            wins_current: 0,
            ties: 0,
            round: 6,
        }),
        ..base_request(c0)
    };
    let rep = optimize(&req);
    assert!(rep.capped, "raw = {} delta = {}", rep.raw_delta_pct, rep.delta_pct);
    assert!((rep.delta_pct - MAX_DELTA_PCT).abs() < 1e-9, "delta = {}", rep.delta_pct);
    assert!(rep.raw_delta_pct > MAX_DELTA_PCT);
    assert!((rep.recommended.cm360 - c0 * 1.12).abs() < 1e-9);
    assert!(rep.reasons.iter().any(|r| r.contains("capped")), "{:?}", rep.reasons);
    let ab = rep.ab.as_ref().expect("ab report");
    assert!(ab.active);
    assert!((ab.p_candidate_better - 7.0 / 8.0).abs() < 1e-12);
    assert!((ab.pressure - 1.0).abs() < 1e-12);
    assert!((ab.weight - 0.8).abs() < 1e-12);

    // Mirror: negative overshoot + candidate preferred at lower cm/360 → capped at -12 %.
    req.sessions = biased_sessions(-0.8, c0);
    req.ab = Some(AbState {
        candidate_cm360: c0 * 0.9,
        candidate_sens: sens_from_cm360(CS2_YAW, c0 * 0.9, DPI),
        wins_candidate: 6,
        wins_current: 0,
        ties: 0,
        round: 6,
    });
    let rep = optimize(&req);
    assert!(rep.capped);
    assert!((rep.delta_pct + MAX_DELTA_PCT).abs() < 1e-9, "delta = {}", rep.delta_pct);
    assert!(rep.raw_delta_pct < -MAX_DELTA_PCT);
    assert!((rep.recommended.cm360 - c0 * 0.88).abs() < 1e-9);
}

#[test]
fn regression_signal_uses_sensitivity_tagged_sessions() {
    let c0 = cm360_from_sens(CS2_YAW, 1.25, DPI);
    let mk = |id: i64, start: i64, cm: f64, hits: usize| {
        let mut shots: Vec<MlShot> = (0..hits).map(|_| hit(0.0, 2.0, 0.2, false)).collect();
        while shots.len() < 10 {
            shots.push(miss(0.0));
        }
        MlSession {
            id,
            drill_number: 21,
            started_at_unix_ms: start,
            duration_ms: 60_000,
            score: 500,
            accuracy: hits as f32 * 10.0,
            ttk_ms: 450.0,
            avg_reaction_ms: 320.0,
            recoil_reset_discipline_pct: 75.0,
            shots_fired: 10,
            shots_hit: hits as u32,
            kills: hits as u32,
            sens_cm360: cm,
            shots,
            ..MlSession::default()
        }
    };
    // Score improves as cm/360 rises: 35 → 52 cm/360 with 2, 4, 6, 8 hits.
    let sessions = vec![
        mk(1, 1000, 35.0, 2),
        mk(2, 2000, 40.0, 4),
        mk(3, 3000, 46.0, 6),
        mk(4, 4000, 52.0, 8),
    ];
    let req = OptimizeRequest { sessions, ..base_request(c0) };
    let rep = optimize(&req);
    assert_eq!(rep.status, "ready");
    let p = &rep.pressure;
    assert_eq!(p.regression_sessions, 4);
    assert!(p.regression > 0.0, "regression = {}", p.regression);
    assert!((p.regression_weight - 0.15).abs() < 1e-9, "weight = {}", p.regression_weight);
    assert!(p.regression_slope > 0.0, "slope = {}", p.regression_slope);
    assert!(rep.delta_pct > 0.0, "delta = {}", rep.delta_pct);
    assert!(!rep.capped);
    assert!(rep.reasons.iter().any(|r| r.contains("Sensitivity regression")), "{:?}", rep.reasons);
    assert!(rep.history.iter().all(|h| h.recorded_sens));
    assert_eq!(rep.history.len(), 4);
    assert_eq!(rep.history[0].cm360, 35.0);
    assert!(rep.history[3].composite > rep.history[0].composite);

    // Without the sensitivity tags the regression must stay inactive.
    let untagged: Vec<MlSession> = (0..4)
        .map(|i| MlSession { sens_cm360: 0.0, ..mk(i + 1, 1000 + i * 1000, 40.0, 2 + (i as usize) * 2) })
        .collect();
    let rep2 = optimize(&OptimizeRequest { sessions: untagged, ..base_request(c0) });
    assert_eq!(rep2.pressure.regression_sessions, 0);
    assert_eq!(rep2.pressure.regression_weight, 0.0);
    assert_eq!(rep2.pressure.regression, 0.0);
    assert!(rep2.history.iter().all(|h| !h.recorded_sens));
    assert!((rep2.history[0].cm360 - c0).abs() < 1e-3);

    // A single tagged session is not enough for a fit.
    let one = vec![mk(1, 1000, 35.0, 8), mk(2, 2000, 40.0, 4), mk(3, 3000, 46.0, 2), mk(4, 4000, 0.0, 5)];
    let rep3 = optimize(&OptimizeRequest { sessions: one, ..base_request(c0) });
    assert_eq!(rep3.pressure.regression_sessions, 0);
}

#[test]
fn tracking_lag_pushes_towards_higher_sensitivity() {
    let c0 = cm360_from_sens(CS2_YAW, 1.25, DPI);
    let make = |id: i64, start: i64| {
        let mut shots = Vec::new();
        // 4 static hits and 4 moving misses per session.
        for _ in 0..4 {
            shots.push(hit(0.0, 2.0, 0.2, false));
        }
        for _ in 0..4 {
            shots.push(MlShot { moving: true, flick_deg: 2.0, ..miss(2.0) });
        }
        MlSession {
            id,
            started_at_unix_ms: start,
            shots_fired: 8,
            shots_hit: 4,
            avg_reaction_ms: 320.0,
            ttk_ms: 460.0,
            shots,
            ..MlSession::default()
        }
    };
    let sessions: Vec<MlSession> = (0..3).map(|i| make(i + 1, 1000 + i * 1000)).collect();
    let f = extract_features(&sessions, 12);
    assert!((f.tracking_lag_ratio - 4.0).abs() < 1e-9, "ratio = {}", f.tracking_lag_ratio);
    assert_eq!(f.overshoot_bias_source, "none");
    let rep = optimize(&OptimizeRequest { sessions, ..base_request(c0) });
    assert_eq!(rep.status, "ready");
    assert!(rep.pressure.feature < 0.0);
    assert!(rep.delta_pct < 0.0, "delta = {}", rep.delta_pct);
    assert!(rep.recommended.sens > rep.current.sens);
    assert!(rep.reasons.iter().any(|r| r.contains("Tracking")), "{:?}", rep.reasons);
}

#[test]
fn session_level_fallback_bias_is_used_when_shots_have_none() {
    let c0 = cm360_from_sens(CS2_YAW, 1.25, DPI);
    let sessions: Vec<MlSession> = (0..3)
        .map(|i| MlSession {
            id: i + 1,
            started_at_unix_ms: 1000 + i * 1000,
            drill_number: 3,
            shots_fired: 5,
            shots_hit: 5,
            avg_reaction_ms: 300.0,
            ttk_ms: 400.0,
            accuracy: 100.0,
            overshoot_bias_deg: 0.9,
            shots: vec![hit(0.0, 2.0, 0.2, false); 5],
            ..MlSession::default()
        })
        .collect();
    let rep = optimize(&OptimizeRequest { sessions, ..base_request(c0) });
    assert_eq!(rep.status, "ready");
    assert_eq!(rep.features.overshoot_bias_source, "session");
    assert!(rep.features.overshoot_bias_deg > 0.0);
    assert!(rep.pressure.feature > 0.0);
    assert!(rep.delta_pct > 0.0, "delta = {}", rep.delta_pct);
    assert!(rep.reasons.iter().any(|r| r.contains("session-level")), "{:?}", rep.reasons);
}

#[test]
fn balanced_evidence_outside_deadband_holds() {
    let c0 = cm360_from_sens(CS2_YAW, 1.25, DPI);
    // Equal overshoot and undershoot hits cancel out.
    let sessions: Vec<MlSession> = (0..3)
        .map(|i| MlSession {
            id: i + 1,
            started_at_unix_ms: 1000 + i * 1000,
            shots: vec![
                hit(0.8, 2.0, 0.25, false),
                hit(0.8, 2.0, 0.25, false),
                hit(-0.8, 2.0, 0.25, false),
                hit(-0.8, 2.0, 0.25, false),
            ],
            ..MlSession::default()
        })
        .collect();
    let rep = optimize(&OptimizeRequest { sessions, ..base_request(c0) });
    assert_eq!(rep.status, "ready");
    assert_eq!(rep.pressure.feature, 0.0);
    assert_eq!(rep.delta_pct, 0.0);
    assert!(!rep.capped);
    assert_eq!(rep.recommended.cm360, rep.current.cm360);
    assert!(rep.headline.starts_with("Hold"), "{}", rep.headline);
    assert!(rep.outputs.iter().all(|o| !o.changed && o.sens == o.sens_current));
}

#[test]
fn collecting_until_enough_sessions_and_shots() {
    let c0 = cm360_from_sens(CS2_YAW, 1.25, DPI);
    // No sessions.
    let rep0 = optimize(&base_request(c0));
    assert_eq!(rep0.status, "collecting");
    assert_eq!(rep0.drills_needed, 3);
    assert_eq!(rep0.sessions_used, 0);
    assert_eq!(rep0.delta_pct, 0.0);
    assert_eq!(rep0.recommended.cm360, rep0.current.cm360);
    assert_eq!(rep0.outputs.len(), 2);
    assert!(rep0.headline.contains("Collecting"), "{}", rep0.headline);
    assert!(rep0.reasoning.contains("3 more"), "{}", rep0.reasoning);

    // 2 sessions with plenty of shots.
    let mut two: Vec<MlSession> = (0..2).map(|i| biased_session(i + 1, 1000 + i * 1000, 0.8, 0.0)).collect();
    for s in &mut two {
        s.shots = vec![hit(0.8, 2.0, 0.25, false); 10];
        s.shots_fired = 10;
        s.shots_hit = 10;
    }
    let rep1 = optimize(&OptimizeRequest { sessions: two, ..base_request(c0) });
    assert_eq!(rep1.status, "collecting");
    assert_eq!(rep1.drills_needed, 1);
    assert_eq!(rep1.delta_pct, 0.0);
    assert!(!rep1.capped);
    assert_eq!(rep1.raw_delta_pct, 0.0);

    // 3 sessions but only 3 shots total: still collecting.
    let three_tiny: Vec<MlSession> = (0..3)
        .map(|i| MlSession { id: i + 1, started_at_unix_ms: 1000 + i, shots: vec![hit(0.8, 2.0, 0.25, false)], shots_fired: 1, shots_hit: 1, ..MlSession::default() })
        .collect();
    let rep2 = optimize(&OptimizeRequest { sessions: three_tiny, ..base_request(c0) });
    assert_eq!(rep2.status, "collecting");
    assert_eq!(rep2.sessions_used, 3);
    assert_eq!(rep2.shots_used, 3);
    assert!(rep2.shots_used < MIN_SHOTS);
    assert_eq!(rep2.drills_needed, 0);
    assert_eq!(rep2.delta_pct, 0.0);
    assert!(rep2.reasoning.contains("Collecting"), "{}", rep2.reasoning);
}

#[test]
fn tiny_and_broken_datasets_never_panic() {
    let c0 = cm360_from_sens(CS2_YAW, 1.25, DPI);

    // A single shot.
    let one = vec![MlSession { id: 1, shots: vec![hit(0.5, 2.0, 0.2, true)], shots_fired: 1, shots_hit: 1, ..MlSession::default() }];
    let rep = optimize(&OptimizeRequest { sessions: one, ..base_request(c0) });
    assert_eq!(rep.status, "collecting");
    assert!(rep.delta_pct.is_finite());

    // Sessions that claim shots but carry an empty vector.
    let empty = vec![MlSession { id: 1, shots_fired: 20, shots_hit: 10, ..MlSession::default() }; 4];
    let rep = optimize(&OptimizeRequest { sessions: empty, ..base_request(c0) });
    assert_eq!(rep.status, "collecting");

    // NaN / infinity everywhere.
    let nan_session = MlSession {
        id: 7,
        drill_number: 1,
        started_at_unix_ms: 5,
        duration_ms: 0,
        score: 0,
        accuracy: f32::NAN,
        ttk_ms: f32::INFINITY,
        avg_reaction_ms: f32::NAN,
        overshoot_bias_deg: f32::NAN,
        recoil_reset_discipline_pct: f32::NAN,
        counter_strafe_deadzone_pct: f32::NAN,
        angle_clearing_score: f32::NAN,
        tap_cadence_rpm: f32::NAN,
        shots_fired: 0,
        shots_hit: 0,
        heads_hit: 0,
        kills: 0,
        sens_cm360: f64::NAN,
        shots: Vec::new(),
    };
    let mut weird = vec![nan_session; 5];
    weird.push(MlSession {
        id: 8,
        started_at_unix_ms: 10,
        shots: vec![MlShot { hit: true, headshot: true, reaction_ms: f32::NAN, error_deg: f32::NAN, reset_ms: f32::NAN, distance_m: f32::NAN, moving: true, on_target: true, overshoot_deg: f32::NAN, flick_deg: f32::NAN }; 8],
        ..MlSession::default()
    });
    let mut req = base_request(c0);
    req.sessions = weird;
    req.current_sens = f64::NAN;
    req.dpi = f64::NAN;
    req.yaw_deg = -1.0;
    req.window_sessions = usize::MAX;
    req.history_limit = 0;
    let rep = optimize(&req);
    assert!(rep.delta_pct.is_finite() && rep.delta_pct == 0.0);
    assert!(rep.confidence <= 100);
    assert!(rep.recommended.cm360.is_finite() && rep.recommended.cm360 > 0.0);
    assert!(rep.recommended.sens.is_finite());
    assert!(rep.features.composite_score.is_finite());
    assert!(rep.features.error_std_deg.is_finite());
    assert!(rep.features.tracking_lag_ratio.is_finite());
    assert!(rep.curve.iter().all(|p| p.score.is_finite() && p.cm360.is_finite()));
    assert!(rep.history.iter().all(|h| h.cm360.is_finite() && h.sens.is_finite()));
    assert!(serde_json::to_string(&rep).is_ok());

    // Zeros and negatives.
    let mut req = base_request(c0);
    req.current_sens = 0.0;
    req.dpi = -5.0;
    req.yaw_deg = 0.0;
    req.cm360_override = -10.0;
    req.ads_mult = 0.0;
    req.targets = vec![sens_ml::GameTarget { id: "broken".into(), label: "Broken".into(), yaw_deg: 0.0, sens_min: 0.0, sens_max: 0.0, command_template: String::new() }];
    let rep = optimize(&req);
    assert!(rep.recommended.cm360.is_finite() && rep.recommended.cm360 > 0.0);
    assert!(rep.outputs.is_empty(), "invalid target yaw is dropped");

    // Bad JSON never panics.
    for bad in ["", "{", "not json", "{\"current_sens\": \"fast\"}", "null", "42"] {
        let out = optimize_json(bad);
        let v: serde_json::Value = serde_json::from_str(&out).expect("valid json output");
        assert_eq!(v["status"], "error", "input {:?} → {}", bad, out);
    }

    // Partial JSON uses defaults.
    let out = optimize_json("{}");
    let v: serde_json::Value = serde_json::from_str(&out).expect("valid json output");
    assert_eq!(v["status"], "collecting");
    assert_eq!(v["model"], "ridge-ewma-v1");
}

#[test]
fn json_round_trip_and_shape() {
    let c0 = cm360_from_sens(CS2_YAW, 1.25, DPI);
    let req = OptimizeRequest { sessions: biased_sessions(0.8, c0), ..base_request(c0) };
    let rep = optimize(&req);
    let s = serde_json::to_string(&rep).expect("serialize");
    let back: OptimizeReport = serde_json::from_str(&s).expect("deserialize");
    // The bundled serde_json formatter can be off by 1 ULP on some doubles, so compare the
    // re-serialised documents with a tight numeric tolerance instead of bit equality.
    let va: serde_json::Value = serde_json::from_str(&s).unwrap();
    let vb: serde_json::Value = serde_json::from_str(&serde_json::to_string(&back).unwrap()).unwrap();
    fn approx(a: &serde_json::Value, b: &serde_json::Value) -> bool {
        match (a, b) {
            (serde_json::Value::Number(x), serde_json::Value::Number(y)) => {
                let (x, y) = (x.as_f64().unwrap(), y.as_f64().unwrap());
                (x - y).abs() <= 1e-11 * x.abs().max(y.abs()).max(1.0)
            }
            (serde_json::Value::Array(x), serde_json::Value::Array(y)) => x.len() == y.len() && x.iter().zip(y).all(|(p, q)| approx(p, q)),
            (serde_json::Value::Object(x), serde_json::Value::Object(y)) => x.len() == y.len() && x.iter().all(|(k, v)| y.get(k).map(|w| approx(v, w)).unwrap_or(false)),
            _ => a == b,
        }
    }
    assert!(approx(&va, &vb), "round-trip mismatch");
    assert_eq!(rep.status, back.status);
    assert_eq!(rep.status, "ready");
    assert!(rep.delta_pct > 0.0 && rep.outputs.len() == 2 && rep.headline == back.headline);
    assert_eq!(rep.reasons, back.reasons);
    assert_eq!(rep.history.len(), back.history.len());

    // Curve: 25 points spanning ±18 % of the current cm/360, peaking at the recommendation.
    assert_eq!(rep.curve.len(), 25);
    assert!((rep.curve[0].delta_pct + 18.0).abs() < 1e-9);
    assert!((rep.curve[24].delta_pct - 18.0).abs() < 1e-9);
    assert!((rep.curve[0].cm360 - c0 * 0.82).abs() < 1e-9);
    assert!((rep.curve[0].sens - 1.25 / 0.82).abs() < 1e-3);
    let peak = rep.curve.iter().max_by(|a, b| a.score.partial_cmp(&b.score).unwrap()).unwrap();
    assert!((peak.cm360 - rep.recommended.cm360).abs() <= c0 * 0.36 / 24.0 + 1e-9);
    assert!(rep.curve.iter().all(|p| p.score >= 0.0 && p.score <= 100.0));
    assert!(rep.curve.iter().all(|p| (p.sens - sens_from_cm360(CS2_YAW, p.cm360, DPI)).abs() < 1e-4));

    // Histogram: 12 bins of 0.5° from -3° to +3°, sum of bins == samples == signed hits in window.
    let h = &rep.histogram;
    assert_eq!(h.bins.len(), 12);
    assert_eq!(h.lo_deg, -3.0);
    assert_eq!(h.hi_deg, 3.0);
    assert_eq!(h.bin_deg, 0.5);
    assert_eq!(h.samples, 9);
    assert_eq!(h.bins.iter().sum::<u32>(), h.samples);
    assert_eq!(h.over, 9);
    assert_eq!(h.under, 0);
    assert_eq!(h.centred, 0);
    assert!((h.mean_deg - 0.8).abs() < 1e-6);
    // 0.8° falls in bin index floor((0.8 + 3.0) / 0.5) = 7.
    assert_eq!(h.bins[7], 9);

    // History: every session is reported in chronological order with its sensitivity value.
    let hist = &rep.history;
    assert_eq!(hist.len(), 3);
    assert_eq!(hist[0].session_id, 1);
    assert!(hist.windows(2).all(|w| w[0].started_at_unix_ms <= w[1].started_at_unix_ms));
    assert!(hist.iter().all(|p| p.recorded_sens && p.drill_number == 21 && p.score == 700));
    // History limit keeps the newest sessions.
    let limited = optimize(&OptimizeRequest { history_limit: 2, sessions: biased_sessions(0.8, c0), ..base_request(c0) });
    assert_eq!(limited.history.len(), 2);
    assert_eq!(limited.history[0].session_id, 2);
    assert_eq!(limited.history[1].session_id, 3);
}

#[test]
fn model_window_uses_most_recent_sessions() {
    let c0 = cm360_from_sens(CS2_YAW, 1.25, DPI);
    // Old sessions overshoot badly, the newest three are clean and centred: the bias must vanish.
    let mut sessions: Vec<MlSession> = (0..4).map(|i| biased_session(i + 1, 1000 + i * 1000, 1.5, 0.0)).collect();
    for i in 0..3 {
        sessions.push(MlSession {
            id: 10 + i,
            started_at_unix_ms: 9000 + i * 1000,
            shots: vec![hit(0.0, 2.0, 0.15, true); 5],
            shots_fired: 5,
            shots_hit: 5,
            avg_reaction_ms: 300.0,
            ttk_ms: 400.0,
            accuracy: 100.0,
            ..MlSession::default()
        });
    }
    let rep = optimize(&OptimizeRequest { window_sessions: 3, sessions, ..base_request(c0) });
    assert_eq!(rep.sessions_used, 3);
    assert_eq!(rep.sessions_available, 7);
    assert_eq!(rep.features.overshoot_bias_source, "none");
    assert_eq!(rep.pressure.feature, 0.0);
    assert_eq!(rep.delta_pct, 0.0);
    // While a wide window sees the old overshoot.
    let wide = optimize(&OptimizeRequest { window_sessions: 12, sessions: biased_sessions(1.0, c0), ..base_request(c0) });
    assert_eq!(wide.sessions_used, 3);
}

#[test]
fn ab_state_posterior_math() {
    let empty = AbState::default().report();
    assert_eq!(empty.p_candidate_better, 0.5);
    assert_eq!(empty.comparisons, 0.0);
    assert!(!empty.active);
    assert_eq!(empty.pressure, 0.0);
    assert_eq!(empty.weight, 0.0);

    let two = AbState { wins_candidate: 2, wins_current: 0, ..AbState::default() }.report();
    assert!(!two.active, "2 comparisons are not enough");
    assert_eq!(two.pressure, 0.0);
    assert_eq!(two.weight, 0.0);
    assert!((two.p_candidate_better - 0.75).abs() < 1e-12);

    let three = AbState { wins_candidate: 3, wins_current: 0, ..AbState::default() }.report();
    assert!(three.active);
    assert!((three.p_candidate_better - 4.0 / 5.0).abs() < 1e-12);
    assert!((three.pressure - 0.9).abs() < 1e-12);
    assert!((three.weight - 0.4).abs() < 1e-12);

    let ties = AbState { wins_candidate: 0, wins_current: 0, ties: 3, ..AbState::default() }.report();
    assert!(ties.active);
    assert!((ties.comparisons - 3.0).abs() < 1e-12);
    assert!((ties.p_candidate_better - 0.5).abs() < 1e-12);
    assert_eq!(ties.pressure, 0.0);
    assert!((ties.weight - 0.4).abs() < 1e-12);

    let losing = AbState { wins_candidate: 0, wins_current: 8, ..AbState::default() }.report();
    assert!(losing.active);
    assert!(losing.p_candidate_better < 0.15);
    assert!((losing.pressure + 1.0).abs() < 0.01);
    assert!((losing.weight - 0.8).abs() < 1e-12);

    // A/B pressure moves the recommendation toward the preferred sensitivity.
    let c0 = cm360_from_sens(CS2_YAW, 1.25, DPI);
    let sessions: Vec<MlSession> = (0..3)
        .map(|i| MlSession { id: i + 1, started_at_unix_ms: 1000 + i, shots: vec![hit(0.0, 2.0, 0.2, false); 5], shots_fired: 5, shots_hit: 5, ..MlSession::default() })
        .collect();
    let run = |cand_mult: f64, wins_cand: u32, wins_cur: u32| {
        optimize(&OptimizeRequest {
            sessions: sessions.clone(),
            ab: Some(AbState { candidate_cm360: c0 * cand_mult, candidate_sens: 0.0, wins_candidate: wins_cand, wins_current: wins_cur, ties: 0, round: wins_cand + wins_cur }),
            ..base_request(c0)
        })
    };
    // Higher candidate wins → move up (lower sens).
    let hi_wins = run(1.05, 5, 0);
    assert_eq!(hi_wins.pressure.ab_weight, 0.8);
    assert_eq!(hi_wins.pressure.ab, 1.0);
    assert!(hi_wins.delta_pct > 0.0);
    assert!(hi_wins.reasons.iter().any(|r| r.contains("Blind A/B")), "{:?}", hi_wins.reasons);
    // Higher candidate loses → move down (higher sens), exact mirror.
    let hi_loses = run(1.05, 0, 5);
    assert_eq!(hi_loses.pressure.ab, -1.0);
    assert!(hi_loses.delta_pct < 0.0);
    assert!((hi_wins.delta_pct + hi_loses.delta_pct).abs() < 1e-9);
    // Lower candidate wins → move down (higher sens).
    let lo_wins = run(0.95, 5, 0);
    assert_eq!(lo_wins.pressure.ab, -1.0);
    assert!(lo_wins.delta_pct < 0.0);
    assert!((lo_wins.delta_pct - hi_loses.delta_pct).abs() < 1e-9);
    // Lower candidate loses → stay high.
    let lo_loses = run(0.95, 0, 5);
    assert_eq!(lo_loses.pressure.ab, 1.0);
    assert!(lo_loses.delta_pct > 0.0);
    // The A/B report still exposes the raw posterior (+ = candidate better).
    assert!(lo_wins.ab.as_ref().unwrap().p_candidate_better > 0.8);
    assert!(hi_loses.ab.as_ref().unwrap().p_candidate_better < 0.2);
    // Fewer than 3 comparisons carry no pressure.
    let early = run(1.05, 1, 0);
    assert_eq!(early.pressure.ab_weight, 0.0);
    assert_eq!(early.pressure.ab, 0.0);
    assert_eq!(early.delta_pct, 0.0);
}

#[test]
fn custom_targets_and_limits_are_respected() {
    let c0 = cm360_from_sens(CS2_YAW, 1.25, DPI);
    let mut req = base_request(c0);
    req.sessions = biased_sessions(2.0, c0);
    req.ads_mult = 0.85;
    let mut targets = default_targets();
    // Tiny max clamps the CS2 output and flags it as at the limit.
    for t in &mut targets {
        if t.id == "cs2" {
            t.sens_max = 1.0;
        }
    }
    req.targets = targets;
    let rep = optimize(&req);
    let cs2 = rep.outputs.iter().find(|o| o.id == "cs2").unwrap();
    assert_eq!(cs2.sens, 1.0);
    assert!(cs2.at_limit);
    assert!(cs2.sens_exact <= 1.0 + 1e-12);
    assert!(cs2.sens_exact >= 0.1);
    assert!(cs2.command.contains("zoom_sensitivity_ratio_mouse 0.85"), "{}", cs2.command);

    // Empty template falls back to the built-in one.
    let mut req = base_request(c0);
    req.sessions = biased_sessions(0.8, c0);
    req.targets = vec![sens_ml::GameTarget { id: "cs2".into(), label: "CS2".into(), yaw_deg: CS2_YAW, sens_min: 0.1, sens_max: 10.0, command_template: String::new() }];
    let rep = optimize(&req);
    assert_eq!(rep.outputs.len(), 1);
    assert!(rep.outputs[0].command.starts_with("sensitivity "));
}

#[test]
fn feature_pressure_is_bounded_and_odd() {
    let mut f = sens_ml::Features::default();
    assert_eq!(feature_pressure(&f), 0.0);
    f.micro.signed = 10.0;
    f.micro.mean_overshoot_deg = 100.0;
    f.micro.hit_rate_pct = 100.0;
    let hi = feature_pressure(&f);
    assert!((0.0..=1.0).contains(&hi), "hi = {hi}");
    f.micro.mean_overshoot_deg = -100.0;
    let lo = feature_pressure(&f);
    assert!((-1.0..=0.0).contains(&lo), "lo = {lo}");
    assert!((hi + lo).abs() < 1e-12);
}

#[test]
fn request_accepts_partial_json_with_float_ints() {
    // GDScript JSON.stringify sends whole numbers as floats sometimes; serde defaults must cope.
    let json = r#"{"current_sens": 1.25, "dpi": 800.0, "game_id": "cs2", "yaw_deg": 0.022}"#;
    let req: OptimizeRequest = serde_json::from_str(json).expect("parse");
    assert_eq!(req.window_sessions, 12);
    assert_eq!(req.history_limit, 40);
    assert!(req.targets.is_empty());
    let rep = optimize(&req);
    assert_eq!(rep.status, "collecting");
    let _: PressureBreakdown = rep.pressure.clone();
}


#[test]
fn shotgun_drills_are_excluded_from_the_sensitivity_model() {
    assert_eq!(SHOTGUN_DRILL_NUMBERS, [29, 30, 31, 32]);
    assert!(is_shotgun_drill(29) && is_shotgun_drill(30) && is_shotgun_drill(31) && is_shotgun_drill(32));
    assert!(!is_shotgun_drill(1) && !is_shotgun_drill(21) && !is_shotgun_drill(28));
    let c0 = cm360_from_sens(CS2_YAW, 1.25, DPI);

    // Baseline: three clean rifle sessions.
    let rifle = biased_sessions(0.6, c0);
    let base = optimize(&OptimizeRequest { sessions: rifle.clone(), ..base_request(c0) });
    assert_eq!(base.status, "ready", "reasoning: {}", base.reasoning);
    assert_eq!(base.sessions_used, 3);
    assert_eq!(base.features.shotgun_sessions_excluded, 0);
    assert_eq!(base.features.shotgun_shots_excluded, 0);

    // The same rifle sessions plus shotgun-drill sessions (#29-#32) whose pellet-cone noise
    // would otherwise dominate the overshoot / flick statistics: 40 shots each, wild values,
    // a different sensitivity tag and far more recent than the rifle sessions.
    let mut mixed = rifle.clone();
    for (i, drill) in SHOTGUN_DRILL_NUMBERS.iter().enumerate() {
        let noisy: Vec<MlShot> = (0..40)
            .map(|j| {
                let v = if j % 2 == 0 { 2.8 } else { -2.6 };
                hit(v, 18.0, 4.5, j % 3 == 0)
            })
            .collect();
        mixed.push(MlSession {
            id: 100 + i as i64,
            drill_number: *drill,
            started_at_unix_ms: 1_700_100_000_000 + i as i64 * 60_000,
            duration_ms: 60_000,
            score: 500,
            accuracy: 90.0,
            ttk_ms: 900.0,
            avg_reaction_ms: 700.0,
            overshoot_bias_deg: 2.7,
            recoil_reset_discipline_pct: 40.0,
            counter_strafe_deadzone_pct: 0.0,
            angle_clearing_score: 0.0,
            tap_cadence_rpm: 60.0,
            shots_fired: 40,
            shots_hit: 40,
            heads_hit: 14,
            kills: 3,
            sens_cm360: c0 * 1.3,
            shots: noisy,
        });
    }
    assert_eq!(mixed.len(), 7);
    let with_shotgun = optimize(&OptimizeRequest { sessions: mixed.clone(), ..base_request(c0) });

    // The recommendation and every model input are identical to the rifle-only run.
    assert_eq!(with_shotgun.status, base.status);
    assert_eq!(with_shotgun.delta_pct, base.delta_pct);
    assert_eq!(with_shotgun.raw_delta_pct, base.raw_delta_pct);
    assert_eq!(with_shotgun.recommended.cm360, base.recommended.cm360);
    assert_eq!(with_shotgun.recommended.sens, base.recommended.sens);
    assert_eq!(with_shotgun.pressure, base.pressure);
    assert_eq!(with_shotgun.sessions_used, base.sessions_used);
    assert_eq!(with_shotgun.sessions_available, base.sessions_available);
    assert_eq!(with_shotgun.shots_used, base.shots_used);
    assert_eq!(with_shotgun.features.shots_used, base.features.shots_used);
    assert_eq!(with_shotgun.features.overshoot_bias_deg, base.features.overshoot_bias_deg);
    assert_eq!(with_shotgun.features.micro.mean_overshoot_deg, base.features.micro.mean_overshoot_deg);
    assert_eq!(with_shotgun.features.composite_score, base.features.composite_score);
    assert_eq!(with_shotgun.history.len(), base.history.len(), "shotgun sessions stay out of the history curve");
    assert_eq!(with_shotgun.histogram, base.histogram, "shotgun shots stay out of the overshoot histogram");
    // ... and the exclusion is reported so the player can see why.
    assert_eq!(with_shotgun.features.shotgun_sessions_excluded, 4);
    assert_eq!(with_shotgun.features.shotgun_shots_excluded, 160);
    assert!(
        with_shotgun.reasons.iter().any(|r| r.contains("Excluded 4 shotgun-drill session(s) (160 shots)")),
        "reasons: {:?}",
        with_shotgun.reasons
    );
    assert!(
        !base.reasons.iter().any(|r| r.contains("Excluded")),
        "no exclusion note when only rifle sessions are present"
    );

    // The extractor agrees on its own.
    let f = extract_features(&mixed, 12);
    let fb = extract_features(&rifle, 12);
    assert_eq!(f.sessions_used, fb.sessions_used);
    assert_eq!(f.shots_used, fb.shots_used);
    assert_eq!(f.overshoot_bias_deg, fb.overshoot_bias_deg);
    assert_eq!((f.shotgun_sessions_excluded, f.shotgun_shots_excluded), (4, 160));

    // Shotgun sessions alone never unlock a recommendation; a recent shotgun session does not
    // push older rifle sessions out of the window either.
    let shotgun_only: Vec<MlSession> = mixed[3..].to_vec();
    let rep = optimize(&OptimizeRequest { sessions: shotgun_only, ..base_request(c0) });
    assert_eq!(rep.status, "collecting");
    assert_eq!(rep.sessions_used, 0);
    assert_eq!(rep.delta_pct, 0.0);
    assert_eq!(rep.features.shotgun_sessions_excluded, 4);

    let narrow = optimize(&OptimizeRequest { window_sessions: 3, sessions: mixed, ..base_request(c0) });
    assert_eq!(narrow.sessions_used, 3, "the 3-session window holds the 3 rifle sessions, not shotgun ones");
    assert_eq!(narrow.delta_pct, base.delta_pct);
}
