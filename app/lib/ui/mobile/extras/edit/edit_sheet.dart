/// Edit song / album / artist info: one sheet of text fields. Only changed
/// fields are written, as overrides; a field put back to its original clears its
/// override; "Reset to original" clears them all.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart';
import '../../../../design/design.dart';
import '../../browse/providers.dart';

/// One editable field of the sheet.
class EditField {
  const EditField({
    required this.key,
    required this.label,
    this.original = '',
    this.isList = false,
    this.multiline = false,
    this.hint,
  });

  /// The core's override field name (`title`, `genres`, `bio`, ...).
  final String key;
  final String label;

  /// The value from the sources, as text (lists joined with ", ").
  final String original;

  /// A comma separated list, stored as a JSON list.
  final bool isList;
  final bool multiline;
  final String? hint;
}

String joinList(Iterable<String> items) => items.join(', ');

List<String> splitList(String text) => [
  for (final s in text.split(','))
    if (s.trim().isNotEmpty) s.trim(),
];

/// How an override value reads in a text field.
String overrideText(Object? v) {
  if (v == null) return '';
  if (v is List) return joinList(v.map((e) => '$e'));
  return '$v';
}

List<EditField> trackEditFields(Track t) => [
  EditField(key: 'title', label: 'Title', original: t.title),
  EditField(key: 'artist_display', label: 'Artist', original: t.artistDisplay),
  EditField(key: 'album_title', label: 'Album', original: t.albumTitle ?? ''),
  EditField(key: 'release_date', label: 'Year or date', original: t.releaseDate ?? '', hint: 'YYYY, YYYY-MM or YYYY-MM-DD'),
  EditField(key: 'genres', label: 'Genres', original: joinList(t.genres), isList: true, hint: 'Separated by commas'),
];

List<EditField> albumEditFields(Album a) => [
  EditField(key: 'title', label: 'Title', original: a.title),
  EditField(key: 'artist_display', label: 'Artist', original: a.artistDisplay),
  EditField(key: 'release_date', label: 'Year or date', original: a.releaseDate ?? '', hint: 'YYYY, YYYY-MM or YYYY-MM-DD'),
  EditField(key: 'label', label: 'Label', original: a.label ?? ''),
  EditField(key: 'genres', label: 'Genres', original: joinList(a.genres), isList: true, hint: 'Separated by commas'),
];

List<EditField> artistEditFields(Artist a) => [
  EditField(key: 'name', label: 'Name', original: a.name),
  EditField(key: 'genres', label: 'Genres', original: joinList(a.genres), isList: true, hint: 'Separated by commas'),
  EditField(key: 'bio', label: 'About', original: a.bio ?? '', multiline: true),
];

Future<void> showEditTrack(BuildContext context, WidgetRef ref, Track t) =>
    showEditSheet(context, ref, type: EntityType.track, id: t.id, heading: 'Edit song info', fields: trackEditFields(t));

Future<void> showEditAlbum(BuildContext context, WidgetRef ref, Album a) =>
    showEditSheet(context, ref, type: EntityType.album, id: a.id, heading: 'Edit album info', fields: albumEditFields(a));

Future<void> showEditArtist(BuildContext context, WidgetRef ref, Artist a) =>
    showEditSheet(context, ref, type: EntityType.artist, id: a.id, heading: 'Edit artist info', fields: artistEditFields(a));

/// What the sheet hands back: the new text of every field, or a reset.
class _EditResult {
  const _EditResult.save(this.texts) : reset = false;
  const _EditResult.reset() : texts = const {}, reset = true;
  final Map<String, String> texts;
  final bool reset;
}

