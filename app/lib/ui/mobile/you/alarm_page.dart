import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import 'alarm_settings.dart';
import 'playback_page.dart' show MkGroup, MkItem, MkLabel, MkPage, MkPress, MkSlider, MkSwitch;
import 'you_backend.dart';
import 'you_common.dart';
import 'you_providers.dart';

/// Settings > Playback > Sleep timer and alarm. Alarms stay on this phone.
class AlarmPage extends ConsumerWidget {
  const AlarmPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(alarmProvider);
    final n = ref.read(alarmProvider.notifier);

    Future<void> save(AlarmSettings s) async {
      final err = await n.save(s);
      if (err != null && context.mounted) toast(context, err);
    }

    Widget body(AlarmSettings s) {
      final now = ref.watch(alarmNowProvider)();
      final ring = nextRing(now, s).difference(now);
      final song = ref.watch(alarmSongProvider(s.songId)).value;
      final cover = ref.watch(songCoverProvider)(s.songId ?? '');
      final title = song?.title ?? 'Last played queue';
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(height: dp(50)),
        // The time is the hero; tap it to pick another.
        MkPress(
          scale: 0.97,
          onTap: () async {
            final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: s.minutes ~/ 60, minute: s.minutes % 60));
            if (t != null) await save(s.copyWith(minutes: t.hour * 60 + t.minute));
          },
          child: SizedBox(
            width: double.infinity,
            child: Column(children: [
              Text(
                clockText(s.minutes),
                style: TextStyle(fontFamily: SereneType.family, fontSize: dp(220), height: 1, fontWeight: FontWeight.w900, letterSpacing: -0.04 * dp(220), color: SereneColors.ink),
              ),
              SizedBox(height: dp(18)),
              Text(s.on ? 'Rings in ${ringsInText(ring)} · ${daysText(s.days)}' : 'Off · ${daysText(s.days)}', style: SereneType.meta),
            ]),
          ),
        ),
        SizedBox(height: dp(56)),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          for (var i = 0; i < 7; i++)
            _Day('MTWTFSS'[i], on: s.days.contains(i + 1), onTap: () => save(s.copyWith(days: s.days.contains(i + 1) ? ({...s.days}..remove(i + 1)) : {...s.days, i + 1}))),
        ]),
        const MkLabel('Wake up to', top: 56, bottom: 16),
        Container(
          constraints: BoxConstraints(minHeight: dp(120)),
          padding: EdgeInsets.fromLTRB(dp(12), dp(12), dp(40), dp(12)),
          decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.pill),
          child: Row(children: [
            CoverArt(cover: cover, size: dp(96)),
            SizedBox(width: dp(28)),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row),
                Padding(
                  padding: EdgeInsets.only(top: dp(2)),
                  child: Text(song == null ? 'Plays what you last had on' : [song.artistDisplay, ?song.albumTitle].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta),
                ),
              ]),
            ),
            SizedBox(width: dp(16)),
            MkPress(
              onTap: () async {
                final picked = await showSereneSheet<api.Track>(context, builder: (_) => const _PickSong());
                if (picked != null) await save(s.copyWith(songId: picked.id));
              },
              child: Container(
                height: dp(96),
                padding: EdgeInsets.symmetric(horizontal: dp(36)),
                alignment: Alignment.center,
                decoration: const BoxDecoration(color: SereneColors.fill, borderRadius: SereneRadii.pill),
                child: Text('Change', style: SereneType.chip),
              ),
            ),
          ]),
        ),
        SizedBox(height: dp(32)),
        MkGroup(children: [
          MkItem(
            icon: SereneIcons.fadeIn,
            title: 'Fade in',
            subtitle: 'Starts quiet, grows to full volume',
            minHeight: 110,
            vPad: 22,
            onTap: () => save(s.copyWith(fade: !s.fade)),
            trailing: MkSwitch(value: s.fade, onChanged: (v) => save(s.copyWith(fade: v))),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(dp(44), dp(22), dp(44), dp(40 - MkSlider.overhang)),
            child: Column(children: [
              Row(children: [
                SereneIcon(SereneIcons.volume, size: dp(48), color: SereneColors.ink),
                SizedBox(width: dp(28)),
                Expanded(child: Text('Volume', style: SereneType.row)),
                Text('${(s.volume * 100).round()}%', style: SereneType.meta),
              ]),
              SizedBox(height: dp(30 - MkSlider.overhang)),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: dp(10)),
                child: MkSlider(fraction: s.volume, fillTo: s.volume, onChanged: (f) => n.save(s.copyWith(volume: (f * 20).round() / 20)), onEnd: null),
              ),
            ]),
          ),
        ]),
        const MkLabel('On the lock screen', top: 48, bottom: 16),
        _LockPreview(time: clockText(s.minutes), line: s.fade ? '$title · fading in' : title, cover: cover),
        Padding(
          padding: EdgeInsets.only(top: dp(28)),
          child: Center(child: Text("Alarms stay on this phone and don't sync", style: SereneType.meta)),
        ),
      ]);
    }

    return MkPage(
      title: 'Alarm',
      actions: [
        MkSwitch(value: async.value?.on ?? false, onChanged: async.value == null ? null : (v) => save(async.value!.copyWith(on: v))),
      ],
      children: [asyncBody<AlarmSettings>(async, body, onRetry: () => ref.invalidate(alarmProvider))],
    );
  }
}

