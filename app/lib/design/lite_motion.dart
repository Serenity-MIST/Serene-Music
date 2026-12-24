import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Spots a device that can't draw the app's motion (an emulator or PC with no
/// graphics card, a very old phone). Every [window] frames it looks at the
/// middle one; [strikes] slow windows in a row mean slow.
class SlowFrames {
  static const window = 90;
  static const strikes = 2;

  /// Slower than about 30 frames a second.
  static const slow = Duration(milliseconds: 33);

  final _spans = <Duration>[];
  int _slowWindows = 0;

  /// True once the device turned out to be slow.
  bool add(Iterable<Duration> frames) {
    for (final f in frames) {
      _spans.add(f);
      if (_spans.length < window) continue;
      _spans.sort();
      _slowWindows = _spans[window ~/ 2] > slow ? _slowWindows + 1 : 0;
      _spans.clear();
      if (_slowWindows >= strikes) return true;
    }
    return false;
  }
}

/// Switches the app's animations off, like Android's "Remove animations", for
/// the rest of the run on a device too slow for them.
class SereneLiteMotion extends StatefulWidget {
  const SereneLiteMotion({super.key, required this.child, this.onSlow, this.onTimings});
  final Widget child;
  final VoidCallback? onSlow;

  /// Also gets every frame's times, so the engine is asked for them once.
  final TimingsCallback? onTimings;

  @override
  State<SereneLiteMotion> createState() => _SereneLiteMotionState();
}

class _SereneLiteMotionState extends State<SereneLiteMotion> {
  final _frames = SlowFrames();
  bool _slow = false;

  @override
  void initState() {
    super.initState();
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  @override
  void dispose() {
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    super.dispose();
  }

  void _onTimings(List<FrameTiming> timings) {
    widget.onTimings?.call(timings);
    if (_slow) return;
    // The two run side by side, so the longer one sets the pace.
    final spans = timings.map((t) => t.rasterDuration > t.buildDuration ? t.rasterDuration : t.buildDuration);
    if (!_frames.add(spans)) return;
    widget.onSlow?.call();
    setState(() => _slow = true);
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return MediaQuery(data: _slow ? mq.copyWith(disableAnimations: true) : mq, child: widget.child);
  }
}
