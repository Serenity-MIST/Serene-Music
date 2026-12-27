/// What the person did and saw, for the log: buttons pressed, messages shown,
/// pages that could not load, moments the app stood still, and how Serene is
/// set. Never what was typed.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/bridge.dart' as api;
import '../core/images/cover_image.dart' show logNoCovers;
import '../core/player/log_safe.dart';
import 'app_log.dart';
import 'slow_watch.dart';

/// "pressed 'Play' on Home". [context] is the button; its [label], else the
/// first words on it, name it.
void logPress(BuildContext context, {String? label, String how = 'pressed'}) {
  try {
    final name = label ?? _firstWords(context);
    AppLog.line('tap', "$how ${name == null ? 'something without a name' : "'${_short(name)}'"} on ${ScreenNow.name}");
  } catch (_) {
    // The log must never get in the way of a press.
  }
}

String _short(String s) {
  final one = s.replaceAll('\n', ' ').trim();
  return one.length <= 60 ? one : '${one.substring(0, 60)}...';
}

String? _firstWords(BuildContext context) {
  String? found;
  var looked = 0;
  void look(Element e) {
    if (found != null || ++looked > 400) return;
    final w = e.widget;
    if (w is EditableText) return; // what the person types stays theirs
    if (w is RichText) {
      final t = w.text.toPlainText(includePlaceholders: false).trim();
      if (t.isNotEmpty) found = t;
      return;
    }
    e.visitChildElements(look);
  }

  context.visitChildElements(look);
  return found;
}

/// A short message came up.
void logMessageShown(String text) => AppLog.line('message', 'shown on ${ScreenNow.name}: ${_short(text)}');

/// Pages and lists that could not load.
final class FailedPages extends ProviderObserver {
  FailedPages({void Function(String line)? log}) : _log = log ?? ((l) => AppLog.line('page-error', l));
  final void Function(String line) _log;
  final _said = <String, DateTime>{};

  @override
  void providerDidFail(ProviderObserverContext context, Object error, StackTrace stackTrace) {
    final p = context.provider;
    final line = 'failed to load ${p.name ?? p.runtimeType} on ${ScreenNow.name}: ${logReason(error)}';
    final now = DateTime.now();
    final last = _said[line];
    if (last != null && now.difference(last) < const Duration(seconds: 30)) return;
    if (_said.length > 100) _said.clear();
    _said[line] = now;
    // Serene's own part of the stack says which code asked.
    final ours = '$stackTrace'.split('\n').where((l) => l.contains('serene_music')).take(3);
    _log([line, ...ours].join('\n'));
  }
}

/// Says when the whole app stood still: a one-second beat that came late.
/// Only while Serene is on screen, so a phone in a pocket is not kept awake.
class StandstillWatch with WidgetsBindingObserver {
  StandstillWatch({void Function(String line)? log, DateTime Function()? clock}) : _log = log ?? ((l) => AppLog.line('slow', l)), _clock = clock ?? DateTime.now;
  final void Function(String line) _log;
  final DateTime Function() _clock;

  static const beat = Duration(seconds: 1);
  static const late = Duration(seconds: 2);

  Timer? _timer;
  late DateTime _last;

  void start() {
    WidgetsBinding.instance.addObserver(this);
    _go();
  }

  void _go() {
    _last = _clock();
    _timer ??= Timer.periodic(beat, (_) => look());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    WidgetsBinding.instance.removeObserver(this);
  }

  @visibleForTesting
  void look() {
    logNoCovers();
    final now = _clock();
    final over = now.difference(_last) - beat;
    _last = now;
    if (over < late) return;
    final s = (over.inMilliseconds / 1000).toStringAsFixed(1);
    _log(over > const Duration(minutes: 1) ? 'nothing ran for $s s: the device slept, or Serene stood still, on ${ScreenNow.name}' : 'slow: Serene stood still for $s s on ${ScreenNow.name}');
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed || state == AppLifecycleState.inactive) {
      _go();
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }
}

final _plain = RegExp(r'^(true|false|null|-?\d+(\.\d+)?|"[a-z0-9_ -]{0,24}")$');

/// A setting for the log: on, off, numbers and choices as they are; names,
/// lists and anything else only by size.
String settingText(String key, String valueJson) => '$key ${_plain.hasMatch(valueJson) ? valueJson.replaceAll('"', '') : '(set, ${valueJson.length} letters)'}';

/// Once per start: how Serene is set.
Future<void> logSettings() async {
  try {
    final a = await api.audioSettings();
    AppLog.line(
      'settings',
      'quality: Wi-Fi ${a.wifiQuality.name}, mobile data ${a.mobileQuality.name}, downloads ${a.downloadQuality.name}; '
          'data saver ${a.dataSaver}, same loudness ${a.normalisation}, mono ${a.mono}, balance ${a.balance}',
    );
    final d = await api.downloadRules();
    AppLog.line(
      'settings',
      'downloads: smart ${d.enabled}, liked songs ${d.includeLiked}, daily mixes ${d.includeDailyMixes}, '
          'at most ${d.storageLimitMb} MB, over ${d.network.name}, only while charging ${d.onlyWhileCharging}',
    );
    final all = await api.allSettings();
    AppLog.line('settings', [for (final s in all) settingText(s.key, s.valueJson)].join('; '));
  } catch (e) {
    AppLog.line('settings', 'not read: ${logReason(e)}');
  }
}
