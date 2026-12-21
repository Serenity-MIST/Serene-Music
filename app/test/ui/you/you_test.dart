import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/you/you.dart';
import 'package:serene_music/ui/mobile/you/downloads_page.dart';
import 'package:serene_music/ui/mobile/you/hidden_page.dart';
import 'package:serene_music/ui/mobile/you/passphrase_page.dart';
import 'package:serene_music/ui/mobile/you/playback_page.dart';
import 'package:serene_music/ui/mobile/you/recap_page.dart';
import 'package:serene_music/ui/mobile/you/sources_page.dart';
import 'package:serene_music/ui/mobile/you/stats_page.dart';
import 'package:serene_music/ui/mobile/you/account_sheet.dart';
import 'package:serene_music/ui/mobile/you/sync_page.dart';
import 'package:serene_music/ui/mobile/you/your_data_page.dart';

import 'fakes.dart';

Future<void> settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 250));
  await t.pump(const Duration(milliseconds: 250));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // A tall screen so long settings pages are fully on screen.
  void tall(WidgetTester t) {
    t.view.physicalSize = const Size(800, 4000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }


  testWidgets('settings home shows the nine categories and search', (t) async {
    tall(t);
    await t.pumpWidget(host(const SettingsPage(), FakeBackend()));
    await settle(t);
    for (final name in ['Playback', 'Downloads', 'Music sources', 'Lyrics', 'Library', 'History and stats', 'Notifications', 'Look and feel', 'Your data']) {
      expect(find.text(name), findsOneWidget);
    }
    expect(find.textContaining('Wi-Fi Very high'), findsOneWidget);
    // search narrows the list
    await t.enterText(find.byType(TextField), 'sleep');
    await t.pump();
    expect(find.text('Downloads'), findsNothing);
    // The Sleep timer fade setting shows up as a result, naming its page.
    expect(find.byKey(const Key('hit:sleep_fade_seconds')), findsOneWidget);
  });

  testWidgets('profile "Since" uses the earliest play, imported ones included', (t) async {
    tall(t);
    final b = FakeBackend()..firstPlay = DateTime(2019, 3, 4).millisecondsSinceEpoch;
    await t.pumpWidget(host(const ProfilePage(), b));
    await settle(t);
    expect(find.textContaining('Since Mar 2019'), findsOneWidget);
  });

  testWidgets('profile has the header, no sync capsule and only Stats and Recap', (t) async {
    tall(t);
    await t.pumpWidget(host(const ProfilePage(), FakeBackend()));
    await settle(t);
    expect(t.widget<Text>(find.byKey(const Key('profileName'))).data, 'Phone');
    expect(find.byKey(const Key('syncRow')), findsNothing);
    expect(find.byKey(const Key('syncPillText')), findsNothing);
    expect(find.textContaining('Sync'), findsNothing);
    expect(find.byKey(const Key('signInPill')), findsOneWidget); // signed out: a small Sign in pill
    expect(find.byType(NavRow), findsNWidgets(3)); // My activity, Stats, Recap
    expect(find.text('My activity'), findsOneWidget);
    expect(find.text('Stats'), findsOneWidget);
    expect(find.text('Your year in music'), findsOneWidget);
    expect(find.text('3 h 20 min'), findsOneWidget);
  });

  testWidgets('stats switches period and draws the heatmap', (t) async {
    tall(t);
    final b = FakeBackend();
    await t.pumpWidget(host(const StatsPage(), b));
    await settle(t);
    expect(find.byKey(const Key('statsTotal')), findsOneWidget);
    expect(find.text('14 h 32 min'), findsOneWidget);
    expect(find.byKey(const Key('heatmap')), findsOneWidget);
    expect(find.textContaining('Phone 9 h'), findsOneWidget);
    await t.tap(find.text('Year'));
    await settle(t);
    expect(b.lastStatsKind, api.StatsPeriodKind.thisYear);
    expect(find.text('3 h 20 min'), findsOneWidget);
    await t.tap(find.text('Genres'));
    await t.pump();
    expect(find.text('Ambient folk'), findsOneWidget);
  });

  testWidgets('your year in music opens on the total for the last 12 months', (t) async {
    tall(t);
    await t.pumpWidget(host(const RecapPage(), FakeBackend()));
    await settle(t);
    expect(find.text('Your year in music'), findsOneWidget);
    expect(find.textContaining('2026'), findsNothing);
    expect(find.byKey(const Key('recapTotal')), findsOneWidget);
    expect(find.text('3 h 20 min'), findsOneWidget);
  });

  testWidgets('playback saves a toggle and the similar-songs setting', (t) async {
    tall(t);
    final audio = FakeAudio();
    final b = FakeBackend();
    await t.pumpWidget(host(const PlaybackPage(), b, audio: audio));
    await settle(t);
    await t.tap(find.text('Data saver'));
    await t.pump();
    expect(audio.saved.single.dataSaver, isTrue);
    await t.tap(find.text('Autoplay and suggestions'));
    await settle(t);
    expect(b.calls, contains('device:keep_playing_similar=false'));
  });

  testWidgets('downloads edits rules and opens the managed list to remove a song', (t) async {
    tall(t);
    final b = FakeBackend();
    await t.pumpWidget(host(const DownloadsPage(), b));
    await settle(t);
    await t.tap(find.text('Wi-Fi and mobile data'));
    await settle(t);
    expect(b.rules.network, api.NetworkPolicy.any);
    await t.tap(find.text('Only while charging'));
    await settle(t);
    expect(b.rules.onlyWhileCharging, isTrue);
    await t.tap(find.textContaining('Songs on this phone'));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.textContaining('Smart and recently played · 1'), findsOneWidget);
    await t.pump(const Duration(seconds: 2));
    await t.tap(find.byWidgetPredicate((w) => w is SereneIcon && w.icon == SereneIcons.minus));
    await t.pump(const Duration(milliseconds: 700));
    await settle(t);
    expect(b.calls, contains('removeDownload:dl1'));
  });

  testWidgets('sources lists plugins with health and enables/disables', (t) async {
    tall(t);
    final b = FakeBackend();
    await t.pumpWidget(host(const SourcesPage(), b));
    await settle(t);
    expect(find.text('Harbor'), findsOneWidget);
    expect(find.textContaining('Working · v2.3.1'), findsOneWidget);
    await t.tap(find.text('Harbor'));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    await t.tap(find.text('Enabled'));
    await settle(t);
    expect(b.calls, contains('enable:harbor:false'));
    expect(find.byKey(const Key('pluginLog')), findsOneWidget);
  });

  testWidgets('your data: private session toggle and hidden unhide', (t) async {
    tall(t);
    final b = FakeBackend();
    await t.pumpWidget(host(const YourDataPage(), b));
    await settle(t);
    expect(find.text('Private session'), findsOneWidget);
    await t.tap(find.text('Private session'));
    await t.pump();
    final sw = t.widget<SereneSwitch>(find.byType(SereneSwitch));
    expect(sw.value, isTrue);

    await t.pumpWidget(host(const HiddenPage(), b));
    await settle(t);
    expect(find.text('Paper Harbour'), findsWidgets);
    expect(find.text('Artists · 1'), findsOneWidget);
    await t.tap(find.text('Unhide'));
    await t.pump(const Duration(milliseconds: 700));
    await settle(t);
    expect(b.calls, contains('unhide:t1'));
    expect(find.text('Paper Harbour'), findsNothing);
  });

  testWidgets('passphrase set-up checks length and match', (t) async {
    tall(t);
    final b = FakeBackend();
    await t.pumpWidget(host(const PassphrasePage(), b));
    await settle(t);
    final fields = find.byType(TextField);
    await t.enterText(fields.at(0), 'short');
    await t.enterText(fields.at(1), 'short');
    await t.tap(find.text('Set passphrase'));
    await t.pump();
    expect(b.calls, isEmpty);
    await t.enterText(fields.at(0), 'fake-test-value');
    await t.enterText(fields.at(1), 'fake-test-value');
    await t.tap(find.text('Set passphrase'));
    await settle(t);
    expect(b.calls, contains('setUpSecrets'));
  });

  testWidgets('sync page: sign in form uses the fake, sync now, empty-free backups', (t) async {
    tall(t);
    final b = FakeBackend();
    await t.pumpWidget(host(const SyncPage(), b));
    await settle(t);
    await t.tap(find.text('Sign in').first);
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    final fields = find.descendant(of: find.byType(SignInSheet), matching: find.byType(TextField));
    await t.enterText(fields.at(0), 'fake@example.invalid');
    await t.enterText(fields.at(1), 'fake-pass');
    await t.tap(find.widgetWithText(PrimaryButton, 'Sign in').last);
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(b.calls, contains('signIn:fake@example.invalid'));

    await t.ensureVisible(find.text('Sync now'));
    await t.tap(find.text('Sync now'));
    await settle(t);
    expect(b.calls, contains('syncNow'));

    expect(find.textContaining('Supabase'), findsNothing);
    expect(find.text('Show QR for a new device'), findsNothing);
    expect(find.text('Roll back'), findsOneWidget);
  });

  test('helpers', () {
    expect(balanceLabel(0), 'Centre');
    expect(balanceLabel(-0.5), 'Left 50%');
  });
}
