/// Closes a player (libmpv) when the app's Dart side ends without closing it.
///
/// Android can end the Dart side and start it again in the same process
/// (Serene swiped away, then opened again). A player left behind calls back
/// into code that is gone, and that kills the whole app. The native part is
/// `core/crates/api/src/mpv_guard.rs`.
library;

import 'dart:ffi';

import 'package:media_kit/media_kit.dart' as mk;

typedef _GuardC = Pointer<Void> Function(Pointer<Void>, Pointer<Void>, Pointer<Void>);
typedef _ForgetC = Void Function(Pointer<Void>);
typedef _Forget = void Function(Pointer<Void>);

/// The Rust core's and libmpv's functions.
class MpvGuardLib {
  MpvGuardLib(DynamicLibrary core, DynamicLibrary mpv)
    : _guard = core.lookupFunction<_GuardC, _GuardC>('serene_mpv_guard'),
      _forget = core.lookupFunction<_ForgetC, _Forget>('serene_mpv_forget'),
      _onEnd = NativeFinalizer(core.lookup('serene_mpv_close')),
      _setWakeup = mpv.lookup('mpv_set_wakeup_callback'),
      _destroy = mpv.lookup('mpv_terminate_destroy');

  final _GuardC _guard;
  final _Forget _forget;
  final NativeFinalizer _onEnd;
  final Pointer<Void> _setWakeup;
  final Pointer<Void> _destroy;
}

class MpvGuard implements Finalizable {
  MpvGuard._();

  static MpvGuardLib? _lib;
  Pointer<Void>? _token;

  /// The guards of the open players. Held here on purpose: a guard nobody
  /// holds would close its player in the middle of a song.
  static final Map<mk.Player, MpvGuard> _open = {};

  /// Players opened from now on are guarded. Not for debug builds: there
  /// media_kit closes left-over players itself.
  static void use(MpvGuardLib lib) => _lib = lib;

  static Future<void> watch(mk.Player player) async {
    final lib = _lib;
    final native = player.platform;
    if (lib == null || native is! mk.NativePlayer) return;
    final g = _open[player] = MpvGuard._();
    final handle = await native.handle;
    // Closed while it was still starting.
    if (!identical(_open[player], g)) return;
    final token = g._token = lib._guard(Pointer.fromAddress(handle), lib._setWakeup, lib._destroy);
    lib._onEnd.attach(g, token, detach: g);
  }

  /// Closes [player] the normal way.
  static Future<void> close(mk.Player player) async {
    try {
      await player.dispose();
    } finally {
      final g = _open.remove(player);
      final token = g?._token;
      if (g != null && token != null) {
        _lib?._onEnd.detach(g);
        _lib?._forget(token);
      }
    }
  }
}
