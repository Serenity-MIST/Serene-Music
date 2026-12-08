import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/device/device_info.dart';
import 'package:serene_music/core/device/native_apk_installer.dart';
import 'package:serene_music/diagnostics/apk_installer.dart';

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

  tearDown(
    () => messenger.setMockMethodCallHandler(SereneDevice.channel, null),
  );

  test('the provider hands out the native installer', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(c.read(apkInstallerProvider), isA<NativeApkInstaller>());
  });

  test(
    'canInstall, openInstallSettings and deviceAbi use the channel',
    () async {
      const installer = NativeApkInstaller();
      mockDevice(
        (c) async => switch (c.method) {
          'canInstallPackages' => true,
          'deviceAbi' => 'arm64-v8a',
          _ => null,
        },
      );
      expect(await installer.canInstall(), isTrue);
      await installer.openInstallSettings();
      expect(await installer.deviceAbi(), 'arm64-v8a');
      expect(calls.map((c) => c.method), [
        'canInstallPackages',
        'openInstallPermissionSettings',
        'deviceAbi',
      ]);
    },
  );

  test('deviceAbi is null on error', () async {
    mockDevice((_) async => throw PlatformException(code: 'x'));
    expect(await const NativeApkInstaller().deviceAbi(), isNull);
  });

  test(
    'install passes the path and returns when the installer opened',
    () async {
      mockDevice((_) async => true);
      await const NativeApkInstaller().install('/cache/updates/a.apk');
      expect(calls.single.arguments, {'path': '/cache/updates/a.apk'});
    },
  );

  test('install throws a plain sentence when it fails', () async {
    mockDevice((_) async => false);
    expect(
      () => const NativeApkInstaller().install('/x.apk'),
      throwsA(
        predicate((e) => e.toString().contains("Couldn't open the installer.")),
      ),
    );
  });
}
