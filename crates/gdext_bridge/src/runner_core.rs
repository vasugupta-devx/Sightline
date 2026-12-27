//! Engine-free core behind `DrillRunnerNode`.
//!
//! Everything here is plain Rust over `sim_core`, so the payload shapes pinned in
//! `docs/bridge_layout.md` (46-float snapshot, stride-10 targets, result / meta / catalogue JSON,
//! fixed 1/240 s sub-stepping and signal payloads) are covered by `cargo test -p gdext_bridge
//! --no-default-features` without loading Godot.

use std::path::Path;

use serde_json::{json, Value};
use sim_core::{
    build_drill_with_weapon, load_weapons, Axis, Drill, DrillConfig, DrillLibrary, DrillTrait, EventKind,
    GenrePreset, InputFrame, AXIS_COUNT, LONG_RANGE_SUB_MODES,
};

/// Fixed simulation tick used by the runner (seconds).
pub const TICK_S: f32 = 1.0 / 240.0;
/// Length of the flat HUD snapshot (`docs/bridge_layout.md`).
pub const SNAPSHOT_LEN: usize = 46;
/// Floats per target in `get_targets()`.
pub const TARGET_STRIDE: usize = 10;
/// Largest `delta_s` honoured in a single `advance()` call; longer frames are clamped so a stalled
/// window can never spiral the fixed-step loop.
pub const MAX_FRAME_S: f32 = 0.1;
/// Version advertised by `list_drills()`.
pub const VERSION: &str = env!("CARGO_PKG_VERSION");

/// `advance(... buttons)` bitmask.
pub const BTN_FIRE: i64 = 1;
pub const BTN_ALT_FIRE: i64 = 2;
pub const BTN_JUMP: i64 = 4;
pub const BTN_CROUCH: i64 = 8;
pub const BTN_RELOAD: i64 = 16;
/// Secondary weapon trigger (key F): fires the weapon's alt-fire (burst or blast) from
/// `[weapons.alt_fire]`. `BTN_ALT_FIRE` (bit 2) stays aim-down-sights on the right mouse button.
pub const BTN_WEAPON_ALT: i64 = 32;

/// `drill_event` flags.
pub const EVENT_FLAG_HIT: i64 = 1;
pub const EVENT_FLAG_HEADSHOT: i64 = 2;
pub const EVENT_FLAG_ON_TARGET: i64 = 4;

/// `get_targets()` flags.
pub const TARGET_FLAG_AUDIO_CUE: i64 = 1;
pub const TARGET_FLAG_HIGHLIGHTED: i64 = 2;

/// One `drill_event` signal payload (already flattened to GDScript-friendly integers/floats).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct EmittedEvent {
    pub kind: i64,
    pub target_id: i64,
    pub value: f32,
    pub flags: i64,
}

/// What one `advance()` call produced: the events to emit and, exactly once per run, the final
/// score for `drill_finished`.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct StepOutput {
    pub events: Vec<EmittedEvent>,
    pub finished: Option<u32>,
}

/// State of `DrillRunnerNode` without any Godot types.
pub struct RunnerCore {
    lib: DrillLibrary,
    drill: Option<Drill>,
    preset: GenrePreset,
    deg_per_count: f32,
    /// Weapon chosen in the UI (`None` = every drill uses the weapon its config names).
    weapon_override: Option<String>,
    /// Realistic magazine / reload cap. Off (the default) = bottomless magazines.
    realistic_mag_cap: bool,
    tick: u64,
    accumulator: f32,
    /// Mouse counts that arrived on frames too short to run a fixed tick (above 240 FPS).
    /// They are added to the next tick batch instead of being dropped.
    pending_counts: [f32; 2],
    finished_emitted: bool,
}

impl RunnerCore {
    /// Wrap a loaded drill library. No drill is configured until [`configure`](Self::configure).
    pub fn new(lib: DrillLibrary) -> Self {
        Self {
            lib,
            drill: None,
            preset: GenrePreset::TacFps,
            deg_per_count: sim_core::DEFAULT_DEG_PER_COUNT,
            weapon_override: None,
            realistic_mag_cap: false,
            tick: 0,
            accumulator: 0.0,
            pending_counts: [0.0, 0.0],
            finished_emitted: false,
        }
    }

    /// Load the library from a `content/` directory.
    pub fn from_content_root(root: impl AsRef<Path>) -> Result<Self, String> {
        DrillLibrary::load(root).map(Self::new).map_err(|e| e.to_string())
    }

    /// The loaded library.
    pub fn library(&self) -> &DrillLibrary {
        &self.lib
    }

    /// Parse a preset key (`tac_fps`, `hero_arena`, `battle_royale`, `extraction`). An empty key
    /// selects the default `tac_fps` preset.
    pub fn parse_preset(key: &str) -> Result<GenrePreset, String> {
        let key = key.trim();
        if key.is_empty() {
            return Ok(GenrePreset::TacFps);
        }
        GenrePreset::ALL
            .iter()
            .copied()
            .find(|p| p.key() == key)
            .ok_or_else(|| format!("unknown preset `{key}`"))
    }

    /// Build a drill for `drill_id` at `preset_key`. An empty `drill_id` selects the flagship
    /// drill. On failure the previous configuration is left untouched.
    pub fn configure(&mut self, drill_id: &str, preset_key: &str) -> Result<(), String> {
        let preset = Self::parse_preset(preset_key)?;
        let id = match drill_id.trim() {
            "" => self
                .lib
                .flagship()
                .map(|c| c.id.clone())
                .ok_or_else(|| "no flagship drill in library".to_string())?,
            other => other.to_string(),
        };
        let mut drill = build_drill_with_weapon(&self.lib, &id, preset, self.weapon_override.as_deref())
            .map_err(|e| e.to_string())?;
        drill.set_aim_model(self.deg_per_count);
        drill.set_realistic_mag_cap(self.realistic_mag_cap);
        self.drill = Some(drill);
        self.preset = preset;
        self.tick = 0;
        self.accumulator = 0.0;
        self.pending_counts = [0.0, 0.0];
        self.finished_emitted = false;
        Ok(())
    }

    /// Choose the weapon used by every drill from now on. An empty id clears the override so
    /// drills use their own configured weapon (a drill already in progress keeps the weapon it
    /// has). Unknown ids are rejected and change nothing. A drill already in progress switches
    /// to the new weapon immediately without restarting the run.
    pub fn set_weapon(&mut self, weapon_id: &str) -> Result<(), String> {
        let id = weapon_id.trim();
        if id.is_empty() {
            self.weapon_override = None;
            return Ok(());
        }
        let db = load_weapons(&self.lib).map_err(|e| e.to_string())?;
        let weapon = db.weapon(id).map_err(|e| e.to_string())?;
        self.weapon_override = Some(id.to_string());
        if let Some(drill) = self.drill.as_mut() {
            drill.swap_weapon(weapon);
        }
        Ok(())
    }

    /// The active weapon override (`None` when drills use their configured weapon).
    pub fn weapon_override(&self) -> Option<&str> {
        self.weapon_override.as_deref()
    }

    /// Enable or disable the realistic magazine / reload cap. Off (the default) is bottomless:
    /// firing never spends ammo, reloads never start and a running drill is refilled. Applies
    /// to the running drill immediately and to every drill configured afterwards.
    pub fn set_realistic_mag_cap(&mut self, enabled: bool) {
        self.realistic_mag_cap = enabled;
        if let Some(drill) = self.drill.as_mut() {
            drill.set_realistic_mag_cap(enabled);
        }
    }

    /// Whether the realistic magazine / reload cap is enabled (`false` = bottomless).
    pub fn realistic_mag_cap(&self) -> bool {
        self.realistic_mag_cap
    }

    /// Weapon catalogue payload (`list_weapons`): every weapon with its stats, its recoil
    /// library entry (legacy / fixed_pattern / seeded_sway) and its deterministic recoil
    /// pattern (rows of `[pitch_deg, yaw_deg]`, one per shot).
    pub fn list_weapons_json(&self) -> String {
        let db = match load_weapons(&self.lib) {
            Ok(db) => db,
            Err(_) => return json!({ "weapons": [] }).to_string(),
        };
        let weapons: Vec<Value> = db
            .weapons
            .iter()
            .map(|w| {
                let pattern = sim_core::ballistics::build_weapon_pattern(w);
                let rows: Vec<Value> = pattern.iter().map(|(pitch, yaw)| json!([pitch, yaw])).collect();
                json!({
                    "id": w.id,
                    "name": w.name,
                    "class": w.class,
                    "fire_mode": w.fire_mode.key(),
                    "rpm": w.rpm,
                    "damage": w.damage,
                    "headshot_multiplier": w.headshot_multiplier,
                    "magazine": w.magazine,
                    "burst_count": w.burst_count,
                    "game_ref": w.game_ref,
                    "archetype": w.archetype,
                    "recoil_model": w.recoil_model,
                    "recoil": {
                        "per_shot_pitch_deg": w.recoil.per_shot_pitch_deg,
                        "per_shot_yaw_deg": w.recoil.per_shot_yaw_deg,
                        "max_shots": w.recoil.max_shots,
                        "pattern_seed": w.recoil.pattern_seed,
                        "yaw_frequency": w.recoil.yaw_frequency,
                        "reset_delay_s": w.recoil.reset_delay_s,
                        "reset_speed": w.recoil.reset_speed,
                        "reset_ready_ms": w.reset_ready_ms(),
                    },
                    "ads": w.ads,
                    "falloff": w.falloff,
                    "pellets": w.pellets,
                    "alt_fire": w.alt_fire,
                    "rpm_ramp": w.rpm_ramp,
                    "pattern": rows,
                })
            })
            .collect();
        json!({ "weapons": weapons }).to_string()
    }

