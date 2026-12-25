import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../core/state/audio_settings_provider.dart';
import '../../../core/desktop/desktop.dart';
import '../../../design/design.dart';
import '../../../design/desktop/pc_kit.dart';
import '../playing/car_mode.dart';
import 'alarm_page.dart';
import 'play_order.dart';
import 'settings_registry.dart' show playOrderEntryId;
import 'setting_anchor.dart';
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
  /// [top] and [bottom] (real dp) default to the token section gaps.
  const MkLabel(this.text, {super.key, this.top, this.bottom, this.bold = false});
  final String text;
  final double? top, bottom;
  final bool bold;
  @override
  Widget build(BuildContext context) => isDesktop ? PcGroupName(text) : Padding(
    padding: EdgeInsets.fromLTRB(SereneFit.realDp(context, SereneSizes.gutter), SereneFit.realDp(context, top ?? SereneSizes.gapSectionTop), 0, SereneFit.realDp(context, bottom ?? SereneSizes.gapSectionBottom)),
    child: Semantics(header: true, child: Text(text, style: bold ? SereneType.meta.copyWith(color: SereneColors.ink, fontWeight: FontWeight.w700) : SereneType.meta)),
  );
}

/// Surface group pill (radius 60, 10 px padding) with 2 px hairlines between items.
class MkGroup extends StatelessWidget {
  const MkGroup({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => isDesktop ? PcGroup(children: children) : Container(
    padding: EdgeInsets.symmetric(vertical: SereneFit.realDp(context, 6)),
    decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.group),
    child: Column(children: [
      for (var i = 0; i < children.length; i++)
        DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: i == 0 ? const BoxDecoration() : const BoxDecoration(border: Border(top: BorderSide(color: SereneColors.line, width: 1))),
          child: children[i],
        ),
    ]),
  );
}

/// One row inside a [MkGroup] (.group .item): optional 48 px icon, title,
/// second line, trailing thing.
class MkItem extends StatelessWidget {
  const MkItem({super.key, required this.title, this.subtitle, this.icon, this.trailing, this.onTap, this.minHeight, this.vPad, this.toggled, this.selected, this.compact = false, this.color, this.extra, this.dim = false});
  final String title;
  final String? subtitle;
  final SereneIconData? icon;
  final Widget? trailing;
  final VoidCallback? onTap;

  /// Set for a switch row: it is read as "title, on/off" in one node.
  final bool? toggled;

  /// Set for a choice row: it is read as selected or not.
  final bool? selected;
  final bool compact;

  /// Background of the row (a soft glow), animated.
  final Color? color;

  /// Something under the second line (a small tag).
  final Widget? extra;

  /// Dimmed: the row is there but cannot be changed.
  final bool dim;

  /// Null means the design row (60 real dp, 52 compact, 8 dp padding). A value is the
  /// old mockup px (kept for pages that still pass one).
  final double? minHeight, vPad;
  @override
  Widget build(BuildContext context) {
    double r(double v) => SereneFit.realDp(context, v);
    final base = isDesktop ? px(56) : minHeight == null ? r(compact ? SereneSizes.settingsRowHCompact : SereneSizes.settingsRowH) : dp(minHeight!);
    Widget row = AnimatedContainer(
      duration: SereneMotion.medium,
      curve: SereneMotion.enter,
      constraints: BoxConstraints(minHeight: onTap == null ? base : isDesktop ? base : math.max(base, SereneFit.minTapOf(context))),
      padding: EdgeInsets.symmetric(horizontal: isDesktop ? px(16) : r(SereneSizes.gutter), vertical: vPad == null ? r(SereneSizes.gapInside) : dp(vPad!)),
      decoration: BoxDecoration(color: color ?? const Color(0x00000000), borderRadius: SereneRadii.group),
      alignment: Alignment.centerLeft,
      child: Row(children: [
        if (icon != null) ...[SereneIcon(icon!, size: isDesktop ? px(18) : r(SereneSizes.rowIcon), color: SereneColors.ink), SizedBox(width: r(14))],
        Expanded(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: isDesktop ? PcType.row : SereneType.row),
            if (subtitle != null) Padding(padding: EdgeInsets.only(top: r(2)), child: Text(subtitle!, style: isDesktop ? PcType.meta : SereneType.meta)),
            ?extra,
          ]),
        ),
        if (trailing != null) ...[SizedBox(width: r(14)), trailing!],
      ]),
    );
    if (dim) row = Opacity(opacity: 0.5, child: row);
    if (onTap == null) return row;
    // One announced node: title, second line and state together (a switch inside is hidden).
    return MergeSemantics(
      child: SerenePressable(
        onTap: onTap,
        shape: const RoundedRectangleBorder(),
        toggled: toggled,
        selected: selected,
        button: toggled == null && selected == null,
        child: row,
      ),
    );
  }
}

