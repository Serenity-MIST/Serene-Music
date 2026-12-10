import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/design/design.dart';

import 'car_mode.dart' show PxPill, PxSheet, pxText;
import 'icons.dart';
import 'parts.dart';
import 'playing_backend.dart';
import '../you/alarm_page.dart' as you;
import '../you/you_common.dart' show pushYou;

/// Opens the alarm page. Now Playing's menu and Settings open the SAME page (the one in
/// you/alarm_page.dart: two rows of 56 dp day circles, real alarm scheduling, song picker);
/// [AlarmPage] below is the older copy, kept only so its tests and fixtures still compile.
Future<void> openAlarm(BuildContext context) => pushYou<void>(context, const you.AlarmPage());

String _two(int n) => n.toString().padLeft(2, '0');

/// Next time [h]:[m] falls on one of [days] (1 = Monday ... 7 = Sunday, like
/// `DateTime.weekday`); any day if empty.
DateTime nextAlarmTime(DateTime now, int h, int m, Set<int> days) {
  for (var d = 0; d < 8; d++) {
    final c = DateTime(now.year, now.month, now.day + d, h, m);
    if (c.isAfter(now) && (days.isEmpty || days.contains(c.weekday))) return c;
  }
  return DateTime(now.year, now.month, now.day + 1, h, m);
}

/// The saved `alarm_days` is 1–7 (Monday = 1 ... Sunday = 7, `DateTime.weekday`),
/// the same as Settings' alarm page. An older version of this page saved 0–6
/// (Monday = 0 ... Sunday = 6).
///
/// A list holding a 0 can only be the old format: each value moves up by one
/// and anything outside 0–6 is dropped. A list without 0 is taken as 1–7
/// (values outside 1–7 are dropped). A pre-fix list without 0 (say Tue–Fri
/// saved as [1,2,3,4]) can't be told from a new one; reading it as 1–7 is the
/// safe choice, because the other page has always saved 1–7 and reading every
/// one of its lists as old would shift all its days.
Set<int> normaliseAlarmDays(List<Object?> raw) {
  final v = [for (final e in raw) if (e is num) e.toInt()];
  if (v.contains(0)) return {for (final d in v) if (d >= 0 && d <= 6) d + 1};
  return {for (final d in v) if (d >= 1 && d <= 7) d};
}

/// Was [raw] saved in the old 0–6 format (so it should be saved back as 1–7)?
bool alarmDaysAreOldFormat(List<Object?> raw) => raw.any((e) => e is num && e.toInt() == 0);

String _daysLabel(Set<int> d) {
  const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  if (d.isEmpty) return 'once';
  if (d.length == 7) return 'every day';
  if (d.length == 5 && !d.contains(6) && !d.contains(7)) return 'weekdays';
  if (d.length == 2 && d.contains(6) && d.contains(7)) return 'weekends';
  return (d.toList()..sort()).map((i) => names[i - 1]).join(', ');
}

String _ringsIn(Duration d) {
  final mins = (d.inSeconds / 60).ceil();
  if (mins >= 1440) return '${mins ~/ 1440} d ${(mins % 1440) ~/ 60} h';
  return sereneLength(Duration(minutes: mins));
}

/// Alarm: time, days, song, fade in and volume. Stays on this phone.
class AlarmPage extends ConsumerStatefulWidget {
  const AlarmPage({super.key});

  @override
  ConsumerState<AlarmPage> createState() => _AlarmPageState();
}

class _AlarmPageState extends ConsumerState<AlarmPage> {
  bool _on = false;
  int _h = 7, _m = 0;
  Set<int> _days = {1, 2, 3, 4, 5};
  bool _fade = true;
  double _volume = 0.7;
  DateTime? _at;
  String? _error;

