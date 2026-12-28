import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/desktop/desktop.dart';
import '../../../core/desktop/pc_app_icon.dart';
import '../../../core/device/app_icons.dart';
import '../../../core/themes/theme_link.dart';
import '../../../core/themes/theme_now.dart';
import '../../../core/themes/theme_package.dart';
import '../../../core/themes/theme_shop.dart';
import '../../../design/desktop/pc_kit.dart';
import '../../../design/design.dart';
import '../../../design/theme/effects.dart';
import '../../../design/theme/skin.dart';
import '../../../design/theme/theme_art.dart';
import 'data_parts.dart' show confirmSheet;
import 'playback_page.dart';
import 'you_common.dart';

final themeShopProvider = FutureProvider<ThemeShop>((ref) => ThemeShop.open());
final keptThemesProvider = FutureProvider.autoDispose<List<KeptTheme>>((ref) async => (await ref.watch(themeShopProvider.future)).all());

/// Themes from GitHub: which one is on, what the user wants from it, and adding more.
class ThemesPage extends ConsumerStatefulWidget {
  const ThemesPage({super.key});
  @override
  ConsumerState<ThemesPage> createState() => _ThemesPageState();
}

class _ThemesPageState extends ConsumerState<ThemesPage> {
  final _link = TextEditingController();
  List<ThemeOffer> _offers = const [];
  final _newer = <String, ThemeOffer>{};

  /// What is being fetched, and how far it is (null while that is not known).
  String? _busy;
  double? _part;
  String? _said;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _work(String name, Future<void> Function(ThemeShop shop) job) async {
    if (_busy != null) return;
    setState(() {
      _busy = name;
      _part = null;
      _said = null;
    });
    String? said;
    try {
      await job(await ref.read(themeShopProvider.future));
    } on ThemeProblem catch (e) {
      said = e.words;
    } catch (e) {
      said = plainError(e);
    }
    if (mounted) {
      setState(() {
        _busy = null;
        _said = said;
      });
    }
  }

  void _look() => _work('look', (shop) async {
    setState(() => _offers = const []);
    final found = await shop.look(ThemeLink.read(_link.text));
    if (mounted) setState(() => _offers = found);
  });

  void _add(ThemeOffer o) => _work(ThemeShop.keyOf(o.link, o.package), (shop) async {
    final t = await shop.add(o, progress: (p) {
      if (mounted) setState(() => _part = p);
    });
    if (!mounted) return;
    ref.invalidate(keptThemesProvider);
    setState(() {
      _offers = [for (final x in _offers) if (x != o) x];
      _newer.remove(t.key);
    });
    await _wear(shop, ThemeNow.instance.choice.value.to(key: t.key), kept: t);
  });

  Future<void> _wear(ThemeShop shop, ThemeChoice to, {KeptTheme? kept, ThemeCue? cue = ThemeCue.theme}) async {
    final was = ThemeNow.instance.choice.value.key;
    final on = await ThemeNow.instance.wear(to, shop, kept: kept);
    await shop.choose(on);
    if (cue != null) ThemeEffects.instance.cue(cue);
    if (isDesktop && was != on.key) unawaited(PcAppIcon.wear(ThemeNow.instance.theme.value));
  }

  void _choose(ThemeChoice to, {KeptTheme? kept, ThemeCue? cue = ThemeCue.theme}) {
    SereneHaptics.toggle();
    _work('wear', (shop) => _wear(shop, to, kept: kept, cue: cue));
  }

  Future<void> _remove(KeptTheme t) async {
    if (!await confirmSheet(context, 'Remove ${t.package.name}?', 'You can add it again from its link.', 'Remove')) return;
    if (!mounted) return;
    await _work('remove', (shop) async {
      if (ThemeNow.instance.choice.value.key == t.key) await _wear(shop, ThemeNow.instance.choice.value.none, cue: null);
      await shop.remove(t);
      if (mounted) ref.invalidate(keptThemesProvider);
    });
  }

  void _check(KeptTheme t) => _work('check', (shop) async {
    final n = await shop.newer(t);
    if (!mounted) return;
    if (n == null) return showSereneMessage(context, '${t.package.name} is up to date.');
    setState(() => _newer[t.key] = n);
  });

