/// The Rust AI calls behind one overridable provider.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;

class AiBackend {
  const AiBackend();
  Future<List<api.AiKeyInfo>> keys() => api.aiKeys();
  Future<api.AiKeyInfo> addKey(api.NewAiKey key) => api.aiAddKey(newKey: key);
  Future<void> updateKey(String id, {required bool paid, required int dailyLimit}) => api.aiUpdateKey(id: id, paid: paid, dailyLimit: dailyLimit);
  Future<void> setOnline(String id, bool online) => api.aiSetOnline(id: id, online: online);
  Future<void> removeKey(String id) => api.aiRemoveKey(id: id);
  Future<void> reorder(List<String> ids) => api.aiReorderKeys(ids: ids);
  Future<String> testKey(String id) => api.aiTestKey(id: id);
  Future<api.AskResult> ask(String text, {required bool allowPaid}) => api.askSerene(text: text, allowPaid: allowPaid);
  Future<api.LyricsExplained> explainLyrics(String trackId) => api.explainLyrics(trackId: trackId);
  Future<api.AskResult> musicStory({int? year, required bool allowPaid}) => api.musicStory(year: year, allowPaid: allowPaid);
}

final aiBackendProvider = Provider<AiBackend>((_) => const AiBackend());

Duration? _noRetry(int count, Object error) => null;

final aiKeysProvider = FutureProvider.autoDispose<List<api.AiKeyInfo>>(
  (ref) => ref.watch(aiBackendProvider).keys(),
  retry: _noRetry,
);

final lyricsExplainedProvider = FutureProvider.autoDispose.family<api.LyricsExplained, String>(
  (ref, trackId) async {
    final r = await ref.watch(aiBackendProvider).explainLyrics(trackId);
    ref.keepAlive(); // asking again would use up a request
    return r;
  },
  retry: _noRetry,
);
