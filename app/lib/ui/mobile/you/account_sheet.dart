// ignore_for_file: use_build_context_synchronously
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/desktop/device_word.dart';
import '../../../core/bridge/bridge.dart' as api;
import '../../../diagnostics/app_log.dart';
import '../../../core/desktop/desktop.dart';
import '../../../design/design.dart';
import '../../../design/desktop/pc_kit.dart';
import '../../desktop/pc_dialogs.dart' show PcLabelled;
import 'data_parts.dart';
import 'edit_profile.dart';
import 'sync_page.dart' show refreshSync;
import 'you_backend.dart';
import 'you_common.dart';

/// The one app-log line for a confirmed sign-in: no email, no ids.
void logSignedIn() => accountLog('auth', 'signed in, sync starting');

/// Where the account code writes log lines (the app log); tests swap it for a list.
@visibleForTesting
void Function(String tag, String message) accountLog = AppLog.line;

/// What the Profile card and Sync and restore open: the sign-in panel when signed
/// out, the small account sheet when signed in. Refreshes sync state when it closes.
Future<void> showAccountSheet(BuildContext context, WidgetRef ref, {required api.AuthSession? session, bool create = false}) {
  final all = providersOf(context);
  return showSereneSheet<void>(
    context,
    builder: (_) => AccountPanel(session: session, create: create),
  ).then((_) => refreshSync(all));
}

/// Supabase's default shortest password.
const _minPassword = 6;

/// The panel content: sign-in / create / check-your-email when signed out, the
/// account view when signed in. Plain content, so the frame (sheet or dialog)
/// is chosen only by [showAccountSheet].
class AccountPanel extends StatelessWidget {
  const AccountPanel({super.key, required this.session, this.create = false});
  final api.AuthSession? session;
  final bool create;
  @override
  Widget build(BuildContext context) => session == null ? SignInSheet(create: create) : AccountSheet(session: session!);
}

/// A text field 56 real dp tall, in the same look as the other fields.
class _PanelField extends StatelessWidget {
  const _PanelField({required this.controller, required this.hint, this.obscure = false, this.keyboard, this.onChanged, this.onSubmitted});
  final TextEditingController controller;
  final String hint;
  final bool obscure;
  final TextInputType? keyboard;
  final ValueChanged<String>? onChanged;

  /// Enter, on a PC.
  final VoidCallback? onSubmitted;
  @override
  Widget build(BuildContext context) => isDesktop ? Padding(
    padding: EdgeInsets.only(bottom: px(14)),
    child: PcLabelled(hint, PcField(controller: controller, hint: '', label: hint, obscure: obscure, keyboardType: keyboard, onChanged: onChanged, onSubmitted: onSubmitted == null ? null : (_) => onSubmitted!())),
  ) : Container(
    margin: EdgeInsets.only(bottom: SereneFit.realDp(context, SereneSizes.gapGroup)),
    padding: EdgeInsets.symmetric(horizontal: SereneFit.realDp(context, SereneSizes.pillSidePad)),
    height: SereneFit.realDp(context, SereneSizes.searchField),
    decoration: BoxDecoration(color: SereneColors.field, borderRadius: SereneRadii.pill),
    alignment: Alignment.centerLeft,
    child: TextField(
      controller: controller,
      obscureText: obscure,
      keyboardType: keyboard,
      onChanged: onChanged,
      autocorrect: false,
      enableSuggestions: !obscure,
      style: SereneType.field,
      cursorColor: SereneColors.amber,
      decoration: InputDecoration(border: InputBorder.none, isCollapsed: true, hintText: hint, hintStyle: SereneType.field.copyWith(color: SereneColors.ink3)),
    ),
  );
}

