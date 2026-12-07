/// Private session: while on, plays are not recorded.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../bridge/bridge.dart' as api;

class PrivateSessionNotifier extends AsyncNotifier<bool> {
  @override
  Future<bool> build() => api.isPrivateSession();

  Future<void> set(bool on) async {
    await api.setPrivateSession(on_: on);
    state = AsyncData(on);
  }
}

final privateSessionProvider =
    AsyncNotifierProvider<PrivateSessionNotifier, bool>(
      PrivateSessionNotifier.new,
    );
