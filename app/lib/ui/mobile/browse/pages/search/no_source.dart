/// A Search result tapped with no music source installed: say so, and offer the way to
/// add one (Settings, Music sources), instead of failing without a word.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/bridge/bridge.dart';
import '../../../../../design/design.dart';
import '../../../you/sources_page.dart' show SourcesPage;
import '../../../you/you_common.dart' show pushYou;
import '../../../you/you_providers.dart' show installedPluginsProvider;
import '../../providers.dart' show downloadedIdsProvider;

const noSourceMessage = 'Add a music source to play this';

/// True (after showing the message) when [t] can't play for want of a source: no
/// enabled source is installed and the song is neither on this phone nor downloaded.
/// If the plugin list can't be read it returns false and lets playback try.
Future<bool> explainNoSource(BuildContext context, WidgetRef ref, Track t) async {
  if (t.isLocal) return false;
  final dl = ref.read(downloadedIdsProvider).value ?? const <String>{};
  if (dl.contains(t.id)) return false;
  try {
    final plugins = await ref.read(installedPluginsProvider.future);
    if (plugins.any((p) => p.enabled)) return false;
  } catch (_) {
    return false;
  }
  if (!context.mounted) return true;
  SereneHaptics.reject();
  showSereneMessage(
    context,
    noSourceMessage,
    action: 'Add a source',
    onAction: () => pushYou<void>(context, const SourcesPage()),
  );
  return true;
}