  PlayingBackend get _b => ref.read(playingBackendProvider);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<Object?> _read(String key) async {
    try {
      final raw = await _b.deviceSetting(key);
      return raw == null ? null : jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  Future<void> _load() async {
    final days = await _read('alarm_days');
    final fade = await _read('alarm_fade');
    final vol = await _read('alarm_volume');
    final time = await _read('alarm_time');
    ({DateTime at, String label})? next;
    try {
      next = await _b.nextAlarm();
    } catch (_) {}
    // An old 0–6 list is saved back once as 1–7, so both alarm pages agree.
    if (days is List && alarmDaysAreOldFormat(days.cast<Object?>())) {
      _save('alarm_days', normaliseAlarmDays(days.cast<Object?>()).toList()..sort());
    }
    if (!mounted) return;
    setState(() {
      if (days is List) _days = normaliseAlarmDays(days.cast<Object?>());
      if (fade is bool) _fade = fade;
      if (vol is num) _volume = vol.toDouble().clamp(0.0, 1.0);
      if (time is String && time.contains(':')) {
        final p = time.split(':');
        _h = (int.tryParse(p[0]) ?? 7).clamp(0, 23);
        _m = (int.tryParse(p[1]) ?? 0).clamp(0, 59);
      }
      _on = next != null;
      _at = next?.at;
    });
  }

  void _save(String key, Object v) => _b.setDeviceSetting(key, jsonEncode(v)).catchError((_) {});

  Future<void> _reschedule() async {
    if (!_on) return;
    final at = nextAlarmTime(DateTime.now(), _h, _m, _days);
    try {
      await _b.scheduleAlarm(at);
      if (mounted) setState(() { _at = at; _error = null; });
    } catch (e) {
      if (mounted) setState(() { _on = false; _at = null; _error = 'Allow alarms for Serene in system settings'; });
    }
  }

  Future<void> _toggle(bool v) async {
    setState(() => _on = v);
    if (v) {
      await _reschedule();
    } else {
      try {
        await _b.cancelAlarm();
      } catch (_) {}
      if (mounted) setState(() { _at = null; _error = null; });
    }
  }

  Future<void> _pickTime() async {
    final r = await showSereneSheet<(int, int)>(context, builder: (_) => _TimeSheet(h: _h, m: _m));
    if (r == null) return;
    setState(() { _h = r.$1; _m = r.$2; });
    _save('alarm_time', '${_two(_h)}:${_two(_m)}');
    await _reschedule();
  }

  @override
  Widget build(BuildContext context) {
    final t = snapshotOf(ref).track;
    final tint = tintFor(t);
    final songTitle = t?.title ?? 'Recent music';
    final songSub = t == null ? 'Plays what you last listened to' : [t.artistDisplay, ?t.albumTitle].join(' · ');
    final meta = _on && _at != null
        ? 'Rings in ${_ringsIn(_at!.difference(DateTime.now()))} · ${_daysLabel(_days)}'
        : 'Off · ${_daysLabel(_days)}';
    final coverSize = SereneFit.realDp(context, SereneSizes.rowCover);
    final cover = CoverArt(image: t == null ? null : coverImageFor(t), cover: coverPaintFor(t), size: coverSize);
    final backSize = math.max(dp(96), SereneFit.realDp(context, SereneSizes.iconButton));
    return SereneScaffold(
      tint: SereneColors.ground,
      body: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(dp(60), dp(30), dp(60), dp(60)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Semantics(
              button: true,
              label: 'Back',
              child: PressableSurface(
                circle: true,
                width: backSize,
                height: backSize,
                alignment: Alignment.center,
                color: SereneColors.fill,
                pressed: SereneColors.fillStrong,
                onTap: () => Navigator.of(context).maybePop(),
                child: PIcon(PIcons.back, size: dp(44)),
              ),
            ),
            SizedBox(width: dp(24)),
            Expanded(child: Text('Alarm', style: SereneType.title)),
            SereneSwitch(value: _on, onChanged: _toggle),
          ]),
          SizedBox(height: dp(50)),
          GestureDetector(
            onTap: _pickTime,
            behavior: HitTestBehavior.opaque,
            child: Column(children: [
              Text('${_two(_h)}:${_two(_m)}', style: pxText(220, w: FontWeight.w900, track: -0.04, height: 1.0).tabular),
              SizedBox(height: dp(18)),
              Text(meta, style: SereneType.meta.tabular),
              if (_error != null) Padding(padding: EdgeInsets.only(top: dp(8)), child: Text(_error!, textAlign: TextAlign.center, style: SereneType.meta)),
            ]),
          ),
          SizedBox(height: dp(56)),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            for (var i = 0; i < 7; i++)
              DayCircle(
                label: 'MTWTFSS'[i],
                on: _days.contains(i + 1),
                onTap: () {
                  final day = i + 1; // 1 = Monday ... 7 = Sunday
                  setState(() => _days.contains(day) ? _days.remove(day) : _days.add(day));
                  _save('alarm_days', (_days.toList()..sort()));
                  _reschedule();
                },
              ),
          ]),
          Padding(padding: EdgeInsets.fromLTRB(dp(44), dp(56), 0, dp(16)), child: Text('Wake up to', style: SereneType.meta)),
          Container(
            constraints: BoxConstraints(minHeight: math.max(dp(120), SereneFit.realDp(context, SereneSizes.rowH))),
            padding: EdgeInsets.fromLTRB(dp(12), dp(12), dp(40), dp(12)),
            decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.pill),
            child: Row(children: [
              cover,
              SizedBox(width: dp(28)),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(songTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row),
                  Padding(padding: EdgeInsets.only(top: dp(2)), child: Text(songSub, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta)),
                ]),
              ),
              Opacity(
                opacity: 0.4,
                child: Container(
                  height: math.max(dp(96), SereneFit.realDp(context, SereneSizes.pillButtonSmall)),
                  padding: EdgeInsets.symmetric(horizontal: dp(36)),
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(color: SereneColors.fill, borderRadius: SereneRadii.pill),
                  child: Text('Change', style: SereneType.chip),
                ),
              ),
            ]),
          ),
          SizedBox(height: dp(32)),
          Container(
            padding: EdgeInsets.symmetric(vertical: dp(10)),
            decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.group),
            child: Column(children: [
              Padding(
                padding: EdgeInsets.symmetric(horizontal: dp(44), vertical: dp(22)),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: math.max(dp(66), SereneFit.realDp(context, SereneSizes.settingsRowH))),
                  child: Row(children: [
                    PIcon(PIcons.fadeIn, size: dp(48)),
                    SizedBox(width: dp(28)),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('Fade in', style: SereneType.row),
                        Padding(padding: EdgeInsets.only(top: dp(2)), child: Text('Starts quiet, grows to full volume', style: SereneType.meta)),
                      ]),
                    ),
                    SereneSwitch(value: _fade, onChanged: (v) { setState(() => _fade = v); _save('alarm_fade', v); }),
                  ]),
                ),
              ),
              Container(
                padding: EdgeInsets.fromLTRB(dp(44), dp(22), dp(44), dp(40 - 17)),
                decoration: BoxDecoration(border: Border(top: BorderSide(color: SereneColors.line, width: dp(2)))),
                child: Column(children: [
                  Row(children: [
                    PIcon(PIcons.volume, size: dp(48)),
                    SizedBox(width: dp(28)),
                    Expanded(child: Text('Volume', style: SereneType.row)),
                    Text('${(_volume * 100).round()}%', style: SereneType.meta.tabular),
                  ]),
                  SizedBox(height: dp(30 - 17)),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: dp(10)),
                    child: SereneSlider(value: _volume, onChanged: (v) => setState(() => _volume = v), onChangeEnd: (v) => _save('alarm_volume', double.parse(v.toStringAsFixed(2)))),
                  ),
                ]),
              ),
            ]),
          ),
          Padding(padding: EdgeInsets.fromLTRB(dp(44), dp(48), 0, dp(16)), child: Text('On the lock screen', style: SereneType.meta)),
          Container(
            constraints: BoxConstraints(minHeight: math.max(dp(170), coverSize + dp(40))),
            padding: EdgeInsets.symmetric(horizontal: dp(25)),
            decoration: BoxDecoration(
              borderRadius: SereneRadii.pill,
              gradient: LinearGradient(
                begin: const Alignment(-1, -0.36),
                end: const Alignment(1, 0.36),
                colors: [Color.lerp(tint, SereneColors.ground, 0.15)!, SereneColors.surface],
                stops: const [0, 0.75],
              ),
            ),
            child: Row(children: [
              CoverArt(image: t == null ? null : coverImageFor(t), cover: coverPaintFor(t), size: coverSize),
              SizedBox(width: dp(30)),
              Expanded(
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${_two(_h)}:${_two(_m)}', style: pxText(56, w: FontWeight.w900, height: 1.2).tabular),
                  Text(_fade ? '$songTitle · fading in' : songTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta),
                ]),
              ),
              const PxPill(label: 'Stop', kind: ButtonKind.primary, height: 120),
            ]),
          ),
          Padding(padding: EdgeInsets.only(top: dp(28)), child: Text('Alarms stay on this phone and don\'t sync', textAlign: TextAlign.center, style: SereneType.meta)),
        ]),
      ),
    );
  }
}

