/// What an import found: matched count, songs not found, songs to check
/// (board 04). A focused task: no nav, one Done pill at the bottom.
library;

import 'package:flutter/material.dart';

import '../../../../core/bridge/bridge.dart' show Track, ImportMiss, ImportReport;
import '../../../../design/design.dart';
import '../../browse/nav.dart' show openPlaylist, pushFocused;
import '../../browse/pages/search_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../browse/list_tools.dart' show foldText;
import '../../browse/providers.dart' show browseDataProvider;
import '../../playing/source_sheet.dart' show SourceSheet;
import '../../browse/widgets.dart' show PageFrame;

/// Names the app a link came from ("Spotify"), or null when unknown.
String? importSourceName(String url) {
  final u = url.toLowerCase();
  if (u.contains('spotify')) return 'Spotify';
  if (u.contains('music.youtube') || u.contains('youtube') || u.contains('youtu.be')) return 'YouTube';
  if (u.contains('apple.com')) return 'Apple Music';
  if (u.contains('deezer')) return 'Deezer';
  if (u.contains('soundcloud')) return 'SoundCloud';
  if (u.contains('tidal')) return 'Tidal';
  return null;
}

class ImportReportPage extends StatefulWidget {
  const ImportReportPage({super.key, required this.report, this.onOpenPlaylist});
  final ImportReport report;

  /// Defaults to opening the playlist page in Browse.
  final void Function(BuildContext context, String playlistId)? onOpenPlaylist;

  @override
  State<ImportReportPage> createState() => _ImportReportPageState();
}

class _ImportReportPageState extends State<ImportReportPage> {
  /// Not found songs shown before "+ N more".
  static const _preview = 3;
  bool _showAll = false;

  static void _open(BuildContext context, String id) {
    final nav = Navigator.of(context);
    nav.pop();
    openPlaylist(nav.context, id);
  }

  /// The playlist's own row for [m]: a song that wasn't found keeps its name there.
  Future<Track?> _rowOf(ImportMiss m) async {
    final id = widget.report.playlistId;
    if (id == null || id.isEmpty) return null;
    try {
      final data = ProviderScope.containerOf(context, listen: false).read(browseDataProvider);
      final want = foldText(m.title);
      final songs = [for (final i in await data.playlistItems(id)) i.track];
      return songs.where((t) => foldText(t.title) == want).firstOrNull ??
          songs.where((t) => m.reason.startsWith('matched "${t.title}" by ')).firstOrNull;
    } catch (_) {
      return null;
    }
  }