enum _Mode { password, emailLink, code, checkEmail }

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
  late bool _creating = widget.create;

  /// Plain-words problem shown under the fields (validation or a core error).
  String? _error;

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
    // Closed by hand meanwhile: a pop would close the page under it.
    if (!mounted) return;
    if (ok && close) {
      nav.pop();
    } else {
      setState(() => _busy = false);
    }
  }

  void _clearError() {
    if (_error != null) setState(() => _error = null);
  }

  /// What is wrong with the typed email and password, in plain words, or null.
  String? _check() {
    if (_mail.isEmpty && _pass.text.isEmpty) return 'Type your email and a password.';
    if (_mail.isEmpty) return 'Type your email.';
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(_mail)) return "That doesn't look like an email address.";
    if (_pass.text.isEmpty) return 'Type a password.';
    if (_creating && _pass.text.length < _minPassword) return 'That password is too short. Use at least $_minPassword characters.';
    return null;
  }

  Future<void> _submit() async {
    if (_busy) return;
    final problem = _check();
    if (problem != null) return setState(() => _error = problem);
    setState(() {
      _busy = true;
      _error = null;
    });
    final nav = Navigator.of(context);
    try {
      if (_creating) {
        final r = await _b.createAccount(_mail, _pass.text);
        if (!mounted) return;
        switch (r.kind) {
          case CreateKind.signedIn:
            logSignedIn();
            showSereneMessage(context, "You're signed in.");
            nav.pop();
          case CreateKind.confirmEmailSent:
            setState(() {
              _busy = false;
              _mode = _Mode.checkEmail;
            });
          case CreateKind.failed:
            setState(() {
              _busy = false;
              _error = r.message.isEmpty ? 'Could not create the account. Try again.' : r.message;
            });
        }
      } else {
        await _b.signIn(_mail, _pass.text);
        logSignedIn();
        if (!mounted) return;
        showSereneMessage(context, "You're signed in.");
        nav.pop();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = plainError(e);
      });
    }
  }

  void _switch(bool creating) => setState(() {
    _creating = creating;
    _error = null;
    _mode = _Mode.password;
  });

  Future<void> _resend() async {
    if (_busy) return;
    setState(() => _busy = true);
    await guarded(context, () => _b.resendConfirmation(_mail), done: 'Sent again. Check your email.');
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _forgot() async {
    if (_mail.isEmpty) return showSereneMessage(context, 'Type your email first.');
    await _run(() => _b.sendPasswordReset(_mail), done: 'Check your email for a reset link.');
  }

  Future<void> _sendLink() async {
    if (_mail.isEmpty) return showSereneMessage(context, 'Type your email first.');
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
    if (code.length != 6) return showSereneMessage(context, 'Type the 6-digit code from the email.');
    await _run(() async {
      await _b.verifySignInCode(_mail, code);
      logSignedIn();
    }, close: true);
  }

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    final (title, subtitle) = switch (_mode) {
      _Mode.password => (_creating ? 'Create account' : 'Sign in', 'Keep your library on every device.'),
      _Mode.checkEmail => ('Check your email', 'We sent a link to $_mail. Open it on this $deviceWord to finish.'),
      _Mode.emailLink => ('Email link', 'We send a 6-digit code to your email.'),
      _Mode.code => ('Type your code', 'Sent to $_mail'),
    };
    return Padding(
      padding: EdgeInsets.only(bottom: inset),
      child: SheetScaffold(
        title: title,
        subtitle: subtitle,
        scrollable: true,
        child: Column(children: [
          if (_mode == _Mode.password) ...[
            _PanelField(controller: _email, hint: 'Email', keyboard: TextInputType.emailAddress, onChanged: (_) => _clearError()),
            _PanelField(controller: _pass, hint: 'Password', obscure: true, onChanged: (_) => _clearError(), onSubmitted: _submit),
            if (_creating) Padding(
              padding: EdgeInsets.only(bottom: SereneFit.realDp(context, SereneSizes.gapGroup)),
              child: Text('At least $_minPassword characters', key: const Key('passwordHint'), style: SereneType.meta.copyWith(color: SereneColors.ink3)),
            ),
            if (_error != null) Padding(
              padding: EdgeInsets.only(bottom: SereneFit.realDp(context, SereneSizes.gapGroup)),
              child: Text(_error!, key: const Key('formError'), textAlign: TextAlign.center, style: SereneType.meta.copyWith(color: SereneColors.bad)),
            ),
            PrimaryButton(label: _creating ? 'Create account' : 'Sign in', expand: true, onPressed: _submit),
            if (!_creating) ...[
              SereneTextButton('Forgot password', key: const Key('forgotPassword'), tone: TextButtonTone.ink, strong: false, onPressed: _forgot),
              SereneTextButton('Sign in with an email link', key: const Key('emailLinkSignIn'), tone: TextButtonTone.ink, strong: false, onPressed: () => setState(() => _mode = _Mode.emailLink)),
            ],
            SereneTextButton(_creating ? 'Have an account? Sign in' : 'New here? Create an account', key: const Key('switchCreate'), onPressed: () => _switch(!_creating)),
          ],
          if (_mode == _Mode.checkEmail) ...[
            if (_b.canResendConfirmation) PrimaryButton(label: 'Resend email', expand: true, onPressed: _resend),
            SereneTextButton('Back to sign in', key: const Key('backToSignIn'), tone: TextButtonTone.ink, strong: false, onPressed: () => _switch(false)),
          ],
          if (_mode == _Mode.emailLink) ...[
            _PanelField(controller: _email, hint: 'Email', keyboard: TextInputType.emailAddress, onSubmitted: _sendLink),
            PrimaryButton(label: 'Send me a code', expand: true, onPressed: _sendLink),
            SereneTextButton('Use my password instead', tone: TextButtonTone.ink, strong: false, onPressed: () => setState(() => _mode = _Mode.password)),
          ],
          if (_mode == _Mode.code) ...[
            _PanelField(controller: _code, hint: '6-digit code', keyboard: TextInputType.number, onSubmitted: _verify),
            PrimaryButton(label: 'Sign in', expand: true, onPressed: _verify),
            SereneTextButton('Send a new code', tone: TextButtonTone.ink, strong: false, onPressed: _sendLink),
          ],
        ]),
      ),
    );
  }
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
      if (mounted) showSereneMessage(context, 'Sent ${r.uploaded}, received ${r.downloaded}');
    });
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _signOut({bool everywhere = false}) async {
    if (everywhere && !await confirmSheet(context, 'Sign out everywhere?', 'Every device on this account has to sign in again.', 'Sign out')) return;
    if (!mounted) return;
    final nav = Navigator.of(context);
    final b = ref.read(youBackendProvider);
    if (await guarded(context, everywhere ? b.signOutEverywhere : b.signOut, done: everywhere ? 'Signed out on every device' : 'Signed out on this device') && mounted) nav.pop();
  }

  @override
  Widget build(BuildContext context) {
    final email = widget.session.email;
    return SheetScaffold(
      title: 'Your account',
      subtitle: email == null ? 'Signed in' : 'Signed in as $email',
      child: Column(children: [
        DataPillButton(key: const Key('editProfileRow'), label: 'Edit profile', icon: SereneIcons.edit, onTap: () {
          final nav = Navigator.of(context);
          nav.pop();
          showEditProfile(nav.context);
        }),
        SizedBox(height: SereneFit.realDp(context, SereneSizes.gapInside)),
        DataPillButton(label: _busy ? 'Syncing...' : 'Sync now', icon: SereneIcons.sync, primary: true, onTap: _syncNow),
        SizedBox(height: SereneFit.realDp(context, SereneSizes.gapInside)),
        DataPillButton(label: 'Sign out', icon: SereneIcons.logout, onTap: _signOut),
        SizedBox(height: SereneFit.realDp(context, SereneSizes.gapInside)),
        DataPillButton(key: const Key('signOutEverywhere'), label: 'Sign out everywhere', icon: SereneIcons.logout, onTap: () => _signOut(everywhere: true)),
      ]),
    );
  }
}
