/// A bare screen for trying the player, queue, sleep timer, audio settings
/// and alarm on the phone. Plain Material widgets on purpose (no design system).
library;

import 'dart:io';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../alarm/alarm.dart';
import '../bridge/bridge.dart' as api;
import '../bridge/bridge.dart'
    show AudioSettings, RepeatMode, StreamQuality, Track;
import '../player/player_providers.dart';
import '../player/player_types.dart';
import '../state/audio_settings_provider.dart';
import '../state/private_session_provider.dart';
import '../state/queue_providers.dart';
import '../state/sleep_timer_provider.dart';
import 'test_tones.dart';

String formatDuration(Duration? d) {
  if (d == null) return '--:--';
  final m = d.inMinutes;
  final s = d.inSeconds % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

class PlayerTestScreen extends ConsumerStatefulWidget {
  const PlayerTestScreen({super.key});

  @override
  ConsumerState<PlayerTestScreen> createState() => _PlayerTestScreenState();
}

class _PlayerTestScreenState extends ConsumerState<PlayerTestScreen> {
  List<Track> _tracks = const [];
  final _searchText = TextEditingController(text: 'grateful dead 1977');
  String? _sourceStatus;
  bool _useTones = true;
  String? _error;
  bool _needsExactAlarm = false;
  bool _needsFullScreen = false;
  ({DateTime at, String label})? _nextAlarm;

  @override
  void initState() {
    super.initState();
    _applyOverride();
    _loadTracks();
    _loadAlarm();
  }

  @override
  void dispose() {
    _searchText.dispose();
    // Leave the player pointing at real streams once the screen is gone.
    try {
      ref.read(serenePlayerProvider).streamOverride = null;
    } catch (_) {}
    super.dispose();
  }

  void _applyOverride() {
    ref.read(serenePlayerProvider).streamOverride = _useTones
        ? testToneOverride()
        : null;
  }

  Future<void> _run(String what, Future<void> Function() f) async {
    try {
      await f();
      if (mounted) setState(() => _error = null);
    } catch (e) {
      if (mounted) setState(() => _error = '$what: $e');
    }
  }

  /// Installs the bundled archive.org example source (free, legally shared
  /// audio) from the app's assets, so the real core has something to play.
  Future<void> _installTestSource() => _run('install source', () async {
    const files = ['manifest.json', 'plugin.js'];
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}/test-plugins/archive-org');
    await dir.create(recursive: true);
    for (final f in files) {
      final data = await rootBundle.load('assets/test-plugins/archive-org/$f');
      await File('${dir.path}/$f').writeAsBytes(data.buffer.asUint8List());
    }
    final p = await api.installPluginFromFolder(path: dir.path);
    if (mounted) {
      setState(() => _sourceStatus = 'Installed ${p.name} ${p.version}');
    }
    await _loadTracks();
  });

  Future<void> _loadTracks() => _run('load tracks', () async {
    var tracks = <Track>[];
    try {
      final text = _searchText.text.trim();
      tracks = (await api.search(
        text: text.isEmpty ? 'a' : text,
        kinds: [],
        limit: 20,
      )).tracks;
    } catch (_) {}
    if (tracks.isEmpty) {
      tracks = (await api.likedTracks(
        limit: 50,
        offset: 0,
      )).map((l) => l.track).toList();
    }
    if (mounted) setState(() => _tracks = tracks);
  });

  Future<void> _loadAlarm() async {
    try {
      final n = await ref.read(sereneAlarmProvider).next();
      if (mounted) setState(() => _nextAlarm = n);
    } catch (e) {
      if (mounted) setState(() => _error = 'alarm: $e');
    }
  }

  Future<void> _scheduleAlarm() async {
    final alarm = ref.read(sereneAlarmProvider);
    try {
      await alarm.schedule(
        DateTime.now().add(const Duration(minutes: 2)),
        label: 'Serene test alarm',
      );
      final fullScreen = await alarm.canUseFullScreenIntent();
      if (mounted) {
        setState(() {
          _needsExactAlarm = false;
          _needsFullScreen = !fullScreen;
        });
      }
    } on AlarmPermissionException catch (e) {
      if (mounted) {
        setState(() {
          _needsExactAlarm = true;
          _error = 'alarm: $e';
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'alarm: $e');
    }
    await _loadAlarm();
  }

  @override
  Widget build(BuildContext context) {
    final snap =
        ref.watch(playerSnapshotProvider).value ?? const PlayerSnapshot();
    final player = ref.read(serenePlayerProvider);
    final queues = ref.read(queueControllerProvider);
    final sleep = ref.watch(sleepTimerStateProvider);
    final sleepCtl = ref.read(sleepTimerControllerProvider);
    final settings = ref.watch(audioSettingsProvider);
    final priv = ref.watch(privateSessionProvider).value ?? false;
    final q = snap.queue;
    final err = snap.lastError ?? _error;

    final dur = snap.duration;
    final maxMs = (dur?.inMilliseconds ?? 0).toDouble();
    final posMs = snap.position.inMilliseconds
        .toDouble()
        .clamp(0, maxMs > 0 ? maxMs : 1)
        .toDouble();

    return Scaffold(
      appBar: AppBar(title: const Text('Player test')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          // Now playing
          Text(
            snap.track?.title ?? 'Nothing playing',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          Text(snap.track?.artistDisplay ?? ''),
          if (snap.buffering) const Text('buffering...'),
          Slider(
            value: posMs,
            max: maxMs > 0 ? maxMs : 1,
            onChanged: maxMs > 0
                ? (v) => player.seek(Duration(milliseconds: v.round()))
                : null,
          ),
          Text(
            '${formatDuration(snap.position)} / ${formatDuration(dur)}'
            '   volume ${snap.volume.toStringAsFixed(2)}',
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                onPressed: () => _run('previous', player.previous),
                icon: const Icon(Icons.skip_previous),
              ),
              IconButton(
                onPressed: () => _run('play/pause', player.playPause),
                icon: Icon(snap.playing ? Icons.pause : Icons.play_arrow),
              ),
              IconButton(
                onPressed: () => _run('next', player.next),
                icon: const Icon(Icons.skip_next),
              ),
              IconButton(
                tooltip: 'Shuffle',
                onPressed: q == null
                    ? null
                    : () =>
                          _run('shuffle', () => queues.setShuffle(!q.shuffle)),
                icon: Icon(
                  Icons.shuffle,
                  color: (q?.shuffle ?? false)
                      ? Theme.of(context).colorScheme.primary
                      : null,
                ),
              ),
              IconButton(
                tooltip: 'Repeat',
                onPressed: q == null
                    ? null
                    : () => _run(
                        'repeat',
                        () => queues.setRepeat(
                          QueueController.nextRepeat(q.repeat),
                        ),
                      ),
                icon: Icon(switch (q?.repeat ?? RepeatMode.off) {
                  RepeatMode.off => Icons.repeat,
                  RepeatMode.all => Icons.repeat_on,
                  RepeatMode.one => Icons.repeat_one_on,
                }),
              ),
            ],
          ),
          if (err != null)
            Text(
              err,
              key: const Key('last-error'),
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          SwitchListTile(
            title: const Text('Use test tones'),
            value: _useTones,
            onChanged: (v) {
              setState(() => _useTones = v);
              _applyOverride();
            },
          ),
          const Divider(),

          // Real source (archive.org example plugin) and search
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('search-text'),
                  controller: _searchText,
                  decoration: const InputDecoration(labelText: 'Search'),
                  onSubmitted: (_) => _loadTracks(),
                ),
              ),
              IconButton(
                tooltip: 'Search',
                onPressed: _loadTracks,
                icon: const Icon(Icons.search),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(child: Text(_sourceStatus ?? '')),
              OutlinedButton(
                key: const Key('install-test-source'),
                onPressed: _installTestSource,
                child: const Text('Install archive.org source'),
              ),
            ],
          ),

          // Sample tracks
          Row(
            children: [
              const Expanded(child: Text('Sample tracks')),
              FilledButton(
                onPressed: _tracks.isEmpty
                    ? null
                    : () => _run(
                        'play all',
                        () => queues
                            .playTracks(_tracks.map((t) => t.id).toList())
                            .then((_) {}),
                      ),
                child: const Text('Play all'),
              ),
            ],
          ),
          for (var i = 0; i < _tracks.length; i++)
            ListTile(
              dense: true,
              title: Text(_tracks[i].title),
              subtitle: Text(_tracks[i].artistDisplay),
              onTap: () => _run(
                'play',
                () => queues
                    .playTracks(
                      _tracks.map((t) => t.id).toList(),
                      startIndex: i,
                    )
                    .then((_) {}),
              ),
            ),
          const Divider(),

          // Queue
          const Text('Queue'),
          if (q == null || q.items.isEmpty) const Text('(empty)'),
          if (q != null)
            for (var i = 0; i < q.items.length; i++)
              _queueRow(q.items[i].trackId, i, q.index, snap.preloadedTrackId),
          const Divider(),

          // Sleep timer
          const Text('Sleep timer'),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton(
                onPressed: () =>
                    _run('sleep', () => sleepCtl.start(1, fadeSeconds: 30)),
                child: const Text('1 min (30 s fade)'),
              ),
              OutlinedButton(
                onPressed: () =>
                    _run('sleep', () => sleepCtl.start(15, fadeSeconds: 30)),
                child: const Text('15 min'),
              ),
              OutlinedButton(
                onPressed: () => _run('sleep', sleepCtl.endOfTrack),
                child: const Text('End of song'),
              ),
              OutlinedButton(
                onPressed: () => _run('sleep', sleepCtl.cancel),
                child: const Text('Cancel'),
              ),
            ],
          ),
          Text(
            sleep.active
                ? 'Left: ${sleep.endOfTrack ? 'end of song' : formatDuration(sleep.remaining)}'
                      '${sleep.fading ? ' (fading)' : ''}'
                : 'Off',
          ),
          const Divider(),

          // Audio settings
          const Text('Audio settings'),
          settings.when(
            data: _settingsControls,
            loading: () => const LinearProgressIndicator(),
            error: (e, _) => Text('settings: $e'),
          ),
          SwitchListTile(
            title: const Text('Private session'),
            value: priv,
            onChanged: (v) => _run(
              'private',
              () => ref.read(privateSessionProvider.notifier).set(v),
            ),
          ),
          const Divider(),

          // Alarm
          const Text('Alarm'),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton(
                onPressed: _scheduleAlarm,
                child: const Text('Alarm in 2 minutes'),
              ),
              OutlinedButton(
                onPressed: () async {
                  await _run(
                    'cancel alarm',
                    () => ref.read(sereneAlarmProvider).cancel(),
                  );
                  await _loadAlarm();
                },
                child: const Text('Cancel alarm'),
              ),
            ],
          ),
          Text(
            _nextAlarm == null
                ? 'No alarm set'
                : 'Next: ${_nextAlarm!.at} (${_nextAlarm!.label})',
          ),
          if (_needsFullScreen)
            TextButton(
              onPressed: () => _run(
                'settings',
                () => ref
                    .read(sereneAlarmProvider)
                    .openFullScreenIntentSettings(),
              ),
              child: const Text(
                'Allow full-screen alarms (needed to open over the lock screen)',
              ),
            ),
          if (_needsExactAlarm)
            TextButton(
              onPressed: () => _run(
                'settings',
                () => ref.read(sereneAlarmProvider).openExactAlarmSettings(),
              ),
              child: const Text('Open exact-alarm settings'),
            ),
        ],
      ),
    );
  }

  Widget _queueRow(String trackId, int i, int current, String? preloaded) {
    final title =
        _tracks.where((t) => t.id == trackId).firstOrNull?.title ?? trackId;
    final isCurrent = i == current;
    return Container(
      color: isCurrent ? Theme.of(context).colorScheme.primaryContainer : null,
      child: ListTile(
        dense: true,
        leading: Text('${i + 1}'),
        title: Text(title),
        trailing: trackId == preloaded && !isCurrent
            ? const Text('preloaded', style: TextStyle(fontSize: 11))
            : null,
        onTap: () =>
            _run('skip to', () => ref.read(serenePlayerProvider).skipTo(i)),
      ),
    );
  }

  Widget _settingsControls(AudioSettings s) {
    final n = ref.read(audioSettingsProvider.notifier);
    Widget quality(
      String label,
      StreamQuality v,
      Future<void> Function(StreamQuality) set,
    ) {
      return Row(
        children: [
          Expanded(child: Text(label)),
          DropdownButton<StreamQuality>(
            value: v,
            items: [
              for (final q in StreamQuality.values)
                DropdownMenuItem(value: q, child: Text(q.name)),
            ],
            onChanged: (q) {
              if (q != null) _run('settings', () => set(q));
            },
          ),
        ],
      );
    }

    return Column(
      children: [
        quality('Wi-Fi quality', s.wifiQuality, n.setWifiQuality),
        quality('Mobile quality', s.mobileQuality, n.setMobileQuality),
        quality('Download quality', s.downloadQuality, n.setDownloadQuality),
        SwitchListTile(
          title: const Text('Data saver'),
          value: s.dataSaver,
          onChanged: (v) => _run('settings', () => n.setDataSaver(v)),
        ),
        SwitchListTile(
          title: const Text('Normalisation'),
          value: s.normalisation,
          onChanged: (v) => _run('settings', () => n.setNormalisation(v)),
        ),
        SwitchListTile(
          title: const Text('Mono'),
          value: s.mono,
          onChanged: (v) => _run('settings', () => n.setMono(v)),
        ),
        Row(
          children: [
            Text('Balance ${s.balance.toStringAsFixed(2)}'),
            Expanded(
              child: Slider(
                value: s.balance.clamp(-1.0, 1.0).toDouble(),
                min: -1,
                max: 1,
                divisions: 20,
                onChanged: (v) => _run('settings', () => n.setBalance(v)),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
