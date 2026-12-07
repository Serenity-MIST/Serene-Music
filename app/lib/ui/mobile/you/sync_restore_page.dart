// ignore_for_file: use_build_context_synchronously
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import 'account_sheet.dart';
import 'data_parts.dart';
import 'sync_page.dart';
import 'you_backend.dart';
import 'you_common.dart';
import 'you_providers.dart';

/// Restore on a new device: three steps (sign in, restore, done), the logo and one
/// amber button. Step one shows as done once you are signed in; step two once restored.
class RestoreNewDevicePage extends ConsumerStatefulWidget {
  const RestoreNewDevicePage({super.key});
  @override
  ConsumerState<RestoreNewDevicePage> createState() => _RestoreNewDevicePageState();
}

/// Mockup px: the amber button top, and where the page body starts under the status bar.
const double _buttonTop = 1446;
const double _bodyTop = 80;

class _RestoreNewDevicePageState extends ConsumerState<RestoreNewDevicePage> {
  bool _busy = false;
  bool _restored = false;

  Future<void> _restore(bool signedIn, api.AuthSession? session) async {
    if (_busy) return;
    if (!signedIn) {
      await showAccountSheet(context, ref, session: session);
      return;
    }
    if (!await confirmSheet(context, 'Restore everything?', 'Sources, settings, library and where you left off come back from your account.', 'Restore everything')) return;
    if (!mounted) return;
    setState(() => _busy = true);
    final ok = await guarded(context, () async => toast(context, describeRestore(await ref.read(youBackendProvider).restoreEverything())));
    if (mounted) {
      setState(() {
        _busy = false;
        if (ok) _restored = true;
      });
    }
    refreshSync(ref);
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(builtInSyncProvider)) return const DataFrame(title: 'Restore on a new device', children: [SyncOffNote(top: 40)]);
    final session = ref.watch(authSessionProvider).value;
    final signedIn = session != null;
    Widget meta(String t, {Color? color, TextAlign align = TextAlign.center}) => Text(t, textAlign: align, style: SereneType.meta.copyWith(color: color));

    return SereneScaffold(
      tint: SereneColors.ground,
      body: StaggerIn(
        index: 0,
        offset: const Offset(0, 40),
        child: LayoutBuilder(builder: (context, box) {
          // Pinned like the mockup: the button top sits at 1155 px, the two text lines just above it.
          final buttonTop = dp(_buttonTop - _bodyTop);
          return Stack(children: [
            Positioned.fill(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(30), SereneSpace.gutter, dp(60)),
                child: Column(children: [
                  SizedBox(height: dp(20)),
                  SereneLogo(size: dp(110)),
                  SizedBox(height: dp(26)),
                  Text('Welcome back', textAlign: TextAlign.center, style: SereneType.title),
                  SizedBox(height: dp(12)),
                  meta('Sign in, then restore everything.'),
                  SizedBox(height: dp(56)),
                  _Steps(done1: signedIn, done2: _restored),
                  SizedBox(height: dp(60)),
                  _Viewfinder(signedIn: signedIn),
                ]),
              ),
            ),
            Positioned(
              left: SereneSpace.gutter,
              right: SereneSpace.gutter,
              bottom: box.maxHeight - buttonTop + dp(44),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                meta(session?.email != null ? 'Signed in as ${session!.email}' : signedIn ? 'Signed in' : 'Not signed in yet'),
                SizedBox(height: dp(52)),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: dp(40)),
                  child: meta('Sources, settings, library, playlists, stats and where you left off all come back.', color: SereneColors.ink),
                ),
              ]),
            ),
            Positioned(
              left: SereneSpace.gutter,
              right: SereneSpace.gutter,
              top: buttonTop,
              child: DataPillButton(
                label: _busy ? 'Restoring...' : signedIn ? 'Restore everything' : 'Sign in',
                icon: signedIn ? SereneIcons.refresh : SereneIcons.logout,
                amber: true,
                height: 150,
                textStyle: TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w900, fontSize: dp(44), height: 1.0, color: SereneColors.ground),
                onTap: () => _restore(signedIn, session),
              ),
            ),
          ]);
        }),
      ),
    );
  }
}

/// The three steps: numbered circles joined by a line. Done is ink with a tick,
/// the current one is amber.
class _Steps extends StatelessWidget {
  const _Steps({required this.done1, required this.done2});
  final bool done1;
  final bool done2;

