/// Paste a link, watch the import, then land on the report.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart' show ImportEvent, ImportEventKind;
import '../../../../design/design.dart';
import '../extras_data.dart';
import 'imported_card.dart';
import 'imported_providers.dart';
import 'import_report_page.dart';
import 'progress_tracker.dart';

final _link = RegExp(r'^https?://\S+$', caseSensitive: false);
final _uri = RegExp(r'^spotify:(playlist|album):\S+$', caseSensitive: false);

/// True if [text] looks like a playlist link or a Spotify URI.
bool isImportLink(String text) {
  final t = text.trim();
  return _link.hasMatch(t) || _uri.hasMatch(t);
}

enum _Phase { input, running, failed }

/// Import a playlist from another app. No arguments needed; [initialUrl]
/// pre-fills the field (used when a link is shared to Serene).
class ImportPlaylistPage extends ConsumerStatefulWidget {
  const ImportPlaylistPage({super.key, this.initialUrl});
  final String? initialUrl;
  @override
  ConsumerState<ImportPlaylistPage> createState() => _ImportPlaylistPageState();
}

class _ImportPlaylistPageState extends ConsumerState<ImportPlaylistPage> {
  late final TextEditingController _controller;
  StreamSubscription<ImportEvent>? _sub;
  _Phase _phase = _Phase.input;
  bool _invalid = false;
  ImportProgressTracker _progress = ImportProgressTracker();
  String? _current;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialUrl ?? '');
    _controller.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text == null || text.isEmpty) return;
    setState(() {
      _controller.text = text;
      _invalid = false;
    });
  }

  void _start() {
    final url = _controller.text.trim();
    if (!isImportLink(url)) {
      setState(() => _invalid = true);
      return;
    }
    setState(() {
      _phase = _Phase.running;
      _invalid = false;
      _progress = ImportProgressTracker();
      _current = null;
      _error = null;
    });
    final stream = ref.read(extrasDataProvider).importPlaylist(url);
    _sub = stream.listen(
      _onEvent,
      onError: (Object e) => _fail("Couldn't import this playlist."),
      onDone: () {
        if (mounted && _phase == _Phase.running) {
          _fail('The import stopped before it finished.');
        }
      },
    );
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _phase = _Phase.failed;
      _error = message;
    });
  }

  void _onEvent(ImportEvent e) {
    if (!mounted) return;
    switch (e.kind) {
      case ImportEventKind.progress:
        setState(() {
          _progress.update(e.done, e.total);
          _current = e.currentTitle;
        });
      case ImportEventKind.done:
        final report = e.report;
        if (report == null) {
          _fail('The import finished without a report.');
          return;
        }
        _sub?.cancel();
        Navigator.of(context).pushReplacement(
          PageRouteBuilder<void>(
            pageBuilder: (_, _, _) => ImportReportPage(report: report),
            transitionDuration: SereneMotion.arriveShort,
            transitionsBuilder: (_, a, _, child) =>
                FadeTransition(opacity: a, child: child),
          ),
        );
      case ImportEventKind.failed:
        _fail(e.error ?? "Couldn't import this playlist.");
    }
  }

  /// Back while importing: the core keeps going, so say so and let them go.
  Future<void> _confirmLeave() async {
    final nav = Navigator.of(context);
    final leave = await showSereneSheet<bool>(
      context,
      builder: (c) => SereneDialogScaffold(
        title: 'Stop watching?',
        centered: false,
        subtitle:
            'The import keeps going in the background. The playlist will '
            'appear in your Library when it is done.',
        actions: [
          SereneDialogAction('Leave', () => Navigator.pop(c, true)),
          SereneDialogAction('Keep waiting', () => Navigator.pop(c, false), kind: SereneDialogActionKind.secondary),
        ],
      ),
    );
    if (leave != true) return;
    unawaited(_sub?.cancel());
    _sub = null;
    if (!nav.mounted) return;
    final host = nav.context;
    nav.pop();
    if (host.mounted) {
      showSereneMessage(host, 'Still importing. Check your Library in a moment.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final running = _phase == _Phase.running;
    return PopScope(
      canPop: !running,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && running) _confirmLeave();
      },
      child: Material(
        color: SereneColors.ground,
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(height: dp(30)),
              PageHeader(
                title: 'Import a playlist',
                onBack: () => Navigator.of(context).maybePop(),
              ),
              Expanded(
                child: switch (_phase) {
                  _Phase.input => _inputBody(),
                  _Phase.running => _runningBody(),
                  _Phase.failed => _failedBody(),
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _inputBody() {
    final url = _controller.text.trim();
    final imported = isImportLink(url) ? ref.watch(importedForLinkProvider(url)).value : null;
    return SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(
      SereneSpace.gutter,
      dp(40),
      SereneSpace.gutter,
      MediaQuery.viewInsetsOf(context).bottom + dp(40),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Paste the link of a playlist from Spotify or YouTube. Serene finds '
          "each song and tells you about any it can't.",
          style: SereneType.meta,
        ),
        SizedBox(height: dp(36)),
        Container(
          height: SereneSpace.searchH,
          padding: EdgeInsets.only(left: dp(40), right: dp(16)),
          decoration: const BoxDecoration(
            color: SereneColors.field,
            borderRadius: SereneRadii.pill,
          ),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('import-link'),
                  controller: _controller,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.go,
                  style: SereneType.field,
                  cursorColor: SereneColors.amber,
                  onChanged: (_) {
                    if (_invalid) setState(() => _invalid = false);
                  },
                  onSubmitted: (_) => _start(),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    hintText: 'https://open.spotify.com/playlist/...',
                    hintStyle: SereneType.field.copyWith(
                      color: SereneColors.ink3,
                    ),
                  ),
                ),
              ),
              SereneTag('Paste', tone: TagTone.outline, onTap: _paste),
            ],
          ),
        ),
        if (_invalid)
          Padding(
            padding: EdgeInsets.only(top: dp(16), left: dp(40)),
            child: Text(
              "That doesn't look like a playlist link.",
              style: SereneType.meta.copyWith(color: SereneColors.warn),
            ),
          ),
        SizedBox(height: dp(40)),
        if (imported != null)
          ImportedCard(key: ValueKey('imported-${imported.playlistId}'), url: url, info: imported)
        else
          PrimaryButton(label: 'Import', expand: true, onPressed: _start),
      ],
    ),
    );
  }

  Widget _runningBody() {
    final known = _progress.known;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            known ? '${_progress.done} of ${_progress.total}' : 'Reading the playlist...',
            key: const ValueKey('import-count'),
            style: SereneType.hero,
            textAlign: TextAlign.center,
          ),
          SizedBox(height: dp(30)),
          _Bar(value: _progress.target, duration: _progress.interval),
          SizedBox(height: dp(30)),
          SizedBox(
            height: dp(120),
            child: Text(
              _current ?? '',
              key: const ValueKey('import-current'),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: SereneType.row.copyWith(color: SereneColors.ink2),
            ),
          ),
          SecondaryButton(label: 'Stop watching', onPressed: _confirmLeave),
        ],
      ),
    );
  }

  Widget _failedBody() => Padding(
    padding: EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
    child: ErrorState(
      title: "Couldn't import this playlist",
      message: _error ?? 'Something went wrong. Check the link and try again.',
      retryLabel: 'Try again',
      onRetry: () => setState(() => _phase = _Phase.input),
    ),
  );
}

/// Amber progress pill. A null value shows a quiet half bar.
class _Bar extends StatelessWidget {
  const _Bar({this.value, this.duration = SereneMotion.colour});
  final double? value;

  /// How long to glide to a new [value]; it only ever moves forward.
  final Duration duration;
  @override
  Widget build(BuildContext context) {
    final h = dp(14);
    return ClipRRect(
      borderRadius: BorderRadius.circular(h / 2),
      child: SizedBox(
        height: h,
        child: Stack(
          children: [
            const Positioned.fill(child: ColoredBox(color: SereneColors.track)),
            TweenAnimationBuilder<double>(
              tween: Tween<double>(end: (value ?? 0.08).clamp(0.0, 1.0)),
              duration: duration,
              curve: SereneMotion.move,
              builder: (_, v, child) => FractionallySizedBox(widthFactor: v, child: child),
              child: const ColoredBox(color: SereneColors.amber),
            ),
          ],
        ),
      ),
    );
  }
}
