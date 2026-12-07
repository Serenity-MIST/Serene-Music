import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/core/device/device_links.dart' show AudioPermission;
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;
import 'package:serene_music/ui/mobile/you/music_folders.dart';
import 'package:serene_music/ui/mobile/you/you_providers.dart';
import 'package:serene_music/ui/mobile/you/you_backend.dart';
import 'package:serene_music/design/design.dart';

import 'fakes.dart';

void main() {
  scanLineTests();
  StaggerIn.enabled = false;
  void tall(WidgetTester t) {
    t.view.physicalSize = const Size(1080, 3000);
    t.view.devicePixelRatio = 2.5;
    addTearDown(t.view.reset);
  }

  Widget page(FakeBackend b, {FolderPicker? picker, AudioPermission perm = AudioPermission.granted}) => ProviderScope(
    overrides: [
      youBackendProvider.overrideWithValue(b),
      ...testStateOverrides,
      audioPermissionProvider.overrideWithValue(() async => perm),
      if (picker != null) folderPickerProvider.overrideWithValue(picker),
    ],
    child: MaterialApp(theme: sereneTheme(), home: const Scaffold(body: SingleChildScrollView(child: MusicFoldersSection()))),
  );

  testWidgets('add a folder lists it and scans', (t) async {
    tall(t);
    final b = FakeBackend();
    await t.pumpWidget(page(b, picker: () async => '/storage/emulated/0/Music'));
    await t.pump();
    expect(find.text('No music folders yet'), findsOneWidget);
    await t.tap(find.byKey(const Key('addFolder')));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(b.calls, containsAll(['addFolder:/storage/emulated/0/Music', 'scan']));
    expect(find.text('Music'), findsOneWidget);
    expect(find.text('No songs found in this folder.'), findsOneWidget);
    expect(find.textContaining('Android settings'), findsNothing);
  });

  testWidgets('the settings action opens app settings', (t) async {
    tall(t);
    final b = FakeBackend();
    var opened = 0;
    await t.pumpWidget(ProviderScope(
      overrides: [
        youBackendProvider.overrideWithValue(b),
        ...testStateOverrides,
        audioPermissionProvider.overrideWithValue(() async => AudioPermission.permanentlyDenied),
        openAppSettingsProvider.overrideWithValue(() async => opened++),
        folderPickerProvider.overrideWithValue(() async => '/m/Rock'),
      ],
      child: MaterialApp(theme: sereneTheme(), home: const Scaffold(body: SingleChildScrollView(child: MusicFoldersSection()))),
    ));
    await t.pump();
    await t.tap(find.byKey(const Key('addFolder')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text(musicAccessSettingsMessage), findsOneWidget);
    await t.tap(find.text('Settings'));
    await t.pump();
    expect(opened, 1);
    expect(b.calls.where((c) => c.startsWith('addFolder')), isEmpty);
  });

  testWidgets('remove asks first, then removes the folder', (t) async {
    tall(t);
    final b = FakeBackend()..folders = [const api.LocalFolder(path: '/m/Rock', addedAt: 1, fileCount: 3)];
    await t.pumpWidget(page(b));
    await t.pump();
    expect(find.text('Rock'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('removeFolder:/m/Rock')));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    await t.tap(find.widgetWithText(PrimaryButton, 'Remove').last);
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(b.calls, contains('removeFolder:/m/Rock'));
    expect(find.text('Rock'), findsNothing);
  });

  testWidgets('scan again runs the scan', (t) async {
    tall(t);
    final b = FakeBackend()..folders = [const api.LocalFolder(path: '/m/Rock', addedAt: 1, fileCount: 3)];
    await t.pumpWidget(page(b));
    await t.pump();
    await t.tap(find.byKey(const Key('rescanFolders')));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(b.calls, contains('scan'));
  });

  testWidgets('music access denied says so and adds nothing', (t) async {
    tall(t);
    final b = FakeBackend();
    await t.pumpWidget(page(b, picker: () async => '/m/Rock', perm: AudioPermission.denied));
    await t.pump();
    await t.tap(find.byKey(const Key('addFolder')));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text(musicAccessDeniedMessage), findsOneWidget);
    expect(b.calls.where((c) => c.startsWith('addFolder') || c == 'scan'), isEmpty);
  });

  testWidgets('music access blocked for good points to Android settings and adds nothing', (t) async {
    tall(t);
    final b = FakeBackend();
    await t.pumpWidget(page(b, picker: () async => '/m/Rock', perm: AudioPermission.permanentlyDenied));
    await t.pump();
    await t.tap(find.byKey(const Key('addFolder')));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text(musicAccessSettingsMessage), findsOneWidget);
    expect(b.calls.where((c) => c.startsWith('addFolder')), isEmpty);
  });

  testWidgets('scan again without music access does not scan', (t) async {
    tall(t);
    final b = FakeBackend()..folders = [const api.LocalFolder(path: '/m/Rock', addedAt: 1, fileCount: 3)];
    await t.pumpWidget(page(b, perm: AudioPermission.denied));
    await t.pump();
    await t.tap(find.byKey(const Key('rescanFolders')));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text(musicAccessDeniedMessage), findsOneWidget);
    expect(b.calls, isNot(contains('scan')));
  });

  testWidgets('a picker that cannot run says so calmly', (t) async {
    tall(t);
    final b = FakeBackend();
    await t.pumpWidget(page(b, picker: () async => throw const FolderPickerMissing()));
    await t.pump();
    await t.tap(find.byKey(const Key('addFolder')));
    await t.pump();
    expect(find.text(folderPickerMessage), findsOneWidget);
    expect(b.calls.where((c) => c.startsWith('addFolder')), isEmpty);
  });
}

void scanLineTests() {
  test('a scan that sees no files points to Android music access', () {
    const none = api.ScanReport(folders: 1, filesSeen: 0, added: 0, updated: 0, removed: 0, errors: []);
    const some = api.ScanReport(folders: 1, filesSeen: 9, added: 0, updated: 0, removed: 0, errors: []);
    expect(describeScan(none), 'No songs found in this folder.');
    expect(describeScan(some), 'Nothing new found');
  });
}
