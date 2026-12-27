//! Content + behaviour tests for the 32 drill archetypes.

use sim_core::ballistics::{build_sway_pattern, build_weapon_pattern};
use sim_core::*;
use std::path::PathBuf;

fn content_root() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../content")
}

fn library() -> DrillLibrary {
    DrillLibrary::load(content_root()).expect("content/drills must load")
}

const DT: f32 = 1.0 / 240.0;

fn frame(tick: u64) -> InputFrame {
    InputFrame { tick, ..Default::default() }
}

/// Run `seconds` of idle input.
fn idle(d: &mut Drill, seconds: f32) {
    let n = (seconds / DT).round() as u64;
    for _ in 0..n {
        let f = frame(d.snapshot().tick);
        d.step(&f, DT);
    }
}

/// Point the effective aim (view + accumulated recoil) at `point` by feeding exactly the
/// required mouse counts to the drill. The step that consumes this frame lands the next shot
/// on `point` even when recoil is still offset.
fn aim_at(d: &mut Drill, point: [f32; 3]) -> InputFrame {
    let s = d.snapshot();
    let eye = s.eye_pos;
    let to = [point[0] - eye[0], point[1] - eye[1], point[2] - eye[2]];
    let target_yaw = to[0].atan2(-to[2]).to_degrees();
    let target_pitch = (to[1]).atan2((to[0] * to[0] + to[2] * to[2]).sqrt()).to_degrees();
    let dyaw = sim_core::ballistics::wrap_deg(target_yaw - (s.yaw_deg + s.recoil_yaw_deg));
    let dpitch = target_pitch - (s.pitch_deg + s.recoil_pitch_deg);
    let dpc = d.aim_deg_per_count();
    let mut f = frame(s.tick);
    f.delta_counts = [dyaw / dpc, dpitch / dpc];
    f
}

#[test]
fn content_loads_all_32_drills_and_presets_resolve() {
    let lib = library();
    let all = lib.all();
    assert_eq!(all.len(), 32, "expected 32 drill files, found {}", all.len());
    for (i, cfg) in all.iter().enumerate() {
        assert_eq!(cfg.number as usize, i + 1, "{} out of order", cfg.id);
        let arch = cfg.archetype().unwrap();
        assert_eq!(arch.number(), cfg.number);
        assert!(cfg.axis().is_some(), "{}: bad axis", cfg.id);
        assert!(cfg.validate().is_ok());
        for p in GenrePreset::ALL {
            let eff = cfg.for_preset(p);
            assert!(eff.duration_s > 0.0, "{} {:?}", cfg.id, p);
            assert!(eff.params.target_radius_m > 0.0, "{} {:?}", cfg.id, p);
            assert!(eff.params.reaction_window_ms > 0, "{} {:?}", cfg.id, p);
            assert!(eff.score_multiplier > 0.0);
        }
    }
    let flagship = lib.flagship().expect("one flagship drill");
    assert_eq!(flagship.id, "21_long_range_tap_reset");
    assert_eq!(flagship.params.sub_mode, "one_tap_50m");
    assert_eq!(flagship.weapon, "long_range_tap_rifle");
    assert_eq!(flagship.arena.map, "long_lane_arena");
    assert_eq!(flagship.axis, "tap_cadence");
    // Drill 12 is the only one that needs the lazy grid_cover mod.
    let with_mod: Vec<&str> = all.iter().filter(|c| !c.mod_required.is_empty()).map(|c| c.id.as_str()).collect();
    assert_eq!(with_mod.len(), 1, "{with_mod:?}");
    assert_eq!(all[11].mod_required, "grid_cover");
    // Unique ids, weapon references valid.
    let weapons = load_weapons(&lib).unwrap();
    let mut ids = std::collections::BTreeSet::new();
    for c in &all {
        assert!(ids.insert(c.id.clone()), "duplicate {}", c.id);
        assert!(weapons.weapon(&c.weapon).is_ok(), "{}: weapon {}", c.id, c.weapon);
        assert!(c.tags.iter().any(|t| t == c.axis.as_str()) || c.tags.len() >= 2, "{}: tags too sparse", c.id);
    }
}

#[test]
fn every_drill_builds_runs_and_finishes_for_every_preset() {
    let lib = library();
    for cfg in lib.all() {
        for preset in GenrePreset::ALL {
            let mut d = build_drill(&lib, &cfg.id, preset).unwrap();
            assert_eq!(d.archetype().number(), cfg.number);
            assert_eq!(d.preset(), preset);
            assert_eq!(d.config().id, cfg.id);
            let dur = d.effective().duration_s;
            // Run two seconds of idle play, then step until finished; cap total ticks to duration + slack.
            idle(&mut d, dur.min(2.0));
            let mut guard = 0u32;
            while !d.snapshot().finished && guard < (dur * 300.0) as u32 + 2000 {
                let f = frame(d.snapshot().tick);
                d.step(&f, DT);
                guard += 1;
            }
            let s = d.snapshot();
            assert!(s.finished, "{} {:?} did not finish", cfg.id, preset);
            assert_eq!(s.time_remaining_ms, 0, "{} {:?}", cfg.id, preset);
            assert_eq!(s.score, 0, "{} {:?}: idle run scored {}", cfg.id, preset, s.score);
            assert_eq!(s.shots_fired, 0);
            assert!(s.elapsed_ms >= (dur * 1000.0) as u32 - 2, "{}: {} < {}", cfg.id, s.elapsed_ms, dur * 1000.0);
            // Stepping after finish is a no-op.
            let before = d.snapshot();
            let f = frame(before.tick);
            assert!(d.step(&f, DT).is_empty());
            assert_eq!(d.snapshot().tick, before.tick);
            // Result JSON data is coherent.
            let r = d.result();
            assert_eq!(r.drill_id, cfg.id);
            assert!(r.finished);
            assert_eq!(r.axis_scores.len(), AXIS_COUNT);
            for (i, v) in r.axis_scores.iter().enumerate() {
                assert!(v.is_finite() && (0.0..=100.0).contains(v), "{} axis {i} = {v}", cfg.id);
            }
        }
    }
}

#[test]
fn targets_spawn_inside_expected_areas() {
    let lib = library();
    for cfg in lib.all() {
        if cfg.number == 11 || cfg.number == 7 {
            continue; // scripted archetypes tested separately
        }
        let mut d = build_drill(&lib, &cfg.id, GenrePreset::TacFps).unwrap();
        let mut seen = 0;
        let spawn = cfg.arena.player_spawn;
        for _ in 0..(240 * 3) {
            let f = frame(d.snapshot().tick);
            d.step(&f, DT);
            for t in d.targets() {
                if t.visible {
                    seen += 1;
                    assert!(t.center.iter().all(|v| v.is_finite()), "{}: non-finite target", cfg.id);
                    assert!(t.radius_m > 0.0 && t.radius_m < 3.0, "{}: radius {}", cfg.id, t.radius_m);
                    let dx = t.center[0] - spawn[0];
                    let dz = t.center[2] - spawn[2];
                    assert!(dx.abs() < 40.0, "{}: target x {dx} too far", cfg.id);
                    assert!(dz < 8.0 && dz > -80.0, "{}: target z {dz} out of range", cfg.id);
                    assert!(t.center[1] > spawn[1] - 0.5 && t.center[1] < spawn[1] + 12.0, "{}: target y {}", cfg.id, t.center[1]);
                }
            }
        }
        assert!(seen > 0, "{}: no visible target within 3 s", cfg.id);
    }
}

