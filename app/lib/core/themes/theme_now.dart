/// The theme that is on, with its pictures and letters read. Without one the app looks as it always does.
library;

export 'theme_choice.dart';

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../design/theme/code.dart';
import '../../design/theme/effects.dart';
import '../../design/theme/opening.dart';
import '../../design/theme/skin.dart';
import '../../diagnostics/app_log.dart';
import '../../diagnostics/slow_watch.dart';
import '../desktop/desktop.dart';
import 'theme_choice.dart';
import 'theme_package.dart';
import 'theme_shop.dart';

class ThemeNow with WidgetsBindingObserver {
  ThemeNow._();
  static final instance = ThemeNow._();

  final choice = ValueNotifier(const ThemeChoice());

  /// The theme itself; null while there is none.
  final theme = ValueNotifier<KeptTheme?>(null);
  int _turn = 0;
  String? _fontsOf;
  bool _watching = false;

  bool get light => switch (choice.value.daylight) {
    ThemeDaylight.dark => false,
    ThemeDaylight.light => true,
    ThemeDaylight.device => WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.light,
  };

  ThemeSide? get side => theme.value?.package.side(light: light);

  double _sizeOf(ThemeCue cue) => choice.value.sizeOf(ThemeMove.of(cue)).scale;

  /// Whether [part] is on, and what it hangs under.
  bool has(ThemePart part) {
    if (theme.value == null) return false;
    for (ThemePart? p = part; p != null; p = p.under) {
      if (choice.value.off.contains(p)) return false;
    }
    return true;
  }

  File? art(ThemeArt a) {
    final path = side?.art[a];
    if (path == null || a == ThemeArt.ring && !has(ThemePart.ring)) return null;
    if ((a == ThemeArt.heroFront || a == ThemeArt.panel) && !has(ThemePart.pictures)) return null;
    return theme.value!.file(path);
  }

  File? get scene {
    final path = side?.scene;
    return path == null || !has(ThemePart.pictures) ? null : theme.value!.file(path);
  }

  /// Puts [to] on. The pictures are read first, so nothing shows half dressed. Gives back
  /// what is on now: the app's own look when the theme is gone or cannot be read.
  Future<ThemeChoice> wear(ThemeChoice to, ThemeShop shop, {KeptTheme? kept}) async {
    if (!_watching) {
      _watching = true;
      WidgetsBinding.instance.addObserver(this);
      ThemeEffects.instance.onPlayed = _played;
    }
    _shop = shop;
    final turn = ++_turn;
    final t = to.key == null ? null : kept ?? await shop.kept(to.key!);
    if (t != null) await _letters(t);
    if (turn != _turn) return choice.value;
    if (theme.value?.key != t?.key) ThemeOpening.now = null;
    if (t != null && theme.value?.key == t.key && theme.value?.package.version != t.package.version) {
      PaintingBinding.instance.imageCache.clear();
      svg.cache.clear();
    }
    choice.value = to.key != null && t == null ? to.none : to;
    theme.value = t;
    await _dress(turn);
    return choice.value;
  }

  Future<void> _letters(KeptTheme t) async {
    final of = '${t.key} ${t.package.version}';
    if (_fontsOf == of) return;
    _fontsOf = of;
    for (final f in t.package.fonts.entries) {
      try {
        final bytes = await t.file(f.value).readAsBytes();
        await (FontLoader(ThemePackage.familyFor(t.package.id, f.key))..addFont(Future.value(ByteData.sublistView(bytes)))).load();
      } catch (_) {/* the app's own letters do */}
    }
  }

  /// An effect is over: how smooth it was goes in the log, and the next draws less if this
  /// one was too much. The engine tells about its frames up to a second later.
  void _played(String names, DateTime began, double seconds, int pieces) => Timer(const Duration(milliseconds: 1300), () {
    final fx = ThemeEffects.instance, s = SlowWatch.instance.between(began, seconds), room = fx.room;
    fx.measured(frames: s.frames, late: s.late33);
    if (names == 'move' && s.late33 == 0) return;
    AppLog.line('slow', 'effect: $names on ${ScreenNow.name}, ${seconds.toStringAsFixed(1)} s, $s, $pieces pieces at most, drawn at ${(room * 100).round()}%${fx.room == room ? '' : ', from now ${(fx.room * 100).round()}%'}');
  });

