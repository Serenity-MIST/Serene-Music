import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Names one of the Serene mockup icons (an SVG in `assets/icons/`).
@immutable
class SereneIconData {
  const SereneIconData(this.name);

  /// File name without the `.svg` extension.
  final String name;

  /// Asset path to bundle and load.
  String get asset => 'assets/icons/$name.svg';

  @override
  bool operator ==(Object other) =>
      other is SereneIconData && other.name == name;

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() => 'SereneIconData($name)';
}

/// Every icon taken from the design mockups. Use with [SereneIcon].
abstract final class SereneIcons {
  /// Bottom nav Search tab, search fields.
  static const search = SereneIconData('search');

  /// Add buttons (library header, sources, key rows).
  static const plus = SereneIconData('plus');

  /// Large cream heart on the Liked Songs cover (24x22 box).
  static const heartCover = SereneIconData('heart_cover');

  /// Sort control next to the Recent label.
  static const sort = SereneIconData('sort');

  /// List/grid toggle, list view.
  static const viewList = SereneIconData('view_list');

  /// List/grid toggle, grid view.
  static const viewGrid = SereneIconData('view_grid');

  /// Downloads settings, downloaded songs rows.
  static const download = SereneIconData('download');

  /// Downloaded-song badge on playlist rows (stroke 2.6).
  static const downloadedArrow = SereneIconData('downloaded_arrow');

  /// Downloaded badge on the offline home (CSS data-URI mark, stroke 3.2).
  static const downloadedArrowBold = SereneIconData('downloaded_arrow_bold');

  /// Folders in the library, move to folder, play files on this phone.
  static const folder = SereneIconData('folder');

  /// Mini player and expanded player pause (was fixed #0B0D10).
  static const pause = SereneIconData('pause');

  /// Bottom nav Home tab.
  static const home = SereneIconData('home');

  /// Bottom nav Library tab.
  static const library = SereneIconData('library');

  /// Bottom nav Profile tab, profile avatar.
  static const profile = SereneIconData('profile');

  /// Settings row for this phone.
  static const settings = SereneIconData('settings');

  /// This phone (sync devices).
  static const phone = SereneIconData('phone');

  /// PC device (sync devices).
  static const desktop = SereneIconData('desktop');

  /// Stats row in Profile.
  static const barChart = SereneIconData('bar_chart');

  /// Row chevrons in lists and settings.
  static const chevronRight = SereneIconData('chevron_right');

  /// Star (Stats / favourites).
  static const star = SereneIconData('star');

  /// Back button (chevron left) on every pushed screen.
  static const back = SereneIconData('back');

  /// Playback section icon in Settings (outlined triangle).
  static const playOutline = SereneIconData('play_outline');

  /// Play and mini player play (was fixed #0B0D10).
  static const play = SereneIconData('play');

  /// Music sources row in Settings.
  static const crosshair = SereneIconData('crosshair');

  /// Your data / sync row.
  static const sync = SereneIconData('sync');

  /// Wi-Fi quality row.
  static const wifi = SereneIconData('wifi');

  /// Mobile data quality row.
  static const signalBars = SereneIconData('signal_bars');

  /// Smart radio when the queue ends.
  static const radioWaves = SereneIconData('radio_waves');

  /// Sleep timer.
  static const moon = SereneIconData('moon');

  /// Car mode setting row.
  static const steeringWheel = SereneIconData('steering_wheel');

  /// Smart downloads.
  static const sparkles = SereneIconData('sparkles');

  /// Only while charging.
  static const bolt = SereneIconData('bolt');

  /// Add source from repo URL.
  static const link = SereneIconData('link');

  /// Provider priority.
  static const layers = SereneIconData('layers');

  /// Last.fm / better picks connection.
  static const shareNodes = SereneIconData('share_nodes');

  /// ListenBrainz / open picks.
  static const globe = SereneIconData('globe');

  /// Optional/Spotify notice (circle with !).
  static const alertCircle = SereneIconData('alert_circle');

  /// Import playlists.
  static const importTray = SereneIconData('import_tray');

