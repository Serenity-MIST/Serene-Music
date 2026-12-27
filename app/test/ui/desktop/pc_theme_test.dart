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
    PcTheme.now.value = PcTheme.purple;
  });

  test('every colour can be read: its words on the page, dark words on its buttons', () {
    for (final t in PcTheme.values) {
      PcTheme.now.value = t;
      expect(_contrast(t.accent, PcColors.content), greaterThan(4.5), reason: '${t.label} on the page');
      expect(_contrast(SereneColors.ground, t.accent), greaterThan(4.5), reason: '${t.label} button');
      expect(_contrast(SereneColors.ink, PcTones.wash), greaterThan(4.5), reason: '${t.label} head');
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
