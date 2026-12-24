/// Settings › This PC: the window, and the keyboard shortcuts.
library;

import 'package:flutter/material.dart';

import '../../../core/desktop/desktop_window.dart';
import '../../../design/design.dart';
import '../../mobile/you/you_common.dart';
import '../pc_kit.dart';

const pcShortcuts = <(String, String)>[
  ('Play or pause', 'Space'),
  ('Next song', 'Ctrl + Right'),
  ('Previous song', 'Ctrl + Left'),
  ('Louder or quieter', 'Ctrl + Up or Down'),
  ('Mute', 'Ctrl + M'),
  ('Like the song that is playing', 'Ctrl + L'),
  ('Search', 'Ctrl + F'),
  ('Now Playing', 'Ctrl + P'),
  ('Queue', 'Ctrl + U'),
  ('Lyrics', 'Ctrl + Shift + L'),
  ('New playlist', 'Ctrl + N'),
  ('Settings', 'Ctrl + Comma'),
  ('Back and forward', 'Alt + Left or Right'),
  ('Choose every song in a list', 'Ctrl + A'),
  ('Song menu', 'Shift + F10'),
];

class PcSettingsPage extends StatefulWidget {
  const PcSettingsPage({super.key});
  @override
  State<PcSettingsPage> createState() => _PcSettingsPageState();
}

class _PcSettingsPageState extends State<PcSettingsPage> {
  bool _tray = DesktopWindow.keepsInTray;

  Future<void> _set(bool on) async {
    setState(() => _tray = on);
    try {
      await DesktopWindow.keepInTray(on);
    } catch (_) {
      if (!mounted) return;
      setState(() => _tray = !on);
      showSereneMessage(context, "Couldn't change that setting.");
    }
  }

  @override
  Widget build(BuildContext context) => YouPage(
    title: 'This PC',
    children: [
      const GroupLabel('Window', compact: true),
      SettingsGroup(
        children: [ToggleRow(title: 'Keep playing in the tray', subtitle: 'Closing the window hides Serene beside the clock. Off, closing it quits.', value: _tray, onChanged: _set)],
      ),
      const GroupLabel('Keyboard shortcuts'),
      SettingsGroup(
        children: [
          for (final (what, keys) in pcShortcuts)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: px(18), vertical: px(8)),
              child: Row(children: [Expanded(child: Text(what, style: PcType.row)), Text(keys, style: PcType.meta)]),
            ),
        ],
      ),
    ],
  );
}
