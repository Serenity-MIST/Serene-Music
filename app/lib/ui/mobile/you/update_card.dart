import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/desktop/desktop.dart';
import '../../../design/design.dart';
import '../../../design/desktop/pc_kit.dart';
import '../../../diagnostics/update_check.dart';
import 'update_install.dart';
import 'update_providers.dart';

/// "12.3 of 29.0 MB" (or just "12.3 MB" when the size is not known).
String megabytesLine(int received, int? total) {
  String mb(int b) => (b / 1048576).toStringAsFixed(1);
  return total == null ? '${mb(received)} MB' : '${mb(received)} of ${mb(total)} MB';
}

/// The calm card on Profile: "Update available . vX.Y.Z", the release notes, and one
/// tap to download and install. "Not now" hides it until a newer version comes out.
/// Shows nothing when there is no update to offer.
class UpdateCard extends ConsumerStatefulWidget {
  const UpdateCard({super.key});
  @override
  ConsumerState<UpdateCard> createState() => _UpdateCardState();
}

class _UpdateCardState extends ConsumerState<UpdateCard> with WidgetsBindingObserver {
  bool _more = false;
  bool _dialogOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) ref.read(updateInstallProvider.notifier).resumed();
  }

  Future<void> _askPermission() async {
    if (_dialogOpen || !mounted) return;
    // Only the screen in front asks (a page pushed over Profile would otherwise get two dialogs).
    if (ModalRoute.of(context)?.isCurrent == false) return;
    _dialogOpen = true;
    final go = await showSereneDialog<bool>(
      context,
      semanticLabel: 'Allow installs',
      builder: (c) => SheetScaffold(
        title: 'Allow installs',
        subtitle: 'To install updates, Android needs you to switch on "Allow from this source" for Serene.',
        child: Column(children: [
          PrimaryButton(label: 'Open settings', expand: true, onPressed: () => Navigator.of(c).pop(true)),
          SizedBox(height: SereneFit.realDp(c, SereneSizes.gapGroup)),
          SecondaryButton(label: 'Not now', expand: true, onPressed: () => Navigator.of(c).pop(false)),
        ]),
      ),
    );
    _dialogOpen = false;
    if (!mounted) return;
    final n = ref.read(updateInstallProvider.notifier);
    if (go == true) {
      await n.openSettings();
    } else {
      n.cancel();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<InstallState>(updateInstallProvider, (prev, next) {
      if (next is InstallNeedsPermission && prev is! InstallNeedsPermission) _askPermission();
    });
    final offer = ref.watch(updateCardProvider);
    final st = ref.watch(updateInstallProvider);
    final n = ref.read(updateInstallProvider.notifier);

    return AnimatedSize(
      duration: SereneMotion.medium,
      curve: SereneMotion.enter,
      alignment: Alignment.topCenter,
      child: offer == null ? const SizedBox(width: double.infinity) : _card(context, offer, st, n),
    );
  }

  Widget _card(BuildContext context, UpdateAvailable u, InstallState st, UpdateInstallNotifier n) {
    final notes = plainReleaseNotes(u.notes);
    final long = notes.length > 180 || '\n'.allMatches(notes).length >= 4;
    final busy = st is InstallPreparing || st is InstallDownloading || st is InstallVerifying;
    final gap = SizedBox(height: SereneFit.realDp(context, SereneSizes.gapGroup));

    Widget progress(double? f) => ClipRRect(
      borderRadius: SereneRadii.pill,
      child: SizedBox(
        height: SereneFit.realDp(context, SereneSizes.gapInside),
        child: Stack(children: [
          const Positioned.fill(child: ColoredBox(color: SereneColors.tagFill)),
          Positioned.fill(
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: f ?? 0),
              duration: SereneMotion.fast,
              curve: SereneMotion.move,
              builder: (_, v, _) => Align(
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(widthFactor: v, child: const ColoredBox(color: SereneColors.amber, child: SizedBox.expand())),
              ),
            ),
          ),
        ]),
      ),
    );

    final Widget action = switch (st) {
      InstallDownloading() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        progress(st.fraction),
        SizedBox(height: SereneFit.realDp(context, SereneSizes.gapInside)),
        Text(
          st.note ?? (st.fraction == null ? megabytesLine(st.received, st.total) : '${(st.fraction! * 100).floor()}% · ${megabytesLine(st.received, st.total)}'),
          key: const Key('updateProgress'),
          style: SereneType.meta,
          maxLines: 1,
        ),
        Align(alignment: Alignment.centerLeft, child: SereneTextButton('Cancel', onPressed: n.cancel)),
      ]),
      InstallReady() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
          isDesktop ? 'It is ready. It installs when you close Serene, or now with a restart.' : 'It is ready. It installs by itself while you are not using Serene, or now. Serene closes for a moment: open it again from the notification.',
          key: const Key('updateStatus'),
          style: SereneType.meta,
        ),
        gap,
        Row(children: [
          if (isDesktop) PcButton('Restart to update', key: const Key('updateRestart'), strong: true, onTap: n.start) else Expanded(child: PrimaryButton(key: const Key('updateRestart'), label: 'Update now', expand: true, onPressed: n.start)),
          SizedBox(width: SereneFit.realDp(context, SereneSizes.gapGroup)),
          SereneTextButton('Not now', onPressed: () => ref.read(updateDismissedProvider.notifier).dismiss(u.version)),
        ]),
      ]),
      InstallRestarting() => Text('Updating...', key: const Key('updateStatus'), style: SereneType.meta),
      InstallPreparing() => Text('Getting ready...', key: const Key('updateStatus'), style: SereneType.meta),
      InstallVerifying() => Text('Checking the file...', key: const Key('updateStatus'), style: SereneType.meta),
      InstallWaitingForSwitch() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Turn the switch on, then come back here.', key: const Key('updateStatus'), style: SereneType.meta),
        SereneTextButton('Cancel', onPressed: n.cancel),
      ]),
      InstallHandedOff() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('The installer is open. Confirm there to finish.', key: const Key('updateStatus'), style: SereneType.meta),
        SereneTextButton('Install again', onPressed: n.start),
      ]),
      InstallFailed() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(st.message, key: const Key('updateError'), style: SereneType.meta),
        gap,
        Row(children: [
          if (isDesktop) PcButton('Try again', key: const Key('updateRetry'), strong: true, onTap: n.start) else Expanded(child: PrimaryButton(key: const Key('updateRetry'), label: 'Retry', expand: true, onPressed: n.start)),
          SizedBox(width: SereneFit.realDp(context, SereneSizes.gapGroup)),
          SereneTextButton('Not now', onPressed: () => ref.read(updateDismissedProvider.notifier).dismiss(u.version)),
        ]),
      ]),
      _ when isDesktop => Row(children: [
        PcButton('Install update', key: const Key('updateInstall'), strong: true, onTap: n.start),
        SizedBox(width: px(8)),
        PcButton('Not now', quiet: true, onTap: () => ref.read(updateDismissedProvider.notifier).dismiss(u.version)),
      ]),
      _ => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PrimaryButton(key: const Key('updateInstall'), label: 'Download and install', expand: true, onPressed: n.start),
        Align(
          alignment: Alignment.centerLeft,
          child: SereneTextButton('Not now', tone: TextButtonTone.ink, onPressed: () => ref.read(updateDismissedProvider.notifier).dismiss(u.version)),
        ),
      ]),
    };

    return Container(
      key: const Key('updateCard'),
      width: double.infinity,
      padding: EdgeInsets.all(isDesktop ? px(16) : SereneFit.realDp(context, SereneSizes.gutter)),
      decoration: isDesktop ? BoxDecoration(color: PcColors.panel, borderRadius: PcRadius.group) : const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.group),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SereneFitLabel('${u.beta ? 'Beta' : 'Update'} available · v${u.version}', key: const Key('updateTitle'), style: SereneType.rowStrong, textAlign: TextAlign.left),
        if (notes.isNotEmpty) ...[
          gap,
          AnimatedSize(
            duration: SereneMotion.medium,
            curve: SereneMotion.enter,
            alignment: Alignment.topCenter,
            child: Text(notes, key: const Key('updateNotes'), style: SereneType.meta, maxLines: _more || !long ? null : (isDesktop ? 2 : 4), overflow: TextOverflow.fade),
          ),
          if (long && !busy)
            Align(alignment: Alignment.centerLeft, child: SereneTextButton(_more ? 'Show less' : 'Show more', onPressed: () => setState(() => _more = !_more))),
        ],
        gap,
        action,
      ]),
    );
  }
}
