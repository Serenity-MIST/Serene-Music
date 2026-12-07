import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../core/state/audio_settings_provider.dart';
import '../../../design/design.dart';
import '../playing/car_mode.dart';
import 'alarm_page.dart';
import 'you_backend.dart';
import 'you_common.dart';

const _qualityNames = ['Low', 'Normal', 'High', 'Very high'];

String balanceLabel(double b) {
  final pct = (b.abs() * 100).round();
  if (pct == 0) return 'Centre';
  return b < 0 ? 'Left $pct%' : 'Right $pct%';
}

// ---------------------------------------------------------------------------
// Pieces shared by Playback, Downloads, the Downloads list, Alarm and Hidden.
// Sizes are the mockup's px through dp(); each one is read from the CSS in
// design/handoff/serene-design/mobile/02-settings.html and 04-tools-states.html.
// ---------------------------------------------------------------------------

/// Pressed things dip in scale and dim (no ripple).
class MkPress extends StatefulWidget {
  const MkPress({super.key, required this.child, this.onTap, this.scale = 0.96});
  final Widget child;
  final VoidCallback? onTap;
  final double scale;

  @override
  State<MkPress> createState() => _MkPressState();
}

class _MkPressState extends State<MkPress> {
  bool _down = false;
  void _set(bool v) {
    if (widget.onTap != null && _down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) => MinTap(
    onTap: widget.onTap,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: widget.onTap,
      onTapDown: (_) => _set(true),
      onTapUp: (_) => _set(false),
      onTapCancel: () => _set(false),
      child: AnimatedScale(
        scale: _down ? widget.scale : 1,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: AnimatedOpacity(opacity: _down ? 0.7 : 1, duration: const Duration(milliseconds: 120), child: widget.child),
      ),
    ),
  );
}

