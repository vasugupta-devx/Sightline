//! Locked shared contracts for all 32 drills.
//!
//! Every drill in Open Tactical Lab is an ordered stream of [`InputFrame`]s fed through
//! [`DrillTrait::step`]. The simulation is fully deterministic: the same config, preset, seed and
//! input frames always produce the same snapshots and events. `sim_core` has **no Godot
//! dependency**, so `cargo test -p sim_core` runs headless in milliseconds.
//!
//! The bridge (`crates/gdext_bridge`) only ever moves the flat, `Copy` types in this file across
//! the FFI boundary.

use crate::config::DrillConfig;

/// Stable identifier for a target inside one drill run.
pub type EntityId = u32;

/// Maximum number of pellets one trigger pull can resolve (stack buffer size for the per-pellet
/// buffers inside the engine and for the HUD impact markers carried in [DrillSnapshot]).
pub const MAX_PELLETS: usize = 32;

/// Number of telemetry axes tracked in [`DrillTrait::axis_scores`].
pub const AXIS_COUNT: usize = 10;

/// Genre preset a drill can be tuned for. All 32 drills support all four presets.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub enum GenrePreset {
    /// Tactical shooters: tight head-lines, short exposures, strong counter-strafe emphasis.
    TacFps,
    /// Hero/arena shooters: more verticality, longer time-to-kill, tracking heavy.
    HeroArena,
    /// Battle royale: mixed distances, projectile travel, zone rotations.
    BattleRoyale,
    /// Extraction shooters: high-damage taps, long sightlines, deliberate resets.
    Extraction,
}

impl GenrePreset {
    /// Lower-case TOML key used in `[presets.<key>]`.
    pub const fn key(self) -> &'static str {
        match self {
            GenrePreset::TacFps => "tac_fps",
            GenrePreset::HeroArena => "hero_arena",
            GenrePreset::BattleRoyale => "battle_royale",
            GenrePreset::Extraction => "extraction",
        }
    }

    /// Display label for the UI.
    pub const fn label(self) -> &'static str {
        match self {
            GenrePreset::TacFps => "Tactical FPS",
            GenrePreset::HeroArena => "Hero Arena",
            GenrePreset::BattleRoyale => "Battle Royale",
            GenrePreset::Extraction => "Extraction",
        }
    }

    pub const ALL: [GenrePreset; 4] = [
        GenrePreset::TacFps,
        GenrePreset::HeroArena,
        GenrePreset::BattleRoyale,
        GenrePreset::Extraction,
    ];
}