  @override
  Widget build(BuildContext context) {
    Widget step(int n, String label, {required bool done, required bool now}) => SizedBox(
      width: dp(220),
      child: Column(children: [
        SizedBox(
          width: dp(96),
          height: dp(96),
          child: Stack(clipBehavior: Clip.none, children: [
            Positioned(left: -dp(10), top: -dp(10), child: Container(width: dp(116), height: dp(116), decoration: const BoxDecoration(shape: BoxShape.circle, color: SereneColors.ground))),
            Container(
              decoration: BoxDecoration(shape: BoxShape.circle, color: done ? SereneColors.ink : now ? SereneColors.amber : SereneColors.surface2),
              alignment: Alignment.center,
              child: done
                  ? SereneIcon(SereneIcons.check, size: dp(44), color: SereneColors.ground)
                  : Text('$n', style: TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w700, fontSize: dp(38), height: 1.0, color: now ? SereneColors.ground : SereneColors.ink2)),
            ),
          ]),
        ),
        SizedBox(height: dp(18)),
        Text(label, textAlign: TextAlign.center, style: SereneType.meta.copyWith(color: now ? SereneColors.ink : SereneColors.ink2, fontWeight: now ? FontWeight.w700 : FontWeight.w400)),
      ]),
    );

    final current = !done1 ? 1 : !done2 ? 2 : 3;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: dp(40)),
      child: Stack(children: [
        Positioned(left: dp(110), right: dp(110), top: dp(46), height: dp(4), child: DecoratedBox(decoration: BoxDecoration(color: SereneColors.ringTrack, borderRadius: BorderRadius.circular(dp(2))))),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          step(1, 'Sign in', done: done1, now: current == 1),
          step(2, 'Restore', done: done2, now: current == 2),
          step(3, 'Done', done: false, now: current == 3),
        ]),
      ]),
    );
  }
}

/// The round ring code with the logo in the middle. The orange outer ring and the tick
/// badge show once you are signed in; before that the outer ring is in the track colour.
class _Viewfinder extends StatelessWidget {
  const _Viewfinder({required this.signedIn});
  final bool signedIn;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: dp(560),
    height: dp(560),
    child: Stack(clipBehavior: Clip.none, children: [
      Positioned.fill(child: CustomPaint(painter: _RingCodePainter(signedIn))),
      Positioned(left: dp(225), top: dp(225), child: SereneLogo(size: dp(110))),
      if (signedIn)
        Positioned(
          right: dp(6),
          bottom: dp(6),
          child: Container(
            key: const Key('restoreTick'),
            width: dp(120) + dp(24),
            height: dp(120) + dp(24),
            decoration: const BoxDecoration(shape: BoxShape.circle, color: SereneColors.ground),
            alignment: Alignment.center,
            child: Container(
              width: dp(120),
              height: dp(120),
              decoration: const BoxDecoration(shape: BoxShape.circle, color: SereneColors.amber),
              alignment: Alignment.center,
              child: SereneIcon(SereneIcons.check, size: dp(60), color: SereneColors.ground),
            ),
          ),
        ),
    ]),
  );
}

class _RingCodePainter extends CustomPainter {
  const _RingCodePainter(this.signedIn);
  final bool signedIn;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 560);
    const c = Offset(280, 280);
    canvas.drawCircle(c, 280, Paint()..color = SereneColors.groundRaised);
    canvas.drawCircle(c, 262, Paint()..style = PaintingStyle.stroke..strokeWidth = 10..color = signedIn ? SereneColors.amber : SereneColors.ringTrack);
    void ring(double r, List<double> dash, double rotDeg, double opacity) {
      final p = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 16
        ..strokeCap = StrokeCap.round
        ..color = SereneColors.ink.withValues(alpha: opacity);
      final total = 2 * math.pi * r;
      var pos = 0.0;
      var i = 0;
      while (pos < total) {
        final len = dash[i % dash.length];
        if (i.isEven) {
          canvas.drawArc(Rect.fromCircle(center: c, radius: r), rotDeg * math.pi / 180 + pos / r, math.min(len, total - pos) / r, false, p);
        }
        pos += len;
        i++;
      }
    }

    ring(212, const [40, 22, 8, 30, 70, 22, 16, 26, 8, 34, 52, 20], 0, .9);
    ring(176, const [10, 26, 56, 20, 22, 30, 8, 22, 64, 26], 40, .75);
    ring(140, const [30, 24, 8, 20, 46, 26, 14, 30], 110, .6);
    canvas.drawCircle(c, 96, Paint()..color = SereneColors.surface2);
  }

  @override
  bool shouldRepaint(_RingCodePainter old) => old.signedIn != signedIn;
}
