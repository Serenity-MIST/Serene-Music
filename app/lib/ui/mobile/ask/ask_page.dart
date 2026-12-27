/// Ask Serene: say what you want in your own words. With no key, or offline, it
/// still finds songs from your own listening.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/desktop/desktop.dart';
import '../../../core/desktop/device_word.dart';
import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import '../browse/providers.dart';
import '../moments/backend.dart';
import '../moments/common.dart';
import '../moments/core_hooks.dart';
import '../you/you_common.dart' show pushYou, plainError;
import 'ai_backend.dart';
import 'ai_settings_page.dart';

const askExamples = [
  'Calm songs for studying',
  'That slow one in the car last Friday night',
  'Something livelier',
  'Songs for a long drive home',
];

/// Why only your own listening was searched.
enum _Local { noKey, offline }

class AskPage extends ConsumerStatefulWidget {
  const AskPage({super.key});
  @override
  ConsumerState<AskPage> createState() => _AskPageState();
}

class _AskPageState extends ConsumerState<AskPage> {
  final _text = TextEditingController();
  bool _busy = false;
  bool _listening = false;
  String _asked = '';
  String? _error;
  api.AskResult? _result;
  List<api.MemoryHit>? _hits;
  _Local? _why;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _ask(String text, {bool allowPaid = false}) async {
    final q = text.trim();
    if (q.isEmpty || _busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _asked = q;
      _error = null;
      _result = null;
      _hits = null;
      _why = null;
    });
    final ai = ref.read(aiBackendProvider);
    final memory = ref.read(momentsBackendProvider);
    final offline = ref.read(isOfflineProvider);
    try {
      final why = offline ? _Local.offline : ((await ai.keys()).isEmpty ? _Local.noKey : null);
      if (why != null) {
        final hits = await memory.findByMemory(q, momentLimit);
        if (mounted) {
          setState(() {
            _hits = hits;
            _why = why;
          });
        }
      } else {
        final r = await ai.ask(q, allowPaid: allowPaid);
        if (mounted) setState(() => _result = r);
      }
    } catch (e) {
      if (mounted) setState(() => _error = plainError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _listen() async {
    final voice = ref.read(voiceInputProvider);
    if (!voice.available) {
      showSereneMessage(context, "Voice typing isn't available on this $deviceWord.");
      return;
    }
    setState(() => _listening = true);
    try {
      final said = await voice.listenOnce();
      if (!mounted || said == null || said.trim().isEmpty) return;
      _text.text = said.trim();
      await _ask(said);
    } catch (e) {
      if (mounted) showSereneMessage(context, plainError(e));
    } finally {
      if (mounted) setState(() => _listening = false);
    }
  }

  void _addKey() => pushYou<void>(context, const AiSettingsPage());

  @override
  Widget build(BuildContext context) {
    ref.watch(isOfflineProvider);
    return MomentPage(
      title: 'Ask Serene',
      // ignore: sort_child_properties_last, what was asked comes before what was found
      children: [
        Row(children: [
          Expanded(
            child: Container(
              constraints: BoxConstraints(minHeight: SereneFit.realDp(context, SereneSizes.searchField)),
              padding: EdgeInsets.symmetric(horizontal: SereneFit.realDp(context, SereneSizes.gutter), vertical: dp(16)),
              decoration: const BoxDecoration(color: SereneColors.field, borderRadius: SereneRadii.pill),
              alignment: Alignment.centerLeft,
              child: TextField(
                key: const Key('askField'),
                controller: _text,
                textInputAction: TextInputAction.send,
                minLines: 1,
                maxLines: 3,
                style: SereneType.field,
                cursorColor: SereneColors.amber,
                onSubmitted: _ask,
                decoration: InputDecoration(
                  border: InputBorder.none,
                  isCollapsed: true,
                  hintText: 'What do you want to hear?',
                  hintMaxLines: 2,
                  hintStyle: SereneType.field.copyWith(color: SereneColors.ink3),
                ),
              ),
            ),
          ),
          // Windows types what you say in any box itself, with Win+H.
          if (!isDesktop) SizedBox(width: dp(20)),
          if (!isDesktop) IconCircleButton(
            key: const Key('askMic'),
            icon: Icons.mic_none_rounded,
            semanticLabel: _listening ? 'Listening' : 'Speak',
            amber: _listening,
            onPressed: _listening ? null : _listen,
          ),
        ]),
        SizedBox(height: dp(24)),
        PrimaryButton(key: const Key('askGo'), label: 'Ask', expand: true, onPressed: _busy ? null : () => _ask(_text.text)),
        SizedBox(height: dp(30)),
        Chips(children: [
          for (final e in askExamples)
            SereneChip(
              label: e,
              onTap: () {
                _text.text = e;
                _ask(e);
              },
            ),
        ]),
      ],
      result: [
        if (_busy) ...[
          const Note('Looking…', top: 30),
          const Column(children: [SkeletonRow(), SkeletonRow(opacity: 0.75)]),
        ],
        if (_error != null) ...[
          ErrorState(title: "Couldn't answer that", message: _error!, onRetry: () => _ask(_asked)),
          Center(child: SereneTextButton('AI keys', onPressed: _addKey)),
        ],
        if (_hits != null) ..._memory(_hits!),
        if (_result != null) ..._answer(_result!),
      ],
    );
  }

  List<Widget> _memory(List<api.MemoryHit> hits) => [
    Note(
      _why == _Local.offline
          ? "You're offline, so this searched only your own listening."
          : 'No AI key yet, so this searched only your own listening.',
      top: 30,
    ),
    if (_why == _Local.noKey) SecondaryButton(key: const Key('askAddKey'), label: 'Add a key', expand: true, onPressed: _addKey),
    if (hits.isEmpty)
      const Note('Nothing in your listening matches that.', top: 30)
    else ...[
      const Heading('From your listening'),
      for (var i = 0; i < hits.length; i++)
        ReasonRow(
          track: hits[i].track,
          reason: hits[i].why,
          onTap: () => playSet(context, ref, [for (final h in hits) h.track], contextId: 'moment:memory', title: 'Found songs', start: i),
        ),
    ],
  ];

  List<Widget> _answer(api.AskResult r) {
    final tracks = r.tracks;
    void play(int start) => playSet(context, ref, tracks, contextId: 'moment:ask', title: r.title.isEmpty ? 'Ask Serene' : r.title, start: start);
    final foot = [
      if (r.notFound > 0) '${r.notFound} ${r.notFound == 1 ? 'song' : 'songs'} it named ${r.notFound == 1 ? "wasn't" : "weren't"} found',
      if (r.answeredBy.isNotEmpty) 'Answered by ${r.answeredBy}',
    ];
    final songs = [
      for (var i = 0; i < tracks.length; i++) ReasonRow(track: tracks[i], onTap: () => play(i)),
    ];
    return [
      if (r.title.isNotEmpty) Heading(r.title) else SizedBox(height: dp(30)),
      if (r.message.isNotEmpty) Text(r.message, style: SereneType.row),
      for (final f in foot) Note(f),
      ...switch (r.kind) {
        api.AskKind.needsPaidOk => [
          SizedBox(height: dp(20)),
          Text('The free requests are used up. Using your other key can cost money.', style: SereneType.meta),
          SizedBox(height: dp(20)),
          PrimaryButton(key: const Key('askUsePaid'), label: 'Use the key that can cost money', expand: true, onPressed: () => _ask(_asked, allowPaid: true)),
          SizedBox(height: dp(16)),
          SecondaryButton(label: 'Not now', expand: true, onPressed: () => setState(() => _result = null)),
        ],
        api.AskKind.playlist when tracks.isNotEmpty => [
          SizedBox(height: dp(20)),
          Chips(children: [
            PrimaryButton(key: const Key('askPlay'), label: 'Play', icon: SereneIcons.play, onPressed: () => play(0)),
            SecondaryButton(key: const Key('askSave'), label: 'Save as playlist', onPressed: () => saveAsPlaylist(context, ref, tracks, r.title)),
          ]),
          SizedBox(height: dp(20)),
          ...songs,
        ],
        api.AskKind.found => [
          SizedBox(height: dp(20)),
          if (tracks.isEmpty) const Note('No song matches that.') else ...songs,
        ],
        api.AskKind.playlist => [const Note('No songs came back. Try saying it another way.')],
        api.AskKind.steered || api.AskKind.answer => const <Widget>[],
      },
    ];
  }
}