#[test]
fn shooting_a_visible_target_scores_and_kills() {
    let lib = library();
    for cfg in lib.all() {
        if matches!(cfg.number, 7 | 9 | 11 | 19 | 20) {
            // Scripted (pre-aim, flash), audio-cue, projectile-lead and gauntlet drills have
            // their own dedicated tests below.
            continue;
        }
        let mut d = build_drill(&lib, &cfg.id, GenrePreset::TacFps).unwrap();
        let single = matches!(d.weapon().fire_mode, FireMode::Single | FireMode::Bolt);
        let mut killed = false;
        'outer: for _ in 0..(240 * 6) {
            let views: Vec<TargetView> = d.targets().iter().copied().filter(|t| t.visible).collect();
            if let Some(t) = views.first() {
                // A single press must kill a 100-HP target, so single-fire weapons aim at the
                // upper cap of the ball (the head zone); body shots with the marksman rifle
                // are not lethal.
                let aim = if single {
                    [t.center[0], t.center[1] + t.radius_m * 0.7, t.center[2]]
                } else {
                    t.center
                };
                let mut f = aim_at(&mut d, aim);
                f.fire = true;
                let before_kills = d.snapshot().targets_killed;
                d.step(&f, DT);
                if !single {
                    // Hold fire for ~0.1 s to land a short burst.
                    for _ in 0..24 {
                        let mut f2 = frame(d.snapshot().tick);
                        f2.fire = true;
                        d.step(&f2, DT);
                    }
                }
                // Release the trigger so the next press is a fresh edge for single/bolt weapons.
                d.step(&frame(d.snapshot().tick), DT);
                if d.snapshot().targets_killed > before_kills {
                    killed = true;
                    break 'outer;
                }
            } else {
                d.step(&frame(d.snapshot().tick), DT);
            }
        }
        let s = d.snapshot();
        assert!(s.shots_fired > 0, "{}: never fired", cfg.id);
        assert!(s.shots_hit > 0, "{}: never hit (fired {})", cfg.id, s.shots_fired);
        assert!(killed, "{}: never killed a target (fired {}, hit {})", cfg.id, s.shots_fired, s.shots_hit);
        assert!(s.score > 0, "{}: no score", cfg.id);
        let r = d.result();
        assert!(r.shots_hit <= r.shots_fired);
        let shots = d.shots_log();
        assert_eq!(shots.len() as u32, s.shots_fired, "{}: shot log length", cfg.id);
        assert!(shots.iter().any(|x| x.hit), "{}: no hit in the shot log", cfg.id);
    }
}

#[test]
fn missing_shots_drop_combo_and_apply_time_penalty() {
    let mut cfg = library().get("01_static_grid_acquisition").unwrap().clone();
    cfg.scoring.miss_time_penalty_ms = 500;
    let weapons = load_weapons(&library()).unwrap();
    let mut d = Drill::new(cfg, weapons.weapon("ar_standard").unwrap(), GenrePreset::TacFps);
    let f = {
        let mut f = frame(0);
        f.fire = true;
        f
    };
    d.step(&f, DT);
    let s = d.snapshot();
    assert_eq!(s.shots_fired, 1);
    assert_eq!(s.shots_hit, 0);
    assert_eq!(s.combo, 0);
    // 500 ms penalty added: elapsed jumps ahead of wall-clock time.
    assert!(s.elapsed_ms >= 500, "{}", s.elapsed_ms);
    assert_eq!(s.time_remaining_ms, 60_000 - s.elapsed_ms);
}

#[test]
fn aim_model_scales_turn_rate() {
    let lib = library();
    let mut a = build_drill(&lib, "01_static_grid_acquisition", GenrePreset::TacFps).unwrap();
    let mut b = build_drill(&lib, "01_static_grid_acquisition", GenrePreset::TacFps).unwrap();
    b.set_aim_model(0.044);
    let mut f = frame(0);
    f.delta_counts = [100.0, 0.0];
    a.step(&f, DT);
    b.step(&f, DT);
    assert!((a.snapshot().yaw_deg - 2.2).abs() < 1e-3, "{}", a.snapshot().yaw_deg);
    assert!((b.snapshot().yaw_deg - 4.4).abs() < 1e-3, "{}", b.snapshot().yaw_deg);
    // Negative dx turns left; positive dy looks up; pitch clamps at 89°.
    let mut f = frame(1);
    f.delta_counts = [-50.0, 100_000.0];
    a.step(&f, DT);
    assert!(a.snapshot().pitch_deg <= 89.0 + 1e-6);
    assert!(a.snapshot().yaw_deg < 2.2);
}

#[test]
fn counter_strafe_velocity_gate() {
    let lib = library();
    let mut d = build_drill(&lib, "17_velocity_gate_counter_strafe", GenrePreset::TacFps).unwrap();
    // Start strafing right for 0.5 s to build speed above the deadzone.
    let mut f = frame(0);
    f.move_axes = [0.0, 1.0];
    for _ in 0..120 {
        f.tick += 1;
        d.step(&f, DT);
    }
    let moving = d.snapshot().player_speed_mps;
    assert!(moving > 4.0, "speed {moving}");
    assert!(!d.snapshot().speed_gate_ok);
    // Fire while moving: velocity blocked, shot is wildly inaccurate.
    let mut shot = frame(d.snapshot().tick + 1);
    shot.move_axes = [0.0, 1.0];
    shot.fire = true;
    let evs = d.step(&shot, DT).to_vec();
    assert!(evs.iter().any(|e| e.kind == EventKind::VelocityBlocked));
    assert_eq!(d.snapshot().shots_fired, 1);
    assert_eq!(d.counter_strafe_pct(), 0.0);
    // Counter-strafe (press left) until the speed drops into the deadzone. The window where
    // the gate is open is only a tick or two wide before the player accelerates the other way,
    // so stop pressing as soon as the gate opens.
    let mut f = frame(d.snapshot().tick);
    f.move_axes = [0.0, -1.0];
    let mut gate_tick = None;
    for i in 0..40 {
        f.tick += 1;
        d.step(&f, DT);
        if d.snapshot().player_speed_mps <= 0.35 {
            gate_tick = Some(i + 1);
            break;
        }
    }
    let s = d.snapshot();
    assert!(gate_tick.is_some(), "speed never entered the deadzone: {}", s.player_speed_mps);
    assert!(s.speed_gate_ok, "gate should be open at speed {}", s.player_speed_mps);
    // Release the keys: the player decelerates and stays parked inside the deadzone. Wait out
    // the pistol's fire interval (rpm 400 -> 0.15 s) so the next press is not swallowed by the
    // cooldown; 40 ticks = 0.167 s.
    let shot_tick = d.snapshot().tick;
    while d.snapshot().tick < shot_tick + 40 {
        d.step(&frame(d.snapshot().tick), DT);
    }
    let s = d.snapshot();
    assert!(s.player_speed_mps <= 0.35, "speed after releasing keys: {}", s.player_speed_mps);
    assert!(s.speed_gate_ok);
    // Second shot from inside the deadzone is clean (single-fire needs a fresh press edge).
    let mut shot2 = frame(d.snapshot().tick);
    shot2.fire = true;
    let evs = d.step(&shot2, DT).to_vec();
    assert!(!evs.iter().any(|e| e.kind == EventKind::VelocityBlocked), "clean shot was blocked");
    assert_eq!(d.snapshot().shots_fired, 2);
    assert_eq!(d.counter_strafe_pct(), 50.0);
}

#[test]
fn recoil_grows_then_resets_after_delay() {
    let lib = library();
    let weapons = load_weapons(&lib).unwrap();
    let w = weapons.weapon("ar_standard").unwrap().clone();
    let mut cfg = lib.get("18_recoil_trace").unwrap().clone();
    cfg.duration_s = 60.0;
    let mut d = Drill::new(cfg, &w, GenrePreset::TacFps);
    let mut f = frame(0);
    f.fire = true;
    let mut max_pitch = 0.0_f32;
    let mut shots = 0u32;
    for _ in 0..240 {
        f.tick += 1;
        let evs: Vec<EventKind> = d.step(&f, DT).iter().map(|e| e.kind).collect();
        shots += evs.iter().filter(|k| **k == EventKind::ShotFired).count() as u32;
        max_pitch = max_pitch.max(d.snapshot().recoil_pitch_deg);
    }
    assert!(shots >= 8, "auto rifle fired {shots} rounds in 1 s");
    assert!(max_pitch > 3.0, "recoil never grew: {max_pitch}");
    let s = d.snapshot();
    assert!(s.recoil_reset < 0.2, "reset progress while firing: {}", s.recoil_reset);
    // Release and wait: reset delay (0.18 s) + 1/14 s = ~0.25 s, give it 0.4 s.
    let mut f = frame(d.snapshot().tick);
    let mut ready_event = false;
    for _ in 0..96 {
        f.tick += 1;
        if d.step(&f, DT).iter().any(|e| e.kind == EventKind::ResetReady) {
            ready_event = true;
        }
    }
    let s = d.snapshot();
    assert!(ready_event, "ResetReady event missing");
    assert!(s.recoil_reset >= 1.0 - 1e-6, "{}", s.recoil_reset);
    assert!(s.recoil_pitch_deg.abs() < 1e-4, "{}", s.recoil_pitch_deg);
    assert_eq!(s.reset_ready_ms, 0.0);
    // While the trigger stays released, `reset_timing_ms` keeps reporting time since the shot.
    assert!(s.reset_timing_ms > 300.0, "since-shot timer: {}", s.reset_timing_ms);
    // Holding the trigger again zeroes the reset timer.
    let mut hold = frame(d.snapshot().tick);
    hold.fire = true;
    d.step(&hold, DT);
    assert_eq!(d.snapshot().reset_timing_ms, 0.0);
    assert!(!d.snapshot().reset_window_ok);
}