/// A day circle (.day): 112 px, amber when on.
class _Day extends StatelessWidget {
  const _Day(this.letter, {required this.on, required this.onTap});
  final String letter;
  final bool on;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => MkPress(
    onTap: onTap,
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 800),
      curve: SereneMotion.power2InOut,
      width: dp(112),
      height: dp(112),
      alignment: Alignment.center,
      decoration: BoxDecoration(shape: BoxShape.circle, color: on ? SereneColors.amber : SereneColors.surface),
      child: Text(letter, style: TextStyle(fontFamily: SereneType.family, fontSize: dp(36), fontWeight: FontWeight.w700, color: on ? SereneColors.ground : SereneColors.ink2)),
    ),
  );
}

/// How the alarm looks on the lock screen: cover, time, song, big Stop.
class _LockPreview extends StatelessWidget {
  const _LockPreview({required this.time, required this.line, required this.cover});
  final String time, line;
  final SereneCover cover;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // CSS linear-gradient(110deg, #123f48, #15181d 75%) on a w x h box.
      final w = box.maxWidth, h = dp(170);
      const a = 110 * math.pi / 180;
      final dx = math.sin(a), dy = -math.cos(a);
      final half = (w * dx.abs() + h * dy.abs()) / 2;
      Alignment at(double sign) => Alignment((sign * dx * half) / (w / 2), (sign * dy * half) / (h / 2));
      return Container(
        height: h,
        padding: EdgeInsets.symmetric(horizontal: dp(25)),
        decoration: BoxDecoration(
          borderRadius: SereneRadii.pill,
          gradient: LinearGradient(begin: at(-1), end: at(1), colors: const [SereneColors.tintCapsule, SereneColors.surface, SereneColors.surface], stops: const [0, 0.75, 1]),
        ),
        child: Row(children: [
          CoverArt(cover: cover, size: dp(120)),
          SizedBox(width: dp(30)),
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(time, style: TextStyle(fontFamily: SereneType.family, fontSize: dp(56), fontWeight: FontWeight.w900, height: 1.2, color: SereneColors.ink)),
              Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta),
            ]),
          ),
          Container(
            height: dp(120),
            padding: EdgeInsets.symmetric(horizontal: dp(44)),
            alignment: Alignment.center,
            decoration: const BoxDecoration(color: SereneColors.ink, borderRadius: SereneRadii.pill),
            child: Text('Stop', style: SereneType.button.copyWith(color: SereneColors.ground)),
          ),
        ]),
      );
    },
  );
}

/// "Change": search for the song to wake up to.
class _PickSong extends ConsumerStatefulWidget {
  const _PickSong();
  @override
  ConsumerState<_PickSong> createState() => _PickSongState();
}

class _PickSongState extends ConsumerState<_PickSong> {
  final _c = TextEditingController();
  List<api.Track> _found = const [];
  String? _error;

  Future<void> _search(String text) async {
    if (text.trim().isEmpty) {
      setState(() => _found = const []);
      return;
    }
    try {
      final r = await ref.read(youBackendProvider).searchTracks(text.trim());
      if (mounted && _c.text.trim() == text.trim()) {
        setState(() {
          _found = r;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = plainError(e));
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cover = ref.watch(songCoverProvider);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SheetScaffold(
        title: 'Wake up to',
        scrollable: true,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          FormField2(controller: _c, hint: 'Search for a song', onChanged: _search),
          if (_error != null) Padding(padding: EdgeInsets.all(dp(16)), child: Text(_error!, style: SereneType.meta)),
          for (final t in _found)
            MediaRow(
              title: t.title,
              subtitle: t.artistDisplay,
              cover: CoverArt(cover: cover(t.id)),
              onTap: () => Navigator.of(context).pop(t),
            ),
        ]),
      ),
    );
  }
}
