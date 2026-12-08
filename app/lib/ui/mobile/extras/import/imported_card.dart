/// Shown on the import page when the pasted link is already a playlist in Serene.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart' show ImportedPlaylistInfo;
import '../../../../design/design.dart';
import '../../browse/nav.dart' show openPlaylist;
import 'imported_providers.dart';

class ImportedCard extends ConsumerStatefulWidget {
  const ImportedCard({super.key, required this.url, required this.info});
  final String url;
  final ImportedPlaylistInfo info;
  @override
  ConsumerState<ImportedCard> createState() => _ImportedCardState();
}

class _ImportedCardState extends ConsumerState<ImportedCard> {
  bool _busy = false;

  Future<void> _update() async {
    setState(() => _busy = true);
    try {
      final r = await ref.read(updateImportedProvider)(widget.info.playlistId);
      ref.invalidate(importedForLinkProvider(widget.url));
      if (mounted) showSereneMessage(context, updateMessage(r.added), action: 'View', onAction: () => openPlaylist(context, widget.info.playlistId));
    } catch (_) {
      if (mounted) showSereneMessage(context, "Couldn't update this playlist.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.all(dp(36)),
    decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.group),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const SereneIcon(SereneIcons.check, size: 24, color: SereneColors.amber),
            SizedBox(width: dp(20)),
            Expanded(
              child: Text(
                'Imported · ${sereneCount(widget.info.songCount, 'song')}',
                key: const ValueKey('imported-label'),
                style: SereneType.row,
              ),
            ),
          ],
        ),
        SizedBox(height: dp(8)),
        Text(widget.info.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta),
        SizedBox(height: dp(30)),
        PrimaryButton(label: _busy ? 'Updating...' : 'Update', expand: true, onPressed: _busy ? null : _update),
        SizedBox(height: dp(16)),
        SecondaryButton(
          label: 'Open playlist',
          expand: true,
          outlined: true,
          onPressed: () => openPlaylist(context, widget.info.playlistId),
        ),
      ],
    ),
  );
}