#[test]
fn flagship_long_range_tap_reset_modes_and_reset_window() {
    let lib = library();
    let cfg = lib.get("21_long_range_tap_reset").unwrap().clone();
    assert!(cfg.flagship);
    assert_eq!(LONG_RANGE_SUB_MODES.len(), 4);
    for mode in LONG_RANGE_SUB_MODES {
        let mut c = cfg.clone();
        c.params.sub_mode = mode.to_string();
        let weapons = load_weapons(&lib).unwrap();
        let w = weapons.weapon(&c.weapon).unwrap().clone();
        let mut d = Drill::new(c, &w, GenrePreset::TacFps);
        let mut seen_dist = 0.0_f32;
        for _ in 0..(240 * 2) {
            d.step(&frame(d.snapshot().tick), DT);
            for t in d.targets() {
                if t.visible {
                    let eye = d.snapshot().eye_pos;
                    let dist = ((t.center[0] - eye[0]).powi(2) + (t.center[1] - eye[1]).powi(2) + (t.center[2] - eye[2]).powi(2)).sqrt();
                    seen_dist = seen_dist.max(dist);
                }
            }
        }
        assert!((30.0..=70.0).contains(&seen_dist), "{mode}: target distance {seen_dist}");
    }

    // One-tap a 50 m target: headshot kills, body shot does not (single-fire rifle).
    let mut d = build_drill(&lib, "21_long_range_tap_reset", GenrePreset::TacFps).unwrap();
    let w = d.weapon().clone();
    assert_eq!(w.fire_mode, FireMode::Single);
    let mut killed = false;
    for _ in 0..(240 * 5) {
        let views: Vec<TargetView> = d.targets().iter().copied().filter(|t| t.visible).collect();
        if let Some(t) = views.first() {
            // Aim at the upper cap of the ball (head zone: hit point >= 0.5 * radius above centre).
            let head = [t.center[0], t.center[1] + t.radius_m * 0.7, t.center[2]];
            let mut f = aim_at(&mut d, head);
            f.fire = true;
            let before = d.snapshot().targets_killed;
            let evs = d.step(&f, DT).to_vec();
            if d.snapshot().targets_killed > before {
                assert!(evs.iter().any(|e| e.kind == EventKind::Kill && e.headshot));
                killed = true;
                // Reset window: right after killing, wait for reset_window_ok. The window opens
                // once the reset *delay* has elapsed (reset progress still ~0) and stays open
                // until full reset + grace, so the full reset must complete while it is open.
                let mut opened_at: Option<f32> = None;
                let mut full_reset_while_open = false;
                let delay = w.recoil.reset_delay_s * 1000.0;
                let full = w.reset_ready_ms() + RESET_WINDOW_GRACE_MS;
                for _ in 0..(240 * 2) {
                    d.step(&frame(d.snapshot().tick), DT);
                    let s = d.snapshot();
                    if s.reset_window_ok {
                        assert!(
                            s.reset_timing_ms >= delay - 1.0 && s.reset_timing_ms <= full + 1.0,
                            "window timing {} outside {delay}..{full} ms",
                            s.reset_timing_ms
                        );
                        if opened_at.is_none() {
                            opened_at = Some(s.reset_timing_ms);
                            assert!(s.recoil_reset < 0.05, "window opens at the reset delay, progress {}", s.recoil_reset);
                        }
                        if s.recoil_reset >= 1.0 - 1e-4 {
                            assert_eq!(s.reset_ready_ms, 0.0);
                            assert!(s.reset_window_ok, "window closed before full reset at {} ms", s.reset_timing_ms);
                            assert!(s.reset_timing_ms <= w.reset_ready_ms() + RESET_WINDOW_GRACE_MS + 1.0);
                            full_reset_while_open = true;
                            break;
                        }
                    } else if opened_at.is_some() && s.recoil_reset < 1.0 {
                        panic!("reset window closed early at {} ms with progress {}", s.reset_timing_ms, s.recoil_reset);
                    }
                }
                assert!(opened_at.is_some(), "reset window never opened");
                assert!(full_reset_while_open, "recoil never fully reset inside the window");
                let s = d.snapshot();
                assert!(s.recoil_pitch_deg.abs() < 1e-4 && s.recoil_yaw_deg.abs() < 1e-4);
                break;
            }
        } else {
            d.step(&frame(d.snapshot().tick), DT);
        }
    }
    assert!(killed, "could not headshot a long-range target");
    let r = d.result();
    assert!(r.shots_hit >= 1 && r.heads_hit >= 1);
    assert!(r.avg_reaction_ms > 0.0);
    assert!(r.tap_cadence_rpm >= 0.0);

    // Body shot is not lethal on a fresh target.
    let mut d = build_drill(&lib, "21_long_range_tap_reset", GenrePreset::TacFps).unwrap();
    'body: for _ in 0..(240 * 5) {
        let views: Vec<TargetView> = d.targets().iter().copied().filter(|t| t.visible).collect();
        if let Some(t) = views.first() {
            let mut f = aim_at(&mut d, t.center);
            f.fire = true;
            let evs = d.step(&f, DT).to_vec();
            if evs.iter().any(|e| e.kind == EventKind::Hit) {
                assert!(!evs.iter().any(|e| e.kind == EventKind::Kill), "body shot must not one-tap");
                assert!(d.snapshot().targets_killed == 0);
                break 'body;
            }
        } else {
            d.step(&frame(d.snapshot().tick), DT);
        }
    }
}

#[test]
fn preaim_audio_flash_and_gauntlet_scripts_emit_events() {
    let lib = library();

    // Drill 7: SubRoundDone events as angles are cleared; pre-aiming the next spot scores.
    let mut d = build_drill(&lib, "07_pre_aim_pathing", GenrePreset::TacFps).unwrap();
    let mut sub_done = 0;
    let mut spawned = 0;
    for _ in 0..(240 * 6) {
        let evs = d.step(&frame(d.snapshot().tick), DT).to_vec();
        sub_done += evs.iter().filter(|e| e.kind == EventKind::SubRoundDone).count();
        spawned += evs.iter().filter(|e| e.kind == EventKind::TargetSpawned).count();
    }
    assert!(spawned >= 3, "preaim targets spawned {spawned}");
    assert!(sub_done >= 2, "preaim steps completed {sub_done}");

    // Drill 9: AudioCue precedes TargetSpawned and the snapshot reports the cue azimuth.
    let mut d = build_drill(&lib, "09_spatial_audio_to_angle", GenrePreset::TacFps).unwrap();
    let mut saw_cue = false;
    let mut cue_before_spawn = false;
    let mut has_cue_snapshot = false;
    for _ in 0..(240 * 4) {
        let evs = d.step(&frame(d.snapshot().tick), DT).to_vec();
        for e in &evs {
            if e.kind == EventKind::AudioCue {
                saw_cue = true;
                assert!(e.azimuth_deg.abs() <= 180.0);
                cue_before_spawn = true;
            }
            if e.kind == EventKind::TargetSpawned && cue_before_spawn {
                cue_before_spawn = false;
            }
        }
        if d.snapshot().has_cue {
            has_cue_snapshot = true;
            assert!(d.targets().iter().any(|t| t.from_audio_cue));
        }
    }
    assert!(saw_cue && has_cue_snapshot);
    assert!(!cue_before_spawn, "a cue was emitted without a following spawn");

    // Drill 11: Flash events and the flashed flag.
    let mut d = build_drill(&lib, "11_utility_flash_turn_react", GenrePreset::TacFps).unwrap();
    let mut flashes = 0;
    let mut flashed_flag = false;
    for _ in 0..(240 * 6) {
        let evs = d.step(&frame(d.snapshot().tick), DT).to_vec();
        flashes += evs.iter().filter(|e| e.kind == EventKind::Flash).count();
        if d.snapshot().flashed {
            flashed_flag = true;
        }
    }
    assert!(flashes >= 2, "flashes {flashes}");
    assert!(flashed_flag, "flashed flag never set");

    // Drill 20: six mini-rounds, SubRoundDone ×6, weak axes + recommended drills at the end.
    let cfg = lib.get("20_cold_start_diagnostic_gauntlet").unwrap();
    let mut d = build_drill(&lib, &cfg.id, GenrePreset::TacFps).unwrap();
    let dur = d.effective().duration_s;
    assert!((dur - 180.0).abs() < 1e-3, "gauntlet should be a 3-minute benchmark, got {dur}");
    let mut subs = 0;
    let mut guard = 0;
    while !d.snapshot().finished && guard < 200_000 {
        let evs = d.step(&frame(d.snapshot().tick), DT).to_vec();
        subs += evs.iter().filter(|e| e.kind == EventKind::SubRoundDone).count();
        guard += 1;
    }
    assert!(d.snapshot().finished);
    assert_eq!(subs, 6, "gauntlet sub-rounds");
    let r = d.result();
    assert_eq!(r.sub_round_scores.len(), 6);
    assert_eq!(r.weak_axes.len(), 3, "top-3 weak axes");
    // Ordered weakest first.
    assert!(r.weak_axes[0].score <= r.weak_axes[1].score && r.weak_axes[1].score <= r.weak_axes[2].score);
    for w in &r.weak_axes {
        assert!(lib.get(w.drill_id).is_some(), "recommended drill {} missing", w.drill_id);
    }
}

