// A picked photo always reaches Core as a plain file path.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/ui/mobile/browse/pages/playlist/cover_source.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('cover_src'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('a content:// path is copied to a temp file first', () async {
    final out = await plainPickedPath(
      path: 'content://media/external/images/42.png',
      readBytes: () async => Uint8List.fromList([1, 2, 3]),
      tempDir: () async => Directory('${tmp.path}/t'),
    );
    expect(out.contains('://'), isFalse);
    expect(out.startsWith('${tmp.path}/t'), isTrue);
    expect(File(out).readAsBytesSync(), [1, 2, 3]);
  });

  test('a plain existing file path passes through unchanged', () async {
    final f = File('${tmp.path}${Platform.pathSeparator}pic.jpg')..writeAsBytesSync([9]);
    var read = false;
    final out = await plainPickedPath(
      path: f.path,
      readBytes: () async {
        read = true;
        return Uint8List(0);
      },
      tempDir: () async => Directory('${tmp.path}/t'),
    );
    expect(out, f.path);
    expect(read, isFalse);
  });

  test('a file:// path becomes a plain path; a missing file is copied from its bytes', () async {
    final f = File('${tmp.path}${Platform.pathSeparator}pic.jpg')..writeAsBytesSync([9]);
    expect(await plainPickedPath(path: Uri.file(f.path).toString(), readBytes: () async => Uint8List(0), tempDir: () async => tmp), f.path);
    final out = await plainPickedPath(
      path: '${tmp.path}${Platform.pathSeparator}gone.jpg',
      readBytes: () async => Uint8List.fromList([7]),
      tempDir: () async => Directory('${tmp.path}/t'),
    );
    expect(File(out).readAsBytesSync(), [7]);
  });

  test('coverForCore keeps urls and cover:// names and strips file://', () {
    expect(coverForCore('https://x/y.jpg'), 'https://x/y.jpg');
    expect(coverForCore('cover://lantern'), 'cover://lantern');
    expect(coverForCore('/data/a.jpg'), '/data/a.jpg');
    expect(coverForCore(Uri.file('/data/a b.jpg').toString()), Uri.file('/data/a b.jpg').toFilePath());
    expect(coverForCore(null), isNull);
  });
}
