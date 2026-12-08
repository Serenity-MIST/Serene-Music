import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/device/app_updates_native.dart';
import 'package:serene_music/core/device/device_info.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];

  void mockDevice(Future<Object?> Function(MethodCall) handler) {
    calls.clear();
    messenger.setMockMethodCallHandler(SereneDevice.channel, (c) {
      calls.add(c);
      return handler(c);
    });
  }

  tearDown(() {
    messenger.setMockMethodCallHandler(SereneDevice.channel, null);
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      null,
    );
  });

  test('canInstallPackages passes the native answer through', () async {
    mockDevice((_) async => true);
    expect(await canInstallPackages(), isTrue);
    expect(calls.single.method, 'canInstallPackages');
    mockDevice((_) async => false);
    expect(await canInstallPackages(), isFalse);
  });

  test('canInstallPackages is false on null or error', () async {
    mockDevice((_) async => null);
    expect(await canInstallPackages(), isFalse);
    mockDevice((_) async => throw PlatformException(code: 'x'));
    expect(await canInstallPackages(), isFalse);
  });

  test(
    'openInstallPermissionSettings calls native and swallows errors',
    () async {
      mockDevice((_) async => null);
      await openInstallPermissionSettings();
      expect(calls.single.method, 'openInstallPermissionSettings');
      mockDevice((_) async => throw PlatformException(code: 'x'));
      await openInstallPermissionSettings();
    },
  );

  test('installApk sends the path and returns the result', () async {
    mockDevice((_) async => true);
    expect(await installApk('/cache/updates/a.apk'), isTrue);
    expect(calls.single.method, 'installApk');
    expect(calls.single.arguments, {'path': '/cache/updates/a.apk'});
    mockDevice((_) async => false);
    expect(await installApk('/cache/updates/a.apk'), isFalse);
  });

  test('installApk is false when native reports an error', () async {
    mockDevice((_) async => throw PlatformException(code: 'install_failed'));
    expect(await installApk('/x.apk'), isFalse);
  });

  test('updatesDir resolves to <cache>/updates and creates it', () async {
    final tmp = await Directory.systemTemp.createTemp('serene_updates_test');
    addTearDown(() => tmp.delete(recursive: true));
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (c) async => c.method == 'getTemporaryDirectory' ? tmp.path : null,
    );
    expect(updatesDirName, 'updates');
    final d = await updatesDir();
    expect(d.path, '${tmp.path}${Platform.pathSeparator}updates');
    expect(d.existsSync(), isTrue);
  });
}
