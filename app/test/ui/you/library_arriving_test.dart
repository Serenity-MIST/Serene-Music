import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/ui/mobile/you/library_arriving.dart';
import 'package:serene_music/ui/mobile/you/you_backend.dart';

import 'fakes.dart';

class _Live extends FakeBackend {
  final events = StreamController<api.SyncEvent>.broadcast();
  @override
  Stream<api.SyncEvent> syncEvents() => events.stream;
}

api.SyncEvent progress(String label, double f) => api.SyncEvent(kind: api.SyncEventKind.progress, tables: const [], label: label, fraction: f);
api.SyncEvent phase(api.SyncPhase p) => api.SyncEvent(
      kind: api.SyncEventKind.status,
      tables: const [],
      status: api.SyncStatus(phase: p, pendingChanges: 0, failedChanges: 0, roundRunning: false),
    );

void main() {
  testWidgets('the line follows the download and goes when it ends or stops', (t) async {
    final b = _Live();
    await t.pumpWidget(ProviderScope(
      overrides: [youBackendProvider.overrideWithValue(b)],
      child: const MaterialApp(home: Scaffold(body: LibraryArrivingLine())),
    ));
    final line = find.byKey(const Key('libraryArriving'));
    Future<void> send(api.SyncEvent e) async {
      b.events.add(e);
      await t.pump();
      await t.pump();
    }

    await t.pump();
    expect(line, findsNothing);
    await send(progress('Uploading the snapshot', 0.4));
    expect(line, findsNothing);
    await send(progress('Getting your library', 0.609));
    expect(find.text('Getting your library, 60%'), findsOneWidget);
    await send(phase(api.SyncPhase.syncing));
    expect(line, findsOneWidget);
    await send(phase(api.SyncPhase.offline));
    expect(line, findsNothing);
    await send(progress('Getting your play history', 0.8));
    expect(find.text('Getting your play history, 80%'), findsOneWidget);
    await send(progress('Getting your play history', 1));
    expect(line, findsNothing);
  });
}
