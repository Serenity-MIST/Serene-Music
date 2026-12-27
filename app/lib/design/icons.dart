import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:lucide_icons_flutter/lucide_icons_600.dart';
import 'package:serene_music/core/themes/theme_package.dart';
import 'package:serene_music/design/theme/skin.dart';
import 'package:serene_music/design/theme/theme_art.dart';
import 'package:serene_music/design/tokens.dart';

/// Names one Serene icon. Most are drawn from the Lucide icon font ([lucide]);
/// the few without a good Lucide match (filled shapes, the Serene marks) stay
/// as the SVG in `assets/icons/`. The SVG is kept for every icon, so
/// `SereneIcon` can fall back to it and the before/after sheets can show both.
@immutable
class SereneIconData {
  const SereneIconData(this.name, {this.lucide, this.lucideBold});

  /// The same glyph at stroke weight 600, for the active nav tab (#129). Null when the
  /// icon has no heavier twin.
  final IconData? lucideBold;

  /// The Lucide glyph, or null when this icon is drawn from its SVG.
  final IconData? lucide;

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
  static const search = SereneIconData('search', lucide: LucideIcons.search, lucideBold: LucideIcons600.search);

  /// Add buttons (library header, sources, key rows).
  static const plus = SereneIconData('plus', lucide: LucideIcons.plus);

  /// Large cream heart on the Liked Songs cover (24x22 box).
  static const heartCover = SereneIconData('heart_cover');

  /// Sort control next to the Recent label.
  static const sort = SereneIconData('sort', lucide: LucideIcons.arrowUpDown);

  /// List/grid toggle, list view.
  static const viewList = SereneIconData('view_list', lucide: LucideIcons.list);

  /// List/grid toggle, grid view.
  static const viewGrid = SereneIconData('view_grid', lucide: LucideIcons.layoutGrid);

  /// Downloads settings, downloaded songs rows.
  static const download = SereneIconData('download', lucide: LucideIcons.download);

  /// Downloaded-song badge on playlist rows (stroke 2.6).
  static const downloadedArrow = SereneIconData('downloaded_arrow', lucide: LucideIcons.circleArrowDown);

  /// Downloaded badge on the offline home (CSS data-URI mark, stroke 3.2).
  static const downloadedArrowBold = SereneIconData('downloaded_arrow_bold', lucide: LucideIcons600.circleArrowDown);

  /// Folders in the library, move to folder, play files on this phone.
  static const folder = SereneIconData('folder', lucide: LucideIcons.folder);

  /// Mini player and expanded player pause (was fixed #0B0D10).
  static const pause = SereneIconData('pause');

  /// Bottom nav Home tab.
  static const home = SereneIconData('home', lucide: LucideIcons.house, lucideBold: LucideIcons600.house);

  /// Bottom nav Library tab.
  static const library = SereneIconData('library', lucide: LucideIcons.library, lucideBold: LucideIcons600.library);

  /// Bottom nav Profile tab, profile avatar.
  static const profile = SereneIconData('profile', lucide: LucideIcons.user, lucideBold: LucideIcons600.user);

  /// Settings row for this phone.
  static const settings = SereneIconData('settings', lucide: LucideIcons.settings);

  /// This phone (sync devices).
  static const phone = SereneIconData('phone', lucide: LucideIcons.smartphone);

  /// PC device (sync devices).
  static const desktop = SereneIconData('desktop', lucide: LucideIcons.monitor);

  /// Stats row in Profile.
  static const barChart = SereneIconData('bar_chart', lucide: LucideIcons.chartNoAxesColumn);

  /// Row chevrons in lists and settings.
  static const chevronRight = SereneIconData('chevron_right', lucide: LucideIcons.chevronRight);

  /// Star (Stats / favourites).
  static const star = SereneIconData('star', lucide: LucideIcons.star);

