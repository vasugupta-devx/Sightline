//! The deterministic drill engine: one concrete [`Drill`] type that implements all 32 archetypes.
//!
//! Every tick is a pure function of `(state, input, dt)`. Triggers are edge-detected from the
//! per-tick `fire` flag by the engine itself (the bridge repeats the held state on every sub-tick
//! of one `advance()` call).
//!
//! Coordinates: +Y up, the player looks down -Z at yaw 0, positive yaw turns right, positive pitch
//! looks up. Target positions are stored in world space (meters).

use crate::ballistics::{
    add, aim_basis, angular_error_deg, build_weapon_pattern, dist, dot, normalize, ray_sphere,
    recoil_curve, sample_cone_biased, scale, sub, wrap_deg,
};
use crate::config::{DrillConfig, EffectiveConfig};
use crate::rng::Rng;
use crate::traits::*;
use crate::weapons::{AltFireSpec, FireMode, Weapon};

pub const EYE_HEIGHT_STAND: f32 = 1.62;
pub const EYE_HEIGHT_CROUCH: f32 = 1.12;
const MOVE_SPEED: f32 = 5.4;
const CROUCH_SPEED: f32 = 2.4;
const MOVE_ACCEL: f32 = 65.0;
const MOVE_FRICTION: f32 = 50.0;
const JUMP_SPEED: f32 = 4.6;
const GRAVITY: f32 = 12.0;
/// Firing a non-auto weapon at or above this recoil-reset progress counts as a disciplined reset.
pub const RESET_DISCIPLINE_THRESHOLD: f32 = 0.85;
/// Extra grace on top of the ideal reset time during which the reset window still counts (ms).
pub const RESET_WINDOW_GRACE_MS: f32 = 160.0;
/// Audio cue lead time before the cue target becomes visible (seconds, scaled by script speed).
const AUDIO_CUE_LEAD_S: f32 = 0.40;
/// Maximum number of shot records kept per run for telemetry logging.
const SHOT_LOG_CAP: usize = 4096;
/// Default aim model when the bridge has not configured a game sensitivity: 1.0 CS2 sensitivity.
pub const DEFAULT_DEG_PER_COUNT: f32 = 0.022;
/// Fraction of the target radius above the ball centre that counts as the head zone.
/// Targets are one smooth sphere; the upper cap (hit point y >= centre + frac * radius) is
/// the headshot region, the rest is the body.
pub const HEAD_ZONE_FRAC: f32 = 0.5;

/// Sub-modes of the flagship Drill #21.
pub const LONG_RANGE_SUB_MODES: [&str; 4] = ["one_tap_50m", "two_round_burst", "long_lane_duel", "tap_cadence"];

/// Mini-rounds of the Cold-Start Diagnostic Gauntlet (Drill #20). Rounds beyond six repeat this
/// table in order.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MiniKind {
    Grid,
    Flick,
    Track,
    Peek,
    Gate,
    LongTap,
}

impl MiniKind {
    pub const ALL: [MiniKind; 6] = [
        MiniKind::Grid,
        MiniKind::Flick,
        MiniKind::Track,
        MiniKind::Peek,
        MiniKind::Gate,
        MiniKind::LongTap,
    ];

    pub fn from_round(round: u32) -> Self {
        MiniKind::ALL[(round as usize) % MiniKind::ALL.len()]
    }

    /// Primary axis measured by this mini-round.
    pub fn axis(self) -> Axis {
        match self {
            MiniKind::Grid => Axis::Accuracy,
            MiniKind::Flick => Axis::Precision,
            MiniKind::Track => Axis::Tracking,
            MiniKind::Peek => Axis::Reaction,
            MiniKind::Gate => Axis::CounterStrafe,
            MiniKind::LongTap => Axis::TapCadence,
        }
    }

    /// Drill recommended when this mini-round is one of the three weakest.
    pub fn recommended_drill(self) -> &'static str {
        match self {
            MiniKind::Grid => "01_static_grid_acquisition",
            MiniKind::Flick => "02_micro_flick_head_line",
            MiniKind::Track => "03_smooth_linear_tracking",
            MiniKind::Peek => "06_angle_hold_reaction",
            MiniKind::Gate => "17_velocity_gate_counter_strafe",
            MiniKind::LongTap => "21_long_range_tap_reset",
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            MiniKind::Grid => "Static Grid",
            MiniKind::Flick => "Flick Line",
            MiniKind::Track => "Tracking",
            MiniKind::Peek => "Angle Peek",
            MiniKind::Gate => "Velocity Gate",
            MiniKind::LongTap => "Long-Range Tap",
        }
    }
}

/// One weak axis reported by the gauntlet result.
#[derive(Clone, Debug, PartialEq)]
pub struct WeakAxis {
    pub axis: Axis,
    pub score: f32,
    pub drill_id: &'static str,
}

/// Per-shot record kept for telemetry logging and post-run analysis.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ShotRecord {
    pub index: u32,
    pub target_id: EntityId,
    pub hit: bool,
    pub headshot: bool,
    pub reaction_ms: f32,
    pub error_deg: f32,
    pub reset_ms: f32,
    pub distance_m: f32,
    pub moving: bool,
    pub on_target: bool,
    /// Signed horizontal yaw overshoot in degrees at the moment of the shot: positive when the
    /// crosshair travelled past the target (in the direction of the flick since the previous
    /// shot), negative when it stopped short. Zero when no target was resolved or the flick was
    /// too small to have a direction.
    pub overshoot_deg: f32,
    /// Horizontal look travel since the previous shot, in degrees (absolute value). Feeds the
    /// sensitivity optimizer's micro / mid / wide flick buckets.
    pub flick_deg: f32,
}

