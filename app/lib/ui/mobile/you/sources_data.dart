/// Data for Music sources and Sources and plugins: which plugins count as
/// sources, the provider priority summary, and the "Better picks" state.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/desktop/device_word.dart';
import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import 'you_backend.dart';
import 'you_providers.dart';

/// Plugins that play music (the "Installed" lists). Metadata and importer
/// plugins are shown elsewhere (Better picks, provider priority).
bool isSource(api.InstalledPlugin p) => p.kinds.isEmpty || p.kinds.contains(api.PluginKind.source);

/// Plugins that ship as examples or demos: not offered in the Available lists.
/// The bridge models have no manifest flag for this, so it goes by id, name or a
/// description that starts with "Example" / "Demo".
bool isDemoPlugin({required String id, required String name, String? description}) {
  final word = RegExp(r'(^|[^a-z])(example|demo)([^a-z]|$)', caseSensitive: false);
  final d = (description ?? '').trim().toLowerCase();
  return word.hasMatch(id) || word.hasMatch(name) || d.startsWith('example') || d.startsWith('demo') || d.contains('example source plugin');
}

/// Health of a source for display, or null when it is switched off (or waiting for a key).
SourceHealth? sourceHealthOf(api.InstalledPlugin p, api.SourceHealth? h, {bool needsKey = false}) {
  if (!p.enabled || needsKey) return null;
  return switch (h?.status) {
    api.HealthStatus.slow => SourceHealth.slow,
    api.HealthStatus.down => SourceHealth.down,
    _ => SourceHealth.ok,
  };
}

const _providerNames = {
  'deezer': 'Deezer',
  'itunes': 'iTunes',
  'musicbrainz': 'MusicBrainz',
  'youtube-music': 'YouTube Music',
  'youtube_music': 'YouTube Music',
  'ytmusic': 'YouTube Music',
  'spotify': 'Spotify',
  'lastfm': 'Last.fm',
  'listenbrainz': 'ListenBrainz',
  'lrclib': 'LRCLIB',
  'musixmatch': 'Musixmatch',
  'genius': 'Genius',
  'discogs': 'Discogs',
};

String providerName(String id) {
  // Plugin ids can be namespaced ("serene.musicbrainz"): name them by the last part.
  id = id.contains('.') ? id.substring(id.lastIndexOf('.') + 1) : id;
  final known = _providerNames[id.toLowerCase()];
  if (known != null) return known;
  return id.isEmpty ? id : id[0].toUpperCase() + id.substring(1);
}

/// The three fields the priority sheet edits: (core field key, tab label, word used in the rows).
const priorityFields = <(String, String, String)>[
  ('artwork', 'Covers', 'covers'),
  ('title', 'Names', 'names'),
  ('lyrics', 'Lyrics', 'lyrics'),
];

List<String> priorityOrder(api.ProviderPriority p, String field) =>
    p.perField.where((f) => f.field == field).firstOrNull?.order ?? p.defaultOrder;

bool hasOwnOrder(api.ProviderPriority p, String field) => p.perField.any((f) => f.field == field && f.order.isNotEmpty);

/// The two lines of the provider summary row: ("Covers: Deezer first", "Names · Lyrics set too").
(String, String) prioritySummary(api.ProviderPriority p) {
  final covers = priorityOrder(p, 'artwork');
  final first = covers.isEmpty ? 'Covers: default order' : 'Covers: ${providerName(covers.first)} first';
  final others = [for (final f in priorityFields.skip(1)) if (hasOwnOrder(p, f.$1)) f.$2];
  final second = others.isEmpty
      ? 'Names and Lyrics follow the same order'
      : '${others.join(' · ')} set too';
  return (first, second);
}

/// True when plugin id [pluginId] is the provider named [orderId] in the priority lists.
/// Ids can be namespaced ("serene.musicbrainz" vs "musicbrainz"): compare the last part too.
bool sameProvider(String pluginId, String orderId) {
  String last(String s) => (s.contains('.') ? s.substring(s.lastIndexOf('.') + 1) : s).toLowerCase();
  return pluginId == orderId || last(pluginId) == last(orderId);
}

api.InstalledPlugin? pluginForProvider(List<api.InstalledPlugin> plugins, String orderId) =>
    plugins.where((p) => p.id == orderId).firstOrNull ?? plugins.where((p) => sameProvider(p.id, orderId)).firstOrNull;

/// Providers known to supply lyrics only (used when the plugin itself is not installed to ask).
const _lyricsOnly = {'lrclib', 'musixmatch', 'genius'};

