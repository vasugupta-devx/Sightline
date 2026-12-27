//! `content/games.toml` loader — the user-editable sensitivity database.

use crate::error::InputCalError;
use serde::{Deserialize, Serialize};
use std::path::Path;

/// Root of `games.toml`.
#[derive(Debug, Clone, Deserialize, Serialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct GameDb {
    pub schema_version: u32,
    pub games: Vec<Game>,
}

/// One game row. `yaw_deg` is degrees of camera rotation per raw mouse count at sensitivity 1.0
/// (except for `sens_unit = "m_yaw"`, where the sensitivity value itself is the yaw).
#[derive(Debug, Clone, Deserialize, Serialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct Game {
    pub id: String,
    pub name: String,
    pub family: String,
    pub yaw_deg: f64,
    pub sens_unit: String,
    pub sens_min: f64,
    pub sens_max: f64,
    pub yaw_confidence: String,
    pub source_note: String,
    pub hip_hfov_deg: f64,
    #[serde(default)]
    pub uses_custom_m_yaw: bool,
    pub export: ExportSpec,
    #[serde(default)]
    pub scopes: Vec<Scope>,
}

#[derive(Debug, Clone, Deserialize, Serialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct ExportSpec {
    pub label: String,
    pub template: String,
}

#[derive(Debug, Clone, Deserialize, Serialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct Scope {
    pub id: String,
    pub label: String,
    /// FOV divisor relative to hipfire: `tan(ads_hfov / 2) = tan(hip_hfov / 2) / zoom`.
    pub zoom: f64,
}

impl Game {
    /// Degrees of camera rotation per raw mouse count for the given sensitivity value.
    ///
    /// - `decimal` / `percent` / `legacy_0_1`: `yaw_deg * sens`
    /// - `m_yaw`: the sensitivity value *is* the yaw, so it is returned unchanged.
    pub fn deg_per_count(&self, sens: f64) -> f64 {
        if self.sens_unit == "m_yaw" {
            sens
        } else {
            self.yaw_deg * sens
        }
    }

    /// Inverse of [`Game::deg_per_count`].
    pub fn sens_for_deg_per_count(&self, deg_per_count: f64) -> f64 {
        if self.sens_unit == "m_yaw" {
            deg_per_count
        } else if self.yaw_deg.abs() > f64::EPSILON {
            deg_per_count / self.yaw_deg
        } else {
            f64::NAN
        }
    }

    /// Scope with the given id, falling back to the first scope (hipfire).
    pub fn scope(&self, id: &str) -> Option<&Scope> {
        self.scopes.iter().find(|s| s.id == id).or_else(|| self.scopes.first())
    }
}

impl GameDb {
    /// Parse and validate a `games.toml` document.
    pub fn from_toml_str(s: &str) -> Result<Self, InputCalError> {
        let db: GameDb = toml::from_str(s).map_err(|e| InputCalError::Toml(e.to_string()))?;
        db.validate()?;
        Ok(db)
    }

    /// Load and validate `games.toml` from disk.
    pub fn from_path(path: impl AsRef<Path>) -> Result<Self, InputCalError> {
        let text = std::fs::read_to_string(path).map_err(|e| InputCalError::Io(e.to_string()))?;
        Self::from_toml_str(&text)
    }

    /// Structural checks that must hold for any shipped or user-edited database.
    pub fn validate(&self) -> Result<(), InputCalError> {
        if self.schema_version != 1 {
            return Err(InputCalError::SchemaVersion(self.schema_version));
        }
        for (i, g) in self.games.iter().enumerate() {
            if self.games[..i].iter().any(|o| o.id == g.id) {
                return Err(InputCalError::DuplicateGame(g.id.clone()));
            }
            if !g.yaw_deg.is_finite() || g.yaw_deg <= 0.0 {
                return Err(InputCalError::Invalid(format!("{}: yaw_deg must be > 0", g.id)));
            }
            if !(g.sens_min > 0.0 && g.sens_max > g.sens_min) {
                return Err(InputCalError::Invalid(format!("{}: invalid sensitivity range", g.id)));
            }
            if g.sens_unit == "m_yaw" {
                if !(g.sens_min <= g.yaw_deg && g.yaw_deg <= g.sens_max) {
                    return Err(InputCalError::Invalid(format!(
                        "{}: default m_yaw {} outside slider range",
                        g.id, g.yaw_deg
                    )));
                }
            } else {
                if g.hip_hfov_deg <= 1.0 || g.hip_hfov_deg >= 179.0 {
                    return Err(InputCalError::Invalid(format!("{}: hip_hfov_deg out of range", g.id)));
                }
            }
            match g.scopes.first() {
                Some(s) if s.id == "hip" && (s.zoom - 1.0).abs() < 1e-9 => {}
                _ => {
                    return Err(InputCalError::Invalid(format!(
                        "{}: scopes must start with hip (zoom 1.0)",
                        g.id
                    )))
                }
            }
            if g.scopes.windows(2).any(|w| w[1].zoom <= w[0].zoom) {
                return Err(InputCalError::Invalid(format!("{}: scope zooms must be ascending", g.id)));
            }
        }
        Ok(())
    }

    /// Look up a game row by id.
    pub fn game(&self, id: &str) -> Result<&Game, InputCalError> {
        self.games
            .iter()
            .find(|g| g.id == id)
            .ok_or_else(|| InputCalError::UnknownGame(id.to_string()))
    }
}
