//! Serene core: `plugin-host` module. See README.md and core/CONTRACTS.md.
//! The trait this crate implements lives in `serene_types::traits`.
//!
//! [`QuickJsRuntime`] runs plugins (`plugin.js` ES modules) in QuickJS
//! sandboxes. Each loaded plugin has its own worker thread, JS runtime and
//! memory/time limits; the only way out of the sandbox is the `host` global.

mod client;
mod config;
mod engine;
mod fetch;
mod limiter;
mod logs;
mod runtime;
mod shared;
mod theme_box;

pub use client::{WARM_UP_TIMEOUT, WarmUpReport, warm_up, warm_up_with};
pub use config::HostConfig;
pub use runtime::QuickJsRuntime;
pub use theme_box::{ThemeBox, ThemeBoxError, ThemeFrame};
