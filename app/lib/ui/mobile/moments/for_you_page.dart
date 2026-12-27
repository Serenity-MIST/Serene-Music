/// "For you now": moment mixes, the energy slider, trip mode, the time machine
/// and forgotten favourites. Each song says why it is there.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../core/desktop/desktop.dart';
import '../../../design/design.dart';
import '../browse/actions.dart' show runDownload;
import '../browse/providers.dart';
import '../you/you_common.dart' show plainError;
import 'backend.dart';
import 'common.dart';

/// How long the slider rests before it acts.
const energyDebounce = Duration(milliseconds: 400); // a wait for the finger, not motion

const _monthNames = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

/// How the set's real length compares with the trip.
String arrivalLine(int tripMinutes, int totalMs) {
  final diff = tripMinutes * 60 - (totalMs / 1000).round();
  final s = diff.abs();
  final amount = s < 60 ? '$s s' : (s % 60 == 0 ? '${s ~/ 60} min' : '${s ~/ 60} min ${s % 60} s');
  if (diff == 0) return 'Arrives just as the last song ends';
  return diff > 0 ? 'Arrives with $amount to spare' : 'Runs $amount past your arrival';
}

/// A set asked for on this page: what to call it, and how to get it.
class _Asked {
  const _Asked(this.contextId, this.load, {this.trip});
  final String contextId;
  final Future<api.SongSet> Function() load;

  /// Minutes, when this is a trip.
  final int? trip;
}

class ForYouPage extends ConsumerStatefulWidget {
  const ForYouPage({super.key});
  @override
  ConsumerState<ForYouPage> createState() => _ForYouPageState();
}

class _ForYouPageState extends ConsumerState<ForYouPage> {
  double _energy = 0.5;
  Timer? _wait;
  int _minutes = 30;
  int? _year;

  _Asked? _asked;
  api.SongSet? _set;
  String? _error;
  bool _busy = false;
  int _turn = 0;

  final _result = GlobalKey();

  @override
  void initState() {
    super.initState();
    // A PC has room beside the choices, so it starts with the mix for this time of day.
    if (!isDesktop) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _asked != null) return;
      final m = momentFor(ref.read(momentsClockProvider)());
      _show(_Asked('moment:${m.name}', () => ref.read(momentsBackendProvider).momentMix(m, momentLimit)));
    });
  }

  @override
  void dispose() {
    _wait?.cancel();
    super.dispose();
  }

  Future<api.SongSet?> _show(_Asked asked) async {
    final turn = ++_turn;
    setState(() {
      _asked = asked;
      _set = null;
      _error = null;
      _busy = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _result.currentContext;
      if (c != null && c.mounted) Scrollable.ensureVisible(c, duration: SereneMotion.reduced(c) ? Duration.zero : SereneMotion.medium, alignment: 0.1);
    });
    try {
      final s = await asked.load();
      if (!mounted || turn != _turn) return null;
      setState(() {
        _set = s;
        _busy = false;
      });
      return s;
    } catch (e) {
      if (!mounted || turn != _turn) return null;
      setState(() {
        _error = plainError(e);
        _busy = false;
      });
      return null;
    }
  }

  void _energyMoved(double v) {
    setState(() => _energy = v);
    _wait?.cancel();
    _wait = Timer(energyDebounce, _applyEnergy);
  }

  Future<void> _applyEnergy() async {
    if (!mounted) return;
    final level = _energy;
    final backend = ref.read(momentsBackendProvider);
    if (ref.read(isPlayingProvider)) {
      try {
        await backend.steerEnergy(level);
        if (mounted) showSereneMessage(context, 'Changed what comes next');
      } catch (e) {
        if (mounted) showSereneMessage(context, plainError(e));
      }
      return;
    }
    final s = await _show(_Asked('moment:energy', () => backend.energySet(level, momentLimit)));
    if (s != null && s.tracks.isNotEmpty && mounted) await playSet(context, ref, s.tracks, contextId: 'moment:energy', title: s.title);
  }

  @override
  Widget build(BuildContext context) {
    final backend = ref.watch(momentsBackendProvider);
    final months = ref.watch(timeMonthsProvider);
    final list = months.value ?? const <api.TimeMonth>[];
    final years = {for (final m in list) m.year}.toList();
    final year = years.contains(_year) ? _year : years.firstOrNull;
    final playing = ref.watch(isPlayingProvider);
    final asked = _asked;
    return MomentPage(
      title: 'For you now',
      // ignore: sort_child_properties_last, what was asked comes before what was found
      children: [
        const Heading('Moment mixes'),
        Chips(children: [
          for (final m in api.MomentKind.values)
            SereneChip(
              key: Key('moment:${m.name}'),
              label: momentLabel(m),
              selected: asked?.contextId == 'moment:${m.name}',
              onTap: () => _show(_Asked('moment:${m.name}', () => backend.momentMix(m, momentLimit))),
            ),
        ]),
        const Heading('Energy'),
        SereneSlider(
          key: const Key('energy'),
          value: _energy,
          onChanged: _energyMoved,
          showValue: false,
          semanticLabel: 'Energy, calm to party',
          semanticValue: '${(_energy * 100).round()} percent',
        ),
        Row(children: [Text('Calm', style: SereneType.meta), const Spacer(), Text('Party', style: SereneType.meta)]),
        Note(playing ? 'Moving this changes what comes next.' : 'Let go and it plays a set to match.'),
        const Heading('Trip'),
        const Note('Pick how long you have. The songs end close to when you arrive.', top: 0),
        Chips(children: [
          for (final m in const [15, 30, 45, 60, 90])
            SereneChip(key: Key('trip:$m'), label: '$m min', selected: _minutes == m, onTap: () => setState(() => _minutes = m)),
        ]),
        SizedBox(height: dp(20)),
        _MinuteWheel(minutes: _minutes, onChanged: (m) => setState(() => _minutes = m)),
        SizedBox(height: dp(20)),
        SecondaryButton(
          key: const Key('tripShow'),
          label: 'Show a set for $_minutes min',
          expand: true,
          onPressed: () {
            final m = _minutes;
            _show(_Asked('moment:trip', () => backend.tripSet(m), trip: m));
          },
        ),
        const Heading('Time machine'),
        if (months.hasError && !months.hasValue)
          Note(plainError(months.error!), top: 0)
        else if (months.hasValue && list.isEmpty)
          const Note('Nothing to go back to yet. Months appear as you listen.', top: 0)
        else ...[
          Chips(children: [
            for (final y in years) SereneChip(key: Key('year:$y'), label: '$y', selected: y == year, onTap: () => setState(() => _year = y)),
          ]),
          SizedBox(height: dp(20)),
          Chips(children: [
            for (final m in list)
              if (m.year == year)
                SereneChip(
                  key: Key('month:${m.year}-${m.month}'),
                  label: '${_monthNames[m.month - 1]} · ${m.plays} ${m.plays == 1 ? 'play' : 'plays'}',
                  selected: asked?.contextId == 'moment:time:${m.year}-${m.month}',
                  onTap: () => _show(_Asked('moment:time:${m.year}-${m.month}', () => backend.timeMachine(m.year, m.month, momentLimit))),
                ),
          ]),
        ],
        const Heading('Forgotten favourites'),
        const Note('Songs you played a lot once, and not for a long time.', top: 0),
        SecondaryButton(
          key: const Key('forgotten'),
          label: 'Show them',
          expand: true,
          onPressed: () => _show(_Asked('moment:forgotten', () => backend.forgottenFavourites(momentLimit))),
        ),
      ],
      result: [
        SizedBox(key: _result, height: isDesktop ? 0 : dp(20)),
        if (isDesktop && asked == null) const Note('Choose something at the left, and the songs show here.'),
        if (_busy) const Column(children: [SkeletonRow(), SkeletonRow(opacity: 0.75)]),
        if (_error != null && asked != null) ErrorState(title: "Couldn't make that set", message: _error!, onRetry: () => _show(asked)),
        if (_set != null && asked != null) _setView(asked, _set!),
      ],
    );
  }

  Widget _setView(_Asked asked, api.SongSet s) => SongSetView(
    set: s,
    contextId: asked.contextId,
    extra: asked.trip == null ? null : Text(arrivalLine(asked.trip!, s.totalMs.toInt()), style: SereneType.meta.copyWith(color: SereneColors.ink)),
    buttons: [
      if (asked.trip != null)
        SecondaryButton(
          key: const Key('tripSave'),
          label: 'Save for the trip',
          icon: SereneIcons.download,
          onPressed: () => runDownload(
            context,
            ref,
            (mobile) => ref.read(browseDataProvider).downloadTracks([for (final t in s.tracks) t.id], mobile),
          ),
        ),
    ],
  );
}

