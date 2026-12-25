import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

import '../../../core/desktop/desktop.dart';
import '../../../design/design.dart';
import '../../../design/desktop/pc_kit.dart';
import 'you_common.dart';

/// Wraps one settings row so Settings search can jump to it.
///
/// Give it a stable [id] (the registry key, or an id such as 'playback.normalise').
/// While mounted it is findable with [SettingAnchor.keyFor]. When the page was opened
/// with [openSettingAt] and the id matches, the row scrolls into view and glows
/// softly, fading out over about 1.5 s. The jump happens once per mount.
class SettingAnchor extends StatefulWidget {
  const SettingAnchor({super.key, required this.id, required this.child});
  final String id;
  final Widget child;

  static final Map<String, GlobalKey> _keys = {};

  /// The key of the mounted anchor with [id], or null when none is on screen.
  static GlobalKey? keyFor(String id) => _keys[id];

  @override
  State<SettingAnchor> createState() => _SettingAnchorState();
}

class _SettingAnchorState extends State<SettingAnchor> with SingleTickerProviderStateMixin {
  final GlobalKey _key = GlobalKey();
  late final AnimationController _glow = AnimationController(vsync: this, duration: SereneMotion.colour * 2);
  bool _tried = false;

  @override
  void initState() {
    super.initState();
    SettingAnchor._keys[widget.id] = _key;
  }

  @override
  void didUpdateWidget(SettingAnchor old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) {
      if (SettingAnchor._keys[old.id] == _key) SettingAnchor._keys.remove(old.id);
      SettingAnchor._keys[widget.id] = _key;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_tried) return;
    final target = SettingJump.maybeOf(context);
    if (target == null || target != widget.id) return;
    _tried = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final reduced = SereneMotion.reduced(context);
      Scrollable.ensureVisible(
        _key.currentContext ?? context,
        duration: reduced ? Duration.zero : SereneMotion.medium,
        curve: SereneMotion.enter,
        alignment: 0.3,
      );
      _glow.value = 1;
      _glow.animateTo(0, duration: reduced ? SereneMotion.short : SereneMotion.colour * 2, curve: SereneMotion.move);
    });
  }

  @override
  void dispose() {
    if (SettingAnchor._keys[widget.id] == _key) SettingAnchor._keys.remove(widget.id);
    _glow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => KeyedSubtree(
    key: _key,
    child: AnimatedBuilder(
      animation: _glow,
      child: widget.child,
      builder: (context, child) => DecoratedBox(
        decoration: BoxDecoration(
          color: SereneColors.amber.withValues(alpha: 0.2 * _glow.value),
          borderRadius: isDesktop ? PcRadius.group : SereneRadii.group,
        ),
        child: child,
      ),
    ),
  );
}

/// Says which setting id the page below was opened to show.
class SettingJump extends InheritedWidget {
  const SettingJump({super.key, required this.id, required super.child});
  final String? id;

  static String? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<SettingJump>()?.id;

  @override
  bool updateShouldNotify(SettingJump old) => old.id != id;
}

/// Opens [page] and, once it is showing, scrolls to and highlights the [SettingAnchor] with [id].
Future<T?> openSettingAt<T>(BuildContext context, Widget page, String? id) =>
    pushYou<T>(context, id == null ? page : SettingJump(id: id, child: page));

/// Give a settings page's scroll list `scrollCacheExtent: jumpCacheExtent(context)`. A list only builds
/// the rows near the screen, so a row far down has no anchor to scroll to; when the page was
/// opened to jump to a setting this builds every row (settings pages are short).
ScrollCacheExtent? jumpCacheExtent(BuildContext context) => SettingJump.maybeOf(context) == null ? null : const ScrollCacheExtent.pixels(20000);
