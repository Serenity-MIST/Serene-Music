//! A1 smoke test: one Rust string shown in the app.

/// Text the A1 screen shows, proving the Rust core is loaded.
#[flutter_rust_bridge::frb(sync)]
pub fn core_greeting() -> String {
    format!(
        "Hello from the Serene Rust core v{}",
        env!("CARGO_PKG_VERSION")
    )
}

/// Called once by Dart when the library loads.
#[flutter_rust_bridge::frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
}
