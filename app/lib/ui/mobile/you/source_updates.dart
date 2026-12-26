/// "Update sources by themselves": gets newer versions of the added sources
/// without a tap. On unless turned off. This device only.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/player/player_prefs.dart' show parseBoolSetting;
import '../../../core/device/device_links.dart' show appLog;
import '../../../core/player/log_safe.dart' show logSafe;
import 'sources_parts.dart' show refreshSources;
import 'you_backend.dart';

const sourceAutoUpdateKey = 'sources_auto_update';

/// How long after the last look a return to the app looks again.
const sourceUpdateEvery = Duration(hours: 6);

class SourceAutoUpdateNotifier extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async =>
      parseBoolSetting(await ref.read(youBackendProvider).getDeviceSetting(sourceAutoUpdateKey), true);

  Future<void> set(bool on) async {
    await ref.read(youBackendProvider).setDeviceSetting(sourceAutoUpdateKey, jsonEncode(on));
    state = AsyncData(on);
  }
}

final sourceAutoUpdateProvider = AsyncNotifierProvider<SourceAutoUpdateNotifier, bool>(SourceAutoUpdateNotifier.new);

/// Looks for newer sources and, when the switch is on, installs them. With it
/// off the list is only read again, so "Update" still shows. Never throws.
Future<void> updateSourcesNow(ProviderContainer container) async {
  try {
    final b = container.read(youBackendProvider);
    if (!await container.read(sourceAutoUpdateProvider.future)) {
      await b.refreshRepos();
      return;
    }
    final done = await b.updateAllPlugins();
    if (done.isEmpty) return;
    appLog('[sources] updated by themselves: ${done.map((p) => '${p.name} ${p.version}').join(', ')}');
    refreshSources(container);
  } catch (e) {
    appLog('[sources] not updated: ${logSafe('$e')}');
  }
}

/// Now, and on a return to the app after [sourceUpdateEvery].
Future<void> watchSourceUpdates(ProviderContainer container) async {
  var last = DateTime.now();
  AppLifecycleListener(onResume: () {
    final now = DateTime.now();
    if (now.difference(last) < sourceUpdateEvery) return;
    last = now;
    unawaited(updateSourcesNow(container));
  });
  await updateSourcesNow(container);
}