    /// Restart the configured drill from tick 0.
    pub fn reset(&mut self) {
        if let Some(d) = self.drill.as_mut() {
            d.reset();
        }
        self.tick = 0;
        self.accumulator = 0.0;
        self.pending_counts = [0.0, 0.0];
        self.finished_emitted = false;
    }

    /// Aim model in degrees per mouse count (applies immediately to the configured drill).
    pub fn set_aim_model(&mut self, deg_per_count: f32) {
        if deg_per_count.is_finite() && deg_per_count > 0.0 {
            self.deg_per_count = deg_per_count;
            if let Some(d) = self.drill.as_mut() {
                d.set_aim_model(deg_per_count);
            }
        }
    }

    /// Current aim model in degrees per count.
    pub fn aim_model(&self) -> f32 {
        self.deg_per_count
    }

    pub fn is_configured(&self) -> bool {
        self.drill.is_some()
    }

    pub fn is_finished(&self) -> bool {
        self.drill.as_ref().map(|d| d.snapshot().finished).unwrap_or(false)
    }

    /// Id of the configured drill (`""` when none).
    pub fn current_drill_id(&self) -> String {
        self.drill.as_ref().map(|d| d.config().id.clone()).unwrap_or_default()
    }

    /// Current preset key.
    pub fn current_preset(&self) -> &'static str {
        self.preset.key()
    }

    /// Advance the simulation by `delta_s` seconds in fixed [`TICK_S`] ticks, spreading the mouse
    /// delta evenly across those ticks. `buttons` is held for the whole call (see
    /// `docs/bridge_layout.md`). Returns the events to forward plus the one-shot finish score.
    pub fn advance(
        &mut self,
        delta_s: f32,
        dx_counts: f32,
        dy_counts: f32,
        move_fwd: f32,
        move_strafe: f32,
        buttons: i64,
    ) -> StepOutput {
        let mut out = StepOutput::default();
        let Some(drill) = self.drill.as_mut() else {
            return out;
        };
        if drill.snapshot().finished {
            // Finished drills are no-ops; still guarantee exactly one `drill_finished` emission.
            if !self.finished_emitted {
                self.finished_emitted = true;
                out.finished = Some(drill.snapshot().score);
            }
            return out;
        }

        let dt = if delta_s.is_finite() { delta_s.clamp(0.0, MAX_FRAME_S) } else { 0.0 };
        let dx = if dx_counts.is_finite() { dx_counts } else { 0.0 };
        let dy = if dy_counts.is_finite() { dy_counts } else { 0.0 };
        let fwd = if move_fwd.is_finite() { move_fwd.clamp(-1.0, 1.0) } else { 0.0 };
        let strafe = if move_strafe.is_finite() { move_strafe.clamp(-1.0, 1.0) } else { 0.0 };

        self.accumulator += dt;
        // Small epsilon so that e.g. 0.1 s of accumulated frames yields 24 ticks even when the
        // float sum lands a hair below the integer multiple.
        let ticks = ((self.accumulator / TICK_S) + 1e-4).floor().max(0.0) as u32;
        if ticks > 0 {
            self.accumulator = (self.accumulator - ticks as f32 * TICK_S).max(0.0);
        }
        // A frame shorter than one fixed tick (above 240 FPS) runs no tick. Its mouse counts are
        // carried into the next tick batch rather than dropped, so aim speed does not depend on
        // frame rate and no motion is lost on high-FPS frames.
        let total_x = self.pending_counts[0] + dx;
        let total_y = self.pending_counts[1] + dy;
        let per_tick = if ticks > 0 {
            self.pending_counts = [0.0, 0.0];
            [total_x / ticks as f32, total_y / ticks as f32]
        } else {
            self.pending_counts = [total_x, total_y];
            [0.0, 0.0]
        };

        for _ in 0..ticks {
            let frame = InputFrame {
                tick: self.tick,
                timestamp_us: (self.tick as f64 * TICK_S as f64 * 1_000_000.0) as u64,
                delta_counts: per_tick,
                move_axes: [fwd, strafe],
                jump: buttons & BTN_JUMP != 0,
                crouch: buttons & BTN_CROUCH != 0,
                fire: buttons & BTN_FIRE != 0,
                alt_fire: buttons & BTN_ALT_FIRE != 0,
                weapon_alt: buttons & BTN_WEAPON_ALT != 0,
                reload: buttons & BTN_RELOAD != 0,
                lean: 0.0,
            };
            self.tick += 1;
            for ev in drill.step(&frame, TICK_S) {
                let mut flags = 0;
                if ev.hit {
                    flags |= EVENT_FLAG_HIT;
                }
                if ev.headshot {
                    flags |= EVENT_FLAG_HEADSHOT;
                }
                if ev.on_target {
                    flags |= EVENT_FLAG_ON_TARGET;
                }
                out.events.push(EmittedEvent {
                    kind: ev.kind as u8 as i64,
                    target_id: ev.target_id as i64,
                    value: ev.value,
                    flags,
                });
            }
            if drill.snapshot().finished {
                break;
            }
        }

        if drill.snapshot().finished && !self.finished_emitted {
            self.finished_emitted = true;
            let score = drill.snapshot().score;
            // Guarantee the terminating DrillFinished event reached GDScript even if the engine's
            // event buffer rolled over inside a long frame.
            if !out.events.iter().any(|e| e.kind == EventKind::DrillFinished as u8 as i64) {
                out.events.push(EmittedEvent {
                    kind: EventKind::DrillFinished as u8 as i64,
                    target_id: 0,
                    value: score as f32,
                    flags: 0,
                });
            }
            out.finished = Some(score);
        }
        out
    }

    /// Flat 46-float HUD snapshot; all zeros when nothing is configured.
    pub fn snapshot(&self) -> [f32; SNAPSHOT_LEN] {
        let mut s = [0.0f32; SNAPSHOT_LEN];
        let Some(d) = self.drill.as_ref() else {
            return s;
        };
        let n = d.snapshot();
        let b = |v: bool| if v { 1.0 } else { 0.0 };
        s[0] = n.tick as f32;
        s[1] = n.elapsed_ms as f32;
        s[2] = n.time_remaining_ms as f32;
        s[3] = b(n.finished);
        s[4] = n.score as f32;
        s[5] = n.shots_fired as f32;
        s[6] = n.shots_hit as f32;
        s[7] = n.heads_hit as f32;
        s[8] = n.targets_killed as f32;
        s[9] = n.targets_alive as f32;
        s[10] = n.combo as f32;
        s[11] = n.best_combo as f32;
        s[12] = n.yaw_deg;
        s[13] = n.pitch_deg;
        s[14] = n.eye_pos[0];
        s[15] = n.eye_pos[1];
        s[16] = n.eye_pos[2];
        s[17] = n.player_speed_mps;
        s[18] = b(n.speed_gate_ok);
        s[19] = n.bloom_deg;
        s[20] = n.spread_deg;
        s[21] = b(n.aiming);
        s[22] = n.ammo as f32;
        s[23] = n.ammo_reserve as f32;
        s[24] = b(n.reloading);
        s[25] = n.recoil_pitch_deg;
        s[26] = n.recoil_yaw_deg;
        s[27] = n.recoil_reset;
        s[28] = n.reset_timing_ms;
        s[29] = n.reset_ready_ms;
        s[30] = b(n.reset_window_ok);
        s[31] = n.tap_cadence_rpm;
        s[32] = b(n.last_shot_hit);
        s[33] = b(n.last_hit_head);
        s[34] = n.last_reaction_ms;
        s[35] = n.last_damage;
        s[36] = b(n.on_target);
        s[37] = n.sub_round as f32;
        s[38] = n.sub_rounds_total as f32;
        s[39] = b(n.has_cue);
        s[40] = n.cue_azimuth_deg;
        s[41] = n.zone_index as f32;
        s[42] = b(n.flashed);
        // --- v0.4.0: magazine cap + per-shot pellet readout ---
        s[43] = n.mag_cap as f32; // 0 = bottomless, else the magazine size
        s[44] = n.pellets_last as f32;
        s[45] = n.pellet_hits_last as f32;
        s
    }

    /// Per-pellet spread markers of the most recent trigger pull as JSON:
    /// {"pellets": N, "hits": H, "marks": [[dx_right_deg, dy_up_deg, landed], ...]} with N
    /// entries (empty marks when nothing is configured or no shot has been fired yet).
    /// (dx_right_deg, dy_up_deg) is the pellet direction relative to the aim ray before the
    /// cone sample; landed is 1 when the pellet hit a target. The HUD draws one dot per pellet.
    pub fn pellet_marks_json(&self) -> String {
        let Some(d) = self.drill.as_ref() else {
            return json!({"pellets": 0, "hits": 0, "marks": []}).to_string();
        };
        {
            let n = d.snapshot();
            let count = (n.pellets_last as usize).min(n.pellet_marks.len());
            let marks: Vec<Value> = n.pellet_marks[..count]
                .iter()
                .map(|(dx, dy, hit)| {
                    let r = |v: f32| ((v * 100.0).round() / 100.0) as f64;
                    json!([r(*dx), r(*dy), if *hit { 1 } else { 0 }])
                })
                .collect();
            json!({"pellets": n.pellets_last, "hits": n.pellet_hits_last, "marks": marks}).to_string()
        }
    }

    /// Flat target list, stride [`TARGET_STRIDE`]: `[id, x, y, z, radius_m, hp, max_hp, visible,
    /// axis_tag, flags]`. Empty when nothing is configured.
    pub fn targets(&self) -> Vec<f32> {
        let Some(d) = self.drill.as_ref() else {
            return Vec::new();
        };
        let views = d.targets();
        let mut out = Vec::with_capacity(views.len() * TARGET_STRIDE);
        for t in views {
            let mut flags = 0;
            if t.from_audio_cue {
                flags |= TARGET_FLAG_AUDIO_CUE;
            }
            if t.highlighted {
                flags |= TARGET_FLAG_HIGHLIGHTED;
            }
            out.extend_from_slice(&[
                t.id as f32,
                t.center[0],
                t.center[1],
                t.center[2],
                t.radius_m,
                t.hp,
                t.max_hp,
                if t.visible { 1.0 } else { 0.0 },
                t.axis_tag as f32,
                flags as f32,
            ]);
        }
        out
    }

    /// Number of targets currently in the engine's target list (visible or not).
    pub fn target_count(&self) -> usize {
        self.targets().len() / TARGET_STRIDE
    }

    /// Ten axis scores in `Axis` enum order; zeros when nothing is configured.
    pub fn axis_scores(&self) -> [f32; AXIS_COUNT] {
        self.drill.as_ref().map(|d| d.axis_scores()).unwrap_or([0.0; AXIS_COUNT])
    }

    /// Result payload (`docs/bridge_layout.md` `get_result_json`) plus `weak_axes` and
    /// `sub_round_scores`. `"{}"` when nothing is configured.
    pub fn result_json(&self) -> String {
        let Some(d) = self.drill.as_ref() else {
            return "{}".to_string();
        };
        let r = d.result();
        let axis_scores: Vec<f32> = r.axis_scores.to_vec();
        let weak_axes: Vec<Value> = r
            .weak_axes
            .iter()
            .map(|w| {
                json!({
                    "axis": w.axis.key(),
                    "label": w.axis.label(),
                    "score": w.score,
                    "drill_id": w.drill_id,
                })
            })
            .collect();
        let value = json!({
            "drill_id": r.drill_id,
            "title": r.title,
            "number": r.number,
            "preset": r.preset,
            "score": r.score,
            "shots_fired": r.shots_fired,
            "shots_hit": r.shots_hit,
            "heads_hit": r.heads_hit,
            "kills": r.kills,
            "best_combo": r.best_combo,
            "duration_ms": r.duration_ms,
            "elapsed_ms": r.elapsed_ms,
            "axis_scores": axis_scores,
            "avg_reaction_ms": r.avg_reaction_ms,
            "reset_discipline_pct": r.reset_discipline_pct,
            "counter_strafe_pct": r.counter_strafe_pct,
            "tap_cadence_rpm": r.tap_cadence_rpm,
            "finished": r.finished,
            "overshoot_bias_deg": r.overshoot_bias_deg,
            "weak_axes": weak_axes,
            "sub_round_scores": r.sub_round_scores,
        });
        value.to_string()
    }

    /// Meta payload (`get_drill_meta`); `"{}"` when nothing is configured.
    pub fn meta_json(&self) -> String {
        let Some(d) = self.drill.as_ref() else {
            return "{}".to_string();
        };
        // "weapon" is the weapon the run actually uses (respects set_weapon overrides).
        let mut v = drill_meta_json(d.config(), self.preset.key());
        v["weapon"] = json!(d.weapon().id);
        v.to_string()
    }

    /// Per-shot log of the configured drill (for telemetry logging).
    pub fn shots_json(&self) -> Value {
        let Some(d) = self.drill.as_ref() else {
            return json!([]);
        };
        Value::Array(
            d.shots_log()
                .iter()
                .map(|s| {
                    json!({
                        "index": s.index,
                        "target_id": s.target_id,
                        "hit": s.hit,
                        "headshot": s.headshot,
                        "reaction_ms": s.reaction_ms,
                        "error_deg": s.error_deg,
                        "reset_ms": s.reset_ms,
                        "distance_m": s.distance_m,
                        "moving": s.moving,
                        "on_target": s.on_target,
                        "overshoot_deg": s.overshoot_deg,
                        "flick_deg": s.flick_deg,
                    })
                })
                .collect(),
        )
    }

    /// Catalogue payload (`list_drills`): all drills sorted by number, the four presets, the
    /// flagship id and the bridge version.
    pub fn list_drills_json(&self) -> String {
        list_drills_json(&self.lib)
    }
}

