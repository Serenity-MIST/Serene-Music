/// Private session: while on, plays are not recorded.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ui/mobile/browse/pages/home/other_device_card.dart' show remoteLinkProvider;
import '../bridge/bridge.dart' as api;

class PrivateSessionNotifier extends AsyncNotifier<bool> {
  @override
  Future<bool> build() => api.isPrivateSession();

  Future<void> set(bool on) async {
    await api.setPrivateSession(on_: on);
    state = AsyncData(on);
    unawaited(ref.read(remoteLinkProvider)()?.privateChanged());
  }
}

final privateSessionProvider =
    AsyncNotifierProvider<PrivateSessionNotifier, bool>(
      PrivateSessionNotifier.new,
    );
