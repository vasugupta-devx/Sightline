//! Drill configuration (`content/drills/NN_*.toml`) and the genre-preset merge rule.
//!
//! Schema: `content/schemas/drills.schema.md`. Every table is parsed with `deny_unknown_fields`
//! so a typo in a user-edited file fails loudly at load time instead of silently using a default.

use crate::traits::{DrillArchetype, GenrePreset};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

/// Errors produced while loading or validating drill / weapon content.
#[derive(Debug, thiserror::Error)]
pub enum ContentError {
    #[error("io error: {0}")]
    Io(String),
    #[error("toml parse error: {0}")]
    Toml(String),
    #[error("schema version {0} is not supported (expected 1)")]
    SchemaVersion(u32),
    #[error("invalid content: {0}")]
    Invalid(String),
}

fn d_target_count() -> u32 {
    1
}
fn d_grid_cols() -> u32 {
    3
}
fn d_grid_rows() -> u32 {
    3
}
fn d_grid_spacing() -> f32 {
    1.6
}
fn d_grid_center() -> [f32; 3] {
    [0.0, 1.6, -8.0]
}
fn d_line_half_width() -> f32 {
    6.0
}
fn d_target_radius() -> f32 {
    0.35
}
fn d_head_radius() -> f32 {
    0.13
}
fn d_head_offset() -> f32 {
    0.32
}
fn d_spawn_min() -> [f32; 3] {
    [-5.0, 1.2, -14.0]
}
fn d_spawn_max() -> [f32; 3] {
    [5.0, 2.4, -8.0]
}
fn d_min_spacing() -> f32 {
    1.2
}
fn d_respawn_delay() -> f32 {
    0.15
}
fn d_strafe_period() -> f32 {
    2.0
}
fn d_bot_hidden_ms() -> u32 {
    600
}
fn d_ads_zoom() -> f32 {
    1.0
}
fn d_reaction_window_ms() -> u32 {
    700
}
fn d_deadzone_speed() -> f32 {
    0.35
}
fn d_preaim_steps() -> u32 {
    6
}
fn d_preaim_step_ms() -> u32 {
    900
}
fn d_peek_style() -> String {
    "alternate".to_string()
}
fn d_sequence_len() -> u32 {
    6
}
fn d_zone_count() -> u32 {
    3
}
fn d_one() -> f32 {
    1.0
}
fn d_points_per_hit() -> f32 {
    10.0
}
fn d_points_per_kill() -> f32 {
    100.0
}
fn d_combo_bonus() -> f32 {
    0.05
}
fn d_late_hit_multiplier() -> f32 {
    0.5
}
fn d_player_yaw() -> f32 {
    0.0
}
fn d_games() -> Vec<String> {
    vec!["valorant".to_string(), "cs2".to_string()]
}
fn d_difficulty() -> String {
    "competitive".to_string()
}
fn d_player_pitch() -> f32 {
    0.0
}

/// `[arena]` table.
#[derive(Debug, Clone, Deserialize, Serialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct ArenaConfig {
    #[serde(default)]
    pub map: String,
    #[serde(default)]
    pub player_spawn: [f32; 3],
    #[serde(default = "d_player_yaw")]
    pub player_yaw_deg: f32,
    #[serde(default = "d_player_pitch")]
    pub player_pitch_deg: f32,
    #[serde(default = "default_bounds_min")]
    pub bounds_min: [f32; 3],
    #[serde(default = "default_bounds_max")]
    pub bounds_max: [f32; 3],
}

fn default_bounds_min() -> [f32; 3] {
    [-14.0, 0.0, -14.0]
}
fn default_bounds_max() -> [f32; 3] {
    [14.0, 3.0, 6.0]
}

impl Default for ArenaConfig {
    fn default() -> Self {
        Self {
            map: String::new(),
            player_spawn: [0.0; 3],
            player_yaw_deg: 0.0,
            player_pitch_deg: 0.0,
            bounds_min: default_bounds_min(),
            bounds_max: default_bounds_max(),
        }
    }
}

