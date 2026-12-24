import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' show NetworkKind;
import 'package:serene_music/core/device/device_info.dart';
import 'package:serene_music/core/state/conditions.dart';

class _Net implements Connectivity {
  List<ConnectivityResult> now = const [ConnectivityResult.none];
  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => now;
  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => const Stream.empty();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a network change Android never told of is seen at the next report', () async {
    final net = _Net();
    final said = <NetworkKind>[];
    final r = ConditionsReporter(device: SereneDevice(), connectivity: net, sink: (c) async => said.add(c.network));
    await r.start();
    net.now = const [ConnectivityResult.wifi];
    await r.report();
    r.stop();
    expect(said, [NetworkKind.none, NetworkKind.wifi]);
  });
}