  /// Back button (chevron left) on every pushed screen.
  static const back = SereneIconData('back', lucide: LucideIcons.chevronLeft);

  /// Playback section icon in Settings (outlined triangle).
  static const playOutline = SereneIconData('play_outline', lucide: LucideIcons.play);

  /// Play and mini player play (was fixed #0B0D10).
  static const play = SereneIconData('play');

  /// Music sources row in Settings.
  static const crosshair = SereneIconData('crosshair', lucide: LucideIcons.crosshair);

  /// Your data / sync row.
  static const sync = SereneIconData('sync', lucide: LucideIcons.refreshCw);

  /// Wi-Fi quality row.
  static const wifi = SereneIconData('wifi', lucide: LucideIcons.wifi);

  /// Mobile data quality row.
  static const signalBars = SereneIconData('signal_bars', lucide: LucideIcons.signal);

  /// Smart radio when the queue ends.
  static const radioWaves = SereneIconData('radio_waves', lucide: LucideIcons.radio);

  /// Sleep timer.
  static const moon = SereneIconData('moon', lucide: LucideIcons.moon);

  /// Car mode setting row.
  static const steeringWheel = SereneIconData('steering_wheel', lucide: LucideIcons.steeringWheel);

  /// Smart downloads.
  static const sparkles = SereneIconData('sparkles', lucide: LucideIcons.sparkles);

  /// Only while charging.
  static const bolt = SereneIconData('bolt', lucide: LucideIcons.zap);

  /// Add source from repo URL.
  static const link = SereneIconData('link', lucide: LucideIcons.link);

  /// Provider priority.
  static const layers = SereneIconData('layers', lucide: LucideIcons.layers);

  /// Last.fm / better picks connection.
  static const shareNodes = SereneIconData('share_nodes', lucide: LucideIcons.share2);

  /// ListenBrainz / open picks.
  static const globe = SereneIconData('globe', lucide: LucideIcons.globe);

  /// Optional/Spotify notice (circle with !).
  static const alertCircle = SereneIconData('alert_circle', lucide: LucideIcons.circleAlert);

  /// Import playlists.
  static const importTray = SereneIconData('import_tray', lucide: LucideIcons.inbox);

  /// Private session.
  static const eyeOff = SereneIconData('eye_off', lucide: LucideIcons.eyeOff);

  /// Hidden songs and artists, do not play this artist.
  static const block = SereneIconData('block', lucide: LucideIcons.ban);

  /// Crash log.
  static const document = SereneIconData('document', lucide: LucideIcons.fileText);

  /// About Serene, hint circles.
  static const info = SereneIconData('info', lucide: LucideIcons.info);

  /// Local-only data / key stored on this phone.
  static const lock = SereneIconData('lock', lucide: LucideIcons.lock);

  /// Provider priority drag handle (three lines).
  static const dragHandle = SereneIconData('drag_handle', lucide: LucideIcons.menu);

  /// Edit playlist / edit a song.
  static const edit = SereneIconData('edit', lucide: LucideIcons.pencil);

  /// Supabase project row.
  static const database = SereneIconData('database', lucide: LucideIcons.database);

  /// Weekly backups, history.
  static const clock = SereneIconData('clock', lucide: LucideIcons.clock);

  /// Export backup file.
  static const upload = SereneIconData('upload', lucide: LucideIcons.upload);

  /// Show QR for a new device (concentric dashed rings).
  static const scan = SereneIconData('scan', lucide: LucideIcons.scanLine);

  /// Done tick in restore steps (stroke 2.2 / 2.8).
  static const check = SereneIconData('check', lucide: LucideIcons.check);

  /// Try again / restore everything (stroke 2.2 / 2.6).
  static const refresh = SereneIconData('refresh', lucide: LucideIcons.rotateCw);

  /// More menu on song rows (filled dots).
  static const moreHorizontal = SereneIconData('more_horizontal', lucide: LucideIcons.ellipsis);

