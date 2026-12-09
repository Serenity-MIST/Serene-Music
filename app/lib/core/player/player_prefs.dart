/// The player's own switches, kept as device settings (never synced) so the
/// Settings screen and the player agree. Read with [PlayerPrefs.load]; the
/// player reloads them on every new song and when the app resumes, and
/// Settings can call `sereneAudioHandler`/player `reloadPrefs()` right away.
///
/// Keys (values are JSON text; `true`/`"true"` and `300`/`"300"` both work):
/// - `resume_on_connect` (default false): play again when headphones or a
///   Bluetooth speaker connect, if we paused because they were removed.
/// - `pause_on_call` (default true): pause for phone calls and other apps.
/// - `pause_on_volume_zero` (default false): pause when the app volume is 0.
/// - `duck_on_notification` (default true): lower the volume for a ping.
/// - `skip_silence` (default false): trim silence at the start of a song.
/// - `fade_ms` (default 0; 0/150/300/500): volume ramp on play and pause.
/// - `notif_like_button` (default true): heart in the media notification.
/// - `lockscreen_cover_blur` (default false): blurred cover on the lock screen.
library;

import 'dart:convert';

import '../bridge/bridge.dart' as api;

class PlayerPrefs {
  const PlayerPrefs({
    this.resumeOnConnect = false,
    this.pauseOnCall = true,
    this.pauseOnVolumeZero = false,
    this.duckOnNotification = true,
    this.skipSilence = false,
    this.fadeMs = 0,
    this.notifLikeButton = true,
    this.lockscreenCoverBlur = false,
  });

  final bool resumeOnConnect;
  final bool pauseOnCall;
  final bool pauseOnVolumeZero;
  final bool duckOnNotification;
  final bool skipSilence;
  final int fadeMs;
  final bool notifLikeButton;
  final bool lockscreenCoverBlur;

  @override
  bool operator ==(Object other) =>
      other is PlayerPrefs &&
      other.resumeOnConnect == resumeOnConnect &&
      other.pauseOnCall == pauseOnCall &&
      other.pauseOnVolumeZero == pauseOnVolumeZero &&
      other.duckOnNotification == duckOnNotification &&
      other.skipSilence == skipSilence &&
      other.fadeMs == fadeMs &&
      other.notifLikeButton == notifLikeButton &&
      other.lockscreenCoverBlur == lockscreenCoverBlur;

  @override
  int get hashCode => Object.hash(resumeOnConnect, pauseOnCall, pauseOnVolumeZero, duckOnNotification, skipSilence, fadeMs, notifLikeButton, lockscreenCoverBlur);

  /// Builds the prefs from raw setting values (JSON text or null).
  factory PlayerPrefs.fromRaw(String? Function(String key) raw) {
    bool b(String key, bool fallback) => parseBoolSetting(raw(key), fallback);
    return PlayerPrefs(
      resumeOnConnect: b('resume_on_connect', false),
      pauseOnCall: b('pause_on_call', true),
      pauseOnVolumeZero: b('pause_on_volume_zero', false),
      duckOnNotification: b('duck_on_notification', true),
      skipSilence: b('skip_silence', false),
      fadeMs: parseFadeMs(raw('fade_ms')),
      notifLikeButton: b('notif_like_button', true),
      lockscreenCoverBlur: b('lockscreen_cover_blur', false),
    );
  }

  static const _keys = [
    'resume_on_connect',
    'pause_on_call',
    'pause_on_volume_zero',
    'duck_on_notification',
    'skip_silence',
    'fade_ms',
    'notif_like_button',
    'lockscreen_cover_blur',
  ];

  /// Reads every switch from the core. Never throws: a failure gives defaults.
  /// The eight reads run at the same time. [read] is for tests.
  static Future<PlayerPrefs> load({
    Future<String?> Function(String key)? read,
  }) async {
    final reader = read ?? (k) => api.getDeviceSetting(key: k);
    final results = await Future.wait<String?>([
      for (final k in _keys)
        Future<String?>(() => reader(k)).catchError((Object _) => null),
    ]);
    final values = <String, String?>{
      for (var i = 0; i < _keys.length; i++) _keys[i]: results[i],
    };
    return PlayerPrefs.fromRaw((k) => values[k]);
  }
}

/// `true`, `"true"`, `1` -> true; `false`, `"false"`, `0` -> false;
/// anything else (or null) -> [fallback].
bool parseBoolSetting(String? raw, bool fallback) {
  if (raw == null) return fallback;
  Object? v;
  try {
    v = jsonDecode(raw);
  } catch (_) {
    v = raw;
  }
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) {
    switch (v.trim().toLowerCase()) {
      case 'true':
      case 'yes':
      case 'on':
      case '1':
        return true;
      case 'false':
      case 'no':
      case 'off':
      case '0':
        return false;
    }
  }
  return fallback;
}

/// Fade length for the `fade_ms` setting: one of 0, 150, 300, 500 (the
/// nearest allowed value for anything else; 0 when unset).
int parseFadeMs(String? raw) {
  if (raw == null) return 0;
  Object? v;
  try {
    v = jsonDecode(raw);
  } catch (_) {
    v = raw;
  }
  final n = v is num ? v.toInt() : int.tryParse('$v'.trim());
  if (n == null || n <= 0) return 0;
  const allowed = [0, 150, 300, 500];
  return allowed.reduce((a, b) => (a - n).abs() <= (b - n).abs() ? a : b);
}

/// Should a device change start playback again? Only when switched on, we
/// paused because the audio route went away, and something is still loaded.
bool shouldResumeOnConnect({
  required bool enabled,
  required bool pausedByDisconnect,
  required bool playing,
  required bool hasTrack,
}) => enabled && pausedByDisconnect && !playing && hasTrack;

/// What a prefs change means for the notification and the lock screen.
class NotificationPrefsDelta {
  const NotificationPrefsDelta({required this.likeButtonChanged, required this.coverBlurChanged});

  /// The heart in the notification was switched on or off: publish the
  /// controls again.
  final bool likeButtonChanged;

  /// The lock-screen blur was switched: load the current cover again.
  final bool coverBlurChanged;

  bool get any => likeButtonChanged || coverBlurChanged;
}

NotificationPrefsDelta notificationPrefsDelta(PlayerPrefs before, PlayerPrefs after) =>
    NotificationPrefsDelta(
      likeButtonChanged: before.notifLikeButton != after.notifLikeButton,
      coverBlurChanged: before.lockscreenCoverBlur != after.lockscreenCoverBlur,
    );