/// Switch from the settings video: the knob slides 0.5 s expo out, the colour
/// fades 0.8 s power2 in-out.
class MkSwitch extends StatelessWidget {
  const MkSwitch({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool>? onChanged;
  @override
  Widget build(BuildContext context) => MinTap(
    toggled: value,
    onTap: onChanged == null ? null : () => onChanged!(!value),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: onChanged == null ? null : () => onChanged!(!value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 800),
        curve: SereneMotion.power2InOut,
        width: dp(104),
        height: dp(60),
        decoration: BoxDecoration(color: value ? SereneColors.amber : SereneColors.ringTrack, borderRadius: BorderRadius.circular(dp(30))),
        child: AnimatedAlign(
          duration: const Duration(milliseconds: 500),
          curve: SereneMotion.expoOut,
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Padding(
            padding: EdgeInsets.all(dp(6)),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 800),
              curve: SereneMotion.power2InOut,
              width: dp(48),
              height: dp(48),
              decoration: BoxDecoration(shape: BoxShape.circle, color: value ? SereneColors.ground : SereneColors.ink),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Grey label above a group (.lbl).
class MkLabel extends StatelessWidget {
  const MkLabel(this.text, {super.key, this.top = 36, this.bottom = 14, this.bold = false});
  final String text;
  final double top, bottom;
  final bool bold;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(dp(44), dp(top), 0, dp(bottom)),
    child: Text(text, style: bold ? SereneType.meta.copyWith(color: SereneColors.ink, fontWeight: FontWeight.w700) : SereneType.meta),
  );
}

/// Surface group pill (radius 60, 10 px padding) with 2 px hairlines between items.
class MkGroup extends StatelessWidget {
  const MkGroup({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.symmetric(vertical: dp(10)),
    decoration: BoxDecoration(color: SereneColors.surface, borderRadius: BorderRadius.circular(dp(60))),
    child: Column(children: [
      for (var i = 0; i < children.length; i++)
        DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: i == 0 ? const BoxDecoration() : BoxDecoration(border: Border(top: BorderSide(color: SereneColors.line, width: dp(2)))),
          child: children[i],
        ),
    ]),
  );
}

/// One row inside a [MkGroup] (.group .item): optional 48 px icon, title,
/// second line, trailing thing.
class MkItem extends StatelessWidget {
  const MkItem({super.key, required this.title, this.subtitle, this.icon, this.trailing, this.onTap, this.minHeight = 96, this.vPad = 14});
  final String title;
  final String? subtitle;
  final SereneIconData? icon;
  final Widget? trailing;
  final VoidCallback? onTap;
  final double minHeight, vPad;
  @override
  Widget build(BuildContext context) {
    final row = Container(
      constraints: BoxConstraints(minHeight: onTap == null ? dp(minHeight) : tapHeight(context, minHeight)),
      padding: EdgeInsets.symmetric(horizontal: dp(44), vertical: dp(vPad)),
      child: Row(children: [
        if (icon != null) ...[SereneIcon(icon!, size: dp(48), color: SereneColors.ink), SizedBox(width: dp(28))],
        Expanded(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: SereneType.row),
            if (subtitle != null) Padding(padding: EdgeInsets.only(top: dp(2)), child: Text(subtitle!, style: SereneType.meta)),
          ]),
        ),
        if (trailing != null) ...[SizedBox(width: dp(28)), trailing!],
      ]),
    );
    return onTap == null ? row : MkPress(onTap: onTap, scale: 0.985, child: row);
  }
}

/// A group row with a switch.
class MkToggle extends StatelessWidget {
  const MkToggle({super.key, required this.title, this.subtitle, this.icon, required this.value, required this.onChanged, this.minHeight = 96, this.vPad = 14});
  final String title;
  final String? subtitle;
  final SereneIconData? icon;
  final bool value;
  final ValueChanged<bool> onChanged;
  final double minHeight, vPad;
  @override
  Widget build(BuildContext context) => MkItem(
    title: title,
    subtitle: subtitle,
    icon: icon,
    minHeight: minHeight,
    vPad: vPad,
    onTap: () => onChanged(!value),
    trailing: MkSwitch(value: value, onChanged: onChanged),
  );
}

/// A group row that opens another page: title, grey chevron.
class MkNav extends StatelessWidget {
  const MkNav({super.key, required this.title, this.subtitle, this.icon, this.onTap});
  final String title;
  final String? subtitle;
  final SereneIconData? icon;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => MkItem(
    title: title,
    subtitle: subtitle,
    icon: icon,
    onTap: onTap,
    trailing: SereneIcon(SereneIcons.chevronRight, size: dp(40), color: SereneColors.ink3),
  );
}

/// Segmented choice (.seg): surface pill, 8 px padding, 4 px gaps, ink thumb.
class MkSeg extends StatelessWidget {
  const MkSeg({super.key, required this.options, required this.selected, required this.onChanged, this.height = 84});
  final List<String> options;
  final int selected;
  final ValueChanged<int> onChanged;
  final double height;
  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.all(dp(8)),
    decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.pill),
    child: Row(children: [
      for (var i = 0; i < options.length; i++) ...[
        if (i > 0) SizedBox(width: dp(4)),
        Expanded(
          child: MkPress(
            onTap: () => onChanged(i),
            scale: 0.97,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 500),
              curve: SereneMotion.expoOut,
              height: tapHeight(context, height),
              alignment: Alignment.center,
              decoration: BoxDecoration(color: i == selected ? SereneColors.ink : SereneColors.transparent, borderRadius: SereneRadii.pill),
              child: Text(
                options[i],
                maxLines: 1,
                style: TextStyle(
                  fontFamily: SereneType.family,
                  fontSize: dp(30),
                  height: 1,
                  fontWeight: i == selected ? FontWeight.w700 : FontWeight.w400,
                  color: i == selected ? SereneColors.ground : SereneColors.ink2,
                ),
              ),
            ),
          ),
        ),
      ],
    ]),
  );
}

/// Slider (.slider): 14 px track, optional grey cap and amber fill up to a
/// fraction, optional centre mark, 48 px knob. The box is 48 px tall so the
/// knob can be grabbed; the track sits in the middle. Fractions are 0..1.
class MkSlider extends StatefulWidget {
  const MkSlider({super.key, required this.fraction, required this.onChanged, this.onEnd, this.fillTo, this.capToKnob = false, this.mark});
  final double fraction;
  final double? fillTo;
  final bool capToKnob;
  final double? mark;
  final ValueChanged<double> onChanged;
  final VoidCallback? onEnd;

  /// What the knob overhangs the track by, above and below (px).
  static const overhang = 17.0;
  @override
  State<MkSlider> createState() => _MkSliderState();
}