#[test]
fn zone_drill_rotates_zones() {
    let lib = library();
    let mut d = build_drill(&lib, "16_zone_third_party_rotation", GenrePreset::TacFps).unwrap();
    let mut zones = 0;
    let mut last = d.snapshot().zone_index;
    for _ in 0..(240 * 16) {
        let evs = d.step(&frame(d.snapshot().tick), DT).to_vec();
        zones += evs.iter().filter(|e| e.kind == EventKind::ZoneChanged).count();
        let z = d.snapshot().zone_index;
        if z != last {
            last = z;
        }
    }
    assert!(zones >= 2, "zone changes {zones}");
    assert!(d.snapshot().zone_index < 3);
}

#[test]
fn projectile_lead_requires_aiming_ahead() {
    let lib = library();
    let cfg = lib.get("19_moving_target_projectile_lead").unwrap().clone();
    assert!(cfg.params.projectile_speed_mps > 0.0 && cfg.params.target_speed_mps > 0.0);

    // Fire one round at a drill that has idled 0.8 s (so the target is out and strafing),
    // aiming at `aim_x` on the target's z plane. Returns true when the round registered a hit.
    let fire_at = |aim_x: fn(&TargetView, f32) -> f32, lead_sign: f32| -> (bool, f32, f32) {
        let mut d = build_drill(&lib, &cfg.id, GenrePreset::TacFps).unwrap();
        idle(&mut d, 0.8);
        let t = d.targets().iter().copied().find(|t| t.visible).expect("target visible at 0.8 s");
        let s = d.snapshot();
        let e = s.eye_pos;
        let dist = ((t.center[0] - e[0]).powi(2) + (t.center[1] - e[1]).powi(2) + (t.center[2] - e[2]).powi(2)).sqrt();
        let tflight = dist / d.effective().params.projectile_speed_mps;
        let speed = d.effective().params.target_speed_mps;
        let aim = [aim_x(&t, lead_sign * speed * tflight), t.center[1], t.center[2]];
        let before = d.snapshot().shots_fired;
        let mut f = aim_at(&mut d, aim);
        f.fire = true;
        let evs = d.step(&f, DT).to_vec();
        assert_eq!(d.snapshot().shots_fired, before + 1, "single press must fire exactly once");
        (evs.iter().any(|e| e.kind == EventKind::Hit), speed * tflight, dist)
    };
    let center = |t: &TargetView, offset: f32| t.center[0] + offset;

    // 1. Firing at the target's current position misses: the round arrives after the target
    //    has strafed away by speed * tflight (well over one target radius in TacFps).
    let (direct_hit, _step, _dist) = fire_at(center, 0.0);
    assert!(!direct_hit, "aiming at the current position should miss a strafing target");

    // 2. Direction of travel is not exposed, so lead to either side; exactly one side is right.
    let (hit_minus, travel, _) = fire_at(center, -1.0);
    let (hit_plus, _, _) = fire_at(center, 1.0);
    assert!(hit_minus || hit_plus, "leading by speed * tflight ({travel:.2} m) should hit");
    assert!(!(hit_minus && hit_plus), "leading to the wrong side must not hit");

    // 3. The lead offset has to exceed the body radius to actually matter here.
    let eff = cfg.for_preset(GenrePreset::TacFps);
    assert!(travel > eff.params.target_radius_m, "lead {travel} should exceed radius {}", eff.params.target_radius_m);
}

#[test]
fn determinism_same_seed_same_run() {
    let lib = library();
    for id in ["01_static_grid_acquisition", "05_multi_target_switching", "21_long_range_tap_reset"] {
        let mut a = build_drill(&lib, id, GenrePreset::BattleRoyale).unwrap();
        let mut b = build_drill(&lib, id, GenrePreset::BattleRoyale).unwrap();
        assert_eq!(a.seed(), b.seed());
        for i in 0..(240 * 3) {
            let mut f = frame(i);
            f.delta_counts = [((i % 17) as f32 - 8.0) * 1.5, ((i % 7) as f32 - 3.0)];
            f.fire = i % 40 == 0;
            f.move_axes = [if i % 100 < 50 { 0.0 } else { 1.0 }, 0.0];
            let ea = a.step(&f, DT).to_vec();
            let eb = b.step(&f, DT).to_vec();
            assert_eq!(ea, eb, "{id}: events diverged at tick {i}");
            assert_eq!(a.snapshot(), b.snapshot(), "{id}: snapshot diverged at tick {i}");
            assert_eq!(a.targets(), b.targets(), "{id}: targets diverged at tick {i}");
        }
        assert_eq!(a.axis_scores(), b.axis_scores());
    }
    // A reset assigns a new seed but re-running reset gives reproducible different layouts.
    let mut a = build_drill(&lib, "01_static_grid_acquisition", GenrePreset::TacFps).unwrap();
    let s0 = a.seed();
    a.reset();
    assert_ne!(a.seed(), s0);
}

#[test]
fn preset_changes_effective_parameters() {
    let lib = library();
    let cfg = lib.get("21_long_range_tap_reset").unwrap();
    let tac = cfg.for_preset(GenrePreset::TacFps);
    let arena = cfg.for_preset(GenrePreset::HeroArena);
    assert!(tac.params.target_radius_m < arena.params.target_radius_m, "tac should use smaller targets");
    assert!(tac.params.reaction_window_ms <= arena.params.reaction_window_ms);
    assert!(tac.score_multiplier >= arena.score_multiplier);
    let mut d = build_drill(&lib, &cfg.id, GenrePreset::TacFps).unwrap();
    d.set_preset(GenrePreset::HeroArena);
    assert_eq!(d.preset(), GenrePreset::HeroArena);
    assert_eq!(d.snapshot().tick, 0);
    assert!(!d.snapshot().finished);
    let evs = d.step(&frame(0), DT).to_vec();
    assert!(evs.iter().any(|e| e.kind == EventKind::DrillStarted));
}

#[test]
fn reload_cycle_refills_magazine() {
    let lib = library();
    let weapons = load_weapons(&lib).unwrap();
    let w = weapons.weapon("ar_standard").unwrap().clone();
    let mut cfg = lib.get("18_recoil_trace").unwrap().clone();
    cfg.params.target_hp = 100000.0; // target soaks the whole magazine
    let mut d = Drill::new(cfg, &w, GenrePreset::TacFps);
    d.set_realistic_mag_cap(true);
    let mut f = frame(0);
    f.fire = true;
    let mut reloads = 0;
    let mut ticks = 0u32;
    while d.snapshot().ammo_reserve > 0 && ticks < 240 * 20 {
        f.tick += 1;
        ticks += 1;
        let evs = d.step(&f, DT).to_vec();
        reloads += evs.iter().filter(|e| e.kind == EventKind::Reload).count();
    }
    assert!(reloads >= 1, "no reload event");
    let s = d.snapshot();
    assert!(s.shots_fired as u16 >= w.magazine, "fired {} < mag {}", s.shots_fired, w.magazine);
    assert!(s.ammo_reserve < w.reserve);
}


#[test]
fn overshoot_is_signed_by_flick_direction_and_aggregated() {
    let lib = library();
    // Fire one shot at the first visible target, deliberately landing `extra_deg` of extra yaw
    // beyond the aim solution (positive = past the target, negative = short of it).
    let run = |extra_deg: f32| -> (bool, f32, f32) {
        let cfg = lib.get("01_static_grid_acquisition").unwrap().clone();
        let weapons = load_weapons(&lib).unwrap();
        let mut d = Drill::new(cfg, weapons.weapon("ar_standard").unwrap(), GenrePreset::TacFps);
        let mut fired = false;
        for _ in 0..(240 * 6) {
            let views: Vec<TargetView> = d.targets().iter().copied().filter(|t| t.visible).collect();
            if let Some(t) = views.first() {
                let mut f = aim_at(&mut d, t.center);
                f.delta_counts[0] += extra_deg / d.aim_deg_per_count();
                f.fire = true;
                d.step(&f, DT);
                fired = true;
                break;
            }
            d.step(&frame(d.snapshot().tick), DT);
        }
        assert!(fired, "no visible target to shoot");
        let shots = d.shots_log();
        let last = *shots.last().expect("a shot must be logged");
        (last.hit, last.overshoot_deg, d.result().overshoot_bias_deg)
    };

    let (hit_past, past, bias_past) = run(0.4);
    assert!(hit_past, "0.4 deg past centre should still hit the sphere");
    assert!(past > 0.3 && past < 0.5, "overshoot past target: {past}");
    assert!((bias_past - past).abs() < 1e-4, "bias {bias_past} vs shot {past}");

    let (hit_short, short, bias_short) = run(-0.4);
    assert!(hit_short, "0.4 deg short of centre should still hit the sphere");
    assert!(short < -0.3 && short > -0.5, "undershoot short of target: {short}");
    assert!((bias_short - short).abs() < 1e-4, "bias {bias_short} vs shot {short}");

    let (hit_exact, exact, bias_exact) = run(0.0);
    assert!(hit_exact);
    assert!(exact.abs() < 0.01, "centred shot overshoot: {exact}");
    assert!(bias_exact.abs() < 0.01, "centred shot bias: {bias_exact}");
}