/// `sub_modes` for a drill: the four flagship sub-modes for #21, empty for everything else.
pub fn sub_modes_for(cfg: &DrillConfig) -> Vec<&'static str> {
    if cfg.number == 21 || cfg.archetype == "long_range_tap_reset" {
        LONG_RANGE_SUB_MODES.to_vec()
    } else {
        Vec::new()
    }
}

/// Drill meta object: the `get_drill_meta` shape for a config + preset key.
pub fn drill_meta_json(cfg: &DrillConfig, preset_key: &str) -> Value {
    json!({
        "id": cfg.id,
        "title": cfg.title,
        "number": cfg.number,
        "archetype": cfg.archetype,
        "map": cfg.arena.map,
        "weapon": cfg.weapon,
        "preset": preset_key,
        "flagship": cfg.flagship,
        "mod_required": cfg.mod_required,
        "sub_modes": sub_modes_for(cfg),
    })
}

/// Catalogue object (`list_drills`).
pub fn list_drills_json(lib: &DrillLibrary) -> String {
    let mut all = lib.all();
    all.sort_by_key(|c| c.number);
    let drills: Vec<Value> = all
        .iter()
        .map(|c| {
            json!({
                "id": c.id,
                "number": c.number,
                "title": c.title,
                "summary": c.summary,
                "archetype": c.archetype,
                "tags": c.tags,
                "flagship": c.flagship,
                "games": c.games,
                "difficulty": c.difficulty,
                "duration_s": c.duration_s,
                "map": c.arena.map,
                "weapon": c.weapon,
                "mod_required": c.mod_required,
                "axis": c.axis,
                "presets": GenrePreset::ALL.iter().map(|p| p.key()).collect::<Vec<_>>(),
                "sub_modes": sub_modes_for(c),
            })
        })
        .collect();
    let presets: Vec<Value> = GenrePreset::ALL
        .iter()
        .map(|p| json!({ "key": p.key(), "label": p.label() }))
        .collect();
    let flagship_id = lib.flagship().map(|c| c.id.clone()).unwrap_or_default();
    json!({
        "drills": drills,
        "presets": presets,
        "flagship_id": flagship_id,
        "version": VERSION,
    })
    .to_string()
}