/// Can [orderId] supply [field] ('artwork', 'title' or 'lyrics')? Uses the plugin's own `provides`
/// list when it is installed; otherwise the well-known lyrics-only names are kept to the Lyrics tab.
bool suppliesField(List<api.InstalledPlugin> plugins, String orderId, String field) {
  final p = pluginForProvider(plugins, orderId);
  if (p != null && p.provides.isNotEmpty) {
    if (field == 'lyrics') return p.provides.contains(api.PluginFunction.getLyrics);
    return p.provides.any((f) => const {api.PluginFunction.search, api.PluginFunction.getTrack, api.PluginFunction.getAlbum, api.PluginFunction.getArtist}.contains(f));
  }
  if (p != null) return true;
  final lyricsOnly = _lyricsOnly.contains(orderId.contains('.') ? orderId.substring(orderId.lastIndexOf('.') + 1).toLowerCase() : orderId.toLowerCase());
  return field == 'lyrics' ? true : !lyricsOnly;
}

/// A "Better picks" service: Last.fm, ListenBrainz, Spotify.
class BetterPick {
  const BetterPick({required this.id, required this.name, required this.subtitle, required this.icon, required this.pluginId, required this.connected, this.repoPlugin, this.unavailable = false});
  final String id;
  final String name;
  final String subtitle;
  final SereneIconData icon;

  /// The installed plugin that connects it, or null when it is not installed.
  final String? pluginId;
  final bool connected;

  /// Where to install it from when it is not installed but an added repo has it.
  final api.AvailablePlugin? repoPlugin;

  /// No plugin can exist for it (Spotify closed related artists and recommendations to new apps).
  final bool unavailable;
}

/// (key, name, subtitle, icon, plugin ids it may go by). The first id is the one the public repo uses;
/// the rest are aliases so older ids keep working.
const _picks = <(String, String, String, SereneIconData, List<String>)>[
  ('lastfm', 'Last.fm', 'Similar artists and genre tags', SereneIcons.shareNodes, ['serene.lastfm', 'lastfm', 'last-fm', 'serene.last-fm']),
  ('listenbrainz', 'ListenBrainz', 'Open picks · no key needed', SereneIcons.globe, ['serene.listenbrainz', 'listenbrainz', 'serene.listen-brainz']),
  ('spotify', 'Spotify', 'Not available: Spotify closed these to new apps', SereneIcons.alertCircle, ['serene.spotify', 'spotify']),
];


/// Connected means the plugin is installed, on, and has every secret it asks for.
final betterPicksProvider = FutureProvider.autoDispose<List<BetterPick>>((ref) async {
  final needs = await ref.watch(needsKeyProvider.future);
  final plugins = await ref.watch(installedPluginsProvider.future);
  final available = ref.watch(availablePluginsProvider).value ?? const <api.AvailablePlugin>[];
  final out = <BetterPick>[];
  for (final (id, name, sub, icon, ids) in _picks) {
    final p = plugins.where((p) => ids.contains(p.id)).firstOrNull;
    var connected = p != null && p.enabled;
    if (connected) connected = !needs.contains(p.id);
    final repo = p != null ? null : available.where((a) => ids.contains(a.id) && a.installedVersion == null).firstOrNull;
    out.add(BetterPick(id: id, name: name, subtitle: p != null && p.enabled && !connected && id != 'spotify' ? 'Needs a key' : sub, icon: icon, pluginId: p?.id, connected: connected, repoPlugin: repo, unavailable: id == 'spotify'));
  }
  return out;
});

/// What the priority sheet needs to know about the providers in its lists.
class ProviderInfo {
  const ProviderInfo({required this.plugins, required this.noKey, this.unavailable = const {}});
  final List<api.InstalledPlugin> plugins;

  /// Providers that need a key and have none (their plugin ids, plus the pick keys for ones not installed).
  final Set<String> noKey;

  /// Providers that cannot be added at all (Spotify).
  final Set<String> unavailable;

  bool isUnavailable(String orderId) => unavailable.any((k) => sameProvider(k, orderId));
  bool isKeyless(String orderId) => noKey.any((k) => sameProvider(k, orderId));
  bool supplies(String orderId, String field) => suppliesField(plugins, orderId, field);
}

final providerInfoProvider = FutureProvider.autoDispose<ProviderInfo>((ref) async {
  final needs = await ref.watch(needsKeyProvider.future);
  final plugins = await ref.watch(installedPluginsProvider.future);
  final picks = await ref.watch(betterPicksProvider.future);
  final noKey = <String>{
    for (final p in picks) if (!p.connected) p.pluginId ?? p.id,
  };
  for (final p in plugins) {
    if (picks.any((k) => k.pluginId == p.id)) continue;
    if (p.enabled && needs.contains(p.id)) noKey.add(p.id);
  }
  return ProviderInfo(plugins: plugins, noKey: noKey, unavailable: {for (final p in picks) if (p.unavailable) p.id});
});

