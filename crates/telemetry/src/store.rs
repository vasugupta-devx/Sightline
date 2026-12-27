//! SQLite worker: one dedicated thread owns the [`rusqlite::Connection`]; callers talk to it
//! through a command channel so the render / simulation threads never block on disk I/O.

use crate::model::*;
use crate::recommend::recommend_from;
use crate::TelemetryError;
use rusqlite::{params, Connection};
use std::sync::mpsc::{self, Receiver, Sender, SyncSender};
use std::thread::JoinHandle;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

/// Schema migrations, applied in order and tracked with `PRAGMA user_version`.
pub const MIGRATIONS: &[&str] = &[
    // v1 — sessions, per-axis scores and per-shot records.
    r#"
CREATE TABLE IF NOT EXISTS schema_migrations (
    version            INTEGER PRIMARY KEY,
    applied_at_unix_ms INTEGER NOT NULL
);
INSERT OR IGNORE INTO schema_migrations(version, applied_at_unix_ms)
    VALUES (1, CAST(strftime('%s','now') AS INTEGER) * 1000);

CREATE TABLE IF NOT EXISTS sessions (
    id                           INTEGER PRIMARY KEY AUTOINCREMENT,
    drill_id                     TEXT    NOT NULL,
    drill_number                 INTEGER NOT NULL DEFAULT 0,
    title                        TEXT    NOT NULL DEFAULT '',
    preset                       TEXT    NOT NULL DEFAULT '',
    started_at_unix_ms           INTEGER NOT NULL,
    duration_ms                  INTEGER NOT NULL DEFAULT 0,
    score                        INTEGER NOT NULL DEFAULT 0,
    accuracy                     REAL    NOT NULL DEFAULT 0,
    ttk_ms                       REAL    NOT NULL DEFAULT 0,
    avg_reaction_ms              REAL    NOT NULL DEFAULT 0,
    overshoot_bias_deg           REAL    NOT NULL DEFAULT 0,
    counter_strafe_deadzone_pct  REAL    NOT NULL DEFAULT 0,
    recoil_reset_discipline_pct  REAL    NOT NULL DEFAULT 0,
    angle_clearing_score         REAL    NOT NULL DEFAULT 0,
    tap_cadence_rpm              REAL    NOT NULL DEFAULT 0,
    shots_fired                  INTEGER NOT NULL DEFAULT 0,
    shots_hit                    INTEGER NOT NULL DEFAULT 0,
    heads_hit                    INTEGER NOT NULL DEFAULT 0,
    kills                        INTEGER NOT NULL DEFAULT 0,
    best_combo                   INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS session_axes (
    session_id INTEGER NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
    axis       TEXT    NOT NULL,
    score      REAL    NOT NULL DEFAULT 0,
    PRIMARY KEY (session_id, axis)
);

CREATE TABLE IF NOT EXISTS shots (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    session_id  INTEGER NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
    shot_index  INTEGER NOT NULL DEFAULT 0,
    target_id   INTEGER NOT NULL DEFAULT 0,
    hit         INTEGER NOT NULL DEFAULT 0,
    headshot    INTEGER NOT NULL DEFAULT 0,
    reaction_ms REAL    NOT NULL DEFAULT 0,
    error_deg   REAL    NOT NULL DEFAULT 0,
    reset_ms    REAL    NOT NULL DEFAULT 0,
    distance_m  REAL    NOT NULL DEFAULT 0,
    moving      INTEGER NOT NULL DEFAULT 0,
    on_target   INTEGER NOT NULL DEFAULT 0
);

CREATE INDEX IF NOT EXISTS idx_sessions_started ON sessions(started_at_unix_ms DESC, id DESC);
CREATE INDEX IF NOT EXISTS idx_shots_session ON shots(session_id, shot_index, id);
"#,
    // v2 — per-shot overshoot / flick travel and the session's cm/360.
    r#"
INSERT OR IGNORE INTO schema_migrations(version, applied_at_unix_ms)
    VALUES (2, CAST(strftime('%s','now') AS INTEGER) * 1000);
ALTER TABLE shots ADD COLUMN overshoot_deg REAL NOT NULL DEFAULT 0;
ALTER TABLE shots ADD COLUMN flick_deg REAL NOT NULL DEFAULT 0;
ALTER TABLE sessions ADD COLUMN sens_cm360 REAL NOT NULL DEFAULT 0;
"#,
];

/// Commands sent to the worker thread.
pub(crate) enum Cmd {
    LogSession {
        json: String,
        reply: SyncSender<Result<i64, TelemetryError>>,
    },
    QueryRecent {
        limit: usize,
        reply: SyncSender<Result<String, TelemetryError>>,
    },
    QueryBaselines {
        days: u32,
        reply: SyncSender<Result<String, TelemetryError>>,
    },
    Recommend {
        reply: SyncSender<Result<String, TelemetryError>>,
    },
    QueryShots {
        session_id: i64,
        reply: SyncSender<Result<String, TelemetryError>>,
    },
    Flush {
        reply: SyncSender<Result<(), TelemetryError>>,
    },
    Shutdown,
}

/// Current wall-clock time in Unix milliseconds.
pub fn now_unix_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis().min(i64::MAX as u128) as i64)
        .unwrap_or(0)
}

