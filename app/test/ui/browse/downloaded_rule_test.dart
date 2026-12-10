// "Downloaded" means songs the person keeps: recently played cache songs do not count.
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/ui/mobile/browse/data.dart';

DownloadItem item(String id, DownloadOrigin origin, {String? reason}) => DownloadItem(
  trackId: id,
  origin: origin,
  smartReason: reason,
  status: DownloadStatus.done,
  bytesDone: 1,
  attempts: 0,
  requestedAt: 0,
);

void main() {
  test('a manual download and a promoted song count; a cache song does not', () {
    final all = [
      item('manual', DownloadOrigin.manual),
      item('cache', DownloadOrigin.smart, reason: 'cache'),
      item('promoted', DownloadOrigin.smart, reason: 'liked'),
    ];
    final kept = [for (final d in all) if (!isCacheDownload(d)) d.trackId];
    expect(kept, ['manual', 'promoted']);
    expect(kept.length, 2);
  });

  test('a smart song with no reason is not a cache song', () {
    expect(isCacheDownload(item('x', DownloadOrigin.smart)), isFalse);
    expect(isCacheDownload(item('x', DownloadOrigin.manual, reason: 'cache')), isFalse);
  });
}