/// `[params]` table. All fields optional.
#[derive(Debug, Clone, Deserialize, Serialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct Params {
    #[serde(default = "d_target_count")]
    pub target_count: u32,
    #[serde(default = "d_grid_cols")]
    pub grid_cols: u32,
    #[serde(default = "d_grid_rows")]
    pub grid_rows: u32,
    #[serde(default = "d_grid_spacing")]
    pub grid_spacing_m: f32,
    #[serde(default = "d_grid_center")]
    pub grid_center: [f32; 3],
    #[serde(default = "d_line_half_width")]
    pub line_half_width_m: f32,
    #[serde(default = "d_target_radius")]
    pub target_radius_m: f32,
    #[serde(default = "d_head_radius")]
    pub head_radius_m: f32,
    #[serde(default = "d_head_offset")]
    pub head_offset_m: f32,
    #[serde(default)]
    pub target_hp: f32,
    #[serde(default = "d_spawn_min")]
    pub spawn_min: [f32; 3],
    #[serde(default = "d_spawn_max")]
    pub spawn_max: [f32; 3],
    #[serde(default = "d_min_spacing")]
    pub min_spacing_m: f32,
    #[serde(default = "d_respawn_delay")]
    pub respawn_delay_s: f32,
    #[serde(default)]
    pub strafe_amplitude_m: f32,
    #[serde(default = "d_strafe_period")]
    pub strafe_period_s: f32,
    #[serde(default)]
    pub approach_speed_mps: f32,
    #[serde(default)]
    pub target_speed_mps: f32,
    #[serde(default)]
    pub bot_peek_ms: u32,
    #[serde(default = "d_bot_hidden_ms")]
    pub bot_hidden_ms: u32,
    #[serde(default)]
    pub initial_delay_ms: u32,
    #[serde(default = "d_ads_zoom")]
    pub ads_zoom: f32,
    #[serde(default = "d_reaction_window_ms")]
    pub reaction_window_ms: u32,
    #[serde(default = "d_deadzone_speed")]
    pub deadzone_speed_mps: f32,
    #[serde(default)]
    pub projectile_speed_mps: f32,
    #[serde(default = "d_preaim_steps")]
    pub preaim_steps: u32,
    #[serde(default = "d_preaim_step_ms")]
    pub preaim_step_ms: u32,
    #[serde(default)]
    pub audio_cues: u32,
    #[serde(default = "d_peek_style")]
    pub peek_style: String,
    #[serde(default)]
    pub sub_mode: String,
    #[serde(default = "d_sequence_len")]
    pub sequence_len: u32,
    #[serde(default = "d_zone_count")]
    pub zone_count: u32,
    #[serde(default = "d_one")]
    pub script_speed_scale: f32,
}

impl Default for Params {
    fn default() -> Self {
        Self {
            target_count: d_target_count(),
            grid_cols: d_grid_cols(),
            grid_rows: d_grid_rows(),
            grid_spacing_m: d_grid_spacing(),
            grid_center: d_grid_center(),
            line_half_width_m: d_line_half_width(),
            target_radius_m: d_target_radius(),
            head_radius_m: d_head_radius(),
            head_offset_m: d_head_offset(),
            target_hp: 0.0,
            spawn_min: d_spawn_min(),
            spawn_max: d_spawn_max(),
            min_spacing_m: d_min_spacing(),
            respawn_delay_s: d_respawn_delay(),
            strafe_amplitude_m: 0.0,
            strafe_period_s: d_strafe_period(),
            approach_speed_mps: 0.0,
            target_speed_mps: 0.0,
            bot_peek_ms: 0,
            bot_hidden_ms: d_bot_hidden_ms(),
            initial_delay_ms: 0,
            ads_zoom: d_ads_zoom(),
            reaction_window_ms: d_reaction_window_ms(),
            deadzone_speed_mps: d_deadzone_speed(),
            projectile_speed_mps: 0.0,
            preaim_steps: d_preaim_steps(),
            preaim_step_ms: d_preaim_step_ms(),
            audio_cues: 0,
            peek_style: d_peek_style(),
            sub_mode: String::new(),
            sequence_len: d_sequence_len(),
            zone_count: d_zone_count(),
            script_speed_scale: d_one(),
        }
    }
}

/// `[scoring]` table.
#[derive(Debug, Clone, Deserialize, Serialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct ScoringConfig {
    #[serde(default = "d_points_per_hit")]
    pub points_per_hit: f32,
    #[serde(default = "d_points_per_kill")]
    pub points_per_kill: f32,
    #[serde(default = "d_combo_bonus")]
    pub combo_bonus_per_stack: f32,
    #[serde(default)]
    pub miss_time_penalty_ms: u32,
    #[serde(default = "d_late_hit_multiplier")]
    pub late_hit_multiplier: f32,
}