  /// More menu in the now playing header (filled dots, vertical).
  static const moreVertical = SereneIconData('more_vertical', lucide: LucideIcons.ellipsisVertical);

  /// Shuffle button and player control.
  static const shuffle = SereneIconData('shuffle', lucide: LucideIcons.shuffle);

  /// Follow artist.
  static const userAdd = SereneIconData('user_add', lucide: LucideIcons.userPlus);

  /// Now playing indicator bars (was fixed amber, stroke 3).
  static const nowPlayingBars = SereneIconData('now_playing_bars', lucide: LucideIcons.audioLines);

  /// Album download button (shaft starts at y=4).
  static const downloadAlt = SereneIconData('download_alt', lucide: LucideIcons.arrowDownToLine);

  /// Hidden row marker (slash runs bottom left to top right).
  static const eyeOffAlt = SereneIconData('eye_off_alt', lucide: LucideIcons.eyeOff);

  /// Close / exit / cancel.
  static const close = SereneIconData('close', lucide: LucideIcons.x);

  /// Change cover photo.
  static const camera = SereneIconData('camera', lucide: LucideIcons.camera);

  /// Reorder handle on playlist rows (two lines).
  static const dragHandle2 = SereneIconData('drag_handle_2', lucide: LucideIcons.equal);

  /// Remove from playlist (short minus).
  static const minusSmall = SereneIconData('minus_small', lucide: LucideIcons.minus);

  /// Repeat all.
  static const repeat = SereneIconData('repeat', lucide: LucideIcons.repeat);

  /// Repeat one.
  static const repeatOne = SereneIconData('repeat_one', lucide: LucideIcons.repeat1);

  /// Repeat in the concept video (rounded arcs, three paths).
  static const repeatAlt = SereneIconData('repeat_alt', lucide: LucideIcons.repeat2);

  /// Play next confirmation / queue row.
  static const queueNext = SereneIconData('queue_next', lucide: LucideIcons.listStart);

  /// Top genre in Stats, songs.
  static const musicNote = SereneIconData('music_note', lucide: LucideIcons.music);

  /// Search result rows for songs (wider note).
  static const musicNoteAlt = SereneIconData('music_note_alt', lucide: LucideIcons.music2);

  /// Share as image (Recap).
  static const share = SereneIconData('share', lucide: LucideIcons.share);

  /// Remove all smart downloads, delete.
  static const trash = SereneIconData('trash', lucide: LucideIcons.trash2);

  /// Downloaded songs done mark.
  static const checkCircle = SereneIconData('check_circle', lucide: LucideIcons.circleCheck);

  /// Download row pending / remove (long minus).
  static const minus = SereneIconData('minus', lucide: LucideIcons.minus);

  /// Downloading rows (stroke 3).
  static const arrowDown = SereneIconData('arrow_down', lucide: LucideIcons600.arrowDown);

  /// Car mode screen mark.
  static const car = SereneIconData('car', lucide: LucideIcons.car);

  /// Skip previous (was fixed cream fill).
  static const skipPrevious = SereneIconData('skip_previous');

  /// Skip next (was fixed cream fill).
  static const skipNext = SereneIconData('skip_next');

  /// Like button, not liked.
  static const heart = SereneIconData('heart', lucide: LucideIcons.heart);

  /// Like button, liked (was fixed amber fill).
  static const heartFilled = SereneIconData('heart_filled');

  /// The same outline as [heart], filled: the PC app.
  static const heartSolid = SereneIconData('pc_heart');

  /// Daily mix.
  static const mix = SereneIconData('mix', lucide: LucideIcons.blend);

  /// Collapse player / dropdown.
  static const chevronDown = SereneIconData('chevron_down', lucide: LucideIcons.chevronDown);

  /// Fade out / audio fades.
  static const waveform = SereneIconData('waveform', lucide: LucideIcons.audioWaveform);