/// One line for a bundled plugin on Sources and plugins.
String builtInLine(api.InstalledPlugin p) {
  final known = switch (p.id.contains('.') ? p.id.substring(p.id.lastIndexOf('.') + 1) : p.id) {
    'deezer' => 'Covers, names and related songs',
    'itunes' => 'Covers and names',
    'musicbrainz' => 'Names, credits and release info',
    'lrclib' => 'Synced lyrics',
    'spotify-import' => 'Imports Spotify playlists',
    'youtube-import' => 'Imports YouTube playlists',
    _ => null,
  };
  if (known != null) return known;
  final d = p.description?.split(RegExp(r'(?<=[.!?])\s')).first.trim();
  return d == null || d.isEmpty ? 'v${p.version}' : d;
}

/// Bundled plugins: shipped with the app (no repo), and not an audio source.
List<api.InstalledPlugin> builtInPlugins(List<api.InstalledPlugin> all) => all.where((p) => p.repoUrl == null && !isSource(p)).toList();

/// Words under the source circles: "Fernmark slow · Oakline down, using Harbor".
/// Each entry is (text, health or null for plain text).
List<(String, SourceHealth?)> sourceNote(List<api.InstalledPlugin> sources, List<api.SourceHealth> health, {Set<String> needsKey = const {}}) {
  final parts = <(String, SourceHealth?)>[];
  api.SourceHealth? of(String id) => health.where((h) => h.pluginId == id).firstOrNull;
  var anyDown = false;
  for (final p in sources.where((p) => p.enabled && !needsKey.contains(p.id))) {
    final s = of(p.id)?.status;
    if (s == api.HealthStatus.slow) {
      if (parts.isNotEmpty) parts.add((' · ', null));
      parts.add(('${p.name} slow', SourceHealth.slow));
    } else if (s == api.HealthStatus.down) {
      anyDown = true;
      if (parts.isNotEmpty) parts.add((' · ', null));
      parts.add(('${p.name} down', SourceHealth.down));
    }
  }
  if (parts.isEmpty) return const [('All sources are working', null)];
  if (anyDown) {
    final ranked = [...sources.where((p) => p.enabled)]..sort((a, b) => (a.sourceRank ?? 1 << 20).compareTo(b.sourceRank ?? 1 << 20));
    final next = ranked.where((p) => of(p.id)?.status == api.HealthStatus.working).firstOrNull;
    if (next != null) parts.add((', using ${next.name}', null));
  }
  return parts;
}

/// The state line of a source row: "Working · v2.3.1", "Slow · v1.4.0 · update ready".
/// Returns (coloured word, health for its colour, rest of the line).
(String, SourceHealth?, String) sourceStateLine(api.InstalledPlugin p, api.SourceHealth? h, {bool updateReady = false, String? fallbackTo, bool needsKey = false}) {
  final ver = 'v${p.version}';
  if (!p.enabled) return ('Off', null, ' · $ver');
  if (needsKey) return ('Needs a key', null, ' · $ver');
  final word = switch (h?.status) {
    api.HealthStatus.working => 'Working',
    api.HealthStatus.slow => 'Slow',
    api.HealthStatus.down => 'Down',
    _ => 'Not checked yet',
  };
  final tone = switch (h?.status) {
    api.HealthStatus.slow => SourceHealth.slow,
    api.HealthStatus.down => SourceHealth.down,
    _ => null,
  };
  final rest = h?.status == api.HealthStatus.down && fallbackTo != null
      ? ' · falling back to $fallbackTo'
      : ' · ${p.id.startsWith('local') ? (p.description ?? "this $deviceWord's music") : ver}${updateReady ? ' · update ready' : ''}';
  return (word, tone, rest);
}

/// One calm line for the plugin log, built from its lines; null when nothing needs saying.
/// The raw lines stay behind "Details".
String? logSummary(List<api.PluginLogLine> logs) {
  final bad = logs.where((l) => const {'warn', 'warning', 'error'}.contains(l.level.toLowerCase())).toList();
  if (bad.isEmpty) return null;
  final all = bad.map((l) => l.message.toLowerCase()).join('\n');
  if (all.contains('login_required') || all.contains('sign in to confirm') || all.contains('blocked')) {
    return 'The service is blocking these servers right now. Songs play from another source meanwhile.';
  }
  if (all.contains('companion is starting') || all.contains('starting')) return 'The helper is still starting up. This usually clears in a moment.';
  if (all.contains('timed out') || all.contains('timeout') || all.contains('network')) return 'The connection was slow or dropped a few times.';
  return 'Some requests failed recently.';
}

/// Sources that need a key and have none, as core reports them (by plugin id).
final needsKeyInfoProvider = FutureProvider.autoDispose<Map<String, api.SourceNeedsKey>>((ref) async {
  final list = await ref.watch(youBackendProvider).sourcesNeedingKey();
  return {for (final n in list) n.pluginId: n};
});

/// Ids of the sources that need a key.
final needsKeyProvider = FutureProvider.autoDispose<Set<String>>((ref) async => (await ref.watch(needsKeyInfoProvider.future)).keys.toSet());