impl Default for ScoringConfig {
    fn default() -> Self {
        Self {
            points_per_hit: d_points_per_hit(),
            points_per_kill: d_points_per_kill(),
            combo_bonus_per_stack: d_combo_bonus(),
            miss_time_penalty_ms: 0,
            late_hit_multiplier: d_late_hit_multiplier(),
        }
    }
}

/// `[presets.<key>]` override. Every field optional.
#[derive(Debug, Clone, Default, Deserialize, Serialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct PresetOverride {
    #[serde(default)]
    pub label: Option<String>,
    #[serde(default)]
    pub notes: Option<String>,
    #[serde(default)]
    pub duration_s: Option<f32>,
    #[serde(default)]
    pub target_hp_scale: Option<f32>,
    #[serde(default)]
    pub target_radius_scale: Option<f32>,
    #[serde(default)]
    pub target_speed_scale: Option<f32>,
    #[serde(default)]
    pub exposure_scale: Option<f32>,
    #[serde(default)]
    pub reaction_window_scale: Option<f32>,
    #[serde(default)]
    pub score_multiplier: Option<f32>,
}

/// `[presets]` table with the four known genre keys.
#[derive(Debug, Clone, Default, Deserialize, Serialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct Presets {
    #[serde(default)]
    pub tac_fps: Option<PresetOverride>,
    #[serde(default)]
    pub hero_arena: Option<PresetOverride>,
    #[serde(default)]
    pub battle_royale: Option<PresetOverride>,
    #[serde(default)]
    pub extraction: Option<PresetOverride>,
}

impl Presets {
    pub fn get(&self, preset: GenrePreset) -> Option<&PresetOverride> {
        match preset {
            GenrePreset::TacFps => self.tac_fps.as_ref(),
            GenrePreset::HeroArena => self.hero_arena.as_ref(),
            GenrePreset::BattleRoyale => self.battle_royale.as_ref(),
            GenrePreset::Extraction => self.extraction.as_ref(),
        }
    }
}

/// Root of one `content/drills/NN_*.toml` file.
#[derive(Debug, Clone, Deserialize, Serialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct DrillConfig {
    pub schema_version: u32,
    pub id: String,
    pub number: u8,
    pub title: String,
    pub archetype: String,
    #[serde(default)]
    pub summary: String,
    #[serde(default)]
    pub tags: Vec<String>,
    #[serde(default)]
    pub flagship: bool,
    /// Game context tags (`valorant`, `cs2`) used by the hub quick-filter. Empty is treated as
    /// "both" for legacy files.
    #[serde(default = "d_games")]
    pub games: Vec<String>,
    /// Difficulty tier: `warmup` | `competitive` | `pro`.
    #[serde(default = "d_difficulty")]
    pub difficulty: String,
    pub duration_s: f32,
    pub weapon: String,
    #[serde(default, rename = "mod_required")]
    pub mod_required: String,
    #[serde(default)]
    pub axis: String,
    #[serde(default)]
    pub arena: ArenaConfig,
    #[serde(default)]
    pub params: Params,
    #[serde(default)]
    pub scoring: ScoringConfig,
    #[serde(default)]
    pub presets: Presets,
}

/// Config after applying a genre preset (see the "Preset merge rule" in the schema).
#[derive(Debug, Clone, PartialEq)]
pub struct EffectiveConfig {
    pub preset: GenrePreset,
    pub duration_s: f32,
    pub params: Params,
    pub scoring: ScoringConfig,
    pub score_multiplier: f32,
}

impl DrillConfig {
    /// Parse and validate one drill TOML document.
    pub fn from_toml_str(s: &str) -> Result<Self, ContentError> {
        let cfg: DrillConfig = toml::from_str(s).map_err(|e| ContentError::Toml(e.to_string()))?;
        cfg.validate()?;
        Ok(cfg)
    }