  /// Which upload is this song? The pick counts for the song in the playlist.
  /// Without its row (removed since), a search.
  Future<void> _search(ImportMiss m) async {
    final song = await _rowOf(m);
    if (!mounted) return;
    if (song != null) {
      return showSereneSheet<void>(
        context,
        builder: (_) => SourceSheet(
          track: song,
          title: 'Which one is it?',
          onPicked: () {
            if (mounted) showSereneMessage(context, 'Using that one from now on');
          },
        ),
      );
    }
    final q = [m.title, ...m.artists].where((s) => s.isNotEmpty).join(' ');
    pushFocused(context, SearchPage(initialQuery: q));
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.report;
    final id = r.playlistId;
    final found = (r.matched + r.uncertain.length).clamp(0, r.total);
    final progress = r.total == 0 ? 0.0 : found / r.total;
    final source = importSourceName(r.sourceUrl);
    final hidden = _showAll ? 0 : (r.notFound.length - _preview).clamp(0, r.notFound.length);
    final shown = r.notFound.length - hidden;

    return PageFrame(
      tint: SereneColors.ground,
      child: Column(
        children: [
          Expanded(
            child: ListView(
              padding: EdgeInsets.only(top: dp(30), bottom: dp(40)),
              children: [
                PageHeader(title: 'Import report', onBack: () => Navigator.of(context).maybePop()),
                Padding(
                  padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(20), SereneSpace.gutter, 0),
                  child: Text(
                    '"${r.title}"${source == null ? '' : ' from $source'} · matched song by song',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: SereneType.meta,
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(44), SereneSpace.gutter, 0),
                  child: Row(
                    children: [
                      SizedBox(
                        width: dp(300),
                        height: dp(300),
                        child: Center(
                          child: ProgressRing(
                        progress: progress,
                        size: dp(292),
                        stroke: dp(22),
                        trackColor: SereneColors.fillStrong,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '$found',
                              key: const ValueKey('report-matched'),
                              style: SereneType.hero.copyWith(fontSize: dp(80), height: 1, letterSpacing: dp(80) * -0.02),
                            ),
                            SizedBox(height: dp(6)),
                            Text('of ${r.total} found', style: SereneType.meta),
                          ],
                        ),
                          ),
                        ),
                      ),
                      SizedBox(width: dp(56)),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _Legend(SereneColors.ok, '${r.matched} matched'),
                            SizedBox(height: dp(26)),
                            _Legend(SereneColors.warn, '${r.uncertain.length} to check'),
                            SizedBox(height: dp(26)),
                            _Legend(SereneColors.bad, '${r.notFound.length} not found'),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                for (final w in r.warnings)
                  Padding(
                    padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(24), SereneSpace.gutter, 0),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SereneIcon(SereneIcons.info, size: dp(44), color: SereneColors.warn),
                        SizedBox(width: dp(16)),
                        Expanded(child: Text(w, style: SereneType.meta)),
                      ],
                    ),
                  ),
                if (!r.complete)
                  Padding(
                    padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(24), SereneSpace.gutter, 0),
                    child: Text(
                      'Only part of the playlist could be read.',
                      style: SereneType.meta.copyWith(color: SereneColors.warn),
                    ),
                  ),
                if (r.uncertain.isNotEmpty) ...[
                  const _Section('Check this one', top: 48),
                  for (final m in r.uncertain)
                    _MissRow(
                      miss: m,
                      uncertain: true,
                      action: 'Check',
                      onAction: () => _search(m),
                    ),
                ],
                _Section('Not found', top: r.uncertain.isEmpty ? 48 : 36),
                if (r.notFound.isEmpty)
                  Padding(
                    padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(8), SereneSpace.gutter, 0),
                    child: Text('Every song was found.', style: SereneType.meta),
                  )
                else ...[
                  for (final m in r.notFound.take(shown))
                    _MissRow(miss: m, action: 'Find', onAction: () => _search(m)),
                  if (hidden > 0)
                    Padding(
                      padding: EdgeInsets.fromLTRB(SereneSpace.gutter + dp(124), dp(14), SereneSpace.gutter, 0),
                      child: SereneTextButton('+ $hidden more', onPressed: () => setState(() => _showAll = true), tone: TextButtonTone.ink, strong: false),
                    ),
                ],
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(16), SereneSpace.gutter, dp(100)),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (id != null && id.isNotEmpty) ...[
                  SecondaryButton(
                    label: 'Open playlist',
                    expand: true,
                    onPressed: () => (widget.onOpenPlaylist ?? _open)(context, id),
                  ),
                  SizedBox(height: dp(18)),
                ],
                SizedBox(
                  height: dp(120),
                  child: PrimaryButton(
                    label: 'Done',
                    expand: true,
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend(this.color, this.text);
  final Color color;
  final String text;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Container(width: dp(24), height: dp(24), decoration: BoxDecoration(shape: BoxShape.circle, color: color)),
      SizedBox(width: dp(18)),
      Flexible(child: Text(text, style: SereneType.row)),
    ],
  );
}

class _Section extends StatelessWidget {
  const _Section(this.text, {required this.top});
  final String text;
  final double top;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(top), SereneSpace.gutter, dp(8)),
    child: Text(text, style: SereneType.section),
  );
}

/// One song from the report: cover or note disc, title, artist or reason, a small pill.
class _MissRow extends StatelessWidget {
  const _MissRow({required this.miss, required this.action, required this.onAction, this.uncertain = false});
  final ImportMiss miss;
  final bool uncertain;
  final String action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final artists = miss.artists.join(', ');
    final second = uncertain
        ? Row(
            children: [
              Container(
                width: dp(18),
                height: dp(18),
                decoration: BoxDecoration(shape: BoxShape.circle, color: SereneColors.warn),
              ),
              SizedBox(width: dp(8)),
              Flexible(
                child: Text(
                  miss.reason.isEmpty ? 'Low confidence match' : miss.reason,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: SereneType.meta,
                ),
              ),
            ],
          )
        : artists.isEmpty && miss.reason.isEmpty
            ? null
            : Text(
                artists.isEmpty ? miss.reason : artists,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: SereneType.meta,
              );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
      // At least 120 px tall, and taller when the text is bigger.
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: dp(120)),
        child: Row(
          children: [
            uncertain
                ? const CoverArt(gradient: SereneCovers.dust, size: SereneSpace.rowCover)
                : CoverArt(
                    color: SereneColors.surface2,
                    size: SereneSpace.rowCover,
                    icon: SereneIcons.musicNoteAlt,
                    iconColor: SereneColors.ink3,
                    iconSize: dp(44),
                  ),
            SizedBox(width: dp(28)),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(miss.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row),
                  if (second != null) Padding(padding: EdgeInsets.only(top: dp(2)), child: second),
                ],
              ),
            ),
            SizedBox(width: dp(28)),
            SerenePillButton(label: action, kind: ButtonKind.secondary, small: true, onPressed: onAction),
          ],
        ),
      ),
    );
  }
}
