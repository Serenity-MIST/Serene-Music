# Serene patch of rquickjs-sys 0.15.0

Unmodified copy of `rquickjs-sys` 0.15.0 from crates.io, plus four binding files it doesn't ship:

| Added | Copied from | Why it is safe |
|---|---|---|
| `src/bindings/aarch64-linux-android.rs` | `aarch64-unknown-linux-gnu.rs` | Same LP64 layout; the bindings use no libc types (the aarch64 and x86_64 Linux files are byte-identical) |
| `src/bindings/x86_64-linux-android.rs` | `x86_64-unknown-linux-gnu.rs` | Same as above |
| `src/bindings/armv7-linux-androideabi.rs` | `armv7-unknown-linux-gnueabihf.rs` | Same ARM EABI (ILP32, 8-byte i64/f64 alignment) |
| `src/bindings/i686-linux-android.rs` | `i686-unknown-linux-gnu.rs` | Same ILP32 layout |

Every bindings file has compile-time size/alignment asserts, so a layout mismatch fails the build instead of misbehaving.

Used through `[patch.crates-io]` in `core/Cargo.toml`. Drop this folder when rquickjs ships Android bindings, or switch to the `bindgen` feature once libclang is available.
