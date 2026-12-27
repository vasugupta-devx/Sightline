//! Locked public API manifest (v1) shared by the Rust bridge and the GDScript client.
//!
//! [`manifest()`] renders the canonical text of `godot/bridge_api.txt` from the [`MEMBERS`] table
//! below. The unit test at the bottom of this file asserts that the rendered manifest and the
//! checked-in `godot/bridge_api.txt` contain the exact same member lines in the same order, so the
//! three node classes, the GDScript callers and the contract test can never drift apart silently.

/// One public member of a bridge class.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Member {
    /// Godot class name (`InputCalNode`, `DrillRunnerNode`, `TelemetryNode`).
    pub class: &'static str,
    /// Method or signal name as seen from GDScript.
    pub name: &'static str,
    /// `true` for `signal Class.name(args)` lines, `false` for methods.
    pub is_signal: bool,
    /// Full manifest line, byte-for-byte identical to the line in `godot/bridge_api.txt`.
    pub line: &'static str,
}

/// The three classes exposed by the GDExtension, in manifest order.
pub const CLASSES: [&str; 3] = ["InputCalNode", "DrillRunnerNode", "TelemetryNode"];

/// Header comment block written at the top of the canonical manifest.
pub const HEADER: [&str; 5] = [
    "# Open Tactical Lab — gdext_bridge public API manifest (v1)",
    "# Locked contract between crates/gdext_bridge (Rust) and godot/ (GDScript).",
    "# Format: Class.member(args) -> return   |  signal Class.name(args)",
    "# The Rust contract test asserts this file matches `gdext_bridge::contract::manifest()`.",
    "# GDScript must only call members listed here.",
];

macro_rules! method {
    ($class:literal, $name:literal, $line:literal) => {
        Member { class: $class, name: $name, is_signal: false, line: $line }
    };
}

macro_rules! signal {
    ($class:literal, $name:literal, $line:literal) => {
        Member { class: $class, name: $name, is_signal: true, line: $line }
    };
}

