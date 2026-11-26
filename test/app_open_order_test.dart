import 'package:apsl_ads/apsl_ads.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_gma.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('flag off: app-open loads after initialize, before interstitial',
      () async {
    final gma = FakeGma()..install();
    final done = ApslAds.instance.initialize(
      const FakeIds(),
      enableLogger: false,
      appOpenMinSessions: 0,
    );
    await Future<void>.delayed(Duration.zero);
    expect(gma.beforeInitDone, isNot(contains('loadAppOpenAd')));

    gma.completeInit();
    await done;
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(gma.count('MobileAds#initialize'), 1);
    expect(gma.count('loadAppOpenAd'), 1);
    final appOpen = gma.calls.indexOf('loadAppOpenAd');
    final inter = gma.calls.indexOf('loadInterstitialAd');
    expect(inter, greaterThan(-1));
    expect(appOpen, lessThan(inter),
        reason: 'app-open is created and loaded first: ${gma.calls}');
    expect(gma.calls.indexOf('MobileAds#initialize'), lessThan(appOpen));
  });
}
