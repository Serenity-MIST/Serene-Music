import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/ui/mobile/browse/actions.dart';

import 'fakes.dart';

class _Data extends FakeData {
  _Data({super.lists});
  @override
  Future<void> addToPlaylist(String playlistId, List<String> trackIds) async => calls.add('add:$playlistId:$trackIds');
}

class _Opener extends ConsumerWidget {
  const _Opener();
  @override
  Widget build(BuildContext context, WidgetRef ref) => Center(
    child: TextButton(onPressed: () => showAddToPlaylist(context, ref, ['t1']), child: const Text('open')),
  );
}

void main() {
  testWidgets('a long Add to playlist list scrolls inside the dialog and its last item can be tapped', (tester) async {
    final data = _Data(lists: [for (var i = 0; i < 30; i++) fakePlaylist('p$i', 'Playlist $i')]);
    await pumpBrowse(tester, const _Opener(), data: data);
    await tester.tap(find.text('open'));
    await settle(tester);

    final card = tester.getRect(find.byKey(const Key('sereneDialogCard')));
    final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(card.height, lessThanOrEqualTo(screen.height * 0.82 + 0.5)); // capped, not cut off
    expect(find.text('Playlist 29').hitTestable(), findsNothing); // below the fold

    await tester.dragUntilVisible(find.text('Playlist 29'), find.byType(SingleChildScrollView).last, const Offset(0, -200));
    await settle(tester);
    await tester.tap(find.text('Playlist 29'));
    await settle(tester);
    expect(data.calls, contains('add:p29:[t1]'));
    expect(find.byKey(const Key('sereneDialogCard')), findsNothing);
  });
}
