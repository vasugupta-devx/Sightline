//! # telemetry
//!
//! Local SQLite (WAL) session logger, rolling axis baselines and the Diagnostic Recommender.
//!
//! [`Telemetry`] owns a worker thread that holds the single [`rusqlite::Connection`]; every
//! public method sends a command to it and waits for the reply. The API is deliberately
//! JSON-in / JSON-out for the query methods so `gdext_bridge` can forward strings untouched.
//!
//! | Module | Responsibility |
//! | --- | --- |
//! | [`model`] | Wire / storage shapes (`SessionInput`, `Shot`, `SessionRow`, responses) |
//! | [`store`] | Schema migrations, the worker loop and all SQL |
//! | [`recommend`] | Diagnostic Recommender (weakest-axis → drill mapping, onboarding picks) |

pub mod model;
pub mod recommend;
pub mod store;

pub use model::{
    AxisBaseline, AxisRank, BaselinesResponse, RecentResponse, RecommendResponse, Recommendation,
    SessionInput, SessionRow, ShotsResponse, Shot, AXES, AXIS_COUNT, RECOMMEND_WINDOW_DAYS,
};
pub use recommend::{drill_for_axis, drill_title, DRILL_TITLES};
pub use store::MIGRATIONS;

use std::sync::mpsc::{self, Sender};
use std::thread::JoinHandle;

/// Errors returned by the telemetry worker.
#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
pub enum TelemetryError {
    #[error("sqlite error: {0}")]
    Sqlite(String),
    #[error("json error: {0}")]
    Json(String),
    #[error("io error: {0}")]
    Io(String),
    #[error("telemetry database is closed")]
    Closed,
    #[error("invalid telemetry input: {0}")]
    Invalid(String),
    #[error("telemetry worker thread is gone")]
    ThreadGone,
}

/// Handle to the telemetry worker. Cheap to hold; all methods block only for the duration of one
/// local SQLite statement.
pub struct Telemetry {
    tx: Option<Sender<store::Cmd>>,
    join: Option<JoinHandle<()>>,
}

impl std::fmt::Debug for Telemetry {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Telemetry").field("open", &self.is_open()).finish()
    }
}

impl Telemetry {
    /// A closed handle (no worker thread). Call [`Telemetry::open`] to start one.
    pub fn new() -> Self {
        Self { tx: None, join: None }
    }

    /// Open (creating if needed) the SQLite database at `path` and run migrations. `":memory:"`
    /// opens a private in-memory database. Opening while already open closes the previous one.
    pub fn open(&mut self, path: impl AsRef<str>) -> Result<(), TelemetryError> {
        self.close();
        let (tx, join) = store::spawn(path.as_ref())?;
        self.tx = Some(tx);
        self.join = Some(join);
        Ok(())
    }

    /// Close the database: the worker checkpoints the WAL and exits. Safe to call repeatedly.
    pub fn close(&mut self) {
        if let Some(tx) = self.tx.take() {
            let _ = tx.send(store::Cmd::Shutdown);
        }
        if let Some(join) = self.join.take() {
            let _ = join.join();
        }
    }

    /// `true` while a worker thread is attached.
    pub fn is_open(&self) -> bool {
        self.tx.is_some()
    }

    fn call<T>(
        &self,
        make: impl FnOnce(mpsc::SyncSender<Result<T, TelemetryError>>) -> store::Cmd,
    ) -> Result<T, TelemetryError> {
        let tx = self.tx.as_ref().ok_or(TelemetryError::Closed)?;
        let (rtx, rrx) = mpsc::sync_channel::<Result<T, TelemetryError>>(1);
        tx.send(make(rtx)).map_err(|_| TelemetryError::Closed)?;
        rrx.recv().map_err(|_| TelemetryError::ThreadGone)?
    }

    /// Flush the WAL into the main database file.
    pub fn flush(&self) -> Result<(), TelemetryError> {
        self.call(|reply| store::Cmd::Flush { reply })
    }

    /// Log one session (and its optional `shots[]`) from a JSON object. Returns the new row id.
    pub fn log_session(&self, json: &str) -> Result<i64, TelemetryError> {
        let json = json.to_string();
        self.call(|reply| store::Cmd::LogSession { json, reply })
    }

    /// The `limit` most recent sessions as `{"sessions":[…]}`, newest first.
    pub fn query_recent(&self, limit: usize) -> Result<String, TelemetryError> {
        self.call(|reply| store::Cmd::QueryRecent { limit, reply })
    }

    /// Rolling per-axis averages over the last `days` days as `{"days","session_count","axes"}`.
    pub fn query_baselines(&self, days: u32) -> Result<String, TelemetryError> {
        self.call(|reply| store::Cmd::QueryBaselines { days, reply })
    }

    /// Weakest-3 drill recommendations from the last 7 days of sessions (or onboarding picks).
    pub fn recommend(&self) -> Result<String, TelemetryError> {
        self.call(|reply| store::Cmd::Recommend { reply })
    }

    /// Per-shot records of one session as `{"shots":[…]}`.
    pub fn query_session_shots(&self, session_id: i64) -> Result<String, TelemetryError> {
        self.call(|reply| store::Cmd::QueryShots { session_id, reply })
    }
}

impl Default for Telemetry {
    fn default() -> Self {
        Self::new()
    }
}

impl Drop for Telemetry {
    fn drop(&mut self) {
        self.close();
    }
}