    /// Load and validate one drill file.
    pub fn from_path(path: impl AsRef<Path>) -> Result<Self, ContentError> {
        let path = path.as_ref();
        let text = std::fs::read_to_string(path)
            .map_err(|e| ContentError::Io(format!("{}: {e}", path.display())))?;
        let cfg = Self::from_toml_str(&text)?;
        let stem = path.file_stem().and_then(|s| s.to_str()).unwrap_or("");
        if !cfg.id.starts_with(stem) && !stem.is_empty() {
            return Err(ContentError::Invalid(format!(
                "{}: file stem does not match id `{}`",
                path.display(),
                cfg.id
            )));
        }
        Ok(cfg)
    }

    /// Structural checks shared by shipped and user-edited files.
    pub fn validate(&self) -> Result<(), ContentError> {
        if self.schema_version != 1 {
            return Err(ContentError::SchemaVersion(self.schema_version));
        }
        let arche = self.archetype()?;
        if self.number < 1 || self.number > 32 {
            return Err(ContentError::Invalid(format!("{}: number {} out of 1..=32", self.id, self.number)));
        }
        if self.number != arche.number() {
            return Err(ContentError::Invalid(format!(
                "{}: number {} does not match archetype {} (#{})",
                self.id,
                self.number,
                arche.snake(),
                arche.number()
            )));
        }
        if self.id.is_empty() || !self.id.chars().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '_') {
            return Err(ContentError::Invalid(format!("{}: id must be snake_case", self.id)));
        }
        if self.games.is_empty() || self.games.iter().any(|g| g != "valorant" && g != "cs2") {
            return Err(ContentError::Invalid(format!("{}: games must be a non-empty subset of valorant/cs2", self.id)));
        }
        if !["warmup", "competitive", "pro"].contains(&self.difficulty.as_str()) {
            return Err(ContentError::Invalid(format!("{}: unknown difficulty `{}`", self.id, self.difficulty)));
        }
        if !(self.duration_s > 0.0 && self.duration_s <= 3600.0) {
            return Err(ContentError::Invalid(format!("{}: duration_s out of range", self.id)));
        }
        if self.weapon.is_empty() {
            return Err(ContentError::Invalid(format!("{}: weapon is required", self.id)));
        }
        if !self.mod_required.is_empty() && self.mod_required != "grid_cover" {
            return Err(ContentError::Invalid(format!("{}: unknown mod_required `{}`", self.id, self.mod_required)));
        }
        if self.axis().is_none() {
            return Err(ContentError::Invalid(format!("{}: unknown axis `{}`", self.id, self.axis)));
        }
        if self.arena.map.is_empty() {
            return Err(ContentError::Invalid(format!("{}: arena.map is required", self.id)));
        }
        for (i, a) in [self.arena.bounds_min, self.arena.bounds_max].iter().enumerate() {
            if a.iter().any(|v| !v.is_finite()) {
                return Err(ContentError::Invalid(format!("{}: non-finite bounds[{i}]", self.id)));
            }
        }
        if self.arena.bounds_min[0] >= self.arena.bounds_max[0]
            || self.arena.bounds_min[1] >= self.arena.bounds_max[1]
            || self.arena.bounds_min[2] >= self.arena.bounds_max[2]
        {
            return Err(ContentError::Invalid(format!("{}: bounds_min must be < bounds_max", self.id)));
        }
        let p = &self.params;
        if p.target_count == 0 || p.target_count > 24 {
            return Err(ContentError::Invalid(format!("{}: target_count out of range", self.id)));
        }
        if p.target_radius_m <= 0.0 || p.head_radius_m < 0.0 {
            return Err(ContentError::Invalid(format!("{}: invalid target radius", self.id)));
        }
        if p.strafe_period_s <= 0.0 || p.script_speed_scale <= 0.0 {
            return Err(ContentError::Invalid(format!("{}: period / script_speed_scale must be > 0", self.id)));
        }
        if p.grid_cols == 0 || p.grid_rows == 0 {
            return Err(ContentError::Invalid(format!("{}: grid must have at least one cell", self.id)));
        }
        if !["alternate", "jiggle", "shoulder", "wide"].contains(&p.peek_style.as_str()) {
            return Err(ContentError::Invalid(format!("{}: unknown peek_style `{}`", self.id, p.peek_style)));
        }
        if !["", "one_tap_50m", "two_round_burst", "long_lane_duel", "tap_cadence"].contains(&p.sub_mode.as_str()) {
            return Err(ContentError::Invalid(format!("{}: unknown sub_mode `{}`", self.id, p.sub_mode)));
        }
        for (key, pr) in [
            ("tac_fps", &self.presets.tac_fps),
            ("hero_arena", &self.presets.hero_arena),
            ("battle_royale", &self.presets.battle_royale),
            ("extraction", &self.presets.extraction),
        ] {
            if let Some(pr) = pr {
                for (name, v) in [
                    ("duration_s", pr.duration_s),
                    ("target_hp_scale", pr.target_hp_scale),
                    ("target_radius_scale", pr.target_radius_scale),
                    ("target_speed_scale", pr.target_speed_scale),
                    ("exposure_scale", pr.exposure_scale),
                    ("reaction_window_scale", pr.reaction_window_scale),
                    ("score_multiplier", pr.score_multiplier),
                ] {
                    if let Some(v) = v {
                        if !v.is_finite() || v <= 0.0 {
                            return Err(ContentError::Invalid(format!("{}: presets.{key}.{name} must be > 0", self.id)));
                        }
                    }
                }
            }
        }
        Ok(())
    }

    /// Parsed archetype.
    pub fn archetype(&self) -> Result<DrillArchetype, ContentError> {
        DrillArchetype::from_snake(&self.archetype)
            .ok_or_else(|| ContentError::Invalid(format!("{}: unknown archetype `{}`", self.id, self.archetype)))
    }

    /// Parsed primary axis.
    pub fn axis(&self) -> Option<crate::traits::Axis> {
        crate::traits::Axis::from_key(&self.axis)
    }

    /// Resolve the effective parameters for `preset` using the schema's merge rule.
    pub fn for_preset(&self, preset: GenrePreset) -> EffectiveConfig {
        let base = &self.params;
        let mut p = base.clone();
        let mut duration_s = self.duration_s;
        let mut score_multiplier = 1.0_f32;
        if let Some(pr) = self.presets.get(preset) {
            duration_s = pr.duration_s.unwrap_or(duration_s);
            let hp_scale = pr.target_hp_scale.unwrap_or(1.0);
            let radius_scale = pr.target_radius_scale.unwrap_or(1.0);
            let speed_scale = pr.target_speed_scale.unwrap_or(1.0);
            let exposure_scale = pr.exposure_scale.unwrap_or(1.0);
            let reaction_scale = pr.reaction_window_scale.unwrap_or(1.0);
            p.target_radius_m = base.target_radius_m * radius_scale;
            p.target_hp = base.target_hp * hp_scale;
            p.strafe_period_s = base.strafe_period_s / speed_scale;
            p.target_speed_mps = base.target_speed_mps * speed_scale;
            p.approach_speed_mps = base.approach_speed_mps * speed_scale;
            p.bot_peek_ms = (base.bot_peek_ms as f32 * exposure_scale) as u32;
            p.reaction_window_ms = (base.reaction_window_ms as f32 * reaction_scale) as u32;
            score_multiplier = pr.score_multiplier.unwrap_or(1.0);
        }
        // The head hit-sphere keeps its absolute size; when a preset shrinks the body a lot the
        // head is clamped so it never exceeds the body radius.
        if p.head_radius_m > p.target_radius_m {
            p.head_radius_m = p.target_radius_m;
        }
        EffectiveConfig { preset, duration_s, params: p, scoring: self.scoring.clone(), score_multiplier }
    }
}

