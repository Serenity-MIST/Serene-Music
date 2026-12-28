import 'package:flutter/material.dart';

import '../../../core/desktop/desktop.dart';
import '../../../design/design.dart';
import '../../../design/desktop/pc_theme.dart';
import 'you_backend.dart' show DayStat;
import 'package:serene_music/design/theme/skin.dart';

/// A number that counts up from 0 the first time it is shown (and glides to a new value when it
/// changes). Under "remove animations" it just shows the final text. [finalText] is what shows
/// once the count has arrived (the core's own wording, for example "3 h 20 min").
class CountUpText extends StatelessWidget {
  const CountUpText({super.key, required this.value, required this.format, this.finalText, this.style, this.textAlign});
  final int value;
  final String Function(int) format;
  final String? finalText;
  final TextStyle? style;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    final done = finalText ?? format(value);
    final s = (style ?? DefaultTextStyle.of(context).style).tabular;
    if (SereneMotion.reduced(context) || value <= 0) return Text(done, style: s, textAlign: textAlign);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: value.toDouble()),
      duration: SereneMotion.long,
      curve: SereneMotion.enter,
      builder: (context, v, _) => Text(v >= value ? done : format(v.round()), style: s, textAlign: textAlign),
    );
  }
}

/// Seven bars (one per weekday) for the listening in the chosen period. They grow from nothing the
/// first time they show and move to their new heights when [minutes] changes. Touch or drag a
/// finger across the chart to read one bar's time.
class WeekdayBars extends StatefulWidget {
  const WeekdayBars({super.key, required this.minutes, this.today, this.height});

  /// The tallest bar. Null: the phone's own size.
  final double? height;

  /// Today's weekday (0 = Monday): its name is shown in amber.
  final int? today;

  /// Minutes per weekday, Monday first (7 values).
  final List<int> minutes;
  static const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _full = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

  @override
  State<WeekdayBars> createState() => _WeekdayBarsState();
}

class _WeekdayBarsState extends State<WeekdayBars> {
  bool _grown = false;
  int? _touched;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _grown = true);
    });
  }

  void _touch(double dx, double width) {
    final i = (dx / (width / 7)).floor().clamp(0, 6);
    if (i != _touched) {
      SereneHaptics.tick();
      setState(() => _touched = i);
    }
  }

  void _release() {
    if (_touched != null) setState(() => _touched = null);
  }

  @override
  Widget build(BuildContext context) {
    final reduced = SereneMotion.reduced(context);
    final peak = widget.minutes.fold<int>(0, (a, b) => b > a ? b : a);
    final box = widget.height ?? dp(220);
    final t = _touched;
    final busiest = peak > 0 ? widget.minutes.indexOf(peak) : -1;
    // Untouched, it names the white bar: it marks the busiest day, not today.
    final readout = t != null
        ? '${WeekdayBars._full[t]} · ${sereneLength(Duration(minutes: widget.minutes[t]))}'
        : (busiest >= 0 ? 'Busiest day: ${WeekdayBars._full[busiest]}' : ' ');
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        height: dp(56),
        child: Align(alignment: Alignment.centerLeft, child: Text(readout, key: const Key('barReadout'), style: SereneType.meta.tabular)),
      ),
      LayoutBuilder(builder: (context, c) {
        final w = c.maxWidth;
        return GestureDetector(
          key: const Key('weekdayBars'),
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => _touch(d.localPosition.dx, w),
          onTapUp: (_) => _release(),
          onTapCancel: _release,
          onHorizontalDragStart: (d) => _touch(d.localPosition.dx, w),
          onHorizontalDragUpdate: (d) => _touch(d.localPosition.dx, w),
          onHorizontalDragEnd: (_) => _release(),
          onHorizontalDragCancel: _release,
          child: Row(children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: Column(children: [
                  SizedBox(
                    height: box,
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: AnimatedContainer(
                        key: Key('bar$i'),
                        duration: reduced ? Duration.zero : SereneMotion.medium,
                        curve: SereneMotion.move,
                        width: dp(40),
                        height: (_grown || reduced) && peak > 0 ? (box * widget.minutes[i] / peak).clamp(dp(8), box) : dp(8),
                        decoration: BoxDecoration(
                          color: t == i ? SereneColors.on : (widget.minutes[i] == peak && peak > 0 ? (isDesktop ? SereneColors.on : SereneColors.ink) : isDesktop ? Skin.or(PcTheme.worn.tone(0.32, 0.6), (s) => s.dim) : SereneColors.ink20),
                          borderRadius: SereneRadii.pill,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(height: dp(12)),
                  Text(
                    widget.today == i ? 'Today' : WeekdayBars.days[i],
                    key: widget.today == i ? const Key('todayBarLabel') : null,
                    style: widget.today == i ? SereneType.meta.copyWith(color: SereneColors.on) : SereneType.meta,
                  ),
                ]),
              ),
          ]),
        );
      }),
    ]);
  }
}

/// Minutes per weekday (Monday first): each day's listening ([DayStat.day] is YYYY-MM-DD) added to its weekday.
List<int> weekdayMinutes(List<DayStat> days) {
  final secs = List<int>.filled(7, 0);
  for (final d in days) {
    final t = DateTime.tryParse(d.day);
    if (t != null) secs[t.weekday - 1] += d.seconds;
  }
  return [for (final s in secs) (s / 60).round()];
}
