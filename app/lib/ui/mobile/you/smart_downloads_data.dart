/// What the Downloads page needs to know about smart downloads, in one narrow shape.
///
/// Mapped from the core's [api.DownloadRules], [api.StorageUsage] and recommended size in ONE
/// place ([smartSettingsFrom]). One limit ([api.DownloadRules.storageLimitMb]) covers manual,
/// smart and recently played cache files.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import 'you_providers.dart';

/// Any size a person may type, in whole GB.
const int minSizeGb = 1;
const int maxSizeGb = 2000;

/// What the scroll wheel offers, in GB (phones from 32 GB to 1 TB).
const List<int> wheelStepsGb = [1, 2, 3, 4, 5, 6, 8, 10, 12, 16, 20, 24, 32, 48, 64, 96, 128, 192, 256, 384, 512, 768, 1000];

/// Index of the wheel step nearest to [gb].
int nearestWheelIndex(int gb) {
  var best = 0;
  for (var i = 1; i < wheelStepsGb.length; i++) {
    if ((wheelStepsGb[i] - gb).abs() < (wheelStepsGb[best] - gb).abs()) best = i;
  }
  return best;
}

/// The typed text as whole GB, or null when it is empty, not a whole number, or outside 1..2000.
int? parseSizeGb(String text) {
  final t = text.trim();
  if (t.isEmpty || !RegExp(r'^\d{1,6}$').hasMatch(t)) return null;
  final n = int.parse(t);
  return n < minSizeGb || n > maxSizeGb ? null : n;
}

/// A calm line for text that is not a usable size (no red), or null when it is fine.
String? sizeHint(String text) {
  final t = text.trim();
  if (t.isEmpty) return 'Type a whole number of GB, from $minSizeGb to $maxSizeGb.';
  if (!RegExp(r'^\d+$').hasMatch(t)) return 'Use digits only, in whole GB.';
  final n = int.tryParse(t);
  if (n == null || n > maxSizeGb) return 'That is more than $maxSizeGb GB. Try a smaller size.';
  if (n < minSizeGb) return 'Pick at least $minSizeGb GB.';
  return null;
}

/// "8 GB" for whole GB sizes in MB, "500 MB" below 1 GB.
String sizeText(int mb) => mb >= 1000 ? '${(mb / 1000).toStringAsFixed(mb % 1000 == 0 ? 0 : 1)} GB' : '$mb MB';

class SmartDownloadsSettings {
  const SmartDownloadsSettings({required this.enabled, required this.limitMb, required this.recommendedMb, required this.usedMb, this.cacheMb = 0});
  final bool enabled;

  /// One limit for smart downloads and the recently played cache together.
  final int limitMb;

  /// The core's recommended size; null until the phone's free space is known (then it is not shown).
  final int? recommendedMb;

  /// Manual plus smart downloads plus the cache.
  final int usedMb;

  /// The recently played part of [usedMb].
  final int cacheMb;

  double get usedFraction => limitMb <= 0 ? 0 : (usedMb / limitMb).clamp(0.0, 1.0);
}

/// THE one storage total: songs you downloaded + smart downloads + recently played cache.
/// This is what the one storage limit covers; Settings and the Downloads page both show it.
int storageUsedBytes(api.StorageUsage u) => (u.manualBytes + u.smartBytes + u.cacheBytes).toInt();

/// [storageUsedBytes] in whole MB, as the Downloads page and the Settings row both show it.
int storageUsedMb(api.StorageUsage u) => (storageUsedBytes(u) / 1e6).round();

/// THE mapping from the core's types. usedMb = manual + smart + cache bytes.
SmartDownloadsSettings smartSettingsFrom(api.DownloadRules rules, api.StorageUsage? usage, {int? recommendedMb}) => SmartDownloadsSettings(
  enabled: rules.enabled,
  limitMb: rules.storageLimitMb,
  recommendedMb: recommendedMb,
  usedMb: usage == null ? 0 : storageUsedMb(usage),
  cacheMb: usage == null ? 0 : (usage.cacheBytes / 1e6).round(),
);

final smartDownloadsProvider = Provider.autoDispose<AsyncValue<SmartDownloadsSettings>>((ref) {
  final rules = ref.watch(downloadRulesProvider);
  final usage = ref.watch(storageUsageProvider).value;
  final rec = ref.watch(recommendedLimitProvider).value;
  return rules.whenData((r) => smartSettingsFrom(r, usage, recommendedMb: rec));
});

/// Sets the one shared limit (manual, smart and cache).
Future<void> setSmartLimitMb(WidgetRef ref, int mb) => ref.read(downloadRulesProvider.notifier).edit((c) => copyRules(c, storageLimitMb: mb));

Future<void> setSmartEnabled(WidgetRef ref, bool on) => ref.read(downloadRulesProvider.notifier).edit((c) => copyRules(c, enabled: on));
