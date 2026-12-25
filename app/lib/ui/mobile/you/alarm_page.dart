import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../core/desktop/desktop.dart';
import '../../../design/design.dart';
import 'alarm_settings.dart';
import 'playback_page.dart' show MkGroup, MkItem, MkLabel, MkPage, sleepFadeKey, volumeSpoken;
import 'setting_anchor.dart';
import 'settings_registry.dart' show entryForKey;
import 'settings_registry_page.dart' show ChoiceBlock;
import 'you_backend.dart';
import 'you_common.dart';
import 'song_cover.dart';

/// Settings > Playback > Alarm: the wake-up alarm, and the Sleep timer fade under it. Alarms stay on this phone.
class AlarmPage extends ConsumerWidget {
  const AlarmPage({super.key, this.highlight});

  /// The setting to glow when opened from search (search can also wrap the page in a [SettingJump]).
  final String? highlight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(alarmProvider);
    final n = ref.read(alarmProvider.notifier);

    Future<void> save(AlarmSettings s) async {
      final err = await n.save(s);
      if (err != null && context.mounted) showSereneMessage(context, err);
    }

    Widget body(AlarmSettings s) {
      final now = ref.watch(alarmNowProvider)();
      final ring = nextRing(now, s).difference(now);
      final song = ref.watch(alarmSongProvider(s.songId)).value;
      final cover = SongCoverArt(track: song, size: SereneFit.realDp(context, SereneSizes.rowCover));
      final title = song?.title ?? 'Last played queue';
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(height: SereneFit.realDp(context, SereneSizes.gapSectionTop)),
        // The time is the hero; tap it to pick another.
        SettingAnchor(id: 'alarm.time', child: SerenePressable(
          shape: const RoundedRectangleBorder(borderRadius: SereneRadii.group),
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
        )),
        SizedBox(height: SereneFit.realDp(context, SereneSizes.gapSectionTop)),
        SettingAnchor(id: 'alarm.days', child: _DayPicker(
          days: s.days,
          onToggle: (d) => save(s.copyWith(days: s.days.contains(d) ? ({...s.days}..remove(d)) : {...s.days, d})),
        )),
        const MkLabel('Wake up to'),
        SettingAnchor(id: 'alarm.wake', child: Container(
          constraints: BoxConstraints(minHeight: SereneFit.realDp(context, SereneSizes.rowH)),
          padding: EdgeInsets.fromLTRB(SereneFit.realDp(context, 8), SereneFit.realDp(context, 8), SereneFit.realDp(context, 12), SereneFit.realDp(context, 8)),
          decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.pill),
          child: Row(children: [
            cover,
            SizedBox(width: SereneFit.realDp(context, SereneSizes.rowGap)),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row),
                Padding(
                  padding: EdgeInsets.only(top: dp(2)),
                  child: Text(song == null ? 'Plays what you last had on' : [song.artistDisplay, ?song.albumTitle].join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis, style: SereneType.meta),
                ),
              ]),
            ),
            SizedBox(width: SereneFit.realDp(context, SereneSizes.gapGroup)),
            SereneChip(
              label: 'Change',
              onTap: () async {
                final picked = await showSereneSheet<({api.Track? song})>(context, builder: (_) => const _PickSong());
                if (picked != null) await save(s.copyWith(songId: picked.song?.id));
              },
            ),
          ]),
        )),
        SizedBox(height: SereneFit.realDp(context, SereneSizes.gapGroup)),
        MkGroup(children: [
          SettingAnchor(id: 'alarm.fade', child: MkItem(
            icon: SereneIcons.fadeIn,
            title: 'Fade in',
            subtitle: 'Starts quiet, grows to full volume',
            onTap: () => save(s.copyWith(fade: !s.fade)),
            toggled: s.fade,
            trailing: ExcludeSemantics(child: SereneSwitch(value: s.fade, onChanged: (v) => save(s.copyWith(fade: v)))),
          )),
          SettingAnchor(id: 'alarm.volume', child: Padding(
            padding: EdgeInsets.fromLTRB(SereneFit.realDp(context, SereneSizes.gutter), SereneFit.realDp(context, SereneSizes.gapGroup), SereneFit.realDp(context, SereneSizes.gutter), SereneFit.realDp(context, SereneSizes.gapGroup)),
            child: Column(children: [
              Row(children: [
                SereneIcon(SereneIcons.volume, size: SereneFit.realDp(context, SereneSizes.rowIcon), color: SereneColors.ink),
                SizedBox(width: SereneFit.realDp(context, 14)),
                Expanded(child: Text('Volume', style: SereneType.row)),
                Text('${(s.volume * 100).round()}%', style: SereneType.meta),
              ]),
              SizedBox(height: SereneFit.realDp(context, SereneSizes.gapInside)),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: SereneFit.realDp(context, 4)),
                child: SereneSlider(value: s.volume, divisions: 20, showValue: false, semanticLabel: "Volume", semanticValue: volumeSpoken(s.volume), onChanged: (f) => n.save(s.copyWith(volume: f))),
              ),
            ]),
          )),
        ]),
        if (!isDesktop) const MkLabel('Lock screen preview'),
        // Only a picture of how the alarm looks: dimmed, no taps, no ripple, not read as a button.
        if (!isDesktop) Semantics(
          label: 'Preview of how the alarm looks on the lock screen',
          excludeSemantics: true,
          child: IgnorePointer(
            child: Opacity(
              key: const Key('lockPreview'),
              opacity: 0.5,
              child: _LockPreview(time: clockText(s.minutes), line: s.fade ? '$title · fading in' : title, cover: SongCoverArt(track: song, size: dp(120))),
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.only(top: SereneFit.realDp(context, SereneSizes.gapGroup)),
          child: isDesktop
              ? Text('It rings while this PC is awake and Serene is open. To let you close the window, turn on “Keep playing when the window is closed” in This PC.', style: SereneType.meta)
              : Center(child: Text("Alarms stay on this phone and don't sync", style: SereneType.meta)),
        ),
      ]);
    }

    final sleep = entryForKey(sleepFadeKey)!;
    final page = MkPage(
      title: 'Alarm',
      actions: [
        SereneSwitch(value: async.value?.on ?? false, onChanged: async.value == null ? null : (v) => save(async.value!.copyWith(on: v))),
      ],
      children: [
        asyncBody<AlarmSettings>(async, body, onRetry: () => ref.invalidate(alarmProvider)),
        // The sleep timer sits with the alarm: how long the music takes to fade out when the timer ends.
        MkLabel(sleep.section, bold: true),
        ChoiceBlock(entry: sleep),
      ],
    );
    return highlight == null ? page : SettingJump(id: highlight!, child: page);
  }
}

