/// Change a playlist's cover: a song's artwork, a painted cover, a photo from
/// the phone, or back to the made-up cover.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../../../../core/desktop/device_word.dart';
import '../../../../../design/design.dart';
import '../../actions.dart';
import '../../helpers.dart';
import '../../providers.dart';
import 'cover_source.dart';

/// The painted covers on offer (names understood by `namedCover`).
const paintedCoverNames = ['lowTide', 'lantern', 'north', 'bloom', 'dust', 'liked', 'ember', 'mist', 'artist'];

/// Opens the picker. Saves the choice, refreshes Browse, then calls [onChanged]
/// with the new cover url (null: back to the made-up cover).
Future<void> showCoverPicker(
  BuildContext context, {
  required String playlistId,
  String? current,
  void Function(String? url)? onChanged,
}) => showSereneSheet<void>(
  context,
  builder: (c) => _CoverPicker(playlistId: playlistId, current: current, onChanged: onChanged),
);

class _CoverPicker extends ConsumerWidget {
  const _CoverPicker({required this.playlistId, required this.current, required this.onChanged});
  final String playlistId;
  final String? current;
  final void Function(String? url)? onChanged;

  Future<void> _apply(BuildContext context, WidgetRef ref, String? url) async {
    final nav = Navigator.of(context);
    final root = nav.context;
    try {
      await ref.read(browseDataProvider).setPlaylistCover(playlistId, url);
      refreshBrowse(ref);
      onChanged?.call(url);
      nav.pop();
    } catch (_) {
      nav.pop();
      if (root.mounted) showToast(root, "Couldn't change the cover.");
    }
  }

  /// Photo from the phone: copied into the app's own folder so it stays put.
  Future<void> _photo(BuildContext context, WidgetRef ref) async {
    final nav = Navigator.of(context);
    final root = nav.context;
    try {
      final shot = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1200, imageQuality: 88);
      if (shot == null) return;
      final dir = await getApplicationDocumentsDirectory();
      final covers = Directory('${dir.path}${Platform.pathSeparator}covers');
      await covers.create(recursive: true);
      final source = await plainPickedPath(
        path: shot.path,
        readBytes: shot.readAsBytes,
        tempDir: getTemporaryDirectory,
      );
      final ext = source.contains('.') ? source.substring(source.lastIndexOf('.')) : '.jpg';
      final file = await File(source).copy(
        '${covers.path}${Platform.pathSeparator}$playlistId-${DateTime.now().millisecondsSinceEpoch}$ext',
      );
      if (!context.mounted) return;
      await _apply(context, ref, Uri.file(file.path).toString());
    } catch (_) {
      if (root.mounted) showToast(root, "Couldn't use that photo.");
    }
  }

  Widget _circle({
    required Key key,
    required String label,
    required Widget art,
    required bool selected,
    required VoidCallback onTap,
  }) => Semantics(
    button: true,
    label: label,
    child: GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: dp(170),
        height: dp(170),
        padding: EdgeInsets.all(dp(6)),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: selected ? SereneColors.amber : Colors.transparent, width: dp(5)),
        ),
        child: art,
      ),
    ),
  );

  Widget _heading(String text) => Padding(
    padding: EdgeInsets.only(top: dp(30), bottom: dp(18), left: dp(8)),
    child: Text(text, style: SereneType.meta),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracks = ref.watch(playlistTracksProvider(playlistId)).value ?? const [];
    final art = <String>[];
    for (final t in tracks) {
      final u = t.artworkUrl;
      if (u != null && imageFor(u) != null && !art.contains(u)) art.add(u);
      if (art.length == 12) break;
    }
    return SheetScaffold(
      title: 'Change cover',
      scrollable: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsGroup(
            children: [
              NavRow(
                key: const ValueKey('cover-photo'),
                grouped: true,
                chevron: false,
                icon: SereneIcons.camera,
                title: 'Choose a photo',
                subtitle: 'From this $deviceWord',
                onTap: () => _photo(context, ref),
              ),
              NavRow(
                key: const ValueKey('cover-reset'),
                grouped: true,
                chevron: false,
                icon: SereneIcons.close,
                title: 'Use the made-up cover',
                onTap: () => _apply(context, ref, null),
              ),
            ],
          ),
          if (art.isNotEmpty) ...[
            _heading('From this playlist'),
            Wrap(
              spacing: dp(14),
              runSpacing: dp(14),
              children: [
                for (final u in art)
                  _circle(
                    key: ValueKey('cover-song-$u'),
                    label: 'Use this song cover',
                    selected: u == current,
                    art: CoverArt(image: imageFor(u), size: SereneSpace.rowCover),
                    onTap: () => _apply(context, ref, u),
                  ),
              ],
            ),
          ],
          _heading('Painted covers'),
          Wrap(
            spacing: dp(14),
            runSpacing: dp(14),
            children: [
              for (final n in paintedCoverNames)
                _circle(
                  key: ValueKey('cover-painted-$n'),
                  label: 'Painted cover $n',
                  selected: current == '$namedCoverPrefix$n',
                  art: CoverArt(gradient: namedCover('$namedCoverPrefix$n')!, size: SereneSpace.rowCover),
                  onTap: () => _apply(context, ref, '$namedCoverPrefix$n'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