/// A wheel of minutes, 5 to 240 in fives.
class _MinuteWheel extends StatefulWidget {
  const _MinuteWheel({required this.minutes, required this.onChanged});
  final int minutes;
  final ValueChanged<int> onChanged;
  @override
  State<_MinuteWheel> createState() => _MinuteWheelState();
}

class _MinuteWheelState extends State<_MinuteWheel> {
  static const _step = 5, _count = 48;
  late final _c = FixedExtentScrollController(initialItem: widget.minutes ~/ _step - 1);
  bool _moving = false;

  @override
  void didUpdateWidget(_MinuteWheel old) {
    super.didUpdateWidget(old);
    final i = widget.minutes ~/ _step - 1;
    // A chip was tapped: turn the wheel to it, without reporting the numbers passed.
    if (_c.hasClients && _c.selectedItem != i && !_c.position.isScrollingNotifier.value) {
      _moving = true;
      _c.jumpToItem(i);
      _moving = false;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final item = MediaQuery.textScalerOf(context).scale(48).clamp(48.0, 96.0);
    return Semantics(
      label: 'Trip length',
      value: '${widget.minutes} minutes',
      increasedValue: '${(widget.minutes + _step).clamp(_step, _step * _count)} minutes',
      decreasedValue: '${(widget.minutes - _step).clamp(_step, _step * _count)} minutes',
      onIncrease: () => widget.onChanged((widget.minutes + _step).clamp(_step, _step * _count)),
      onDecrease: () => widget.onChanged((widget.minutes - _step).clamp(_step, _step * _count)),
      excludeSemantics: true,
      child: Container(
        height: item * 3,
        decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.group),
        child: ListWheelScrollView.useDelegate(
          controller: _c,
          itemExtent: item,
          physics: const FixedExtentScrollPhysics(),
          onSelectedItemChanged: (i) {
            if (_moving) return;
            SereneHaptics.toggle();
            widget.onChanged((i + 1) * _step);
          },
          childDelegate: ListWheelChildBuilderDelegate(
            childCount: _count,
            builder: (_, i) {
              final m = (i + 1) * _step;
              return Center(child: Text('$m min', style: m == widget.minutes ? SereneType.section : SereneType.row.copyWith(color: SereneColors.ink3)));
            },
          ),
        ),
      ),
    );
  }
}