/// The 32 drill behaviours the simulation knows how to run. TOML files pick one by its
/// `snake_case` name.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum DrillArchetype {
    /// 01 — Static Grid Acquisition.
    StaticGridAcquisition,
    /// 02 — Micro-Flick Head-Line.
    MicroFlickHeadLine,
    /// 03 — Smooth Linear Tracking.
    SmoothLinearTracking,
    /// 04 — Reactive Strafe Tracking.
    ReactiveStrafeTracking,
    /// 05 — Multi-Target Switching.
    MultiTargetSwitching,
    /// 06 — Angle-Hold Reaction.
    AngleHoldReaction,
    /// 07 — Pre-Aim Pathing (crosshair-placement scoring).
    PreAimPathing,
    /// 08 — Peek & Cover Discipline (jiggle / shoulder / wide swing).
    PeekCoverDiscipline,
    /// 09 — Spatial Audio-to-Angle (3-D cue snap & rotate).
    SpatialAudioToAngle,
    /// 10 — Outnumbered Isolation (1v2 / 1v3 scripted double-peeks).
    OutnumberedIsolation,
    /// 11 — Utility & Flash Turn React (180° / cover turn timing).
    UtilityFlashTurnReact,
    /// 12 — Rapid Cover / Build-Edit Sandbox (hooks the lazy `mod_grid_cover` mod).
    RapidCoverBuildEdit,
    /// 13 — Camera-Offset Peek Advantage (right-hand / lean angle).
    CameraOffsetPeekAdvantage,
    /// 14 — Close-Quarters Burst Confirm.
    CloseQuartersBurstConfirm,
    /// 15 — Verticality & High-Ground Retake.
    VerticalityHighGroundRetake,
    /// 16 — Zone & Third-Party Rotation.
    ZoneThirdPartyRotation,
    /// 17 — Velocity-Gate (Counter-Strafe Deadzone Mastery).
    VelocityGateCounterStrafe,
    /// 18 — Configurable Recoil Trace.
    RecoilTrace,
    /// 19 — Moving-Target Projectile / Lead.
    MovingTargetProjectileLead,
    /// 20 — Cold-Start Diagnostic Gauntlet (3-minute benchmark).
    ColdStartDiagnosticGauntlet,
    /// 21 — Flagship: Long-Range Tap & Reset (30 m – 60 m+).
    LongRangeTapReset,
    /// 22 — Multi-Angle Site Clear (scripted pre-fire chain through a site).
    MultiAngleSiteClear,
    /// 23 — Pistol Round Eco Spam (tap tempo on the service pistol).
    PistolRoundEcoSpam,
    /// 24 - Bolt-Sniper Flick & Re-Zoom (scoped long-range flick with ADS).
    BoltSniperFlickRezoom,
    /// 25 — Smoked Choke Spam & Audio Confirm (audio-cued targets through smoke).
    SmokedChokeSpamAudioConfirm,
    /// 26 — Anti-Trade / Multi-Peek Timing (staggered swing trade window).
    AntiTradeMultiPeekTiming,
    /// 27 — Jiggle-Peek Info & One-Tap Punish (short jiggle exposure).
    JigglePeekInfoOneTapPunish,
    /// 28 — Live Dynamic Recoil Burst Transfer (burst spray onto fresh grid cells).
    LiveDynamicRecoilBurstTransfer,
    /// 29 — Close-Quarters Pellet Snap (short flick, pellet efficiency over click speed).
    CloseQuartersPelletSnap,
    /// 30 — Tight-Angle Ambush & Punish (off-angle doorway / cubby 1-pump + micro-reposition).
    TightAngleAmbushPunish,
    /// 31 — Multi-Entry Choke Hold (2–4 rushers in waves through a narrow lane).
    MultiEntryChokeHold,
    /// 32 — Vertical / Drop-Shot Shotgun Duel (elevated and jump-peek duels).
    VerticalDropShotgunDuel,
}

impl DrillArchetype {
    /// All 32 archetypes in drill-number order.
    pub const ALL: [DrillArchetype; 32] = [
        DrillArchetype::StaticGridAcquisition,
        DrillArchetype::MicroFlickHeadLine,
        DrillArchetype::SmoothLinearTracking,
        DrillArchetype::ReactiveStrafeTracking,
        DrillArchetype::MultiTargetSwitching,
        DrillArchetype::AngleHoldReaction,
        DrillArchetype::PreAimPathing,
        DrillArchetype::PeekCoverDiscipline,
        DrillArchetype::SpatialAudioToAngle,
        DrillArchetype::OutnumberedIsolation,
        DrillArchetype::UtilityFlashTurnReact,
        DrillArchetype::RapidCoverBuildEdit,
        DrillArchetype::CameraOffsetPeekAdvantage,
        DrillArchetype::CloseQuartersBurstConfirm,
        DrillArchetype::VerticalityHighGroundRetake,
        DrillArchetype::ZoneThirdPartyRotation,
        DrillArchetype::VelocityGateCounterStrafe,
        DrillArchetype::RecoilTrace,
        DrillArchetype::MovingTargetProjectileLead,
        DrillArchetype::ColdStartDiagnosticGauntlet,
        DrillArchetype::LongRangeTapReset,
        DrillArchetype::MultiAngleSiteClear,
        DrillArchetype::PistolRoundEcoSpam,
        DrillArchetype::BoltSniperFlickRezoom,
        DrillArchetype::SmokedChokeSpamAudioConfirm,
        DrillArchetype::AntiTradeMultiPeekTiming,
        DrillArchetype::JigglePeekInfoOneTapPunish,
        DrillArchetype::LiveDynamicRecoilBurstTransfer,
        DrillArchetype::CloseQuartersPelletSnap,
        DrillArchetype::TightAngleAmbushPunish,
        DrillArchetype::MultiEntryChokeHold,
        DrillArchetype::VerticalDropShotgunDuel,
    ];

