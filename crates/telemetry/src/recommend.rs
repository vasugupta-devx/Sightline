//! Diagnostic Recommender: turns rolling axis baselines into three drill suggestions.
//!
//! * With no sessions in the window, three onboarding drills are returned with weight `1.0`.
//! * Otherwise the three weakest axes (lowest average score, ties broken by fewer samples and
//!   then `Axis` enum order) are mapped to their home drill. Weight is
//!   `clamp(1 - score / 100, 0.05, 1.0)` so a weaker axis nudges its drill higher.

use crate::model::{
    AxisBaseline, AxisRank, BaselinesResponse, RecommendResponse, Recommendation, AXIS_COUNT,
    RECOMMEND_WINDOW_DAYS,
};

/// All 32 drill ids and titles, in drill-number order.
pub const DRILL_TITLES: [(&str, &str); 32] = [
    ("01_static_grid_acquisition", "Static Grid Acquisition"),
    ("02_micro_flick_head_line", "Micro-Flick Head-Line"),
    ("03_smooth_linear_tracking", "Smooth Linear Tracking"),
    ("04_reactive_strafe_tracking", "Reactive Strafe Tracking"),
    ("05_multi_target_switching", "Multi-Target Switching"),
    ("06_angle_hold_reaction", "Angle-Hold Reaction"),
    ("07_pre_aim_pathing", "Pre-Aim Pathing"),
    ("08_peek_cover_discipline", "Peek & Cover Discipline"),
    ("09_spatial_audio_to_angle", "Spatial Audio-to-Angle"),
    ("10_outnumbered_isolation", "Outnumbered Isolation"),
    ("11_utility_flash_turn_react", "Utility & Flash Turn React"),
    ("12_rapid_cover_build_edit", "Rapid Cover Build-Edit Sandbox"),
    ("13_camera_offset_peek_advantage", "Camera-Offset Peek Advantage"),
    ("14_close_quarters_burst_confirm", "Close-Quarters Burst Confirm"),
    ("15_verticality_high_ground_retake", "Verticality & High-Ground Retake"),
    ("16_zone_third_party_rotation", "Zone & Third-Party Rotation"),
    ("17_velocity_gate_counter_strafe", "Velocity-Gate (Counter-Strafe Deadzone Mastery)"),
    ("18_recoil_trace", "Configurable Recoil Trace"),
    ("19_moving_target_projectile_lead", "Moving-Target Projectile Lead"),
    ("20_cold_start_diagnostic_gauntlet", "Cold-Start Diagnostic Gauntlet"),
    ("21_long_range_tap_reset", "Long-Range Tap & Reset"),
    ("22_multi_angle_site_clear", "Multi-Angle Site Clear (Pre-Fire Chain)"),
    ("23_pistol_round_eco_spam", "Pistol Round Eco Spam (Tap Tempo)"),
    ("24_bolt_sniper_flick_rezoom", "Bolt-Sniper Flick & Re-Zoom"),
    ("25_smoked_choke_spam_audio_confirm", "Smoked Choke Spam & Audio Confirm"),
    ("26_anti_trade_multi_peek_timing", "Anti-Trade / Multi-Peek Timing"),
    ("27_jiggle_peek_info_one_tap_punish", "Jiggle-Peek Info & One-Tap Punish"),
    ("28_live_dynamic_recoil_burst_transfer", "Live Dynamic Recoil Burst Transfer"),
    ("29_close_quarters_pellet_snap", "Close-Quarters Pellet Snap"),
    ("30_tight_angle_ambush_punish", "Tight-Angle Ambush & Punish"),
    ("31_multi_entry_choke_hold", "Multi-Entry Choke Hold"),
    ("32_vertical_drop_shotgun_duel", "Vertical / Drop-Shot Shotgun Duel"),
];

/// Axis key → home drill id for that axis.
pub fn drill_for_axis(axis: &str) -> &'static str {
    match axis {
        "accuracy" => "01_static_grid_acquisition",
        "reaction" => "06_angle_hold_reaction",
        "tracking" => "03_smooth_linear_tracking",
        "precision" => "02_micro_flick_head_line",
        "switching" => "05_multi_target_switching",
        "angle_clearing" => "07_pre_aim_pathing",
        "counter_strafe" => "17_velocity_gate_counter_strafe",
        "recoil_reset" => "18_recoil_trace",
        "tap_cadence" => "21_long_range_tap_reset",
        "movement" => "08_peek_cover_discipline",
        _ => "01_static_grid_acquisition",
    }
}