/// Pill-based time picker: hour and minute steppers.
class _TimeSheet extends StatefulWidget {
  const _TimeSheet({required this.h, required this.m});
  final int h, m;

  @override
  State<_TimeSheet> createState() => _TimeSheetState();
}

class _TimeSheetState extends State<_TimeSheet> {
  late int _h = widget.h, _m = widget.m;
  Widget _step(Object icon, String label, VoidCallback f) {
    // A big round button: at least 56 real dp.
    final side = math.max(dp(96), SereneFit.realDp(context, SereneSizes.pillButton));
    return Semantics(
      button: true,
      label: label,
      child: PressableSurface(circle: true, width: side, height: side, alignment: Alignment.center, color: SereneColors.surface, onTap: () {
        SereneHaptics.tick(); // one step on the dial
        f();
      }, child: PIcon(icon, size: dp(44))),
    );
  }

  Widget _col(String value, VoidCallback up, VoidCallback down, String name) => Expanded(
        child: Column(children: [
          _step(PIcons.plus, 'More $name', up),
          SizedBox(height: dp(20)),
          Text(value, style: pxText(120, w: FontWeight.w900, track: -0.04, height: 1.0).tabular),
          SizedBox(height: dp(20)),
          _step(PIcons.minus, 'Less $name', down),
        ]),
      );

  @override
  Widget build(BuildContext context) => PxSheet(
        title: 'Alarm time',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(height: dp(40)),
          Row(children: [
            _col(_two(_h), () => setState(() => _h = (_h + 1) % 24), () => setState(() => _h = (_h + 23) % 24), 'hours'),
            _col(_two(_m), () => setState(() => _m = (_m + 5) % 60), () => setState(() => _m = (_m + 55) % 60), 'minutes'),
          ]),
          SizedBox(height: dp(48)),
          PxPill(label: 'Set', kind: ButtonKind.amber, expand: true, onTap: () => Navigator.of(context).pop((_h, _m))),
        ]),
      );
}