#[test]
fn swap_weapon_keeps_run_state_and_replaces_weapon_runtime() {
    let lib = library();
    let weapons = load_weapons(&lib).unwrap();
    let lmg = weapons.weapon("lmg_suppress").unwrap();
    let pistol = weapons.weapon("pistol_service").unwrap();
    let mut d = build_drill_with_weapon(&lib, "01_static_grid_acquisition", GenrePreset::TacFps, Some("lmg_suppress")).unwrap();
    assert_eq!(d.weapon().id, "lmg_suppress");
    d.set_realistic_mag_cap(true);
    idle(&mut d, 0.2);
    // Hold the trigger: auto fire spends lmg ammo and builds recoil.
    let mut t = d.snapshot().tick;
    for _ in 0..600 {
        t += 1;
        let f = InputFrame { tick: t, fire: true, ..Default::default() };
        d.step(&f, DT);
    }
    let before = d.snapshot();
    assert!(before.shots_fired >= 3, "lmg fired: {}", before.shots_fired);
    assert!(before.ammo < lmg.magazine as u16, "lmg ammo spent: {}", before.ammo);
    assert!(before.recoil_pitch_deg > 0.0, "recoil built up while firing");

    // Swap mid-run with the trigger still held: a semi weapon must not fire on the same tick.
    d.swap_weapon(pistol);
    assert_eq!(d.weapon().id, "pistol_service");
    let swapped = d.snapshot();
    assert_eq!(swapped.tick, before.tick, "tick kept");
    assert_eq!(swapped.elapsed_ms, before.elapsed_ms, "timer kept");
    assert_eq!(swapped.score, before.score, "score kept");
    assert_eq!(swapped.shots_fired, before.shots_fired, "shots fired kept");
    assert_eq!(swapped.shots_hit, before.shots_hit, "shots hit kept");
    assert_eq!(swapped.ammo, pistol.magazine as u16, "new magazine");
    assert_eq!(swapped.ammo_reserve, pistol.reserve as u16, "new reserve");
    assert_eq!(swapped.recoil_pitch_deg, 0.0, "recoil cleared");
    assert_eq!(swapped.recoil_yaw_deg, 0.0, "recoil cleared");
    assert!(!swapped.reloading, "reload cancelled");
    assert!(d.realistic_mag_cap(), "weapon swap keeps the realistic magazine cap setting");
    assert_eq!(swapped.mag_cap, pistol.magazine as u32, "swapped weapon reports its own magazine cap");

    // Next tick with the trigger still held (trigger_prev was kept): no surprise pistol shot.
    t += 1;
    d.step(&InputFrame { tick: t, fire: true, ..Default::default() }, DT);
    let after_hold = d.snapshot();
    assert_eq!(after_hold.shots_fired, before.shots_fired, "semi weapon waits for a fresh trigger pull");
    assert_eq!(after_hold.ammo, pistol.magazine as u16);
    // Release, then pull again: the pistol fires one round and applies its own recoil pattern.
    t += 1;
    d.step(&InputFrame { tick: t, ..Default::default() }, DT);
    t += 1;
    d.step(&InputFrame { tick: t, fire: true, ..Default::default() }, DT);
    let fired = d.snapshot();
    assert_eq!(fired.shots_fired, before.shots_fired + 1, "pistol fires once per pull");
    assert_eq!(fired.ammo, pistol.magazine as u16 - 1, "pistol magazine");
    assert!(fired.recoil_pitch_deg > 0.0, "pistol recoil applies");
}

#[test]
fn new_v030_archetypes_behave_as_designed() {
    let lib = library();

    // 22 — Multi-Angle Site Clear runs the scripted pre-aim chain (10 angles, one slot).
    let mut d = build_drill(&lib, "22_multi_angle_site_clear", GenrePreset::TacFps).unwrap();
    idle(&mut d, 0.5);
    let s = d.snapshot();
    assert_eq!(s.sub_rounds_total, 10, "chain length");
    assert_eq!(s.sub_round, 0);
    assert!(d.targets().iter().filter(|t| t.visible).count() == 1, "first angle visible");
    let first_pos = d.targets().iter().find(|t| t.visible).unwrap().center;
    // Kill the first target with aimed shots and expect the chain to advance.
    let mut events = Vec::new();
    for _ in 0..600 {
        let t = d.targets().iter().find(|t| t.visible).map(|t| t.center).unwrap_or(first_pos);
        let mut f = aim_at(&mut d, t);
        f.fire = true;
        events.extend(d.step(&f, DT).iter().copied().collect::<Vec<_>>());
        if events.iter().any(|e| e.kind == EventKind::SubRoundDone) {
            break;
        }
        d.step(&frame(d.snapshot().tick), DT);
    }
    assert!(events.iter().any(|e| e.kind == EventKind::SubRoundDone), "first angle closes on kill");
    assert!(d.snapshot().sub_round >= 1, "advanced to the next angle: {}", d.snapshot().sub_round);

    // 23 — Pistol Round Eco Spam: service pistol, three targets on a static grid at grid depth.
    let mut d = build_drill(&lib, "23_pistol_round_eco_spam", GenrePreset::TacFps).unwrap();
    assert_eq!(d.weapon().id, "pistol_service");
    idle(&mut d, 2.5);
    let vis: Vec<_> = d.targets().iter().filter(|t| t.visible).collect();
    assert_eq!(vis.len(), 3, "three eco targets");
    for t in &vis {
        assert!((t.center[2] + 10.0).abs() < 1e-3, "grid depth: {}", t.center[2]);
    }

    // 24 - Bolt-Sniper Flick & Re-Zoom: bolt-action at long range, ADS slows the look by the zoom.
    let mut d = build_drill(&lib, "24_bolt_sniper_flick_rezoom", GenrePreset::TacFps).unwrap();
    assert_eq!(d.weapon().id, "sniper_bolt");
    idle(&mut d, 0.6);
    let tgt = d.targets().iter().find(|t| t.visible).expect("bolt-sniper target visible").center;
    assert!(tgt[2] <= -27.5 && tgt[2] >= -46.5, "long-range flick distance: {}", tgt[2]);
    let yaw0 = d.snapshot().yaw_deg;
    d.step(&InputFrame { tick: d.snapshot().tick, delta_counts: [100.0, 0.0], alt_fire: true, ..Default::default() }, DT);
    let ads_yaw = d.snapshot().yaw_deg - yaw0;
    let mut d2 = build_drill(&lib, "24_bolt_sniper_flick_rezoom", GenrePreset::TacFps).unwrap();
    idle(&mut d2, 0.6);
    let yaw0 = d2.snapshot().yaw_deg;
    d2.step(&InputFrame { tick: d2.snapshot().tick, delta_counts: [100.0, 0.0], alt_fire: false, ..Default::default() }, DT);
    let hip_yaw = d2.snapshot().yaw_deg - yaw0;
    assert!(ads_yaw > 0.0 && hip_yaw > 0.0);
    assert!((hip_yaw / ads_yaw - 2.5).abs() < 0.05, "ADS zoom 2.5x, hip {hip_yaw} ads {ads_yaw}");

    // 25 — Smoked Choke Spam & Audio Confirm: two audio-cued targets, cue azimuth exposed on the HUD.
    let mut d = build_drill(&lib, "25_smoked_choke_spam_audio_confirm", GenrePreset::TacFps).unwrap();
    let evs: Vec<_> = d.step(&frame(0), DT).to_vec();
    assert_eq!(evs.iter().filter(|e| e.kind == EventKind::AudioCue).count(), 2, "opening cues re-emitted");
    assert!(d.snapshot().has_cue, "cue active");
    assert!(d.targets().iter().all(|t| t.from_audio_cue), "audio-cued targets");
    idle(&mut d, 1.0);
    assert_eq!(d.targets().iter().filter(|t| t.visible).count(), 2, "both contacts live");

    // 26 — Anti-Trade: three bots swing on a 0.15 s stagger (150 / 300 / 450 ms).
    let mut d = build_drill(&lib, "26_anti_trade_multi_peek_timing", GenrePreset::TacFps).unwrap();
    let mut spawn_ms: Vec<u32> = Vec::new();
    let mut seen_visible = 0usize;
    for _ in 0..(2.0 / DT) as usize {
        let ev = d.step(&frame(d.snapshot().tick), DT).to_vec();
        let spawned = ev.iter().filter(|e| e.kind == EventKind::TargetSpawned).count();
        for _ in 0..spawned {
            spawn_ms.push(d.snapshot().elapsed_ms);
        }
        let vis = d.targets().iter().filter(|t| t.visible).count();
        if vis > seen_visible {
            seen_visible = vis;
        }
        if spawn_ms.len() == 3 {
            break;
        }
    }
    assert_eq!(spawn_ms.len(), 3, "three staggered spawns: {spawn_ms:?}");
    assert!((spawn_ms[0] as i32 - 150).abs() <= 10, "first swing: {spawn_ms:?}");
    assert!((spawn_ms[1] as i32 - 300).abs() <= 10, "second swing: {spawn_ms:?}");
    assert!((spawn_ms[2] as i32 - 450).abs() <= 10, "third swing: {spawn_ms:?}");
    assert_eq!(d.targets().iter().filter(|t| t.visible).count(), 3, "all three exposed together for the trade window");

    // 27 — Jiggle-Peek: two targets flash for one short exposure window (0.48 s x 0.9 tac = 432 ms),
    // then drop back into cover for the hidden gap before the next jiggle.
    let mut d = build_drill(&lib, "27_jiggle_peek_info_one_tap_punish", GenrePreset::TacFps).unwrap();
    assert_eq!(d.targets().len(), 2, "two jiggle contacts");
    let mut t_show = None;
    let mut t_hide = None;
    let mut t_again = None;
    for _ in 0..(2.0 / DT) as usize {
        d.step(&frame(d.snapshot().tick), DT);
        let vis = d.targets().iter().filter(|t| t.visible).count();
        let el = d.snapshot().elapsed_ms;
        if vis == 2 && t_show.is_none() {
            t_show = Some(el);
        } else if t_show.is_some() && t_hide.is_none() && vis == 0 {
            t_hide = Some(el);
        } else if t_hide.is_some() && t_again.is_none() && vis == 2 {
            t_again = Some(el);
            break;
        }
    }
    let t_show = t_show.expect("jiggle contacts show");
    let t_hide = t_hide.expect("jiggle contacts hide");
    let t_again = t_again.expect("jiggle contacts return");
    let expose_ms = (t_hide - t_show) as i32;
    assert!((expose_ms - 432).abs() <= 12, "short exposure window: {expose_ms} ms");
    let gap_ms = (t_again - t_hide) as i32;
    assert!(gap_ms >= 400 && gap_ms <= 460, "hidden gap: {gap_ms} ms");

    // 28 — Live Dynamic Recoil Burst Transfer: rifle, three moving cells on the grid, full-auto ready.
    let mut d = build_drill(&lib, "28_live_dynamic_recoil_burst_transfer", GenrePreset::TacFps).unwrap();
    assert_eq!(d.weapon().id, "ar_standard");
    assert_eq!(d.weapon().fire_mode, sim_core::weapons::FireMode::Auto);
    idle(&mut d, 2.5);
    let vis: Vec<_> = d.targets().iter().filter(|t| t.visible).collect();
    assert_eq!(vis.len(), 3, "three transfer cells");
    for t in &vis {
        assert!((t.center[2] + 10.0).abs() < 1e-3, "grid depth: {}", t.center[2]);
    }
    let xs: Vec<f32> = vis.iter().map(|t| (t.center[0] * 10.0).round()).collect();
    assert!(xs[0] != xs[1] || xs[1] != xs[2], "cells are spread across the grid: {xs:?}");
}


