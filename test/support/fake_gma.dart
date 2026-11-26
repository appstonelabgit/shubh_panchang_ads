import 'dart:async';

import 'package:apsl_ads/apsl_ads.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: implementation_imports
import 'package:google_mobile_ads/src/ad_instance_manager.dart';

/// Fakes the google_mobile_ads method channel. Records every call in
/// order; `MobileAds#initialize` stays pending until [completeInit].
class FakeGma {
  static final _channel = MethodChannel(
    'plugins.flutter.io/google_mobile_ads',
    StandardMethodCodec(AdMessageCodec()),
  );

  final List<String> calls = [];
  final Completer<void> _init = Completer<void>();
  bool initDone = false;

  /// Method calls seen while initialize was still pending.
  final List<String> beforeInitDone = [];

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      calls.add(call.method);
      if (!initDone) beforeInitDone.add(call.method);
      if (call.method == 'MobileAds#initialize') {
        await _init.future;
        return InitializationStatus(const {});
      }
      return null;
    });
  }

  void completeInit() {
    initDone = true;
    _init.complete();
  }

  int count(String method) => calls.where((c) => c == method).length;
}

class FakeIds extends AdsIdManager {
  const FakeIds();

  @override
  List<AppAdIds> get appAdIds => const [
        AppAdIds(
          appId: 'ca-app-pub-3940256099942544~3347511713',
          adNetwork: AdNetwork.admob,
          appOpenId: 'ca-app-pub-3940256099942544/9257395921',
          interstitialId: 'ca-app-pub-3940256099942544/1033173712',
          rewardedId: 'ca-app-pub-3940256099942544/5224354917',
        ),
      ];
}