fn sql_err(e: rusqlite::Error) -> TelemetryError {
    TelemetryError::Sqlite(e.to_string())
}

fn fin(v: f32) -> f64 {
    if v.is_finite() {
        f64::from(v)
    } else {
        0.0
    }
}

fn fin64(v: f64) -> f64 {
    if v.is_finite() && v >= 0.0 {
        v
    } else {
        0.0
    }
}

/// Open (creating if needed), configure and migrate a connection.
fn open_connection(path: &str) -> Result<Connection, TelemetryError> {
    if path.trim().is_empty() {
        return Err(TelemetryError::Invalid("database path is empty".into()));
    }
    let in_memory = path == ":memory:";
    let conn = if in_memory {
        Connection::open_in_memory().map_err(sql_err)?
    } else {
        let p = std::path::Path::new(path);
        if let Some(parent) = p.parent() {
            if !parent.as_os_str().is_empty() {
                std::fs::create_dir_all(parent)
                    .map_err(|e| TelemetryError::Io(format!("cannot create {}: {e}", parent.display())))?;
            }
        }
        Connection::open(p).map_err(sql_err)?
    };
    conn.busy_timeout(Duration::from_millis(2_000)).map_err(sql_err)?;
    conn.pragma_update(None, "foreign_keys", "ON").map_err(sql_err)?;
    if !in_memory {
        // WAL keeps the UI thread's reads from blocking the logger; :memory: cannot use it.
        let _ = conn.pragma_update(None, "journal_mode", "WAL");
    }
    conn.pragma_update(None, "synchronous", "NORMAL").map_err(sql_err)?;
    migrate(&conn)?;
    Ok(conn)
}

fn migrate(conn: &Connection) -> Result<(), TelemetryError> {
    let current: i64 = conn
        .query_row("PRAGMA user_version", [], |r| r.get(0))
        .map_err(sql_err)?;
    let mut version = current.max(0) as usize;
    if version > MIGRATIONS.len() {
        return Err(TelemetryError::Invalid(format!(
            "database schema version {version} is newer than this build supports ({})",
            MIGRATIONS.len()
        )));
    }
    while version < MIGRATIONS.len() {
        let sql = MIGRATIONS[version];
        let next = version + 1;
        conn.execute_batch(&format!(
            "BEGIN IMMEDIATE;\n{sql}\nPRAGMA user_version = {next};\nCOMMIT;"
        ))
        .map_err(sql_err)?;
        version = next;
    }
    Ok(())
}

// ------------------------------------------------------------------------------------ session I/O