/// Title of a drill id from the embedded table.
pub fn drill_title(drill_id: &str) -> &'static str {
    DRILL_TITLES
        .iter()
        .find(|(id, _)| *id == drill_id)
        .map(|(_, title)| *title)
        .unwrap_or("Unknown Drill")
}

/// Onboarding picks when the window holds no sessions: `(drill_id, axis_key)`.
pub const ONBOARDING: [(&str, &str); 3] = [
    ("01_static_grid_acquisition", "accuracy"),
    ("17_velocity_gate_counter_strafe", "counter_strafe"),
    ("21_long_range_tap_reset", "tap_cadence"),
];

fn axis_label(axis: &str) -> &'static str {
    crate::model::AXES
        .iter()
        .find(|(k, _)| *k == axis)
        .map(|(_, l)| *l)
        .unwrap_or("Unknown")
}

/// Build the recommendation response from the 7-day baselines.
pub fn recommend_from(baselines: &BaselinesResponse) -> RecommendResponse {
    // Rank every axis weakest first. Missing axes are treated as score 0 with 0 samples.
    let mut ranked: Vec<(usize, &'static str, &'static str, f32, u32)> = Vec::with_capacity(AXIS_COUNT);
    for (i, (key, label)) in crate::model::AXES.iter().enumerate() {
        let row: Option<&AxisBaseline> = baselines.axes.iter().find(|a| a.axis == *key);
        let (score, samples) = row.map(|a| (a.avg, a.samples)).unwrap_or((0.0, 0));
        ranked.push((i, key, label, if score.is_finite() { score } else { 0.0 }, samples));
    }
    ranked.sort_by(|a, b| {
        a.3.total_cmp(&b.3)
            .then(a.4.cmp(&b.4))
            .then(a.0.cmp(&b.0))
    });
    let axes: Vec<AxisRank> = ranked
        .iter()
        .map(|(_, key, label, score, samples)| AxisRank {
            axis: (*key).to_string(),
            label: (*label).to_string(),
            score: *score,
            samples: *samples,
        })
        .collect();

    if baselines.session_count == 0 {
        let recommendations = ONBOARDING
            .iter()
            .map(|(drill_id, axis)| Recommendation {
                drill_id: (*drill_id).to_string(),
                title: drill_title(drill_id).to_string(),
                axis: (*axis).to_string(),
                axis_label: axis_label(axis).to_string(),
                reason: "Onboarding pick — finish a baseline session to personalise recommendations from your last 7 days."
                    .to_string(),
                weight: 1.0,
            })
            .collect();
        return RecommendResponse {
            baselines_days: baselines.days.max(1),
            session_count: 0,
            axes,
            recommendations,
        };
    }

    let recommendations = ranked
        .iter()
        .take(3)
        .map(|(_, key, label, score, samples)| {
            let drill_id = drill_for_axis(key);
            let weight = (1.0 - score / 100.0).clamp(0.05, 1.0);
            let reason = if *samples == 0 {
                format!(
                    "{label} has no samples in the last {} days — run a drill that measures it to complete your profile.",
                    baselines.days
                )
            } else {
                format!(
                    "{label} averages {:.0}/100 over {} session(s) in the last {} days — one of your three weakest axes.",
                    score, samples, baselines.days
                )
            };
            Recommendation {
                drill_id: drill_id.to_string(),
                title: drill_title(drill_id).to_string(),
                axis: (*key).to_string(),
                axis_label: (*label).to_string(),
                reason,
                weight,
            }
        })
        .collect();

    RecommendResponse {
        baselines_days: baselines.days.max(1),
        session_count: baselines.session_count,
        axes,
        recommendations,
    }
}

/// Default window used by [`recommend_from`] callers.
pub const WINDOW_DAYS: u32 = RECOMMEND_WINDOW_DAYS;
