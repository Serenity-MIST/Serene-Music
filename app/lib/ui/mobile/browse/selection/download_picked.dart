/// "Download" in the selection tray: asks the core to download the picked songs (up to 16 at
/// a time is the core's job), asks first on mobile data, says what happened, then leaves
/// select mode. Rows show their marks as the core's download events arrive.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart';
import '../../../../design/design.dart';
import '../providers.dart';
import 'selection.dart';

/// The words after a request: "Downloading 12 songs", with "· 3 already downloaded" when some
/// were there, or "Already downloaded" when nothing new was queued.
String downloadOutcomeText(DownloadRequestOutcome out) {
  if (out.queued > 0) {
    final base = 'Downloading ${sereneCount(out.queued, 'song')}';
    return out.alreadyDownloaded > 0 ? '$base · ${out.alreadyDownloaded} already downloaded' : base;
  }
  return out.alreadyDownloaded > 0 ? 'Already downloaded' : 'Nothing to download';
}

Future<void> downloadPicked(BuildContext context, WidgetRef ref, List<String> ids) async {
  final data = ref.read(browseDataProvider);
  final clear = ref.read(selectionProvider.notifier).clear;
  try {
    var out = await data.downloadTracks(ids, false);
    if (out.needsMobileConfirmation) {
      if (!context.mounted) return;
      final ok = await showSereneSheet<bool>(
        context,
        builder: (c) => SereneDialogScaffold(
          title: 'Download over mobile data?',
          subtitle: "You're not on Wi-Fi. This may use your data plan.",
          actions: [
            SereneDialogAction('Download', () => Navigator.pop(c, true)),
            SereneDialogAction('Not now', () => Navigator.pop(c, false), kind: SereneDialogActionKind.secondary),
          ],
        ),
      );
      if (ok != true) return; // stays in select mode
      out = await data.downloadTracks(ids, true);
    }
    clear();
    refreshBrowse(ref);
    if (!context.mounted) return;
    SereneHaptics.confirm();
    showSereneMessage(context, downloadOutcomeText(out));
  } catch (_) {
    SereneHaptics.reject();
    if (context.mounted) showSereneMessage(context, "Couldn't start the download.");
  }
}
