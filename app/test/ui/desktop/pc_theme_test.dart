// The colour of the PC app: chosen once, the same everywhere, whatever plays.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/desktop/desktop.dart';
import 'package:serene_music/design/desktop/pc_kit.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/you/settings_registry.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return ((x > y ? x : y) + 0.05) / ((x > y ? y : x) + 0.05);
}

void main() {
  setUp(() => desktopOverride = true);
  tearDown(() {
    desktopOverride = null;
    PcLook.reset();
  });

  test('every colour can be read, mixed ones and every strength too', () {
    final mixed = [for (final c in ['#000000', '#ffffff', '#0000ff', '#ffff00', '#00ff00', '#301010']) PcTheme.named(c)];
    for (final g in PcGlow.values) {
      for (final t in [...PcTheme.values, ...mixed]) {
        PcLook.glow.value = g;
        PcTheme.now.value = t;
        expect(_contrast(t.accent, PcColors.content), greaterThan(4.5), reason: '${t.name} on the page');
        expect(_contrast(SereneColors.ground, t.accent), greaterThan(4.5), reason: '${t.name} button');
        expect(_contrast(SereneColors.ink, PcTones.wash), greaterThan(4.5), reason: '${t.name} head');
      }
    }
  });

  test('a phone stays amber whatever is chosen', () {
    PcTheme.now.value = PcTheme.green;
    expect(SereneColors.on, PcTheme.green.accent);
    desktopOverride = false;
    expect(SereneColors.on, SereneColors.amber);
  });

  test('a name that is not known is the first colour', () {
    expect(PcTheme.named('teal'), PcTheme.teal);
    expect(PcTheme.named('gone'), PcTheme.purple);
    expect(PcTheme.named(null), PcTheme.purple);
    expect(allSettingEntries.singleWhere((e) => e.key == PcTheme.settingKey).choices.length, PcTheme.values.length);
  });

  test('an accent of its own, and a dark one is made light enough to read', () {
    PcLook.take(PcLook.accentKey, 'teal');
    expect(SereneColors.on, PcTheme.teal.accent);
    PcLook.take(PcLook.accentKey, '#ffcc55');
    expect(hexOf(SereneColors.on), '#ffcc55');
    PcLook.take(PcLook.accentKey, '#000080');
    expect(_contrast(SereneColors.on, PcColors.content), greaterThan(4.5));
    PcLook.take(PcLook.accentKey, '');
    expect(SereneColors.on, PcTheme.purple.accent);
  });

  test('a saved value it does not know is the first choice', () {
    for (final k in PcLook.keys) {
      PcLook.take(k, 'gone');
    }
    expect([PcTheme.now.value, PcLook.accent.value, PcLook.glow.value, PcLook.corners.value, PcLook.picture.value, PcLook.size.value, PcLook.big.value], [PcTheme.purple, null, PcGlow.strong, PcCorners.round, PcPicture.gate, PcZoom.normal, PcBig.normal]);
  });

  test('a small window is not made bigger than it has room for', () {
    PcLook.size.value = PcZoom.huge;
    expect(SereneFit.zoomIn(const Size(1920, 1080)), 1.25);
    expect(SereneFit.zoomIn(const Size(880, 1080)), closeTo(1.1, 0.001));
    expect(SereneFit.zoomIn(const Size(800, 560)), 1);
    PcLook.size.value = PcZoom.small;
    expect(SereneFit.zoomIn(const Size(800, 560)), 0.88);
  });

  testWidgets('a new colour reaches parts that never change, and keeps what they hold', (t) async {
    await t.pumpWidget(PcRepaint(builder: (_) => const MaterialApp(home: _Still())));
    final kept = t.state(find.byType(_Still));
    Color shown() => t.widget<ColoredBox>(find.byKey(const Key('still'))).color;
    expect(shown(), PcTheme.purple.accent);
    PcTheme.now.value = PcTheme.teal;
    await t.pump();
    expect(shown(), PcTheme.teal.accent);
    expect(t.state(find.byType(_Still)), same(kept));
  });
}

class _Still extends StatefulWidget {
  const _Still();
  @override
  State<_Still> createState() => _StillState();
}

class _StillState extends State<_Still> {
  @override
  Widget build(BuildContext context) => ColoredBox(key: const Key('still'), color: SereneColors.on);
}
