/// How the PC app looks, picked by seeing it: each choice is shown as itself and the app
/// changes at once.
library;

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../../design/desktop/pc_kit.dart';
import '../../../design/design.dart';
import '../../mobile/you/setting_anchor.dart' show SettingAnchor;
import '../../mobile/you/settings_registry.dart';
import '../../mobile/you/settings_registry_page.dart' show writeSetting;
import '../../mobile/you/you_common.dart' show guarded;

/// Asks for a picture and gives its path; null when cancelled. Tests swap it.
final pcPicturePickerProvider = Provider<Future<String?> Function()>((ref) => () async {
  final r = await FilePicker.pickFiles(dialogTitle: 'Choose a picture', type: FileType.image);
  return r.isEmpty ? null : r.first.path;
});

/// Keeps a copy with the app, so moving or deleting the file changes nothing. The name
/// is new each time, or the picture before would still be shown.
final pcPictureKeeperProvider = Provider<Future<String> Function(String path)>((ref) => (path) async {
  final dir = await Directory('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}look').create(recursive: true);
  final dot = path.lastIndexOf('.');
  final kept = await File(path).copy('${dir.path}${Platform.pathSeparator}home-${DateTime.now().millisecondsSinceEpoch}${dot < 0 ? '' : path.substring(dot)}');
  await for (final f in dir.list()) {
    if (f is File && f.path != kept.path) await f.delete();
  }
  return kept.path;
});

/// Shows it now and keeps it.
Future<void> _choose(BuildContext context, WidgetRef ref, SettingEntry entry, Object value) {
  PcLook.take(entry.key!, value);
  return guarded(context, () => writeSetting(ref, entry, value));
}

/// The row of a look setting: its name, then the choices.
class PcLookChoice extends ConsumerWidget {
  const PcLookChoice({super.key, required this.entry});
  final SettingEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = PcTheme.now.value;
    void pick(Object v) => _choose(context, ref, entry, v);
    final tiles = switch (entry.key) {
      PcTheme.settingKey => [
        for (final t in PcTheme.values) _ThemeTile(t.label, t, on: t == theme, onTap: () => pick(t.name)),
        Builder(
          builder: (context) => _ThemeTile(
            'Your own',
            theme.mixed ? theme : null,
            on: theme.mixed,
            onTap: () => _mix(context, ref, theme.mixed ? colorOf(theme.name)! : theme.tone(0.5), bright: false),
          ),
        ),
      ],
      PcLook.accentKey => [
        _Dot('Same as the app', theme.accent, on: PcLook.accent.value == null, onTap: () => pick('')),
        for (final t in PcTheme.values) _Dot(t.label, t.accent, on: PcLook.accent.value == t.accent, onTap: () => pick(t.name)),
        Builder(
          builder: (context) {
            final own = PcLook.accent.value != null && !PcTheme.values.any((t) => t.accent == PcLook.accent.value);
            return _Dot('Your own', own ? PcLook.on : null, on: own, onTap: () => _mix(context, ref, PcLook.on, bright: true));
          },
        ),
      ],
      PcLook.glowKey => [
        for (final g in PcGlow.values)
          _Tile(
            g.label,
            on: g == PcLook.glow.value,
            onTap: () => pick(g.name),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [theme.tone(0.3 * g.light, 0.7 * g.colour), theme.tone(0.05, 0.34 * g.colour)]),
              ),
            ),
          ),
      ],
      PcLook.cornersKey => [
        for (final c in PcCorners.values)
          _Tile(
            c.label,
            on: c == PcLook.corners.value,
            onTap: () => pick(c.name),
            child: Center(
              child: Container(
                width: px(64),
                height: px(36),
                decoration: BoxDecoration(
                  color: PcTones.wash,
                  border: Border.all(color: PcLook.on, width: px(2)),
                  borderRadius: BorderRadius.circular(px(12 * c.by)),
                ),
              ),
            ),
          ),
      ],
      PcLook.sizeKey => [
        for (final z in PcZoom.values)
          _Tile(z.label, on: z == PcLook.size.value, onTap: () => pick(z.name), child: Center(child: Text('Aa', style: PcType.section.copyWith(fontSize: px(22 * z.by * z.by), color: PcLook.on)))),
      ],
      PcLook.bigKey => [
        for (final b in PcBig.values)
          _Tile(
            b.label,
            on: b == PcLook.big.value,
            onTap: () => pick(b.name),
            child: Center(child: SizedBox.square(dimension: px(30 * b.by), child: DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, color: PcLook.on)))),
          ),
      ],
      _ => [
        for (final p in PcPicture.values)
          _Tile(
            p.label,
            wide: true,
            on: p == PcLook.picture.value,
            onTap: p == PcPicture.own ? () => _ownPicture(context, ref) : () => pick(p.name),
            child: p == PcPicture.own && PcLook.ownPicture.value == null ? Center(child: SereneIcon(SereneIcons.plus, size: px(22), color: SereneColors.ink80)) : PcPictureArt(picture: p),
          ),
      ],
    };
    return SettingAnchor(
      id: entry.id,
      child: Padding(
        padding: EdgeInsets.all(px(16)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(entry.title, style: PcType.row),
            if (entry.subtitle != null) Text(entry.subtitle!, style: PcType.meta),
            SizedBox(height: px(14)),
            Wrap(spacing: px(10), runSpacing: px(10), children: tiles),
          ],
        ),
      ),
    );
  }

  Future<void> _mix(BuildContext context, WidgetRef ref, Color from, {required bool bright}) => showPcFlyout<void>(
    context,
    width: 320,
    builder: (_) => PcMixer(
      from: from,
      bright: bright,
      onChanged: (c) => PcLook.take(entry.key!, hexOf(c)),
      onDone: (c) => _choose(context, ref, entry, hexOf(c)),
    ),
  );

  /// Once there is one, the first click shows it and the next asks for another.
  Future<void> _ownPicture(BuildContext context, WidgetRef ref) async {
    if (PcLook.ownPicture.value != null && PcLook.picture.value != PcPicture.own) return _choose(context, ref, entry, PcPicture.own.name);
    await guarded(context, () async {
      final path = await ref.read(pcPicturePickerProvider)();
      if (path == null) return;
      final kept = await ref.read(pcPictureKeeperProvider)(path);
      PcLook.take(PcLook.ownPictureKey, kept);
      PcLook.take(entry.key!, PcPicture.own.name);
      await writeSetting(ref, ownPictureEntry, kept);
      await writeSetting(ref, entry, PcPicture.own.name);
    });
  }
}

