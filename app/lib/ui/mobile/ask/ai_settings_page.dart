/// Settings > AI: up to three of your own keys, tried from the top. A key is
/// typed once, handed to the core and dropped: it is never shown again, logged
/// or kept here.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/desktop/device_word.dart';
import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import '../../../design/desktop/pc_kit.dart';
import '../moments/common.dart';
import '../you/data_parts.dart' show confirmSheet;
import '../you/passphrase_page.dart';
import '../you/you_common.dart';
import '../you/you_providers.dart' show secretsStateProvider;
import 'ai_backend.dart';

const maxAiKeys = 3;

String providerName(api.AiProvider p) => switch (p) {
  api.AiProvider.gemini => 'Gemini',
  api.AiProvider.openAi => 'ChatGPT',
  api.AiProvider.claude => 'Claude',
  api.AiProvider.other => 'Other',
};

/// Who receives what is sent with a key of this kind.
String companyFor(api.AiProvider p, String address) => switch (p) {
  api.AiProvider.gemini => 'Google',
  api.AiProvider.openAi => 'OpenAI',
  api.AiProvider.claude => 'Anthropic',
  api.AiProvider.other => Uri.tryParse(address.trim())?.host.isNotEmpty == true ? Uri.parse(address.trim()).host : 'the service at that address',
};

bool paidByDefault(api.AiProvider p) => p == api.AiProvider.openAi || p == api.AiProvider.claude;

/// Reads the keys again, also after an answer that came once the card or page
/// that asked was gone (its own `ref` can't be used by then).
VoidCallback _reloadKeys(BuildContext context) {
  final container = ProviderScope.containerOf(context, listen: false);
  return () => container.invalidate(aiKeysProvider);
}

/// True once the passphrase is set up and unlocked; else sends the person to the
/// passphrase page and checks again when they come back.
Future<bool> ensurePassphrase(BuildContext context, WidgetRef ref) async {
  Future<bool> ready() async {
    ref.invalidate(secretsStateProvider);
    final (setUp, unlocked) = await ref.read(secretsStateProvider.future);
    return setUp && unlocked;
  }

  final keepAlive = ref.listenManual(secretsStateProvider, (_, _) {});
  try {
    if (await ready()) return true;
    if (!context.mounted) return false;
    await pushYou<void>(context, const PassphrasePage());
    if (!context.mounted) return false;
    return await ready();
  } finally {
    keepAlive.close();
  }
}

class AiSettingsPage extends ConsumerWidget {
  const AiSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final keys = ref.watch(aiKeysProvider);
    final list = keys.value ?? const <api.AiKeyInfo>[];
    final head = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Note('Add your own key to use Ask Serene, lyric explanations and your music story. Serene tries the keys from the top.', top: 0),
      const Note(
        'What you type, the songs you played lately, and lyrics or listening totals when you ask about them, are sent to the company whose key is used. '
        "Google's free plan may use what is sent to improve its products.",
      ),
      SizedBox(height: pageGap(24)),
      if (list.any((k) => k.locked)) const _UnlockCard(),
    ]);
    final foot = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (keys.hasError && !keys.hasValue)
        ErrorState(title: 'Could not load your keys', message: plainError(keys.error!), onRetry: () => ref.invalidate(aiKeysProvider))
      else if (!keys.hasValue)
        const SkeletonRow()
      else if (list.length < maxAiKeys)
        PrimaryButton(
          key: const Key('addAiKey'),
          label: 'Add a key',
          expand: true,
          onPressed: () => showSereneSheet<void>(context, builder: (_) => const AddKeySheet()),
        )
      else
        const Note('You have three keys. Delete one to add another.'),
      if (list.length > 1) const Note('Hold the handle and drag to change the order.'),
      const Note("Keys saved to your account are encrypted with one passphrase, the same for all of them. A forgotten passphrase can't be recovered; you would add the keys again."),
    ]);
    return SereneScaffold(
      tint: SereneColors.ground,
      body: Column(children: [
        SizedBox(height: dp(30)),
        PageHeader(title: 'AI', onBack: () => Navigator.of(context).maybePop()),
        Expanded(
          child: ReorderableListView.builder(
            padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(12), SereneSpace.gutter, dp(120) + MediaQuery.paddingOf(context).bottom),
            buildDefaultDragHandles: false,
            header: head,
            footer: foot,
            itemCount: list.length,
            proxyDecorator: (child, _, _) => Material(type: MaterialType.transparency, child: child),
            onReorderItem: (from, to) async {
              final reload = _reloadKeys(context);
              final ids = [for (final k in list) k.id];
              ids.insert(to, ids.removeAt(from));
              await guarded(context, () => ref.read(aiBackendProvider).reorder(ids));
              reload();
            },
            itemBuilder: (context, i) => Padding(
              key: ValueKey(list[i].id),
              padding: EdgeInsets.only(bottom: dp(24)),
              child: _KeyCard(info: list[i], index: i, draggable: list.length > 1),
            ),
          ),
        ),
      ]),
    );
  }
}

