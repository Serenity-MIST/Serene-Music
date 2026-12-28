/// Says in the app log when the app was slow: drawing (from the engine's
/// own frame times), lists and pictures that took long to arrive. Also how smooth each page
/// was, once a minute while something moved, and each effect of a theme. Always on, so it
/// only adds up numbers. Never a song title or a link.
library;

import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'app_log.dart';

/// Which screen the person looks at, for the log: the page on top of everything, else
/// the page on top of the open tab.
abstract final class ScreenNow {
  static const tabs = ['Home', 'Search', 'Library', 'Profile'];
  static final List<String> _over = [];
  static final Map<int, List<String>> _pages = {};
  static int tab = 0;

  /// The PC's page; it has no tabs.
  static String? pc;

  static String get name => _over.lastOrNull ?? pc ?? _pages[tab]?.lastOrNull ?? tabs[tab];

  @visibleForTesting
  static void reset() {
    _over.clear();
    _pages.clear();
    tab = 0;
    pc = null;
  }
}

/// Keeps [ScreenNow]: one on the app's own navigator, one on each tab's ([tab]).
class ScreenWatch extends NavigatorObserver {
  ScreenWatch({this.tab});
  final int? tab;

  List<String> get _list => tab == null ? ScreenNow._over : ScreenNow._pages.putIfAbsent(tab!, () => []);

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    // The first is the shell, or the tab itself.
    if (previousRoute != null) _list.add(routeLogName(route));
  }

  void _gone(Route<dynamic> route) {
    final i = _list.lastIndexOf(routeLogName(route));
    if (i >= 0) _list.removeAt(i);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _gone(route);
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _gone(route);
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute != null) _gone(oldRoute);
    if (newRoute != null) _list.add(routeLogName(newRoute));
  }
}

class SlowWatch {
  SlowWatch({void Function(String line)? log, DateTime Function()? clock})
    : _log = log ?? ((l) => AppLog.line('slow', l)),
      _clock = clock ?? DateTime.now;

  /// The app's own.
  static SlowWatch instance = SlowWatch();

  final void Function(String line) _log;
  final DateTime Function() _clock;

  static const _quiet = Duration(seconds: 5); // at most one line of a kind this often
  static const _stretch = 60; // frames looked at together
  static const _late = Duration(milliseconds: 33);
  static const _frozen = Duration(milliseconds: 500);

  // --- drawing

  final List<FrameTiming> _frames = [];
  DateTime? _framesSaid;
  bool _scrolled = false;

  /// Something is being scrolled now.
  void scrolling() => _scrolled = true;

  static Duration _span(FrameTiming f) => f.buildDuration > f.rasterDuration ? f.buildDuration : f.rasterDuration;

  /// The engine's times of the frames just drawn.
  void frames(List<FrameTiming> timings) {
    _count(timings);
    for (final f in timings) {
      // A still screen draws nothing: what comes after a pause is a new stretch.
      if (_frames.isNotEmpty &&
          f.timestampInMicroseconds(FramePhase.buildStart) - _frames.last.timestampInMicroseconds(FramePhase.rasterFinish) > 1000000) {
        _look();
      }
      _frames.add(f);
      if (_frames.length >= _stretch || _span(f) >= _frozen) _look();
    }
  }

  // --- how smooth each page and each effect was

  final Map<String, Smoothness> _pages = {};
  DateTime? _pagesFrom;

  /// The last frames by the clock on the wall, for the effects.
  final List<(int, FrameTiming)> _recent = [];

  void _count(List<FrameTiming> timings) {
    final now = _clock();
    for (final f in timings) {
      (_pages[ScreenNow.name] ??= Smoothness()).add(f);
      _recent.add((f.timestampInMicroseconds(FramePhase.rasterFinishWallTime), f));
    }
    if (_recent.length > 900) _recent.removeRange(0, _recent.length - 900);
    _pagesFrom ??= now;
    if (now.difference(_pagesFrom!) >= const Duration(minutes: 1)) sayPages();
  }

  /// Also when the app goes out of sight.
  void sayPages() {
    for (final p in _pages.entries) {
      if (p.value.frames >= 20) _log('smoothness: ${p.key}, ${p.value}');
    }
    _pages.clear();
    _pagesFrom = null;
  }