/// All drill configs keyed by id, loaded from a `content/drills` directory.
#[derive(Debug, Clone, Default)]
pub struct DrillLibrary {
    configs: BTreeMap<String, DrillConfig>,
    /// `content/` root the library was loaded from (used to resolve `weapons.toml`).
    content_root: PathBuf,
}

impl DrillLibrary {
    /// Load every `*.toml` in `<content_root>/drills`, sorted, validating all 32 archetypes,
    /// unique ids/numbers and weapon references against `<content_root>/weapons.toml`.
    pub fn load(content_root: impl AsRef<Path>) -> Result<Self, ContentError> {
        let root = content_root.as_ref().to_path_buf();
        let dir = root.join("drills");
        let mut files: Vec<PathBuf> = std::fs::read_dir(&dir)
            .map_err(|e| ContentError::Io(format!("{}: {e}", dir.display())))?
            .filter_map(|e| e.ok().map(|e| e.path()))
            .filter(|p| p.extension().and_then(|e| e.to_str()) == Some("toml"))
            .collect();
        files.sort();
        let weapons = crate::weapons::WeaponDb::from_path(root.join("weapons.toml"))?;

        let mut configs = BTreeMap::new();
        let mut numbers = Vec::new();
        for path in files {
            let cfg = DrillConfig::from_path(&path)?;
            if weapons.weapon(&cfg.weapon).is_err() {
            
                return Err(ContentError::Invalid(format!(
                    "{}: unknown weapon `{}`",
                    cfg.id, cfg.weapon
                )));
            }
            if numbers.contains(&cfg.number) {
                return Err(ContentError::Invalid(format!("{}: duplicate drill number {}", cfg.id, cfg.number)));
            }
            numbers.push(cfg.number);
            if configs.insert(cfg.id.clone(), cfg).is_some() {
                return Err(ContentError::Invalid("duplicate drill id".into()));
            }
        }
        Ok(Self { configs, content_root: root })
    }