    /// Canonical 1-based drill number (1..=32) of this archetype.
    pub const fn number(self) -> u8 {
        match self {
            DrillArchetype::StaticGridAcquisition => 1,
            DrillArchetype::MicroFlickHeadLine => 2,
            DrillArchetype::SmoothLinearTracking => 3,
            DrillArchetype::ReactiveStrafeTracking => 4,
            DrillArchetype::MultiTargetSwitching => 5,
            DrillArchetype::AngleHoldReaction => 6,
            DrillArchetype::PreAimPathing => 7,
            DrillArchetype::PeekCoverDiscipline => 8,
            DrillArchetype::SpatialAudioToAngle => 9,
            DrillArchetype::OutnumberedIsolation => 10,
            DrillArchetype::UtilityFlashTurnReact => 11,
            DrillArchetype::RapidCoverBuildEdit => 12,
            DrillArchetype::CameraOffsetPeekAdvantage => 13,
            DrillArchetype::CloseQuartersBurstConfirm => 14,
            DrillArchetype::VerticalityHighGroundRetake => 15,
            DrillArchetype::ZoneThirdPartyRotation => 16,
            DrillArchetype::VelocityGateCounterStrafe => 17,
            DrillArchetype::RecoilTrace => 18,
            DrillArchetype::MovingTargetProjectileLead => 19,
            DrillArchetype::ColdStartDiagnosticGauntlet => 20,
            DrillArchetype::LongRangeTapReset => 21,
            DrillArchetype::MultiAngleSiteClear => 22,
            DrillArchetype::PistolRoundEcoSpam => 23,
            DrillArchetype::BoltSniperFlickRezoom => 24,
            DrillArchetype::SmokedChokeSpamAudioConfirm => 25,
            DrillArchetype::AntiTradeMultiPeekTiming => 26,
            DrillArchetype::JigglePeekInfoOneTapPunish => 27,
            DrillArchetype::LiveDynamicRecoilBurstTransfer => 28,
            DrillArchetype::CloseQuartersPelletSnap => 29,
            DrillArchetype::TightAngleAmbushPunish => 30,
            DrillArchetype::MultiEntryChokeHold => 31,
            DrillArchetype::VerticalDropShotgunDuel => 32,
        }
    }

    /// Snake-case name used in TOML (`archetype = "..."`).
    pub const fn snake(self) -> &'static str {
        match self {
            DrillArchetype::StaticGridAcquisition => "static_grid_acquisition",
            DrillArchetype::MicroFlickHeadLine => "micro_flick_head_line",
            DrillArchetype::SmoothLinearTracking => "smooth_linear_tracking",
            DrillArchetype::ReactiveStrafeTracking => "reactive_strafe_tracking",
            DrillArchetype::MultiTargetSwitching => "multi_target_switching",
            DrillArchetype::AngleHoldReaction => "angle_hold_reaction",
            DrillArchetype::PreAimPathing => "pre_aim_pathing",
            DrillArchetype::PeekCoverDiscipline => "peek_cover_discipline",
            DrillArchetype::SpatialAudioToAngle => "spatial_audio_to_angle",
            DrillArchetype::OutnumberedIsolation => "outnumbered_isolation",
            DrillArchetype::UtilityFlashTurnReact => "utility_flash_turn_react",
            DrillArchetype::RapidCoverBuildEdit => "rapid_cover_build_edit",
            DrillArchetype::CameraOffsetPeekAdvantage => "camera_offset_peek_advantage",
            DrillArchetype::CloseQuartersBurstConfirm => "close_quarters_burst_confirm",
            DrillArchetype::VerticalityHighGroundRetake => "verticality_high_ground_retake",
            DrillArchetype::ZoneThirdPartyRotation => "zone_third_party_rotation",
            DrillArchetype::VelocityGateCounterStrafe => "velocity_gate_counter_strafe",
            DrillArchetype::RecoilTrace => "recoil_trace",
            DrillArchetype::MovingTargetProjectileLead => "moving_target_projectile_lead",
            DrillArchetype::ColdStartDiagnosticGauntlet => "cold_start_diagnostic_gauntlet",
            DrillArchetype::LongRangeTapReset => "long_range_tap_reset",
            DrillArchetype::MultiAngleSiteClear => "multi_angle_site_clear",
            DrillArchetype::PistolRoundEcoSpam => "pistol_round_eco_spam",
            DrillArchetype::BoltSniperFlickRezoom => "bolt_sniper_flick_rezoom",
            DrillArchetype::SmokedChokeSpamAudioConfirm => "smoked_choke_spam_audio_confirm",
            DrillArchetype::AntiTradeMultiPeekTiming => "anti_trade_multi_peek_timing",
            DrillArchetype::JigglePeekInfoOneTapPunish => "jiggle_peek_info_one_tap_punish",
            DrillArchetype::LiveDynamicRecoilBurstTransfer => "live_dynamic_recoil_burst_transfer",
            DrillArchetype::CloseQuartersPelletSnap => "close_quarters_pellet_snap",
            DrillArchetype::TightAngleAmbushPunish => "tight_angle_ambush_punish",
            DrillArchetype::MultiEntryChokeHold => "multi_entry_choke_hold",
            DrillArchetype::VerticalDropShotgunDuel => "vertical_drop_shotgun_duel",
        }
    }

    /// Parse the snake-case TOML name.
    pub fn from_snake(s: &str) -> Option<Self> {
        DrillArchetype::ALL.iter().copied().find(|a| a.snake() == s)
    }
}