/// The seven days as two calm rows of big circles (Mon to Thu, then Fri to Sun), centred.
/// Each circle is a [DayCircle] of SereneSizes.pillButton (48 real dp, so it is its own touch target) with a three-letter name; seven would not fit
/// on one row at 360 dp without shrinking them.
class _DayPicker extends StatelessWidget {
  const _DayPicker({required this.days, required this.onToggle});
  final Set<int> days;
  final ValueChanged<int> onToggle;

  static const _names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _full = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

  @override
  Widget build(BuildContext context) {
    final size = SereneFit.realDp(context, SereneSizes.pillButton);
    final gap = SereneFit.realDp(context, SereneSizes.gapGroup);
    Widget day(int i) => Semantics(
      label: _full[i],
      selected: days.contains(i + 1),
      button: true,
      excludeSemantics: true,
      onTap: () => onToggle(i + 1),
      child: SerenePressable(
        shape: const CircleBorder(),
        haptic: SereneHaptics.toggle,
        button: false,
        onTap: () => onToggle(i + 1),
        child: DayCircle(label: _names[i], on: days.contains(i + 1), size: size),
      ),
    );
    Widget row(List<int> ids) => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      for (var k = 0; k < ids.length; k++) ...[
        if (k > 0) SizedBox(width: gap),
        day(ids[k]),
      ],
    ]);
    return Column(children: [
      row(const [0, 1, 2, 3]),
      SizedBox(height: gap),
      row(const [4, 5, 6]),
    ]);
  }
}

/// How the alarm looks on the lock screen: cover, time, song, big Stop.
class _LockPreview extends StatelessWidget {
  const _LockPreview({required this.time, required this.line, required this.cover});
  final String time, line;
  final Widget cover;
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
          cover,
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
            child: SereneFitLabel('Stop', style: SereneType.button.copyWith(color: SereneColors.ground)),
          ),
        ]),
      );
    },
  );
}

/// "Change": the last queue, or search for the song to wake up to.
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
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SheetScaffold(
        title: 'Wake up to',
        scrollable: true,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          FormField2(controller: _c, hint: 'Search for a song', onChanged: _search),
          if (_error != null) Padding(padding: EdgeInsets.all(dp(16)), child: Text(_error!, style: SereneType.meta)),
          MediaRow(
            title: 'Last played queue',
            subtitle: 'Plays what you last had on',
            cover: const SongCoverArt(track: null),
            onTap: () => Navigator.of(context).pop((song: null)),
          ),
          for (final t in _found)
            MediaRow(
              title: t.title,
              subtitle: t.artistDisplay,
              cover: SongCoverArt(track: t),
              onTap: () => Navigator.of(context).pop((song: t)),
            ),
        ]),
      ),
    );
  }
}