/// Shown while the account's keys are locked: one passphrase opens all of them.
class _UnlockCard extends ConsumerWidget {
  const _UnlockCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Container(
    margin: EdgeInsets.only(bottom: dp(24)),
    padding: EdgeInsets.all(dp(40)),
    decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.group),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Your keys are locked', style: SereneType.row),
      Text('One passphrase opens all of them. They stay open on this $deviceWord until you $tapWord Lock now.', style: SereneType.meta),
      SizedBox(height: pageGap(20)),
      SecondaryButton(
        key: const Key('unlockKeys'),
        small: true,
        label: 'Unlock your keys',
        color: SereneColors.surface2,
        onPressed: () async {
          final reload = _reloadKeys(context);
          await ensurePassphrase(context, ref);
          reload();
        },
      ),
    ]),
  );
}

class _KeyCard extends ConsumerWidget {
  const _KeyCard({required this.info, required this.index, required this.draggable});
  final api.AiKeyInfo info;
  final int index;
  final bool draggable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final k = info;
    final used = k.dailyLimit > 0 ? 'Used ${k.usedToday} of ${k.dailyLimit} today' : 'Used ${k.usedToday} today';
    return Container(
      padding: EdgeInsets.all(dp(40)),
      decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.group),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('${k.label} · ${k.hint}', style: SereneType.row)),
          if (draggable)
            ReorderableDragStartListener(
              index: index,
              child: Semantics(
                label: 'Drag to reorder',
                child: SizedBox.square(
                  dimension: SereneFit.minTapOf(context),
                  child: const Center(child: Icon(Icons.drag_handle_rounded, color: SereneColors.ink2)),
                ),
              ),
            ),
        ]),
        Text('${k.model} · ${k.online ? 'Saved to your account, encrypted' : 'Only on this phone'}${k.locked ? ' · Locked' : ''}', style: SereneType.meta),
        Text('$used${k.paid ? ' · can cost money' : ''}', style: SereneType.meta),
        SizedBox(height: pageGap(20)),
        Chips(children: [
          if (!k.locked)
            SecondaryButton(
              key: Key('test:${k.id}'),
              small: true,
              label: 'Test',
              color: SereneColors.surface2,
              onPressed: () async {
                final ai = ref.read(aiBackendProvider);
                final reload = _reloadKeys(context);
                try {
                  final line = await ai.testKey(k.id);
                  if (context.mounted) showSereneMessage(context, line);
                } catch (e) {
                  if (context.mounted) showSereneMessage(context, plainError(e));
                }
                reload();
              },
            ),
          SecondaryButton(
            key: Key('edit:${k.id}'),
            small: true,
            label: 'Edit',
            color: SereneColors.surface2,
            onPressed: () => showSereneSheet<void>(context, builder: (_) => _EditKeySheet(info: k)),
          ),
        ]),
      ]),
    );
  }
}

class _EditKeySheet extends ConsumerStatefulWidget {
  const _EditKeySheet({required this.info});
  final api.AiKeyInfo info;
  @override
  ConsumerState<_EditKeySheet> createState() => _EditKeySheetState();
}

class _EditKeySheetState extends ConsumerState<_EditKeySheet> {
  late bool _paid = widget.info.paid;
  late final _limit = TextEditingController(text: widget.info.dailyLimit > 0 ? '${widget.info.dailyLimit}' : '');

  @override
  void dispose() {
    _limit.dispose();
    super.dispose();
  }

  Future<void> _close(Future<void> Function() job) async {
    final reload = _reloadKeys(context);
    final ok = await guarded(context, job);
    reload();
    if (ok && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final k = widget.info;
    final ai = ref.read(aiBackendProvider);
    return SheetScaffold(
      title: '${k.label} · ${k.hint}',
      scrollable: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SettingsGroup(children: [ToggleRow(title: 'This key can cost money', subtitle: 'Serene asks before using it', value: _paid, onChanged: (v) => setState(() => _paid = v))]),
        const Note('Most requests a day (empty for no limit)', top: 24),
        _LimitField(_limit),
        PrimaryButton(
          key: const Key('saveKeyEdit'),
          label: 'Save',
          expand: true,
          onPressed: () => _close(() => ai.updateKey(k.id, paid: _paid, dailyLimit: int.tryParse(_limit.text) ?? 0)),
        ),
        SizedBox(height: pageGap(24)),
        SecondaryButton(
          key: const Key('moveKey'),
          label: k.online ? 'Remove from my account' : 'Save to my account',
          expand: true,
          onPressed: () async {
            if (!k.online && !await ensurePassphrase(context, ref)) return;
            if (!mounted) return;
            await _close(() => ai.setOnline(k.id, !k.online));
          },
        ),
        if (k.online) const Note('It stays on this $deviceWord.'),
        SizedBox(height: pageGap(16)),
        SecondaryButton(
          key: const Key('deleteKey'),
          label: 'Delete',
          expand: true,
          outlined: true,
          onPressed: () async {
            if (!await confirmSheet(context, 'Delete this key?', 'It is removed from this $deviceWord and from your account.', 'Delete')) return;
            if (!mounted) return;
            await _close(() => ai.removeKey(k.id));
          },
        ),
      ]),
    );
  }
}