fn log_session(conn: &mut Connection, json: &str) -> Result<i64, TelemetryError> {
    let input: SessionInput = serde_json::from_str(json).map_err(|e| TelemetryError::Json(e.to_string()))?;
    if input.drill_id.trim().is_empty() {
        return Err(TelemetryError::Invalid("drill_id is required".into()));
    }
    let started_at = if input.started_at_unix_ms > 0 {
        input.started_at_unix_ms
    } else {
        now_unix_ms()
    };
    let mut axis_scores = [0.0_f32; AXIS_COUNT];
    for (slot, v) in axis_scores.iter_mut().zip(input.axis_scores.iter()) {
        *slot = if v.is_finite() { v.clamp(0.0, 100.0) } else { 0.0 };
    }
    // Derive shot counters from the shot list when the caller left them at zero.
    let (mut shots_fired, mut shots_hit, mut heads_hit) = (input.shots_fired, input.shots_hit, input.heads_hit);
    if !input.shots.is_empty() {
        if shots_fired == 0 {
            shots_fired = input.shots.len() as u32;
        }
        if shots_hit == 0 {
            shots_hit = input.shots.iter().filter(|s| s.hit).count() as u32;
        }
        if heads_hit == 0 {
            heads_hit = input.shots.iter().filter(|s| s.headshot).count() as u32;
        }
    }

    let tx = conn.transaction().map_err(sql_err)?;
    tx.execute(
        "INSERT INTO sessions (
            drill_id, drill_number, title, preset, started_at_unix_ms, duration_ms, score, accuracy,
            ttk_ms, avg_reaction_ms, overshoot_bias_deg, counter_strafe_deadzone_pct,
            recoil_reset_discipline_pct, angle_clearing_score, tap_cadence_rpm,
            shots_fired, shots_hit, heads_hit, kills, best_combo, sens_cm360
        ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16, ?17, ?18, ?19, ?20, ?21)",
        params![
            input.drill_id,
            input.drill_number,
            input.title,
            input.preset,
            started_at,
            input.duration_ms,
            input.score,
            fin(input.accuracy),
            fin(input.ttk_ms),
            fin(input.avg_reaction_ms),
            fin(input.overshoot_bias_deg),
            fin(input.counter_strafe_deadzone_pct),
            fin(input.recoil_reset_discipline_pct),
            fin(input.angle_clearing_score),
            fin(input.tap_cadence_rpm),
            shots_fired,
            shots_hit,
            heads_hit,
            input.kills,
            input.best_combo,
            fin64(input.sens_cm360),
        ],
    )
    .map_err(sql_err)?;
    let session_id = tx.last_insert_rowid();
    {
        let mut stmt = tx
            .prepare("INSERT INTO session_axes (session_id, axis, score) VALUES (?1, ?2, ?3)")
            .map_err(sql_err)?;
        for (i, (key, _)) in AXES.iter().enumerate() {
            stmt.execute(params![session_id, key, fin(axis_scores[i])]).map_err(sql_err)?;
        }
    }
    if !input.shots.is_empty() {
        let mut stmt = tx
            .prepare(
                "INSERT INTO shots (
                    session_id, shot_index, target_id, hit, headshot, reaction_ms, error_deg,
                    reset_ms, distance_m, moving, on_target, overshoot_deg, flick_deg
                ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)",
            )
            .map_err(sql_err)?;
        for (n, s) in input.shots.iter().enumerate() {
            let index = if s.index == 0 && n > 0 { n as u32 } else { s.index };
            stmt.execute(params![
                session_id,
                index,
                s.target_id,
                s.hit as i32,
                s.headshot as i32,
                fin(s.reaction_ms),
                fin(s.error_deg),
                fin(s.reset_ms),
                fin(s.distance_m),
                s.moving as i32,
                s.on_target as i32,
                fin(s.overshoot_deg),
                fin(s.flick_deg),
            ])
            .map_err(sql_err)?;
        }
    }
    tx.commit().map_err(sql_err)?;
    Ok(session_id)
}

const SESSION_COLUMNS: &str = "id, drill_id, drill_number, title, preset, started_at_unix_ms, \
duration_ms, score, accuracy, ttk_ms, avg_reaction_ms, overshoot_bias_deg, \
counter_strafe_deadzone_pct, recoil_reset_discipline_pct, angle_clearing_score, \
tap_cadence_rpm, shots_fired, shots_hit, heads_hit, kills, best_combo, sens_cm360";