// ---------------------------------------------------------------------------
// v0.4.0: bottomless magazine, recoil library, shotguns, alt-fire, ADS
// ---------------------------------------------------------------------------

#[test]
fn bottomless_magazine_is_the_default_and_realistic_cap_restores_reloads() {
    let lib = library();
    let weapons = load_weapons(&lib).unwrap();
    let ar = weapons.weapon("ar_standard").unwrap().clone();
    assert!(ar.magazine + ar.reserve < 150, "test expects a small pool, got {} + {}", ar.magazine, ar.reserve);
    // A target that soaks every round keeps the drill running for the whole window.
    let mut cfg = lib.get("18_recoil_trace").unwrap().clone();
    cfg.params.target_hp = 100000.0;

    // Default: 16 s of held automatic fire = far more than magazine + reserve rounds.
    let mut d = Drill::new(cfg.clone(), &ar, GenrePreset::TacFps);
    assert!(!d.realistic_mag_cap(), "bottomless is the default");
    let mut t = 0u64;
    let mut reloads = 0;
    for _ in 0..(240 * 16) {
        t += 1;
        let f = InputFrame { tick: t, fire: true, reload: true, ..Default::default() };
        let evs = d.step(&f, DT).to_vec();
        reloads += evs.iter().filter(|e| e.kind == EventKind::Reload).count();
    }
    let s = d.snapshot();
    assert_eq!(reloads, 0, "no reload events when bottomless");
    assert!(
        s.shots_fired as u32 > ar.magazine as u32 + ar.reserve as u32,
        "fired {} rounds past mag+reserve {}",
        s.shots_fired,
        ar.magazine as u32 + ar.reserve as u32
    );
    assert_eq!(s.ammo, ar.magazine, "ammo stays at the magazine value");
    assert_eq!(s.ammo_reserve, ar.reserve, "reserve never drains");
    assert!(!s.reloading);
    assert_eq!(s.mag_cap, 0, "snapshot reports bottomless");
    let bottomless_shots = s.shots_fired;

    // Realistic cap on: the same trigger hold empties the magazine and reload events fire.
    let mut d = Drill::new(cfg, &ar, GenrePreset::TacFps);
    d.set_realistic_mag_cap(true);
    assert!(d.realistic_mag_cap());
    assert_eq!(d.snapshot().mag_cap, ar.magazine as u32);
    let mut t = 0u64;
    let mut reloads = 0;
    let mut saw_partial_mag = false;
    for _ in 0..(240 * 8) {
        t += 1;
        let f = InputFrame { tick: t, fire: true, ..Default::default() };
        let evs = d.step(&f, DT).to_vec();
        reloads += evs.iter().filter(|e| e.kind == EventKind::Reload).count();
        let snap = d.snapshot();
        if snap.ammo < ar.magazine && !snap.reloading && snap.shots_fired > 0 {
            saw_partial_mag = true;
        }
    }
    let s = d.snapshot();
    assert!(reloads >= 1, "realistic cap fires reload events");
    assert!(saw_partial_mag, "ammo drops below the magazine before a reload");
    assert!(s.shots_fired < bottomless_shots, "realistic cap fires fewer rounds: {} vs {}", s.shots_fired, bottomless_shots);
    assert!(s.shots_fired as u32 > ar.magazine as u32, "reloads keep the gun running: {}", s.shots_fired);
    assert!(s.ammo_reserve < ar.reserve, "reserve drains");
    assert!(s.ammo <= ar.magazine, "ammo never exceeds the magazine");

    // Toggling the cap off mid-run refills the magazine and restores bottomless.
    d.set_realistic_mag_cap(false);
    let s = d.snapshot();
    assert_eq!(s.mag_cap, 0);
    assert_eq!(s.ammo, ar.magazine);
    assert_eq!(s.ammo_reserve, ar.reserve);
    assert!(!s.reloading);
}