    pub fn content_root(&self) -> &Path {
        &self.content_root
    }

    pub fn len(&self) -> usize {
        self.configs.len()
    }

    pub fn is_empty(&self) -> bool {
        self.configs.is_empty()
    }

    /// Configs sorted by drill number.
    pub fn all(&self) -> Vec<&DrillConfig> {
        let mut v: Vec<&DrillConfig> = self.configs.values().collect();
        v.sort_by_key(|c| c.number);
        v
    }

    pub fn get(&self, id: &str) -> Option<&DrillConfig> {
        self.configs.get(id)
    }

    pub fn flagship(&self) -> Option<&DrillConfig> {
        self.configs.values().find(|c| c.flagship)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const SAMPLE: &str = r#"
schema_version = 1
id = "01_static_grid_acquisition"
number = 1
title = "Static Grid Acquisition"
archetype = "static_grid_acquisition"
summary = "s"
duration_s = 60.0
weapon = "ar_standard"
axis = "accuracy"

[arena]
map = "tac_site_a"

[params]
target_radius_m = 0.40

[presets.tac_fps]
target_radius_scale = 0.5
target_hp_scale = 2.0
target_speed_scale = 0.5
exposure_scale = 0.5
reaction_window_scale = 0.5
duration_s = 45.0
score_multiplier = 1.25
"#;

    #[test]
    fn merge_rule_applies_scaling() {
        let cfg = DrillConfig::from_toml_str(SAMPLE).unwrap();
        let base = cfg.for_preset(GenrePreset::HeroArena);
        assert_eq!(base.duration_s, 60.0);
        assert_eq!(base.params.target_radius_m, 0.40);
        assert_eq!(base.score_multiplier, 1.0);

        let tac = cfg.for_preset(GenrePreset::TacFps);
        assert_eq!(tac.duration_s, 45.0);
        assert!((tac.params.target_radius_m - 0.20).abs() < 1e-6);
        assert!((tac.params.target_speed_mps - 0.0).abs() < 1e-6);
        assert_eq!(tac.params.bot_peek_ms, 0);
        assert_eq!(tac.params.reaction_window_ms, 350);
        assert!((tac.score_multiplier - 1.25).abs() < 1e-6);
        // target_hp = 0 means "weapon damage only" and must stay 0.
        assert_eq!(tac.params.target_hp, 0.0);
    }

    #[test]
    fn unknown_field_is_rejected() {
        let bad = SAMPLE.replace("[params]\n", "[params]\nnot_a_field = 3\n");
        assert!(DrillConfig::from_toml_str(&bad).is_err());
    }

    #[test]
    fn number_must_match_archetype() {
        let bad = SAMPLE.replace("number = 1", "number = 2");
        assert!(DrillConfig::from_toml_str(&bad).is_err());
    }

    #[test]
    fn all_21_archetypes_round_trip_snake() {
        for (i, a) in DrillArchetype::ALL.iter().enumerate() {
            assert_eq!(a.number() as usize, i + 1);
            assert_eq!(DrillArchetype::from_snake(a.snake()), Some(*a));
        }
        assert_eq!(DrillArchetype::from_snake("nope"), None);
    }
}
