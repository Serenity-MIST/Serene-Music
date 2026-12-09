/// The declarative list of device settings that Settings pages draw from.
/// Adding a key later is one entry in [settingEntries]; the pages, the search
/// and the "Coming soon" tag follow from it. Pure data and codec, no widgets
/// except the optional link target.
library;

import 'dart:convert';

import 'package:flutter/widgets.dart';

import 'about_section.dart' show AboutPage, shareLogsEntryId;
import 'sources_page.dart';

enum SettingKind { switchRow, choice, segmented, action, link, note }

/// Kept for the registry entries. Every value is stored as valid JSON text
/// (core parses it with serde_json): `true`, `30`, `"seconds:30"`, `{}`.
enum SettingEnc { text, json }

/// Where a setting lives. `device` is this phone only (get/setDeviceSetting);
/// `account` is the synced store (get/setSetting). The writer must use the same
/// store as the reader, or the change never arrives.
enum SettingStore { device, account }

class SettingChoice {
  const SettingChoice(this.label, this.value, {this.short});
  final String label;
  final Object value;

  /// Short wording for a summary line (falls back to [label]).
  final String? short;
}

class SettingPage {
  const SettingPage(this.id, this.title, this.blurb);
  final String id;
  final String title;
  final String blurb;
}

class SettingEntry {
  const SettingEntry({
    required this.page,
    required this.section,
    required this.title,
    this.subtitle,
    this.key,
    this.store = SettingStore.device,
    this.kind = SettingKind.switchRow,
    this.choices = const [],
    this.def,
    this.enc = SettingEnc.text,
    this.coreReads = false,
    this.actionId,
    this.actionLabel,
    this.link,
    this.status,
    this.keywords = '',
  });

  /// Extra words search matches, not shown on the row.
  final String keywords;

  final String page, section, title;
  final String? subtitle;

  /// The device-setting key; null for placeholder rows with nothing stored yet.
  final String? key;

  /// The store the setting is written to; it must be the store its reader uses
  /// (test/ui/you/settings_registry_test.dart checks this against a hand-made table).
  final SettingStore store;
  final SettingKind kind;
  final List<SettingChoice> choices;
  final Object? def;
  final SettingEnc enc;

  /// False until the core or the screen that uses the setting reads it; the row
  /// then shows a small "Coming soon".
  final bool coreReads;
  final String? actionId;
  final String? actionLabel;
  final Widget Function()? link;

  /// A live line under the title, made from the stored value ("3 songs adjusted").
  final String Function(Object? value)? status;

  /// Stable id used to highlight a row from search.
  String get id => key ?? '$page:$title';
}

const settingPages = <SettingPage>[
  SettingPage('playback', 'Playback', 'Quality, autoplay, fades, calls'),
  SettingPage('lyrics', 'Lyrics', 'Preview, contrast, timing'),
  SettingPage('library', 'Library and files', 'Short files, artist names'),
  SettingPage('history', 'Listening history and stats', 'What counts as a play'),
  SettingPage('notifications', 'Notifications and widgets', 'Like button, lock screen'),
  SettingPage('look', 'Look and feel', 'Glow, vibration, motion'),
  SettingPage('about', 'About Serene', 'Version, updates, logs'),
];

SettingPage pageById(String id) => settingPages.firstWhere((p) => p.id == id);

const _fadeChoices = [
  SettingChoice('Off', 0),
  SettingChoice('Short (150 ms)', 150, short: '150 ms'),
  SettingChoice('Medium (300 ms)', 300, short: '300 ms'),
  SettingChoice('Long (500 ms)', 500, short: '500 ms'),
];

const _sleepFadeChoices = [
  SettingChoice('No fade', 0, short: 'Off'),
  SettingChoice('10 seconds', 10),
  SettingChoice('30 seconds', 30),
  SettingChoice('1 minute', 60),
];

const _shortFileChoices = [
  SettingChoice('Keep every file', 0, short: 'Keep all'),
  SettingChoice('Skip files under 15 seconds', 15, short: 'Under 15 s'),
  SettingChoice('Skip files under 30 seconds', 30, short: 'Under 30 s'),
  SettingChoice('Skip files under 1 minute', 60, short: 'Under 1 min'),
];

const _searchTapChoices = [
  SettingChoice('Play the song', 'song'),
  SettingChoice('Play its album', 'album'),
  SettingChoice('Play the artist', 'artist'),
];

const _playCountChoices = [
  SettingChoice('After 10 seconds', 'seconds:10', short: '10 seconds'),
  SettingChoice('After 30 seconds (default)', 'seconds:30', short: '30 seconds'),
  SettingChoice('After half the song', 'percent:50', short: 'Half the song'),
  SettingChoice('Only full listens', 'percent:90', short: 'Full listens'),
];

String _songsAdjusted(Object? v) {
  final n = v is Map ? v.length : 0;
  return n == 0 ? 'No songs adjusted' : (n == 1 ? '1 song adjusted' : '$n songs adjusted');
}

