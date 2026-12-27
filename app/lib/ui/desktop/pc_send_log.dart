/// The small window "Send Serene log" in the Start menu opens, for when Serene
/// itself won't start. It needs no core, no player and no account: it only
/// reads the log files, sends them and shows the code.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../design/design.dart';
import '../../design/desktop/pc_kit.dart';
import '../../diagnostics/app_version.dart';
import '../../diagnostics/log_bundle.dart';
import '../../diagnostics/log_sender.dart';

/// What the Start menu starts Serene with (windows/installer.iss, runner/main.cpp).
const sendLogArgument = '--send-log';

Future<String> _sendNow() async {
  final file = await buildLogBundle(
    appVersion: await loadAppVersion(),
    coreVersion: 'not started (sent from the Start menu)',
    sources: const [],
    outDir: await getTemporaryDirectory(),
    // This window writes no log of its own.
    flush: () async {},
  );
  return sendLog(file);
}

class PcSendLogApp extends StatelessWidget {
  const PcSendLogApp({super.key, this.send = _sendNow, this.close = _close});
  final Future<String> Function() send;
  final void Function() close;
  static void _close() => exit(0);

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Send Serene log',
    debugShowCheckedModeBanner: false,
    theme: sereneTheme(),
    home: Scaffold(backgroundColor: SereneColors.ground, body: _SendLog(send: send, close: close)),
  );
}

class _SendLog extends StatefulWidget {
  const _SendLog({required this.send, required this.close});
  final Future<String> Function() send;
  final void Function() close;
  @override
  State<_SendLog> createState() => _SendLogState();
}

class _SendLogState extends State<_SendLog> {
  bool _busy = false, _copied = false;
  String? _code, _error;

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      _code = await widget.send();
    } on LogSendFailure catch (e) {
      _error = e.message;
    } catch (_) {
      _error = 'The log could not be read. Try again';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _code!));
    if (mounted) setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.all(px(24)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
              Text(_code == null ? 'Send Serene log' : 'Log sent', style: PcType.page.copyWith(fontSize: px(20))),
              SizedBox(height: px(10)),
              Text(
                _code == null
                    ? 'For when Serene does not open. It puts the log online for $logKeptDays days and gives you a code to pass on.'
                    : 'Pass on this code. Only someone with the code can read the log, and it is deleted after $logKeptDays days.',
                style: PcType.row.copyWith(height: 1.45),
              ),
              SizedBox(height: px(20)),
              if (_code != null) SelectableText(_code!, key: const Key('logCode'), style: PcType.page.copyWith(fontSize: px(24))),
              if (_error != null) Text(_error!, key: const Key('sendLogError'), style: PcType.row),
              ],
            ),
          ),
        ),
        SizedBox(height: px(16)),
        Row(
          children: [
            if (_code == null)
              PcButton(_busy ? 'Sending...' : 'Send log', key: const Key('sendLog'), strong: true, onTap: _busy ? null : _go)
            else
              PcButton(_copied ? 'Copied' : 'Copy code', strong: true, onTap: _copy),
            SizedBox(width: px(8)),
            PcButton('Close', quiet: true, onTap: widget.close),
          ],
        ),
      ],
    ),
  );
}
