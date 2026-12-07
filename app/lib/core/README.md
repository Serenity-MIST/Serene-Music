# core

Bridge bindings, Riverpod state, the `media_kit` player and media controls. Build step B1.

- `bridge/` — flutter_rust_bridge glue; `bridge.dart` exports every generated api file.
- `start_core.dart` — `startSereneCore()`: calls the core's `initCore` with this phone's folders and locale.
- `player/` — `SerenePlayer` (media_kit, gapless preload from `Preload` events, reports to the core, normalisation/mono/balance, sleep fade, alarm fade-in), `SereneAudioHandler` (lock screen, notification, headset buttons), `startPlayerCore()`.
- `state/` — Riverpod providers: queue actions, audio settings, sleep timer, private session, network/charging reporting, `runStartup()`.
- `alarm/`, `device/` — Dart side of the Android channels `music.serene/alarm` and `music.serene/device` (Kotlin in `android/`).
- `debug/` — the player test screen and generated test tones (the fake api's stream links don't exist).

Start-up order (see `lib/main.dart`): `initRustCore()` → `startSereneCore()` → `startPlayerCore()` → `runStartup()`.

The wake-up alarm needs "full-screen notifications" allowed on Android 14+ to open over the lock screen; the test screen shows a button to that setting.
