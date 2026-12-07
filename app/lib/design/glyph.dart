// Draws an icon given either a [SereneIconData] (the mockup SVG icons) or, while the
// screens move over, an old Material [IconData], which is swapped for the matching
// mockup icon. Shared widgets take `Object` icons for that reason.
import 'package:flutter/material.dart';

import 'icons.dart';

/// The mockup icon that replaces a Material icon still used by a screen, or null.
SereneIconData? sereneIconFor(IconData icon) => _material[icon];

/// Turns [icon] (a [SereneIconData], or a Material [IconData] during the move) into a
/// widget. Material icons with a mockup equivalent are drawn as that SVG; any other
/// Material icon is drawn as is. Null gives an empty box.
Widget sereneGlyph(Object? icon, {required double size, Color? color}) {
  if (icon == null) return SizedBox(width: size, height: size);
  if (icon is SereneIconData) return SereneIcon(icon, size: size, color: color);
  if (icon is IconData) {
    final s = _material[icon];
    return s != null ? SereneIcon(s, size: size, color: color) : Icon(icon, size: size, color: color);
  }
  if (icon is Widget) return SizedBox(width: size, height: size, child: icon);
  throw ArgumentError('icon must be a SereneIconData (or, for now, an IconData)');
}

final Map<IconData, SereneIconData> _material = {
  Icons.search_rounded: SereneIcons.search,
  Icons.search: SereneIcons.search,
  Icons.add_rounded: SereneIcons.plus,
  Icons.favorite_rounded: SereneIcons.heartFilled,
  Icons.swap_vert_rounded: SereneIcons.sort,
  Icons.view_list: SereneIcons.viewList,
  Icons.grid_view: SereneIcons.viewGrid,
  Icons.download_rounded: SereneIcons.download,
  Icons.file_download_outlined: SereneIcons.download,
  Icons.download_outlined: SereneIcons.download,
  Icons.download_done_rounded: SereneIcons.downloadedArrow,
  Icons.arrow_downward_rounded: SereneIcons.arrowDown,
  Icons.folder_outlined: SereneIcons.folder,
  Icons.folder_open_rounded: SereneIcons.folder,
  Icons.pause_rounded: SereneIcons.pause,
  Icons.pause_outlined: SereneIcons.pause,
  Icons.pause: SereneIcons.pause,
  Icons.home_outlined: SereneIcons.home,
  Icons.library_music_outlined: SereneIcons.library,
  Icons.person_outline_rounded: SereneIcons.profile,
  Icons.person_rounded: SereneIcons.profile,
  Icons.settings_outlined: SereneIcons.settings,
  Icons.smartphone_rounded: SereneIcons.phone,
  Icons.desktop_windows_outlined: SereneIcons.desktop,
  Icons.bar_chart_rounded: SereneIcons.barChart,
  Icons.chevron_right_rounded: SereneIcons.chevronRight,
  Icons.star_outline_rounded: SereneIcons.star,
  Icons.chevron_left_rounded: SereneIcons.back,
  Icons.play_arrow_outlined: SereneIcons.playOutline,
  Icons.play_arrow_rounded: SereneIcons.play,
  Icons.play_arrow: SereneIcons.play,
  Icons.my_location_outlined: SereneIcons.crosshair,
  Icons.sync_rounded: SereneIcons.sync,
  Icons.sync_alt_rounded: SereneIcons.sync,
  Icons.swap_horiz_rounded: SereneIcons.sync,
  Icons.wifi: SereneIcons.wifi,
  Icons.signal_cellular_alt: SereneIcons.signalBars,
  Icons.sensors: SereneIcons.radioWaves,
  Icons.bedtime_outlined: SereneIcons.moon,
  Icons.directions_car_outlined: SereneIcons.steeringWheel,
  Icons.auto_fix_high_rounded: SereneIcons.sparkles,
  Icons.bolt_outlined: SereneIcons.bolt,
  Icons.battery_charging_full_outlined: SereneIcons.bolt,
  Icons.link_rounded: SereneIcons.link,
  Icons.layers_outlined: SereneIcons.layers,
  Icons.share: SereneIcons.shareNodes,
  Icons.public: SereneIcons.globe,
  Icons.error_outline: SereneIcons.alertCircle,
  Icons.system_update_outlined: SereneIcons.importTray,
  Icons.visibility_off_outlined: SereneIcons.eyeOff,
  Icons.block_rounded: SereneIcons.block,
  Icons.bug_report_outlined: SereneIcons.document,
  Icons.info_outline_rounded: SereneIcons.info,
  Icons.lock_outline_rounded: SereneIcons.lock,
  Icons.lock_open_outlined: SereneIcons.lock,
  Icons.key_outlined: SereneIcons.lock,
  Icons.drag_handle_rounded: SereneIcons.dragHandle,
  Icons.edit_outlined: SereneIcons.edit,
  Icons.storage_outlined: SereneIcons.database,
  Icons.history_rounded: SereneIcons.clock,
  Icons.file_upload_outlined: SereneIcons.upload,
  Icons.qr_code_2_rounded: SereneIcons.scan,
  Icons.check_rounded: SereneIcons.check,
  Icons.refresh_rounded: SereneIcons.refresh,
  Icons.more_horiz_rounded: SereneIcons.moreHorizontal,
  Icons.more_vert: SereneIcons.moreVertical,
  Icons.shuffle_rounded: SereneIcons.shuffle,
  Icons.shuffle: SereneIcons.shuffle,
  Icons.person_add_alt_rounded: SereneIcons.userAdd,
  Icons.equalizer: SereneIcons.nowPlayingBars,
  Icons.close_rounded: SereneIcons.close,
  Icons.add_a_photo_outlined: SereneIcons.camera,
  Icons.image_outlined: SereneIcons.camera,
  Icons.remove_rounded: SereneIcons.minus,
  Icons.remove_circle_outline_rounded: SereneIcons.minusSmall,
  Icons.repeat_rounded: SereneIcons.repeat,
  Icons.repeat: SereneIcons.repeat,
  Icons.repeat_on: SereneIcons.repeat,
  Icons.repeat_one_rounded: SereneIcons.repeatOne,
  Icons.repeat_one_on: SereneIcons.repeatOne,
  Icons.queue_music_rounded: SereneIcons.queueNext,
  Icons.music_note_rounded: SereneIcons.musicNote,
  Icons.ios_share_rounded: SereneIcons.share,
  Icons.delete_outline: SereneIcons.trash,
  Icons.check_circle_outline: SereneIcons.checkCircle,
  Icons.skip_previous_rounded: SereneIcons.skipPrevious,
  Icons.skip_previous: SereneIcons.skipPrevious,
  Icons.skip_next_rounded: SereneIcons.skipNext,
  Icons.skip_next: SereneIcons.skipNext,
  Icons.favorite_border_rounded: SereneIcons.heart,
  Icons.album_outlined: SereneIcons.disc,
  Icons.keyboard_arrow_down_rounded: SereneIcons.chevronDown,
  Icons.graphic_eq: SereneIcons.waveform,
  Icons.volume_up: SereneIcons.volume,
  Icons.bookmark_border_rounded: SereneIcons.bookmark,
  Icons.cloud_off_rounded: SereneIcons.cloudOff,
  Icons.lyrics_outlined: SereneIcons.lyrics,
  Icons.spa_outlined: SereneIcons.calmWave,
  Icons.playlist_add_rounded: SereneIcons.queueAdd,
  Icons.playlist_add: SereneIcons.queueAdd,
  Icons.sd_storage_outlined: SereneIcons.database,  Icons.push_pin_outlined: SereneIcons.pin,
  Icons.push_pin_rounded: SereneIcons.pinFilled,
  Icons.copy_rounded: SereneIcons.copy,
  Icons.create_new_folder_outlined: SereneIcons.folderPlus,
  Icons.logout_rounded: SereneIcons.logout,
};