/// A group row with a switch.
class MkToggle extends StatelessWidget {
  const MkToggle({super.key, required this.title, this.subtitle, this.icon, required this.value, required this.onChanged, this.minHeight, this.vPad, this.compact = false});
  final String title;
  final String? subtitle;
  final SereneIconData? icon;
  final bool value;
  final ValueChanged<bool> onChanged;
  final double? minHeight, vPad;
  final bool compact;
  @override
  Widget build(BuildContext context) => MkItem(
    compact: compact,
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
    trailing: SereneIcon(SereneIcons.chevronRight, size: SereneFit.realDp(context, SereneSizes.chevron), color: SereneColors.ink3),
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

/// A card with a title (and an optional second line), then a control under it: the shape
/// every choice takes on every settings page (Quality, Fade, Lyrics background).
class MkChoiceCard extends StatelessWidget {
  const MkChoiceCard({super.key, required this.title, this.subtitle, this.icon, required this.control, this.dim = false, this.color});
  final String title;
  final String? subtitle;
  final SereneIconData? icon;
  final Widget control;
  final bool dim;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    if (isDesktop) {
      return MkGroup(children: [
        MkItem(icon: icon, title: title, subtitle: subtitle, color: color, dim: dim, trailing: SizedBox(width: px(180), child: control)),
      ]);
    }
    final pad = SereneFit.realDp(context, SereneSizes.gapGroup);
    return MkGroup(children: [
      MkItem(icon: icon, title: title, subtitle: subtitle, color: color),
      Padding(padding: EdgeInsets.fromLTRB(pad, 0, pad, pad), child: dim ? Opacity(opacity: 0.5, child: control) : control),
    ]);
  }
}

/// Where the Sleep timer fade choice lives (the Alarm page draws it); search for it opens Playback,
/// which hands over to the Alarm page.
const sleepFadeKey = 'sleep_fade_seconds';

class PlaybackPage extends ConsumerStatefulWidget {
  const PlaybackPage({super.key, this.highlight});

  /// The setting to glow when the page is opened from search.
  final String? highlight;

  @override
  ConsumerState<PlaybackPage> createState() => _PlaybackPageState();
}

class _PlaybackPageState extends ConsumerState<PlaybackPage> {
  bool _handedOver = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final id = widget.highlight ?? SettingJump.maybeOf(context);
    if (id == sleepFadeKey && !_handedOver) {
      _handedOver = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) openSettingAt<void>(context, const AlarmPage(), sleepFadeKey);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final audio = ref.watch(audioSettingsProvider);
    final n = ref.read(audioSettingsProvider.notifier);
    final highlight = widget.highlight;
    double gap() => isDesktop ? px(4) : SereneFit.realDp(context, SereneSizes.gapGroup);

    Widget quality(String anchor, SereneIconData icon, String label, api.StreamQuality q, ValueChanged<api.StreamQuality>? set, {String? note}) => SettingAnchor(
      id: anchor,
      child: MkChoiceCard(
        icon: icon,
        title: label,
        subtitle: note,
        dim: set == null,
        control: SereneSegmented<int>(
          segments: [for (var i = 0; i < _qualityNames.length; i++) SereneSegment(i, _qualityNames[i])],
          selected: q.index,
          onChanged: set == null ? null : (i) => set(api.StreamQuality.values[i]),
        ),
      ),
    );