/// Every public member, in manifest order.
pub const MEMBERS: &[Member] = &[
    // --- InputCalNode ---
    method!("InputCalNode", "list_games", "InputCalNode.list_games() -> String"),
    method!("InputCalNode", "get_game", "InputCalNode.get_game(game_id: String) -> String"),
    method!("InputCalNode", "convert_sens", "InputCalNode.convert_sens(game_from: String, sens_from: float, game_to: String) -> float"),
    method!("InputCalNode", "to_cm360", "InputCalNode.to_cm360(game_id: String, sens: float, dpi: float, zoom: float) -> String"),
    method!("InputCalNode", "from_cm360", "InputCalNode.from_cm360(game_id: String, cm360: float, dpi: float) -> float"),
    method!("InputCalNode", "ads_multiplier", "InputCalNode.ads_multiplier(hip_hfov_deg: float, zoom: float, mdm_percent: float) -> float"),
    method!("InputCalNode", "fov_vfov", "InputCalNode.fov_vfov(hfov_deg: float, aspect_w: float, aspect_h: float) -> float"),
    method!("InputCalNode", "fov_hfov", "InputCalNode.fov_hfov(vfov_deg: float, aspect_w: float, aspect_h: float) -> float"),
    method!("InputCalNode", "export_config", "InputCalNode.export_config(game_id: String, sens: float, dpi: float, zoom: float, mdm_percent: float, hip_hfov_deg: float) -> String"),
    method!("InputCalNode", "set_custom_m_yaw", "InputCalNode.set_custom_m_yaw(m_yaw: float) -> void"),
    method!("InputCalNode", "get_effective_dpi", "InputCalNode.get_effective_dpi() -> float"),
    method!("InputCalNode", "dpi_start", "InputCalNode.dpi_start(nominal_dpi: float, pass_distances_cm: PackedFloat32Array) -> String"),
    method!("InputCalNode", "dpi_submit_pass", "InputCalNode.dpi_submit_pass(counts_x: float, counts_y: float, lateral_drift_cm: float) -> String"),
    method!("InputCalNode", "dpi_cancel", "InputCalNode.dpi_cancel() -> void"),
    method!("InputCalNode", "dpi_state", "InputCalNode.dpi_state() -> String"),
    method!("InputCalNode", "raw_push", "InputCalNode.raw_push(dx: float, dy: float, timestamp_us: int) -> void"),
    method!("InputCalNode", "raw_drain", "InputCalNode.raw_drain(now_us: int) -> PackedFloat32Array"),
    method!("InputCalNode", "raw_reset", "InputCalNode.raw_reset() -> void"),
    // --- DrillRunnerNode ---
    method!("DrillRunnerNode", "list_drills", "DrillRunnerNode.list_drills() -> String"),
    method!("DrillRunnerNode", "list_weapons", "DrillRunnerNode.list_weapons() -> String"),
    method!("DrillRunnerNode", "set_weapon", "DrillRunnerNode.set_weapon(weapon_id: String) -> void"),
    method!("DrillRunnerNode", "set_realistic_mag_cap", "DrillRunnerNode.set_realistic_mag_cap(enabled: bool) -> void"),
    method!("DrillRunnerNode", "configure", "DrillRunnerNode.configure(drill_id: String, preset: String) -> bool"),
    method!("DrillRunnerNode", "reset", "DrillRunnerNode.reset() -> void"),
    method!("DrillRunnerNode", "set_aim_model", "DrillRunnerNode.set_aim_model(deg_per_count: float) -> void"),
    method!("DrillRunnerNode", "advance", "DrillRunnerNode.advance(delta_s: float, dx_counts: float, dy_counts: float, move_fwd: float, move_strafe: float, buttons: int) -> void"),
    method!("DrillRunnerNode", "get_snapshot", "DrillRunnerNode.get_snapshot() -> PackedFloat32Array"),
    method!("DrillRunnerNode", "get_pellet_marks", "DrillRunnerNode.get_pellet_marks() -> String"),
    method!("DrillRunnerNode", "get_targets", "DrillRunnerNode.get_targets() -> PackedFloat32Array"),
    method!("DrillRunnerNode", "get_axis_scores", "DrillRunnerNode.get_axis_scores() -> PackedFloat32Array"),
    method!("DrillRunnerNode", "get_result_json", "DrillRunnerNode.get_result_json() -> String"),
    method!("DrillRunnerNode", "shots_json", "DrillRunnerNode.shots_json() -> String"),
    method!("DrillRunnerNode", "get_drill_meta", "DrillRunnerNode.get_drill_meta() -> String"),
    method!("DrillRunnerNode", "current_drill_id", "DrillRunnerNode.current_drill_id() -> String"),
    method!("DrillRunnerNode", "is_configured", "DrillRunnerNode.is_configured() -> bool"),
    method!("DrillRunnerNode", "is_finished", "DrillRunnerNode.is_finished() -> bool"),
    signal!("DrillRunnerNode", "drill_event", "signal DrillRunnerNode.drill_event(kind: int, target_id: int, value: float, flags: int)"),
    signal!("DrillRunnerNode", "drill_finished", "signal DrillRunnerNode.drill_finished(score: int)"),
    // --- TelemetryNode ---
    method!("TelemetryNode", "open", "TelemetryNode.open(db_path: String) -> bool"),
    method!("TelemetryNode", "close", "TelemetryNode.close() -> void"),
    method!("TelemetryNode", "is_open", "TelemetryNode.is_open() -> bool"),
    method!("TelemetryNode", "flush", "TelemetryNode.flush() -> bool"),
    method!("TelemetryNode", "log_session", "TelemetryNode.log_session(json: String) -> int"),
    method!("TelemetryNode", "query_recent", "TelemetryNode.query_recent(limit: int) -> String"),
    method!("TelemetryNode", "query_baselines", "TelemetryNode.query_baselines(days: int) -> String"),
    method!("TelemetryNode", "recommend", "TelemetryNode.recommend() -> String"),
    method!("TelemetryNode", "query_session_shots", "TelemetryNode.query_session_shots(session_id: int) -> String"),
    method!("TelemetryNode", "sens_report", "TelemetryNode.sens_report(request_json: String) -> String"),
];

/// Number of public members in the manifest.
pub const MEMBER_COUNT: usize = MEMBERS.len();

/// Look up a member by class and name.
pub fn find(class: &str, name: &str) -> Option<&'static Member> {
    MEMBERS.iter().find(|m| m.class == class && m.name == name)
}

