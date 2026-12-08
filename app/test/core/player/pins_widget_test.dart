import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/pins_widget.dart';

void main() {
  artTests();
  test('the pins file has a count and one entry per pin', () {
    final text = pinsWidgetJson(const [
      PinWidgetItem(kind: 'playlist', id: 'p1', title: 'Road trip'),
      PinWidgetItem(kind: 'album', id: 'a1', title: 'Blue', subtitle: 'Joni'),
    ]);
    final v = jsonDecode(text) as Map<String, dynamic>;
    expect(v['count'], 2);
    expect(v['pins'][0], {'kind': 'playlist', 'id': 'p1', 'title': 'Road trip', 'art': null});
    expect(v['pins'][1]['subtitle'], 'Joni');
  });

  test('writes pins_widget.json into the folder', () async {
    final dir = await Directory.systemTemp.createTemp('pins');
    final f = await writePinsWidgetJson(const [], dir: dir);
    expect(f, isNotNull);
    expect(jsonDecode(await f!.readAsString())['count'], 0);
    await dir.delete(recursive: true);
  });
}

void artTests() {
  test('art is null when not cached, and the file is still written', () async {
    final dir = await Directory.systemTemp.createTemp('pins-art');
    final f = await writePinsWidgetJson(
      const [PinWidgetItem(kind: 'playlist', id: 'p', title: 'T', artUrl: '')],
      dir: dir,
    );
    final v = jsonDecode(await f!.readAsString()) as Map<String, dynamic>;
    expect(v['pins'][0].containsKey('art'), true);
    expect(v['pins'][0]['art'], isNull);
    await dir.delete(recursive: true);
  });

  test('a local cover path is passed through when the file exists', () async {
    final dir = await Directory.systemTemp.createTemp('pins-art2');
    final cover = File('${dir.path}${Platform.pathSeparator}c.jpg')
      ..writeAsBytesSync([1]);
    expect(await cachedCoverPath(cover.path), cover.path);
    expect(await cachedCoverPath('/nope/missing.jpg'), isNull);
    await dir.delete(recursive: true);
  });
}