/// Id of the Play order entry. Playback draws its row itself (near the top), so the
/// generic page skips this entry; search still finds it and glows that row.
const playOrderEntryId = 'playback:Play order';

/// Every setting. Keys and values are in plans/settings-keys.md.
final settingEntries = <SettingEntry>[
  // Playback
  const SettingEntry(
    page: 'playback', section: 'Quality', kind: SettingKind.link, title: 'Play order', subtitle: 'Phone first or online first.', coreReads: true,
    keywords: 'play order phone first online first downloaded first offline source order',
  ),
  const SettingEntry(
    page: 'playback', section: 'When the queue ends', key: 'keep_playing_similar', title: 'Autoplay and suggestions',
    subtitle: 'Keep playing similar songs when your queue ends.', def: true, coreReads: true,
  ),
  const SettingEntry(
    page: 'playback', section: 'Fades and silence', key: 'fade_ms', kind: SettingKind.choice, title: 'Fade on play and pause',
    subtitle: 'A short fade instead of an abrupt start or stop.', choices: _fadeChoices, def: 0, coreReads: true,
  ),
  const SettingEntry(page: 'playback', section: 'Fades and silence', key: 'skip_silence', title: 'Skip silence at the start of songs', subtitle: 'Trims the quiet before a song begins.', def: false, coreReads: true),
  const SettingEntry(
    page: 'playback', section: 'Headphones and calls', key: 'resume_on_connect', title: 'Resume when headphones or car Bluetooth connect',
    subtitle: 'Picks up the song you paused. Never starts music on its own.', def: false, coreReads: true,
  ),
  const SettingEntry(page: 'playback', section: 'Headphones and calls', key: 'pause_on_call', title: 'Pause for phone calls', def: true, coreReads: true),
  const SettingEntry(page: 'playback', section: 'Headphones and calls', key: 'duck_on_notification', title: 'Lower the volume for notifications', def: true, coreReads: true),
  const SettingEntry(
    page: 'playback', section: 'Sleep timer', key: 'sleep_fade_seconds', kind: SettingKind.choice, title: 'Sleep timer fade',
    subtitle: 'How long the music takes to fade out when the timer ends.', choices: _sleepFadeChoices, def: 30, enc: SettingEnc.json, coreReads: true,
  ),
  const SettingEntry(
    page: 'playback', section: 'Now Playing', key: 'np_time_left', title: 'Show time left',
    subtitle: 'You can also tap the time on Now Playing.', def: false, enc: SettingEnc.json, coreReads: true,
  ),
  // Lyrics
  const SettingEntry(
    page: 'lyrics', section: 'On the Now Playing screen', key: 'lyrics_blur_cover', kind: SettingKind.segmented, title: 'Lyrics background',
    choices: [SettingChoice('Ambience', false), SettingChoice('Blurred cover', true)], def: false, enc: SettingEnc.json, coreReads: true,
  ),
  const SettingEntry(
    page: 'lyrics', section: 'On the Now Playing screen', key: 'lyrics_preview', title: 'Lyrics preview under the cover',
    subtitle: 'A small line of lyrics under the album art.', def: true, enc: SettingEnc.json, coreReads: true,
  ),
  const SettingEntry(
    page: 'lyrics', section: 'On the Now Playing screen', key: 'lyrics_high_contrast', title: 'High contrast lyrics',
    subtitle: 'Plain, bright lyrics instead of the calm colours.', def: false, enc: SettingEnc.json, coreReads: true,
  ),
  SettingEntry(
    page: 'lyrics', section: 'Timing', key: 'lyrics_offsets', kind: SettingKind.action, title: 'Lyrics timing',
    subtitle: 'Songs where you moved the lyrics earlier or later.', def: const <String, dynamic>{}, enc: SettingEnc.json, coreReads: true,
    actionId: 'reset_offsets', actionLabel: 'Reset', status: _songsAdjusted,
  ),
  // Library and files
  const SettingEntry(
    page: 'library', section: 'Search', key: 'search.tapPlays', kind: SettingKind.choice, title: 'When you tap a search result',
    choices: _searchTapChoices, def: 'song', coreReads: true,
  ),
  const SettingEntry(
    page: 'library', section: 'Files on this phone', key: 'min_local_file_seconds', kind: SettingKind.choice, title: 'Ignore short files',
    subtitle: 'Leave out voice notes and sound effects.', choices: _shortFileChoices, def: 30, coreReads: true,
  ),
  const SettingEntry(
    page: 'library', section: 'Artists', key: 'split_feat_artists', title: 'Split "feat." artists',
    subtitle: 'Show "A feat. B" as two artists. Applies to songs added from now on.', def: true, coreReads: true,
  ),
  SettingEntry(
    page: 'library', section: 'Folders', kind: SettingKind.link, title: 'Music folders', subtitle: 'Choose the folders Serene reads.',
    link: () => const SourcesPage(),
  ),
  // Listening history and stats
  const SettingEntry(
    page: 'history', section: 'Plays', key: 'play_count_rule', kind: SettingKind.choice, title: 'When a play counts',
    subtitle: 'Shorter listens count as skips and stay out of your stats and mixes.', choices: _playCountChoices, def: 'seconds:30', coreReads: true,
  ),
  const SettingEntry(
    page: 'history', section: 'History', kind: SettingKind.action, title: 'Import listening history',
    subtitle: 'Bring in a Spotify or Google Takeout JSON file.', actionId: 'import_history', actionLabel: 'Choose file', coreReads: true,
  ),
  const SettingEntry(page: 'history', section: 'History', kind: SettingKind.note, title: 'Backups include your play counts.'),
  // Notifications and widgets
  const SettingEntry(
    page: 'notifications', section: 'Notification', key: 'notif_like_button', title: 'Like button in the notification',
    def: true, enc: SettingEnc.json, coreReads: true,
  ),
  const SettingEntry(
    page: 'notifications', section: 'Lock screen', key: 'lockscreen_cover_blur', title: 'Blur the cover on the lock screen',
    def: false, enc: SettingEnc.json, coreReads: true,
  ),
  const SettingEntry(page: 'notifications', section: 'Downloads', kind: SettingKind.note, title: 'Downloads show one quiet progress line.'),
  // Look and feel (Design sends the keys later)
  const SettingEntry(
    page: 'look', section: 'Home', key: 'home.shelves', store: SettingStore.account, kind: SettingKind.action, title: 'Reset Home layout',
    subtitle: 'Long-press a Home section title to move or hide it.', actionId: 'reset_home', actionLabel: 'Reset', coreReads: true,
  ),
  const SettingEntry(page: 'look', section: 'Motion and feel', key: 'mini_player_glow', title: 'Mini player glow', subtitle: 'A soft glow behind the mini player.', def: false, enc: SettingEnc.json, coreReads: true),
  const SettingEntry(
    page: 'look', section: 'Motion and feel', key: 'haptics_enabled', title: 'Vibration',
    subtitle: 'A small buzz when you tap and drag.', def: true, coreReads: true,
  ),
  const SettingEntry(
    page: 'look', section: 'Motion and feel', key: 'cover_spin', title: 'Record spin',
    subtitle: 'The round cover turns slowly while music plays. Off when animations are removed.', def: false, enc: SettingEnc.json, coreReads: true,
  ),
  // About Serene. The row itself is drawn by the About page (ShareLogsRow); search opens that page and glows it.
  SettingEntry(
    page: 'about', section: 'About', kind: SettingKind.link, title: 'Share logs', subtitle: "Send the app's logs to report a problem", coreReads: true,
    link: () => const AboutPage(highlight: shareLogsEntryId),
    keywords: 'logs report a problem bug send logs diagnostics support',
  ),
];