  /// How the frames since [began] went, [seconds] long.
  Smoothness between(DateTime began, double seconds) {
    final from = began.microsecondsSinceEpoch, to = from + (seconds * 1e6).round() + 50000;
    final s = Smoothness();
    for (final (at, f) in _recent) {
      if (at >= from && at <= to) s.add(f);
    }
    return s;
  }

  void _look() {
    final late = _frames.where((f) => _span(f) > _late).length;
    final worst = _frames.reduce((a, b) => _span(b) > _span(a) ? b : a);
    final n = _frames.length;
    final scrolled = _scrolled;
    _frames.clear();
    _scrolled = false;
    // One freeze, or a third of the frames late; a stray late frame is nobody's business.
    if (_span(worst) < _frozen && (n < 15 || late * 3 < n)) return;
    final now = _clock();
    if (_framesSaid != null && now.difference(_framesSaid!) < _quiet) return;
    _framesSaid = now;
    _log(
      'slow: ${ScreenNow.name}, ${scrolled ? 'scrolling' : 'not scrolling'}, $late of $n frames over 33 ms, '
      'worst ${_span(worst).inMilliseconds} ms, build ${worst.buildDuration.inMilliseconds} / raster ${worst.rasterDuration.inMilliseconds}',
    );
  }

  // --- loading

  final _lists = _Loads('list');
  final _pictures = _Loads('picture');

  /// A page's list started loading; call the result when it arrived (or gave up).
  VoidCallback list() => _begin(_lists);

  /// The same for a cover.
  VoidCallback picture() => _begin(_pictures);

  VoidCallback _begin(_Loads kind) {
    final from = _clock();
    final screen = ScreenNow.name;
    kind.waiting++;
    var ended = false;
    return () {
      if (ended) return;
      ended = true;
      kind.waiting--;
      final now = _clock();
      final took = now.difference(from);
      if (took < const Duration(milliseconds: 500)) return;
      kind.slow++;
      if (took > kind.worst) kind.worst = took;
      if (kind.said != null && now.difference(kind.said!) < _quiet) return;
      kind.said = now;
      _log('slow ${kind.name}: $screen, ${kind.slow} took over 500 ms, worst ${kind.worst.inMilliseconds} ms, ${kind.waiting} still waiting');
      kind
        ..slow = 0
        ..worst = Duration.zero;
    };
  }
}

class Smoothness {
  int frames = 0, late17 = 0, late33 = 0;
  FrameTiming? worst;
  void add(FrameTiming f) {
    frames++;
    final took = SlowWatch._span(f);
    if (took > const Duration(milliseconds: 17)) late17++;
    if (took > SlowWatch._late) late33++;
    if (worst == null || took > SlowWatch._span(worst!)) worst = f;
  }

  @override
  String toString() => frames == 0
      ? 'no frames'
      : '$frames frames, $late17 over 17 ms, $late33 over 33 ms, worst ${SlowWatch._span(worst!).inMilliseconds} ms '
            '(build ${worst!.buildDuration.inMilliseconds} / raster ${worst!.rasterDuration.inMilliseconds})';
}

class _Loads {
  _Loads(this.name);
  final String name;
  int waiting = 0;
  int slow = 0;
  Duration worst = Duration.zero;
  DateTime? said;
}

/// Once per start: what the app has to draw with.
Future<void> logScreenAndProcessor() async {
  try {
    final view = PlatformDispatcher.instance.views.first;
    final size = view.physicalSize;
    AppLog.line(
      'app',
      'screen ${size.width.round()} x ${size.height.round()} at ${view.devicePixelRatio.toStringAsFixed(2)}, '
          '${view.display.refreshRate.round()} Hz, ${Platform.numberOfProcessors} processors, graphics ${await _graphics()}',
    );
  } catch (_) {}
}

Future<String> _graphics() async {
  for (final dir in const ['/vendor/lib64/egl', '/vendor/lib/egl']) {
    try {
      final names = [await for (final f in Directory(dir).list()) f.uri.pathSegments.last];
      if (names.isNotEmpty) return graphicsText(names);
    } catch (_) {}
  }
  return 'unknown';
}

/// The driver files' names, and whether they are ones that draw with the processor.
String graphicsText(List<String> names) {
  final soft = names.every((n) => RegExp('swiftshader|softpipe|llvmpipe|swrast|pixelflinger').hasMatch(n.toLowerCase()));
  final list = (names.toList()..sort()).take(4).join(' ');
  return '$list${soft ? ' (drawn by software)' : ''}';
}
