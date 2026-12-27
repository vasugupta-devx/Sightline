//! Godot 4 bridge (GDExtension) for Open Tactical Lab.
//!
//! The crate is split into two layers:
//!
//! * **Pure-Rust cores** ([`contract`], [`runner_core`], [`cal_core`]) — always compiled, no
//!   `godot` types, fully unit-tested with `cargo test -p gdext_bridge --no-default-features`.
//!   They own every payload shape pinned in `docs/bridge_layout.md`.
//! * **Thin gdext node classes** (`classes`, behind the default `godot` feature) — translate
//!   GDScript calls into core calls and emit signals. No game logic lives there.
//!
//! The public manifest in `godot/bridge_api.txt` is generated from [`contract`] and asserted
//! against the checked-in file by a unit test, so the Rust methods and the GDScript callers can
//! never drift apart silently.

pub mod cal_core;
pub mod contract;
pub mod runner_core;
pub mod telemetry_core;

#[cfg(feature = "godot")]
mod classes;

#[cfg(feature = "godot")]
use godot::prelude::*;

/// GDExtension entry type. The `.gdextension` file must name the entry symbol
/// `otl_bridge_init` (see `godot/gdext_bridge.gdextension`).
#[cfg(feature = "godot")]
struct OtlBridge;

#[cfg(feature = "godot")]
#[gdextension(entry_symbol = otl_bridge_init)]
unsafe impl ExtensionLibrary for OtlBridge {}