/// Complete result of a drill run (finished or in progress), consumed by the bridge's
/// `get_result_json` and by telemetry logging.
#[derive(Clone, Debug, PartialEq)]
pub struct DrillResult {
    pub drill_id: String,
    pub title: String,
    pub number: u8,
    pub preset: String,
    pub score: u32,
    pub shots_fired: u32,
    pub shots_hit: u32,
    pub heads_hit: u32,
    pub kills: u32,
    pub best_combo: u32,
    pub duration_ms: u32,
    pub elapsed_ms: u32,
    pub axis_scores: [f32; AXIS_COUNT],
    pub avg_reaction_ms: f32,
    pub reset_discipline_pct: f32,
    pub counter_strafe_pct: f32,
    pub tap_cadence_rpm: f32,
    pub finished: bool,
    /// Mean signed yaw overshoot over the resolved shots of the run (degrees, + = overshoot).
    pub overshoot_bias_deg: f32,
    /// Lowest-scoring axes (3 for the gauntlet, empty for other drills).
    pub weak_axes: Vec<WeakAxis>,
    /// Per-mini-round composite scores (gauntlet only).
    pub sub_round_scores: Vec<f32>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum TState {
    Waiting(f32),
    Active,
    Hidden(f32),
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum Motion {
    Static,
    /// Move along X around `base.x` within ±`half` at `speed` m/s, bouncing at the ends.
    BounceX { half: f32, speed: f32 },
    /// Sinusoidal lateral motion around `base.x`.
    Sine { amp: f32, period: f32, phase: f32 },
}

#[derive(Clone, Debug)]
struct Target {
    id: EntityId,
    pos: [f32; 3],
    base: [f32; 3],
    motion: Motion,
    motion_dir: f32,
    radius: f32,
    hp: f32,
    max_hp: f32,
    visible: bool,
    axis_tag: u8,
    from_audio_cue: bool,
    highlighted: bool,
    state: TState,
    expose_left: f32,
    exposed_at: f32,
    /// While `> 0` the target stays hidden and counts down before becoming visible (audio cue lead).
    cue_delay_left: f32,
}

impl Target {
    fn down(id: EntityId) -> Self {
        Self {
            id,
            pos: [0.0; 3],
            base: [0.0; 3],
            motion: Motion::Static,
            motion_dir: 1.0,
            radius: 0.35,
            hp: 0.0,
            max_hp: 0.0,
            visible: false,
            axis_tag: 0,
            from_audio_cue: false,
            highlighted: false,
            state: TState::Waiting(f32::INFINITY),
            expose_left: 0.0,
            exposed_at: 0.0,
            cue_delay_left: 0.0,
        }
    }

    fn is_active(&self) -> bool {
        matches!(self.state, TState::Active)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum Script {
    None,
    /// Drill 7: angle index, time within the current step.
    PreAim { step: u32, phase_t: f32 },
    /// Drill 11: number of turns performed, time until next flash.
    FlashTurn { turns: u32, phase_t: f32 },
    /// Drill 20: round index, time within the round.
    Gauntlet { round: u32, phase_t: f32 },
}

#[derive(Clone, Debug)]
struct AxisAcc {
    sum: f32,
    weight: f32,
}

impl AxisAcc {
    fn new() -> Self {
        Self { sum: 0.0, weight: 0.0 }
    }
    fn push(&mut self, score: f32, weight: f32) {
        if score.is_finite() && weight > 0.0 {
            self.sum += score.clamp(0.0, 100.0) * weight;
            self.weight += weight;
        }
    }
    fn score(&self) -> f32 {
        if self.weight > 0.0 {
            (self.sum / self.weight).clamp(0.0, 100.0)
        } else {
            0.0
        }
    }
}

/// One deterministic drill run.
pub struct Drill {
    config: DrillConfig,
    preset: GenrePreset,
    effective: EffectiveConfig,
    weapon: Weapon,
    archetype: DrillArchetype,
    pattern: Vec<(f32, f32)>,
    aim_deg_per_count: f32,
    rng: Rng,
    reset_count: u32,
    seed: u64,

    tick: u64,
    elapsed: f32,
    penalty_s: f32,
    finished: bool,
    pending_start: bool,
    events: Vec<DrillEvent>,

    // player
    pos: [f32; 3],
    yaw: f32,
    pitch: f32,
    vel: [f32; 2],
    vy: f32,
    grounded: bool,
    crouching: bool,
    aiming: bool,

    // weapon runtime
    /// `true` = simulated magazine / reload cap; `false` (default) = bottomless magazine.
    realistic_mag_cap: bool,
    ammo: u16,
    reserve: u16,
    reloading: bool,
    reload_left: f32,
    fire_cooldown: f32,
    trigger_prev: bool,
    /// Previous tick's weapon alt-fire trigger state (edge detection).
    alt_prev: bool,
    burst_left: u32,
    burst_timer: f32,
    /// Pending rounds of an alt-fire burst (Classic-style right-click).
    alt_burst_left: u32,
    alt_burst_timer: f32,
    alt_burst_spec: Option<AltFireSpec>,
    bloom: f32,
    recoil_pitch: f32,
    recoil_yaw: f32,
    recoil_total_pitch: f32,
    recoil_total_yaw: f32,
    reset_progress: f32,
    reset_delay_left: f32,
    since_shot: f32,
    has_fired: bool,
    reset_ready_emitted: bool,
    shot_index: usize,
    /// Pellets fired / pellets that hit by the most recent trigger pull (HUD pellet readout).
    pellets_last: u32,
    pellet_hits_last: u32,
    /// Per-pellet spread markers of the most recent trigger pull (HUD impact dots).
    pellet_marks: [(f32, f32, bool); MAX_PELLETS],

    // targets & script
    targets: Vec<Target>,
    /// Flat render views, refreshed after every step (returned by `DrillTrait::targets`).
    target_views: Vec<TargetView>,
    next_id: EntityId,
    script: Script,
    zone_index: u32,
    zone_kills: u32,
    zone_time: f32,
    round_ticks: u32,
    round_hits: u32,
    round_shots: u32,
    round_scores: Vec<f32>,
    flash_left: f32,
    cue_active: bool,
    hidden_until: f32,

    // scoring / stats
    score: f32,
    shots_fired: u32,
    shots_hit: u32,
    heads_hit: u32,
    kills: u32,
    combo: u32,
    best_combo: u32,
    last_shot_hit: bool,
    last_hit_head: bool,
    last_reaction_ms: f32,
    last_damage: f32,
    reaction_sum: f32,
    reaction_count: u32,
    error_sum: f32,
    error_count: u32,
    reset_disc_ok: u32,
    reset_disc_total: u32,
    cs_clean: u32,
    cs_total: u32,
    tap_times: [f32; 8],
    tap_len: usize,
    tap_head: usize,
    on_target_ticks: u32,
    total_ticks: u32,
    axis_acc: Vec<AxisAcc>,
    /// Net yaw change (degrees) since the previous shot; reset after every shot. Its sign gives
    /// the flick direction used to classify overshoot vs. undershoot at the next shot.
    yaw_travel: f32,
    shots: Vec<ShotRecord>,
}

impl Drill {
    /// Build a drill from validated config, weapon and preset.
    pub fn new(config: DrillConfig, weapon: &Weapon, preset: GenrePreset) -> Self {
        let archetype = config.archetype().expect("validated config has a known archetype");
        let effective = config.for_preset(preset);
        let pattern = build_weapon_pattern(weapon);
        let seed = Rng::hash_str(&config.id, 0x0A11_1AB5) ^ ((preset as u64 + 1).wrapping_mul(0x9E37_79B9));
        let mut d = Self {
            archetype,
            preset,
            effective,
            weapon: weapon.clone(),
            pattern,
            config,
            aim_deg_per_count: DEFAULT_DEG_PER_COUNT,
            rng: Rng::new(seed),
            reset_count: 0,
            seed,
            tick: 0,
            elapsed: 0.0,
            penalty_s: 0.0,
            finished: false,
            pending_start: true,
            events: Vec::with_capacity(32),
            pos: [0.0; 3],
            yaw: 0.0,
            pitch: 0.0,
            vel: [0.0; 2],
            vy: 0.0,
            grounded: true,
            crouching: false,
            aiming: false,
            realistic_mag_cap: false,
            ammo: 0,
            reserve: 0,
            reloading: false,
            reload_left: 0.0,
            fire_cooldown: 0.0,
            trigger_prev: false,
            alt_prev: false,
            burst_left: 0,
            burst_timer: 0.0,
            alt_burst_left: 0,
            alt_burst_timer: 0.0,
            alt_burst_spec: None,
            bloom: 0.0,
            recoil_pitch: 0.0,
            recoil_yaw: 0.0,
            recoil_total_pitch: 0.0,
            recoil_total_yaw: 0.0,
            reset_progress: 1.0,
            reset_delay_left: 0.0,
            since_shot: 0.0,
            has_fired: false,
            reset_ready_emitted: true,
            shot_index: 0,
            pellets_last: 0,
            pellet_hits_last: 0,
            pellet_marks: [(0.0, 0.0, false); MAX_PELLETS],
            targets: Vec::with_capacity(24),
            target_views: Vec::with_capacity(24),
            next_id: 1,
            script: Script::None,
            zone_index: 0,
            zone_kills: 0,
            zone_time: 0.0,
            round_ticks: 0,
            round_hits: 0,
            round_shots: 0,
            round_scores: Vec::with_capacity(16),
            flash_left: 0.0,
            cue_active: false,
            hidden_until: 0.0,
            score: 0.0,
            shots_fired: 0,
            shots_hit: 0,
            heads_hit: 0,
            kills: 0,
            combo: 0,
            best_combo: 0,
            last_shot_hit: false,
            last_hit_head: false,
            last_reaction_ms: 0.0,
            last_damage: 0.0,
            reaction_sum: 0.0,
            reaction_count: 0,
            error_sum: 0.0,
            error_count: 0,
            reset_disc_ok: 0,
            reset_disc_total: 0,
            cs_clean: 0,
            cs_total: 0,
            tap_times: [0.0; 8],
            tap_len: 0,
            tap_head: 0,
            on_target_ticks: 0,
            total_ticks: 0,
            axis_acc: (0..AXIS_COUNT).map(|_| AxisAcc::new()).collect(),
            yaw_travel: 0.0,
            shots: Vec::with_capacity(256),
        };
        d.reset();
        d
    }

    /// Set the aim model (degrees of camera rotation per raw mouse count).
    pub fn set_aim_model(&mut self, deg_per_count: f32) {
        if deg_per_count.is_finite() && deg_per_count > 0.0 {
            self.aim_deg_per_count = deg_per_count.clamp(0.0001, 5.0);
        }
    }

    pub fn aim_deg_per_count(&self) -> f32 {
        self.aim_deg_per_count
    }

    pub fn weapon(&self) -> &Weapon {
        &self.weapon
    }

    /// Swap the weapon of a drill already in progress (in-game weapon switch).
    ///
    /// The recoil pattern is rebuilt and weapon runtime is reset (ammo, reload, burst, bloom,
    /// recoil, tap cadence); the run itself — timer, position, targets, score, shots — keeps
    /// going. `trigger_prev` is kept so a held trigger does not fire a semi/burst weapon on
    /// the switch tick.
    pub fn swap_weapon(&mut self, weapon: &Weapon) {
        let realistic_mag_cap = self.realistic_mag_cap;
        self.weapon = weapon.clone();
        self.realistic_mag_cap = realistic_mag_cap;
        self.pattern = build_weapon_pattern(weapon);
        self.ammo = weapon.magazine;
        self.reserve = weapon.reserve;
        self.reloading = false;
        self.reload_left = 0.0;
        self.fire_cooldown = 0.0;
        self.burst_left = 0;
        self.burst_timer = 0.0;
        self.alt_burst_left = 0;
        self.alt_burst_timer = 0.0;
        self.alt_burst_spec = None;
        self.alt_prev = false;
        self.pellets_last = 0;
        self.pellet_hits_last = 0;
        self.pellet_marks = [(0.0, 0.0, false); MAX_PELLETS];
        self.bloom = 0.0;
        self.recoil_pitch = 0.0;
        self.recoil_yaw = 0.0;
        self.recoil_total_pitch = 0.0;
        self.recoil_total_yaw = 0.0;
        self.reset_progress = 1.0;
        self.reset_delay_left = 0.0;
        self.since_shot = 0.0;
        self.has_fired = false;
        self.reset_ready_emitted = true;
        self.shot_index = 0;
        self.tap_times = [0.0; 8];
        self.tap_len = 0;
        self.tap_head = 0;
    }

    pub fn effective(&self) -> &EffectiveConfig {
        &self.effective
    }

    /// The seed this run's reset used for target placement.
    pub fn seed(&self) -> u64 {
        self.seed
    }

    /// Per-shot records of the current run (capped at [`SHOT_LOG_CAP`]).
    pub fn shots_log(&self) -> &[ShotRecord] {
        &self.shots
    }

    /// Snapshot of the current step's events without stepping.
    pub fn last_events(&self) -> &[DrillEvent] {
        &self.events
    }

    pub fn avg_reaction_ms(&self) -> f32 {
        if self.reaction_count > 0 {
            self.reaction_sum / self.reaction_count as f32
        } else {
            0.0
        }
    }

    /// Share of shots fired from a disciplined recoil state (progress ≥ threshold or first shot).
    pub fn reset_discipline_pct(&self) -> f32 {
        if self.reset_disc_total > 0 {
            self.reset_disc_ok as f32 / self.reset_disc_total as f32 * 100.0
        } else {
            0.0
        }
    }

    /// Share of shots fired inside the counter-strafe velocity deadzone.
    pub fn counter_strafe_pct(&self) -> f32 {
        if self.cs_total > 0 {
            self.cs_clean as f32 / self.cs_total as f32 * 100.0
        } else {
            0.0
        }
    }

    /// Current taps-per-minute over the rolling window (0 with fewer than two taps).
    pub fn tap_cadence_rpm(&self) -> f32 {
        if self.tap_len < 2 {
            return 0.0;
        }
        let newest = self.tap_times[(self.tap_head + 8 - 1) % 8];
        let oldest = self.tap_times[self.tap_head % 8];
        let span = newest - oldest;
        if span > 1e-3 {
            (self.tap_len as f32 - 1.0) / span * 60.0
        } else {
            0.0
        }
    }

    /// Weakest axes (lowest score first). Unsampled axes score 0 and are reported last.
    pub fn weak_axes(&self, n: usize) -> Vec<WeakAxis> {
        let scores = self.axis_scores();
        let mut order: Vec<Axis> = Axis::ALL.to_vec();
        order.sort_by(|a, b| {
            let (sa, sb) = (scores[a.index()], scores[b.index()]);
            sa.total_cmp(&sb).then(a.index().cmp(&b.index()))
        });
        order
            .into_iter()
            .take(n)
            .map(|axis| WeakAxis { axis, score: scores[axis.index()], drill_id: drill_for_axis(axis) })
            .collect()
    }

    /// Complete run result for the bridge and telemetry.
    pub fn result(&self) -> DrillResult {
        let s = self.snapshot();
        let weak = if self.archetype == DrillArchetype::ColdStartDiagnosticGauntlet {
            self.weak_axes(3)
        } else {
            Vec::new()
        };
        DrillResult {
            drill_id: self.config.id.clone(),
            title: self.config.title.clone(),
            number: self.config.number,
            preset: self.preset.key().to_string(),
            score: s.score,
            shots_fired: s.shots_fired,
            shots_hit: s.shots_hit,
            heads_hit: s.heads_hit,
            kills: s.targets_killed,
            best_combo: s.best_combo,
            duration_ms: (self.effective.duration_s * 1000.0).round() as u32,
            elapsed_ms: s.elapsed_ms,
            axis_scores: self.axis_scores(),
            avg_reaction_ms: self.avg_reaction_ms(),
            reset_discipline_pct: self.reset_discipline_pct(),
            counter_strafe_pct: self.counter_strafe_pct(),
            tap_cadence_rpm: self.tap_cadence_rpm(),
            finished: s.finished,
            overshoot_bias_deg: self.overshoot_bias_deg(),
            weak_axes: weak,
            sub_round_scores: self.round_scores.clone(),
        }
    }

    /// Mean signed horizontal overshoot over the shots that resolved a target (degrees,
    /// positive = crosshair went past the target). `0.0` when no shot carried a flick direction.
    pub fn overshoot_bias_deg(&self) -> f32 {
        let mut sum = 0.0_f32;
        let mut count = 0u32;
        for s in &self.shots {
            if s.hit && s.overshoot_deg != 0.0 {
                sum += s.overshoot_deg;
                count += 1;
            }
        }
        if count == 0 {
            0.0
        } else {
            sum / count as f32
        }
    }

    /// Append a shot record, keeping at most [`SHOT_LOG_CAP`] records per run.
    fn push_shot(&mut self, rec: ShotRecord) {
        if self.shots.len() < SHOT_LOG_CAP {
            self.shots.push(rec);
        }
    }

    /// Signed horizontal yaw overshoot (degrees) of the shot direction `f` towards `target_pos`,
    /// oriented by the direction of the flick since the previous shot. Positive = overshoot.
    /// Uses `f` (the direction the bullet was actually fired along) rather than `self.yaw` so the
    /// shot's own recoil kick, applied just before this call, does not skew the measurement.
    fn yaw_overshoot_deg(&self, eye: [f32; 3], f: [f32; 3], target_pos: [f32; 3]) -> f32 {
        let to = [target_pos[0] - eye[0], target_pos[2] - eye[2]];
        if to[0] * to[0] + to[1] * to[1] < 1e-8 {
            return 0.0;
        }
        let travel = self.yaw_travel;
        if travel.abs() < 0.01 {
            return 0.0;
        }
        let target_yaw = to[0].atan2(-to[1]).to_degrees();
        let view_yaw = f[0].atan2(-f[2]).to_degrees();
        let err = wrap_deg(target_yaw - view_yaw);
        // Flick right (travel > 0) and target left of the crosshair (err < 0) = went past it.
        -(err * travel.signum())
    }

    // ------------------------------------------------------------------ helpers

    fn spawn_world(&self) -> [f32; 3] {
        self.config.arena.player_spawn
    }

    fn eye_height(&self) -> f32 {
        if self.crouching {
            EYE_HEIGHT_CROUCH
        } else {
            EYE_HEIGHT_STAND
        }
    }

    fn eye_pos(&self) -> [f32; 3] {
        [self.pos[0], self.pos[1] + self.eye_height(), self.pos[2]]
    }

    fn target_hp(&self) -> f32 {
        if self.effective.params.target_hp > 0.0 {
            self.effective.params.target_hp
        } else {
            100.0
        }
    }

    fn slots(&self) -> usize {
        match self.archetype {
            DrillArchetype::SmoothLinearTracking
            | DrillArchetype::ReactiveStrafeTracking
            | DrillArchetype::AngleHoldReaction
            | DrillArchetype::PreAimPathing
            | DrillArchetype::SpatialAudioToAngle
            | DrillArchetype::UtilityFlashTurnReact
            | DrillArchetype::CameraOffsetPeekAdvantage
            | DrillArchetype::ZoneThirdPartyRotation
            | DrillArchetype::RecoilTrace
            | DrillArchetype::MovingTargetProjectileLead
            | DrillArchetype::LongRangeTapReset
            | DrillArchetype::MultiAngleSiteClear
            | DrillArchetype::PistolRoundEcoSpam
            | DrillArchetype::BoltSniperFlickRezoom
            | DrillArchetype::SmokedChokeSpamAudioConfirm
            | DrillArchetype::AntiTradeMultiPeekTiming
            | DrillArchetype::JigglePeekInfoOneTapPunish
            | DrillArchetype::LiveDynamicRecoilBurstTransfer => self.effective.params.target_count.clamp(1, 8) as usize,
            DrillArchetype::ColdStartDiagnosticGauntlet => 3,
            _ => self.effective.params.target_count.clamp(1, 12) as usize,
        }
    }

    fn hidden_time_s(&self) -> f32 {
        (self.effective.params.bot_hidden_ms as f32 / 1000.0).max(0.05)
    }

    fn respawn_time_s(&self) -> f32 {
        self.effective.params.respawn_delay_s.max(0.0)
    }

    fn is_peek_archetype(&self) -> bool {
        matches!(
            self.archetype,
            DrillArchetype::AngleHoldReaction
                | DrillArchetype::PeekCoverDiscipline
                | DrillArchetype::OutnumberedIsolation
                | DrillArchetype::CameraOffsetPeekAdvantage
                | DrillArchetype::RapidCoverBuildEdit
                | DrillArchetype::AntiTradeMultiPeekTiming
                | DrillArchetype::JigglePeekInfoOneTapPunish
        )
    }

    fn peek_window_s(&self) -> f32 {
        let p = &self.effective.params;
        if self.archetype == DrillArchetype::ColdStartDiagnosticGauntlet {
            let round = match self.script {
                Script::Gauntlet { round, .. } => round,
                _ => 0,
            };
            return if MiniKind::from_round(round) == MiniKind::Peek { 1.1 / p.script_speed_scale.max(0.05) } else { 0.0 };
        }
        if p.bot_peek_ms > 0 {
            p.bot_peek_ms as f32 / 1000.0
        } else if self.is_peek_archetype() {
            // Peek drills without an explicit window use a 1.1 s exposure scaled by script speed.
            1.1 / p.script_speed_scale.max(0.05)
        } else {
            0.0
        }
    }

    fn emit(&mut self, kind: EventKind, target_id: EntityId, value: f32) {
        let mut ev = DrillEvent::new(kind, self.tick);
        ev.target_id = target_id;
        ev.value = value;
        self.events.push(ev);
    }

    // ------------------------------------------------------------------ reset

    fn reset_run(&mut self) {
        self.reset_count = self.reset_count.wrapping_add(1);
        self.seed = Rng::hash_str(&self.config.id, 0x0A11_1AB5)
            ^ ((self.preset as u64 + 1).wrapping_mul(0x9E37_79B9))
            ^ (self.reset_count as u64).wrapping_mul(0xD1B5_4A32_D192_ED03);
        self.rng = Rng::new(self.seed);

        self.tick = 0;
        self.elapsed = 0.0;
        self.penalty_s = 0.0;
        self.finished = false;
        self.pending_start = true;
        self.events.clear();

        let a = &self.config.arena;
        self.pos = a.player_spawn;
        self.yaw = a.player_yaw_deg;
        self.pitch = a.player_pitch_deg;
        self.yaw_travel = 0.0;
        self.vel = [0.0, 0.0];
        self.vy = 0.0;
        self.grounded = true;
        self.crouching = false;
        self.aiming = false;

        self.ammo = self.weapon.magazine;
        self.reserve = self.weapon.reserve;
        self.reloading = false;
        self.reload_left = 0.0;
        self.fire_cooldown = 0.0;
        self.trigger_prev = false;
        self.alt_prev = false;
        self.burst_left = 0;
        self.burst_timer = 0.0;
        self.alt_burst_left = 0;
        self.alt_burst_timer = 0.0;
        self.alt_burst_spec = None;
        self.pellets_last = 0;
        self.pellet_hits_last = 0;
        self.pellet_marks = [(0.0, 0.0, false); MAX_PELLETS];
        self.bloom = 0.0;
        self.recoil_pitch = 0.0;
        self.recoil_yaw = 0.0;
        self.recoil_total_pitch = 0.0;
        self.recoil_total_yaw = 0.0;
        self.reset_progress = 1.0;
        self.reset_delay_left = 0.0;
        self.since_shot = 0.0;
        self.has_fired = false;
        self.reset_ready_emitted = true;
        self.shot_index = 0;

        self.targets.clear();
        self.next_id = 1;
        self.zone_index = 0;
        self.zone_kills = 0;
        self.zone_time = 0.0;
        self.round_ticks = 0;
        self.round_hits = 0;
        self.round_shots = 0;
        self.round_scores.clear();
        self.flash_left = 0.0;
        self.cue_active = false;
        self.hidden_until = 0.0;

        self.score = 0.0;
        self.shots_fired = 0;
        self.shots_hit = 0;
        self.heads_hit = 0;
        self.kills = 0;
        self.combo = 0;
        self.best_combo = 0;
        self.last_shot_hit = false;
        self.last_hit_head = false;
        self.last_reaction_ms = 0.0;
        self.last_damage = 0.0;
        self.reaction_sum = 0.0;
        self.reaction_count = 0;
        self.error_sum = 0.0;
        self.error_count = 0;
        self.reset_disc_ok = 0;
        self.reset_disc_total = 0;
        self.cs_clean = 0;
        self.cs_total = 0;
        self.tap_times = [0.0; 8];
        self.tap_len = 0;
        self.tap_head = 0;
        self.on_target_ticks = 0;
        self.total_ticks = 0;
        for a in &mut self.axis_acc {
            *a = AxisAcc::new();
        }
        self.shots.clear();

        let slots = self.slots();
        for _ in 0..slots {
            let id = self.next_id;
            self.next_id += 1;
            self.targets.push(Target::down(id));
        }

        let initial_delay = self.effective.params.initial_delay_ms as f32 / 1000.0;
        match self.archetype {
            DrillArchetype::PreAimPathing | DrillArchetype::MultiAngleSiteClear => {
                self.script = Script::PreAim { step: 0, phase_t: 0.0 };
                self.begin_preaim_step(0);
            }
            DrillArchetype::UtilityFlashTurnReact => {
                self.script = Script::FlashTurn { turns: 0, phase_t: 0.0 };
                self.begin_flash_turn(initial_delay);
            }
            DrillArchetype::ColdStartDiagnosticGauntlet => {
                self.script = Script::Gauntlet { round: 0, phase_t: 0.0 };
                self.begin_gauntlet_round(0);
            }
            _ => {
                for slot in 0..slots {
                    let stagger = if self.archetype == DrillArchetype::AntiTradeMultiPeekTiming {
                        // Staggered swing: 0.15 s between bots (0.15 / 0.30 / 0.45 s).
                        0.15 * slot as f32
                    } else if slots > 1 && self.peek_window_s() <= 0.0 {
                        0.12 * slot as f32
                    } else {
                        0.0
                    };
                    self.schedule_spawn(slot, initial_delay + stagger);
                }
            }
        }
        self.refresh_views();
    }

    /// Rebuild the flat render views from the current target slots.
    fn refresh_views(&mut self) {
        self.target_views.clear();
        for t in &self.targets {
            self.target_views.push(TargetView {
                id: t.id,
                center: t.pos,
                radius_m: t.radius,
                hp: t.hp.max(0.0),
                max_hp: t.max_hp,
                visible: t.visible && t.is_active(),
                axis_tag: t.axis_tag,
                from_audio_cue: t.from_audio_cue,
                highlighted: t.highlighted,
            });
        }
    }

    // ------------------------------------------------------------------ spawning

    /// World position of a grid cell (local grid coords).
    fn grid_cell_local(&self, cell: u32) -> [f32; 3] {
        let p = &self.effective.params;
        let cols = p.grid_cols.max(1);
        let rows = p.grid_rows.max(1);
        let col = (cell % cols) as f32;
        let row = ((cell / cols) % rows) as f32;
        let x = p.grid_center[0] + (col - (cols as f32 - 1.0) * 0.5) * p.grid_spacing_m;
        let y = p.grid_center[1] + (row - (rows as f32 - 1.0) * 0.5) * p.grid_spacing_m;
        [x, y, p.grid_center[2]]
    }

    fn scatter_local(&mut self) -> [f32; 3] {
        let p = &self.effective.params;
        let (lo, hi) = (p.spawn_min, p.spawn_max);
        let mut best = [
            (lo[0] + hi[0]) * 0.5,
            (lo[1] + hi[1]) * 0.5,
            (lo[2] + hi[2]) * 0.5,
        ];
        let mut best_dist = -1.0_f32;
        let origin = self.spawn_world();
        for _ in 0..24 {
            let cand = [
                self.rng.range(lo[0], hi[0]),
                self.rng.range(lo[1], hi[1]),
                self.rng.range(lo[2], hi[2]),
            ];
            let world = add(origin, cand);
            let mut min_d = f32::INFINITY;
            for t in &self.targets {
                if matches!(t.state, TState::Waiting(_)) {
                    continue;
                }
                min_d = min_d.min(dist(world, t.base));
            }
            if min_d >= p.min_spacing_m {
                return cand;
            }
            if min_d > best_dist {
                best_dist = min_d;
                best = cand;
            }
        }
        best
    }

    fn pick_local_pos(&mut self, slot: usize) -> ([f32; 3], Motion) {
        let p = self.effective.params.clone();
        let half = p.line_half_width_m.max(0.5) * 0.5;
        match self.archetype {
            DrillArchetype::StaticGridAcquisition
            | DrillArchetype::RapidCoverBuildEdit
            | DrillArchetype::PistolRoundEcoSpam
            | DrillArchetype::LiveDynamicRecoilBurstTransfer => {
                let total = p.grid_cols.max(1) * p.grid_rows.max(1);
                let origin = self.spawn_world();
                let mut cell = self.rng.below(total);
                for _ in 0..total * 2 {
                    let world = add(origin, self.grid_cell_local(cell));
                    let occupied = self
                        .targets
                        .iter()
                        .enumerate()
                        .any(|(i, t)| i != slot && dist(world, t.base) < 0.25);
                    if !occupied {
                        break;
                    }
                    cell = (cell + 1) % total;
                }
                (self.grid_cell_local(cell), Motion::Static)
            }
            DrillArchetype::MicroFlickHeadLine => {
                let x = self.rng.range(-p.line_half_width_m, p.line_half_width_m);
                let y = p.grid_center[1] + self.rng.range(-0.35, 0.35) * (p.grid_spacing_m * 0.5);
                ([x, y, p.grid_center[2]], Motion::Static)
            }
            DrillArchetype::SmoothLinearTracking => {
                let speed = if p.target_speed_mps > 0.0 { p.target_speed_mps } else { 1.6 };
                let m = if p.strafe_amplitude_m > 0.0 {
                    Motion::Sine { amp: p.strafe_amplitude_m, period: p.strafe_period_s, phase: 0.0 }
                } else {
                    Motion::BounceX { half: p.line_half_width_m.max(1.0), speed }
                };
                (p.grid_center, m)
            }
            DrillArchetype::ReactiveStrafeTracking => {
                let amp = if p.strafe_amplitude_m > 0.0 { p.strafe_amplitude_m } else { p.line_half_width_m * 0.6 };
                let phase = self.rng.range(0.0, std::f32::consts::TAU);
                (p.grid_center, Motion::Sine { amp, period: p.strafe_period_s, phase })
            }
            DrillArchetype::MovingTargetProjectileLead => {
                let speed = if p.target_speed_mps > 0.0 { p.target_speed_mps } else { 4.0 };
                let m = Motion::BounceX { half: p.line_half_width_m.max(1.0), speed };
                (p.grid_center, m)
            }
            DrillArchetype::RecoilTrace => (p.grid_center, Motion::Static),
            DrillArchetype::AngleHoldReaction
            | DrillArchetype::PeekCoverDiscipline
            | DrillArchetype::CameraOffsetPeekAdvantage
            | DrillArchetype::AntiTradeMultiPeekTiming
            | DrillArchetype::JigglePeekInfoOneTapPunish => {
                // Peek from alternating left/right angles along a line at grid depth.
                let side = if self.rng.next_f32() < 0.5 { -1.0 } else { 1.0 };
                let x = side * (half + self.rng.range(0.0, half * 0.5));
                let z = p.grid_center[2] + self.rng.range(-1.5, 1.5);
                ([x, p.grid_center[1], z], Motion::Static)
            }
            DrillArchetype::SpatialAudioToAngle | DrillArchetype::SmokedChokeSpamAudioConfirm => {
                // Random azimuth around the player, radius from grid depth.
                let r = (p.grid_center[2].abs()).max(4.0);
                let mut ang = self.rng.range(-180.0, 180.0);
                if ang.abs() < 25.0 {
                    ang = if ang < 0.0 { -25.0 - 20.0 * self.rng.next_f32() } else { 25.0 + 20.0 * self.rng.next_f32() };
                }
                let a = ang.to_radians();
                ([a.sin() * r, p.grid_center[1], -a.cos() * r], Motion::Static)
            }
            DrillArchetype::OutnumberedIsolation => {
                // Slot 0 peeks left, slot 1 right, slot 2 centre; all at the same depth band.
                let side = match slot % 3 {
                    0 => -1.0,
                    1 => 1.0,
                    _ => 0.0,
                };
                let x = side * (0.55 * p.line_half_width_m + self.rng.range(0.0, 0.25 * p.line_half_width_m))
                    + self.rng.range(-0.4, 0.4);
                let z = p.grid_center[2] + self.rng.range(-1.0, 2.5);
                ([x, p.grid_center[1] + self.rng.range(-0.2, 0.2), z], Motion::Static)
            }
            DrillArchetype::ZoneThirdPartyRotation => {
                let zones = p.zone_count.max(1);
                let slab = (2.0 * p.line_half_width_m) / zones as f32;
                let zc = -p.line_half_width_m + (self.zone_index as f32 + 0.5) * slab;
                let x = zc + self.rng.range(-slab * 0.35, slab * 0.35);
                let y = p.grid_center[1] + self.rng.range(-0.5, 0.5);
                ([x, y, p.grid_center[2] + self.rng.range(-2.0, 1.0)], Motion::Static)
            }
            DrillArchetype::LongRangeTapReset | DrillArchetype::BoltSniperFlickRezoom => {
                let (dist_m, half_x, y) = if self.archetype == DrillArchetype::BoltSniperFlickRezoom {
                    (self.rng.range(28.0, 46.0), 8.0, p.grid_center[1])
                } else {
                    match p.sub_mode.as_str() {
                    "two_round_burst" => (self.rng.range(35.0, 42.0), 6.0, p.grid_center[1]),
                    "long_lane_duel" => (self.rng.range(40.0, 58.0), 7.0, p.grid_center[1]),
                    "tap_cadence" => (self.rng.range(44.0, 54.0), 7.0, p.grid_center[1]),
                    _ => (self.rng.range(46.0, 54.0), 7.0, p.grid_center[1]),
                    }
                };
                let x = self.rng.range(-half_x, half_x);
                let y = y + self.rng.range(-0.25, 0.25);
                let lm = if p.sub_mode == "long_lane_duel" && p.target_speed_mps > 0.0 {
                    Motion::BounceX { half: p.line_half_width_m.max(1.0), speed: p.target_speed_mps }
                } else {
                    Motion::Static
                };
                ([x, y, -dist_m], lm)
            }
            DrillArchetype::CloseQuartersPelletSnap => {
                // Close flick box: 3–10 m in front of the spawn, torso-to-head height band.
                let x = self.rng.range(-3.5, 3.5);
                let y = self.rng.range(1.0, 1.8);
                let z = self.rng.range(-8.5, -3.5);
                ([x, y, z], Motion::Static)
            }
            DrillArchetype::TightAngleAmbushPunish => {
                // Two off-angle clusters (left / right doorway or cubby) at 4.5–6.5 m.
                let side = if self.rng.next_f32() < 0.5 { -1.0_f32 } else { 1.0_f32 };
                let x = side * self.rng.range(2.8, 3.8);
                let y = self.rng.range(1.1, 1.7);
                let z = self.rng.range(-6.5, -4.5);
                ([x, y, z], Motion::Static)
            }
            DrillArchetype::MultiEntryChokeHold => {
                // Narrow choke lane: rushers enter through a 2.4 m wide corridor 5–9 m out.
                let x = self.rng.range(-1.2, 1.2);
                let y = self.rng.range(1.2, 1.8);
                let z = self.rng.range(-9.0, -5.0);
                ([x, y, z], Motion::Static)
            }
            DrillArchetype::VerticalDropShotgunDuel => {
                // Elevated / jump-peek duels across the vertical arena.
                let x = self.rng.range(-7.0, 7.0);
                let y = self.rng.range(1.5, 6.0);
                let z = self.rng.range(-12.0, -7.0);
                ([x, y, z], Motion::Static)
            }
            _ => {
                // Scatter box drills (05, 06, 08, 11, 14, 15, 17, gauntlet fallback).
                let mut local = self.scatter_local();
                if self.archetype == DrillArchetype::AngleHoldReaction {
                    local[2] = p.grid_center[2] + self.rng.range(-1.0, 1.0);
                }
                (local, Motion::Static)
            }
        }
    }

    /// Schedule a slot to (re)appear after `delay_s`. Picks its position immediately so the audio
    /// cue for Drill 9 can be emitted now.
    fn schedule_spawn(&mut self, slot: usize, delay_s: f32) {
        if slot >= self.targets.len() {
            return;
        }
        let (local, motion) = self.pick_local_pos(slot);
        let world = add(self.spawn_world(), local);
        let radius = self.effective.params.target_radius_m;
        let hp = self.target_hp();
        let base = world;
        // Pick a starting direction for bounce motion (away from the centre or random).
        let dir = if self.rng.next_f32() < 0.5 { -1.0 } else { 1.0 };
        let audio = matches!(self.archetype, DrillArchetype::SpatialAudioToAngle | DrillArchetype::SmokedChokeSpamAudioConfirm);
        let cue_lead = if audio { AUDIO_CUE_LEAD_S / self.effective.params.script_speed_scale.max(0.05) } else { 0.0 };
        let eye = self.eye_pos();
        let t = &mut self.targets[slot];
        t.base = base;
        t.pos = world;
        t.motion = motion;
        t.motion_dir = dir;
        t.radius = radius;
        t.hp = hp;
        t.max_hp = hp;
        t.visible = false;
        t.from_audio_cue = audio;
        t.highlighted = false;
        t.axis_tag = 0;
        t.expose_left = 0.0;
        t.exposed_at = self.elapsed;
        t.cue_delay_left = if audio { cue_lead } else { 0.0 };
        t.state = TState::Waiting(delay_s.max(0.0) + cue_lead);

        if audio {
            let to = crate::ballistics::sub(base, eye);
            let az = to[0].atan2(-to[2]).to_degrees();
            let id = self.targets[slot].id;
            let mut ev = DrillEvent::new(EventKind::AudioCue, self.tick);
            ev.target_id = id;
            ev.value = az;
            ev.azimuth_deg = wrap_deg(az - self.yaw);
            self.events.push(ev);
        }
    }

    fn activate(&mut self, slot: usize) {
        let hp = self.target_hp();
        let peek = self.peek_window_s();
        let id = self.targets[slot].id;
        {
            let t = &mut self.targets[slot];
            t.state = TState::Active;
            t.visible = true;
            t.hp = hp;
            t.max_hp = hp;
            t.exposed_at = self.elapsed;
            t.expose_left = peek;
            t.cue_delay_left = 0.0;
        }
        self.emit(EventKind::TargetSpawned, id, hp);
    }

    fn hide(&mut self, slot: usize, hidden_s: f32) {
        let id = self.targets[slot].id;
        {
            let t = &mut self.targets[slot];
            t.visible = false;
            t.state = TState::Hidden(hidden_s);
        }
        self.emit(EventKind::TargetHidden, id, hidden_s);
    }

    // ------------------------------------------------------------------ scripted archetypes

    fn preaim_pos(&self, step: u32) -> [f32; 3] {
        let p = &self.effective.params;
        let steps = p.preaim_steps.max(1);
        let hw = p.line_half_width_m;
        let k = step % steps;
        let x = if steps == 1 {
            0.0
        } else {
            -hw + 2.0 * hw * (k as f32 / (steps - 1) as f32)
        };
        let y = p.grid_center[1] + if k % 2 == 1 { 0.55 } else { 0.0 };
        [x, y, p.grid_center[2] + if k % 3 == 2 { 2.0 } else { 0.0 }]
    }

    fn begin_preaim_step(&mut self, step: u32) {
        let p = self.effective.params.clone();
        let local = self.preaim_pos(step);
        let world = add(self.spawn_world(), local);
        let hp = self.target_hp();
        let lead = (p.preaim_step_ms as f32 / 1000.0) * 0.42;
        {
            let t = &mut self.targets[0];
            t.base = world;
            t.pos = world;
            t.motion = Motion::Static;
            t.radius = p.target_radius_m;
            t.hp = hp;
            t.max_hp = hp;
            t.visible = false;
            t.from_audio_cue = false;
            t.highlighted = false;
            t.axis_tag = step.min(255) as u8;
            t.exposed_at = self.elapsed;
            t.state = TState::Waiting(lead);
        }
        // Score crosshair placement: how close is the current aim to the upcoming spot?
        let eye = self.eye_pos();
        let (f, _, _) = aim_basis(self.yaw + self.recoil_yaw, self.pitch + self.recoil_pitch);
        let err = angular_error_deg(eye, f, world);
        let placement = (100.0 - err * 2.5).clamp(0.0, 100.0);
        self.axis_acc[Axis::AngleClearing.index()].push(placement, 1.0);
    }

    fn begin_flash_turn(&mut self, initial_delay: f32) {
        let p = self.effective.params.clone();
        let scale = p.script_speed_scale.max(0.05);
        let flash_s = 0.45 / scale;
        let lead = (0.55 + initial_delay) / scale;
        // Target behind the player: azimuth 180° ± 60° in local coordinates of the player.
        let az = 180.0 + self.rng.range(-60.0, 60.0);
        let r = p.grid_center[2].abs().max(6.0);
        let a = az.to_radians();
        let local = [a.sin() * r, p.grid_center[1], -a.cos() * r];
        let world = add(self.spawn_world(), local);
        let hp = self.target_hp();
        {
            let t = &mut self.targets[0];
            t.base = world;
            t.pos = world;
            t.motion = Motion::Static;
            t.radius = p.target_radius_m;
            t.hp = hp;
            t.max_hp = hp;
            t.visible = false;
            t.from_audio_cue = false;
            t.highlighted = false;
            t.exposed_at = self.elapsed + lead;
            t.state = TState::Waiting(lead);
        }
        self.flash_left = flash_s;
        self.axis_acc[Axis::Reaction.index()].push(0.0, 1.0);
        let mut ev = DrillEvent::new(EventKind::Flash, self.tick);
        ev.value = lead + flash_s;
        self.events.push(ev);
    }

    fn gauntlet_round_len(&self) -> f32 {
        self.effective.duration_s / self.effective.params.sequence_len.max(1) as f32
    }

    fn begin_gauntlet_round(&mut self, round: u32) {
        let kind = MiniKind::from_round(round);
        self.round_ticks = 0;
        self.round_hits = 0;
        self.round_shots = 0;
        self.zone_kills = 0;
        // Reset slots to a per-round slot count.
        let slots = match kind {
            MiniKind::Grid | MiniKind::Flick | MiniKind::Gate => 3,
            MiniKind::Track | MiniKind::Peek | MiniKind::LongTap => 1,
        };
        self.targets.clear();
        for _ in 0..slots {
            let id = self.next_id;
            self.next_id += 1;
            self.targets.push(Target::down(id));
        }
        for slot in 0..slots {
            self.schedule_spawn(slot, 0.05 * slot as f32);
            self.targets[slot].axis_tag = round.min(255) as u8;
        }
    }

    fn finish_gauntlet_round(&mut self, round: u32) {
        let kind = MiniKind::from_round(round);
        let acc_ratio = if self.round_shots > 0 { self.round_hits as f32 / self.round_shots as f32 } else { 0.0 };
        // The round's primary axis is its measured axis score, floored by nothing: an idle round
        // scores 0 so the recommender surfaces it as a weak axis.
        let axis_score = self.axis_acc[kind.axis().index()].score();
        let composite = (axis_score * 0.65 + acc_ratio * 100.0 * 0.35).clamp(0.0, 100.0);
        self.round_scores.push(composite);
        // A fixed-weight sample keeps every round represented on its axis even when the player
        // never shot during a short round.
        let sampled = self.axis_acc[kind.axis().index()].weight;
        if sampled <= 1.5 {
            self.axis_acc[kind.axis().index()].push(acc_ratio * 100.0, 1.0);
        }
        let mut ev = DrillEvent::new(EventKind::SubRoundDone, self.tick);
        ev.value = composite;
        ev.target_id = round;
        self.events.push(ev);
    }

    // ------------------------------------------------------------------ step

    fn update_player(&mut self, input: &InputFrame, dt: f32) {
        let p = &self.effective.params;
        let aiming = input.alt_fire;
        self.aiming = aiming;
        let weapon_zoom = self.weapon.ads.zoom.max(1.0);
        let zoom = if aiming { p.ads_zoom.max(1.0) * weapon_zoom } else { 1.0 };
        let dpc = self.aim_deg_per_count / zoom;
        let dx = if input.delta_counts[0].is_finite() { input.delta_counts[0] } else { 0.0 };
        let dy = if input.delta_counts[1].is_finite() { input.delta_counts[1] } else { 0.0 };
        let yaw_delta = dx * dpc;
        self.yaw = wrap_deg(self.yaw + yaw_delta);
        self.yaw_travel += yaw_delta;
        self.pitch = (self.pitch + dy * dpc).clamp(-89.0, 89.0);

        self.crouching = input.crouch;
        let max_speed = if self.crouching { CROUCH_SPEED } else { MOVE_SPEED };
        let (f, r, _) = aim_basis(self.yaw, 0.0);
        // Horizontal forward/right vectors (ignore pitch for movement).
        let fwd = normalize([f[0], 0.0, f[2]]);
        let mf = input.move_axes[0].clamp(-1.0, 1.0);
        let ms = input.move_axes[1].clamp(-1.0, 1.0);
        let mut wish = [fwd[0] * mf + r[0] * ms, fwd[2] * mf + r[2] * ms];
        let wl = (wish[0] * wish[0] + wish[1] * wish[1]).sqrt();
        if wl > 1.0 {
            wish[0] /= wl;
            wish[1] /= wl;
        }
        let has_input = wl > 1e-3;
        let target = [wish[0] * max_speed, wish[1] * max_speed];
        if has_input {
            // Accelerate toward the wish velocity. If the wish opposes the current velocity
            // (counter-strafe), apply braking against the old velocity first.
            let cur_speed = (self.vel[0] * self.vel[0] + self.vel[1] * self.vel[1]).sqrt();
            if cur_speed > 1e-4 {
                let dot = (self.vel[0] * wish[0] + self.vel[1] * wish[1]) / cur_speed;
                if dot < -0.1 {
                    let brake = MOVE_FRICTION * 1.6 * dt;
                    let k = (cur_speed - brake).max(0.0) / cur_speed;
                    self.vel[0] *= k;
                    self.vel[1] *= k;
                }
            }
            for i in 0..2 {
                let d = target[i] - self.vel[i];
                let step = MOVE_ACCEL * dt;
                self.vel[i] += d.clamp(-step, step);
            }
        } else {
            let speed = (self.vel[0] * self.vel[0] + self.vel[1] * self.vel[1]).sqrt();
            if speed > 1e-4 {
                let k = (speed - MOVE_FRICTION * dt).max(0.0) / speed;
                self.vel[0] *= k;
                self.vel[1] *= k;
            } else {
                self.vel = [0.0, 0.0];
            }
        }
        // Jump / gravity.
        if input.jump && self.grounded {
            self.vy = JUMP_SPEED;
            self.grounded = false;
        }
        if !self.grounded {
            self.vy -= GRAVITY * dt;
            self.pos[1] += self.vy * dt;
            if self.pos[1] <= self.config.arena.player_spawn[1] {
                self.pos[1] = self.config.arena.player_spawn[1];
                self.vy = 0.0;
                self.grounded = true;
            }
        }
        self.pos[0] += self.vel[0] * dt;
        self.pos[2] += self.vel[1] * dt;
        let (lo, hi) = (self.config.arena.bounds_min, self.config.arena.bounds_max);
        self.pos[0] = self.pos[0].clamp(lo[0], hi[0]);
        self.pos[2] = self.pos[2].clamp(lo[2], hi[2]);
        if self.pos[0] <= lo[0] || self.pos[0] >= hi[0] {
            self.vel[0] = 0.0;
        }
        if self.pos[2] <= lo[2] || self.pos[2] >= hi[2] {
            self.vel[1] = 0.0;
        }
    }

    fn speed(&self) -> f32 {
        (self.vel[0] * self.vel[0] + self.vel[1] * self.vel[1]).sqrt()
    }

    fn start_reload(&mut self) {
        // Bottomless magazine (the default): reloads are disabled entirely.
        if !self.realistic_mag_cap || self.reloading || self.ammo >= self.weapon.magazine {
            return;
        }
        self.reloading = true;
        self.reload_left = self.weapon.reload_s;
        self.burst_left = 0;
        let v = self.weapon.reload_s;
        self.emit(EventKind::Reload, 0, v);
    }

    fn finish_reload(&mut self) {
        self.reloading = false;
        let need = self.weapon.magazine - self.ammo;
        if self.reserve == 0 {
            // Training mode: never leave the player without ammunition.
            self.reserve = self.weapon.reserve;
        }
        let take = need.min(self.reserve);
        self.ammo += take;
        self.reserve -= take;
        if self.reserve == 0 && self.ammo < self.weapon.magazine {
            self.reserve = self.weapon.reserve;
        }
    }

    /// Enable or disable the realistic magazine / reload cap. Off (the default) = bottomless
    /// magazine: reloads are ignored and rounds are never consumed.
    pub fn set_realistic_mag_cap(&mut self, enabled: bool) {
        self.realistic_mag_cap = enabled;
        if enabled {
            self.ammo = self.ammo.min(self.weapon.magazine).max(1);
            self.reserve = self.reserve.min(self.weapon.reserve).max(1);
        } else {
            // Leaving the cap: drop any reload in progress and refill the magazine.
            self.reloading = false;
            self.reload_left = 0.0;
            self.ammo = self.weapon.magazine;
            self.reserve = self.weapon.reserve;
        }
    }

    /// `true` when the realistic magazine / reload cap is active.
    pub fn realistic_mag_cap(&self) -> bool {
        self.realistic_mag_cap
    }

    /// Seconds between trigger pulls for the next shot: the RPM ramp value at the current shot
    /// index, divided by the ADS fire-rate multiplier while aiming.
    fn shot_interval_now(&self) -> f32 {
        let rpm = self.weapon.rpm_at(self.shot_index);
        let ads = if self.aiming { self.weapon.ads.fire_rate_multiplier.max(0.05) } else { 1.0 };
        (60.0 / rpm.max(1.0) / ads).max(0.01)
    }

    /// Effective cone half-angle (degrees) right now: first-shot spread + bloom + pellet cone,
    /// scaled by movement, air, crouch and ADS multipliers, capped at 30°.
    fn current_cone_deg(&self, pellet_cone_deg: f32) -> f32 {
        let p = &self.effective.params;
        let speed = self.speed();
        let above = speed > p.deadzone_speed_mps;
        let airborne = !self.grounded;
        let aim_mult = if self.aiming { self.weapon.ads.spread_multiplier } else { 1.0 };
        ((self.weapon.first_shot_spread_deg + self.bloom + pellet_cone_deg)
            * if above { self.weapon.moving_spread_multiplier } else { 1.0 }
            * if airborne { self.weapon.air_spread_multiplier } else { 1.0 }
            * if self.crouching { self.weapon.crouching_spread_multiplier } else { 1.0 }
            * aim_mult)
            .min(30.0)
    }

    /// Centre of the hit sphere for a shot at the current tick (lead model for projectile drills).
    fn target_center_for_shot(&self, eye: [f32; 3], t: &Target, projectile_speed_mps: f32) -> [f32; 3] {
        if projectile_speed_mps > 0.0 {
            // Lead model: the projectile takes `dist / speed` seconds to arrive, so test
            // against where the target will be when the round gets there.
            let d = dist(eye, t.pos);
            let tflight = d / projectile_speed_mps;
            add(t.pos, scale(self.target_velocity(t), tflight))
        } else {
            t.pos
        }
    }

    /// Resolve one trigger pull. `alt` is the weapon's alt-fire spec when the alt-fire input
    /// triggered this shot (see `update_weapon`), `None` for a normal shot.
    fn fire_shot(&mut self, alt: Option<AltFireSpec>) {
        let p = self.effective.params.clone();
        // Bottomless magazine (default): never consume ammo, never reload.
        if self.realistic_mag_cap {
            if self.ammo == 0 {
                self.start_reload();
                return;
            }
            self.ammo -= 1;
        }
        self.shots_fired += 1;
        self.round_shots += 1;
        self.fire_cooldown = self.shot_interval_now();

        // --- pellet configuration for this trigger pull ---
        let (pellets, pellet_cone, bias, pellet_dmg_mult, hs_mult) = match alt {
            Some(a) => (
                a.pellets().max(1),
                a.cone_deg().max(0.0),
                a.center_bias(),
                a.damage_multiplier(),
                self.weapon.headshot_multiplier,
            ),
            None => match &self.weapon.pellets {
                Some(ps) => (
                    ps.count.max(1),
                    ps.cone_deg.max(0.0),
                    ps.center_bias,
                    ps.damage_multiplier,
                    ps.headshot_multiplier,
                ),
                None => (1, 0.0, 0.0, 1.0, self.weapon.headshot_multiplier),
            },
        };
        let n_pellets = (pellets as usize).clamp(1, MAX_PELLETS);
        self.pellets_last = n_pellets as u32;
        self.pellet_hits_last = 0;

        let speed = self.speed();
        let above_deadzone = speed > p.deadzone_speed_mps;
        let cone = self.current_cone_deg(pellet_cone);

        let mut ev = DrillEvent::new(EventKind::ShotFired, self.tick);
        ev.value = cone;
        self.events.push(ev);

        self.cs_total += 1;
        if !above_deadzone {
            self.cs_clean += 1;
        } else {
            let mut blocked = DrillEvent::new(EventKind::VelocityBlocked, self.tick);
            blocked.value = speed;
            self.events.push(blocked);
        }

        // --- aim ray with recoil; one cone sample per pellet ---
        let eye = self.eye_pos();
        let (f, r, u) = aim_basis(self.yaw + self.recoil_yaw, self.pitch + self.recoil_pitch);
        // Stack buffer (no heap allocation on the hot path). A single-pellet shot draws from
        // the RNG exactly once, identical to the pre-v0.4 single-projectile path.
        let mut pellet_dirs = [[0.0_f32; 3]; MAX_PELLETS];
        for d in pellet_dirs.iter_mut().take(n_pellets) {
            *d = sample_cone_biased(f, r, u, cone, bias, &mut self.rng);
        }

        // --- hit detection: every pellet resolves against the nearest active target ---
        // Single smooth ball hit volume: one sphere of radius t.radius centred on the target.
        // There is no separate head orb; the "head zone" is the upper cap of the same ball. A
        // pellet whose entry point lands at least HEAD_ZONE_FRAC * radius above the centre
        // counts as a headshot, anything below is a body hit.
        let mut on_target = false;
        let mut dmg_by_slot = [0.0_f32; MAX_PELLETS];
        let mut hits_by_slot = [0u32; MAX_PELLETS];
        let mut head_by_slot = [false; MAX_PELLETS];
        let mut any_hit = false;
        let mut pellet_hits = 0u32;
        let mut pellet_landed = [false; MAX_PELLETS];
        {
            let slots = self.targets.len().min(MAX_PELLETS);
            for t in self.targets.iter().take(slots) {
                if t.is_active()
                    && t.visible
                    && ray_sphere(eye, f, self.target_center_for_shot(eye, t, p.projectile_speed_mps), t.radius).is_some()
                {
                    on_target = true;
                    break;
                }
            }
            for (pellet_idx, dir) in pellet_dirs.iter().take(n_pellets).enumerate() {
                let mut best: Option<(usize, bool, f32)> = None; // (slot, headshot, t)
                for (slot, t) in self.targets.iter().take(slots).enumerate() {
                    if !t.is_active() || !t.visible {
                        continue;
                    }
                    let body_center = self.target_center_for_shot(eye, t, p.projectile_speed_mps);
                    if let Some(t_hit) = ray_sphere(eye, *dir, body_center, t.radius) {
                        let hit_y = eye[1] + dir[1] * t_hit;
                        let headshot = hit_y - body_center[1] >= t.radius * HEAD_ZONE_FRAC;
                        if best.is_none_or(|(_, _, bt)| t_hit < bt) {
                            best = Some((slot, headshot, t_hit));
                        }
                    }
                }
                if let Some((slot, headshot, _t_hit)) = best {
                    pellet_landed[pellet_idx] = true;
                    let body_center = self.target_center_for_shot(eye, &self.targets[slot], p.projectile_speed_mps);
                    let dist_m = dist(eye, body_center);
                    let falloff = self.weapon.falloff_multiplier(dist_m);
                    let dmg = self.weapon.damage * pellet_dmg_mult * falloff * if headshot { hs_mult } else { 1.0 };
                    dmg_by_slot[slot] += dmg;
                    hits_by_slot[slot] += 1;
                    head_by_slot[slot] |= headshot;
                    pellet_hits += 1;
                    any_hit = true;
                }
            }
        }
        self.pellet_hits_last = pellet_hits;
        // Per-pellet spread markers relative to the aim ray before the cone sample: the HUD
        // draws one diegetic dot per pellet (solid = landed, hollow = missed) so the player
        // can see the cone placement of every shell.
        let mut marks = [(0.0_f32, 0.0_f32, false); MAX_PELLETS];
        for (i, d) in pellet_dirs.iter().take(n_pellets).enumerate() {
            let fwd = dot(*d, f).max(1e-4);
            let dx = dot(*d, r).atan2(fwd).to_degrees();
            let dy = dot(*d, u).atan2(fwd).to_degrees();
            marks[i] = (dx, dy, pellet_landed[i]);
        }
        self.pellet_marks = marks;

        // --- recoil state before applying this shot ---
        let fresh = !self.has_fired || self.reset_progress >= RESET_DISCIPLINE_THRESHOLD;
        self.reset_disc_total += 1;
        if fresh {
            self.reset_disc_ok += 1;
            self.shot_index = 0;
            self.recoil_pitch = 0.0;
            self.recoil_yaw = 0.0;
            self.recoil_total_pitch = 0.0;
            self.recoil_total_yaw = 0.0;
        }
        let (kp, ky) = recoil_curve(&self.pattern, self.shot_index);
        // Aiming down sights scales the kick by the weapon's ADS recoil multiplier.
        let ads_recoil = if self.aiming { self.weapon.ads.recoil_multiplier } else { 1.0 };
        self.recoil_pitch += kp * ads_recoil;
        self.recoil_yaw += ky * ads_recoil;
        self.recoil_total_pitch = self.recoil_pitch;
        self.recoil_total_yaw = self.recoil_yaw;
        self.shot_index += 1;

        // Tap cadence ring (single-fire weapons only).
        if matches!(self.weapon.fire_mode, FireMode::Single | FireMode::Bolt) {
            self.tap_times[self.tap_head % 8] = self.elapsed;
            self.tap_head = self.tap_head.wrapping_add(1);
            if self.tap_len < 8 {
                self.tap_len += 1;
            }
        }

        // Milliseconds since the previous shot's recoil began resetting (0 when fully reset).
        let reset_ms_for_log = (1.0 - self.reset_progress).clamp(0.0, 1.0)
            * (self.weapon.recoil.reset_delay_s + self.weapon.reset_time_s())
            * 1000.0;

        // --- resolve hit / miss ---
        if any_hit {
            // Primary target: the first slot hit by any pellet (single-pellet shots have exactly one).
            let live_slots = self.targets.len().min(MAX_PELLETS);
            let primary = (0..live_slots).find(|&s| hits_by_slot[s] > 0).unwrap_or(0);
            let (exposed_at, moving) = {
                let t = &self.targets[primary];
                (t.exposed_at, !matches!(t.motion, Motion::Static))
            };
            let target_pos = self.targets[primary].pos;
            let reaction_ms = ((self.elapsed - exposed_at).max(0.0)) * 1000.0;
            let dist_m = dist(eye, target_pos);
            let err_deg = angular_error_deg(eye, f, target_pos);
            let overshoot_deg = self.yaw_overshoot_deg(eye, f, target_pos);
            let flick_deg = self.yaw_travel.abs();
            let primary_head = head_by_slot[primary];
            let primary_dmg = dmg_by_slot[primary];
            let late = reaction_ms > self.effective.params.reaction_window_ms as f32;
            let combo_mult = 1.0 + (self.combo as f32 * self.effective.scoring.combo_bonus_per_stack).min(1.0);
            let mut hit_mult = if late { self.effective.scoring.late_hit_multiplier } else { 1.0 };
            if primary_head {
                hit_mult *= 1.25;
            }
            // Pellet efficiency: a full-pellet hit scores full points, a 4/12 hit a third.
            let efficiency = (pellet_hits as f32 / n_pellets as f32).clamp(0.0, 1.0);
            self.score += self.effective.scoring.points_per_hit
                * efficiency
                * hit_mult
                * combo_mult
                * self.effective.score_multiplier;

            self.shots_hit += 1;
            self.round_hits += 1;
            if primary_head {
                self.heads_hit += 1;
            }
            self.combo += 1;
            self.best_combo = self.best_combo.max(self.combo);
            self.reaction_sum += reaction_ms;
            self.reaction_count += 1;
            self.error_sum += err_deg;
            self.error_count += 1;
            self.last_shot_hit = true;
            self.last_hit_head = primary_head;
            self.last_reaction_ms = reaction_ms;
            self.last_damage = primary_dmg;

            // One Hit (and Kill) event per target the pellets landed on.
            let mut killed_any = false;
            for slot in 0..live_slots {
                if hits_by_slot[slot] == 0 {
                    continue;
                }
                let id = self.targets[slot].id;
                let slot_pos = self.targets[slot].pos;
                let damage = dmg_by_slot[slot];
                let headshot = head_by_slot[slot];
                let killed;
                {
                    let t = &mut self.targets[slot];
                    t.hp -= damage;
                    killed = t.hp <= 0.0;
                }
                let mut hit_ev = DrillEvent::new(EventKind::Hit, self.tick);
                hit_ev.target_id = id;
                hit_ev.value = damage;
                hit_ev.hit = true;
                hit_ev.headshot = headshot;
                hit_ev.on_target = true;
                self.events.push(hit_ev);
                if killed {
                    killed_any = true;
                    self.kills += 1;
                    self.zone_kills += 1;
                    self.score += self.effective.scoring.points_per_kill * combo_mult * self.effective.score_multiplier;
                    let mut kill_ev = DrillEvent::new(EventKind::Kill, self.tick);
                    kill_ev.target_id = id;
                    kill_ev.value = damage;
                    kill_ev.hit = true;
                    kill_ev.headshot = headshot;
                    self.events.push(kill_ev);
                    self.on_kill(slot, slot_pos, err_deg, reaction_ms);
                }
            }

            self.push_shot(ShotRecord {
                index: self.shots_fired.saturating_sub(1),
                target_id: self.targets[primary].id,
                hit: true,
                headshot: primary_head,
                reaction_ms,
                error_deg: err_deg,
                reset_ms: reset_ms_for_log,
                distance_m: dist_m,
                moving,
                on_target: true,
                overshoot_deg,
                flick_deg,
            });
            self.feed_hit_axes(reaction_ms, err_deg, killed_any, primary_head, dist_m, moving);
        } else {
            self.combo = 0;
            self.last_shot_hit = false;
            self.last_hit_head = false;
            self.last_damage = 0.0;
            let penalty = self.effective.scoring.miss_time_penalty_ms as f32 / 1000.0;
            self.penalty_s += penalty;
            let mut miss_ev = DrillEvent::new(EventKind::Miss, self.tick);
            miss_ev.on_target = on_target;
            self.events.push(miss_ev);
            // Angular distance from the ray to the nearest active target (for precision scoring).
            let flick_deg = self.yaw_travel.abs();
            let err_deg = self.nearest_target_error(eye, f);
            self.error_sum += err_deg;
            self.error_count += 1;
            self.push_shot(ShotRecord {
                index: self.shots_fired.saturating_sub(1),
                target_id: 0,
                hit: false,
                headshot: false,
                reaction_ms: 0.0,
                error_deg: err_deg,
                reset_ms: reset_ms_for_log,
                distance_m: 0.0,
                moving: false,
                on_target,
                overshoot_deg: 0.0,
                flick_deg,
            });
        }

        // The flick direction only applies to the shot that just resolved.
        self.yaw_travel = 0.0;

        // Reset timers: the trigger has just fired.
        self.has_fired = true;
        self.reset_progress = 0.0;
        self.reset_delay_left = self.weapon.recoil.reset_delay_s;
        self.since_shot = 0.0;
        self.reset_ready_emitted = false;

        // Bloom grows per shot (capped) and decays when not firing.
        self.bloom = (self.bloom + self.weapon.bloom_per_shot_deg).min(self.weapon.bloom_max_deg);

        if self.realistic_mag_cap && self.ammo == 0 {
            self.start_reload();
        }
    }

    fn target_velocity(&self, t: &Target) -> [f32; 3] {
        match t.motion {
            Motion::Static => [0.0; 3],
            Motion::BounceX { speed, .. } => [speed * t.motion_dir, 0.0, 0.0],
            Motion::Sine { amp, period, phase } => {
                let w = std::f32::consts::TAU / period.max(0.05);
                [amp * w * (w * self.elapsed + phase).cos(), 0.0, 0.0]
            }
        }
    }

    fn nearest_target_error(&self, eye: [f32; 3], f: [f32; 3]) -> f32 {
        let mut best = 30.0_f32;
        for t in &self.targets {
            if t.is_active() && t.visible {
                best = best.min(angular_error_deg(eye, f, t.pos));
            }
        }
        best
    }

    fn feed_hit_axes(&mut self, reaction_ms: f32, err_deg: f32, killed: bool, headshot: bool, dist_m: f32, moving: bool) {
        let reaction_score = (100.0 - (reaction_ms - 180.0).max(0.0) / 7.0).clamp(0.0, 100.0);
        let precision_score = (100.0 - err_deg * 12.0).clamp(0.0, 100.0);
        self.axis_acc[Axis::Accuracy.index()].push(if headshot { 100.0 } else { 82.0 }, 1.0);
        if reaction_ms < 1500.0 {
            self.axis_acc[Axis::Reaction.index()].push(reaction_score, 1.0);
        }
        self.axis_acc[Axis::Precision.index()].push(precision_score, 1.0);
        if killed {
            self.axis_acc[Axis::Switching.index()].push((100.0 - (reaction_ms - 400.0).max(0.0) / 12.0).clamp(0.0, 100.0), 0.5);
        }
        if moving {
            self.axis_acc[Axis::Tracking.index()].push(precision_score, 0.5);
        }
        let ideal = if dist_m > 25.0 { 100.0 } else { 85.0 };
        self.axis_acc[Axis::TapCadence.index()].push(if headshot { ideal } else { ideal * 0.6 }, 0.25);
    }

    /// Called when a target is killed: schedule its replacement.
    fn on_kill(&mut self, slot: usize, _pos: [f32; 3], _err: f32, _reaction: f32) {
        match self.archetype {
            DrillArchetype::PreAimPathing | DrillArchetype::MultiAngleSiteClear => {
                // The script advances to the next angle on the next tick (see update_script).
                self.schedule_respawn_or_next(slot);
            }
            DrillArchetype::UtilityFlashTurnReact => {
                self.schedule_respawn_or_next(slot);
            }
            DrillArchetype::ZoneThirdPartyRotation => {
                let kills_per_zone = 2;
                if self.zone_kills >= kills_per_zone {
                    self.zone_kills = 0;
                    self.zone_time = 0.0;
                    self.zone_index = (self.zone_index + 1) % self.effective.params.zone_count.max(1);
                    let mut ev = DrillEvent::new(EventKind::ZoneChanged, self.tick);
                    ev.value = self.zone_index as f32;
                    self.events.push(ev);
                }
                self.respawn_slot(slot);
            }
            DrillArchetype::ColdStartDiagnosticGauntlet => {
                self.schedule_spawn_for_kind(slot, 0.08 + 0.05 * slot as f32);
            }
            _ => {
                self.respawn_slot(slot);
            }
        }
    }

    fn schedule_respawn_or_next(&mut self, slot: usize) {
        let delay = self.respawn_time_s();
        let id = self.targets[slot].id;
        if matches!(self.archetype, DrillArchetype::PreAimPathing | DrillArchetype::MultiAngleSiteClear) {
            // The script owns this slot: hide it and advance to the next angle immediately.
            self.targets[slot].visible = false;
            self.targets[slot].state = TState::Hidden(1.0e6);
            let mut ev = DrillEvent::new(EventKind::TargetHidden, self.tick);
            ev.target_id = id;
            self.events.push(ev);
            let step = match self.script {
                Script::PreAim { step, .. } => step,
                _ => 0,
            };
            self.preaim_finish(step, true);
        } else if self.archetype == DrillArchetype::UtilityFlashTurnReact {
            // Stay hidden (owner script) until the next flash turn is scheduled.
            self.targets[slot].visible = false;
            self.targets[slot].state = TState::Hidden(1.0e6);
            let mut ev = DrillEvent::new(EventKind::TargetHidden, self.tick);
            ev.target_id = id;
            self.events.push(ev);
        } else {
            self.hidden_until = self.elapsed + delay;
            self.targets[slot].visible = false;
            self.targets[slot].state = TState::Hidden(delay.max(0.02));
            let mut ev = DrillEvent::new(EventKind::TargetHidden, self.tick);
            ev.target_id = id;
            self.events.push(ev);
        }
    }

    fn respawn_slot(&mut self, slot: usize) {
        let delay = self.respawn_time_s().max(0.02);
        let id = self.targets[slot].id;
        {
            let t = &mut self.targets[slot];
            t.visible = false;
            t.hp = 0.0;
            t.state = TState::Hidden(delay);
        }
        let mut ev = DrillEvent::new(EventKind::TargetHidden, self.tick);
        ev.target_id = id;
        ev.value = delay;
        self.events.push(ev);
    }

    fn schedule_spawn_for_kind(&mut self, slot: usize, delay: f32) {
        let keep = self.targets[slot].axis_tag;
        self.schedule_spawn(slot, delay);
        self.targets[slot].axis_tag = keep;
    }

    /// Close the current pre-aim angle (killed or timed out), emit `SubRoundDone` and move on.
    fn preaim_finish(&mut self, step: u32, killed: bool) {
        let steps = self.effective.params.preaim_steps.max(1);
        if !killed {
            self.combo = 0;
            self.axis_acc[Axis::Accuracy.index()].push(0.0, 1.0);
        }
        let mut ev = DrillEvent::new(EventKind::SubRoundDone, self.tick);
        ev.target_id = step;
        ev.value = if killed { 100.0 } else { 0.0 };
        self.events.push(ev);
        let next = if step + 1 >= steps { 0 } else { step + 1 };
        self.script = Script::PreAim { step: next, phase_t: 0.0 };
        self.begin_preaim_step(next);
    }

    // ------------------------------------------------------------------ updates

    fn update_targets(&mut self, dt: f32) {
        // Motion + exposure lifecycle.
        let peek = self.peek_window_s();
        for slot in 0..self.targets.len() {
            let state = self.targets[slot].state;
            match state {
                TState::Waiting(mut t) => {
                    t -= dt;
                    if t <= 0.0 {
                        self.activate(slot);
                    } else {
                        self.targets[slot].state = TState::Waiting(t);
                    }
                }
                TState::Hidden(mut t) => {
                    t -= dt;
                    if t <= 0.0 {
                        let keep_tag = self.targets[slot].axis_tag;
                        if self.archetype == DrillArchetype::ColdStartDiagnosticGauntlet
                            || self.archetype == DrillArchetype::ZoneThirdPartyRotation
                        {
                            // Re-spawn at a fresh position, keeping the round / zone tag.
                            self.schedule_spawn(slot, 0.0);
                            self.targets[slot].axis_tag = keep_tag;
                        } else {
                            let round_tag = if matches!(self.archetype, DrillArchetype::PreAimPathing | DrillArchetype::MultiAngleSiteClear) {
                                match self.script {
                                    Script::PreAim { step, .. } => step.min(255) as u8,
                                    _ => 0,
                                }
                            } else {
                                0
                            };
                            self.schedule_spawn(slot, 0.0);
                            if round_tag != 0 {
                                self.targets[slot].axis_tag = round_tag;
                            }
                        }
                    } else {
                        self.targets[slot].state = TState::Hidden(t);
                    }
                }
                TState::Active => {
                    if peek > 0.0 {
                        let left = self.targets[slot].expose_left - dt;
                        if left <= 0.0 {
                            self.hide(slot, self.hidden_time_s());
                        } else {
                            self.targets[slot].expose_left = left;
                        }
                    }
                }
            }
            // Motion is applied to every non-down slot (waiting targets slide in with their base).
            let t_sec = self.elapsed;
            let slot_ref = &mut self.targets[slot];
            match slot_ref.motion {
                Motion::Static => {
                    slot_ref.pos = slot_ref.base;
                }
                Motion::BounceX { half, speed } => {
                    slot_ref.pos[1] = slot_ref.base[1];
                    slot_ref.pos[2] = slot_ref.base[2];
                    slot_ref.pos[0] += speed * slot_ref.motion_dir * dt;
                    let c = slot_ref.base[0];
                    if slot_ref.pos[0] > c + half {
                        slot_ref.pos[0] = c + half;
                        slot_ref.motion_dir = -1.0;
                    } else if slot_ref.pos[0] < c - half {
                        slot_ref.pos[0] = c - half;
                        slot_ref.motion_dir = 1.0;
                    }
                }
                Motion::Sine { amp, period, phase } => {
                    slot_ref.pos = slot_ref.base;
                    slot_ref.pos[0] = slot_ref.base[0]
                        + amp * (std::f32::consts::TAU * t_sec / period.max(0.05) + phase).sin();
                }
            }
        }

        // Gauntlet round timing.
        if let Script::Gauntlet { round, mut phase_t } = self.script {
            let total = self.effective.params.sequence_len.max(1);
            // `round == total` is the sentinel for "every mini-round closed": the clock stops so
            // the gauntlet reports exactly `sequence_len` rounds and `check_finish` ends the run.
            if round < total {
                phase_t += dt;
                let len = self.gauntlet_round_len();
                if phase_t >= len {
                    self.finish_gauntlet_round(round);
                    let next = round + 1;
                    if next < total {
                        self.script = Script::Gauntlet { round: next, phase_t: 0.0 };
                        self.begin_gauntlet_round(next);
                    } else {
                        self.script = Script::Gauntlet { round: total, phase_t: 0.0 };
                    }
                } else {
                    self.script = Script::Gauntlet { round, phase_t };
                }
            }
        }
        // Make sure the active target is highlighted (first active slot, or lowest HP target).
        let mut best_slot: Option<usize> = None;
        for (i, t) in self.targets.iter().enumerate() {
            if t.is_active() && t.visible {
                best_slot = Some(i);
                break;
            }
        }
        for (i, t) in self.targets.iter_mut().enumerate() {
            t.highlighted = Some(i) == best_slot;
        }
    }

    fn update_preaim_script(&mut self, dt: f32) {
        if let Script::PreAim { step, mut phase_t } = self.script {
            let budget = self.effective.params.preaim_step_ms as f32 / 1000.0;
            phase_t += dt;
            self.script = Script::PreAim { step, phase_t };
            // A step ends when the target is killed (handled in on_kill) or when its budget is up.
            if phase_t >= budget {
                let active = self.targets[0].is_active();
                if active {
                    self.targets[0].visible = false;
                }
                self.preaim_finish(step, false);
            }
        }
    }

    fn update_flash_script(&mut self, dt: f32) {
        if let Script::FlashTurn { turns, mut phase_t } = self.script {
            phase_t += dt;
            self.script = Script::FlashTurn { turns, phase_t };
            let scale = self.effective.params.script_speed_scale.max(0.05);
            let cycle = 2.4 / scale;
            let down = matches!(self.targets[0].state, TState::Hidden(t) if t > 1.0e5);
            // The episode ends when the turn cycle elapses, or shortly after the target is down.
            let done_early = down && phase_t >= 0.75 * cycle;
            if phase_t >= cycle || done_early {
                // If the target was still up when the episode ended, the turn was too slow.
                if self.targets[0].is_active() {
                    self.combo = 0;
                    self.axis_acc[Axis::Reaction.index()].push(0.0, 1.0);
                }
                let next = turns.wrapping_add(1);
                self.script = Script::FlashTurn { turns: next, phase_t: 0.0 };
                self.begin_flash_turn(0.0);
            }
        }
    }

    fn update_weapon(&mut self, input: &InputFrame, dt: f32) {
        // Reload timer (only reachable with the realistic magazine cap enabled).
        if self.reloading {
            self.reload_left -= dt;
            if self.reload_left <= 0.0 {
                self.finish_reload();
            }
        }
        if self.realistic_mag_cap && input.reload && self.ammo < self.weapon.magazine {
            self.start_reload();
        }
        // Fire cooldown, bursts and bloom decay.
        self.fire_cooldown = (self.fire_cooldown - dt).max(0.0);
        let want_fire = input.fire && !self.finished;
        let pressed = want_fire && !self.trigger_prev;
        let released = !want_fire;
        // Alt-fire (weapon secondary trigger), edge-detected like the primary trigger.
        let want_alt = input.weapon_alt && !self.finished;
        let alt_pressed = want_alt && !self.alt_prev;

        let interval = self.weapon.shot_interval_s();
        // A pending / newly pressed alt-fire burst takes priority over the primary trigger.
        let alt_busy = self.alt_burst_left > 0 || (alt_pressed && self.weapon.alt_fire.is_some());
        // Determine whether a round leaves the barrel this tick.
        let mut fire_now = false;
        if !alt_busy {
            match self.weapon.fire_mode {
                FireMode::Auto => {
                    if want_fire && !self.reloading && self.fire_cooldown <= 0.0 {
                        fire_now = true;
                    }
                }
                FireMode::Single | FireMode::Bolt => {
                    if pressed && !self.reloading && self.fire_cooldown <= 0.0 {
                        fire_now = true;
                    }
                }
                FireMode::Burst => {
                    if self.burst_left == 0 && pressed && !self.reloading && self.fire_cooldown <= 0.0 {
                        self.burst_left = self.weapon.burst_count.max(1);
                        self.burst_timer = 0.0;
                    }
                }
            }
            if self.weapon.fire_mode == FireMode::Burst
                && self.burst_left > 0
                && !self.reloading
                && self.burst_timer <= 0.0
                && self.fire_cooldown <= 0.0
            {
                fire_now = true;
            }
        }
        // A held auto trigger keeps generating shots even across sub-ticks.
        if fire_now {
            self.fire_shot(None);
            if self.weapon.fire_mode == FireMode::Burst {
                self.burst_left = self.burst_left.saturating_sub(1);
                self.burst_timer = self.weapon.burst_delay_s.max(0.02);
                if self.burst_left == 0 {
                    self.fire_cooldown = interval;
                } else {
                    // Next round inside the burst after burst_delay.
                    self.fire_cooldown = 0.0;
                    self.burst_timer = self.weapon.burst_delay_s.max(0.02);
                }
            }
        } else if self.burst_left > 0 && self.burst_timer > 0.0 {
            self.burst_timer -= dt;
            if self.burst_timer <= 0.0 {
                // Ready for the next burst round on the next tick.
            }
        }
        let _ = released;

        // --- weapon alt-fire (secondary trigger) ---
        if alt_pressed && !self.reloading && self.fire_cooldown <= 0.0 && self.alt_burst_left == 0 {
            if let Some(spec) = self.weapon.alt_fire {
                // An alt-fire cancels any primary burst still queued.
                self.burst_left = 0;
                match spec {
                    AltFireSpec::Blast { .. } => self.fire_shot(Some(spec)),
                    AltFireSpec::Burst { rounds, interval_s, .. } => {
                        let rounds = rounds.max(1);
                        if interval_s <= 0.0 {
                            // All rounds leave in the same tick.
                            for _ in 0..rounds {
                                self.fire_shot(Some(spec));
                            }
                        } else {
                            self.alt_burst_left = rounds;
                            self.alt_burst_spec = Some(spec);
                            self.alt_burst_timer = 0.0;
                        }
                    }
                }
            }
        }
        // Continue a pending alt-fire burst: one round per `interval_s`.
        if self.alt_burst_left > 0 && !self.reloading {
            if self.alt_burst_timer > 0.0 {
                self.alt_burst_timer -= dt;
            }
            if self.alt_burst_timer <= 0.0 && self.fire_cooldown <= 0.0 {
                if let Some(spec) = self.alt_burst_spec {
                    self.fire_shot(Some(spec));
                    self.alt_burst_left -= 1;
                    if self.alt_burst_left == 0 {
                        self.alt_burst_spec = None;
                        self.fire_cooldown = interval;
                    } else {
                        let step = match spec {
                            AltFireSpec::Burst { interval_s, .. } => interval_s,
                            _ => 0.0,
                        };
                        // Next burst round fires after `interval_s`.
                        self.fire_cooldown = 0.0;
                        self.alt_burst_timer = step.max(0.02);
                    }
                } else {
                    self.alt_burst_left = 0;
                }
            }
        }

        // Bloom decay once the trigger is not producing shots.
        if !want_fire || self.reloading {
            self.bloom = (self.bloom - self.weapon.bloom_recovery_per_s * dt).max(0.0);
        }

        // Recoil reset.
        if self.has_fired {
            self.since_shot += dt;
            if self.reset_progress < 1.0 {
                if self.reset_delay_left > 0.0 {
                    self.reset_delay_left -= dt;
                } else {
                    self.reset_progress = (self.reset_progress + self.weapon.recoil.reset_speed * dt).min(1.0);
                    let k = 1.0 - self.reset_progress;
                    self.recoil_pitch = self.recoil_total_pitch * k;
                    self.recoil_yaw = self.recoil_total_yaw * k;
                    if self.reset_progress >= 1.0 {
                        self.recoil_pitch = 0.0;
                        self.recoil_yaw = 0.0;
                        self.shot_index = 0;
                        if !self.reset_ready_emitted {
                            self.reset_ready_emitted = true;
                            let mut ev = DrillEvent::new(EventKind::ResetReady, self.tick);
                            ev.value = self.since_shot * 1000.0;
                            self.events.push(ev);
                        }
                    }
                }
            }
        }

        // Trigger edge memory.
        self.trigger_prev = want_fire;
        self.alt_prev = want_alt;
    }

    fn tick_axes(&mut self) {
        // On-target bookkeeping for tracking-style drills.
        let eye = self.eye_pos();
        let (f, _, _) = aim_basis(self.yaw + self.recoil_yaw, self.pitch + self.recoil_pitch);
        let mut on_any = false;
        for t in &self.targets {
            if t.is_active() && t.visible && ray_sphere(eye, f, t.pos, t.radius).is_some() {
                on_any = true;
            }
        }
        self.total_ticks += 1;
        if on_any {
            self.on_target_ticks += 1;
        }
        let tick = self.total_ticks;
        let cs_pct = self.counter_strafe_pct();
        let disc_pct = self.reset_discipline_pct();
        // Tracking axis for continuous tracking drills: share of ticks on target.
        if matches!(self.archetype, DrillArchetype::SmoothLinearTracking | DrillArchetype::ReactiveStrafeTracking)
            && tick.is_multiple_of(12)
        {
            self.axis_acc[Axis::Tracking.index()].push(if on_any { 100.0 } else { 0.0 }, 0.15);
        }
        // Movement axis: reward staying still while shooting and using the velocity gate.
        if self.cs_total > 0 && tick.is_multiple_of(60) {
            self.axis_acc[Axis::Movement.index()].push(cs_pct, 0.1);
        }
        // Counter-strafe axis for the gate drill and any drill with velocity pressure.
        if matches!(self.archetype, DrillArchetype::VelocityGateCounterStrafe | DrillArchetype::PeekCoverDiscipline | DrillArchetype::OutnumberedIsolation | DrillArchetype::CloseQuartersBurstConfirm | DrillArchetype::ColdStartDiagnosticGauntlet | DrillArchetype::AntiTradeMultiPeekTiming | DrillArchetype::JigglePeekInfoOneTapPunish)
            && self.cs_total > 0
            && tick.is_multiple_of(30)
        {
            self.axis_acc[Axis::CounterStrafe.index()].push(cs_pct, 0.2);
        }
        // Recoil reset axis.
        if self.reset_disc_total > 0 && tick.is_multiple_of(30) {
            self.axis_acc[Axis::RecoilReset.index()].push(disc_pct, 0.15);
        }
        // Angle clearing for preaim / zone / peek drills: credit holding the aim at head height
        // on the active target's line.
        if matches!(self.archetype, DrillArchetype::ZoneThirdPartyRotation | DrillArchetype::AngleHoldReaction | DrillArchetype::CameraOffsetPeekAdvantage | DrillArchetype::VerticalityHighGroundRetake | DrillArchetype::PreAimPathing | DrillArchetype::MultiAngleSiteClear | DrillArchetype::AntiTradeMultiPeekTiming | DrillArchetype::JigglePeekInfoOneTapPunish)
            && tick.is_multiple_of(45)
        {
            let pitch_ok = (self.pitch - 4.0).abs() < 14.0;
            self.axis_acc[Axis::AngleClearing.index()].push(if pitch_ok { 88.0 } else { 45.0 }, 0.1);
        }
        // Tap cadence axis for the flagship: how close the rolling cadence is to the ideal rhythm.
        if matches!(self.archetype, DrillArchetype::LongRangeTapReset | DrillArchetype::PistolRoundEcoSpam) && self.tap_len >= 2 && tick.is_multiple_of(30) {
            let ideal = self.weapon.ideal_tap_rpm();
            let rpm = self.tap_cadence_rpm();
            let err = ((rpm - ideal).abs() / ideal).min(1.0);
            self.axis_acc[Axis::TapCadence.index()].push((1.0 - err) * 100.0, 0.2);
        }
    }

    fn check_finish(&mut self) {
        let duration = self.effective.duration_s;
        if self.elapsed + self.penalty_s >= duration && !self.finished {
            self.finished = true;
            // Finalize the gauntlet's in-flight round.
            if let Script::Gauntlet { round, .. } = self.script {
                let total = self.effective.params.sequence_len.max(1);
                if round < total && (self.round_scores.len() as u32) <= round {
                    self.finish_gauntlet_round(round);
                }
            }
            let score = self.score.round().max(0.0) as u32;
            let mut ev = DrillEvent::new(EventKind::DrillFinished, self.tick);
            ev.value = score as f32;
            self.events.push(ev);
        }
    }
}

/// Drill id recommended when `axis` is the weakest measured axis.
pub fn drill_for_axis(axis: Axis) -> &'static str {
    match axis {
        Axis::Accuracy => "01_static_grid_acquisition",
        Axis::Reaction => "06_angle_hold_reaction",
        Axis::Tracking => "03_smooth_linear_tracking",
        Axis::Precision => "02_micro_flick_head_line",
        Axis::Switching => "05_multi_target_switching",
        Axis::AngleClearing => "07_pre_aim_pathing",
        Axis::CounterStrafe => "17_velocity_gate_counter_strafe",
        Axis::RecoilReset => "18_recoil_trace",
        Axis::TapCadence => "21_long_range_tap_reset",
        Axis::Movement => "08_peek_cover_discipline",
    }
}

impl DrillTrait for Drill {
    fn archetype(&self) -> DrillArchetype {
        self.archetype
    }

    fn preset(&self) -> GenrePreset {
        self.preset
    }

    fn config(&self) -> &DrillConfig {
        &self.config
    }

    fn reset(&mut self) {
        self.reset_run();
    }

    fn set_realistic_mag_cap(&mut self, enabled: bool) {
        Drill::set_realistic_mag_cap(self, enabled);
    }

    fn realistic_mag_cap(&self) -> bool {
        self.realistic_mag_cap
    }

    fn set_preset(&mut self, preset: GenrePreset) {
        self.preset = preset;
        self.effective = self.config.for_preset(preset);
        self.reset_run();
    }

    fn step(&mut self, input: &InputFrame, dt_s: f32) -> &[DrillEvent] {
        self.events.clear();
        if self.finished {
            return &self.events;
        }
        if self.pending_start {
            self.pending_start = false;
            let mut ev = DrillEvent::new(EventKind::DrillStarted, self.tick);
            ev.value = self.effective.duration_s;
            self.events.push(ev);
            // Initial audio cues are raised while scheduling the first spawns in `reset_run`,
            // before the event buffer is cleared here; emit them again so the opening cue of a
            // run is never lost.
            let eye = self.eye_pos();
            let cues: Vec<(EntityId, [f32; 3])> = self
                .targets
                .iter()
                .filter(|t| t.from_audio_cue && matches!(t.state, TState::Waiting(_)))
                .map(|t| (t.id, t.base))
                .collect();
            for (id, base) in cues {
                let to = crate::ballistics::sub(base, eye);
                let az = to[0].atan2(-to[2]).to_degrees();
                let mut cev = DrillEvent::new(EventKind::AudioCue, self.tick);
                cev.target_id = id;
                cev.value = az;
                cev.azimuth_deg = wrap_deg(az - self.yaw);
                self.events.push(cev);
            }
        }
        let dt = if dt_s.is_finite() { dt_s.clamp(0.0, 0.1) } else { 0.0 };
        self.tick += 1;

        // 1. Player look + movement.
        self.update_player(input, dt);
        // 2. Weapon: reload, firing, bloom, recoil reset.
        self.update_weapon(input, dt);
        // 3. Targets: spawn/hide timers, motion, gauntlet round clock.
        self.update_targets(dt);
        // 4. Scripted archetype clocks.
        match self.archetype {
            DrillArchetype::PreAimPathing | DrillArchetype::MultiAngleSiteClear => self.update_preaim_script(dt),
            DrillArchetype::UtilityFlashTurnReact => {
                self.flash_left = (self.flash_left - dt).max(0.0);
                self.update_flash_script(dt);
            }
            _ => {}
        }
        // 5. Zone rotation clock.
        if self.archetype == DrillArchetype::ZoneThirdPartyRotation {
            self.zone_time += dt;
            if self.zone_time >= 6.0 {
                self.zone_time = 0.0;
                self.zone_kills = 0;
                self.zone_index = (self.zone_index + 1) % self.effective.params.zone_count.max(1);
                let mut ev = DrillEvent::new(EventKind::ZoneChanged, self.tick);
                ev.value = self.zone_index as f32;
                self.events.push(ev);
            }
        }
        // 6. Axis bookkeeping + finish check, then refresh the flat render views.
        self.elapsed += dt;
        self.tick_axes();
        self.check_finish();
        self.refresh_views();
        &self.events
    }

    fn snapshot(&self) -> DrillSnapshot {
        let speed = self.speed();
        let eye = self.eye_pos();
        let (f, _, _) = aim_basis(self.yaw + self.recoil_yaw, self.pitch + self.recoil_pitch);
        let mut on_target = false;
        let mut alive = 0u32;
        let mut cue_az = 0.0_f32;
        let mut has_cue = false;
        for t in &self.targets {
            if t.is_active() && t.visible {
                alive += 1;
                if !on_target && ray_sphere(eye, f, t.pos, t.radius).is_some() {
                    on_target = true;
                }
            }
            if t.from_audio_cue && (matches!(t.state, TState::Waiting(_)) || t.is_active()) {
                let to = sub(t.base, eye);
                let az = to[0].atan2(-to[2]).to_degrees();
                cue_az = wrap_deg(az - self.yaw);
                has_cue = true;
            }
        }
        // Effective next-shot cone (base + bloom + pellet spread, with movement / air / crouch
        // / ADS multipliers) so the HUD spread ring matches what a shot would actually use.
        let above = speed > self.effective.params.deadzone_speed_mps;
        let pellet_cone = self.weapon.pellets.map(|ps| ps.cone_deg.max(0.0)).unwrap_or(0.0);
        let cone = self.current_cone_deg(pellet_cone);
        let reset_delay_ms = self.weapon.recoil.reset_delay_s * 1000.0;
        let reset_full_ms = self.weapon.reset_ready_ms();
        let since_ms = self.since_shot * 1000.0;
        let trigger_released = !self.trigger_prev;
        let reset_timing_ms = if self.has_fired && trigger_released { since_ms } else { 0.0 };
        let reset_ready_ms = if !self.has_fired || self.reset_progress >= 1.0 {
            0.0
        } else {
            (self.reset_delay_left.max(0.0) + (1.0 - self.reset_progress) * self.weapon.reset_time_s()) * 1000.0
        };
        let reset_window_ok = self.has_fired
            && trigger_released
            && reset_timing_ms >= reset_delay_ms
            && reset_timing_ms <= reset_full_ms + RESET_WINDOW_GRACE_MS;
        let sub_round = match self.script {
            Script::Gauntlet { round, .. } => round,
            Script::PreAim { step, .. } => step,
            Script::FlashTurn { turns, .. } => turns,
            Script::None => 0,
        };
        let sub_rounds_total = match self.archetype {
            DrillArchetype::ColdStartDiagnosticGauntlet => self.effective.params.sequence_len.max(1),
            DrillArchetype::PreAimPathing | DrillArchetype::MultiAngleSiteClear => self.effective.params.preaim_steps.max(1),
            _ => 0,
        };
        let total_ms = (self.effective.duration_s * 1000.0).round() as u32;
        let elapsed_ms = ((self.elapsed + self.penalty_s) * 1000.0).round().max(0.0) as u32;
        DrillSnapshot {
            tick: self.tick,
            elapsed_ms: elapsed_ms.min(total_ms),
            time_remaining_ms: total_ms.saturating_sub(elapsed_ms),
            finished: self.finished,
            score: self.score.round().max(0.0) as u32,
            shots_fired: self.shots_fired,
            shots_hit: self.shots_hit,
            heads_hit: self.heads_hit,
            targets_killed: self.kills,
            targets_alive: alive,
            combo: self.combo,
            best_combo: self.best_combo,
            yaw_deg: self.yaw,
            pitch_deg: self.pitch,
            eye_pos: eye,
            player_speed_mps: speed,
            speed_gate_ok: !above,
            bloom_deg: self.bloom,
            spread_deg: cone,
            aiming: self.aiming,
            ammo: self.ammo,
            ammo_reserve: self.reserve,
            reloading: self.reloading,
            recoil_pitch_deg: self.recoil_pitch,
            recoil_yaw_deg: self.recoil_yaw,
            recoil_reset: self.reset_progress.clamp(0.0, 1.0),
            reset_timing_ms,
            reset_ready_ms,
            reset_window_ok,
            tap_cadence_rpm: self.tap_cadence_rpm(),
            last_shot_hit: self.last_shot_hit,
            last_hit_head: self.last_hit_head,
            last_reaction_ms: self.last_reaction_ms,
            last_damage: self.last_damage,
            on_target,
            sub_round,
            sub_rounds_total,
            has_cue,
            cue_azimuth_deg: cue_az,
            zone_index: self.zone_index,
            flashed: self.flash_left > 0.0 && matches!(self.script, Script::FlashTurn { .. }),
            mag_cap: if self.realistic_mag_cap { self.weapon.magazine as u32 } else { 0 },
            pellets_last: self.pellets_last,
            pellet_hits_last: self.pellet_hits_last,
            pellet_marks: self.pellet_marks,
        }
    }

    fn targets(&self) -> &[TargetView] {
        // Flat cache refreshed in `reset` and at the end of every `step`.
        &self.target_views
    }

    fn axis_scores(&self) -> [f32; AXIS_COUNT] {
        let mut out = [0.0_f32; AXIS_COUNT];
        for (i, a) in self.axis_acc.iter().enumerate() {
            out[i] = a.score();
        }
        // Axes with no samples get a transparent fallback: accuracy → shooting ratio,
        // otherwise 0 (so the recommender treats them as "not measured yet").
        if self.axis_acc[Axis::Accuracy.index()].weight == 0.0 && self.shots_fired > 0 {
            out[Axis::Accuracy.index()] = self.shots_hit as f32 / self.shots_fired as f32 * 100.0;
        }
        if self.axis_acc[Axis::Reaction.index()].weight == 0.0 && self.reaction_count > 0 {
            let avg = self.avg_reaction_ms();
            out[Axis::Reaction.index()] = (100.0 - (avg - 180.0).max(0.0) / 7.0).clamp(0.0, 100.0);
        }
        out
    }
}