class _MkSliderState extends State<MkSlider> {
  bool _drag = false;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final w = box.maxWidth;
      void at(Offset p) => widget.onChanged((p.dx / w).clamp(0.0, 1.0));
      final f = widget.fraction.clamp(0.0, 1.0);
      final dur = _drag ? Duration.zero : const Duration(milliseconds: 500);
      Widget bar(double frac, Color c) => AnimatedPositioned(
        duration: dur,
        curve: SereneMotion.expoOut,
        left: 0,
        width: w * frac,
        top: dp(MkSlider.overhang),
        height: dp(14),
        child: DecoratedBox(decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(dp(7)))),
      );
      return MinTap(child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (d) => at(d.localPosition),
        onHorizontalDragStart: (d) {
          setState(() => _drag = true);
          at(d.localPosition);
        },
        onHorizontalDragUpdate: (d) => at(d.localPosition),
        onHorizontalDragEnd: (_) {
          setState(() => _drag = false);
          widget.onEnd?.call();
        },
        onTapUp: (_) => widget.onEnd?.call(),
        child: SizedBox(
          height: dp(48),
          child: Stack(clipBehavior: Clip.none, children: [
            bar(1, SereneColors.ink16),
            if (widget.capToKnob) bar(f, SereneColors.sliderCap),
            if (widget.fillTo != null) bar(widget.fillTo!.clamp(0.0, 1.0), SereneColors.amber),
            if (widget.mark != null)
              Positioned(
                left: w * widget.mark! - dp(3),
                top: dp(MkSlider.overhang - 26),
                width: dp(6),
                height: dp(66),
                child: DecoratedBox(decoration: BoxDecoration(color: SereneColors.outlineStrong, borderRadius: BorderRadius.circular(dp(3)))),
              ),
            AnimatedPositioned(
              duration: dur,
              curve: SereneMotion.expoOut,
              left: w * f - dp(24),
              top: 0,
              width: dp(48),
              height: dp(48),
              child: const DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, color: SereneColors.ink)),
            ),
          ]),
        ),
      ));
    },
  );
}

/// Second line under a page title (.t-meta with margin-left 4).
class MkSubtitle extends StatelessWidget {
  const MkSubtitle(this.text, {super.key, this.top = 0});
  final String text;
  final double top;
  @override
  Widget build(BuildContext context) => Padding(padding: EdgeInsets.only(left: dp(4), top: dp(top)), child: Text(text, style: SereneType.meta));
}

// ---------------------------------------------------------------------------

/// Device setting: keep playing similar songs when the queue ends (smart radio).
const keepSimilarKey = 'keep_playing_similar';
final keepSimilarProvider = FutureProvider.autoDispose<bool>((ref) async {
  final raw = await ref.watch(youBackendProvider).getDeviceSetting(keepSimilarKey);
  return raw == null ? true : raw == 'true';
});

class PlaybackPage extends ConsumerWidget {
  const PlaybackPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final audio = ref.watch(audioSettingsProvider);
    final similar = ref.watch(keepSimilarProvider).value ?? true;
    final n = ref.read(audioSettingsProvider.notifier);

