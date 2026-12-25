/// Keeps the home-screen widgets and the quick settings tile up to date.
///
/// Writes the song, artist, play state, cover file and colours with the
/// home_widget plugin and asks Android to redraw the widgets, but only when
/// one of those values changes (not on every position tick). The buttons on
/// the widgets and the tile press media keys natively, so no engine is needed
/// for them. Add it by watching [homeWidgetSyncProvider] from the mini player.
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:home_widget/home_widget.dart';
import 'package:serene_music/core/bridge/bridge.dart' show ContextType, Track, pins;
import 'package:serene_music/core/images/cover_image.dart';
import 'package:serene_music/core/player/player_providers.dart';
import 'package:serene_music/design/design.dart';

import 'covers.dart' show lookFor;
import 'playing_backend.dart' show coverImageFor;

/// Where the values go. Replaced in tests.
abstract class HomeWidgetSink {
  Future<void> save(String key, Object? value);
  Future<void> refresh();

  /// Redraws only the pins widget (its file may have changed).
  Future<void> refreshPins();
}

class _PluginSink implements HomeWidgetSink {
  static const _pinsName = 'music.serene.serene_music.PinsWidget';
  static const _names = [
    'music.serene.serene_music.NowPlayingWidget',
    'music.serene.serene_music.ShortcutWidget',
    'music.serene.serene_music.PinsWidget',
  ];

  @override
  Future<void> save(String key, Object? value) => HomeWidget.saveWidgetData<dynamic>(key, value);

  @override
  Future<void> refreshPins() => HomeWidget.updateWidget(qualifiedAndroidName: _pinsName);

  @override
  Future<void> refresh() async {
    for (final n in _names) {
      await HomeWidget.updateWidget(qualifiedAndroidName: n);
    }
  }
}

/// Only Android has widgets. Tests turn it on.
final homeWidgetEnabledProvider = Provider<bool>((ref) => !kIsWeb && Platform.isAndroid);

final homeWidgetSinkProvider = Provider<HomeWidgetSink>((ref) => _PluginSink());

/// The local file for a cover URL (from the cover disk cache), or null.
final homeWidgetCoverFileProvider = Provider<Future<String?> Function(String url)>((ref) => (url) async {
      try {
        final u = url.trim();
        if (u.isEmpty || u.startsWith('cover://')) return null;
        if (u.startsWith('/') || u.startsWith('file:')) return u.startsWith('file:') ? Uri.parse(u).toFilePath() : u;
        final f = await coverCacheManager.getSingleFile(u).timeout(const Duration(seconds: 20));
        return f.path;
      } catch (_) {
        return null;
      }
    });

/// How many items are pinned in the Library.
final homeWidgetPinsCountProvider = Provider<Future<int> Function()>((ref) => () async => (await pins()).length);

/// Android widgets read ints as 32-bit, so colours go over as signed 32-bit ARGB.
int argbForWidget(Color c) => c.toARGB32().toSigned(32);

/// What the widgets show; two equal values mean no update is needed.
@immutable
class WidgetShot {
  const WidgetShot({this.trackId, this.title, this.artist, this.playing = false, this.cover, this.ctxTitle, this.ctxCover, this.ctxKind, this.ctxId});
  final String? trackId;
  final String? title;
  final String? artist;
  final bool playing;
  final String? cover;
  final String? ctxTitle;
  final String? ctxCover;

  /// The list to play again; null when it can only be carried on.
  final String? ctxKind;
  final String? ctxId;

  @override
  bool operator ==(Object other) =>
      other is WidgetShot &&
      other.trackId == trackId &&
      other.title == title &&
      other.artist == artist &&
      other.playing == playing &&
      other.cover == cover &&
      other.ctxTitle == ctxTitle &&
      other.ctxCover == ctxCover &&
      other.ctxKind == ctxKind &&
      other.ctxId == ctxId;
  @override
  int get hashCode => Object.hash(trackId, title, artist, playing, cover, ctxTitle, ctxCover, ctxKind, ctxId);
}