  @override
  Widget build(BuildContext context) {
    final kept = ref.watch(keptThemesProvider);
    return ListenableBuilder(
      listenable: Listenable.merge([ThemeNow.instance.choice, ThemeNow.instance.theme]),
      builder: (context, _) {
        final now = ThemeNow.instance, choice = now.choice.value, on = now.theme.value;
        final list = kept.value ?? const <KeptTheme>[];
        return MkPage(
          title: 'Themes',
          children: [
            const MkLabel('Your look', bold: true),
            MkGroup(children: [
              _Row(key: const Key('theme:own'), title: 'Serene', subtitle: "The app's own look.", on: on == null, picture: const SereneLogo(size: 40, semanticLabel: null, own: true), onTap: on == null ? () {} : () => _choose(choice.none)),
              for (final t in list)
                _Row(
                  key: Key('theme:${t.key}'),
                  title: t.package.name,
                  subtitle: [if (t.package.author.isNotEmpty) 'By ${t.package.author}', 'version ${t.package.version}'].join(', '),
                  on: on?.key == t.key,
                  picture: t.package.icon == null ? _Dots(t.package) : ThemePicture(t.file(t.package.icon!), width: 40, height: 40),
                  onTap: on?.key == t.key ? () {} : () => _choose(choice.to(key: t.key), kept: t),
                ),
            ]),
            if (kept.hasError) const MkSubtitle('The saved themes could not be read.', top: 14),
            if (on != null) ..._wanted(on, choice),
            const MkLabel('Add a theme', bold: true),
            _adder(context),
            for (final o in _offers) Padding(padding: EdgeInsets.only(top: SereneFit.realDp(context, SereneSizes.gapGroup)), child: _offer(o, list)),
            SizedBox(height: SereneFit.realDp(context, SereneSizes.gapGroup)),
            const MkSubtitle('A theme is pictures, colours, letters and animations. Animations its maker wrote run in a locked box that can only draw: it cannot use the internet or see your files, your music or your account.'),
          ],
        );
      },
    );
  }

  List<Widget> _wanted(KeptTheme t, ThemeChoice choice) {
    final p = t.package, side = ThemeNow.instance.side!;
    return [
      if (p.bothSides) ...[
        const MkLabel('Light or dark', bold: true),
        MkChoiceCard(
          title: side.name,
          control: SereneSegmented<ThemeDaylight>(
            segments: [for (final d in ThemeDaylight.values) SereneSegment(d, d == ThemeDaylight.device ? 'Device' : d.label)],
            selected: choice.daylight,
            onChanged: (d) => _choose(choice.to(daylight: d), kept: t, cue: ThemeCue.mode),
          ),
        ),
      ],
      const MkLabel('What you want from it', bold: true),
      MkGroup(children: [
        for (final part in ThemePart.values)
          if (_offered(part, p) && (part.under == null || !choice.off.contains(part.under)))
            MkToggle(
              key: Key('part:${part.name}'),
              title: part.label,
              subtitle: part.about,
              value: !choice.off.contains(part),
              onChanged: (v) => _choose(choice.to(off: v ? choice.off.difference({part}) : {...choice.off, part}), kept: t, cue: null),
            ),
      ]),
      if (!choice.off.contains(ThemePart.effects) && _moves(t.package, choice).isNotEmpty) ...[
        const MkLabel('Size of each effect', bold: true),
        Padding(
          padding: EdgeInsets.fromLTRB(isDesktop ? 0 : SereneFit.realDp(context, SereneSizes.gapGroup), 0, 0, px(6)),
          child: const MkSubtitle('Choose one and it plays, so you can see how large it is.'),
        ),
        MkGroup(children: [
          for (final m in _moves(t.package, choice))
            _SizeRow(key: Key('size:${m.name}'), move: m, size: choice.sizeOf(m), onChanged: (s) => _resize(choice.sized(m, s), m)),
        ]),
      ],
      SizedBox(height: SereneFit.realDp(context, SereneSizes.gapGroup)),
      MkGroup(children: [
        // On a PC the icon comes with the theme; Android may take it off the home screen.
        if (PcAppIcon.madeFor(t) case final String icon when !isDesktop && (ref.watch(appIconProvider).value ?? icon) != icon)
          MkItem(key: const Key('themeIcon'), title: 'Use its app icon too', subtitle: 'You may have to put the icon back on your home screen.', onTap: () => _work('icon', (_) async {
            await ref.read(appIconsProvider).choose(icon);
            ref.invalidate(appIconProvider);
          })),
        if (_newer[t.key] case final ThemeOffer n)
          MkItem(title: 'Update to version ${n.package.version}', subtitle: _busy == t.key ? _progress : 'From ${n.link.page}', onTap: () => _add(n), trailing: SereneIcon(SereneIcons.download, size: SereneFit.realDp(context, SereneSizes.chevron), color: SereneColors.on))
        else if (t.link != null)
          MkItem(key: const Key('themeCheck'), title: 'Look for an update', subtitle: _busy == 'check' ? 'Looking…' : 'From ${t.link!.page}', onTap: () => _check(t)),
        MkItem(key: const Key('themeRemove'), title: 'Remove ${p.name}', onTap: () => _remove(t)),
      ]),
      ...switch (_newer[t.key]) {
        final ThemeOffer n => _news(n.package.since(p.version)),
        null => _news(p.changes.take(3)),
      },
    ];
  }

