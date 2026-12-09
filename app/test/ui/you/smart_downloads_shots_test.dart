// Pictures of the Downloads page and the size dialog at 360 dp, normal and 1.3x text, made-up data.
// They are written to build/screens and copied to plans/phone-shots/downloads-040/.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/ui/mobile/you/downloads_page.dart';
import 'package:serene_music/ui/mobile/you/storage_size_dialog.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;
import 'package:serene_music/ui/mobile/you/you_providers.dart';

import '../../../tool/compare/harness.dart' show screensDir;
import 'fakes.dart';
import 'render360.dart';

class _ShotBackend extends FakeBackend {
  _ShotBackend() {
    rules = copyRules(rules, storageLimitMb: 12000);
    downloads = [
      const api.DownloadItem(trackId: 'Paper Harbour', origin: api.DownloadOrigin.smart, status: api.DownloadStatus.downloading, bytesDone: 3000000, bytesTotal: 9000000, attempts: 0, requestedAt: 1),
      const api.DownloadItem(trackId: 'Low Tide Letters', origin: api.DownloadOrigin.smart, status: api.DownloadStatus.queued, bytesDone: 0, attempts: 0, requestedAt: 2),
      const api.DownloadItem(trackId: 'Lantern Season', origin: api.DownloadOrigin.smart, status: api.DownloadStatus.queued, bytesDone: 0, attempts: 0, requestedAt: 3),
    ];
  }
  @override
  Stream<api.DownloadEvent> downloadEvents() => const Stream.empty();
  @override
  Future<api.Track?> getTrack(String id) async => api.Track(id: id, title: id, artists: const [], artistDisplay: 'Made-up Artist', genres: const [], credits: const [], isLocal: false);
  @override
  Future<api.StorageUsage> storageUsage() async => const api.StorageUsage(manualBytes: 1000000000, smartBytes: 3100000000, cacheBytes: 1100000000, limitBytes: 12000000000, files: 212, mobileBytesThisMonth: 600000000);
}

class _OpenDialog extends ConsumerStatefulWidget {
  const _OpenDialog();
  @override
  ConsumerState<_OpenDialog> createState() => _OpenDialogState();
}

class _OpenDialogState extends ConsumerState<_OpenDialog> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(showStorageSizeDialog(context, currentMb: 12000, recommendedMb: 8000));
    });
  }

  @override
  Widget build(BuildContext context) => const DownloadsPage();
}

Widget _page(Widget child) => ProviderScope(
  overrides: [
    ...hostOverrides(_ShotBackend()),
  ],
  child: Scaffold(body: SafeArea(child: child)),
);

void _copy(String name) {
  final dir = Directory('../plans/phone-shots/downloads-040')..createSync(recursive: true);
  File('$screensDir/$name.png').copySync('${dir.path}/$name.png');
}

void main() {
  StaggerIn.enabled = false;
  testWidgets('shots: downloads page', (t) async {
    await render360(t, 's2-downloads-page', _page(const DownloadsPage()), height: 2600);
    _copy('s2-downloads-page');
  });
  testWidgets('shots: downloads page 1.3x', (t) async {
    await render360(t, 's2-downloads-page-1.3x', _page(const DownloadsPage()), height: 3200, textScale: 1.3);
    _copy('s2-downloads-page-1.3x');
  });
  testWidgets('shots: size dialog', (t) async {
    await render360(t, 's2-size-dialog', _page(const _OpenDialog()), height: 1600);
    _copy('s2-size-dialog');
  });
  testWidgets('shots: size dialog 1.3x', (t) async {
    await render360(t, 's2-size-dialog-1.3x', _page(const _OpenDialog()), height: 1600, textScale: 1.3);
    _copy('s2-size-dialog-1.3x');
  });
}
