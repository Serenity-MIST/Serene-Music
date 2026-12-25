import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/desktop/device_word.dart';
import '../../../design/design.dart';
import 'you_backend.dart';
import 'data_parts.dart';
import 'you_common.dart';
import 'you_providers.dart';

/// Passphrase for plugin secrets (API keys): set up, unlock, lock, change.
/// Nothing typed here is kept anywhere except the core.
class PassphrasePage extends ConsumerStatefulWidget {
  const PassphrasePage({super.key});
  @override
  ConsumerState<PassphrasePage> createState() => _PassphrasePageState();
}

class _PassphrasePageState extends ConsumerState<PassphrasePage> {
  final _a = TextEditingController();
  final _b = TextEditingController();
  bool _changing = false;

  @override
  void dispose() {
    _a.dispose();
    _b.dispose();
    super.dispose();
  }

  /// Taken when the page opens: the page may be closed before a job ends.
  late final ProviderContainer _all = providersOf(context);

  void _done() {
    _all.invalidate(secretsStateProvider);
    if (!mounted) return;
    _a.clear();
    _b.clear();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(secretsStateProvider);
    _all;
    final backend = ref.read(youBackendProvider);
    return DataFrame(
      title: 'Passphrase',
      subtitle: 'One passphrase for all your keys: AI and plugins. It never leaves your devices.',
      children: [
        asyncBody<(bool, bool)>(state, (s) {
          final (setUp, unlocked) = s;
          if (!setUp) {
            return Column(children: [
              FormField2(controller: _a, hint: 'New passphrase (8+ characters)', obscure: true),
              FormField2(controller: _b, hint: 'Repeat it', obscure: true),
              PrimaryButton(
                label: 'Set passphrase',
                expand: true,
                onPressed: () async {
                  if (_a.text.length < 8) return showSereneMessage(context, 'Use at least 8 characters');
                  if (_a.text != _b.text) return showSereneMessage(context, 'The two do not match');
                  if (await guarded(context, () => backend.setUpSecrets(_a.text), done: 'Passphrase set')) _done();
                },
              ),
              const NoteLine('You type it once: this $deviceWord stays unlocked until you $tapWord Lock now. If you forget it, your saved keys cannot be recovered. You would add them again.'),
            ]);
          }
          if (!unlocked) {
            return Column(children: [
              FormField2(controller: _a, hint: 'Passphrase', obscure: true),
              PrimaryButton(
                label: 'Unlock',
                expand: true,
                onPressed: () async {
                  if (await guarded(context, () => backend.unlockSecrets(_a.text), done: 'Unlocked')) _done();
                },
              ),
              const NoteLine('This $deviceWord then stays unlocked until you $tapWord Lock now.'),
            ]);
          }
          if (_changing) {
            return Column(children: [
              FormField2(controller: _a, hint: 'Current passphrase', obscure: true),
              FormField2(controller: _b, hint: 'New passphrase (8+ characters)', obscure: true),
              PrimaryButton(
                label: 'Change passphrase',
                expand: true,
                onPressed: () async {
                  if (_b.text.length < 8) return showSereneMessage(context, 'Use at least 8 characters');
                  if (await guarded(context, () => backend.changePassphrase(_a.text, _b.text), done: 'Passphrase changed')) {
                    _done();
                    if (mounted) setState(() => _changing = false);
                  }
                },
              ),
              SizedBox(height: SereneFit.realDp(context, SereneSizes.gapGroup)),
              SecondaryButton(label: 'Cancel', expand: true, onPressed: () => setState(() => _changing = false)),
            ]);
          }
          return SettingsGroup(children: [
            NavRow(grouped: true, chevron: false, icon: SereneIcons.lock, title: 'Unlocked', subtitle: 'Stays unlocked on this $deviceWord until you $tapWord Lock now'),
            NavRow(
              grouped: true,
              chevron: false,
              icon: SereneIcons.lock,
              title: 'Lock now',
              onTap: () async {
                await guarded(context, backend.lockSecrets, done: 'Locked');
                _done();
              },
            ),
            NavRow(grouped: true, icon: SereneIcons.edit, title: 'Change passphrase', onTap: () => setState(() => _changing = true)),
          ]);
        }, onRetry: () => ref.invalidate(secretsStateProvider)),
      ],
    );
  }
}