#[test]
fn recoil_library_patterns_are_deterministic_modes() {
    let lib = library();
    let weapons = load_weapons(&lib).unwrap();

    // Mode A - fixed_pattern: rows come straight from the authored spray (yaw, pitch) * scale.
    let heavy = weapons.weapon("cs_rifle_heavy").unwrap();
    assert_eq!(heavy.recoil_model, RecoilModel::FixedPattern);
    let a = build_weapon_pattern(heavy);
    let b = build_weapon_pattern(heavy);
    assert_eq!(a, b);
    assert_eq!(a.len(), heavy.spray.len());
    assert_eq!(a.len(), 30);
    for (i, row) in a.iter().enumerate() {
        assert!(
            (row.0 - heavy.spray[i][1]).abs() < 1e-5 && (row.1 - heavy.spray[i][0]).abs() < 1e-5,
            "fixed pattern row {i} must equal [yaw, pitch] from the file: {row:?}"
        );
    }
    assert!(a[0].0 > 0.0, "first shot kicks up");

    // Mode B - seeded_sway: deterministic per seed, length == sway.shots.
    let swayw = weapons.weapon("cs_rifle_burst").unwrap();
    assert_eq!(swayw.recoil_model, RecoilModel::SeededSway);
    let p1 = build_weapon_pattern(swayw);
    let p2 = build_weapon_pattern(swayw);
    assert_eq!(p1, p2, "seeded sway is reproducible");
    assert_eq!(p1.len(), 28);
    assert!(p1[0].0 > 0.0, "climb starts upward");
    // A different seed must give a different horizontal sway profile.
    let mut other = swayw.sway.unwrap();
    other.seed += 1;
    let p3 = build_sway_pattern(&other, 1.0);
    assert_ne!(p1, p3, "a different seed changes the sway");
    assert_eq!(p3.len(), p1.len());

    // Every weapon in the database builds a finite, non-empty, upward pattern.
    for id in weapons.ids() {
        let w = weapons.weapon(id).unwrap();
        let p = build_weapon_pattern(w);
        assert!(!p.is_empty(), "{}", w.id);
        assert!(p.iter().all(|r| r.0.is_finite() && r.1.is_finite() && r.0 >= 0.0), "{}", w.id);
        assert!(p[0].0 > 0.0, "{}: first shot should climb", w.id);
    }

    // Fixed-pattern weapons differ from each other; the library is not one shared curve.
    let carbine = build_weapon_pattern(weapons.weapon("cs_rifle_carbine").unwrap());
    assert_ne!(a, carbine);

    let fixed = weapons.ids().iter().filter(|id| weapons.weapon(id).unwrap().recoil_model == RecoilModel::FixedPattern).count();
    let sway_n = weapons.ids().iter().filter(|id| weapons.weapon(id).unwrap().recoil_model == RecoilModel::SeededSway).count();
    let legacy = weapons.ids().iter().filter(|id| weapons.weapon(id).unwrap().recoil_model == RecoilModel::Legacy).count();
    assert!(fixed >= 10, "fixed_pattern weapons: {fixed}");
    assert!(sway_n >= 10, "seeded_sway weapons: {sway_n}");
    assert_eq!(legacy, 19, "original 19 weapons stay on the legacy curve");
    assert_eq!(weapons.ids().len(), 66, "19 original + 29 CS-style + 18 Valorant-style");
}

#[test]
fn weapon_falloff_and_rpm_ramp_curves() {
    let lib = library();
    let weapons = load_weapons(&lib).unwrap();
    let pump = weapons.weapon("cs_shotgun_pump").unwrap();
    assert!((pump.falloff_multiplier(0.0) - 1.0).abs() < 1e-6);
    assert!((pump.falloff_multiplier(5.0) - 1.0).abs() < 1e-6);
    assert!((pump.falloff_multiplier(16.0) - 0.25).abs() < 1e-6);
    assert!((pump.falloff_multiplier(40.0) - 0.25).abs() < 1e-6);
    let mid = pump.falloff_multiplier(10.5);
    assert!((mid - 0.625).abs() < 1e-3, "mid falloff {mid}");
    let ar = weapons.weapon("ar_standard").unwrap();
    assert_eq!(ar.falloff_multiplier(100.0), 1.0, "legacy weapons have no falloff");

    let ramp = weapons.weapon("vl_lmg_ramp").unwrap();
    let r0 = ramp.rpm_at(0);
    let r9 = ramp.rpm_at(9);
    assert!(r0 > 600.0 && r0 < 620.0, "first shot rpm {r0}");
    assert!((r9 - 760.0).abs() < 1e-3, "full ramp rpm {r9}");
    assert_eq!(ramp.rpm_at(50), r9, "ramp clamps at the end rpm");
    assert!(r0 < r9);
    assert_eq!(ar.rpm_at(0), ar.rpm);
    assert_eq!(ar.rpm_at(25), ar.rpm);
    assert!(weapons.weapon("vl_lmg_heavy_ramp").unwrap().rpm_at(0) > 720.0);
}

#[test]
fn shotgun_pellets_report_hits_and_damage() {
    let lib = library();
    let weapons = load_weapons(&lib).unwrap();
    let pump = weapons.weapon("cs_shotgun_pump").unwrap();
    assert!(pump.is_multi_pellet());
    let ps = pump.pellets.unwrap();
    assert_eq!(ps.count, 8);
    assert!(!weapons.weapon("ar_standard").unwrap().is_multi_pellet());

    // Single-projectile weapons report one pellet.
    let mut d = build_drill_with_weapon(&lib, "01_static_grid_acquisition", GenrePreset::TacFps, Some("ar_standard")).unwrap();
    idle(&mut d, 0.2);
    let t = d.targets().iter().find(|t| t.visible).expect("target visible").center;
    let mut f = aim_at(&mut d, t);
    f.fire = true;
    let evs = d.step(&f, DT).to_vec();
    assert!(evs.iter().any(|e| e.kind == EventKind::ShotFired), "single-projectile shot fired");
    assert_eq!(d.snapshot().pellets_last, 1);
    assert!(d.snapshot().pellet_hits_last <= 1);

    // Drill 29 with the pump shotgun: an 8-pellet blast at close range lands most pellets.
    let mut d = build_drill(&lib, "29_close_quarters_pellet_snap", GenrePreset::TacFps).unwrap();
    assert_eq!(d.weapon().id, "cs_shotgun_pump");
    let mut shots = 0u32;
    let mut best_hits = 0u32;
    let mut hit_damage_max = 0.0_f32;
    for _ in 0..(240 * 12) {
        let views: Vec<TargetView> = d.targets().iter().copied().filter(|t| t.visible).collect();
        let Some(t) = views.first().copied() else {
            d.step(&frame(d.snapshot().tick), DT);
            continue;
        };
        // Aim just above the centre so part of the cone lands in the head zone.
        let aim = [t.center[0], t.center[1] + t.radius_m * 0.5, t.center[2]];
        let mut f = aim_at(&mut d, aim);
        f.fire = true;
        let evs = d.step(&f, DT).to_vec();
        // Only read the per-shot pellet counters on ticks where a shell actually left the
        // barrel; on cooldown ticks the snapshot still shows the previous shot's readout.
        if evs.iter().any(|e| e.kind == EventKind::ShotFired) {
            shots += 1;
            let s = d.snapshot();
            assert_eq!(s.pellets_last, 8, "an 8-pellet shotgun reports 8 pellets");
            assert!(s.pellet_hits_last <= s.pellets_last, "hits cannot exceed pellets");
            if let Some(h) = evs.iter().find(|e| e.kind == EventKind::Hit) {
                assert!(s.pellet_hits_last >= 1, "a Hit event implies at least one pellet landed");
                let lo = pump.damage * ps.damage_multiplier * 0.25; // falloff floor for the pump
                let hi = 8.0 * pump.damage * ps.damage_multiplier * ps.headshot_multiplier;
                assert!(h.value >= lo - 1e-3 && h.value <= hi + 1e-3, "hit value {} outside {lo}..{hi}", h.value);
                hit_damage_max = hit_damage_max.max(h.value);
            } else {
                assert_eq!(s.pellet_hits_last, 0, "no Hit event means no pellets landed");
            }
            best_hits = best_hits.max(s.pellet_hits_last);
        }
        // Release the trigger for a few ticks so the next pull is a fresh edge.
        for _ in 0..12 {
            d.step(&frame(d.snapshot().tick), DT);
        }
        if shots >= 8 && best_hits >= 6 && hit_damage_max > pump.damage {
            break;
        }
    }
    assert!(shots >= 1, "never fired the shotgun");
    assert!(best_hits >= 4, "close-range pellets should mostly land, best {best_hits}/8");
    assert!(hit_damage_max > pump.damage, "multi-pellet hit deals more than a single pellet: {hit_damage_max}");
    let s = d.snapshot();
    assert!(s.shots_fired > 0 && s.shots_hit > 0, "shotgun hits are tallied");
    assert!(s.score > 0, "pellet hits score");
    let log = d.shots_log();
    assert_eq!(log.len() as u32, s.shots_fired);
    assert!(log.iter().any(|x| x.hit));
}

