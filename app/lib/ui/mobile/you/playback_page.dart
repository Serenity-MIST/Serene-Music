import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../core/state/audio_settings_provider.dart';
import '../../../design/design.dart';
import '../playing/car_mode.dart';
import 'alarm_page.dart';
import 'play_order.dart';
import 'settings_registry.dart' show playOrderEntryId;
import 'settings_registry_page.dart';
import 'you_backend.dart';
import 'you_common.dart';

const _qualityNames = ['Low', 'Normal', 'High', 'Very high'];

String balanceLabel(double b) {
  final pct = (b.abs() * 100).round();
  if (pct == 0) return 'Centre';
  return b < 0 ? 'Left $pct%' : 'Right $pct%';
}

/// The balance as it is spoken: "Centred", "20 % left".
String balanceSpoken(double b) {
  final pct = (b.abs() * 100).round();
  if (pct == 0) return 'Centred';
  return b < 0 ? '$pct % left' : '$pct % right';
}

/// The alarm volume as it is spoken: "60 percent".
String volumeSpoken(double v) => '${(v * 100).round()} percent';

// ---------------------------------------------------------------------------
// Pieces shared by Playback, Downloads, the Downloads list, Alarm and Hidden.
// Sizes are the mockup's px through dp(); each one is read from the CSS in
// design/handoff/serene-design/mobile/02-settings.html and 04-tools-states.html.
// ---------------------------------------------------------------------------

/// Grey label above a group (.lbl).
class MkLabel extends StatelessWidget {
  const MkLabel(this.text, {super.key, this.top = 36, this.bottom = 14, this.bold = false});
  final String text;
  final double top, bottom;
  final bool bold;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(dp(44), dp(top), 0, dp(bottom)),
    child: Semantics(header: true, child: Text(text, style: bold ? SereneType.meta.copyWith(color: SereneColors.ink, fontWeight: FontWeight.w700) : SereneType.meta)),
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
  const MkItem({super.key, required this.title, this.subtitle, this.icon, this.trailing, this.onTap, this.minHeight = 96, this.vPad = 14, this.toggled});
  final String title;
  final String? subtitle;
  final SereneIconData? icon;
  final Widget? trailing;
  final VoidCallback? onTap;

  /// Set for a switch row: it is read as "title, on/off" in one node.
  final bool? toggled;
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
    if (onTap == null) return row;
    // One announced node: title, second line and state together (a switch inside is hidden).
    return MergeSemantics(
      child: SerenePressable(
        onTap: onTap,
        shape: const RoundedRectangleBorder(),
        toggled: toggled,
        button: toggled == null,
        child: row,
      ),
    );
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
    toggled: value,
    trailing: ExcludeSemantics(child: SereneSwitch(value: value, onChanged: onChanged)),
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
  const PlaybackPage({super.key, this.highlight});

  /// The setting to glow when the page is opened from search.
  final String? highlight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final audio = ref.watch(audioSettingsProvider);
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
      SereneSegmented<int>(segments: [for (var i = 0; i < _qualityNames.length; i++) SereneSegment(i, _qualityNames[i])], selected: q.index, onChanged: (i) => set(api.StreamQuality.values[i])),
      SizedBox(height: dp(16)),
    ]);

    List<Widget> body(api.AudioSettings a) => [
      MkLabel('Quality', top: 30, bottom: 10, bold: true),
      quality(SereneIcons.wifi, 'Wi-Fi', a.wifiQuality, n.setWifiQuality),
      quality(SereneIcons.signalBars, 'Mobile data', a.mobileQuality, n.setMobileQuality),
      quality(SereneIcons.download, 'Download quality', a.downloadQuality, n.setDownloadQuality),
      MkGroup(children: [
        MkToggle(title: 'Data saver', subtitle: 'Use less mobile data', value: a.dataSaver, onChanged: n.setDataSaver),
        PlayOrderNavRow(highlight: highlight == playOrderEntryId),
      ]),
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
              child: SereneSlider(
                value: (a.balance + 1) / 2,
                centerMark: true,
                showValue: false,
                semanticLabel: "Left / right balance",
                semanticValue: balanceSpoken(a.balance),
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
      ...registrySections('playback', highlight: highlight),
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
      duration: SereneMotion.long,
      curve: gone ? const Interval(0.3, 1, curve: SereneMotion.enter) : SereneMotion.enter,
      child: AnimatedOpacity(opacity: gone ? 0 : 1, duration: SereneMotion.medium, child: child),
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