  Future<void> _dress(int turn) async {
    final took = Stopwatch()..start();
    final s = side, t = theme.value, fx = ThemeEffects.instance;
    final sprites = s == null || t == null ? const <String, ui.Image>{} : await _sprites(t, s);
    if (turn != _turn) return;
    fx
      ..side = s
      ..sprites = sprites
      ..films = const {}
      ..code = null
      ..allowed = ((cue) => has(ThemePart.of(cue)) && _sizeOf(cue) > 0)
      ..sizeOf = _sizeOf;
    _statusBar(s);
    Skin.current.value = s == null ? null : (has(ThemePart.letters) ? s.skin : s.skin.plainLetters);
    if (s != null && t != null) {
      AppLog.line('theme', 'on: ${t.package.name} ${t.package.version} from ${t.key}, ${s.skin.light ? 'light' : 'dark'}, ${sprites.length} of ${s.sprites.length} pictures in ${took.elapsedMilliseconds} ms, ${s.films.length} films, ${t.package.code == null ? 'no code' : 'with code'}, turned off: ${choice.value.off.isEmpty ? 'nothing' : choice.value.off.map((p) => p.name).join(', ')}, sizes: ${choice.value.sizes.isEmpty ? 'as made' : choice.value.sizes.entries.map((e) => '${e.key.name} ${e.value.name}').join(', ')}');
      unawaited(WidgetsBinding.instance.endOfFrame.then((_) async {
        final w = Stopwatch()..start();
        if (turn == _turn && has(ThemePart.effects)) await ThemeEffects.instance.warm();
        AppLog.line('theme', 'effects made ready in ${w.elapsedMilliseconds} ms');
      }));
    } else if (_wasOn) {
      AppLog.line('theme', 'off: the app looks as it always does');
    }
    _wasOn = s != null;
    if (s != null && t != null) unawaited(_code(t, s, turn));
    if (s != null && t != null && s.films.isNotEmpty && has(ThemePart.effects)) unawaited(_films(t, s, turn));
  }

  bool _wasOn = false;
  static bool _barSet = false;

  /// The clock and battery at the top of a phone have to show on a light theme too.
  static void _statusBar(ThemeSide? s) {
    if (s == null && !_barSet || !Platform.isAndroid) return;
    _barSet = true;
    SystemChrome.setSystemUIOverlayStyle((s?.skin.light ?? false ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light).copyWith(systemNavigationBarColor: const Color(0x00000000), systemNavigationBarIconBrightness: s?.skin.light ?? false ? Brightness.dark : Brightness.light));
  }

  /// Before the first frame: the saved theme and its opening. Quick when there is none.
  Future<void> begin() async {
    try {
      final shop = await ThemeShop.open(), c = await shop.chosen();
      if (c.key == null) return;
      await wear(c, shop);
      final t = theme.value, view = WidgetsBinding.instance.platformDispatcher.views.firstOrNull;
      if (t == null || side == null || !has(ThemePart.opening)) return;
      final size = view?.physicalSize ?? Size.zero;
      ThemeOpening.now = await ThemeOpening.read(t, side!, size.isEmpty ? const Size(1080, 2340) : size);
    } catch (e) {
      debugPrint('theme: could not start ($e)');
    }
  }

  ThemeShop? _shop;
  bool _coreUp = false;

  /// The core is loaded, so a theme's code has its box to run in.
  void coreUp() {
    _coreUp = true;
    final s = side, t = theme.value;
    if (s != null && t != null) unawaited(_code(t, s, _turn));
  }

