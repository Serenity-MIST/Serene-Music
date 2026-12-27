/// The top of the window: Serene's name, Back and Forward, search, your
/// profile, and the window's own buttons. Dragging it moves the window.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart' show DragToMoveArea;

import '../../core/desktop/desktop_window.dart';
import '../../core/player/player_providers.dart';
import '../../design/design.dart';
import '../mobile/browse/providers.dart' show playingContextProvider;
import '../mobile/you/profile_page.dart';
import '../mobile/you/update_install.dart' show updateInstallProvider, updateReadyProvider;
import 'pc_icons.dart';
import '../../design/desktop/pc_kit.dart';
import 'pc_nav.dart';
import 'pc_search_box.dart';

class PcTitleBar extends ConsumerWidget {
  const PcTitleBar({super.key, required this.compact, required this.search, this.wide = false});
  final bool compact, wide;
  final FocusNode search;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nav = ref.watch(pcNavProvider);
    const drag = Positioned.fill(child: DragToMoveArea(child: SizedBox.expand()));
    if (nav.nowPlaying) return _Playing(nav: nav, drag: drag);
    final side = (compact ? PcSize.rail : wide ? PcSize.sidebarWide : PcSize.sidebar) + PcSize.gap * 2;
    return SizedBox(
      height: PcSize.titleBar,
      child: Stack(
        children: [
          drag,
          Row(
            children: [
              SizedBox(
                width: side,
                child: IgnorePointer(
                  child: Padding(
                    padding: EdgeInsets.only(left: px(compact ? 18 : 16)),
                    child: Row(
                      children: [
                        SereneLogo(size: px(18), semanticLabel: null),
                        if (!compact) ...[SizedBox(width: px(10)), Text('Serene Music', style: PcType.meta.copyWith(color: SereneColors.ink))],
                      ],
                    ),
                  ),
                ),
              ),
              PcIcon(PcIcons.back, name: 'Back', keys: 'Alt+Left', color: SereneColors.ink, onTap: nav.canBack ? nav.back : null),
              SizedBox(width: px(2)),
              PcIcon(PcIcons.forward, name: 'Forward', keys: 'Alt+Right', color: SereneColors.ink, onTap: nav.canForward ? nav.forward : null),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: px(16)),
                  child: Center(child: ConstrainedBox(constraints: BoxConstraints(maxWidth: px(460)), child: PcSearchBox(focus: search))),
                ),
              ),
              if (ref.watch(updateReadyProvider)) ...[
                PcButton('Restart to update', key: const Key('pcRestartToUpdate'), onTap: ref.read(updateInstallProvider.notifier).start),
                SizedBox(width: px(8)),
              ],
              PcIcon(PcIcons.profile, name: 'Profile', glyph: 18, color: SereneColors.ink, onTap: () => nav.open(const ProfilePage())),
              SizedBox(width: px(12)),
              const PcWindowButtons(),
            ],
          ),
        ],
      ),
    );
  }
}

class _Playing extends ConsumerWidget {
  const _Playing({required this.nav, required this.drag});
  final PcNav nav;
  final Widget drag;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playing = ref.watch(playerSnapshotProvider.select((s) => s.value?.track != null));
    final from = ref.watch(playingContextProvider)?.title;
    return SizedBox(
      height: PcSize.titleBar,
      child: Stack(
        children: [
          drag,
          if (playing && from != null && from.isNotEmpty)
            Center(
              child: IgnorePointer(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: px(160)),
                  child: Text('Playing from $from', maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.meta.copyWith(color: SereneColors.ink80)),
                ),
              ),
            ),
          Row(
            children: [
              SizedBox(width: px(8)),
              PcButton('Close', quiet: true, icon: SereneIcons.chevronDown, onTap: () => nav.showNowPlaying(false)),
              const Spacer(),
              const PcWindowButtons(),
            ],
          ),
        ],
      ),
    );
  }
}

enum _Do { minimise, maximise, close }

/// Minimise, maximise and close, drawn and sized as Windows 11 draws them.
class PcWindowButtons extends StatelessWidget {
  const PcWindowButtons({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: DesktopWindow.maximised,
    builder: (context, big, _) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _WindowButton(_Do.minimise, 'Minimise', DesktopWindow.minimise),
        _WindowButton(_Do.maximise, big ? 'Restore' : 'Maximise', DesktopWindow.toggleMaximised, big: big),
        const _WindowButton(_Do.close, 'Close', DesktopWindow.close),
      ],
    ),
  );
}

class _WindowButton extends StatefulWidget {
  const _WindowButton(this.what, this.name, this.onTap, {this.big = false});
  final _Do what;
  final String name;
  final VoidCallback onTap;
  final bool big;
  @override
  State<_WindowButton> createState() => _WindowButtonState();
}

class _WindowButtonState extends State<_WindowButton> {
  bool _hover = false, _down = false;
  @override
  Widget build(BuildContext context) {
    final close = widget.what == _Do.close;
    final fill = !_hover
        ? null
        : close
        ? (_down ? const Color(0xFFB4271C) : const Color(0xFFC42B1C))
        : (_down ? PcColors.hover : PcColors.selected);
    return Semantics(
      button: true,
      label: widget.name,
      onTap: widget.onTap,
      child: Tooltip(
        message: widget.name,
        excludeFromSemantics: true,
        waitDuration: const Duration(milliseconds: 700),
        child: MouseRegion(
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = _down = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => setState(() => _down = true),
            onTapUp: (_) => setState(() => _down = false),
            onTapCancel: () => setState(() => _down = false),
            onTap: widget.onTap,
            child: Container(
              width: px(46),
              height: PcSize.titleBar,
              color: fill,
              child: Center(child: CustomPaint(size: Size.square(px(10)), painter: _Glyph(widget.what, widget.big, close && _hover ? SereneColors.white : SereneColors.ink))),
            ),
          ),
        ),
      ),
    );
  }
}

class _Glyph extends CustomPainter {
  _Glyph(this.what, this.big, this.color);
  final _Do what;
  final bool big;
  final Color color;
  @override
  void paint(Canvas c, Size s) {
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = px(1)
      ..color = color;
    final r = Radius.circular(px(1.5));
    switch (what) {
      case _Do.minimise:
        c.drawLine(Offset(0, s.height / 2), Offset(s.width, s.height / 2), p);
      case _Do.maximise when big:
        final d = px(2);
        c.drawRRect(RRect.fromLTRBR(0, d, s.width - d, s.height, r), p);
        c.drawPath(
          Path()
            ..moveTo(d, 0)
            ..lineTo(s.width - d, 0)
            ..arcToPoint(Offset(s.width, d), radius: Radius.circular(d))
            ..lineTo(s.width, s.height - d),
          p,
        );
      case _Do.maximise:
        c.drawRRect(RRect.fromRectAndRadius(Offset.zero & s, r), p);
      case _Do.close:
        c.drawLine(Offset.zero, Offset(s.width, s.height), p);
        c.drawLine(Offset(s.width, 0), Offset(0, s.height), p);
    }
  }

  @override
  bool shouldRepaint(_Glyph o) => o.color != color || o.big != big;
}