    Widget quality(SereneIconData icon, String label, api.StreamQuality q, ValueChanged<api.StreamQuality> set) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: EdgeInsets.only(left: dp(44), bottom: dp(8)),
        child: Row(children: [
          SereneIcon(icon, size: dp(32), color: SereneColors.ink2),
          SizedBox(width: dp(14)),
          Text(label, style: SereneType.meta),
        ]),
      ),
      MkSeg(options: _qualityNames, selected: q.index, height: 76, onChanged: (i) => set(api.StreamQuality.values[i])),
      SizedBox(height: dp(16)),
    ]);

    List<Widget> body(api.AudioSettings a) => [
      MkLabel('Quality', top: 30, bottom: 10, bold: true),
      quality(SereneIcons.wifi, 'Wi-Fi', a.wifiQuality, n.setWifiQuality),
      quality(SereneIcons.signalBars, 'Mobile data', a.mobileQuality, n.setMobileQuality),
      quality(SereneIcons.download, 'Download quality', a.downloadQuality, n.setDownloadQuality),
      MkGroup(children: [MkToggle(title: 'Data saver', subtitle: 'Use less mobile data', value: a.dataSaver, onChanged: n.setDataSaver)]),
      MkLabel('Volume', top: 26, bottom: 10, bold: true),
      MkGroup(children: [
        MkToggle(title: 'Normalise volume', subtitle: 'Loud and quiet songs play at one level', value: a.normalisation, onChanged: n.setNormalisation),
        MkToggle(title: 'Mono audio', value: a.mono, onChanged: n.setMono),
      ]),
      SizedBox(height: dp(14)),
      Container(
        padding: EdgeInsets.fromLTRB(dp(48), dp(22), dp(48), dp(24)),
        decoration: BoxDecoration(color: SereneColors.surface, borderRadius: BorderRadius.circular(dp(60))),
        child: Column(children: [
          Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
            Expanded(child: Text('Left / right balance', style: SereneType.row)),
            Text(balanceLabel(a.balance), style: SereneType.meta),
          ]),
          SizedBox(height: dp(24)),
          Row(children: [
            Text('L', style: _lr),
            SizedBox(width: dp(30)),
            Expanded(
              child: MkSlider(
                fraction: (a.balance + 1) / 2,
                mark: 0.5,
                onChanged: (f) {
                  final v = f * 2 - 1;
                  n.setBalance(v.abs() < 0.05 ? 0 : v);
                },
              ),
            ),
            SizedBox(width: dp(30)),
            Text('R', style: _lr),
          ]),
        ]),
      ),
      MkLabel('When the queue ends', top: 26, bottom: 10, bold: true),
      MkGroup(children: [
        MkToggle(
          icon: SereneIcons.radioWaves,
          title: 'Keep playing similar songs',
          subtitle: 'Smart radio picks up where you left off',
          value: similar,
          onChanged: (v) async {
            await ref.read(youBackendProvider).setDeviceSetting(keepSimilarKey, '$v');
            ref.invalidate(keepSimilarProvider);
          },
        ),
      ]),
      SizedBox(height: dp(20)),
      MkGroup(children: [
        MkNav(icon: SereneIcons.moon, title: 'Sleep timer and alarm', onTap: () => pushYou(context, const AlarmPage())),
        // TODO(you): the Playing chat's CarModePage reads the player snapshot, so it only works inside the full app.
        MkNav(icon: SereneIcons.steeringWheel, title: 'Car mode', onTap: () => pushYou(context, const CarModePage())),
      ]),
    ];

    return MkPage(
      title: 'Playback',
      children: audio.when(
        data: body,
        loading: () => const [SkeletonRow(), SkeletonRow()],
        error: (e, _) => [ErrorState(title: 'Could not load this', message: plainError(e), onRetry: () => ref.invalidate(audioSettingsProvider))],
      ),
    );
  }
}

final _lr = TextStyle(fontFamily: SereneType.family, fontSize: dp(30), fontWeight: FontWeight.w700, color: SereneColors.ink2);

/// Closes up (fades, then the rows below move up) when [gone] turns true.
/// Hidden songs and downloaded songs use it when a row goes.
class MkCollapse extends StatelessWidget {
  const MkCollapse({super.key, required this.gone, required this.child});
  final bool gone;
  final Widget child;
  @override
  Widget build(BuildContext context) => ClipRect(
    child: AnimatedAlign(
      alignment: Alignment.topCenter,
      heightFactor: gone ? 0 : 1,
      duration: const Duration(milliseconds: 500),
      curve: gone ? const Interval(0.3, 1, curve: Curves.easeOutCubic) : Curves.linear,
      child: AnimatedOpacity(opacity: gone ? 0 : 1, duration: const Duration(milliseconds: 300), child: child),
    ),
  );
}

/// The page frame for these screens: the same as [YouPage] but laid out as the
/// mockup's `.screen` (header row starts 30 px under the status bar, content
/// follows straight after it with only the CSS margins).
class MkPage extends StatelessWidget {
  const MkPage({super.key, required this.title, required this.children, this.actions = const []});
  final String title;
  final List<Widget> children;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => SereneScaffold(
    tint: SereneColors.ground,
    body: Column(children: [
      SizedBox(height: dp(30)),
      PageHeader(title: title, onBack: () => Navigator.of(context).maybePop(), actions: actions),
      Expanded(
        child: ListView(
          padding: EdgeInsets.fromLTRB(SereneSpace.gutter, 0, SereneSpace.gutter, dp(120)),
          children: [for (var i = 0; i < children.length; i++) StaggerIn(index: i, child: children[i])],
        ),
      ),
    ]),
  );
}