/// Watch this once (the mini player does). Pushes to the widgets when the
/// song, play state or context changes.
final homeWidgetSyncProvider = Provider<void>((ref) {
  if (!ref.watch(homeWidgetEnabledProvider)) return;
  final syncer = HomeWidgetSyncer(ref);
  // The pins file is written while the app is open: redraw the pins widget
  // when the app comes back and when it leaves (the usual way to see it).
  final observer = _PinsLifecycle(() => ref.read(homeWidgetSinkProvider).refreshPins());
  WidgetsBinding.instance.addObserver(observer);
  ref.onDispose(() => WidgetsBinding.instance.removeObserver(observer));
  ref.listen<WidgetShot>(
    playerSnapshotProvider.select((a) {
      final s = a.value;
      final t = s?.track;
      final list = s?.queue?.context;
      final again = switch (list?.contextType) {
        ContextType.album || ContextType.playlist || ContextType.artist || ContextType.liked || ContextType.mix => true,
        _ => false,
      };
      return WidgetShot(
        ctxKind: again ? list!.contextType.name : null,
        ctxId: again ? list!.contextId ?? '' : null,
        trackId: t?.id,
        title: t?.title,
        artist: t?.artistDisplay,
        playing: s?.playing ?? false,
        cover: t?.artworkUrl,
        ctxTitle: s?.queue?.context?.title,
        ctxCover: t?.artworkUrl,
      );
    }),
    (prev, next) => syncer.push(next, ref.read(playerSnapshotProvider).value?.track),
    fireImmediately: true,
  );
});

class HomeWidgetSyncer {
  HomeWidgetSyncer(this._ref);
  final Ref _ref;
  WidgetShot? _last;
  String? _lastCoverUrl;
  String? _coverPath;
  int _tint = argbForWidget(SereneColors.tint);
  int _accent = argbForWidget(SereneColors.amber);
  int _gen = 0;

  Future<void> push(WidgetShot shot, Track? t) async {
    if (shot == _last) return;
    final onlyPlayChanged = _last != null && _last!.trackId == shot.trackId && _last!.title == shot.title && _last!.cover == shot.cover;
    _last = shot;
    final gen = ++_gen;
    final sink = _ref.read(homeWidgetSinkProvider);
    try {
      // Cover file and colours only when the picture changes.
      if (!onlyPlayChanged || _lastCoverUrl != shot.cover) {
        _lastCoverUrl = shot.cover;
        final url = shot.cover;
        _coverPath = url == null ? null : await _ref.read(homeWidgetCoverFileProvider)(url);
        if (t != null) {
          final image = coverImageFor(t);
          if (image != null) {
            final c = await sereneCoverColors(image);
            _tint = argbForWidget(c.tint);
            _accent = argbForWidget(c.accent);
          } else {
            _tint = argbForWidget(lookFor(t).tint);
            _accent = argbForWidget(SereneColors.amber);
          }
        } else {
          _tint = argbForWidget(SereneColors.tint);
          _accent = argbForWidget(SereneColors.amber);
        }
        if (gen != _gen) return; // a newer song arrived meanwhile
      }
      await sink.save('np_title', shot.title);
      await sink.save('np_artist', shot.artist);
      await sink.save('np_playing', shot.playing);
      await sink.save('np_cover', _coverPath);
      await sink.save('np_tint', _tint);
      await sink.save('np_accent', _accent);
      if (shot.ctxTitle != null || shot.title != null) {
        await sink.save('ctx_title', shot.ctxTitle ?? shot.title);
        await sink.save('ctx_cover', _coverPath);
        await sink.save('ctx_kind', shot.ctxKind);
        await sink.save('ctx_id', shot.ctxId);
      }
      if (!onlyPlayChanged) {
        try {
          await sink.save('pins_count', await _ref.read(homeWidgetPinsCountProvider)());
        } catch (_) {
          // The core may not be ready; the widget keeps its last number.
        }
      }
      await sink.refresh();
    } catch (_) {
      // Widgets are an extra; never disturb playback.
    }
  }
}

/// Asks the pins widget to redraw when the app is resumed or put away.
class _PinsLifecycle with WidgetsBindingObserver {
  _PinsLifecycle(this._refresh);
  final Future<void> Function() _refresh;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed || state == AppLifecycleState.paused) {
      _refresh().catchError((_) {});
    }
  }
}

/// Call after `writePinsWidgetJson` so the widget shows the new list now.
Future<void> refreshPinsWidget(WidgetRef ref) => ref.read(homeWidgetSinkProvider).refreshPins();