#[test]
fn alt_fire_burst_and_blast_behave_as_configured() {
    let lib = library();
    let weapons = load_weapons(&lib).unwrap();

    // Classic-style sidearm: alt fire empties a 3-round burst from one key press.
    let classic = weapons.weapon("vl_pistol_classic").unwrap();
    assert!(matches!(classic.alt_fire, Some(AltFireSpec::Burst { rounds: 3, pellets: 1, .. })));
    let mut d = build_drill_with_weapon(&lib, "01_static_grid_acquisition", GenrePreset::TacFps, Some("vl_pistol_classic")).unwrap();
    idle(&mut d, 0.2);
    let press = InputFrame { tick: d.snapshot().tick, weapon_alt: true, ..Default::default() };
    d.step(&press, DT);
    assert_eq!(d.snapshot().shots_fired, 1, "alt burst starts on the same tick as the press");
    assert_eq!(d.snapshot().pellets_last, 1, "burst rounds are single-pellet");
    // Hold alt: the burst must not restart while the key stays down, and finishes on its own.
    for _ in 0..(240 * 2) {
        let f = InputFrame { tick: d.snapshot().tick, weapon_alt: true, ..Default::default() };
        d.step(&f, DT);
    }
    assert_eq!(d.snapshot().shots_fired, 3, "one alt press = exactly three rounds");

    // Compact shotgun: alt fire is a single tighter, harder-hitting blast.
    let compact = weapons.weapon("cs_shotgun_compact").unwrap();
    assert!(matches!(compact.alt_fire, Some(AltFireSpec::Blast { pellets: 8, .. })));
    let mut d = build_drill_with_weapon(&lib, "01_static_grid_acquisition", GenrePreset::TacFps, Some("cs_shotgun_compact")).unwrap();
    idle(&mut d, 0.2);
    let press = InputFrame { tick: d.snapshot().tick, weapon_alt: true, ..Default::default() };
    d.step(&press, DT);
    let s = d.snapshot();
    assert_eq!(s.shots_fired, 1, "blast fires a single shell");
    assert_eq!(s.pellets_last, 8, "blast keeps the 8-pellet count");
    assert!(s.recoil_pitch_deg > 0.0, "blast applies recoil");
    assert_eq!(s.ammo, compact.magazine as u16, "bottomless: alt fire costs no ammo");

    // Auto shotgun: alt fire bursts three shells; each reports its pellet count.
    let auto = weapons.weapon("vl_shotgun_auto").unwrap();
    assert!(matches!(auto.alt_fire, Some(AltFireSpec::Burst { rounds: 3, pellets: 7, .. })));
    let mut d = build_drill_with_weapon(&lib, "01_static_grid_acquisition", GenrePreset::TacFps, Some("vl_shotgun_auto")).unwrap();
    idle(&mut d, 0.2);
    let press = InputFrame { tick: d.snapshot().tick, weapon_alt: true, ..Default::default() };
    d.step(&press, DT);
    assert_eq!(d.snapshot().pellets_last, 7);
    for _ in 0..(240 * 2) {
        let f = frame(d.snapshot().tick);
        d.step(&f, DT);
    }
    assert_eq!(d.snapshot().shots_fired, 3, "auto shotgun alt burst = three shells");
}

#[test]
fn ads_scales_recoil_and_spread() {
    let lib = library();
    let weapons = load_weapons(&lib).unwrap();
    let w = weapons.weapon("cs_rifle_heavy").unwrap();
    assert!(w.ads.recoil_multiplier < 1.0 && w.ads.spread_multiplier < 1.0);

    // Hip fire: first shot kicks up by the first spray row.
    let mut d = build_drill_with_weapon(&lib, "18_recoil_trace", GenrePreset::TacFps, Some("cs_rifle_heavy")).unwrap();
    idle(&mut d, 0.1);
    let f = InputFrame { tick: d.snapshot().tick, fire: true, ..Default::default() };
    d.step(&f, DT);
    let s = d.snapshot();
    let hip_pitch = s.recoil_pitch_deg;
    let hip_spread = s.spread_deg;
    assert!((hip_pitch - w.spray[0][1]).abs() < 1e-3, "hip first kick {hip_pitch} vs {}", w.spray[0][1]);

    // Aim down sights: hold alt_fire for a few ticks before pulling the trigger.
    let mut d = build_drill_with_weapon(&lib, "18_recoil_trace", GenrePreset::TacFps, Some("cs_rifle_heavy")).unwrap();
    idle(&mut d, 0.1);
    for _ in 0..30 {
        let f = InputFrame { tick: d.snapshot().tick, alt_fire: true, ..Default::default() };
        d.step(&f, DT);
    }
    let s = d.snapshot();
    assert!(s.aiming, "aiming flag set while alt_fire is held");
    let ads_spread = s.spread_deg;
    let f = InputFrame { tick: s.tick, alt_fire: true, fire: true, ..Default::default() };
    d.step(&f, DT);
    let s = d.snapshot();
    let ads_pitch = s.recoil_pitch_deg;
    assert!(
        (ads_pitch - hip_pitch * w.ads.recoil_multiplier).abs() < 1e-3,
        "ADS recoil {ads_pitch} vs {hip_pitch} x {}",
        w.ads.recoil_multiplier
    );
    assert!(ads_pitch < hip_pitch, "ADS softens recoil");
    assert!(ads_spread < hip_spread, "ADS tightens spread: {ads_spread} vs {hip_spread}");
    assert!(s.shots_fired == 1, "shot still fires while aiming");
}

/// Per-pellet spread markers: (dx_right_deg, dy_up_deg, landed) for the first pellets_last
/// entries, captured on every tick a shell leaves the barrel. Same scripted aim on the same
/// drill, so two runs must produce byte-identical markers (deterministic cone sampling).
fn pellet_marks_script(lib: &DrillLibrary) -> Vec<(u32, u32, f32, Vec<(f32, f32, bool)>)> {
    let mut d = build_drill(lib, "29_close_quarters_pellet_snap", GenrePreset::TacFps).unwrap();
    let mut out = Vec::new();
    for _ in 0..(240 * 6) {
        let views: Vec<TargetView> = d.targets().iter().copied().filter(|t| t.visible).collect();
        let Some(t) = views.first().copied() else {
            d.step(&frame(d.snapshot().tick), DT);
            continue;
        };
        let mut f = aim_at(&mut d, t.center);
        f.fire = true;
        let evs = d.step(&f, DT).to_vec();
        if evs.iter().any(|e| e.kind == EventKind::ShotFired) {
            let s = d.snapshot();
            let n = (s.pellets_last as usize).min(sim_core::traits::MAX_PELLETS);
            out.push((s.pellets_last, s.pellet_hits_last, s.spread_deg, s.pellet_marks[..n].to_vec()));
        }
        for _ in 0..12 {
            d.step(&frame(d.snapshot().tick), DT);
        }
        if out.len() >= 4 {
            break;
        }
    }
    out
}

#[test]
fn shotgun_pellet_marks_describe_the_cone_and_are_deterministic() {
    let lib = library();
    let a = pellet_marks_script(&lib);
    let b = pellet_marks_script(&lib);
    assert!(a.len() >= 2, "scripted run fired {} shells", a.len());
    assert_eq!(a, b, "pellet cone sampling is deterministic for identical inputs");

    let mut spread_marks = 0u32;
    for (pellets, hits, spread_deg, marks) in &a {
        assert_eq!(*pellets, 8, "pump shotgun fires 8 pellets");
        assert_eq!(marks.len(), 8, "one marker per pellet");
        let landed = marks.iter().filter(|m| m.2).count() as u32;
        assert_eq!(landed, *hits, "landed markers match pellet_hits_last");
        assert!(*hits <= 8);
        for (dx, dy, _) in marks {
            assert!(dx.is_finite() && dy.is_finite(), "marker offsets are finite");
            // Each pellet is inside the effective cone (first-shot + bloom + pellet cone, scaled).
            assert!(dx.abs() <= spread_deg + 1e-3 && dy.abs() <= spread_deg + 1e-3, "marker ({dx}, {dy}) outside cone {spread_deg}");
        }
        // Pellets are spread across the cone, not stacked on one point.
        let distinct = marks.iter().filter(|(dx, dy, _)| dx.abs() + dy.abs() > 0.05).count();
        if distinct >= 2 {
            spread_marks += 1;
        }
    }
    assert!(spread_marks >= 1, "at least one shell had pellets spread over the cone");

    // Single-projectile weapons carry exactly one marker, matching their single hit flag.
    let mut d = build_drill_with_weapon(&lib, "01_static_grid_acquisition", GenrePreset::TacFps, Some("ar_standard")).unwrap();
    idle(&mut d, 0.2);
    let t = d.targets().iter().find(|t| t.visible).expect("target visible").center;
    let mut f = aim_at(&mut d, t);
    f.fire = true;
    let evs = d.step(&f, DT).to_vec();
    assert!(evs.iter().any(|e| e.kind == EventKind::ShotFired));
    let s = d.snapshot();
    assert_eq!(s.pellets_last, 1);
    assert!(s.pellet_marks[0].0.is_finite() && s.pellet_marks[0].1.is_finite());
    assert_eq!(s.pellet_marks[0].2, s.pellet_hits_last == 1, "single marker matches the hit flag");
}
