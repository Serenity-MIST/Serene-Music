/// Settings pages for the sound and the car: the equaliser, and which
/// Bluetooth names are your car.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/desktop/device_word.dart';
import '../../../design/design.dart';
import '../you/you_common.dart' show plainError;
import '../you/you_backend.dart' show youBackendProvider;
import 'common.dart';
import 'core_hooks.dart';

String hzLabel(int hz) => hz >= 1000 ? '${(hz / 1000).toStringAsFixed(hz % 1000 == 0 ? 0 : 1)} kHz' : '$hz Hz';

class EqualiserPage extends ConsumerStatefulWidget {
  const EqualiserPage({super.key});
  @override
  ConsumerState<EqualiserPage> createState() => _EqualiserPageState();
}

class _EqualiserPageState extends ConsumerState<EqualiserPage> {
  EqualiserInfo? _info;
  String? _error;
  bool _on = false;
  String? _preset;
  List<double> _gains = const [];
  Timer? _wait;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    // A move made just before leaving still counts.
    if (_wait?.isActive ?? false) {
      _wait!.cancel();
      _send();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final eq = ref.read(equaliserProvider);
    final b = ref.read(youBackendProvider);
    if (!eq.available) return;
    Object? read(String? raw) {
      try {
        return raw == null ? null : jsonDecode(raw);
      } catch (_) {
        return null;
      }
    }

    try {
      final info = await eq.info();
      final on = read(await b.getDeviceSetting('eq_enabled'));
      final preset = read(await b.getDeviceSetting('eq_preset'));
      final bands = read(await b.getDeviceSetting('eq_bands'));
      if (!mounted) return;
      final saved = bands is List ? [for (final x in bands) if (x is num) x.toDouble().clamp(info.minDb, info.maxDb)] : const <double>[];
      setState(() {
        _info = info;
        _on = on == true;
        _preset = preset is String && info.presets.containsKey(preset) ? preset : null;
        _gains = saved.length == info.bandsHz.length ? saved : List.filled(info.bandsHz.length, 0);
      });
    } catch (e) {
      if (mounted) setState(() => _error = plainError(e));
    }
  }

  late final _eq = ref.read(equaliserProvider);
  void _send() => unawaited(_eq.apply(enabled: _on, preset: _preset, gains: _gains).catchError((Object e) {
    if (mounted) showSereneMessage(context, plainError(e));
  }));

  void _change(VoidCallback f, {bool soon = false}) {
    setState(f);
    _wait?.cancel();
    if (soon) {
      _wait = Timer(const Duration(milliseconds: 120), _send); // while a finger drags
    } else {
      _send();
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    return MomentPage(title: 'Equaliser', children: [
      const Note('New. If the sound misbehaves, turn it off here and tell us.', top: 0),
      if (!_eq.available)
        const Note("This $deviceWord doesn't offer an equaliser.", top: 24)
      else if (_error != null)
        ErrorState(title: "Couldn't open the equaliser", message: _error!, onRetry: _load)
      else if (info == null)
        const SkeletonRow()
      else ...[
        SettingsGroup(children: [
          ToggleRow(key: const Key('eqSwitch'), title: 'Equaliser', subtitle: 'May start with the next song', value: _on, onChanged: (v) => _change(() => _on = v)),
        ]),
        SizedBox(height: dp(30)),
        Chips(children: [
          for (final p in info.presets.entries)
            SereneChip(
              label: p.key,
              selected: _preset == p.key,
              onTap: () => _change(() {
                _preset = p.key;
                _gains = [for (var i = 0; i < info.bandsHz.length; i++) i < p.value.length ? p.value[i] : 0];
              }),
            ),
        ]),
        SizedBox(height: dp(20)),
        for (var i = 0; i < info.bandsHz.length; i++)
          Row(children: [
            SizedBox(width: 72, child: Text(hzLabel(info.bandsHz[i]), style: SereneType.meta)),
            Expanded(
              child: Slider(
                key: Key('eqBand$i'),
                value: _gains[i],
                min: info.minDb,
                max: info.maxDb,
                activeColor: _on ? SereneColors.amber : SereneColors.ink3,
                inactiveColor: SereneColors.fill,
                semanticFormatterCallback: (v) => '${hzLabel(info.bandsHz[i])}, ${v.round()} decibels',
                onChanged: (v) => _change(() {
                  _gains = [..._gains]..[i] = v;
                  _preset = null;
                }, soon: true),
              ),
            ),
            SizedBox(width: 48, child: Text('${_gains[i] > 0 ? '+' : ''}${_gains[i].round()} dB', textAlign: TextAlign.end, style: SereneType.meta)),
          ]),
      ],
    ]);
  }
}

/// Which Bluetooth names are the car (device setting `car_devices`).
class CarDevicesPage extends ConsumerStatefulWidget {
  const CarDevicesPage({super.key});
  @override
  ConsumerState<CarDevicesPage> createState() => _CarDevicesPageState();
}

class _CarDevicesPageState extends ConsumerState<CarDevicesPage> {
  List<String>? _names;
  Set<String> _chosen = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    var known = const <String>[];
    var chosen = <String>{};
    try {
      final raw = await ref.read(youBackendProvider).getDeviceSetting('car_devices');
      final v = raw == null ? null : jsonDecode(raw);
      if (v is List) chosen = v.whereType<String>().toSet();
    } catch (_) {}
    try {
      known = await ref.read(carDevicesProvider).names();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _chosen = chosen;
      _names = {...known, ...chosen}.toList()..sort();
    });
  }

  Future<void> _set(String name, bool on) async {
    final before = _chosen;
    setState(() => _chosen = on ? {..._chosen, name} : ({..._chosen}..remove(name)));
    try {
      await ref.read(youBackendProvider).setDeviceSetting('car_devices', jsonEncode(_chosen.toList()..sort()));
    } catch (e) {
      if (!mounted) return;
      setState(() => _chosen = before);
      showSereneMessage(context, plainError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final names = _names;
    return MomentPage(title: 'My car', children: [
      const Note("Turn on the names that are your car's Bluetooth. Serene uses this to start music in the car and to pick songs for driving.", top: 0),
      if (names == null)
        const SkeletonRow()
      else if (names.isEmpty)
        const Note('Nothing yet. Connect to your car once with Serene open, then come back.', top: 24)
      else
        SettingsGroup(children: [
          for (final n in names) ToggleRow(key: Key('car:$n'), title: n, value: _chosen.contains(n), onChanged: (v) => _set(n, v)),
        ]),
    ]);
  }
}
