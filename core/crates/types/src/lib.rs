//! # serene-types: the Serene contracts
//!
//! **FROZEN after Wave 0.** Every crate builds against this one. A change here
//! goes in `CONTRACT-CHANGES.md` (what, why, who needs it) for the Join chat.
//!
//! - [`ids`], [`error`]: ids, times and the one error type.
//! - Models: [`catalog`], [`library`], [`playback`], [`streams`], [`plugin`],
//!   [`lyrics`], [`downloads`], [`local`], [`stats`], [`mixes`], [`sync`],
//!   [`secrets`], [`device`].
//! - [`traits`]: one trait per module. Each Wave 1 chat implements its traits
//!   in its own crate.
//! - [`fakes`]: an in-memory fake for every trait, returning realistic test
//!   data, so every chat can build and test against modules it doesn't own.
//!
//! Conventions (match `core/crates/library/migrations/0001_initial.sql`):
//! - Serene ids are UUIDv7 strings ([`SereneId`]).
//! - Times are unix milliseconds, UTC ([`UnixMs`]). Durations are `u64` ms.
//! - Plugin-facing types (`Provider*`, [`plugin`]) serialise in camelCase to
//!   match `plugin-sdk/types/serene-plugin.d.ts` exactly. Serene models
//!   serialise in snake_case.

pub mod catalog;
pub mod device;
pub mod downloads;
pub mod error;
pub mod fakes;
pub mod ids;
pub mod library;
pub mod local;
pub mod lyrics;
pub mod mixes;
pub mod playback;
pub mod plugin;
pub mod secrets;
pub mod stats;
pub mod streams;
pub mod sync;
pub mod traits;
pub mod util;

pub use catalog::*;
pub use device::*;
pub use downloads::*;
pub use error::*;
pub use ids::*;
pub use library::*;
pub use local::*;
pub use lyrics::*;
pub use mixes::*;
pub use playback::*;
pub use plugin::*;
pub use secrets::*;
pub use stats::*;
pub use streams::*;
pub use sync::*;

/// A boxed, sendable stream of events. Traits return this for live updates
/// (download progress, sync status, queue changes). Every call returns a new
/// independent subscriber; dropping it unsubscribes.
pub type EventStream<T> = futures::stream::BoxStream<'static, T>;

/// Version of the core, shown in the app and passed to plugins as `host.env.coreVersion`.
pub const CORE_VERSION: &str = env!("CARGO_PKG_VERSION");

/// Plugin SDK major version the core supports (`manifest.sdk`).
pub const PLUGIN_SDK_VERSION: u32 = 1;