fn load_axes(conn: &Connection, session_id: i64) -> Result<Vec<f32>, TelemetryError> {
    let mut out = vec![0.0_f32; AXIS_COUNT];
    let mut stmt = conn
        .prepare("SELECT axis, score FROM session_axes WHERE session_id = ?1")
        .map_err(sql_err)?;
    let rows = stmt
        .query_map(params![session_id], |r| {
            let axis: String = r.get(0)?;
            let score: f64 = r.get(1)?;
            Ok((axis, score))
        })
        .map_err(sql_err)?;
    for row in rows {
        let (axis, score) = row.map_err(sql_err)?;
        if let Some(i) = AXES.iter().position(|(k, _)| *k == axis) {
            out[i] = score as f32;
        }
    }
    Ok(out)
}

fn query_recent(conn: &Connection, limit: usize) -> Result<String, TelemetryError> {
    let limit = limit.clamp(1, 500) as i64;
    let sql = format!(
        "SELECT {SESSION_COLUMNS} FROM sessions ORDER BY started_at_unix_ms DESC, id DESC LIMIT ?1"
    );
    let mut stmt = conn.prepare(&sql).map_err(sql_err)?;
    let rows = stmt
        .query_map(params![limit], |r| {
            Ok(SessionRow {
                id: r.get(0)?,
                drill_id: r.get(1)?,
                drill_number: r.get::<_, i64>(2)? as u32,
                title: r.get(3)?,
                preset: r.get(4)?,
                started_at_unix_ms: r.get(5)?,
                duration_ms: r.get::<_, i64>(6)? as u32,
                score: r.get::<_, i64>(7)? as u32,
                accuracy: r.get::<_, f64>(8)? as f32,
                ttk_ms: r.get::<_, f64>(9)? as f32,
                avg_reaction_ms: r.get::<_, f64>(10)? as f32,
                overshoot_bias_deg: r.get::<_, f64>(11)? as f32,
                counter_strafe_deadzone_pct: r.get::<_, f64>(12)? as f32,
                recoil_reset_discipline_pct: r.get::<_, f64>(13)? as f32,
                angle_clearing_score: r.get::<_, f64>(14)? as f32,
                tap_cadence_rpm: r.get::<_, f64>(15)? as f32,
                shots_fired: r.get::<_, i64>(16)? as u32,
                shots_hit: r.get::<_, i64>(17)? as u32,
                heads_hit: r.get::<_, i64>(18)? as u32,
                kills: r.get::<_, i64>(19)? as u32,
                best_combo: r.get::<_, i64>(20)? as u32,
                sens_cm360: r.get::<_, f64>(21)?,
                axis_scores: Vec::new(),
            })
        })
        .map_err(sql_err)?;
    let mut sessions = Vec::new();
    for row in rows {
        let mut s = row.map_err(sql_err)?;
        s.axis_scores = load_axes(conn, s.id)?;
        sessions.push(s);
    }
    serde_json::to_string(&RecentResponse { sessions }).map_err(|e| TelemetryError::Json(e.to_string()))
}

fn baselines(conn: &Connection, days: u32, now_ms: i64) -> Result<BaselinesResponse, TelemetryError> {
    let days = days.clamp(1, 3650);
    let window_ms = i64::from(days) * 86_400_000;
    let since = now_ms.saturating_sub(window_ms);
    let session_count: i64 = conn
        .query_row(
            "SELECT COUNT(*) FROM sessions WHERE started_at_unix_ms >= ?1",
            params![since],
            |r| r.get(0),
        )
        .map_err(sql_err)?;
    let mut stmt = conn
        .prepare(
            "SELECT sa.axis, AVG(sa.score), COUNT(*) FROM session_axes sa \
             JOIN sessions s ON s.id = sa.session_id \
             WHERE s.started_at_unix_ms >= ?1 GROUP BY sa.axis",
        )
        .map_err(sql_err)?;
    let rows = stmt
        .query_map(params![since], |r| {
            Ok((r.get::<_, String>(0)?, r.get::<_, f64>(1)?, r.get::<_, i64>(2)?))
        })
        .map_err(sql_err)?;
    let mut found: Vec<(String, f64, i64)> = Vec::new();
    for row in rows {
        found.push(row.map_err(sql_err)?);
    }
    let axes = AXES
        .iter()
        .map(|(key, label)| {
            let hit = found.iter().find(|(a, _, _)| a == key);
            AxisBaseline {
                axis: (*key).to_string(),
                label: (*label).to_string(),
                avg: hit.map(|(_, avg, _)| (*avg as f32).clamp(0.0, 100.0)).unwrap_or(0.0),
                samples: hit.map(|(_, _, n)| (*n).max(0) as u32).unwrap_or(0),
            }
        })
        .collect();
    Ok(BaselinesResponse {
        days,
        session_count: session_count.max(0) as u32,
        axes,
    })
}

