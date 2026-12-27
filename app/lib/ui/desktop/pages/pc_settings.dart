/// Settings: every section in a list at the left, the one that is open beside it.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/desktop/desktop_window.dart';
import '../../../design/design.dart';
import '../../../design/desktop/pc_kit.dart';
import '../../mobile/ask/ai_settings_page.dart';
import '../../mobile/you/about_section.dart' show AboutPage;
import '../../mobile/you/downloads_page.dart';
import '../../mobile/you/playback_page.dart' show PlaybackPage;
import '../../mobile/you/setting_anchor.dart';
import '../../mobile/you/settings_page.dart' show SettingsPage;
import '../../mobile/you/settings_registry_page.dart' show RegistryPage;
import '../../mobile/you/settings_search.dart';
import '../../mobile/you/sources_page.dart';
import '../../mobile/you/you_common.dart';
import '../../mobile/you/your_data_page.dart';
import '../pc_icons.dart';
import '../pc_nav.dart';

enum PcPart {
  playback('Playback', SereneIcons.playOutline, 'quality volume sound equaliser alarm'),
  downloads('Downloads', SereneIcons.download, 'offline storage space'),
  sources('Music sources', PcIcons.sources, 'plugins repos servers order'),
  pc('This PC', SereneIcons.desktop, 'window tray close keyboard shortcuts'),
  look('Look and feel', SereneIcons.sparkles, 'home layout moving background motion'),
  lyrics('Lyrics', SereneIcons.lyrics, 'timing words contrast'),
  library('Library', SereneIcons.folder, 'folders files artists'),
  history('History and stats', PcIcons.history, 'plays import'),
  ai('AI', SereneIcons.sparkles, 'keys ask serene gemini chatgpt claude'),
  data('Your data', SereneIcons.sync, 'sync backup restore private session hidden blocked account'),
  about('About', SereneIcons.info, 'version updates logs');

  const PcPart(this.title, this.icon, this.words);
  final String title;
  final SereneIconData icon;

  /// Other words it is found by.
  final String words;

  Widget page() => switch (this) {
    playback => const PlaybackPage(),
    downloads => const DownloadsPage(),
    sources => const SourcesPage(),
    pc => const PcSettingsPage(),
    look || lyrics || library || history => RegistryPage(pageId: name),
    ai => const AiSettingsPage(),
    data => const YourDataPage(),
    about => const AboutPage(),
  };
}

/// The settings page for a page the shared code opens, or null when it is not one.
PcSettings? pcSettingsFor(Widget page) => switch (page) {
  SettingsPage() => const PcSettings(),
  SettingJump(:final id, :final child) => switch (pcSettingsFor(child)) {
    final PcSettings s => PcSettings(section: s.section, jump: id),
    null => null,
  },
  PlaybackPage(:final highlight) => PcSettings(jump: highlight),
  DownloadsPage() => const PcSettings(section: PcPart.downloads),
  SourcesPage() => const PcSettings(section: PcPart.sources),
  PcSettingsPage() => const PcSettings(section: PcPart.pc),
  AiSettingsPage() => const PcSettings(section: PcPart.ai),
  YourDataPage() => const PcSettings(section: PcPart.data),
  AboutPage(:final highlight) => PcSettings(section: PcPart.about, jump: highlight),
  RegistryPage(:final pageId, :final highlight) => switch (_partOf(pageId)) {
    final PcPart p => PcSettings(section: p, jump: highlight),
    null => null,
  },
  _ => null,
};

PcPart? _partOf(String pageId) => PcPart.values.where((p) => p.name == pageId).firstOrNull;

/// What a search for [q] finds: a section, or a setting in it.
List<({PcPart part, String title, String? id})> findSettings(String q) {
  final words = q.toLowerCase().split(' ').where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return const [];
  return [
    for (final p in PcPart.values)
      if (words.every('${p.title} ${p.words}'.toLowerCase().contains)) (part: p, title: p.title, id: null),
    for (final r in searchIndex(q))
      if (!r.isPage)
        if (_partOf(r.page) case final p?) (part: p, title: r.resultTitle, id: r.id),
  ];
}

class PcSettings extends ConsumerStatefulWidget {
  const PcSettings({super.key, this.section = PcPart.playback, this.child, this.jump});
  final PcPart section;

  /// A page opened from the section (the play order, one source).
  final Widget? child;

  /// The setting to scroll to and light up.
  final String? jump;

  @override
  ConsumerState<PcSettings> createState() => _PcSettingsState();
}

class _PcSettingsState extends ConsumerState<PcSettings> {
  final _find = TextEditingController();

  @override
  void dispose() {
    _find.dispose();
    super.dispose();
  }

