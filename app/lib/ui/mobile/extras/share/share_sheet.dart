/// The share sheet: public links to copy or send, or a picture card.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart' show ShareLink;
import '../../../../design/design.dart';
import '../extras_data.dart';
import 'share_actions.dart';
import 'share_card.dart';
import 'share_target.dart';

/// Opens the share sheet for [target].
Future<void> showShareSheet(
  BuildContext context, {
  required ShareTarget target,
}) => showSereneSheet<void>(
  context,
  builder: (c) => _ShareSheet(target: target, host: context),
);

class _ShareSheet extends ConsumerStatefulWidget {
  const _ShareSheet({required this.target, required this.host});
  final ShareTarget target;

  /// The page that opened the sheet; toasts go there.
  final BuildContext host;
  @override
  ConsumerState<_ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends ConsumerState<_ShareSheet> {
  late final Future<List<ShareLink>> _links;
  bool _drawing = false;

  @override
  void initState() {
    super.initState();
    final t = widget.target;
    _links = ref
        .read(extrasDataProvider)
        .shareLinks(t.type, t.id)
        // No links, or the core could not be asked: share plain text instead.
        .catchError((_) => <ShareLink>[]);
  }

  void _say(String m, {bool failed = false}) {
    if (!widget.host.mounted) return;
    if (failed) SereneHaptics.reject();
    showSereneMessage(widget.host, m);
  }

  Future<void> _copy(String text, String done) async {
    await ref.read(shareActionsProvider).copy(text);
    _say(done);
  }

  Future<void> _send(String text) async {
    try {
      await ref
          .read(shareActionsProvider)
          .shareText(text, subject: widget.target.title);
    } catch (_) {
      _say("Couldn't open the share menu.", failed: true);
    }
  }

  Future<void> _card() async {
    if (_drawing) return;
    setState(() => _drawing = true);
    final nav = Navigator.of(context);
    final actions = ref.read(shareActionsProvider);
    final t = widget.target;
    try {
      final png = await renderShareCard(widget.host, t);
      await actions.shareImage(png, text: t.fallbackText, subject: t.title);
      if (nav.mounted) nav.pop();
    } catch (_) {
      if (mounted) setState(() => _drawing = false);
      _say("Couldn't make the card for ${t.title}.", failed: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.target;
    return SheetScaffold(
      title: 'Share',
      subtitle: t.fallbackText,
      scrollable: true,
      child: FutureBuilder<List<ShareLink>>(
        future: _links,
        builder: (context, snap) {
          final links = snap.data ?? const <ShareLink>[];
          final loading = snap.connectionState != ConnectionState.done;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (loading)
                Padding(
                  padding: EdgeInsets.symmetric(vertical: dp(30)),
                  child: Text('Finding links...', style: SereneType.meta),
                )
              else if (links.isEmpty)
                SettingsGroup(
                  children: [
                    _LinkRow(
                      key: const ValueKey('share-text'),
                      label: 'Share as text',
                      detail: t.fallbackText,
                      onCopy: () => _copy(t.fallbackText, 'Copied ${widget.target.title}'),
                      onShare: () => _send(t.fallbackText),
                    ),
                  ],
                )
              else
                SettingsGroup(
                  children: [
                    for (final l in links)
                      _LinkRow(
                        key: ValueKey('share-link-${l.label}'),
                        label: l.label,
                        detail: l.url,
                        onCopy: () => _copy(l.url, 'Copied the link to ${widget.target.title}'),
                        onShare: () => _send('${t.fallbackText}\n${l.url}'),
                      ),
                  ],
                ),
              SizedBox(height: dp(30)),
              PrimaryButton(
                label: _drawing ? 'Making the card...' : 'Share as image card',
                icon: SereneIcons.camera,
                expand: true,
                onPressed: _drawing ? () {} : _card,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _LinkRow extends StatelessWidget {
  const _LinkRow({
    super.key,
    required this.label,
    required this.detail,
    required this.onCopy,
    required this.onShare,
  });
  final String label;
  final String detail;
  final VoidCallback onCopy;
  final VoidCallback onShare;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(horizontal: dp(44), vertical: dp(20)),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: SereneType.rowStrong),
              Text(
                detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: SereneType.meta,
              ),
            ],
          ),
        ),
        SizedBox(width: dp(16)),
        IconCircleButton(
          icon: SereneIcons.copy,
          tooltip: 'Copy $label',
          onPressed: onCopy,
        ),
        SizedBox(width: dp(16)),
        IconCircleButton(
          icon: SereneIcons.share,
          tooltip: 'Share $label',
          onPressed: onShare,
        ),
      ],
    ),
  );
}
