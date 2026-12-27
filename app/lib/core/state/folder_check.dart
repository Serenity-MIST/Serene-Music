/// Looks through the person's music folders once, a while after Serene opens, so
/// songs added or removed since the last time show up by themselves.
library;

import '../bridge/bridge.dart' as api;
import '../device/device_links.dart' show appLog, hasAudioPermission;

/// Long enough for the first screens to have what they need.
const folderCheckAfter = Duration(seconds: 20);

/// False when there was nothing to look through. Without access to the music a
/// folder looks empty, and every song in it would be taken out of the library:
/// so no access, no look.
Future<bool> checkMusicFolders({
  Duration after = folderCheckAfter,
  Future<bool> Function() mayRead = hasAudioPermission,
  Future<List<api.LocalFolder>> Function() folders = api.localFolders,
  Future<api.ScanReport> Function() scan = api.scanLocalFolders,
}) async {
  await Future<void>.delayed(after);
  try {
    if ((await folders()).isEmpty || !await mayRead()) return false;
    final r = await scan();
    appLog('[folders] looked at start: ${r.filesSeen} files, ${r.added} new, ${r.updated} changed, ${r.removed} gone, ${r.errors.length} not read');
    return true;
  } catch (e) {
    appLog('[folders] not looked at: ${e.runtimeType}');
    return false;
  }
}