/// Telemetry axes. Index into [`DrillTrait::axis_scores`] via `axis as usize`.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
#[repr(u8)]
pub enum Axis {
    /// Static and dynamic click accuracy.
    Accuracy = 0,
    /// Time from target exposure to first hit.
    Reaction = 1,
    /// Continuous crosshair discipline while tracking.
    Tracking = 2,
    /// Flick precision (overshoot / undershoot bias).
    Precision = 3,
    /// Target-to-target switching speed.
    Switching = 4,
    /// Crosshair placement while clearing angles.
    AngleClearing = 5,
    /// Counter-strafe velocity-gate discipline.
    CounterStrafe = 6,
    /// Recoil reset discipline between bursts.
    RecoilReset = 7,
    /// Tap cadence vs. reset rhythm at long range.
    TapCadence = 8,
    /// Movement / peek timing discipline.
    Movement = 9,
}

impl Axis {
    pub const ALL: [Axis; AXIS_COUNT] = [
        Axis::Accuracy,
        Axis::Reaction,
        Axis::Tracking,
        Axis::Precision,
        Axis::Switching,
        Axis::AngleClearing,
        Axis::CounterStrafe,
        Axis::RecoilReset,
        Axis::TapCadence,
        Axis::Movement,
    ];

    pub const fn index(self) -> usize {
        self as usize
    }

    pub const fn key(self) -> &'static str {
        match self {
            Axis::Accuracy => "accuracy",
            Axis::Reaction => "reaction",
            Axis::Tracking => "tracking",
            Axis::Precision => "precision",
            Axis::Switching => "switching",
            Axis::AngleClearing => "angle_clearing",
            Axis::CounterStrafe => "counter_strafe",
            Axis::RecoilReset => "recoil_reset",
            Axis::TapCadence => "tap_cadence",
            Axis::Movement => "movement",
        }
    }

    pub const fn label(self) -> &'static str {
        match self {
            Axis::Accuracy => "Accuracy",
            Axis::Reaction => "Reaction",
            Axis::Tracking => "Tracking",
            Axis::Precision => "Flick Precision",
            Axis::Switching => "Target Switching",
            Axis::AngleClearing => "Angle Clearing",
            Axis::CounterStrafe => "Counter-Strafe",
            Axis::RecoilReset => "Recoil Reset",
            Axis::TapCadence => "Tap Cadence",
            Axis::Movement => "Movement",
        }
    }

    pub fn from_key(s: &str) -> Option<Self> {
        Axis::ALL.iter().copied().find(|a| a.key() == s)
    }
}

/// One simulation tick of player input. `delta_counts` is the raw mouse displacement in counts
/// accumulated since the previous tick (the raw-input accumulator never scales it by OS pointer
/// speed). Yaw increases when `delta_counts[0]` is positive (mouse right), pitch increases when
/// `delta_counts[1]` is positive (mouse up, i.e. non-inverted).
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct InputFrame {
    /// Monotonic tick counter, starting at 0. The runner advances it by one per step.
    pub tick: u64,
    /// Monotonic timestamp of the last sample folded into this frame, in microseconds.
    pub timestamp_us: u64,
    /// Raw mouse displacement since the previous frame: `[dx, dy]` in counts.
    pub delta_counts: [f32; 2],
    /// Movement intent: `[forward/back, right/left]`, each in `-1.0..=1.0`.
    pub move_axes: [f32; 2],
    pub jump: bool,
    pub crouch: bool,
    pub fire: bool,
    /// Aim down sights (RMB held).
    pub alt_fire: bool,
    /// Weapon alt-fire trigger (e.g. a shotgun's secondary blast / burst); edge-detected.
    pub weapon_alt: bool,
    pub reload: bool,
    /// Peek lean: `-1.0` = full left, `+1.0` = full right.
    pub lean: f32,
}

