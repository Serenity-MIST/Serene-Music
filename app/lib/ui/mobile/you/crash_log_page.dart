import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/desktop/device_word.dart';
import '../../../design/design.dart';
import '../../../diagnostics/crash_log.dart';
import 'data_parts.dart';
import 'you_common.dart';

/// Where the page reads from. Defaults to the log set up at start-up.
final crashLogProvider = Provider<CrashLog?>((ref) => CrashLog.instance);

final crashEntriesProvider = FutureProvider.autoDispose<List<CrashEntry>>(
  (ref) async => await ref.watch(crashLogProvider)?.read() ?? const <CrashEntry>[],
);

/// Settings > Your data > Crash log. Stays on this phone; Share is your choice.
class CrashLogPage extends ConsumerWidget {
  const CrashLogPage({super.key});

  Future<bool> _confirmClear(BuildContext context) async {
    final r = await showSereneSheet<bool>(
      context,
      builder: (c) => SheetScaffold(
        title: 'Clear the crash log?',
        subtitle: 'This removes every entry from this $deviceWord.',
        child: Column(children: [
          PrimaryButton(label: 'Clear', expand: true, onPressed: () => Navigator.of(c).pop(true)),
          SizedBox(height: SereneFit.realDp(c, SereneSizes.gapGroup)),
          SecondaryButton(label: 'Cancel', expand: true, onPressed: () => Navigator.of(c).pop(false)),
        ]),
      ),
    );
    return r ?? false;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final log = ref.watch(crashLogProvider);
    final entries = ref.watch(crashEntriesProvider);
    final list = entries.value ?? const <CrashEntry>[];
    return DataFrame(
      title: 'Crash log',
      subtitle: 'Kept on this $deviceWord only. Nothing is sent anywhere.',
      children: [
        if (entries.isLoading && !entries.hasValue)
          const Column(children: [SkeletonRow(), SkeletonRow(opacity: 0.75)])
        else if (list.isEmpty)
          const EmptyState(title: 'No crashes logged', message: 'If Serene ever fails, the details show up here.')
        else ...[
          Wrap(spacing: SereneFit.realDp(context, SereneSizes.chipGap), runSpacing: SereneFit.realDp(context, SereneSizes.chipGap), children: [
            SereneChip(label: 'Copy', onTap: () async {
              await Clipboard.setData(ClipboardData(text: await log!.asText()));
              if (context.mounted) showSereneMessage(context, 'Copied');
            }),
            SereneChip(label: 'Share', onTap: () => guarded(context, () async {
              final f = await log!.exportFile();
              if (f == null) return;
              await SharePlus.instance.share(ShareParams(files: [XFile(f.path)], subject: 'Serene crash log'));
            })),
            SereneChip(label: 'Clear', onTap: () async {
              final all = providersOf(context);
              if (!await _confirmClear(context)) return;
              await log!.clear();
              all.invalidate(crashEntriesProvider);
            }),
          ]),
          SizedBox(height: SereneFit.realDp(context, SereneSizes.gapGroup)),
          SettingsGroup(children: [
            for (final e in list)
              Padding(
                padding: EdgeInsets.symmetric(horizontal: SereneFit.realDp(context, 20), vertical: SereneFit.realDp(context, 14)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${formatDate(e.time.millisecondsSinceEpoch)} ${_clock(e.time)} · v${e.version}', style: SereneType.meta),
                  SizedBox(height: dp(8)),
                  Text(e.error, maxLines: 6, overflow: TextOverflow.ellipsis, style: SereneType.rowStrong),
                  SizedBox(height: dp(8)),
                  Text(e.stack, maxLines: 8, overflow: TextOverflow.ellipsis, style: SereneType.meta),
                ]),
              ),
          ]),
        ],
      ],
    );
  }
}

String _clock(DateTime t) {
  final l = t.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(l.hour)}:${two(l.minute)}';
}