  /// Fade in (triangle wedge).
  static const fadeIn = SereneIconData('fade_in', lucide: LucideIcons.trendingUp);

  /// Volume row.
  static const volume = SereneIconData('volume', lucide: LucideIcons.volume2);

  /// Selected quality tick (stroke 3).
  static const checkBold = SereneIconData('check_bold', lucide: LucideIcons600.check);

  /// Remembered choice note.
  static const bookmark = SereneIconData('bookmark', lucide: LucideIcons.bookmark);

  /// Album load error (disc).
  static const disc = SereneIconData('disc', lucide: LucideIcons.disc3);

  /// Offline banner.
  static const cloudOff = SereneIconData('cloud_off', lucide: LucideIcons.cloudOff);

  /// Lyrics chip in the expanded player.
  static const lyrics = SereneIconData('lyrics', lucide: LucideIcons.micVocal);

  /// Calm mode chip.
  static const calmWave = SereneIconData('calm_wave');

  /// Queue chip in the expanded player.
  static const queueAdd = SereneIconData('queue_add', lucide: LucideIcons.listMusic);

  /// Pin to Library (no mockup icon; drawn in the same style).
  static const pin = SereneIconData('pin', lucide: LucideIcons.pin);

  /// Pinned (no mockup icon; same style, filled).
  static const pinFilled = SereneIconData('pin_filled');

  /// Copy (no mockup icon; same style).
  static const copy = SereneIconData('copy', lucide: LucideIcons.copy);

  /// New folder (no mockup icon; folder from board 01 with a plus).
  static const folderPlus = SereneIconData('folder_plus', lucide: LucideIcons.folderPlus);

  /// Sign out (no mockup icon; same style).
  static const logout = SereneIconData('logout', lucide: LucideIcons.logOut);

  /// Sleep timer / alarm page (clock with bells).
  static const alarm = SereneIconData('alarm', lucide: LucideIcons.alarmClock);

  /// Swap source (two arrows, opposite ways).
  static const swap = SereneIconData('swap', lucide: LucideIcons.arrowLeftRight);

  /// Remove row (circle with a minus).
  static const remove = SereneIconData('remove', lucide: LucideIcons.circleMinus);

  /// All icons.
  static const all = <SereneIconData>[
    alarm,
    swap,
    remove,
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
    heartSolid,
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
/// [DefaultTextStyle] colour. Size falls back to the [IconTheme] size, then [defaultSize].
/// Lucide icons are tinted directly; for SVG icons the tint is applied to
/// `currentColor`, so multi-tone icons keep any fixed colours of their own.
class SereneIcon extends StatelessWidget {
  const SereneIcon(
    this.icon, {
    super.key,
    this.size,
    this.color,
    this.semanticLabel,
    this.bold = false,
  });

  /// Draw the heavier (weight 600) twin when the icon has one.
  final bool bold;

  /// Default icon size when neither [size] nor the [IconTheme] sets one (Flutter's IconTheme supplies 24 unless the app theme sets another size).
  static const double defaultSize = 24.0;

  final SereneIconData icon;
  final double? size;
  final Color? color;

  /// Spoken label. When null the icon is hidden from screen readers.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final iconTheme = IconTheme.of(context);
    final double s = size ?? iconTheme.size ?? defaultSize;
    final Color c = color ??
        iconTheme.color ??
        DefaultTextStyle.of(context).style.color ??
        const Color(0xFF000000);
    final lucide = bold ? (icon.lucideBold ?? icon.lucide) : icon.lucide;
    final Widget picture = identical(icon, SereneIcons.heartFilled) && Skin.now != null && c == SereneColors.on && themeArt(ThemeArt.heartOn) != null
        ? ThemeOr(ThemeArt.heartOn, size: s, own: const SizedBox.shrink())
        : lucide != null
        ? Icon(lucide, size: s, color: c)
        : SvgPicture.asset(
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