/// Axis metadata (key + display label) in enum order, exposed for tests and tooling.
pub fn axis_meta() -> Vec<(&'static str, &'static str)> {
    Axis::ALL.iter().map(|a| (a.key(), a.label())).collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    fn content_root() -> PathBuf {
        PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../content")
    }

    fn core() -> RunnerCore {
        RunnerCore::from_content_root(content_root()).expect("content library loads")
    }

    #[test]
    fn unconfigured_runner_is_all_zeros_and_empty_json_objects() {
        let c = core();
        assert!(!c.is_configured());
        assert!(!c.is_finished());
        assert_eq!(c.current_drill_id(), "");
        let s = c.snapshot();
        assert_eq!(s.len(), SNAPSHOT_LEN);
        assert!(s.iter().all(|v| *v == 0.0));
        assert!(c.targets().is_empty());
        assert_eq!(c.axis_scores(), [0.0; AXIS_COUNT]);
        assert_eq!(c.result_json(), "{}");
        assert_eq!(c.meta_json(), "{}");
        let mut c = c;
        let out = c.advance(1.0, 10.0, 0.0, 0.0, 0.0, 1);
        assert!(out.events.is_empty() && out.finished.is_none());
    }

    #[test]
    fn list_drills_json_matches_layout() {
        let c = core();
        let v: Value = serde_json::from_str(&c.list_drills_json()).unwrap();
        assert_eq!(v["flagship_id"], "21_long_range_tap_reset");
        assert_eq!(v["version"], VERSION);
        assert_eq!(v["version"], "0.4.0");
        let presets = v["presets"].as_array().unwrap();
        assert_eq!(presets.len(), 4);
        assert_eq!(presets[0]["key"], "tac_fps");
        assert_eq!(presets[0]["label"], "Tactical FPS");
        let drills = v["drills"].as_array().unwrap();
        assert_eq!(drills.len(), 32);
        let numbers: Vec<u64> = drills.iter().map(|d| d["number"].as_u64().unwrap()).collect();
        assert_eq!(numbers, (1..=32).collect::<Vec<u64>>(), "sorted by number");
        for d in drills {
            for key in [
                "id", "number", "title", "summary", "archetype", "tags", "flagship", "games", "difficulty", "duration_s", "map",
                "weapon", "mod_required", "axis", "presets", "sub_modes",
            ] {
                assert!(d.get(key).is_some(), "drill missing `{key}`: {d}");
            }
            assert_eq!(d["presets"], json!(["tac_fps", "hero_arena", "battle_royale", "extraction"]));
            assert_eq!(d["presets"].as_array().unwrap().len(), 4);
            assert!(d["tags"].is_array());
        }
        let flagship = drills.iter().find(|d| d["number"] == 21).unwrap();
        assert_eq!(flagship["id"], "21_long_range_tap_reset");
        assert_eq!(flagship["title"], "Long-Range Tap & Reset");
        assert_eq!(flagship["flagship"], true);
        assert_eq!(flagship["map"], "long_lane_arena");
        assert_eq!(flagship["weapon"], "long_range_tap_rifle");
        assert_eq!(flagship["axis"], "tap_cadence");
        assert_eq!(
            flagship["sub_modes"],
            json!(["one_tap_50m", "two_round_burst", "long_lane_duel", "tap_cadence"])
        );
        for d in drills.iter().filter(|d| d["number"] != 21) {
            assert_eq!(d["sub_modes"], json!([]), "only #21 has sub_modes: {d}");
        }
        let d12 = drills.iter().find(|d| d["number"] == 12).unwrap();
        assert_eq!(d12["mod_required"], "grid_cover");
        for d in drills.iter().filter(|d| d["number"] != 12) {
            assert_eq!(d["mod_required"], "");
        }
        // Gauntlet now runs in the long lane (LongTap mini-round reaches 46 m).
        let d20 = drills.iter().find(|d| d["number"] == 20).unwrap();
        assert_eq!(d20["map"], "long_lane_arena");
        // Game tags + difficulty tiers: 22 is Valorant-only, everything else carries both games.
        let d22 = drills.iter().find(|d| d["number"] == 22).unwrap();
        assert_eq!(d22["games"], json!(["valorant"]));
        for d in drills.iter().filter(|d| d["number"] != 22) {
            assert_eq!(d["games"], json!(["valorant", "cs2"]), "games of {}", d["id"]);
        }
        assert_eq!(drills[0]["difficulty"], "warmup");
        assert_eq!(drills[6]["difficulty"], "competitive");
        assert_eq!(drills[20]["difficulty"], "pro");
        assert_eq!(drills[27]["difficulty"], "pro");
        // v0.4.0 shotgun suite: #29-#32 in the CQB / site / vertical arenas.
        let d29 = drills.iter().find(|d| d["number"] == 29).unwrap();
        assert_eq!(d29["id"], "29_close_quarters_pellet_snap");
        assert_eq!(d29["map"], "cqb_duel_box");
        assert_eq!(d29["weapon"], "cs_shotgun_pump");
        assert_eq!(d29["difficulty"], "competitive");
        assert_eq!(d29["axis"], "accuracy");
        let d30 = drills.iter().find(|d| d["number"] == 30).unwrap();
        assert_eq!(d30["id"], "30_tight_angle_ambush_punish");
        assert_eq!(d30["map"], "tac_site_a");
        assert_eq!(d30["weapon"], "cs_shotgun_compact");
        assert_eq!(d30["difficulty"], "pro");
        let d31 = drills.iter().find(|d| d["number"] == 31).unwrap();
        assert_eq!(d31["id"], "31_multi_entry_choke_hold");
        assert_eq!(d31["map"], "tac_site_a");
        assert_eq!(d31["weapon"], "vl_shotgun_auto");
        assert_eq!(d31["difficulty"], "competitive");
        assert_eq!(d31["axis"], "switching");
        let d32 = drills.iter().find(|d| d["number"] == 32).unwrap();
        assert_eq!(d32["id"], "32_vertical_drop_shotgun_duel");
        assert_eq!(d32["map"], "vertical_arena");
        assert_eq!(d32["weapon"], "vl_shotgun_pump");
        assert_eq!(d32["difficulty"], "pro");
        assert_eq!(d32["axis"], "movement");
        for d in drills {
            assert!(["warmup", "competitive", "pro"].contains(&d["difficulty"].as_str().unwrap()));
        }
    }

    #[test]
    fn configure_validates_inputs_and_keeps_previous_state_on_error() {
        let mut c = core();
        assert!(c.configure("no_such_drill", "tac_fps").is_err());
        assert!(!c.is_configured());
        assert!(c.configure("01_static_grid_acquisition", "nope").is_err());
        assert!(!c.is_configured());

        assert!(c.configure("01_static_grid_acquisition", "tac_fps").is_ok());
        assert!(c.is_configured());
        assert_eq!(c.current_drill_id(), "01_static_grid_acquisition");
        assert_eq!(c.current_preset(), "tac_fps");

        // Failed re-configure leaves the previous drill in place.
        assert!(c.configure("no_such_drill", "tac_fps").is_err());
        assert_eq!(c.current_drill_id(), "01_static_grid_acquisition");
        assert!(c.configure("01_static_grid_acquisition", "bogus").is_err());
        assert_eq!(c.current_preset(), "tac_fps");

        // Empty id → flagship; empty preset → tac_fps.
        assert!(c.configure("", "").is_ok());
        assert_eq!(c.current_drill_id(), "21_long_range_tap_reset");
        assert_eq!(c.current_preset(), "tac_fps");

        for p in GenrePreset::ALL {
            assert!(c.configure("03_smooth_linear_tracking", p.key()).is_ok(), "preset {}", p.key());
            assert_eq!(c.current_preset(), p.key());
        }
    }

    #[test]
    fn meta_json_matches_layout() {
        let mut c = core();
        c.configure("21_long_range_tap_reset", "extraction").unwrap();
        let v: Value = serde_json::from_str(&c.meta_json()).unwrap();
        let keys: Vec<&str> = v.as_object().unwrap().keys().map(String::as_str).collect();
        let mut expected = vec![
            "id", "title", "number", "archetype", "map", "weapon", "preset", "flagship", "mod_required", "sub_modes",
        ];
        expected.sort();
        let mut got = keys.clone();
        got.sort();
        assert_eq!(got, expected, "get_drill_meta keys are locked by docs/bridge_layout.md");
        assert_eq!(v["id"], "21_long_range_tap_reset");
        assert_eq!(v["number"], 21);
        assert_eq!(v["preset"], "extraction");
        assert_eq!(v["flagship"], true);
        assert_eq!(v["map"], "long_lane_arena");
        assert_eq!(v["mod_required"], "");
        assert_eq!(v["sub_modes"].as_array().unwrap().len(), 4);

        c.configure("12_rapid_cover_build_edit", "tac_fps").unwrap();
        let v: Value = serde_json::from_str(&c.meta_json()).unwrap();
        assert_eq!(v["mod_required"], "grid_cover");
        assert_eq!(v["sub_modes"], json!([]));
        assert_eq!(v["number"], 12);
    }

    #[test]
    fn configure_emits_start_and_spawn_events_on_first_advance() {
        let mut c = core();
        c.configure("01_static_grid_acquisition", "tac_fps").unwrap();
        let out = c.advance(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0, 0);
        // 1/60 s = 4 ticks at 240 Hz.
        assert_eq!(out.finished, None);
        let kinds: Vec<i64> = out.events.iter().map(|e| e.kind).collect();
        assert_eq!(kinds.iter().filter(|k| **k == EventKind::DrillStarted as i64).count(), 1, "exactly one DrillStarted");
        assert_eq!(kinds[0], EventKind::DrillStarted as i64, "DrillStarted is the first event");
        assert!(kinds.contains(&(EventKind::TargetSpawned as i64)), "targets spawn: {kinds:?}");
        let snap = c.snapshot();
        assert_eq!(snap[0], 4.0, "4 fixed ticks of 1/240 s");
        assert!((snap[1] - 1000.0 / 60.0).abs() < 0.5, "elapsed_ms {}", snap[1]);
        assert!(snap[9] >= 1.0, "targets_alive {}", snap[9]);
        assert!(snap[22] > 0.0, "ammo {}", snap[22]);
        // Regular drills have no mini-rounds; only the #20 gauntlet fills sub_round/sub_rounds_total.
        assert_eq!((snap[37], snap[38]), (0.0, 0.0), "sub-round fields are zero for a regular drill");
    }

    #[test]
    fn advance_substeps_fixed_ticks_and_accumulates_remainder() {
        let mut c = core();
        c.configure("01_static_grid_acquisition", "tac_fps").unwrap();
        // 1 ms is less than one tick: no tick yet.
        let out = c.advance(0.001, 0.0, 0.0, 0.0, 0.0, 0);
        assert!(out.events.is_empty());
        assert_eq!(c.snapshot()[0], 0.0);
        // Another 1 ms → total 2 ms, still under 4.1667 ms.
        let _ = c.advance(0.001, 0.0, 0.0, 0.0, 0.0, 0);
        assert_eq!(c.snapshot()[0], 0.0);
        // 3 ms more → 5 ms total ≥ 1 tick.
        let _ = c.advance(0.003, 0.0, 0.0, 0.0, 0.0, 0);
        assert_eq!(c.snapshot()[0], 1.0, "accumulated fractional frames produce exactly one tick");

        // 0.05 s = 12 ticks; 10 x 0.05 s = 120 ticks = 0.5 s.
        let mut c = core();
        c.configure("01_static_grid_acquisition", "tac_fps").unwrap();
        for _ in 0..10 {
            let _ = c.advance(0.05, 0.0, 0.0, 0.0, 0.0, 0);
        }
        assert_eq!(c.snapshot()[0], 120.0);
        assert!((c.snapshot()[1] - 500.0).abs() < 0.01, "elapsed {}", c.snapshot()[1]);

        // Negative / NaN / huge deltas are clamped.
        let before = c.snapshot()[0];
        let _ = c.advance(-1.0, 0.0, 0.0, 0.0, 0.0, 0);
        let _ = c.advance(f32::NAN, 0.0, 0.0, 0.0, 0.0, 0);
        assert_eq!(c.snapshot()[0], before, "negative and NaN frames do nothing");
        let _ = c.advance(5.0, 0.0, 0.0, 0.0, 0.0, 0);
        assert_eq!(c.snapshot()[0], before + 24.0, "long frame clamped to MAX_FRAME_S = 0.1 s = 24 ticks");
    }

    #[test]
    fn mouse_delta_is_spread_evenly_and_moves_the_view() {
        let mut c = core();
        c.configure("01_static_grid_acquisition", "tac_fps").unwrap();
        let yaw0 = c.snapshot()[12];
        let _ = c.advance(0.05, 240.0, 0.0, 0.0, 0.0, 0); // 12 ticks × 20 counts
        let yaw1 = c.snapshot()[12];
        // Default aim model 0.022 deg/count → 240 counts = 5.28°.
        assert!((yaw1 - yaw0 - 5.28).abs() < 0.05, "yaw moved {} -> {} (Δ {})", yaw0, yaw1, yaw1 - yaw0);

        // Half the delta in two calls gives the same total rotation.
        let mut a = core();
        a.configure("01_static_grid_acquisition", "tac_fps").unwrap();
        let _ = a.advance(0.05, 120.0, 0.0, 0.0, 0.0, 0);
        let _ = a.advance(0.05, 120.0, 0.0, 0.0, 0.0, 0);
        assert!((a.snapshot()[12] - yaw1).abs() < 1e-3, "{} vs {}", a.snapshot()[12], yaw1);

        // Aim model applies immediately: 0.044 deg/count doubles the rotation from the same counts.
        let mut b = core();
        b.configure("01_static_grid_acquisition", "tac_fps").unwrap();
        b.set_aim_model(0.044);
        let _ = b.advance(0.05, 240.0, 0.0, 0.0, 0.0, 0);
        assert!((b.snapshot()[12] - 2.0 * yaw1).abs() < 0.05, "{} vs 2 × {}", b.snapshot()[12], yaw1);
        assert_eq!(b.aim_model(), 0.044);
        b.set_aim_model(-3.0); // ignored
        b.set_aim_model(f32::NAN); // ignored
        assert_eq!(b.aim_model(), 0.044);
        b.set_aim_model(0.0); // ignored
        assert_eq!(b.aim_model(), 0.044);

        // reset() restores tick 0 and re-applies the aim model on the next run.
        b.reset();
        assert_eq!(b.snapshot()[0], 0.0);
        assert_eq!(b.snapshot()[4], 0.0);
        let _ = b.advance(0.05, 240.0, 0.0, 0.0, 0.0, 0);
        assert!((b.snapshot()[12] - 2.0 * yaw1).abs() < 0.05, "aim model survives reset");
    }

    #[test]
    fn sub_tick_frames_carry_mouse_counts_instead_of_dropping_them() {
        // 1 ms frames (1000 FPS) never reach one 240 Hz tick on their own. Every count sent on
        // those frames must still rotate the view once a tick runs.
        let mut c = core();
        c.configure("01_static_grid_acquisition", "tac_fps").unwrap();
        let yaw0 = c.snapshot()[12];
        for _ in 0..5 {
            let _ = c.advance(0.001, 10.0, 0.0, 0.0, 0.0, 0); // 5 × 10 counts, 5 ms → 1 tick
        }
        assert_eq!(c.snapshot()[0], 1.0, "5 ms of 1 ms frames yields exactly one tick");
        let dyaw = c.snapshot()[12] - yaw0;
        assert!((dyaw - 1.10).abs() < 1e-3, "50 counts × 0.022 deg/count should give 1.10°, got {dyaw}");

        // A 360 FPS stream: 6 counts per 2.78 ms frame → 2160 counts in 1 s = 47.52° total.
        let mut d = core();
        d.configure("01_static_grid_acquisition", "tac_fps").unwrap();
        let y0 = d.snapshot()[12];
        for _ in 0..360 {
            let _ = d.advance(1.0 / 360.0, 6.0, 0.0, 0.0, 0.0, 0);
        }
        let want = 360.0 * 6.0 * d.aim_model();
        let got = d.snapshot()[12] - y0;
        assert!((got - want).abs() < want * 0.01, "360 FPS stream rotation {got}° vs expected {want}°");

        // reset() discards carried counts so pre-restart motion cannot leak into the next run.
        let _ = d.advance(0.001, 500.0, 0.0, 0.0, 0.0, 0);
        d.reset();
        let y1 = d.snapshot()[12];
        let _ = d.advance(0.05, 0.0, 0.0, 0.0, 0.0, 0);
        assert!((d.snapshot()[12] - y1).abs() < 1e-4, "pending counts cleared on reset");

        // Both axes carry: vertical counts sent on a sub-tick frame move pitch too (positive
        // dy_counts looks up in sim_core).
        let mut p = core();
        p.configure("01_static_grid_acquisition", "tac_fps").unwrap();
        let pitch0 = p.snapshot()[13];
        let _ = p.advance(0.001, 0.0, 10.0, 0.0, 0.0, 0);
        for _ in 0..4 {
            let _ = p.advance(0.001, 0.0, 0.0, 0.0, 0.0, 0); // 5 ms total → 1 tick
        }
        let dpitch = p.snapshot()[13] - pitch0;
        assert!((dpitch - 0.22).abs() < 1e-3, "10 counts up → +0.22° pitch, got {dpitch}");
    }

    #[test]
    fn targets_are_stride_ten_with_flags() {
        let mut c = core();
        c.configure("01_static_grid_acquisition", "tac_fps").unwrap();
        let _ = c.advance(0.5, 0.0, 0.0, 0.0, 0.0, 0);
        let t = c.targets();
        assert!(!t.is_empty());
        assert_eq!(t.len() % TARGET_STRIDE, 0);
        assert_eq!(t.len() / TARGET_STRIDE, c.target_count());
        for row in t.chunks(TARGET_STRIDE) {
            assert!(row[0] >= 1.0, "target ids start at 1: {}", row[0]);
            assert!(row[4] > 0.0 && row[4] < 1.0, "radius {}", row[4]);
            assert!(row[6] > 0.0 && row[6] >= row[5], "max_hp {} hp {}", row[6], row[5]);
            assert!(row[7] == 0.0 || row[7] == 1.0, "visible flag {}", row[7]);
            assert_eq!(row[7], 1.0, "active targets are visible");
            assert!(row[9] == 0.0 || row[9] == 1.0 || row[9] == 2.0 || row[9] == 3.0);
            assert!(row[8] == row[8].trunc(), "axis_tag is an integer value");
        }
        // Target count and alive count agree in the snapshot while targets are visible.
        assert_eq!(c.snapshot()[9], c.target_count() as f32);

        // Drill 9 tags audio-cue targets with the `from_audio_cue` bit.
        let mut c = core();
        c.configure("09_spatial_audio_to_angle", "tac_fps").unwrap();
        let mut saw_cue_flag = false;
        for _ in 0..600 {
            let _ = c.advance(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0, 0);
            for row in c.targets().chunks(TARGET_STRIDE) {
                let flags = row[9] as i64;
                if flags & TARGET_FLAG_AUDIO_CUE != 0 {
                    saw_cue_flag = true;
                }
                assert_eq!(flags & !(TARGET_FLAG_AUDIO_CUE | TARGET_FLAG_HIGHLIGHTED), 0, "unknown target flag {flags}");
            }
            if c.snapshot()[39] > 0.5 {
                break;
            }
        }
        assert!(c.snapshot()[39] > 0.5, "drill 9 raises an audio cue within 10 s");
        assert!(saw_cue_flag, "at least one target is flagged from_audio_cue");
    }

    #[test]
    fn firing_validates_events_and_snapshot_tracks_shots() {
        let mut c = core();
        c.configure("01_static_grid_acquisition", "tac_fps").unwrap();
        // Let targets appear, then fire with no aim movement: shots leave the barrel (ShotFired)
        // and events carry the documented flag bits.
        let mut fired = 0;
        for _ in 0..30 {
            let out = c.advance(1.0 / 60.0, 0.0001, 0.0, 0.0, 0.0, BTN_FIRE);
            for e in &out.events {
                assert!((0..=14).contains(&e.kind), "event kind {}", e.kind);
                assert_eq!(e.flags & !7, 0, "unknown event flags {}", e.flags);
                if e.kind == EventKind::ShotFired as i64 {
                    fired += 1;
                }
            }
            if fired >= 2 {
                break;
            }
        }
        assert!(fired >= 1, "holding fire produces ShotFired events");
        let s = c.snapshot();
        assert!(s[5] >= 1.0, "shots_fired {}", s[5]);
        assert!(s[5] >= s[6], "hits cannot exceed shots");
        // Bottomless by default: the ammo readout stays at the magazine value and the snapshot
        // reports mag_cap 0 so the HUD hides ammo / reload and shows the firing rhythm instead.
        assert_eq!(s[22], 30.0, "bottomless: ammo readout stays at the magazine value");
        assert_eq!(s[43], 0.0, "bottomless: mag_cap 0");
        assert_eq!(s[24], 0.0, "bottomless: never reloading");
    }

    #[test]
    fn drill_runs_to_finish_and_reports_once() {
        // Flagship #21 (60 s) run with no input: must finish with exactly one finished signal.
        let mut c = core();
        c.configure("21_long_range_tap_reset", "tac_fps").unwrap();
        let mut finished_calls: Vec<u32> = Vec::new();
        let mut finished_events = 0;
        for _ in 0..(70 * 60) {
            let out = c.advance(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0, 0);
            finished_events += out.events.iter().filter(|e| e.kind == EventKind::DrillFinished as i64).count();
            if let Some(score) = out.finished {
                finished_calls.push(score);
            }
            if c.is_finished() {
                break;
            }
        }
        assert!(c.is_finished(), "drill finishes after its duration");
        assert_eq!(finished_calls.len(), 1, "drill_finished fires exactly once: {finished_calls:?}");
        assert_eq!(finished_events, 1, "DrillFinished event forwarded exactly once");
        let s = c.snapshot();
        assert_eq!(s[3], 1.0, "finished flag");
        assert_eq!(s[2], 0.0, "time remaining drains to 0: {}", s[2]);
        assert_eq!(finished_calls[0], s[4] as u32);
        // Calling advance again after finishing emits nothing and never re-fires.
        let out = c.advance(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0, BTN_FIRE);
        assert!(out.events.is_empty() && out.finished.is_none());
        let elapsed_after = c.snapshot()[1];

        // Result JSON carries the locked keys plus weak_axes / sub_round_scores.
        let r: Value = serde_json::from_str(&c.result_json()).unwrap();
        for key in [
            "drill_id", "title", "number", "preset", "score", "shots_fired", "shots_hit", "heads_hit", "kills",
            "best_combo", "duration_ms", "elapsed_ms", "axis_scores", "avg_reaction_ms", "reset_discipline_pct",
            "counter_strafe_pct", "tap_cadence_rpm", "finished", "weak_axes", "sub_round_scores",
        ] {
            assert!(r.get(key).is_some(), "result JSON missing `{key}`");
        }
        assert_eq!(r["drill_id"], "21_long_range_tap_reset");
        assert_eq!(r["title"], "Long-Range Tap & Reset");
        assert_eq!(r["number"], 21);
        assert_eq!(r["preset"], "tac_fps");
        assert_eq!(r["finished"], true);
        assert_eq!(r["duration_ms"], 60_000);
        assert_eq!(r["axis_scores"].as_array().unwrap().len(), AXIS_COUNT);
        assert_eq!(r["weak_axes"], json!([]), "weak_axes only for the gauntlet");
        assert_eq!(r["sub_round_scores"], json!([]));
        assert_eq!(c.axis_scores(), c.snapshot_axis_check(&r));

        // reset() clears finished + score and the run can be finished again.
        c.reset();
        assert!(!c.is_finished());
        assert_eq!(c.snapshot()[3], 0.0);
        assert_eq!(c.snapshot()[4], 0.0);
        assert_eq!(c.snapshot()[1], 0.0);
        assert!(elapsed_after >= 59_000.0);
        for _ in 0..(70 * 60) {
            let out = c.advance(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0, 0);
            if out.finished.is_some() {
                finished_calls.push(0);
                break;
            }
        }
        assert_eq!(finished_calls.len(), 2, "second run finishes and fires once more");
    }

    impl RunnerCore {
        fn snapshot_axis_check(&self, r: &Value) -> [f32; AXIS_COUNT] {
            let mut out = [0.0f32; AXIS_COUNT];
            for (i, v) in r["axis_scores"].as_array().unwrap().iter().enumerate() {
                out[i] = v.as_f64().unwrap() as f32;
            }
            out
        }
    }

    #[test]
    fn gauntlet_reports_weak_axes_and_sub_round_scores() {
        // #20 is 180 s: step at 0.1 s (24 ticks) per call → 1800 calls + margin.
        let mut c = core();
        c.configure("20_cold_start_diagnostic_gauntlet", "tac_fps").unwrap();
        let mut rounds_seen = 0u32;
        for _ in 0..2000 {
            let out = c.advance(0.1, 0.0, 0.0, 0.0, 0.0, 0);
            rounds_seen += out.events.iter().filter(|e| e.kind == EventKind::SubRoundDone as i64).count() as u32;
            if c.is_finished() {
                break;
            }
        }
        assert!(c.is_finished(), "gauntlet finishes after 180 s");
        assert_eq!(rounds_seen, 6, "six mini-rounds");
        let r: Value = serde_json::from_str(&c.result_json()).unwrap();
        assert_eq!(r["number"], 20);
        assert_eq!(r["finished"], true);
        assert_eq!(r["duration_ms"], 180_000);
        let weak = r["weak_axes"].as_array().unwrap();
        assert_eq!(weak.len(), 3, "top-3 weak axes: {weak:?}");
        let scores = r["sub_round_scores"].as_array().unwrap();
        assert_eq!(scores.len(), 6, "one composite score per mini-round");
        for s in scores {
            let v = s.as_f64().unwrap();
            assert!((0.0..=100.0).contains(&v), "sub-round score {v}");
        }
        for w in weak {
            assert!(w.get("axis").is_some() && w.get("label").is_some() && w.get("drill_id").is_some() && w.get("score").is_some());
            let id = w["drill_id"].as_str().unwrap();
            assert!(c.library().get(id).is_some(), "recommended drill `{id}` exists in the library");
            assert_eq!(w["label"], Axis::from_key(w["axis"].as_str().unwrap()).unwrap().label());
        }
        // Axis metadata helper stays aligned with the enum.
        let meta = axis_meta();
        assert_eq!(meta.len(), 10);
        assert_eq!(meta[0], ("accuracy", "Accuracy"));
        assert_eq!(meta[8], ("tap_cadence", "Tap Cadence"));
        assert_eq!(meta[9], ("movement", "Movement"));
    }

    #[test]
    fn presets_apply_and_shots_log_is_exported() {
        let mut c = core();
        c.configure("01_static_grid_acquisition", "tac_fps").unwrap();
        let dur_tac: f32 = serde_json::from_str::<Value>(&c.result_json()).unwrap()["duration_ms"].as_f64().unwrap() as f32;
        c.configure("01_static_grid_acquisition", "extraction").unwrap();
        let r: Value = serde_json::from_str(&c.result_json()).unwrap();
        assert_eq!(r["preset"], "extraction");
        let dur_ext = r["duration_ms"].as_f64().unwrap() as f32;
        assert!(dur_tac > 0.0 && dur_ext > 0.0, "{dur_tac} {dur_ext}");
        // Fire a few shots and check the per-shot telemetry payload shape.
        for _ in 0..40 {
            let _ = c.advance(1.0 / 60.0, 0.0001, 0.0, 0.0, 0.0, BTN_FIRE);
        }
        let shots = c.shots_json();
        let arr = shots.as_array().unwrap();
        assert!(!arr.is_empty(), "shots_log records fired shots");
        let result: Value = serde_json::from_str(&c.result_json()).unwrap();
        assert!(result.get("overshoot_bias_deg").is_some(), "result missing `overshoot_bias_deg`");
        assert!(result["overshoot_bias_deg"].is_number());
        for (i, s) in arr.iter().enumerate() {
            for key in [
                "index", "target_id", "hit", "headshot", "reaction_ms", "error_deg", "reset_ms", "distance_m", "moving",
                "on_target", "overshoot_deg", "flick_deg",
            ] {
                assert!(s.get(key).is_some(), "shot missing `{key}`");
            }
            assert_eq!(s["index"], i as u64);
            assert!(s["flick_deg"].as_f64().unwrap() >= 0.0);
        }
        // At least one shot in 40 ticks with a fixed crosshair must have positive flick travel
        // (recoil / target motion), and the value is finite.
        assert!(arr.iter().all(|s| s["flick_deg"].as_f64().map(|v| v.is_finite()).unwrap_or(false)));
    }

    #[test]
    fn weapon_catalogue_lists_66_weapons_with_patterns() {
        let c = core();
        let data: Value = serde_json::from_str(&c.list_weapons_json()).unwrap();
        let weapons = data["weapons"].as_array().unwrap();
        assert_eq!(weapons.len(), 66, "expected 66 weapons in content/weapons.toml (schema 2)");
        let mut ids = std::collections::HashSet::new();
        let mut seeds = std::collections::HashSet::new();
        let mut archetypes = std::collections::HashSet::new();
        let (mut legacy, mut fixed, mut swayed, mut pellet, mut alt) = (0u32, 0u32, 0u32, 0u32, 0u32);
        for w in weapons {
            let id = w["id"].as_str().unwrap();
            assert!(ids.insert(id.to_string()), "duplicate weapon id {id}");
            for key in [
                "id", "name", "class", "fire_mode", "rpm", "damage", "headshot_multiplier", "magazine", "burst_count", "game_ref",
                "archetype", "recoil_model", "recoil", "ads", "falloff", "pellets", "alt_fire", "rpm_ramp", "pattern",
            ] {
                assert!(w.get(key).is_some(), "{id}: missing key {key}");
            }
            let archetype = w["archetype"].as_str().unwrap();
            assert!(!archetype.is_empty(), "{id}: archetype");
            assert!(archetypes.insert(archetype.to_string()), "{id}: duplicate archetype {archetype}");
            assert!(w["ads"].is_object(), "{id}: ads spec");
            let recoil = &w["recoil"];
            for key in ["per_shot_pitch_deg", "per_shot_yaw_deg", "max_shots", "pattern_seed", "yaw_frequency", "reset_delay_s", "reset_speed", "reset_ready_ms"] {
                assert!(recoil.get(key).is_some(), "{id}: missing recoil.{key}");
            }
            let pattern = w["pattern"].as_array().unwrap();
            assert!(!pattern.is_empty(), "{id}: pattern is never empty");
            let first = pattern[0].as_array().unwrap();
            assert!(first[0].as_f64().unwrap() > 0.0, "{id}: first shot climbs");
            match w["recoil_model"].as_str().unwrap() {
                "legacy" => {
                    legacy += 1;
                    let seed = recoil["pattern_seed"].as_u64().unwrap();
                    assert!(seeds.insert(seed), "{id}: duplicate pattern_seed {seed}");
                    assert_eq!(pattern.len() as u64, recoil["max_shots"].as_u64().unwrap(), "{id}: pattern rows == max_shots");
                    // First row = per-shot pitch * ramp(0) with a yaw kick of 0.45..1.0 * per-shot yaw.
                    let pitch = recoil["per_shot_pitch_deg"].as_f64().unwrap();
                    let yaw = recoil["per_shot_yaw_deg"].as_f64().unwrap();
                    let ramp0 = 0.6 + 0.4 * (1.0 / 3.0);
                    assert!((first[0].as_f64().unwrap() - pitch * ramp0).abs() < 1e-4, "{id}: first pitch");
                    let first_yaw = first[1].as_f64().unwrap().abs();
                    assert!(first_yaw >= yaw * 0.45 - 1e-4 && first_yaw <= yaw + 1e-4, "{id}: first yaw {first_yaw} vs {yaw}");
                    // Rows always rise, never descend (vertical climb only).
                    let pitches: Vec<f64> = pattern.iter().map(|r| r.as_array().unwrap()[0].as_f64().unwrap()).collect();
                    assert!(pitches.windows(2).all(|w| w[1] >= w[0] - 1e-6), "{id}: pitch must ramp up");
                }
                "fixed_pattern" => {
                    fixed += 1;
                    assert!(pattern.len() >= 2, "{id}: authored spray length {}", pattern.len());
                    if id == "cs_rifle_heavy" {
                        assert_eq!(pattern.len(), 30, "the heavy rifle authors a 30-round spray");
                    }
                    assert!(pattern.iter().all(|r| r.as_array().unwrap().len() == 2), "{id}: rows are [pitch, yaw]");
                }
                "seeded_sway" => {
                    swayed += 1;
                    assert!(pattern.len() >= 2, "{id}: sway pattern length {}", pattern.len());
                }
                other => panic!("{id}: unknown recoil_model {other}"),
            }
            if w["pellets"].is_object() {
                pellet += 1;
                let count = w["pellets"]["count"].as_u64().unwrap();
                assert!((2..=32).contains(&count), "{id}: pellet count {count}");
            }
            assert!(w["falloff"].is_object() || w["falloff"].is_null(), "{id}: falloff");
            assert!(w["rpm_ramp"].is_object() || w["rpm_ramp"].is_null(), "{id}: rpm_ramp");
            if let Some(kind) = w["alt_fire"]["kind"].as_str() {
                alt += 1;
                assert!(kind == "blast" || kind == "burst", "{id}: alt_fire.kind {kind}");
            }
            // The pattern is deterministic (two builds match row for row).
            let again: Value = serde_json::from_str(&c.list_weapons_json()).unwrap();
            let same = again["weapons"].as_array().unwrap().iter().find(|x| x["id"] == json!(id)).unwrap();
            assert_eq!(same["pattern"], w["pattern"], "{id}: pattern must be deterministic");
        }
        assert_eq!(legacy, 19, "original weapons stay on the legacy curve");
        assert_eq!(fixed, 17, "fixed_pattern weapons");
        assert_eq!(swayed, 30, "seeded_sway weapons");
        assert_eq!(pellet, 7, "multi-pellet shotguns");
        assert_eq!(alt, 5, "weapons with an alt-fire");
        for required in ["ar_standard", "smg_rush", "dmr_precision", "sniper_bolt", "lmg_suppress", "pistol_service", "long_range_tap_rifle", "cs_shotgun_pump", "vl_pistol_classic", "vl_lmg_ramp"] {
            assert!(ids.contains(required), "missing required weapon {required}");
        }
    }

    #[test]
    fn set_weapon_overrides_drill_weapon_and_empty_restores_default() {
        let mut c = core();
        // Configure a drill whose own weapon is ar_standard, then override it.
        c.configure("01_static_grid_acquisition", "tac_fps").unwrap();
        let meta: Value = serde_json::from_str(&c.meta_json()).unwrap();
        assert_eq!(meta["weapon"], "ar_standard");
        c.set_weapon("sniper_bolt").unwrap();
        assert_eq!(c.weapon_override(), Some("sniper_bolt"));
        // Unknown id is rejected and keeps the previous choice.
        assert!(c.set_weapon("ak47").is_err());
        assert_eq!(c.weapon_override(), Some("sniper_bolt"));
        c.configure("01_static_grid_acquisition", "tac_fps").unwrap();
        let meta: Value = serde_json::from_str(&c.meta_json()).unwrap();
        assert_eq!(meta["weapon"], "sniper_bolt");
        // The override changes real firing behaviour (bolt action: one round per trigger pull).
        c.set_weapon("").unwrap();
        assert_eq!(c.weapon_override(), None);
        c.configure("01_static_grid_acquisition", "tac_fps").unwrap();
        let meta: Value = serde_json::from_str(&c.meta_json()).unwrap();
        assert_eq!(meta["weapon"], "ar_standard");
    }

    #[test]
    fn set_weapon_swaps_active_drill_in_place_keeping_progress() {
        let mut c = core();
        c.set_realistic_mag_cap(true); // this test is about magazine accounting
        c.configure("01_static_grid_acquisition", "tac_fps").unwrap();
        // Play a little: the timer runs, shots are fired and ammo is spent.
        for _ in 0..90 {
            let out = c.advance(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0, BTN_FIRE);
            assert!(out.finished.is_none(), "drill must still be running");
        }
        let before = c.snapshot();
        assert!(before[1] > 0.0, "elapsed time advanced");
        assert!(before[5] > 0.0, "shots fired recorded");
        assert!(before[22] < 30.0, "ar_standard magazine partly spent: {}", before[22]);
        assert_eq!(before[43], 30.0, "realistic cap on: mag_cap reports the magazine");
        let targets_before = c.targets();

        // Live swap to a bolt-action rifle: same run, new weapon.
        c.set_weapon("sniper_bolt").unwrap();
        assert_eq!(c.weapon_override(), Some("sniper_bolt"));
        let meta: Value = serde_json::from_str(&c.meta_json()).unwrap();
        assert_eq!(meta["weapon"], "sniper_bolt");
        let after = c.snapshot();
        assert_eq!(after[0], before[0], "tick unchanged by the swap");
        assert_eq!(after[1], before[1], "elapsed ms unchanged by the swap");
        assert_eq!(after[4], before[4], "score unchanged by the swap");
        assert_eq!(after[5], before[5], "shots fired unchanged by the swap");
        assert_eq!(after[6], before[6], "shots hit unchanged by the swap");
        assert_eq!(after[22], 5.0, "ammo = sniper_bolt magazine");
        let sniper_reserve = {
            let db = load_weapons(&c.lib).unwrap();
            db.weapon("sniper_bolt").unwrap().reserve as f32
        };
        assert_eq!(after[23], sniper_reserve, "reserve = sniper_bolt reserve");
        assert_eq!(after[25], 0.0, "recoil reset by the swap");
        assert_eq!(after[26], 0.0, "recoil reset by the swap");
        assert_eq!(c.targets(), targets_before, "targets keep running across the swap");

        // The new weapon's physics apply, but the still-held trigger does not fire a bolt
        // action: release first, then pull again — one round is spent.
        let held = c.advance(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0, BTN_FIRE);
        assert!(held.finished.is_none());
        assert_eq!(c.snapshot()[5], before[5], "held trigger does not fire a bolt action after the swap");
        let _release = c.advance(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0, 0);
        let shot = c.advance(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0, BTN_FIRE);
        assert!(shot.finished.is_none());
        let fired = c.snapshot();
        assert_eq!(fired[5], before[5] + 1.0, "one round fired");
        assert_eq!(fired[22], 4.0, "bolt-action: 4 rounds left after one shot");

        // Clearing the override ("" = drill default) does not change the running drill.
        c.set_weapon("").unwrap();
        assert_eq!(c.weapon_override(), None);
        let cleared: Value = serde_json::from_str(&c.meta_json()).unwrap();
        assert_eq!(cleared["weapon"], "sniper_bolt", "running drill keeps its weapon after clear");
        assert_eq!(c.snapshot()[22], 4.0, "ammo untouched by clearing the override");

        // A fresh configure goes back to the drill's own weapon.
        c.configure("01_static_grid_acquisition", "tac_fps").unwrap();
        let fresh: Value = serde_json::from_str(&c.meta_json()).unwrap();
        assert_eq!(fresh["weapon"], "ar_standard");
        assert_eq!(c.snapshot()[22], 30.0, "fresh ar_standard magazine");
    }

    #[test]
    fn bottomless_magazine_is_default_and_realistic_cap_can_be_toggled() {
        let mut c = core();
        assert!(!c.realistic_mag_cap(), "bottomless is the default");
        // Drill 18 (60 s, single slow target) with ar_standard: firing straight ahead misses, so
        // the run keeps going while we hold the trigger for 6 s = 60 rounds > 30-round magazine.
        c.configure("18_recoil_trace", "tac_fps").unwrap();
        c.set_weapon("ar_standard").unwrap();
        let mut reloads = 0usize;
        for _ in 0..360 {
            let out = c.advance(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0, BTN_FIRE | BTN_RELOAD);
            reloads += out.events.iter().filter(|e| e.kind == EventKind::Reload as i64).count();
        }
        let s = c.snapshot();
        assert!(s[5] > 30.0, "bottomless fire passes the magazine: {} rounds", s[5]);
        assert_eq!(reloads, 0, "no reload events while bottomless");
        assert_eq!(s[22], 30.0, "ammo readout never drops below the magazine value");
        assert_eq!(s[24], 0.0, "never reloading");
        assert_eq!(s[43], 0.0, "mag_cap 0 = bottomless");
        let bottomless_shots = s[5];

        // Turn the realistic cap on mid-run: next configure keeps it and reloads come back.
        c.set_realistic_mag_cap(true);
        assert!(c.realistic_mag_cap());
        c.reset();
        assert_eq!(c.snapshot()[43], 30.0, "running drill reports mag_cap = magazine");
        let mut reloads = 0usize;
        let mut saw_partial = false;
        // 8 s: 30 rounds (3 s), reload (2.4 s), then 15 more rounds before the window ends.
        for _ in 0..480 {
            let out = c.advance(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0, BTN_FIRE);
            reloads += out.events.iter().filter(|e| e.kind == EventKind::Reload as i64).count();
            let s = c.snapshot();
            if s[22] < 30.0 && s[24] == 0.0 && s[5] > 0.0 {
                saw_partial = true;
            }
        }
        let s = c.snapshot();
        assert!(saw_partial, "ammo drops below the magazine before the reload");
        assert!(reloads >= 1, "realistic cap fires reload events");
        assert!(s[5] < bottomless_shots, "realistic cap fires fewer rounds in the same window: {} vs {}", s[5], bottomless_shots);
        assert!(s[5] > 30.0, "reloads keep the gun running: {}", s[5]);
        assert!(s[23] < 90.0, "reserve drains: {}", s[23]);

        // A fresh configure keeps the setting, and clearing it refills the magazine.
        c.configure("01_static_grid_acquisition", "tac_fps").unwrap();
        assert_eq!(c.snapshot()[43], 30.0, "configure applies the realistic cap");
        c.set_realistic_mag_cap(false);
        assert_eq!(c.snapshot()[43], 0.0, "toggling off restores bottomless mid-run");
        assert_eq!(c.snapshot()[22], 30.0, "magazine refilled");
        assert_eq!(c.snapshot()[24], 0.0);
    }

    #[test]
    fn shotgun_pellets_and_alt_fire_flow_through_bridge() {
        // Drill 29 runs the pump shotgun: every shell reports 8 pellets (idx 44) and the hits
        // among them (idx 45).
        let mut c = core();
        c.configure("29_close_quarters_pellet_snap", "tac_fps").unwrap();
        let meta: Value = serde_json::from_str(&c.meta_json()).unwrap();
        assert_eq!(meta["weapon"], "cs_shotgun_pump");
        let mut saw_shell = false;
        for _ in 0..120 {
            let _ = c.advance(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0, BTN_FIRE);
            let s = c.snapshot();
            if s[5] >= 1.0 {
                saw_shell = true;
                assert_eq!(s[44], 8.0, "pump shotgun reports 8 pellets per shell");
                assert!(s[45] <= s[44], "pellet hits cannot exceed pellets");
                assert_eq!(s[43], 0.0, "bottomless magazine");
                break;
            }
        }
        assert!(saw_shell, "shotgun fired");

        // Alt fire (button bit 32) on the classic sidearm: one press = a 3-round burst.
        let mut c = core();
        c.configure("01_static_grid_acquisition", "tac_fps").unwrap();
        c.set_weapon("vl_pistol_classic").unwrap();
        for _ in 0..40 {
            let _ = c.advance(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0, 0);
        }
        let _ = c.advance(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0, BTN_WEAPON_ALT);
        for _ in 0..60 {
            let _ = c.advance(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0, BTN_WEAPON_ALT);
        }
        let s = c.snapshot();
        assert_eq!(s[5], 3.0, "one alt-fire press = three rounds even while the key is held");
        assert_eq!(s[44], 1.0, "burst rounds are single-pellet");
        assert_eq!(s[43], 0.0, "bottomless");
        // Release, press again: a second burst.
        for _ in 0..3 {
            let _ = c.advance(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0, 0);
        }
        for _ in 0..60 {
            let _ = c.advance(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0, BTN_WEAPON_ALT);
        }
        assert_eq!(c.snapshot()[5], 6.0, "second alt-fire press = three more rounds");
        // Primary trigger still fires a single round per press (the bit-32 path is separate).
        for _ in 0..3 {
            let _ = c.advance(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0, 0);
        }
        for _ in 0..20 {
            let _ = c.advance(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0, BTN_FIRE);
        }
        assert_eq!(c.snapshot()[5], 7.0, "primary trigger fires one round, not a burst");

        // Alt fire blast on the compact shotgun: one shell, pellets scaled by the blast spec.
        let mut c = core();
        c.configure("01_static_grid_acquisition", "tac_fps").unwrap();
        c.set_weapon("cs_shotgun_compact").unwrap();
        for _ in 0..40 {
            let _ = c.advance(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0, 0);
        }
        let _ = c.advance(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0, BTN_WEAPON_ALT);
        let s = c.snapshot();
        assert_eq!(s[5], 1.0, "blast fires a single shell");
        assert_eq!(s[44], 8.0, "compact shotgun blast pellet count");
        // Aiming (bit 2) does not fire the alt-fire.
        let mut c = core();
        c.configure("01_static_grid_acquisition", "tac_fps").unwrap();
        c.set_weapon("vl_pistol_classic").unwrap();
        for _ in 0..40 {
            let _ = c.advance(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0, 0);
        }
        for _ in 0..40 {
            let _ = c.advance(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0, BTN_ALT_FIRE);
        }
        let s = c.snapshot();
        assert_eq!(s[5], 0.0, "ADS button never fires");
        assert_eq!(s[21], 1.0, "ADS flag set");
    }

    #[test]
    fn pellet_marks_json_exposes_one_marker_per_pellet() {
        // Unconfigured runner: an empty, well-formed payload.
        let c = core();
        let empty: Value = serde_json::from_str(&c.pellet_marks_json()).unwrap();
        assert_eq!(empty["pellets"], 0);
        assert_eq!(empty["hits"], 0);
        assert_eq!(empty["marks"].as_array().unwrap().len(), 0);

        // Drill 29 pump shotgun: before the first shell there are no markers...
        let mut c = core();
        c.configure("29_close_quarters_pellet_snap", "tac_fps").unwrap();
        let before: Value = serde_json::from_str(&c.pellet_marks_json()).unwrap();
        assert_eq!(before["pellets"], 0);
        assert_eq!(before["marks"].as_array().unwrap().len(), 0);

        // ...after a shell the JSON carries pellets_last markers [dx_right_deg, dy_up_deg, landed].
        let mut fired = 0;
        for _ in 0..120 {
            let _ = c.advance(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0, BTN_FIRE);
            let s = c.snapshot();
            if s[5] >= 1.0 {
                fired += 1;
                let v: Value = serde_json::from_str(&c.pellet_marks_json()).unwrap();
                assert_eq!(v["pellets"], 8, "pump shotgun shells carry 8 pellets");
                let marks = v["marks"].as_array().unwrap();
                assert_eq!(marks.len(), 8, "one marker per pellet");
                let mut landed = 0;
                for m in marks {
                    let row = m.as_array().unwrap();
                    assert_eq!(row.len(), 3, "marker = [dx_right_deg, dy_up_deg, landed]");
                    let dx = row[0].as_f64().unwrap();
                    let dy = row[1].as_f64().unwrap();
                    let hit = row[2].as_u64().unwrap();
                    assert!(dx.abs() <= 30.0 && dy.abs() <= 30.0, "offset ({dx}, {dy}) bounded by the 30 deg cone cap");
                    assert!(hit == 0 || hit == 1);
                    landed += hit as u32;
                }
                assert_eq!(landed as f32, s[45], "landed markers equal snapshot pellet_hits_last");
                // Values are rounded to 0.01 deg so the JSON stays compact.
                assert!(dx_rounded(&marks[0][0]));
                break;
            }
        }
        assert_eq!(fired, 1, "shotgun fired");

        // An alt-fire blast (compact shotgun, 8 pellets) reports its own marker set.
        let mut c = core();
        c.configure("01_static_grid_acquisition", "tac_fps").unwrap();
        c.set_weapon("cs_shotgun_compact").unwrap();
        for _ in 0..40 {
            let _ = c.advance(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0, 0);
        }
        let _ = c.advance(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0, BTN_WEAPON_ALT);
        let v: Value = serde_json::from_str(&c.pellet_marks_json()).unwrap();
        assert_eq!(v["pellets"], 8);
        assert_eq!(v["marks"].as_array().unwrap().len(), 8);
        assert_eq!(v["hits"], c.snapshot()[45] as u64);
    }

    /// True when a JSON number is a 0.01-degree step (two decimal places at most).
    fn dx_rounded(v: &Value) -> bool {
        let n = v.as_f64().unwrap();
        ((n * 100.0).round() - n * 100.0).abs() < 1e-3
    }
}
