import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/desktop/desktop.dart';
import '../../../core/device/app_icons.dart';
import '../../../design/design.dart';
import '../shell/quick_shortcuts.dart' show publishQuickShortcuts;
import 'playback_page.dart' show MkGroup, MkItem;
import 'setting_anchor.dart';
import 'settings_registry.dart';
import 'you_common.dart';

/// Look and feel: the app icon (three pictures), and on a phone a shortcut for the home screen.
class AppIconBlock extends ConsumerStatefulWidget {
  const AppIconBlock({super.key, required this.entry});
  final SettingEntry entry;
  @override
  ConsumerState<AppIconBlock> createState() => _AppIconBlockState();
}

class _AppIconBlockState extends ConsumerState<AppIconBlock> {
  late final StreamSubscription<String> _added;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _added = AppIcons.shortcutAdded.stream.listen((_) {
      if (mounted) showSereneMessage(context, 'Added to your home screen.');
    });
  }

  @override
  void dispose() {
    _added.cancel();
    super.dispose();
  }

  Future<void> _choose(AppIconChoice c) async {
    if (_busy) return;
    _busy = true;
    SereneHaptics.toggle();
    await guarded(context, () => ref.read(appIconsProvider).choose(c.id));
    _busy = false;
    if (!mounted) return;
    ref.invalidate(appIconProvider);
    // The long-press shortcuts belonged to the old icon.
    if (!isDesktop) unawaited(publishQuickShortcuts());
  }

  Future<void> _add() async {
    final picked = await showSereneSheet<AppIconChoice>(
      context,
      builder: (c) => SheetScaffold(
        title: 'Add to home screen',
        subtitle: 'Choose a picture. It opens Serene like the app icon does.',
        child: _Pictures(onTap: (p) => Navigator.of(c).pop(p)),
      ),
    );
    if (picked == null || !mounted) return;
    await guarded(context, () async {
      final picture = await rootBundle.load(picked.asset);
      final asked = await ref.read(appIconsProvider).pin(id: picked.id, label: 'Serene', picture: Uint8List.sublistView(picture));
      if (!asked && mounted) showSereneMessage(context, "Your home screen didn't accept the shortcut.");
    });
  }

  @override
  Widget build(BuildContext context) {
    double r(double v) => SereneFit.realDp(context, v);
    final on = ref.watch(appIconProvider).value;
    final canPin = ref.watch(canPinShortcutProvider).value ?? false;
    return SettingAnchor(
      id: widget.entry.id,
      child: MkGroup(children: [
        MkItem(title: widget.entry.title, subtitle: widget.entry.subtitle),
        Padding(
          padding: EdgeInsets.fromLTRB(r(SereneSizes.gapInside), 0, r(SereneSizes.gapInside), r(SereneSizes.gapInside)),
          child: _Pictures(on: on, marks: true, onTap: _choose),
        ),
        if (canPin)
          MkItem(
            key: const Key('addToHomeScreen'),
            title: 'Add to home screen',
            subtitle: 'A shortcut with a picture you choose. Your phone may put a small Serene badge on it.',
            onTap: _add,
            trailing: SereneIcon(SereneIcons.chevronRight, size: r(SereneSizes.chevron), color: SereneColors.ink3),
          ),
      ]),
    );
  }
}

/// The three icons side by side, with their names. With [marks], [on] has a tick.
class _Pictures extends StatelessWidget {
  const _Pictures({this.on, this.marks = false, required this.onTap});
  final String? on;
  final bool marks;
  final ValueChanged<AppIconChoice> onTap;

  @override
  Widget build(BuildContext context) {
    double r(double v) => SereneFit.realDp(context, v);
    final side = r(64);
    return Row(children: [
      for (final c in appIconChoices)
        Expanded(
          child: SerenePressable(
            key: Key('appIcon:${c.id}'),
            onTap: marks && on == c.id ? () {} : () => onTap(c),
            shape: const RoundedRectangleBorder(borderRadius: SereneRadii.group),
            semanticLabel: '${c.name} icon',
            selected: marks ? on == c.id : null,
            button: !marks,
            child: ExcludeSemantics(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: r(SereneSizes.gapInside)),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  SizedBox(
                    width: side + r(12),
                    height: side + r(6),
                    child: Stack(alignment: Alignment.topCenter, children: [
                      Container(
                        width: side,
                        height: side,
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(borderRadius: BorderRadius.circular(side * 0.24)),
                        // Serene's own icon is nearly as dark as the card.
                        foregroundDecoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(side * 0.24),
                          border: Border.all(color: SereneColors.line),
                        ),
                        child: Image.asset(c.asset, fit: BoxFit.cover),
                      ),
                      if (marks && on == c.id)
                        Positioned(
                          right: 0,
                          bottom: 0,
                          child: Container(
                            key: const Key('appIconOn'),
                            width: r(24),
                            height: r(24),
                            decoration: BoxDecoration(shape: BoxShape.circle, color: SereneColors.on),
                            child: Center(child: SereneIcon(SereneIcons.checkBold, size: r(14), color: SereneColors.ground)),
                          ),
                        ),
                    ]),
                  ),
                  SizedBox(height: r(6)),
                  Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta.copyWith(color: marks && on == c.id ? SereneColors.ink : null)),
                ]),
              ),
            ),
          ),
        ),
    ]);
  }
}