  /// The pictures stay as they are, so nothing is read again; the effect plays once to show it.
  Future<void> _resize(ThemeChoice to, ThemeMove m) async {
    SereneHaptics.toggle();
    ThemeNow.instance.choice.value = to;
    ThemeEffects.instance.cue(m.cues.first);
    try {
      await (await ref.read(themeShopProvider.future)).choose(to);
    } catch (e) {
      if (mounted) showSereneMessage(context, 'Could not save that. It is back to how it was when Serene opens again.');
    }
  }

  /// What this theme answers and the switches above leave on.
  static List<ThemeMove> _moves(ThemePackage p, ThemeChoice choice) => [
    for (final m in ThemeMove.values)
      if ((m != ThemeMove.move || isDesktop) && m.cues.any((c) => !choice.off.contains(ThemePart.of(c)) && [?p.dark, ?p.light].any((s) => s.effects.containsKey(c.name)))) m,
  ];

  static List<Widget> _news(Iterable<ThemeChange> changes) => [
    if (changes.isNotEmpty) const MkLabel("What's new", bold: true),
    for (final c in changes) Padding(padding: const EdgeInsets.only(bottom: 10), child: MkSubtitle('Version ${c.version}\n${c.text}')),
  ];

  /// A switch for something this theme does not have would do nothing.
  static bool _offered(ThemePart part, ThemePackage p) {
    bool any(bool Function(ThemeSide s) has) => [?p.dark, ?p.light].any(has);
    bool cue(ThemePart x) => any((s) => ThemeCue.values.any((c) => ThemePart.of(c) == x && s.effects.containsKey(c.name)));
    return switch (part) {
      ThemePart.effects => p.code != null || any((s) => s.effects.isNotEmpty),
      ThemePart.taps || ThemePart.actions || ThemePart.trails || ThemePart.wide => cue(part),
      ThemePart.code => p.code != null,
      ThemePart.opening => any((s) => s.launch != null),
      ThemePart.ring || ThemePart.ringTurns => any((s) => s.art.containsKey(ThemeArt.ring)),
      ThemePart.pictures => any((s) => s.scene != null || s.art.containsKey(ThemeArt.panel)),
      ThemePart.letters => p.fonts.isNotEmpty,
    };
  }

  String get _progress => _part == null ? 'Starting…' : 'Getting it, ${(_part! * 100).round()}%';

  Widget _adder(BuildContext context) {
    double r(double v) => SereneFit.realDp(context, v);
    final looking = _busy == 'look';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (isDesktop)
        PcField(key: const Key('themeLink'), controller: _link, hint: 'github.com/name/themes', label: 'Link to the theme', onSubmitted: (_) => _look())
      else
        FormField2(key: const Key('themeLink'), controller: _link, hint: 'Paste a GitHub link', keyboard: TextInputType.url),
      if (isDesktop) SizedBox(height: px(10)),
      Align(
        alignment: Alignment.centerLeft,
        child: PrimaryButton(key: const Key('themeLook'), label: looking ? 'Looking…' : 'Show me', onPressed: _busy == null ? _look : null),
      ),
      if (_said != null)
        Padding(padding: EdgeInsets.only(top: r(SereneSizes.gapInside)), child: Semantics(liveRegion: true, child: Text(_said!, key: const Key('themeSaid'), style: (isDesktop ? PcType.row : SereneType.meta).copyWith(color: SereneColors.ink)))),
    ]);
  }

  Widget _offer(ThemeOffer o, List<KeptTheme> kept) {
    final key = ThemeShop.keyOf(o.link, o.package), have = kept.where((k) => k.key == key).firstOrNull;
    final same = have?.package.version == o.package.version;
    return ThemeOfferCard(
      package: o.package,
      news: have == null || same ? const [] : o.package.since(have.package.version),
      from: o.link.page,
      action: _busy == key ? _progress : have == null ? 'Add' : same ? 'Add again' : 'Update',
      onTap: _busy == null ? () => _add(o) : null,
    );
  }
}

/// One effect and how large it is.
class _SizeRow extends StatelessWidget {
  const _SizeRow({super.key, required this.move, required this.size, required this.onChanged});
  final ThemeMove move;
  final ThemeSize size;
  final ValueChanged<ThemeSize> onChanged;

  @override
  Widget build(BuildContext context) {
    final control = SereneSegmented<ThemeSize>(segments: [for (final s in ThemeSize.values) SereneSegment(s, isDesktop ? s.label : s.short)], selected: size, onChanged: onChanged);
    if (isDesktop) return MkItem(title: move.label, trailing: SizedBox(width: px(180), child: control));
    final pad = SereneFit.realDp(context, SereneSizes.gapGroup);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      MkItem(title: move.label),
      Padding(padding: EdgeInsets.fromLTRB(pad, 0, pad, pad), child: control),
    ]);
  }
}