  /// Private session.
  static const eyeOff = SereneIconData('eye_off');

  /// Hidden songs and artists, do not play this artist.
  static const block = SereneIconData('block');

  /// Crash log.
  static const document = SereneIconData('document');

  /// About Serene, hint circles.
  static const info = SereneIconData('info');

  /// Local-only data / key stored on this phone.
  static const lock = SereneIconData('lock');

  /// Provider priority drag handle (three lines).
  static const dragHandle = SereneIconData('drag_handle');

  /// Edit playlist / edit a song.
  static const edit = SereneIconData('edit');

  /// Supabase project row.
  static const database = SereneIconData('database');

  /// Weekly backups, history.
  static const clock = SereneIconData('clock');

  /// Export backup file.
  static const upload = SereneIconData('upload');

  /// Show QR for a new device (concentric dashed rings).
  static const scan = SereneIconData('scan');

  /// Done tick in restore steps (stroke 2.2 / 2.8).
  static const check = SereneIconData('check');

  /// Try again / restore everything (stroke 2.2 / 2.6).
  static const refresh = SereneIconData('refresh');

  /// More menu on song rows (filled dots).
  static const moreHorizontal = SereneIconData('more_horizontal');

  /// More menu in the now playing header (filled dots, vertical).
  static const moreVertical = SereneIconData('more_vertical');

  /// Shuffle button and player control.
  static const shuffle = SereneIconData('shuffle');

  /// Follow artist.
  static const userAdd = SereneIconData('user_add');

  /// Now playing indicator bars (was fixed amber, stroke 3).
  static const nowPlayingBars = SereneIconData('now_playing_bars');

  /// Album download button (shaft starts at y=4).
  static const downloadAlt = SereneIconData('download_alt');

  /// Hidden row marker (slash runs bottom left to top right).
  static const eyeOffAlt = SereneIconData('eye_off_alt');

  /// Close / exit / cancel.
  static const close = SereneIconData('close');

  /// Change cover photo.
  static const camera = SereneIconData('camera');

  /// Reorder handle on playlist rows (two lines).
  static const dragHandle2 = SereneIconData('drag_handle_2');

  /// Remove from playlist (short minus).
  static const minusSmall = SereneIconData('minus_small');

  /// Repeat all.
  static const repeat = SereneIconData('repeat');

  /// Repeat one.
  static const repeatOne = SereneIconData('repeat_one');

  /// Repeat in the concept video (rounded arcs, three paths).
  static const repeatAlt = SereneIconData('repeat_alt');

  /// Play next confirmation / queue row.
  static const queueNext = SereneIconData('queue_next');

  /// Top genre in Stats, songs.
  static const musicNote = SereneIconData('music_note');

  /// Search result rows for songs (wider note).
  static const musicNoteAlt = SereneIconData('music_note_alt');

  /// Share as image (Recap).
  static const share = SereneIconData('share');

  /// Remove all smart downloads, delete.
  static const trash = SereneIconData('trash');

  /// Downloaded songs done mark.
  static const checkCircle = SereneIconData('check_circle');

  /// Download row pending / remove (long minus).
  static const minus = SereneIconData('minus');

  /// Downloading rows (stroke 3).
  static const arrowDown = SereneIconData('arrow_down');

  /// Car mode screen mark.
  static const car = SereneIconData('car');

  /// Skip previous (was fixed cream fill).
  static const skipPrevious = SereneIconData('skip_previous');

  /// Skip next (was fixed cream fill).
  static const skipNext = SereneIconData('skip_next');

  /// Like button, not liked.
  static const heart = SereneIconData('heart');

  /// Like button, liked (was fixed amber fill).
  static const heartFilled = SereneIconData('heart_filled');

  /// Daily mix.
  static const mix = SereneIconData('mix');

  /// Collapse player / dropdown.
  static const chevronDown = SereneIconData('chevron_down');

  /// Fade out / audio fades.
  static const waveform = SereneIconData('waveform');

  /// Fade in (triangle wedge).
  static const fadeIn = SereneIconData('fade_in');

