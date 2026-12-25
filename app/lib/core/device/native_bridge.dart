/// The channel to Android that also works with no screen open (a car or the
/// night job started Serene). The Android side is NativeBridge.kt.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:home_widget/home_widget.dart';

class SereneNative {
  const SereneNative();

  static const channel = MethodChannel('music.serene/native');

  /// The phone's music volume was changed. Filled by the one handler of
  /// [channel] (nightly.dart).
  static final volumeKeys = StreamController<void>.broadcast();

  static bool get onAndroid => Platform.isAndroid;

  /// Calls Android. When Serene was started without its screen nobody has set
  /// the Android side up yet: this pokes a small receiver that does, and asks
  /// again (a few times, under two seconds).
  Future<T?> call<T>(String method, [Object? args]) async {
    for (var i = 0; ; i++) {
      try {
        return await channel.invokeMethod<T>(method, args);
      } on MissingPluginException {
        if (!onAndroid || i >= 5) rethrow;
        await HomeWidget.updateWidget(qualifiedAndroidName: 'music.serene.serene_music.NativeBridgeStarter');
        await Future<void>.delayed(Duration(milliseconds: 100 * (i + 1)));
      }
    }
  }
}