  void _open(PcSettings s) => ref.read(pcNavProvider).open(s);

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: PcColors.content,
    child: LayoutBuilder(
      builder: (context, box) {
        final found = findSettings(_find.text);
        final searching = _find.text.trim().isNotEmpty;
        final page = widget.child ?? widget.section.page();
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: px(220),
              decoration: BoxDecoration(border: Border(right: BorderSide(color: PcColors.line, width: px(1)))),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(px(20), px(22), px(12), px(14)),
                    child: Text('Settings', style: PcType.page),
                  ),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: px(12)),
                    child: PcField(
                      controller: _find,
                      hint: 'Find a setting',
                      icon: SereneIcons.search,
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) {
                        final f = findSettings(_find.text).firstOrNull;
                        if (f != null) _open(PcSettings(section: f.part, jump: f.id));
                      },
                    ),
                  ),
                  SizedBox(height: px(10)),
                  Expanded(
                    child: PcScroll(builder: (context, scroll) => ListView(controller: scroll, 
                      padding: EdgeInsets.symmetric(horizontal: px(8)),
                      children: [
                        if (!searching)
                          for (final p in PcPart.values) _Part(p, p.title, on: p == widget.section, onTap: () => _open(PcSettings(section: p)))
                        else if (found.isEmpty)
                          Padding(padding: EdgeInsets.all(px(12)), child: Text('No setting matches that.', style: PcType.meta))
                        else
                          for (final f in found) _Part(f.part, f.title, under: f.id == null ? null : f.part.title, onTap: () => _open(PcSettings(section: f.part, jump: f.id))),
                      ],
                    )),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(left: px(40) - SereneSpace.gutter, top: px(14)),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: LayoutBuilder(
                    builder: (context, room) {
                      final w = room.maxWidth.clamp(0.0, px(1000) + SereneSpace.gutter * 2);
                      return SizedBox(
                        width: w,
                        child: MediaQuery(
                          data: MediaQuery.of(context).copyWith(size: Size(w, room.maxHeight), padding: EdgeInsets.zero, viewPadding: EdgeInsets.zero),
                          child: OwnBackHidden(child: widget.jump == null ? page : SettingJump(id: widget.jump, child: page)),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

class _Part extends StatelessWidget {
  const _Part(this.part, this.title, {this.under, this.on = false, required this.onTap});
  final PcPart part;
  final String title;
  final String? under;
  final bool on;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: px(2)),
    child: PcTap(
      onTap: onTap,
      selected: on,
      color: on ? PcColors.selected : SereneColors.transparent,
      child: SizedBox(
        height: px(under == null ? 36 : 48),
        child: Row(
          children: [
            Container(width: px(3), height: px(16), decoration: BoxDecoration(color: on ? SereneColors.ink : null, borderRadius: BorderRadius.circular(px(2)))),
            SizedBox(width: px(9)),
            SereneIcon(part.icon, size: px(16), color: SereneColors.ink),
            SizedBox(width: px(12)),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.cell),
                  if (under != null) Text(under!, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.meta),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

const pcShortcuts = <(String, String)>[
  ('Play or pause', 'Space'),
  ('Next song', 'Ctrl + Right'),
  ('Previous song', 'Ctrl + Left'),
  ('Louder or quieter', 'Ctrl + Up or Down'),
  ('Mute', 'Ctrl + M'),
  ('Like the song that is playing', 'Ctrl + L'),
  ('Search', 'Ctrl + F'),
  ('Now Playing', 'Ctrl + P'),
  ('Mini player', 'Ctrl + Shift + M'),
  ('Queue', 'Ctrl + U'),
  ('Lyrics', 'Ctrl + Shift + L'),
  ('New playlist', 'Ctrl + N'),
  ('Settings', 'Ctrl + Comma'),
  ('Back and forward', 'Alt + Left or Right'),
  ('Choose every song in a list', 'Ctrl + A'),
  ('Song menu', 'Shift + F10'),
];

/// Settings, This PC: the window, and the keyboard shortcuts.
class PcSettingsPage extends StatefulWidget {
  const PcSettingsPage({super.key});
  @override
  State<PcSettingsPage> createState() => _PcSettingsPageState();
}

class _PcSettingsPageState extends State<PcSettingsPage> {
  bool _tray = DesktopWindow.keepsInTray;
  bool _withPc = false;

  @override
  void initState() {
    super.initState();
    unawaited(_readWithPc());
  }

  Future<void> _readWithPc() async {
    try {
      final on = await DesktopWindow.opensWithPc();
      if (mounted) setState(() => _withPc = on);
    } catch (_) {/* not on Windows: stays off */}
  }

  Future<void> _setWithPc(bool on) async {
    final (withPc, tray) = (_withPc, _tray);
    setState(() {
      _withPc = on;
      if (on) _tray = true;
    });
    try {
      await DesktopWindow.setOpensWithPc(on);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _withPc = withPc;
        _tray = tray;
      });
      showSereneMessage(context, "Couldn't change that setting.");
    }
  }

  Future<void> _set(bool on) async {
    final was = _withPc;
    setState(() {
      _tray = on;
      if (!on) _withPc = false;
    });
    try {
      await DesktopWindow.keepInTray(on);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _tray = !on;
        _withPc = was;
      });
      showSereneMessage(context, "Couldn't change that setting.");
    }
  }

  @override
  Widget build(BuildContext context) => YouPage(
    title: 'This PC',
    children: [
      const PcGroupName('Window'),
      PcGroup(
        children: [ToggleRow(title: 'Keep playing when the window is closed', subtitle: 'Serene stays beside the clock. When this is off, closing the window quits.', value: _tray, onChanged: _set),
          ToggleRow(title: 'Open when the PC starts', subtitle: 'Serene waits beside the clock and no window opens.', value: _withPc, onChanged: _setWithPc),
        ],
      ),
      const PcGroupName('Keyboard shortcuts'),
      PcGroup(
        children: [
          for (final (what, keys) in pcShortcuts)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: px(16), vertical: px(9)),
              child: Row(children: [Expanded(child: Text(what, style: PcType.cell)), Text(keys, style: PcType.meta)]),
            ),
        ],
      ),
    ],
  );
}
