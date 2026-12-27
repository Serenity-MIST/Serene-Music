/// The web's certificate authorities, brought along on a PC.
///
/// Windows fetches these only when one of its own programs first needs one.
/// Dart only looks at the ones already there, so on a PC that has not met a
/// site's authority yet every picture from that site failed ("Handshake error").
/// The core has its own list, which is why music and search did work.
library;

import 'dart:io';

import 'package:flutter/services.dart' show AssetBundle, rootBundle;

import '../../diagnostics/app_log.dart' show AppLog;
import '../player/log_safe.dart';

/// Mozilla's list, from the Python package certifi 2026.11.20 (MPL 2.0).
const certificatesAsset = 'assets/certs/cacert.pem';

/// Adds them to the ones Windows has. Call it before anything goes online.
Future<void> trustWebCertificates({SecurityContext? context, AssetBundle? bundle}) async {
  try {
    final pem = await (bundle ?? rootBundle).load(certificatesAsset);
    (context ?? SecurityContext.defaultContext).setTrustedCertificatesBytes(pem.buffer.asUint8List(pem.offsetInBytes, pem.lengthInBytes));
  } catch (e) {
    AppLog.line('app', 'the web certificates could not be added: ${logReason(e)}');
  }
}