Future<void> showEditSheet(
  BuildContext context,
  WidgetRef ref, {
  required EntityType type,
  required String id,
  required String heading,
  required List<EditField> fields,
}) async {
  final data = ref.read(browseDataProvider);
  Map<String, Object?> overrides;
  try {
    overrides = await data.overrides(type, id);
  } catch (_) {
    overrides = const {};
  }
  if (!context.mounted) return;
  final start = {
    for (final f in fields) f.key: overrides.containsKey(f.key) ? overrideText(overrides[f.key]) : f.original,
  };
  final result = await showSereneSheet<_EditResult>(
    context,
    builder: (c) => _EditSheet(heading: heading, fields: fields, start: start, hasOverrides: overrides.isNotEmpty),
  );
  if (result == null) return;
  try {
    if (result.reset) {
      for (final k in overrides.keys) {
        await data.clearOverride(type, id, k);
      }
    } else {
      for (final f in fields) {
        final text = (result.texts[f.key] ?? '').trim();
        if (text == (start[f.key] ?? '').trim()) continue;
        final hasOverride = overrides.containsKey(f.key);
        if (text == f.original.trim()) {
          if (hasOverride) await data.clearOverride(type, id, f.key);
        } else {
          await data.setOverride(type, id, f.key, f.isList ? splitList(text) : text);
        }
      }
    }
    refreshBrowse(ref);
    if (context.mounted) showSereneMessage(context, result.reset ? '$heading is back to the original' : 'Saved changes to $heading');
  } catch (e) {
    refreshBrowse(ref);
    if (context.mounted) showSereneMessage(context, editErrorMessage(e));
  }
}

/// A plain-words message for something the core refused.
String editErrorMessage(Object e) {
  try {
    final s = friendlyError(raw: e.toString()).trim();
    if (s.isNotEmpty) return s;
  } catch (_) {}
  return "Couldn't save your changes.";
}

class _EditSheet extends StatefulWidget {
  const _EditSheet({required this.heading, required this.fields, required this.start, required this.hasOverrides});
  final String heading;
  final List<EditField> fields;
  final Map<String, String> start;
  final bool hasOverrides;
  @override
  State<_EditSheet> createState() => _EditSheetState();
}

class _EditSheetState extends State<_EditSheet> {
  late final Map<String, TextEditingController> _c = {
    for (final f in widget.fields) f.key: TextEditingController(text: widget.start[f.key]),
  };

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SheetScaffold(
      title: widget.heading,
      scrollable: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final f in widget.fields) ...[
            Padding(
              padding: EdgeInsets.only(left: dp(8), bottom: dp(12)),
              child: Text(f.label, style: SereneType.caption),
            ),
            _field(f),
            SizedBox(height: dp(26)),
          ],
          SizedBox(height: dp(4)),
          PrimaryButton(
            label: 'Save',
            expand: true,
            onPressed: () => Navigator.pop(context, _EditResult.save({for (final e in _c.entries) e.key: e.value.text})),
          ),
          if (widget.hasOverrides) ...[
            SizedBox(height: dp(20)),
            SecondaryButton(
              label: 'Reset to original',
              expand: true,
              onPressed: () => Navigator.pop(context, const _EditResult.reset()),
            ),
          ],
        ],
      ),
    ),
  );

  Widget _field(EditField f) => Container(
    constraints: BoxConstraints(minHeight: SereneSpace.searchH),
    padding: EdgeInsets.symmetric(horizontal: dp(40), vertical: f.multiline ? dp(20) : 0),
    decoration: BoxDecoration(
      color: SereneColors.field,
      borderRadius: f.multiline ? SereneRadii.group : SereneRadii.pill,
    ),
    alignment: Alignment.centerLeft,
    child: TextField(
      controller: _c[f.key],
      style: SereneType.field,
      cursorColor: SereneColors.amber,
      minLines: f.multiline ? 3 : 1,
      maxLines: f.multiline ? 6 : 1,
      keyboardType: f.multiline ? TextInputType.multiline : TextInputType.text,
      decoration: InputDecoration(
        border: InputBorder.none,
        hintText: f.hint,
        hintStyle: SereneType.field.copyWith(color: SereneColors.ink3),
      ),
    ),
  );
}