  Future<void> _code(KeptTheme t, ThemeSide s, int turn) async {
    final path = t.package.code;
    if (path == null || !_coreUp || !has(ThemePart.effects) || !has(ThemePart.code)) return;
    void closed(String why, bool hangs) {
      AppLog.line('theme', 'the code of ${t.package.id} was stopped: $why');
      // It may be tried again when Serene opens next, but not if it hangs.
      if (!hangs || _shop == null) return;
      choice.value = choice.value.to(off: {...choice.value.off, ThemePart.code});
      unawaited(_shop!.choose(choice.value));
    }

    try {
      final face = t.package.fonts.keys.firstOrNull;
      final c = await ThemeCode.open(await t.file(path).readAsString(), side: s, light: s.skin.light, phone: !isDesktop, font: face == null ? null : ThemePackage.familyFor(t.package.id, face), closed: closed);
      if (turn != _turn) return c.stop();
      AppLog.line('theme', 'the code of ${t.package.id} runs and answers ${c.answers.join(', ')}');
      final fx = ThemeEffects.instance..code = c;
      final o = ThemeOpening.now;
      if (o != null && !_opened && ThemeOpening.played < o.length && has(ThemePart.opening)) fx.tell('opening', fx.size.center(Offset.zero), more: {'late': ThemeOpening.played, 'length': o.length});
      _opened = true;
    } catch (e) {
      closed('$e', '$e'.contains('hangs'));
    }
  }

  /// The opening plays once each time Serene starts.
  bool _opened = false;

  /// Films are big, so they come one by one after the look is on, and never hold up the start.
  Future<void> _films(KeptTheme t, ThemeSide s, int turn) async {
    final got = <String, ({ui.Image image, Film film})>{};
    final most = isDesktop ? 4096.0 : 2048.0;
    for (final e in s.films.entries) {
      try {
        got[e.key] = (image: await readPicture(t.file(e.value.path), most: most), film: e.value);
      } catch (e) {
        // An effect without this film still plays the rest.
        AppLog.line('theme', 'a film could not be read: ${e.runtimeType}');
      }
      if (turn != _turn) return;
      ThemeEffects.instance.films = {...got};
    }
  }

  static final Map<String, ui.Image> _made = {};
  static String? _madeOf;

  static Future<Map<String, ui.Image>> _sprites(KeptTheme t, ThemeSide s) async {
    final of = '${t.key} ${t.package.version}';
    if (_madeOf != of) {
      _made.clear();
      _madeOf = of;
    }
    final got = <String, ui.Image>{};
    await Future.wait([
      for (final e in s.sprites.entries)
        () async {
          try {
            final image = _made[e.value] ??= await readPicture(t.file(e.value));
            got[e.key] = image;
          } catch (_) {/* an effect without this picture still plays the rest */}
        }(),
    ]);
    return got;
  }

  @override
  void didChangePlatformBrightness() {
    if (theme.value != null && choice.value.daylight == ThemeDaylight.device) _dress(++_turn);
  }
}

/// A picture file as pixels, no wider or taller than [most].
/// [wide] makes it exactly that wide instead.
Future<ui.Image> readPicture(File file, {double most = 320, double? wide}) async {
  if (file.path.endsWith('.svg')) {
    final info = await vg.loadPicture(SvgStringLoader(await file.readAsString()), null);
    try {
      final k = wide != null && info.size.width > 0 ? wide / info.size.width : most / (info.size.longestSide <= 0 ? most : info.size.longestSide);
      final w = (info.size.width * k).ceil().clamp(1, 2048), h = (info.size.height * k).ceil().clamp(1, 2048);
      final rec = ui.PictureRecorder();
      Canvas(rec)
        ..scale(k)
        ..drawPicture(info.picture);
      final p = rec.endRecording();
      final i = await p.toImage(w, h);
      p.dispose();
      return i;
    } finally {
      info.picture.dispose();
    }
  }
  final buffer = await ui.ImmutableBuffer.fromUint8List(await file.readAsBytes());
  final d = await ui.ImageDescriptor.encoded(buffer);
  final k = wide != null ? wide / d.width : most / (d.width > d.height ? d.width : d.height);
  final codec = await d.instantiateCodec(targetWidth: k < 1 ? (d.width * k).round() : null);
  final frame = await codec.getNextFrame();
  codec.dispose();
  d.dispose();
  buffer.dispose();
  return frame.image;
}
