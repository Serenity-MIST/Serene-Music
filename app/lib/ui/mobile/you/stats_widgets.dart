import 'package:flutter/material.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import '../../../design/desktop/pc_kit.dart';
import '../browse/helpers.dart' show imageFor, namedCoverPrefix;
import 'device_types.dart';
import 'you_common.dart' show MinTap;

/// Cover for a stats row: real art when there is some, a `cover://name` made-up cover (fake data),
/// else a stable made-up cover from [id].
Widget statCover(String? url, {String? id, double size = 0}) {
  final s = size == 0 ? SereneSpace.rowCover : size;
  final named = _namedCover(url);
  final image = named == null ? imageFor(url) : null;
  final fallback = (id == null || id.isEmpty) ? SereneCover.lowTide : SereneCover.values[id.hashCode.abs() % SereneCover.values.length];
  return CoverArt(image: image, cover: named ?? fallback, size: s);
}

SereneCover? _namedCover(String? url) {
  if (url == null || !url.startsWith(namedCoverPrefix)) return null;
  final n = url.substring(namedCoverPrefix.length);
  for (final c in SereneCover.values) {
    if (c.name == n) return c;
  }
  return null;
}

/// Press feedback from the settings video: the pressed thing dips in scale (no ripples).
/// Wraps a button without taking its taps.
class PressDip extends StatefulWidget {
  const PressDip({super.key, required this.child, this.scale = 0.97});
  final Widget child;
  final double scale;
  @override
  State<PressDip> createState() => _PressDipState();
}

class _PressDipState extends State<PressDip> {
  bool _down = false;
  void _set(bool v) {
    if (mounted && _down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) => MinTap(
    child: Listener(
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _down ? widget.scale : 1,
        duration: SereneMotion.reduced(context) ? Duration.zero : (_down ? SereneMotion.fast : SereneMotion.short),
        curve: SereneMotion.enter,
        child: widget.child,
      ),
    ),
  );
}

/// Small round status dot used in text lines ("● Synced now").
class StatusDot extends StatelessWidget {
  const StatusDot(this.color, {super.key, this.size = 15});
  final Color color;
  final double size;
  @override
  Widget build(BuildContext context) => Container(width: dp(size), height: dp(size), decoration: BoxDecoration(shape: BoxShape.circle, color: color));
}

/// 7 rows (Mon..Sun) by 24 columns (hours), drawn like the mockup's 960 x 300 svg.
/// `minutes` has 168 values, day * 24 + hour. More listening is a brighter, bigger dot.
class HeatmapGrid extends StatelessWidget {
  const HeatmapGrid({super.key, required this.heatmap, this.width});

  /// The room it fills; the height follows. Null: the phone's own size.
  final double? width;
  final api.Heatmap heatmap;
  static const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) => SizedBox(
    key: const Key('heatmap'),
    width: width ?? dp(960),
    height: (width ?? dp(960)) * 300 / 960,
    // On a PC the words are as big as the page's other small words, however wide it is.
    child: CustomPaint(painter: _HeatPainter(heatmap, width == null ? 28 : px(12) * 960 / width!)),
  );
}

class _HeatPainter extends CustomPainter {
  _HeatPainter(this.h, this.words);

  /// The size of the words, before it is scaled.
  final double words;
  final api.Heatmap h;

