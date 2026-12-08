// The download mark that ends with a pop (design/MOTION.md section 5, research #172).
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../fit.dart';
import '../tokens.dart';

/// Where a download is.
enum SereneDownloadStatus { none, queued, downloading, done }

/// Row mark or header mark.
enum SereneDownloadMarkSize {
  /// 24 real dp, for list rows.
  small(24),

  /// 40 real dp, for headers.
  big(40);

  const SereneDownloadMarkSize(this.dp);
  final double dp;
}

/// The mark that shows whether a song is downloaded.
///
/// * [SereneDownloadStatus.none]: nothing (it still takes its space, so rows don't jump).
/// * [SereneDownloadStatus.queued]: a faint empty ring round a dim arrow.
/// * [SereneDownloadStatus.downloading]: an amber ring fills round the arrow as
///   [progress] goes 0 to 1. The ring follows [progress] directly (no smoothing).
/// * [SereneDownloadStatus.done]: the ring completes (100 ms), then the amber arrow
///   pops 100, 115, 100% over 250 ms. It plays only when the status *changes* to done
///   while the mark is on screen; a mark that is already done when it appears is just
///   still.
///
/// **No vibration.** A download finishing is an automatic event (MOTION section 7).
/// With "remove animations" on the swap is instant.
///
/// ```dart
/// SereneDownloadMark(status: SereneDownloadStatus.downloading, progress: 0.4)
/// SereneDownloadMark(status: SereneDownloadStatus.done, markSize: SereneDownloadMarkSize.big)
/// ```
class SereneDownloadMark extends StatefulWidget {
  const SereneDownloadMark({
    super.key,
    required this.status,
    this.progress = 0,
    this.markSize = SereneDownloadMarkSize.small,
    this.size,
  });

  final SereneDownloadStatus status;

  /// 0 to 1; only used while downloading.
  final double progress;
  final SereneDownloadMarkSize markSize;

  /// Overrides [markSize]: layout units.
  final double? size;

  /// The ring completing, then the pop.
  static const Duration ringDuration = SereneMotion.fast;
  static const Duration popDuration = Duration(milliseconds: 250);

  /// Peak of the pop.
  static const double popScale = 1.15;

  @override
  State<SereneDownloadMark> createState() => _SereneDownloadMarkState();
}

class _SereneDownloadMarkState extends State<SereneDownloadMark> with SingleTickerProviderStateMixin {
  static final _total = SereneDownloadMark.ringDuration + SereneDownloadMark.popDuration;
  static final _split = SereneDownloadMark.ringDuration.inMicroseconds / _total.inMicroseconds;

  late final AnimationController _c = AnimationController(vsync: this, duration: _total, value: widget.status == SereneDownloadStatus.done ? 1 : 0);

  /// Ring fill the completion starts from.
  double _from = 0;

  static final _pop = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 1.0, end: SereneDownloadMark.popScale).chain(CurveTween(curve: SereneMotion.enter)), weight: 1),
    TweenSequenceItem(tween: Tween(begin: SereneDownloadMark.popScale, end: 1.0).chain(CurveTween(curve: SereneMotion.move)), weight: 1),
  ]);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(SereneDownloadMark old) {
    super.didUpdateWidget(old);
    if (widget.status == old.status) return;
    if (widget.status == SereneDownloadStatus.done) {
      _from = old.status == SereneDownloadStatus.downloading ? old.progress.clamp(0.0, 1.0) : 0;
      if (SereneMotion.reduced(context)) {
        _c.value = 1;
      } else {
        _c.forward(from: 0);
      }
    } else {
      _c.value = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size ?? SereneFit.realDp(context, widget.markSize.dp);
    final status = widget.status;
    final label = switch (status) {
      SereneDownloadStatus.none => null,
      SereneDownloadStatus.queued => 'Waiting to download',
      SereneDownloadStatus.downloading => 'Downloading, ${(widget.progress.clamp(0.0, 1.0) * 100).round()}%',
      SereneDownloadStatus.done => 'Downloaded',
    };
    return Semantics(
      label: label,
      child: ExcludeSemantics(
        child: SizedBox.square(
          dimension: size,
          child: status == SereneDownloadStatus.none
              ? null
              : AnimatedBuilder(
                  animation: _c,
                  builder: (context, _) {
                    final t = _c.value;
                    var ring = 0.0;
                    var scale = 1.0;
                    var fill = 0.0;
                    if (status == SereneDownloadStatus.downloading) {
                      ring = widget.progress.clamp(0.0, 1.0);
                    } else if (status == SereneDownloadStatus.done) {
                      final r = SereneMotion.enter.transform((t / _split).clamp(0.0, 1.0));
                      ring = _from + (1 - _from) * r;
                      fill = r;
                      scale = t <= _split ? 1 : _pop.transform((t - _split) / (1 - _split));
                    }
                    return CustomPaint(
                      key: const Key('sereneDownloadPaint'),
                      painter: DownloadMarkPainter(status: status, ring: ring, arrowScale: scale, fill: fill),
                    );
                  },
                ),
        ),
      ),
    );
  }
}

/// Paints the ring and the arrow. Public so tests and the compare sheet can read it.
class DownloadMarkPainter extends CustomPainter {
  const DownloadMarkPainter({required this.status, required this.ring, required this.arrowScale, required this.fill});
  final SereneDownloadStatus status;

  /// How much of the ring is filled, 0 to 1.
  final double ring;

  /// 1 at rest, up to 1.15 in the pop.
  final double arrowScale;

  /// Opacity of the soft amber disc behind a finished mark, 0 to 1.
  final double fill;

  @override
  void paint(Canvas canvas, Size size) {
    if (status == SereneDownloadStatus.none) return;
    final s = size.shortestSide;
    final c = size.center(Offset.zero);
    final ringStroke = s * 0.075;
    final rect = Rect.fromCircle(center: c, radius: s / 2 - ringStroke / 2);

    if (fill > 0) {
      canvas.drawCircle(c, rect.width / 2, Paint()..color = SereneColors.amberSoft.withValues(alpha: SereneColors.amberSoft.a * fill));
    }
    final done = status == SereneDownloadStatus.done;
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = ringStroke
      ..color = status == SereneDownloadStatus.queued ? SereneColors.ink20 : SereneColors.ink14;
    if (!done || ring < 1) canvas.drawCircle(c, rect.width / 2, track);
    if (ring > 0) {
      final p = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = ringStroke
        ..strokeCap = ring >= 1 ? StrokeCap.butt : StrokeCap.round
        ..color = SereneColors.amber;
      canvas.drawArc(rect, -math.pi / 2, 2 * math.pi * ring.clamp(0.0, 1.0), false, p);
    }

    // The arrow: a stem and a chevron, round-capped, centred, scaled round the middle.
    final arrow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * 0.09
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = done
          ? SereneColors.amber
          : status == SereneDownloadStatus.queued
              ? SereneColors.ink3
              : SereneColors.ink2;
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.scale(arrowScale);
    canvas.translate(-c.dx, -c.dy);
    final path = Path()
      ..moveTo(c.dx, s * 0.30)
      ..lineTo(c.dx, s * 0.66)
      ..moveTo(c.dx - s * 0.14, s * 0.52)
      ..lineTo(c.dx, s * 0.66)
      ..lineTo(c.dx + s * 0.14, s * 0.52);
    canvas.drawPath(path, arrow);
    canvas.restore();
  }

  @override
  bool shouldRepaint(DownloadMarkPainter old) => old.status != status || old.ring != ring || old.arrowScale != arrowScale || old.fill != fill;
}
