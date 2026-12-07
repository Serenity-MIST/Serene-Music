// ignore_for_file: use_build_context_synchronously
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import 'data_parts.dart';
import 'sync_page.dart' show refreshSync;
import 'you_backend.dart';
import 'you_common.dart';

/// What the Profile card and Sync and restore open: the sign-in panel when signed
/// out, the small account sheet when signed in. Refreshes sync state when it closes.
Future<void> showAccountSheet(BuildContext context, WidgetRef ref, {required api.AuthSession? session, bool create = false}) {
  return showSereneSheet<void>(
    context,
    builder: (_) => session == null ? SignInSheet(create: create) : AccountSheet(session: session),
  ).then((_) => refreshSync(ref));
}

enum _Mode { password, emailLink, code }

/// Quick sign-in panel: email and password, with "Forgot password" and "Sign in with an
/// email link" (send, then type the 6-digit code from the email). Tests use fakes.
class SignInSheet extends ConsumerStatefulWidget {
  const SignInSheet({super.key, required this.create});
  final bool create;
  @override
  ConsumerState<SignInSheet> createState() => _SignInSheetState();
}

class _SignInSheetState extends ConsumerState<SignInSheet> {
  final _email = TextEditingController();
  final _pass = TextEditingController();
  final _code = TextEditingController();
  _Mode _mode = _Mode.password;
  bool _busy = false;

  YouBackend get _b => ref.read(youBackendProvider);

  @override
  void dispose() {
    _email.dispose();
    _pass.dispose();
    _code.dispose();
    super.dispose();
  }

  String get _mail => _email.text.trim();

  Future<void> _run(Future<void> Function() job, {String? done, bool close = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final nav = Navigator.of(context);
    final ok = await guarded(context, job, done: done);
    if (ok && close) {
      nav.pop();
    } else if (mounted) {
      setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    if (_mail.isEmpty || _pass.text.isEmpty) return;
    await _run(() async {
      widget.create ? await _b.signUp(_mail, _pass.text) : await _b.signIn(_mail, _pass.text);
    }, close: true);
  }

  Future<void> _forgot() async {
    if (_mail.isEmpty) return toast(context, 'Type your email first.');
    await _run(() => _b.sendPasswordReset(_mail), done: 'Check your email for a reset link.');
  }

  Future<void> _sendLink() async {
    if (_mail.isEmpty) return toast(context, 'Type your email first.');
    if (_busy) return;
    setState(() => _busy = true);
    final ok = await guarded(context, () => _b.sendSignInLink(_mail), done: 'Code sent. Check your email.');
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) _mode = _Mode.code;
    });
  }

  Future<void> _verify() async {
    final code = _code.text.trim();
    if (code.length != 6) return toast(context, 'Type the 6-digit code from the email.');
    await _run(() async {
      await _b.verifySignInCode(_mail, code);
    }, close: true);
  }

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    final (title, subtitle) = switch (_mode) {
      _Mode.password => (widget.create ? 'Create account' : 'Sign in', 'Keep your library on every device.'),
      _Mode.emailLink => ('Email link', 'We send a 6-digit code to your email.'),
      _Mode.code => ('Type your code', 'Sent to $_mail'),
    };
    return Padding(
      padding: EdgeInsets.only(bottom: inset),
      child: SheetScaffold(
        title: title,
        subtitle: subtitle,
        child: Column(children: [
          if (_mode == _Mode.password) ...[
            FormField2(controller: _email, hint: 'Email', keyboard: TextInputType.emailAddress),
            FormField2(controller: _pass, hint: 'Password', obscure: true),
            PrimaryButton(label: widget.create ? 'Create account' : 'Sign in', expand: true, onPressed: _submit),
            if (!widget.create) ...[
              _TextLink('Forgot password', key: const Key('forgotPassword'), onTap: _forgot),
              _TextLink('Sign in with an email link', key: const Key('emailLinkSignIn'), onTap: () => setState(() => _mode = _Mode.emailLink)),
            ],
          ],
          if (_mode == _Mode.emailLink) ...[
            FormField2(controller: _email, hint: 'Email', keyboard: TextInputType.emailAddress),
            PrimaryButton(label: 'Send me a code', expand: true, onPressed: _sendLink),
            _TextLink('Use my password instead', onTap: () => setState(() => _mode = _Mode.password)),
          ],
          if (_mode == _Mode.code) ...[
            FormField2(controller: _code, hint: '6-digit code', keyboard: TextInputType.number),
            PrimaryButton(label: 'Sign in', expand: true, onPressed: _verify),
            _TextLink('Send a new code', onTap: _sendLink),
          ],
        ]),
      ),
    );
  }
}

/// A quiet text action under a button, with a finger-sized tap area.
class _TextLink extends StatelessWidget {
  const _TextLink(this.label, {super.key, required this.onTap});
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => PressDip(
    onTap: onTap,
    child: SizedBox(
      height: dp(144),
      width: double.infinity,
      child: Center(child: Text(label, style: SereneType.meta.copyWith(color: SereneColors.ink2, decoration: TextDecoration.underline, decorationColor: SereneColors.ink2))),
    ),
  );
}

/// The small account sheet: who is signed in, Sync now, Sign out.
class AccountSheet extends ConsumerStatefulWidget {
  const AccountSheet({super.key, required this.session});
  final api.AuthSession session;
  @override
  ConsumerState<AccountSheet> createState() => _AccountSheetState();
}

class _AccountSheetState extends ConsumerState<AccountSheet> {
  bool _busy = false;

  Future<void> _syncNow() async {
    if (_busy) return;
    setState(() => _busy = true);
    await guarded(context, () async {
      final r = await ref.read(youBackendProvider).syncNow();
      if (mounted) toast(context, 'Sent ${r.uploaded}, received ${r.downloaded}');
    });
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _signOut() async {
    final nav = Navigator.of(context);
    if (await guarded(context, ref.read(youBackendProvider).signOut, done: 'Signed out')) nav.pop();
  }

  @override
  Widget build(BuildContext context) {
    final email = widget.session.email;
    return SheetScaffold(
      title: 'Your account',
      subtitle: email == null ? 'Signed in' : 'Signed in as $email',
      child: Column(children: [
        DataPillButton(label: _busy ? 'Syncing...' : 'Sync now', icon: SereneIcons.sync, primary: true, onTap: _syncNow),
        SizedBox(height: dp(20)),
        DataPillButton(label: 'Sign out', icon: SereneIcons.logout, onTap: _signOut),
      ]),
    );
  }
}
