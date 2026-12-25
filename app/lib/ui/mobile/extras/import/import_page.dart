/// Paste a link, watch the import, then land on the report.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart' show ImportEvent, ImportEventKind, ImportPreview, RunningImport;
import '../../../../design/design.dart';
import '../extras_data.dart';
import 'import_files.dart' show ImportFileKind, importFilePickerProvider;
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

enum _Phase { input, partial, running, failed }

/// Imports still going, asked again every two seconds while shown.
final runningImportsProvider = StreamProvider.autoDispose<List<RunningImport>>((ref) {
  final data = ref.watch(extrasDataProvider);
  final out = StreamController<List<RunningImport>>();
  Future<void> look() async {
    try {
      final list = await data.runningImports();
      if (!out.isClosed) out.add(list);
    } catch (_) {
      // The core isn't ready yet: the next look tells.
    }
  }

  look();
  final timer = Timer.periodic(const Duration(seconds: 2), (_) => look());
  ref.onDispose(() {
    timer.cancel();
    out.close();
  });
  return out.stream;
});

/// Whether [path] is a playlist file this page reads (song by song).
bool isPlaylistTable(String path) => path.toLowerCase().endsWith('.csv');

/// Import a playlist from another app, by link or file. No arguments needed; [initialUrl]
/// pre-fills the field (used when a link is shared to Serene).
class ImportPlaylistPage extends ConsumerStatefulWidget {
  const ImportPlaylistPage({super.key, this.initialUrl, this.file});
  final String? initialUrl;

  /// A playlist file (.csv) to import straight away instead of a link.
  final String? file;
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
  ImportPreview? _preview;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialUrl ?? '');
    _controller.addListener(() {
      if (mounted) setState(() {});
    });
    final file = widget.file;
    if (file != null) {
      _phase = _Phase.running;
      _listen(ref.read(extrasDataProvider).importPlaylistFile(file));
    }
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

  /// Read the link first: some apps show only the first songs of a long
  /// playlist, and the person should know before the import, not after.
  Future<void> _start() async {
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
    final data = ref.read(extrasDataProvider);
    ImportPreview? seen;
    try {
      seen = await data.previewImport(url);
    } catch (_) {
      // The import reads the link again and says what is wrong.
    }
    if (!mounted || _phase != _Phase.running) return;
    if (seen != null && !seen.complete) {
      setState(() {
        _preview = seen;
        _phase = _Phase.partial;
      });
      return;
    }
    _listen(data.importPlaylist(url));
  }

  void _importPart() {
    setState(() => _phase = _Phase.running);
    _listen(ref.read(extrasDataProvider).importPlaylist(_controller.text.trim()));
  }

  Future<void> _chooseFile() async {
    final String? path;
    try {
      path = await ref.read(importFilePickerProvider)(ImportFileKind.playlistFile);
    } catch (_) {
      if (mounted) showSereneMessage(context, "Couldn't open the file picker.");
      return;
    }
    if (path == null || !mounted) return;
    if (!isPlaylistTable(path)) {
      showSereneMessage(context, 'Choose the .csv file of the playlist.');
      return;
    }
    _importFile(path);
  }

  /// The file being imported, for "Try again"; null while it is a link.
  String? _file;

  void _importFile(String path) {
    _file = path;
    setState(() {
      _phase = _Phase.running;
      _progress = ImportProgressTracker();
      _current = null;
    });
    _listen(ref.read(extrasDataProvider).importPlaylistFile(path));
  }

  /// The question "Stop watching?" while it is open.
  BuildContext? _asking;

  void _closeQuestion() {
    final c = _asking;
    _asking = null;
    if (c != null && c.mounted) Navigator.pop(c, false);
  }

  void _listen(Stream<ImportEvent> stream) {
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
    _closeQuestion();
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
        _closeQuestion();
        Navigator.of(context).pushReplacement(
          PageRouteBuilder<void>(
            settings: const RouteSettings(name: 'ImportReportPage'),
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
    // Only the link is being read: nothing began, so there is nothing to ask.
    if (_sub == null) {
      _phase = _Phase.input;
      nav.pop();
      return;
    }
    final leave = await showSereneSheet<bool>(
      context,
      builder: (c) {
        _asking = c;
        return SereneDialogScaffold(
        title: 'Stop watching?',
        centered: false,
        subtitle:
            'The import keeps going in the background, also after you close '
            'the app. The playlist is in your Library and fills up as songs '
            'are found.',
        actions: [
          SereneDialogAction('Leave', () => Navigator.pop(c, true)),
          SereneDialogAction('Keep waiting', () => Navigator.pop(c, false), kind: SereneDialogActionKind.secondary),
        ],
      );
      },
    );
    _asking = null;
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
                  _Phase.partial => _partialBody(),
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
        SizedBox(height: dp(24)),
        SecondaryButton(key: const Key('importFile'), label: 'Import from a file', expand: true, onPressed: _chooseFile),
        for (final r in ref.watch(runningImportsProvider).value ?? const <RunningImport>[])
          Padding(
            padding: EdgeInsets.only(top: dp(36)),
            child: Text(
              'Still importing "${r.title}": ${r.done} of ${r.total}${r.waiting ? ', waiting for the internet' : ''}${r.queued ? ', waiting its turn' : ''}',
              style: SereneType.meta,
            ),
          ),
      ],
    ),
    );
  }

  Widget _partialBody() {
    final p = _preview!;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(40), SereneSpace.gutter, dp(40)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Only the first ${p.total} songs can be read from this link', key: const Key('importPartial'), style: SereneType.title),
        SizedBox(height: dp(28)),
        Text(
          'Spotify hides the rest of "${p.title}" from other apps. To get every song:\n\n'
          '1. Open exportify.app in a browser. It is a free website, not part of Serene.\n'
          '2. Sign in with Spotify and export the playlist. You get a .csv file.\n'
          '3. Choose that file here.',
          style: SereneType.meta,
        ),
        SizedBox(height: dp(48)),
        PrimaryButton(label: 'Choose the file', expand: true, onPressed: _chooseFile),
        SizedBox(height: dp(24)),
        SecondaryButton(key: const Key('importPart'), label: 'Import only the first ${p.total}', expand: true, onPressed: _importPart),
      ]),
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
      onRetry: () {
        final file = _file;
        if (file != null) return _importFile(file);
        setState(() => _phase = _Phase.input);
      },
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
