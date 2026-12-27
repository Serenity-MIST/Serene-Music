import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/desktop/pc_certificates.dart';
import 'package:serene_music/diagnostics/app_log.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the certificates load, also where the system already has some of them', () async {
    await trustWebCertificates(context: SecurityContext(withTrustedRoots: false));
    final both = SecurityContext(withTrustedRoots: true);
    await trustWebCertificates(context: both);
    await trustWebCertificates(context: both);
    expect(AppLog.waiting.where((l) => l.contains('web certificates')), isEmpty);
  });
}