    List<Widget> body(api.AudioSettings a) => [
      const MkLabel('Quality', bold: true),
      if (isDesktop) MkGroup(children: [
        quality('playback.quality.wifi', SereneIcons.radioWaves, 'Streaming quality', a.wifiQuality, n.setWifiQuality, note: 'For songs that are not on this PC'),
        quality('playback.quality.download', SereneIcons.download, 'Download quality', a.downloadQuality, n.setDownloadQuality),
        PlayOrderNavRow(highlight: highlight == playOrderEntryId),
      ]) else ...[
      quality('playback.quality.wifi', SereneIcons.wifi, 'Wi-Fi', a.wifiQuality, n.setWifiQuality),
      SizedBox(height: gap()),
      // Data saver plays mobile data at Low whatever is picked, so the row says so and stays still.
      quality('playback.quality.mobile', SereneIcons.signalBars, 'Mobile data', a.dataSaver ? api.StreamQuality.low : a.mobileQuality, a.dataSaver ? null : n.setMobileQuality, note: a.dataSaver ? 'Data saver is on' : null),
      SizedBox(height: gap()),
      quality('playback.quality.download', SereneIcons.download, 'Download quality', a.downloadQuality, n.setDownloadQuality),
      SizedBox(height: gap()),
      MkGroup(children: [
        SettingAnchor(id: 'playback.datasaver', child: MkToggle(title: 'Data saver', subtitle: 'Use less mobile data', value: a.dataSaver, onChanged: n.setDataSaver)),
        PlayOrderNavRow(highlight: highlight == playOrderEntryId),
      ]),
      ],
      const MkLabel('Volume', bold: true),
      MkGroup(children: [
        SettingAnchor(id: 'playback.normalise', child: MkToggle(title: 'Normalise volume', subtitle: 'Loud and quiet songs play at one level', value: a.normalisation, onChanged: n.setNormalisation)),
        SettingAnchor(id: 'playback.mono', child: MkToggle(title: 'Mono audio', value: a.mono, onChanged: n.setMono)),
      ]),
      ...registrySections('playback', highlight: highlight),
      if (isDesktop) const MkLabel('Waking up and falling asleep', bold: true) else SizedBox(height: gap()),
      MkGroup(children: [
        SettingAnchor(id: 'playback.alarm', child: MkNav(icon: SereneIcons.moon, title: 'Alarm', subtitle: 'Wake-up alarm and sleep timer fade', onTap: () => pushYou(context, const AlarmPage()))),
        // TODO(you): the Playing chat's CarModePage reads the player snapshot, so it only works inside the full app.
        if (!isDesktop) SettingAnchor(id: 'playback.carmode', child: MkNav(icon: SereneIcons.steeringWheel, title: 'Car mode', onTap: () => pushYou(context, const CarModePage()))),
      ]),
    ];

    final page = MkPage(
      title: 'Playback',
      children: audio.when(
        skipLoadingOnReload: true, // a sync keeps what is shown until the new is ready
        data: body,
        loading: () => const [SkeletonRow(), SkeletonRow()],
        error: (e, _) => [ErrorState(title: 'Could not load this', message: plainError(e), onRetry: () => ref.invalidate(audioSettingsProvider))],
      ),
    );
    return highlight == null ? page : SettingJump(id: highlight, child: page);
  }
}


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
          scrollCacheExtent: jumpCacheExtent(context),
          padding: EdgeInsets.fromLTRB(SereneSpace.gutter, 0, SereneSpace.gutter, dp(120)),
          children: [for (var i = 0; i < children.length; i++) StaggerIn(index: i, child: children[i])],
        ),
      ),
    ]),
  );
}
