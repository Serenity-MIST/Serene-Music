import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../diagnostics/app_version.dart';
import '../../../diagnostics/update_check.dart';
import '../../../design/design.dart';
import 'data_parts.dart';
import 'update_providers.dart';
import 'you_common.dart';

/// The version shown on Your data and About. Tests and screenshots override it.
final appVersionProvider = Provider<String>((ref) => appVersion);

/// Your data > About Serene: a page holding [AboutSection].
class AboutPage extends StatelessWidget {
  const AboutPage({super.key});
  @override
  Widget build(BuildContext context) => const DataFrame(title: 'About Serene', children: [AboutSection()]);
}

/// About content: app and core version, licence, update check and repo.
class AboutSection extends ConsumerStatefulWidget {
  const AboutSection({super.key});
  @override
  ConsumerState<AboutSection> createState() => _AboutSectionState();
}

class _AboutSectionState extends ConsumerState<AboutSection> {
  final _repo = TextEditingController();
  bool _filled = false;

  @override
  void dispose() {
    _repo.dispose();
    super.dispose();
  }

  String _status(UpdateResult? r, String repo) {
    if (r is UpdateChecking) return 'Checking...';
    if (r is UpdateAvailable) return 'Version ${r.version} is available';
    if (r is UpdateUpToDate) return 'You are up to date';
    if (r is UpdateError) return 'Could not check: ${r.message}';
    return repo.isEmpty ? 'Updates: not set up' : 'Tap to check';
  }

  @override
  Widget build(BuildContext context) {
    final saved = ref.watch(updateRepoProvider);
    if (!_filled && saved.hasValue) {
      _filled = true;
      _repo.text = saved.value!;
    }
    final repo = saved.value ?? '';
    final result = ref.watch(updateProvider);
    final core = ref.watch(coreVersionProvider);
    final notifier = ref.read(updateProvider.notifier);
    Widget info(String title, String value) => NavRow(grouped: true, title: title, trailing: Text(value, style: SereneType.meta), chevron: false);

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SettingsGroup(children: [
        NavRow(
          grouped: true,
          icon: SereneIcons.download,
          title: 'Check for updates',
          subtitle: _status(result, repo),
          chevron: false,
          onTap: result is UpdateChecking
              ? null
              : result is UpdateAvailable
                  ? () => ref.read(urlOpenerProvider)(Uri.parse(result.htmlUrl))
                  : notifier.check,
        ),
        info('App version', ref.watch(appVersionProvider)),
        info('Core version', core.value ?? (core.hasError ? 'unknown' : '...')),
        info('Licence', 'MIT'),
      ]),
      SizedBox(height: dp(24)),
      Padding(
        padding: EdgeInsets.fromLTRB(dp(44), 0, 0, dp(14)),
        child: Text('Update source on GitHub (owner/repo)', style: SereneType.meta),
      ),
      Row(children: [
        Expanded(child: FormField2(controller: _repo, hint: 'owner/repo', keyboard: TextInputType.url)),
        SizedBox(width: dp(16)),
        Padding(
          padding: EdgeInsets.only(bottom: dp(16)),
          child: RowPill('Save', onTap: () => guarded(context, () => notifier.saveRepo(_repo.text), done: 'Saved')),
        ),
      ]),
      const NoteLine('Serene only contacts GitHub when you set a source here. Leave it empty to turn update checks off.'),
    ]);
  }
}
