import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart';
import 'package:serene_music/ui/mobile/you/sources_page.dart';

import 'fakes.dart';
import 'mockup_c.dart';
import 'render360.dart';

void main() {
  testWidgets('render sources page with two pending sources at 360 dp', (t) async {
    StaggerIn.enabled = false;
    addTearDown(() => StaggerIn.enabled = true);
    final b = RealLikeBackendC()..pending = ['archive-org', 'serene.dlp'];
    await render360(t, 'sources-after', host(const SourcesPage(), b), height: 2000);
  });
}