/// Flat, `Copy` view of one target for the Godot visuals. Produced once per rendered frame from
/// the runner's pre-allocated buffer (no heap allocation on the hot path).
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct TargetView {
    pub id: EntityId,
    /// World-space centre of the body hit-sphere, in meters.
    pub center: [f32; 3],
    pub radius_m: f32,
    pub hp: f32,
    pub max_hp: f32,
    /// `true` while the target is hittable/rendered. Hidden targets are skipped by the renderer.
    pub visible: bool,
    /// Per-drill sub-axis tag (0 = neutral; gauntlet round / sub-mode / zone index otherwise).
    pub axis_tag: u8,
    /// `true` when this target was announced by a 3-D audio cue (Drill 9).
    pub from_audio_cue: bool,
    /// `true` for the target the drill currently wants the player to engage.
    pub highlighted: bool,
}

/// Event kinds emitted by [`DrillTrait::step`]. Flat and FFI-friendly.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum EventKind {
    DrillStarted = 0,
    DrillFinished = 1,
    TargetSpawned = 2,
    TargetHidden = 3,
    ShotFired = 4,
    Hit = 5,
    Kill = 6,
    Miss = 7,
    Reload = 8,
    AudioCue = 9,
    Flash = 10,
    ZoneChanged = 11,
    VelocityBlocked = 12,
    ResetReady = 13,
    SubRoundDone = 14,
}

/// One event emitted during a step. `value` carries the kind-specific scalar (reaction ms, damage,
/// cue azimuth, etc.).
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct DrillEvent {
    pub kind: EventKind,
    pub tick: u64,
    pub target_id: EntityId,
    pub value: f32,
    pub hit: bool,
    pub headshot: bool,
    pub on_target: bool,
    pub azimuth_deg: f32,
}

impl DrillEvent {
    /// A zeroed event of `kind` at `tick`.
    pub fn new(kind: EventKind, tick: u64) -> Self {
        Self {
            kind,
            tick,
            target_id: 0,
            value: 0.0,
            hit: false,
            headshot: false,
            on_target: false,
            azimuth_deg: 0.0,
        }
    }
}

/// Lightweight snapshot of the whole drill, emitted once per tick to the HUD.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct DrillSnapshot {
    pub tick: u64,
    pub elapsed_ms: u32,
    pub time_remaining_ms: u32,
    pub finished: bool,

    pub score: u32,
    pub shots_fired: u32,
    pub shots_hit: u32,
    pub heads_hit: u32,
    pub targets_killed: u32,
    /// Number of targets currently visible (hittable).
    pub targets_alive: u32,
    pub combo: u32,
    pub best_combo: u32,

    // --- crosshair / player ---
    pub yaw_deg: f32,
    pub pitch_deg: f32,
    pub eye_pos: [f32; 3],
    pub player_speed_mps: f32,
    /// `true` while the player is inside the counter-strafe deadzone.
    pub speed_gate_ok: bool,
    /// Extra cone half-angle from bloom + movement, in degrees (weapon base spread excluded).
    pub bloom_deg: f32,
    /// Total cone half-angle that will be applied to the next shot, in degrees.
    pub spread_deg: f32,
    pub aiming: bool,

    // --- weapon / recoil ---
    pub ammo: u16,
    pub ammo_reserve: u16,
    pub reloading: bool,
    /// Current cumulative recoil applied to the aim, in degrees (pitch, yaw).
    pub recoil_pitch_deg: f32,
    pub recoil_yaw_deg: f32,
    /// 0..=1 recoil reset progress (1 = fully reset / ready for a precise shot).
    pub recoil_reset: f32,
    /// Milliseconds since the last shot while the trigger is released (0 if never fired).
    pub reset_timing_ms: f32,
    /// Milliseconds until the recoil finishes resetting (0 when ready).
    pub reset_ready_ms: f32,
    /// `true` while the live reset timing sits inside the drill's ideal reset window (Drill 21).
    pub reset_window_ok: bool,
    /// Rolling taps-per-minute cadence (Drill 21 HUD).
    pub tap_cadence_rpm: f32,

    // --- last shot results ---
    pub last_shot_hit: bool,
    pub last_hit_head: bool,
    pub last_reaction_ms: f32,
    pub last_damage: f32,
    /// `true` when the crosshair is currently over a visible target.
    pub on_target: bool,

    // --- drill progress ---
    pub sub_round: u32,
    pub sub_rounds_total: u32,
    /// Active cue azimuth in degrees relative to the player's yaw (`+` = right). Only valid when
    /// `has_cue` is set.
    pub has_cue: bool,
    pub cue_azimuth_deg: f32,
    pub zone_index: u32,
    /// `true` while a flash has the player's vision fully/partially obscured (Drill 11).
    pub flashed: bool,

    // --- weapon capacity / pellet results (v0.4) ---
    /// Magazine capacity announced to the HUD (`0` when bottomless ammo is active, in which
    /// case the HUD hides ammo/reload counters).
    pub mag_cap: u32,
    /// Pellets fired by the most recent trigger pull (`1` for single-projectile weapons).
    pub pellets_last: u32,
    /// Pellets from the most recent trigger pull that hit a target.
    pub pellet_hits_last: u32,
    /// Per-pellet spread markers of the most recent trigger pull: (dx_right_deg, dy_up_deg,
    /// landed) relative to the aim ray before the cone sample, for the first pellets_last
    /// entries. All zeros before the first shot.
    pub pellet_marks: [(f32, f32, bool); MAX_PELLETS],
}

