/// One search index for Settings: every registry entry, plus the rows and pages that are
/// drawn by hand (Playback's quality and volume rows, the Alarm page, Downloads).
/// A row matches on the title and subtitle shown on its page, the page title and some keywords.
/// Ids are the [SettingAnchor] ids the pages wrap their rows in.
library;

import '../../../core/desktop/desktop.dart';
import '../../../core/desktop/device_word.dart';
import 'settings_registry.dart';

/// Where a hand-drawn row or page lives.
const alarmPageId = 'alarm';
const downloadsPageId = 'downloads';
const aiPageId = 'ai';
const crashLogPageId = 'crash';

/// Titles of the pages that are not in [settingPages].
const _extraPageTitles = {
  alarmPageId: 'Alarm',
  downloadsPageId: 'Downloads',
  aiPageId: 'AI',
  crashLogPageId: 'Crash log',
};

String searchPageTitle(String page) => _extraPageTitles[page] ?? pageById(page).title;

class SearchRow {
  const SearchRow({required this.id, required this.page, required this.title, this.subtitle, this.keywords = '', this.shownTitle, this.isPage = false});

  /// The [SettingAnchor] id, or the page id when [isPage] (open the page, no jump).
  final String id;
  final String page;

  /// The title as it is written on the page.
  final String title;
  final String? subtitle;
  final String keywords;

  /// What the result says when it differs from [title] (a bare "Volume" is shown as "Alarm volume").
  final String? shownTitle;
  final bool isPage;

  String get resultTitle => shownTitle ?? title;
  String get resultSubtitle => isPage ? (subtitle ?? '') : searchPageTitle(page);
  String get _hay => '$title ${shownTitle ?? ''} ${subtitle ?? ''} ${isPage ? '' : searchPageTitle(page)} $keywords'.toLowerCase();
}

/// Rows that are not in the registry. Keep in step with the pages (ids as used by SettingAnchor).
const nonRegistryRows = <SearchRow>[
  SearchRow(id: 'alarm', page: 'alarm', title: 'Alarm', subtitle: 'Wake-up alarm and sleep timer fade', isPage: true, keywords: 'wake up clock sleep timer'),
  SearchRow(id: 'about', page: 'about', title: 'About Serene', subtitle: 'Version, check for updates, beta updates', isPage: true, keywords: 'app version core licence new release update beta early'),
  SearchRow(id: crashLogPageId, page: crashLogPageId, title: 'Crash log', subtitle: 'What went wrong, kept on this phone', isPage: true, keywords: 'crashes error report problem'),
  SearchRow(id: 'ai', page: 'ai', title: 'AI', subtitle: 'Your own keys for Ask Serene', isPage: true, keywords: 'keys gemini chatgpt claude artificial intelligence'),
  SearchRow(id: 'playback.quality.wifi', page: 'playback', title: 'Wi-Fi', keywords: 'quality low normal high very high streaming'),
  SearchRow(id: 'playback.quality.mobile', page: 'playback', title: 'Mobile data', keywords: 'quality low normal high very high streaming cellular'),
  SearchRow(id: 'playback.quality.download', page: 'playback', title: 'Download quality', keywords: 'low normal high very high offline'),
  SearchRow(id: 'playback.datasaver', page: 'playback', title: 'Data saver', subtitle: 'Use less mobile data'),
  SearchRow(id: 'playback.normalise', page: 'playback', title: 'Normalise volume', subtitle: 'Loud and quiet songs play at one level', keywords: 'loudness'),
  SearchRow(id: 'playback.mono', page: 'playback', title: 'Mono audio', keywords: 'channels'),
  SearchRow(id: 'playback.carmode', page: 'playback', title: 'Car mode', keywords: 'driving'),
  SearchRow(id: 'alarm.time', page: 'alarm', title: 'Alarm time', keywords: 'clock wake up'),
  SearchRow(id: 'alarm.days', page: 'alarm', title: 'Days', keywords: 'alarm repeat weekdays'),
  SearchRow(id: 'alarm.wake', page: 'alarm', title: 'Wake up to', keywords: 'alarm song music'),
  SearchRow(id: 'alarm.fade', page: 'alarm', title: 'Fade in', subtitle: 'Starts quiet, grows to full volume', keywords: 'alarm'),
  SearchRow(id: 'alarm.volume', page: 'alarm', title: 'Volume', shownTitle: 'Alarm volume', keywords: 'alarm loud'),
  SearchRow(id: 'downloads.network', page: 'downloads', title: 'Download over', keywords: 'wi-fi mobile data'),
  SearchRow(id: 'downloads.cap', page: 'downloads', title: 'Monthly mobile data cap', keywords: 'limit'),
  SearchRow(id: 'downloads.smart', page: 'downloads', title: 'Smart downloads', subtitle: 'Keeps what you play lately on this $deviceWord', keywords: 'cache recent'),
  SearchRow(id: 'downloads.liked', page: 'downloads', title: 'Liked songs', keywords: 'what counts'),
  SearchRow(id: 'downloads.mixes', page: 'downloads', title: 'Daily mixes', keywords: 'what counts'),
  SearchRow(id: 'downloads.storage', page: 'downloads', title: 'Storage', keywords: 'size limit space gb recommended'),
  SearchRow(id: 'downloads.charging', page: 'downloads', title: 'Only while charging', subtitle: 'Smart downloads only', keywords: 'battery'),
  SearchRow(id: 'downloads.songs', page: 'downloads', title: 'Songs on this $deviceWord', subtitle: 'Remove songs or keep smart ones', keywords: 'downloaded files'),
];

bool _phoneRow(SearchRow r) =>
    r.page == alarmPageId || const {'playback.quality.mobile', 'playback.datasaver', 'playback.carmode', 'downloads.network', 'downloads.cap'}.contains(r.id);

/// Rows whose page title, row title, subtitle or keywords contain every word of [query].
/// Registry notes are left out. The Alarm page comes first, then the rest in page order.
List<SearchRow> searchIndex(String query) {
  final words = query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return const [];
  final others = [for (final r in nonRegistryRows) if (!isDesktop || !_phoneRow(r)) r];
  final all = <SearchRow>[
    for (final r in others)
      if (r.isPage) r,
    for (final e in settingEntries)
      if (e.kind != SettingKind.note)
        SearchRow(id: e.id, page: e.page, title: e.title, subtitle: e.subtitle, keywords: '${e.section} ${e.keywords}'),
    for (final r in others)
      if (!r.isPage) r,
  ];
  return [
    for (final r in all)
      if (words.every(r._hay.contains)) r,
  ];
}
