//! Error type shared by the `input_cal` modules.

use thiserror::Error;

#[derive(Debug, Error, Clone, PartialEq)]
pub enum InputCalError {
    #[error("failed to read sensitivity database: {0}")]
    Io(String),
    #[error("invalid games.toml: {0}")]
    Toml(String),
    #[error("unsupported games.toml schema_version {0} (expected 1)")]
    SchemaVersion(u32),
    #[error("unknown game id '{0}'")]
    UnknownGame(String),
    #[error("game id '{0}' is duplicated in games.toml")]
    DuplicateGame(String),
    #[error("invalid input: {0}")]
    Invalid(String),
}
