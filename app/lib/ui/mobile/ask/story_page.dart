/// Your music story: the last 7 days or this year, told from the real numbers.
/// With no AI key the core tells it plainly from the same numbers.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import '../moments/common.dart';
import '../you/you_common.dart' show plainError;
import 'ai_backend.dart';

class StoryPage extends ConsumerStatefulWidget {
  const StoryPage({super.key});
  @override
  ConsumerState<StoryPage> createState() => _StoryPageState();
}

class _StoryPageState extends ConsumerState<StoryPage> {
  bool _year = false;
  int _turn = 0;
  api.AskResult? _story;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool allowPaid = false}) async {
    final turn = ++_turn;
    setState(() {
      _story = null;
      _error = null;
    });
    try {
      final r = await ref.read(aiBackendProvider).musicStory(year: _year ? DateTime.now().year : null, allowPaid: allowPaid);
      if (mounted && turn == _turn) setState(() => _story = r);
    } catch (e) {
      if (mounted && turn == _turn) setState(() => _error = plainError(e));
    }
  }

  void _pick(bool year) {
    if (_year == year) return;
    _year = year;
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = _story;
    // ignore: sort_child_properties_last, the story comes before its songs
    return MomentPage(title: 'Music story', children: [
      Chips(children: [
        SereneChip(key: const Key('storyWeek'), label: 'Last 7 days', selected: !_year, onTap: () => _pick(false)),
        SereneChip(key: const Key('storyYear'), label: 'This year', selected: _year, onTap: () => _pick(true)),
      ]),
      if (_error != null)
        ErrorState(title: 'No story yet', message: _error!, onRetry: _load)
      else if (s == null)
        const Column(children: [SkeletonRow(), SkeletonRow(opacity: 0.75)])
      else if (s.kind == api.AskKind.needsPaidOk) ...[
        Note(s.message, top: 30),
        PrimaryButton(key: const Key('storyUsePaid'), label: 'Use the key that can cost money', expand: true, onPressed: () => _load(allowPaid: true)),
      ] else ...[
        Heading(s.title),
        Text(s.message, style: SereneType.row),
        if (s.answeredBy.isNotEmpty) Note('Written by ${s.answeredBy} from your real numbers'),
      ],
    ], result: [
      if (s != null && s.tracks.isNotEmpty && s.kind != api.AskKind.needsPaidOk && _error == null) ...[
        const Heading('Your top songs'),
        for (var i = 0; i < s.tracks.length; i++)
          ReasonRow(track: s.tracks[i], onTap: () => playSet(context, ref, s.tracks, contextId: 'moment:story', title: s.title, start: i)),
      ],
    ]);
  }
}
