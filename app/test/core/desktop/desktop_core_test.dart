import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/desktop/desktop.dart';
import 'package:serene_music/core/desktop/desktop_alarm.dart';
import 'package:serene_music/core/desktop/desktop_equaliser.dart';
import 'package:serene_music/core/desktop/desktop_guests.dart';
import 'package:serene_music/core/desktop/desktop_nightly.dart';
import 'package:serene_music/core/desktop/desktop_voice.dart';
import 'package:serene_music/core/device/device_links.dart';

void main() {
  test('a flat equaliser sets no filter, a boost turns everything down first', () {
    expect(eqFilter([0, 0, 0, 0, 0]), '');
    expect(eqFilter([6, 0, 0, 0, -3]), 'lavfi-volume=volume=-6.0dB,equalizer=f=60:t=o:w=2:g=6.0,equalizer=f=14000:t=o:w=2:g=-3.0');
    expect(eqFilter([-6, 0, 0, 0, 0]), 'equalizer=f=60:t=o:w=2:g=-6.0');
  });

  test('the alarm rings at its time, once', () async {
    var now = DateTime(2026, 12, 24, 6, 59);
    final a = DesktopAlarm(now: () => now);
    var rings = 0;
    a.onAlarmFired(() async {
      if (await a.consumeAlarmLaunch()) rings++;
    });
    await a.schedule(DateTime(2026, 12, 24, 7));
    a.check();
    expect(rings, 0);
    now = DateTime(2026, 12, 24, 7, 0, 5);
    a.check();
    a.check();
    await pumpEventQueue();
    expect(rings, 1);
    expect(await a.next(), isNull);
  });

  test('a PC that slept through the alarm does not ring hours later', () async {
    var now = DateTime(2026, 12, 24, 6);
    final a = DesktopAlarm(now: () => now);
    var called = 0, rings = 0;
    a.onAlarmFired(() async {
      called++;
      if (await a.consumeAlarmLaunch()) rings++;
    });
    await a.schedule(DateTime(2026, 12, 24, 7));
    now = DateTime(2026, 12, 24, 11);
    a.check();
    await pumpEventQueue();
    expect((called, rings), (1, 0));
  });

  test('the daily work is off until asked for, then runs once a day while quiet', () async {
    final kept = <String, String>{};
    var runs = 0, playing = false, now = DateTime(2026, 12, 24, 10);
    final n = DesktopNightly(
      read: (k) async => kept[k],
      write: (k, v) async => kept[k] = v,
      run: () async => '${++runs}',
      playing: () => playing,
      log: (_) {},
      now: () => now,
    );
    expect(await n.check(), isFalse);
    kept['nightly_enabled'] = 'true';
    playing = true;
    expect(await n.check(), isFalse);
    playing = false;
    expect(await n.check(), isTrue);
    expect(await n.check(), isFalse);
    now = now.add(const Duration(hours: 21));
    expect(await n.check(), isTrue);
    expect(runs, 2);
  });

  test('a PC never asks for music access', () async {
    desktopOverride = true;
    addTearDown(() => desktopOverride = null);
    expect(await requestAudioPermission(), AudioPermission.granted);
  });

  test('guests reach the PC over its hotspot, Wi-Fi or cable, never a network inside it', () {
    InternetAddress ip(String a) => InternetAddress(a);
    final wifi = ('Wi-Fi', [ip('192.168.1.20')]), cable = ('Ethernet', [ip('192.168.1.21')]);
    final inside = [('vEthernet (WSL)', [ip('172.20.0.1')]), ('VirtualBox Host-Only Network', [ip('192.168.56.1')]), ('Cellular', [ip('10.0.0.4')])];
    expect(pickPcGuestAddress([...inside, cable, wifi])!.address, '192.168.1.20');
    expect(pickPcGuestAddress([...inside, cable])!.address, '192.168.1.21');
    expect(pickPcGuestAddress([wifi, ('Local Area Connection* 10', [ip('192.168.137.1')])])!.address, '192.168.137.1');
    expect(pickPcGuestAddress([('Conexión de red', [ip('192.168.0.7')])])!.address, '192.168.0.7');
    expect(pickPcGuestAddress(inside), isNull);
  });

  test('Windows says the words, with quotes and signs in them left alone', () async {
    final f = File('${Directory.systemTemp.path}\\serene-voice.wav');
    expect(await speakOnPc('Next is "Slate" by Mara & the \$Tide; enjoy', file: f.path), isTrue);
    expect(f.lengthSync(), greaterThan(20000));
    f.deleteSync();
  }, skip: Platform.isWindows ? false : 'needs Windows');
}