  void _text(Canvas c, String s, double x, double baseline, Color color, {bool center = false}) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: TextStyle(fontFamily: 'Inter', fontSize: words, color: color, height: 1)),
      textDirection: TextDirection.ltr,
    )..layout();
    final ascent = tp.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    tp.paint(c, Offset(center ? x - tp.width / 2 : x, baseline - ascent));
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 960);
    const x0 = 92.0;
    const step = (960 - x0) / 24;
    final max = h.maxMinutes <= 0 ? 1 : h.maxMinutes;
    for (var d = 0; d < 7; d++) {
      final cy = 22.0 + d * 36;
      _text(canvas, HeatmapGrid.days[d], 0, cy + 10, SereneColors.ink2);
      for (var hr = 0; hr < 24; hr++) {
        final i = d * 24 + hr;
        final m = i < h.minutes.length ? h.minutes[i] : 0;
        final v = m <= 0 ? 0.0 : (m / max).clamp(0.0, 1.0);
        final r = v == 0 ? 9.0 : 10.0 + (v * 5).round();
        canvas.drawCircle(
          Offset(x0 + step * hr + step / 2, cy),
          r,
          Paint()..color = v == 0 ? SereneColors.fill : SereneColors.on.withValues(alpha: v),
        );
      }
    }
    for (final (hr, s) in const [(0, '0'), (6, '6'), (12, '12'), (18, '18'), (23, '23')]) {
      _text(canvas, s, x0 + step * hr + step / 2, 292, SereneColors.ink3, center: true);
    }
  }

  @override
  bool shouldRepaint(_HeatPainter o) => o.h != h || o.words != words;
}

/// Phone/PC split: round-capped strokes sized by listening time per device kind, then
/// a legend line. 700 px wide as in the mockup.
class DeviceSplit extends StatelessWidget {
  const DeviceSplit({super.key, required this.totals, this.devices = const []});
  final api.ListeningTotals totals;

  /// The synced devices, to tell phones from PCs. Phones add up to one; with only phones nothing shows.
  final List<api.Device> devices;

  @override
  Widget build(BuildContext context) {
    final list = typeBreakdown(totals.perDevice, devices) ?? const <TypeTotal>[];
    if (list.isEmpty) return const SizedBox.shrink();
    final sum = list.fold<int>(0, (a, d) => a + d.ms);
    // Mockup: 16 px strokes, caps included, 12 px between, 696 px in all, starting at x = 2.
    final avail = 696.0 - 16.0 * list.length - 12.0 * (list.length - 1);
    Color color(int i) => i == 0 ? SereneColors.on : SereneColors.ink3;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(left: dp(2)),
          child: SizedBox(
            height: dp(20),
            width: dp(696),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                for (var i = 0; i < list.length; i++) ...[
                  if (i > 0) SizedBox(width: dp(12)),
                  Container(
                    width: dp(16 + (sum == 0 ? avail / list.length : avail * list[i].ms / sum)),
                    height: dp(16),
                    decoration: BoxDecoration(color: color(i), borderRadius: SereneRadii.pill),
                  ),
                ],
              ],
            ),
          ),
        ),
        SizedBox(height: pageGap(14)),
        Wrap(
          spacing: dp(40),
          children: [
            for (var i = 0; i < list.length; i++)
              Row(mainAxisSize: MainAxisSize.min, children: [
                StatusDot(color(i)),
                SizedBox(width: dp(10)),
                Text('${list[i].label} ${list[i].text}', style: SereneType.meta),
              ]),
          ],
        ),
      ],
    );
  }
}

/// One row of a top list: rank, round cover, two lines, the plays on the right.
class StatRow extends StatelessWidget {
  const StatRow({super.key, required this.rank, required this.title, this.subtitle, this.cover, required this.trailing, this.onTap});
  final int rank;
  final String title;
  final String? subtitle;
  final Widget? cover;
  final String trailing;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => onTap == null ? _row(context) : Semantics(
    button: true,
    child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: PressDip(child: _row(context))),
  );

  Widget _row(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(minHeight: SereneFit.realDp(context, SereneSizes.rowH)),
    child: Row(children: [
      SizedBox(width: dp(44), child: Text('$rank', textAlign: TextAlign.center, style: SereneType.chip.copyWith(color: SereneColors.ink3))),
      SizedBox(width: dp(28)),
      if (cover != null) ...[cover!, SizedBox(width: dp(28))],
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row),
          if (subtitle != null) Padding(padding: EdgeInsets.only(top: dp(2)), child: Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta)),
        ]),
      ),
      Text(trailing, style: SereneType.meta),
    ]),
  );
}
