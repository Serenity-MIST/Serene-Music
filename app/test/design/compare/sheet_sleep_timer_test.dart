// Sleep timer sheet (board 04) from design-system widgets only. The Now Playing behind it is
// not rebuilt (not part of the sheet); only the sheet region is compared by eye.
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:serene_music/design/design.dart';

import '../../../tool/compare/harness.dart';

class _Ring extends CustomPainter {
  @override
  void paint(Canvas c, Size s) {
    final k = s.width / 300;
    final p = Paint()..style = PaintingStyle.stroke..strokeWidth = 16 * k..strokeCap = StrokeCap.round..color = const Color(0x1FF4F1EA);
    c.drawCircle(Offset(150 * k, 150 * k), 135 * k, p);
    p.color = SereneColors.amber;
    c.drawArc(Rect.fromCircle(center: Offset(150 * k, 150 * k), radius: 135 * k), -math.pi / 2, 2 * math.pi * (848 - 178) / 848, false, p);
  }

  @override
  bool shouldRepaint(_) => false;
}

class SleepTimerMock extends StatelessWidget {
  const SleepTimerMock({super.key});
  @override
  Widget build(BuildContext context) {
    Widget choice(Widget child, bool on) => Expanded(
          child: Container(
            height: dp(120),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: on ? SereneColors.amber : SereneColors.surface, borderRadius: SereneRadii.pill),
            child: DefaultTextStyle(style: SereneType.button.copyWith(fontSize: dp(34), color: on ? SereneColors.ground : SereneColors.ink), child: child),
          ),
        );
    return SereneScaffold(
      calm: true,
      tint: SereneColors.tint,
      body: Stack(children: [
        Positioned.fill(child: Container(color: SereneColors.scrim)),
        // The centred dialog card, built the way showSereneSheet builds it (dialog.dart).
        Center(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
            child: Material(
              key: const Key('sereneDialogCard'),
              color: SereneColors.sheet,
              borderRadius: const BorderRadius.all(Radius.circular(80 / 2.7)),
              clipBehavior: Clip.antiAlias,
              child: SheetScaffold(
            title: 'Sleep timer',
            bodyGap: dp(44),
            trailing: SecondaryButton(label: 'Turn off', onPressed: () {}, small: true, height: dp(90), sidePadding: dp(36), outlined: true),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                SizedBox(
                  width: dp(300),
                  height: dp(300),
                  child: Stack(alignment: Alignment.center, children: [
                    CustomPaint(size: Size.square(dp(300)), painter: _Ring()),
                    Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Text('23:41', style: TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w900, fontSize: dp(72), letterSpacing: -dp(72) * 0.02, color: SereneColors.ink)),
                      Text('left', style: SereneType.meta),
                    ]),
                  ]),
                ),
                SizedBox(width: dp(56)),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Music stops at 23:26', style: SereneType.rowStrong),
                    SizedBox(height: dp(14)),
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      SereneIcon(SereneIcons.waveform, size: dp(40), color: SereneColors.ink2),
                      SizedBox(width: dp(14)),
                      Expanded(child: Text('Fades out over the last minute', style: SereneType.meta)),
                    ]),
                  ]),
                ),
              ]),
              SizedBox(height: dp(52)),
              Row(children: [
                choice(const Text('15 min'), false),
                SizedBox(width: dp(20)),
                choice(const Text('30 min'), true),
                SizedBox(width: dp(20)),
                choice(const Text('45 min'), false),
                SizedBox(width: dp(20)),
                choice(const Text('60 min'), false),
              ]),
              SizedBox(height: dp(20)),
              Row(children: [
                choice(Row(mainAxisAlignment: MainAxisAlignment.center, children: [SereneIcon(SereneIcons.musicNote, size: dp(44), color: SereneColors.ink), SizedBox(width: dp(16)), const Text('End of song')]), false),
              ]),
            ]),
          ),
            ),
          ),
        ),
      ]),
    );
  }
}

void main() {
  compareTest('design-sleep-timer', () => const SleepTimerMock(), mockup: '04-sleep-timer');
}
