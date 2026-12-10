/// What the Downloads page needs to know about smart downloads, in one narrow shape.
///
/// Mapped from the core's [api.DownloadRules], [api.StorageUsage] and recommended size in ONE
/// place ([smartSettingsFrom]). One limit ([api.DownloadRules.storageLimitMb]) covers manual,
/// smart and recently played cache files.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import 'you_providers.dart';

/// Any size a person may type, in GB (one decimal place is allowed, such as 3.2).
const int minSizeGb = 1;
const int maxSizeGb = 2000;

/// What the scroll wheel offers, in GB (phones from 32 GB to 1 TB).
const List<int> wheelStepsGb = [1, 2, 3, 4, 5, 6, 8, 10, 12, 16, 20, 24, 32, 48, 64, 96, 128, 192, 256, 384, 512, 768, 1000];

/// The wheel's steps in MB: the standard steps plus any exact [extraMb] values (the current
/// limit, the recommendation), so the wheel can show them exactly. Sorted, no repeats.
List<int> wheelStepsMb([Iterable<int?> extraMb = const []]) {
  final set = <int>{for (final g in wheelStepsGb) g * 1000};
  for (final m in extraMb) {
    if (m != null && m >= minSizeGb * 1000 && m <= maxSizeGb * 1000) set.add(m);
  }
  return set.toList()..sort();
}

/// Index of the step in [stepsMb] nearest to [mb].
int nearestStepIndex(List<int> stepsMb, int mb) {
  var best = 0;
  for (var i = 1; i < stepsMb.length; i++) {
    if ((stepsMb[i] - mb).abs() < (stepsMb[best] - mb).abs()) best = i;
  }
  return best;
}

/// Index of the standard wheel step nearest to [gb].
int nearestWheelIndex(int gb) => nearestStepIndex(wheelStepsMb(), gb * 1000);

/// "3.2", "8": GB with at most one decimal, no trailing ".0".
String gbText(int mb) {
  final v = (mb / 1000).toStringAsFixed(1);
  return v.endsWith('.0') ? v.substring(0, v.length - 2) : v;
}

final _sizePattern = RegExp(r'^[0-9]{1,4}([.,][0-9])?$');

/// The typed text ("8", "3.2", "3,2") as MB, or null when it is empty, not a number with at most
/// one decimal, or outside 1..2000 GB.
int? parseSizeMb(String text) {
  final t = text.trim();
  if (t.isEmpty || !_sizePattern.hasMatch(t)) return null;
  final mb = (double.parse(t.replaceFirst(',', '.')) * 1000).round();
  return mb < minSizeGb * 1000 || mb > maxSizeGb * 1000 ? null : mb;
}

/// A calm line for text that is not a usable size (no red), or null when it is fine.
String? sizeHint(String text) {
  final t = text.trim();
  if (t.isEmpty) return 'Type a number of GB, from $minSizeGb to $maxSizeGb.';
  if (!RegExp(r'^[0-9]+([.,][0-9]*)?$').hasMatch(t)) return 'Use digits only, such as 8 or 3.2.';
  if (RegExp(r'[.,][0-9]{2,}$').hasMatch(t)) return 'One decimal at most, such as 3.2.';
  final n = double.tryParse(t.replaceFirst(',', '.'));
  if (n == null) return 'Use digits only, such as 8 or 3.2.';
  if (n > maxSizeGb) return 'That is more than $maxSizeGb GB. Try a smaller size.';
  if (n < minSizeGb) return 'Pick at least $minSizeGb GB.';
  return null;
}

/// "8 GB" or "3.2 GB" for sizes in MB, "500 MB" below 1 GB.
String sizeText(int mb) => mb >= 1000 ? '${(mb / 1000).toStringAsFixed(mb % 1000 == 0 ? 0 : 1)} GB' : '$mb MB';

class SmartDownloadsSettings {
  const SmartDownloadsSettings({required this.enabled, required this.limitMb, required this.recommendedMb, required this.usedMb, this.cacheMb = 0});
  final bool enabled;

  /// One limit for smart downloads and the recently played cache together.
  final int limitMb;

  /// The core's recommended size; null while the phone's free space is unknown (then it is not shown).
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
  // A recommendation only makes sense against known free space; without it, none is shown.
  final free = ref.watch(freeBytesProvider).value;
  final rec = free == null ? null : ref.watch(recommendedLimitProvider).value;
  return rules.whenData((r) => smartSettingsFrom(r, usage, recommendedMb: rec));
});

/// Sets the one shared limit (manual, smart and cache).
Future<void> setSmartLimitMb(WidgetRef ref, int mb) => ref.read(downloadRulesProvider.notifier).edit((c) => copyRules(c, storageLimitMb: mb));

Future<void> setSmartEnabled(WidgetRef ref, bool on) => ref.read(downloadRulesProvider.notifier).edit((c) => copyRules(c, enabled: on));