fn query_baselines(conn: &Connection, days: u32) -> Result<String, TelemetryError> {
    let b = baselines(conn, days, now_unix_ms())?;
    serde_json::to_string(&b).map_err(|e| TelemetryError::Json(e.to_string()))
}

fn recommend(conn: &Connection) -> Result<String, TelemetryError> {
    let b = baselines(conn, RECOMMEND_WINDOW_DAYS, now_unix_ms())?;
    let out = recommend_from(&b);
    serde_json::to_string(&out).map_err(|e| TelemetryError::Json(e.to_string()))
}

fn query_shots(conn: &Connection, session_id: i64) -> Result<String, TelemetryError> {
    let mut stmt = conn
        .prepare(
            "SELECT shot_index, target_id, hit, headshot, reaction_ms, error_deg, reset_ms, \
             distance_m, moving, on_target, overshoot_deg, flick_deg FROM shots \
             WHERE session_id = ?1 ORDER BY shot_index ASC, id ASC",
        )
        .map_err(sql_err)?;
    let rows = stmt
        .query_map(params![session_id], |r| {
            Ok(Shot {
                index: r.get::<_, i64>(0)? as u32,
                target_id: r.get::<_, i64>(1)? as u32,
                hit: r.get::<_, i64>(2)? != 0,
                headshot: r.get::<_, i64>(3)? != 0,
                reaction_ms: r.get::<_, f64>(4)? as f32,
                error_deg: r.get::<_, f64>(5)? as f32,
                reset_ms: r.get::<_, f64>(6)? as f32,
                distance_m: r.get::<_, f64>(7)? as f32,
                moving: r.get::<_, i64>(8)? != 0,
                on_target: r.get::<_, i64>(9)? != 0,
                overshoot_deg: r.get::<_, f64>(10)? as f32,
                flick_deg: r.get::<_, f64>(11)? as f32,
            })
        })
        .map_err(sql_err)?;
    let mut shots = Vec::new();
    for row in rows {
        shots.push(row.map_err(sql_err)?);
    }
    serde_json::to_string(&ShotsResponse { shots }).map_err(|e| TelemetryError::Json(e.to_string()))
}

fn checkpoint(conn: &Connection) {
    let _ = conn.query_row("PRAGMA wal_checkpoint(TRUNCATE)", [], |_| Ok(()));
}

fn run_loop(conn: &mut Connection, rx: Receiver<Cmd>) {
    while let Ok(cmd) = rx.recv() {
        match cmd {
            Cmd::Shutdown => break,
            Cmd::LogSession { json, reply } => {
                let _ = reply.send(log_session(conn, &json));
            }
            Cmd::QueryRecent { limit, reply } => {
                let _ = reply.send(query_recent(conn, limit));
            }
            Cmd::QueryBaselines { days, reply } => {
                let _ = reply.send(query_baselines(conn, days));
            }
            Cmd::Recommend { reply } => {
                let _ = reply.send(recommend(conn));
            }
            Cmd::QueryShots { session_id, reply } => {
                let _ = reply.send(query_shots(conn, session_id));
            }
            Cmd::Flush { reply } => {
                checkpoint(conn);
                let _ = reply.send(Ok(()));
            }
        }
    }
    checkpoint(conn);
}

