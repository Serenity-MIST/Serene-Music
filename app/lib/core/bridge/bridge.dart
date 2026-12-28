/// Glue between the app and the Rust core (flutter_rust_bridge v2).
///
/// The Rust library is `libserene_api.so`, built by
/// `scripts/build-android-core.ps1` into `android/app/src/main/jniLibs/`.
/// Dart bindings in `generated/` come from `flutter_rust_bridge_codegen generate`
/// (run in `app/`); never edit them by hand.
library;

import '../../diagnostics/core_calls.dart';
import 'generated/frb_generated.dart';

export 'generated/frb_generated.dart' show RustLib;
export 'generated/ai_api.dart';
export 'generated/bookmarks_api.dart';
export 'generated/catalog_api.dart';
export 'generated/changes_api.dart';
export 'generated/core_api.dart';
export 'generated/downloads_api.dart';
export 'generated/features_api.dart';
export 'generated/friendly_api.dart';
export 'generated/history_edit_api.dart';
export 'generated/history_import_api.dart';
export 'generated/home_extras_api.dart';
export 'generated/library_api.dart';
export 'generated/library_tools_api.dart';
export 'generated/lyrics_api.dart';
export 'generated/mixes_api.dart';
export 'generated/models.dart';
export 'generated/moments_api.dart';
export 'generated/player.dart';
export 'generated/playlist_import_api.dart';
export 'generated/playlist_tools_api.dart';
export 'generated/profile_api.dart';
export 'generated/search.dart';
export 'generated/secrets_api.dart';
export 'generated/remote_api.dart';
export 'generated/settings_api.dart';
export 'generated/share_api.dart';
export 'generated/sources_api.dart';
export 'generated/stats_api.dart';
export 'generated/sync_api.dart';
export 'generated/theme_api.dart';
export 'generated/versions_api.dart';
export 'generated/wrong_song_api.dart';
export 'generated/simple.dart';

/// Loads `libserene_api.so` (generated default stem `serene_api`) and runs the
/// Rust `init_app`. Call once before any other Rust call.
Future<void> initRustCore() async {
  if (RustLib.instance.initialized) return;
  await RustLib.init(handler: LoggedCoreHandler());
}
