/// Entry file for the Browse area: the four top-level pages the shell shows.
library;

export 'nav.dart' show openAlbum, openArtist, openPlaylist, openMix, openLiked;
export 'pages/home_page.dart' show HomePage;
export 'pages/library_page.dart' show LibraryPage;
export 'pages/search_page.dart' show SearchPage;
export 'providers.dart' show browseDataProvider, networkKindProvider, isOfflineProvider;