/// All members of one class, in manifest order.
pub fn members_of(class: &str) -> impl Iterator<Item = &'static Member> + '_ {
    MEMBERS.iter().filter(move |m| m.class == class)
}

/// Render the canonical manifest text (`godot/bridge_api.txt`).
pub fn manifest() -> String {
    let mut out = String::new();
    for line in HEADER {
        out.push_str(line);
        out.push('\n');
    }
    for class in CLASSES {
        out.push('\n');
        out.push_str(&format!("# --- {class} (extends Node) ---\n"));
        for member in members_of(class) {
            out.push_str(member.line);
            out.push('\n');
        }
    }
    out
}

/// Normalise manifest text for comparison: trim trailing whitespace, drop blank lines and
/// `#` comment lines. The remaining lines are the contract that must match exactly, in order.
pub fn normalize(text: &str) -> Vec<String> {
    text.lines()
        .map(|l| l.trim_end())
        .filter(|l| !l.is_empty() && !l.starts_with('#'))
        .map(str::to_string)
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashSet;

    /// The checked-in manifest file, compiled into the crate so path mistakes are build errors.
    pub const API_FILE: &str = include_str!("../../../godot/bridge_api.txt");

    #[test]
    fn manifest_matches_checked_in_bridge_api_txt() {
        let from_file = normalize(API_FILE);
        let from_code = normalize(&manifest());
        assert_eq!(
            from_code.len(),
            from_file.len(),
            "line count differs: code {} vs file {}",
            from_code.len(),
            from_file.len()
        );
        for (i, (a, b)) in from_code.iter().zip(from_file.iter()).enumerate() {
            assert_eq!(a, b, "manifest line {} differs", i + 1);
        }
        assert_eq!(from_code, from_file);
    }

    #[test]
    fn manifest_counts_and_unique_names() {
        // Locked split: 18 + 20 + 10 = 48 manifest lines = 46 methods + 2 signals.
        assert_eq!(MEMBER_COUNT, 48, "manifest lines");
        assert_eq!(members_of("InputCalNode").count(), 18);
        assert_eq!(members_of("DrillRunnerNode").count(), 20);
        assert_eq!(members_of("TelemetryNode").count(), 10);
        assert_eq!(MEMBERS.iter().filter(|m| !m.is_signal).count(), 46, "46 methods");
        assert_eq!(MEMBERS.iter().filter(|m| m.is_signal).count(), 2, "2 signals");
        let signals: Vec<&str> = MEMBERS.iter().filter(|m| m.is_signal).map(|m| m.name).collect();
        assert_eq!(signals, vec!["drill_event", "drill_finished"]);
        let mut seen = HashSet::new();
        for m in MEMBERS {
            assert!(CLASSES.contains(&m.class), "{} has unknown class {}", m.name, m.class);
            assert!(seen.insert((m.class, m.name)), "duplicate member {}.{}", m.class, m.name);
            // The declared class/name must agree with the rendered line.
            let expected_prefix = if m.is_signal {
                format!("signal {}.{m}(", m.class, m = m.name)
            } else {
                format!("{}.{m}(", m.class, m = m.name)
            };
            assert!(m.line.starts_with(&expected_prefix), "line `{}` does not start with `{expected_prefix}`", m.line);
            assert!(m.line.ends_with(')') || m.line.contains(") -> "), "line `{}` has no closing paren", m.line);
            assert!(find(m.class, m.name).is_some());
        }
        assert!(find("DrillRunnerNode", "nope").is_none());
        assert!(find("InputCalNode", "drill_finished").is_none(), "signal must not be found as a method of another class");
        assert!(find("DrillRunnerNode", "drill_finished").unwrap().is_signal);
        assert!(!find("DrillRunnerNode", "advance").unwrap().is_signal);
    }

    #[test]
    fn canonical_manifest_round_trips_through_normalize() {
        let text = manifest();
        assert_eq!(normalize(&text), normalize(API_FILE));
        assert!(text.ends_with('\n'));
        assert!(text.contains("# --- InputCalNode (extends Node) ---"));
        assert!(text.contains("# --- DrillRunnerNode (extends Node) ---"));
        assert!(text.contains("# --- TelemetryNode (extends Node) ---"));
    }
}