/// Spawn the worker thread for `path` and wait until the connection is open and migrated.
pub(crate) fn spawn(path: &str) -> Result<(Sender<Cmd>, JoinHandle<()>), TelemetryError> {
    let (tx, rx) = mpsc::channel::<Cmd>();
    let (ready_tx, ready_rx) = mpsc::sync_channel::<Result<(), TelemetryError>>(1);
    let path_owned = path.to_string();
    let handle = std::thread::Builder::new()
        .name("otl-telemetry".to_string())
        .spawn(move || match open_connection(&path_owned) {
            Ok(mut conn) => {
                let _ = ready_tx.send(Ok(()));
                run_loop(&mut conn, rx);
            }
            Err(e) => {
                let _ = ready_tx.send(Err(e));
            }
        })
        .map_err(|e| TelemetryError::Io(format!("failed to spawn telemetry worker: {e}")))?;
    match ready_rx.recv() {
        Ok(Ok(())) => Ok((tx, handle)),
        Ok(Err(e)) => {
            let _ = handle.join();
            Err(e)
        }
        Err(_) => {
            let _ = handle.join();
            Err(TelemetryError::ThreadGone)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn migrations_set_user_version_and_are_idempotent() {
        let conn = Connection::open_in_memory().unwrap();
        conn.pragma_update(None, "foreign_keys", "ON").unwrap();
        migrate(&conn).unwrap();
        let v: i64 = conn.query_row("PRAGMA user_version", [], |r| r.get(0)).unwrap();
        assert_eq!(v as usize, MIGRATIONS.len());
        migrate(&conn).unwrap();
        let v2: i64 = conn.query_row("PRAGMA user_version", [], |r| r.get(0)).unwrap();
        assert_eq!(v, v2);
        let applied: i64 = conn.query_row("SELECT COUNT(*) FROM schema_migrations", [], |r| r.get(0)).unwrap();
        assert_eq!(applied as usize, MIGRATIONS.len());
        assert_eq!(MIGRATIONS.len(), 2);
        // v2 columns exist on a fresh database.
        conn.query_row("SELECT overshoot_deg, flick_deg FROM shots LIMIT 1", [], |r| Ok((r.get::<_, f64>(0)?, r.get::<_, f64>(1)?))).ok();
        conn.query_row("SELECT sens_cm360 FROM sessions LIMIT 1", [], |r| r.get::<_, f64>(0)).ok();
    }

    #[test]
    fn v1_database_upgrades_to_v2_with_defaults() {
        // Build a v1 database by hand, then run migrate() over it.
        let conn = Connection::open_in_memory().unwrap();
        conn.pragma_update(None, "foreign_keys", "ON").unwrap();
        conn.execute_batch(MIGRATIONS[0]).unwrap();
        conn.pragma_update(None, "user_version", 1).unwrap();
        conn.execute(
            "INSERT INTO sessions (drill_id, started_at_unix_ms) VALUES ('01_static_grid_acquisition', 1000)",
            [],
        )
        .unwrap();
        conn.execute("INSERT INTO shots (session_id, shot_index) VALUES (1, 0)", []).unwrap();
        migrate(&conn).unwrap();
        let v: i64 = conn.query_row("PRAGMA user_version", [], |r| r.get(0)).unwrap();
        assert_eq!(v, 2);
        let (o, f): (f64, f64) = conn.query_row("SELECT overshoot_deg, flick_deg FROM shots WHERE id = 1", [], |r| Ok((r.get(0)?, r.get(1)?))).unwrap();
        assert_eq!((o, f), (0.0, 0.0));
        let s: f64 = conn.query_row("SELECT sens_cm360 FROM sessions WHERE id = 1", [], |r| r.get(0)).unwrap();
        assert_eq!(s, 0.0);
    }

    #[test]
    fn v2_fields_round_trip_through_store() {
        let mut conn = Connection::open_in_memory().unwrap();
        conn.pragma_update(None, "foreign_keys", "ON").unwrap();
        migrate(&conn).unwrap();
        let json = r#"{
            "drill_id": "21_long_range_tap_reset", "drill_number": 21, "title": "Long-Range Tap Reset",
            "started_at_unix_ms": 5000, "score": 900, "accuracy": 75.0, "sens_cm360": 41.5636,
            "shots": [
                {"index": 0, "target_id": 3, "hit": true, "headshot": true, "reaction_ms": 310.0, "error_deg": 0.2, "reset_ms": 180.0, "distance_m": 24.0, "moving": false, "on_target": false, "overshoot_deg": 0.8, "flick_deg": 2.4},
                {"index": 1, "hit": false, "error_deg": 1.5, "overshoot_deg": -0.4, "flick_deg": 16.0}
            ]
        }"#;
        let id = log_session(&mut conn, json).unwrap();
        let recent: serde_json::Value = serde_json::from_str(&query_recent(&conn, 5).unwrap()).unwrap();
        let row = &recent["sessions"][0];
        assert_eq!(row["id"], id);
        assert!((row["sens_cm360"].as_f64().unwrap() - 41.5636).abs() < 1e-9);
        assert_eq!(row["shots_fired"], 2);
        assert_eq!(row["shots_hit"], 1);
        let shots: serde_json::Value = serde_json::from_str(&query_shots(&conn, id).unwrap()).unwrap();
        assert_eq!(shots["shots"][0]["overshoot_deg"], 0.8);
        assert_eq!(shots["shots"][0]["flick_deg"], 2.4);
        assert_eq!(shots["shots"][1]["hit"], false);
        assert_eq!(shots["shots"][1]["overshoot_deg"], -0.4);
        assert_eq!(shots["shots"][1]["flick_deg"], 16.0);
        assert_eq!(shots["shots"][1]["target_id"], 0);
        // Legacy payloads (no v2 fields) still log as zero.
        let legacy = r#"{"drill_id":"01_static_grid_acquisition","started_at_unix_ms":6000,"shots":[{"hit":true,"reaction_ms":300.0}]}"#;
        let id2 = log_session(&mut conn, legacy).unwrap();
        let recent2: serde_json::Value = serde_json::from_str(&query_recent(&conn, 5).unwrap()).unwrap();
        let row2 = recent2["sessions"].as_array().unwrap().iter().find(|r| r["id"] == id2).unwrap();
        assert_eq!(row2["sens_cm360"], 0.0);
        let shots2: serde_json::Value = serde_json::from_str(&query_shots(&conn, id2).unwrap()).unwrap();
        assert_eq!(shots2["shots"][0]["overshoot_deg"], 0.0);
        assert_eq!(shots2["shots"][0]["flick_deg"], 0.0);
        // Negative sens is stored as 0 (fin64).
        let bad = r#"{"drill_id":"x","started_at_unix_ms":7000,"sens_cm360":-5.0}"#;
        let id3 = log_session(&mut conn, bad).unwrap();
        let recent3: serde_json::Value = serde_json::from_str(&query_recent(&conn, 5).unwrap()).unwrap();
        let row3 = recent3["sessions"].as_array().unwrap().iter().find(|r| r["id"] == id3).unwrap();
        assert_eq!(row3["sens_cm360"], 0.0);
    }

    #[test]
    fn baselines_window_excludes_old_sessions() {
        let mut conn = Connection::open_in_memory().unwrap();
        conn.pragma_update(None, "foreign_keys", "ON").unwrap();
        migrate(&conn).unwrap();
        let now = 1_800_000_000_000i64;
        let day = 86_400_000i64;
        let mk = |started: i64, acc: f32| {
            format!(
                r#"{{"drill_id":"01_static_grid_acquisition","title":"Static Grid Acquisition","started_at_unix_ms":{started},"score":100,"axis_scores":[{acc},0,0,0,0,0,0,0,0,0]}}"#
            )
        };
        log_session(&mut conn, &mk(now - 30 * day, 10.0)).unwrap();
        log_session(&mut conn, &mk(now - 2 * day, 60.0)).unwrap();
        log_session(&mut conn, &mk(now - day, 80.0)).unwrap();
        let b = baselines(&conn, 7, now).unwrap();
        assert_eq!(b.session_count, 2);
        assert_eq!(b.days, 7);
        assert_eq!(b.axes.len(), AXIS_COUNT);
        assert_eq!(b.axes[0].axis, "accuracy");
        assert!((b.axes[0].avg - 70.0).abs() < 1e-4, "{}", b.axes[0].avg);
        assert_eq!(b.axes[0].samples, 2);
        // log_session writes a zero row for every axis, so unsampled axes still count sessions.
        assert_eq!(b.axes[1].samples, 2);
        assert_eq!(b.axes[1].avg, 0.0);
        assert_eq!(b.axes[9].axis, "movement");
    }
}