class _LimitField extends StatelessWidget {
  const _LimitField(this.controller);
  final TextEditingController controller;
  @override
  Widget build(BuildContext context) => FormField2(key: const Key('dailyLimit'), controller: controller, hint: 'No limit', keyboard: TextInputType.number);
}

class AddKeySheet extends ConsumerStatefulWidget {
  const AddKeySheet({super.key});
  @override
  ConsumerState<AddKeySheet> createState() => _AddKeySheetState();
}

class _AddKeySheetState extends ConsumerState<AddKeySheet> {
  final _key = TextEditingController();
  final _url = TextEditingController();
  final _model = TextEditingController();
  final _limit = TextEditingController();
  api.AiProvider _provider = api.AiProvider.gemini;
  bool? _paidChosen;
  bool _online = false;
  bool _busy = false;
  String? _problem;

  bool get _paid => _paidChosen ?? paidByDefault(_provider);

  @override
  void dispose() {
    _key.clear();
    _key.dispose();
    _url.dispose();
    _model.dispose();
    _limit.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text != null && text.isNotEmpty && mounted) _key.text = text;
  }

  Future<void> _save() async {
    final secret = _key.text.trim();
    final url = _url.text.trim();
    String? problem;
    if (secret.isEmpty) problem = 'Paste your key first.';
    if (problem == null && _provider == api.AiProvider.other) {
      final u = Uri.tryParse(url);
      if (u == null || u.scheme != 'https' || u.host.isEmpty) problem = 'The web address must start with https://';
    }
    setState(() => _problem = problem);
    if (problem != null) return;
    if (_online && !await ensurePassphrase(context, ref)) {
      if (mounted) setState(() => _problem = 'Set or type your passphrase to save it to your account.');
      return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    final ai = ref.read(aiBackendProvider);
    // An error must never carry the key back to the screen.
    String clean(Object e) => plainError(e).replaceAll(secret, 'the key');
    final reload = _reloadKeys(context);
    final api.AiKeyInfo added;
    try {
      added = await ai.addKey(api.NewAiKey(
        provider: _provider,
        key: secret,
        model: _model.text.trim().isEmpty ? null : _model.text.trim(),
        baseUrl: _provider == api.AiProvider.other ? url : null,
        paid: _paid,
        dailyLimit: int.tryParse(_limit.text) ?? 0,
        online: _online,
      ));
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _problem = clean(e);
        });
      }
      return;
    }
    reload();
    if (mounted) _key.clear();
    String line;
    try {
      line = await ai.testKey(added.id);
    } catch (e) {
      line = 'Saved, but the test failed: ${clean(e)}';
    }
    reload();
    if (!mounted) return;
    showSereneMessage(context, line);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final company = companyFor(_provider, _url.text);
    return SheetScaffold(
      title: 'Add a key',
      scrollable: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Chips(children: [
          for (final p in api.AiProvider.values)
            SereneChip(key: Key('provider:${p.name}'), label: providerName(p), selected: _provider == p, onTap: () => setState(() => _provider = p)),
        ]),
        SizedBox(height: pageGap(24)),
        Row(children: [
          Expanded(child: FormField2(key: const Key('keyField'), controller: _key, hint: 'Your key', obscure: true)),
          SizedBox(width: dp(16)),
          SereneTextButton('Paste', onPressed: _paste),
        ]),
        if (_provider == api.AiProvider.other)
          FormField2(key: const Key('urlField'), controller: _url, hint: 'Web address (https://)', keyboard: TextInputType.url, onChanged: (_) => setState(() {})),
        FormField2(key: const Key('modelField'), controller: _model, hint: 'Model (optional)'),
        SettingsGroup(children: [
          ToggleRow(title: 'This key can cost money', subtitle: 'Serene asks before using it', value: _paid, onChanged: (v) => setState(() => _paidChosen = v)),
        ]),
        const Note('Most requests a day (empty for no limit)', top: 24),
        _LimitField(_limit),
        const Note('Where to keep it', top: 12),
        Chips(children: [
          SereneChip(key: const Key('keepPhone'), label: 'Only on this $deviceWord', selected: !_online, onTap: () => setState(() => _online = false)),
          SereneChip(key: const Key('keepAccount'), label: 'Saved to my account, encrypted', selected: _online, onTap: () => setState(() => _online = true)),
        ]),
        Note(
          'What you ask, the songs you played lately, and lyrics when you ask about them, are sent to $company.'
          '${_provider == api.AiProvider.gemini ? " Google's free plan may use it to improve its products." : ''}'
          "${_online ? " It is encrypted with your passphrase, the same one for all your keys. A forgotten passphrase can't be recovered." : ''}",
          top: 20,
        ),
        if (_problem != null) Text(_problem!, key: const Key('keyProblem'), style: SereneType.meta.copyWith(color: SereneColors.bad)),
        SizedBox(height: pageGap(20)),
        PrimaryButton(key: const Key('saveKey'), label: _busy ? 'Testing…' : 'Save and test', expand: true, onPressed: _busy ? null : _save),
      ]),
    );
  }
}