  /// Volume row.
  static const volume = SereneIconData('volume');

  /// Selected quality tick (stroke 3).
  static const checkBold = SereneIconData('check_bold');

  /// Remembered choice note.
  static const bookmark = SereneIconData('bookmark');

  /// Album load error (disc).
  static const disc = SereneIconData('disc');

  /// Offline banner.
  static const cloudOff = SereneIconData('cloud_off');

  /// Lyrics chip in the expanded player.
  static const lyrics = SereneIconData('lyrics');

  /// Calm mode chip.
  static const calmWave = SereneIconData('calm_wave');

  /// Queue chip in the expanded player.
  static const queueAdd = SereneIconData('queue_add');

  /// All icons, in the order above.
  /// Pin to Library (no mockup icon; drawn in the same style).
  static const pin = SereneIconData('pin');

  /// Pinned (no mockup icon; same style, filled).
  static const pinFilled = SereneIconData('pin_filled');

  /// Copy (no mockup icon; same style).
  static const copy = SereneIconData('copy');

  /// New folder (no mockup icon; folder from board 01 with a plus).
  static const folderPlus = SereneIconData('folder_plus');

  /// Sign out (no mockup icon; same style).
  static const logout = SereneIconData('logout');

  static const all = <SereneIconData>[
    pin,
    pinFilled,
    copy,
    folderPlus,
    logout,
    search,
    plus,
    heartCover,
    sort,
    viewList,
    viewGrid,
    download,
    downloadedArrow,
    downloadedArrowBold,
    folder,
    pause,
    home,
    library,
    profile,
    settings,
    phone,
    desktop,
    barChart,
    chevronRight,
    star,
    back,
    playOutline,
    play,
    crosshair,
    sync,
    wifi,
    signalBars,
    radioWaves,
    moon,
    steeringWheel,
    sparkles,
    bolt,
    link,
    layers,
    shareNodes,
    globe,
    alertCircle,
    importTray,
    eyeOff,
    block,
    document,
    info,
    lock,
    dragHandle,
    edit,
    database,
    clock,
    upload,
    scan,
    check,
    refresh,
    moreHorizontal,
    moreVertical,
    shuffle,
    userAdd,
    nowPlayingBars,
    downloadAlt,
    eyeOffAlt,
    close,
    camera,
    dragHandle2,
    minusSmall,
    repeat,
    repeatOne,
    repeatAlt,
    queueNext,
    musicNote,
    musicNoteAlt,
    share,
    trash,
    checkCircle,
    minus,
    arrowDown,
    car,
    skipPrevious,
    skipNext,
    heart,
    heartFilled,
    mix,
    chevronDown,
    waveform,
    fadeIn,
    volume,
    checkBold,
    bookmark,
    disc,
    cloudOff,
    lyrics,
    calmWave,
    queueAdd,
  ];
}

/// Draws a [SereneIconData], tinted like Flutter's own Icon widget.
///
/// Colour falls back to the ambient [IconTheme] colour, then the
/// [DefaultTextStyle] colour. Size falls back to the [IconTheme] size, then 24.
/// The tint is applied to `currentColor` inside the SVG, so multi-tone icons
/// keep any fixed colours of their own.
class SereneIcon extends StatelessWidget {
  const SereneIcon(
    this.icon, {
    super.key,
    this.size,
    this.color,
    this.semanticLabel,
  });

  final SereneIconData icon;
  final double? size;
  final Color? color;

  /// Spoken label. When null the icon is hidden from screen readers.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final iconTheme = IconTheme.of(context);
    final double s = size ?? iconTheme.size ?? 24.0;
    final Color c = color ??
        iconTheme.color ??
        DefaultTextStyle.of(context).style.color ??
        const Color(0xFF000000);
    final Widget picture = SvgPicture.asset(
      icon.asset,
      width: s,
      height: s,
      theme: SvgTheme(currentColor: c),
    );
    if (semanticLabel == null) {
      return ExcludeSemantics(child: picture);
    }
    return Semantics(label: semanticLabel, image: true, child: picture);
  }
}