/// Everything about the look back to how it came.
Future<void> resetPcLook(WidgetRef ref) async {
  PcLook.reset();
  for (final e in pcLookEntries) {
    await writeSetting(ref, e, e.def!);
  }
}

/// A picture of a choice, with its name under it.
class _Tile extends StatelessWidget {
  const _Tile(this.name, {required this.on, required this.onTap, required this.child, this.wide = false});
  final String name;
  final bool on, wide;
  final VoidCallback onTap;
  final Widget child;
  @override
  Widget build(BuildContext context) => PcTap(
    label: on ? '$name, chosen' : name,
    selected: on,
    radius: PcRadius.panel,
    onTap: onTap,
    child: Container(
      width: px(wide ? 164 : 112),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: PcColors.card,
        borderRadius: PcRadius.panel,
        border: Border.all(color: on ? PcLook.on : PcColors.line, width: px(2)),
      ),
      child: Column(
        children: [
          SizedBox(width: double.infinity, height: px(wide ? 64 : 56), child: child),
          Padding(padding: EdgeInsets.symmetric(vertical: px(8), horizontal: px(6)), child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.cell)),
        ],
      ),
    ),
  );
}

/// Every colour there is, for the choice that lets you mix one.
const _wheel = [Color(0xFFFF5A5A), Color(0xFFFFC24D), Color(0xFF6FE08A), Color(0xFF55D6E8), Color(0xFF7A8CFF), Color(0xFFE070E8), Color(0xFFFF5A5A)];

class _ThemeTile extends StatelessWidget {
  const _ThemeTile(this.name, this.theme, {required this.on, required this.onTap});
  final String name;