impl Default for DrillSnapshot {
    fn default() -> Self {
        Self {
            tick: 0,
            elapsed_ms: 0,
            time_remaining_ms: 0,
            finished: false,
            score: 0,
            shots_fired: 0,
            shots_hit: 0,
            heads_hit: 0,
            targets_killed: 0,
            targets_alive: 0,
            combo: 0,
            best_combo: 0,
            yaw_deg: 0.0,
            pitch_deg: 0.0,
            eye_pos: [0.0; 3],
            player_speed_mps: 0.0,
            speed_gate_ok: true,
            bloom_deg: 0.0,
            spread_deg: 0.0,
            aiming: false,
            ammo: 0,
            ammo_reserve: 0,
            reloading: false,
            recoil_pitch_deg: 0.0,
            recoil_yaw_deg: 0.0,
            recoil_reset: 1.0,
            reset_timing_ms: 0.0,
            reset_ready_ms: 0.0,
            reset_window_ok: false,
            tap_cadence_rpm: 0.0,
            last_shot_hit: false,
            last_hit_head: false,
            last_reaction_ms: 0.0,
            last_damage: 0.0,
            on_target: false,
            sub_round: 0,
            sub_rounds_total: 0,
            has_cue: false,
            cue_azimuth_deg: 0.0,
            zone_index: 0,
            flashed: false,
            mag_cap: 0,
            pellets_last: 0,
            pellet_hits_last: 0,
            pellet_marks: [(0.0, 0.0, false); MAX_PELLETS],
        }
    }
}

/// The single trait every drill implements. Implementations live in `sim_core::engine::Drill`.
///
/// Contract guarantees relied on by `gdext_bridge` and the HUD:
/// - [`step`](DrillTrait::step) is allocation-free after construction and never blocks or does I/O.
/// - Events returned from `step` stay valid until the next call to `step` or `reset`.
/// - Once `snapshot().finished` is `true`, further `step` calls are no-ops.
pub trait DrillTrait: Send {
    /// Which of the 32 behaviours this instance runs.
    fn archetype(&self) -> DrillArchetype;
    /// The genre preset currently applied.
    fn preset(&self) -> GenrePreset;
    /// The locked configuration this drill was built from.
    fn config(&self) -> &DrillConfig;

    /// Restart the drill from tick 0: clears scores, targets, recoil and event buffers.
    fn reset(&mut self);

    /// Bottomless magazine toggle: when `false` (the default) reloads are disabled and ammo
    /// never runs out; when `true` the magazine, reserve and reload flow are simulated.
    fn set_realistic_mag_cap(&mut self, enabled: bool);

    /// `true` when the realistic magazine / reload cap is active.
    fn realistic_mag_cap(&self) -> bool;

    /// Switch genre preset (implies [`reset`](DrillTrait::reset)).
    fn set_preset(&mut self, preset: GenrePreset);

    /// Advance the simulation by `dt_s` seconds (the runner uses a fixed 1/240 s tick; any
    /// positive `dt_s` is accepted and clamped to 0.1 s).
    fn step(&mut self, input: &InputFrame, dt_s: f32) -> &[DrillEvent];

    /// Current HUD snapshot.
    fn snapshot(&self) -> DrillSnapshot;

    /// Current targets for the renderer.
    fn targets(&self) -> &[TargetView];

    /// Per-axis performance scores (0..=100), indexed by `Axis::index`.
    fn axis_scores(&self) -> [f32; AXIS_COUNT];
}