List<SettingEntry> entriesFor(String page) => [for (final e in settingEntries) if (e.page == page) e];

SettingEntry? entryForKey(String key) => settingEntries.where((e) => e.key == key).firstOrNull;

/// Entries whose title, subtitle or page name contain every word of [query].
List<SettingEntry> searchSettings(String query) {
  final words = query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return const [];
  return [
    for (final e in settingEntries)
      if (e.kind != SettingKind.note && _matches(e, words)) e,
  ];
}

bool _matches(SettingEntry e, List<String> words) {
  final hay = '${e.title} ${e.subtitle ?? ''} ${pageById(e.page).title} ${e.section} ${e.keywords}'.toLowerCase();
  return words.every(hay.contains);
}

/// The string to hand to `setDeviceSetting` for [value].
/// Always valid JSON text, because core parses it with serde_json.
String encodeSetting(SettingEntry e, Object value) => jsonEncode(value);

/// True when [raw] is valid JSON text (what core always stores).
bool isJsonText(String raw) {
  try {
    jsonDecode(raw);
    return true;
  } catch (_) {
    return false;
  }
}

/// The value for the raw stored string; missing or unreadable gives the default.
/// Reads JSON text, and also old bare text (`seconds:30`, `album`, `true`).
Object? decodeSetting(SettingEntry e, String? raw) {
  final def = e.def;
  if (raw == null) return def;
  Object? v;
  try {
    v = jsonDecode(raw);
  } catch (_) {
    v = raw.trim();
  }
  if (def is bool) return v is bool ? v : (v == 'true' ? true : (v == 'false' ? false : def));
  if (def is int) return v is num ? v.toInt() : (v is String ? int.tryParse(v.trim()) ?? def : def);
  if (def is Map) return v is Map ? Map<String, dynamic>.from(v) : def;
  if (def is String) return e.choices.any((c) => c.value == v) ? v : def;
  return v;
}
