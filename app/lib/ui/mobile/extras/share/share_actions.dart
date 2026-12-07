/// The three things the share sheet does on the phone. Behind a provider so
/// tests can swap in a fake instead of opening the Android share sheet.
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

abstract class ShareActions {
  Future<void> copy(String text);
  Future<void> shareText(String text, {String? subject});

  /// Writes the PNG to a temp file and shares it.
  Future<void> shareImage(Uint8List png, {String? text, String? subject});
}

class PlatformShareActions implements ShareActions {
  const PlatformShareActions();

  @override
  Future<void> copy(String text) => Clipboard.setData(ClipboardData(text: text));

  @override
  Future<void> shareText(String text, {String? subject}) =>
      SharePlus.instance.share(ShareParams(text: text, subject: subject));

  @override
  Future<void> shareImage(Uint8List png, {String? text, String? subject}) async {
    final dir = await getTemporaryDirectory();
    final file = File(
      '${dir.path}${Platform.pathSeparator}serene-share-${DateTime.now().millisecondsSinceEpoch}.png',
    );
    await file.writeAsBytes(png, flush: true);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'image/png')],
        text: text,
        subject: subject,
      ),
    );
  }
}

final shareActionsProvider = Provider<ShareActions>(
  (ref) => const PlatformShareActions(),
);
