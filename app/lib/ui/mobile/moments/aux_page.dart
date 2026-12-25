/// Pass the aux: passengers scan a code and add songs from their own phones.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/desktop/desktop.dart';
import '../../../core/desktop/device_word.dart';
import '../../../design/design.dart';
import '../you/you_common.dart' show plainError;
import 'common.dart';
import 'core_hooks.dart';
import 'qr.dart';

class AuxPage extends ConsumerStatefulWidget {
  const AuxPage({super.key});
  @override
  ConsumerState<AuxPage> createState() => _AuxPageState();
}

class _AuxPageState extends ConsumerState<AuxPage> {
  bool _on = false;
  bool _busy = true;
  String? _url;
  String? _error;

  @override
  void initState() {
    super.initState();
    _read();
    // It turns itself off after a while: the switch must follow.
    _check = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_on && !_busy) _read();
    });
  }

  Timer? _check;

  @override
  void dispose() {
    _check?.cancel();
    super.dispose();
  }

  Future<void> _run(Future<void> Function(GuestServer g)? job) async {
    final g = ref.read(guestServerProvider);
    if (mounted) setState(() => _busy = true);
    String? error;
    var on = false;
    String? url;
    try {
      if (job != null) await job(g);
      on = await g.isOn();
      url = on ? await g.url() : null;
    } catch (e) {
      error = plainError(e);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _on = on;
      _url = url;
      _error = error;
    });
  }

  Future<void> _read() => _run(null);

  @override
  Widget build(BuildContext context) {
    final available = ref.watch(guestServerProvider).available;
    return MomentPage(title: 'Pass the aux', children: [
      Text('Passengers add songs to your queue from their own phones. They need no app and no account.', style: SereneType.row),
      Note(isDesktop
          ? 'Their phones must be on the same network as this PC. Then they scan the code. If Windows asks whether Serene may use the network, allow it, or their phones can’t reach this PC.'
          : 'First they join your hotspot, or the Wi-Fi this phone is on. Then they scan the code.', top: 24),
      if (!available)
        const Note("This isn't available on this $deviceWord.", top: 24)
      else ...[
        SizedBox(height: dp(24)),
        SettingsGroup(children: [
          ToggleRow(
            key: const Key('auxSwitch'),
            title: 'Let passengers add songs',
            subtitle: _on ? 'On. It turns itself off after 3 hours' : 'Off',
            value: _on,
            onChanged: _busy ? null : (v) => _run((g) => v ? g.start() : g.stop()),
          ),
        ]),
        if (_error != null) Note(_error!, top: 24),
        if (_on && _url == null) ...[
          Note(isDesktop ? 'Connect this PC to a network, then try again.' : 'Turn on your hotspot, or join a Wi-Fi network, then try again.', top: 24),
          SecondaryButton(label: 'Try again', expand: true, onPressed: _busy ? null : _read),
        ],
        if (_on && _url != null) ...[
          SizedBox(height: dp(48)),
          Center(child: QrImage(_url!)),
          SizedBox(height: dp(24)),
          Center(child: SelectableText(_url!, key: const Key('auxUrl'), textAlign: TextAlign.center, style: SereneType.meta)),
        ],
      ],
      const Heading('What they can do'),
      Text('Search, and add up to 5 songs each. They see what plays next.', style: SereneType.row),
      const Note("They can't skip, pause, or see your playlists and history. Anyone on the same Wi-Fi who has the code can add songs."),
    ]);
  }
}

/// [text] as a QR code: always black on white with a quiet edge, so any camera reads it.
class QrImage extends StatelessWidget {
  const QrImage(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: 'Code to scan',
    child: Container(
      width: 240,
      height: 240,
      color: const Color(0xFFFFFFFF),
      child: CustomPaint(painter: _QrPainter(QrCode.encode(text).modules)),
    ),
  );
}

class _QrPainter extends CustomPainter {
  const _QrPainter(this.modules);
  final List<List<bool>> modules;

  @override
  void paint(Canvas canvas, Size size) {
    final n = modules.length + 8; // four light squares on every side
    final cell = size.shortestSide / n;
    final dark = Paint()
      ..color = const Color(0xFF000000)
      ..isAntiAlias = false;
    for (var r = 0; r < modules.length; r++) {
      for (var c = 0; c < modules.length; c++) {
        if (modules[r][c]) canvas.drawRect(Rect.fromLTWH((c + 4) * cell, (r + 4) * cell, cell, cell), dark);
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.modules != modules;
}
