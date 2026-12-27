import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/core/state/folder_check.dart';

void main() {
  const folder = api.LocalFolder(path: '/music', fileCount: 1, addedAt: 0);
  var scans = 0;
  Future<bool> check({List<api.LocalFolder> folders = const [folder], bool access = true, bool broken = false}) => checkMusicFolders(
    after: Duration.zero,
    mayRead: () async => access,
    folders: () async => folders,
    scan: () async {
      scans++;
      if (broken) throw StateError('x');
      return const api.ScanReport(folders: 1, filesSeen: 3, added: 1, updated: 0, removed: 0, errors: []);
    },
  );
  setUp(() => scans = 0);

  test('looks through the folders once', () async {
    expect(await check(), isTrue);
    expect(scans, 1);
  });
  test('no folders, nothing to look at', () async {
    expect(await check(folders: const []), isFalse);
    expect(scans, 0);
  });
  test('without music access it never looks: an unreadable folder seems empty', () async {
    expect(await check(access: false), isFalse);
    expect(scans, 0);
  });
  test('a look that goes wrong stops nothing', () async => expect(await check(broken: true), isFalse));
}