  /// Null: none mixed yet.
  final PcTheme? theme;
  final bool on;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => _Tile(
    name,
    on: on,
    onTap: onTap,
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: theme == null
            ? const LinearGradient(colors: _wheel)
            : LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [theme!.tone(0.3, 0.7), theme!.tone(0.08, 0.4)]),
      ),
      child: theme == null ? null : Center(child: SizedBox.square(dimension: px(28), child: DecoratedBox(decoration: BoxDecoration(color: theme!.accent, shape: BoxShape.circle)))),
    ),
  );
}

/// A colour for what is on.
class _Dot extends StatelessWidget {
  const _Dot(this.name, this.color, {required this.on, required this.onTap});
  final String name;
  final Color? color;
  final bool on;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Tooltip(
    message: name,
    excludeFromSemantics: true,
    child: PcTap(
      label: on ? '$name, chosen' : name,
      selected: on,
      radius: BorderRadius.circular(px(22)),
      onTap: onTap,
      child: Container(
        width: px(44),
        height: px(44),
        padding: EdgeInsets.all(px(5)),
        decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: on ? SereneColors.ink : const Color(0x00000000), width: px(2))),
        child: DecoratedBox(
          decoration: BoxDecoration(shape: BoxShape.circle, color: color, gradient: color == null ? const SweepGradient(colors: _wheel) : null),
          child: name == 'Same as the app' ? Center(child: SereneIcon(SereneIcons.refresh, size: px(15), color: SereneColors.ground)) : null,
        ),
      ),
    ),
  );
}

/// Mix any colour, or type its code.
class PcMixer extends StatefulWidget {
  const PcMixer({super.key, required this.from, required this.bright, required this.onChanged, required this.onDone});
  final Color from;

  /// Whether how light it is counts too. The app's own colour makes its light and dark itself.
  final bool bright;
  final ValueChanged<Color> onChanged, onDone;
  @override
  State<PcMixer> createState() => _PcMixerState();
}

class _PcMixerState extends State<PcMixer> {
  late HSLColor _c = HSLColor.fromColor(widget.from);
  late final _code = TextEditingController(text: hexOf(widget.from));

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _set(HSLColor c, {bool typed = false}) {
    setState(() => _c = c);
    if (!typed) _code.text = hexOf(c.toColor());
    widget.onChanged(c.toColor());
  }

  void _done() => widget.onDone(_c.toColor());

  Widget _line(String name, double value, List<Color> colors, HSLColor Function(double) to) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(name, style: PcType.meta),
      PcSlider(name: name, value: value, say: (v) => '${(v * 100).round()}%', step: 0.02, colors: colors, onChanged: (v) => _set(to(v)), onChangeEnd: (_) => _done()),
      SizedBox(height: px(6)),
    ],
  );

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Row(
        children: [
          Container(width: px(40), height: px(40), decoration: BoxDecoration(shape: BoxShape.circle, color: widget.bright ? readable(_c.toColor()) : _c.toColor())),
          SizedBox(width: px(12)),
          Expanded(
            child: PcField(
              controller: _code,
              hint: '#a56bf0',
              label: 'Colour code',
              onChanged: (t) {
                final c = colorOf(t);
                if (c != null) _set(HSLColor.fromColor(c), typed: true);
              },
              onSubmitted: (_) => _done(),
            ),
          ),
          SizedBox(width: px(8)),
          PcButton('Done', strong: true, onTap: () {
            _done();
            Navigator.of(context).pop();
          }),
        ],
      ),
      SizedBox(height: px(14)),
      // Just short of the full turn: its two ends are the same red.
      _line('Colour', _c.hue / 359.9, [for (var h = 0; h <= 360; h += 30) HSLColor.fromAHSL(1, h % 360, 0.85, 0.6).toColor()], (v) => _c.withHue(v * 359.9)),
      _line('Strength', _c.saturation, [_c.withSaturation(0).toColor(), _c.withSaturation(1).toColor()], _c.withSaturation),
      if (widget.bright) _line('Brightness', ((_c.lightness - 0.3) / 0.65).clamp(0, 1), [_c.withLightness(0.3).toColor(), _c.withLightness(0.95).toColor()], (v) => _c.withLightness(0.3 + v * 0.65)),
    ],
  );
}
