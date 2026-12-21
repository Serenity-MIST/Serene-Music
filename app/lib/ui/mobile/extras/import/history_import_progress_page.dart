/// The listening-history import, file by file: a table with each file's name on the left
/// and how many of its songs are found on the right. Opened from Settings > History and
/// Extras > Import from a file.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/bridge/bridge.dart' as b;
import '../../../../design/design.dart';
import 'history_import_text.dart';

class HistoryImportProgressPage extends StatefulWidget {
  const HistoryImportProgressPage({super.key, required this.read});

  /// Reads the progress from the core; asked every second while the page is open.
  final Future<b.HistoryImportProgress> Function() read;

  @override
  State<HistoryImportProgressPage> createState() => _HistoryImportProgressPageState();
}

class _HistoryImportProgressPageState extends State<HistoryImportProgressPage> {
  late final Stream<b.HistoryImportProgress> _stream = pollHistoryImport(widget.read);

  @override
  Widget build(BuildContext context) {
    return SereneScaffold(
      body: StreamBuilder<b.HistoryImportProgress>(
        stream: _stream,
        builder: (context, snap) {
          final p = snap.data;
          return ListView(
            padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(30), SereneSpace.gutter, dp(40)),
            children: [
              PageHeader(title: 'Import progress', onBack: () => Navigator.of(context).maybePop()),
              SizedBox(height: dp(24)),
              if (p == null)
                SereneSkeleton(child: SereneSkeletonShape.bar(height: dp(14)))
              else ...[
                Text(historyProgressText(p) ?? 'Nothing imported yet.', key: const Key('importSummary'), style: SereneType.meta),
                SizedBox(height: dp(30)),
                if (p.files.isNotEmpty) const _HeaderRow(),
                for (final f in p.files) _FileRow(file: f),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _HeaderRow extends StatelessWidget {
  const _HeaderRow();
  @override
  Widget build(BuildContext context) {
    final s = SereneType.caption.copyWith(color: SereneColors.ink.withValues(alpha: 0.55));
    return Padding(
      padding: EdgeInsets.only(bottom: dp(10)),
      child: Row(children: [
        Expanded(child: Text('File', style: s)),
        SizedBox(width: dp(24)),
        SizedBox(width: dp(306), child: Text('Songs found', style: s)),
      ]),
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({required this.file});
  final b.HistoryImportFile file;

  @override
  Widget build(BuildContext context) {
    final f = file;
    final checked = (f.songsFound + f.songsNotFound).clamp(0, f.songs);
    final share = f.songs == 0 ? 1.0 : checked / f.songs;
    final done = checked >= f.songs;
    return Container(
      key: Key('importFile:${f.name}'),
      padding: EdgeInsets.symmetric(vertical: dp(18)),
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: SereneColors.line))),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(shortFileName(f.name), maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.caption.copyWith(color: SereneColors.ink)),
            SizedBox(height: dp(4)),
            Text('${sereneCount(f.plays, 'play')}${f.songsNotFound > 0 ? ' · ${f.songsNotFound} not found' : ''}', key: Key('importFilePlays:${f.name}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.caption.copyWith(color: SereneColors.ink.withValues(alpha: 0.55))),
          ]),
        ),
        SizedBox(width: dp(24)),
        SizedBox(
          width: dp(306),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ClipRRect(
              borderRadius: SereneRadii.pill,
              child: SizedBox(
                height: dp(10),
                child: Stack(children: [
                  const Positioned.fill(child: ColoredBox(color: SereneColors.track)),
                  Positioned.fill(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: share.clamp(0.0, 1.0),
                        heightFactor: 1,
                        child: ColoredBox(color: done ? SereneColors.ok : SereneColors.amber),
                      ),
                    ),
                  ),
                ]),
              ),
            ),
            SizedBox(height: dp(6)),
            Text(
              '${f.songsFound} / ${f.songs}',
              key: Key('importFileCount:${f.name}'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: SereneType.caption.copyWith(color: SereneColors.ink.withValues(alpha: 0.7)).tabular,
            ),
          ]),
        ),
      ]),
    );
  }
}

/// "Streaming_History_Audio_2024.json" -> "Audio 2024"; other names lose only ".json".
String shortFileName(String name) {
  var n = name.replaceAll(RegExp(r'\.json$', caseSensitive: false), '');
  n = n.replaceFirst(RegExp(r'^Streaming_?History_?', caseSensitive: false), '');
  n = n.replaceAll('_', ' ').trim();
  return n.isEmpty ? name : n;
}