/// A theme before it is added, already in its own colours.
class ThemeOfferCard extends StatelessWidget {
  const ThemeOfferCard({super.key, required this.package, this.news = const [], required this.from, required this.action, required this.onTap});
  final ThemePackage package;

  /// What an update brings.
  final List<ThemeChange> news;
  final String from, action;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    double r(double v) => isDesktop ? px(v) : SereneFit.realDp(context, v);
    final sides = [?package.dark, ?package.light], s = sides.first.skin;
    final small = (isDesktop ? PcType.meta : SereneType.meta);
    return Container(
      padding: EdgeInsets.all(r(18)),
      decoration: BoxDecoration(color: s.panel, borderRadius: isDesktop ? PcRadius.panel : SereneRadii.group, border: Border.all(color: s.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(package.name, style: (isDesktop ? PcType.section : SereneType.section).copyWith(color: s.ink)),
        Text([if (package.author.isNotEmpty) 'By ${package.author}', from].join(', '), style: small.copyWith(color: s.ink2)),
        if (package.about.isNotEmpty) Padding(padding: EdgeInsets.only(top: r(8)), child: Text(package.about, style: small.copyWith(color: s.ink))),
        if (package.code != null) Padding(padding: EdgeInsets.only(top: r(8)), child: Text('Has animations of its own. They run in a locked box that can only draw.', style: small.copyWith(color: s.ink2))),
        for (final c in news) Padding(padding: EdgeInsets.only(top: r(8)), child: Text('New in ${c.version}: ${c.text}', style: small.copyWith(color: s.ink))),
        SizedBox(height: r(14)),
        Row(children: [
          for (final x in sides)
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(right: x == sides.last ? 0 : r(10)),
                child: Container(
                  padding: EdgeInsets.all(r(12)),
                  decoration: BoxDecoration(color: x.skin.card, borderRadius: BorderRadius.circular(r(14)), border: Border.all(color: x.skin.line)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(x.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: small.copyWith(color: x.skin.ink)),
                    SizedBox(height: r(8)),
                    _Colours(x.skin, r(18)),
                  ]),
                ),
              ),
            ),
        ]),
        SizedBox(height: r(14)),
        SerenePressable(
          onTap: onTap,
          color: s.on,
          pressedColor: s.gold,
          shape: const StadiumBorder(),
          padding: EdgeInsets.symmetric(horizontal: r(20), vertical: r(12)),
          semanticLabel: '$action ${package.name}',
          child: ExcludeSemantics(child: Text(action, style: (isDesktop ? PcType.rowStrong : SereneType.row).copyWith(color: s.onInk))),
        ),
      ]),
    );
  }
}

class _Colours extends StatelessWidget {
  const _Colours(this.s, this.size);
  final Skin s;
  final double size;
  @override
  Widget build(BuildContext context) => Row(children: [
    for (final c in [s.bg, s.wash, s.on, s.gold, s.ink])
      Container(width: size, height: size, margin: EdgeInsets.only(right: size * 0.3), decoration: BoxDecoration(shape: BoxShape.circle, color: c, border: Border.all(color: s.line))),
  ]);
}

/// A theme with no picture of its own shows two of its colours.
class _Dots extends StatelessWidget {
  const _Dots(this.p);
  final ThemePackage p;
  @override
  Widget build(BuildContext context) {
    final s = (p.dark ?? p.light)!.skin;
    return DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: [s.wash, s.on])), child: const SizedBox.square(dimension: 40));
  }
}

class _Row extends StatelessWidget {
  const _Row({super.key, required this.title, required this.subtitle, required this.on, required this.picture, required this.onTap});
  final String title, subtitle;
  final bool on;
  final Widget picture;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    double r(double v) => isDesktop ? px(v) : SereneFit.realDp(context, v);
    return Row(children: [
      Padding(
        padding: EdgeInsets.only(left: r(16)),
        child: SizedBox.square(dimension: r(40), child: FittedBox(child: ClipRRect(borderRadius: BorderRadius.circular(10), child: ExcludeSemantics(child: picture)))),
      ),
      Expanded(
        child: MkItem(
          title: title,
          subtitle: subtitle,
          selected: on,
          onTap: onTap,
          trailing: SizedBox.square(
            dimension: r(24),
            child: on
                ? DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, color: SereneColors.on), child: Center(child: SereneIcon(SereneIcons.checkBold, size: r(14), color: SereneColors.onInk)))
                : DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: SereneColors.ink3, width: 2))),
          ),
        ),
      ),
    ]);
  }
}
