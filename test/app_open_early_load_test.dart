import 'package:apsl_ads/apsl_ads.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_gma.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('flag on: app-open load starts before initialize completes', () async {
    final gma = FakeGma()..install();
    var initResolved = false;
    final done = ApslAds.instance
        .initialize(
          const FakeIds(),
          enableLogger: false,
          appOpenMinSessions: 0,
          loadAppOpenBeforeAdapters: true,
        )
        .then((_) => initResolved = true);
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(initResolved, isFalse);
    expect(gma.beforeInitDone, contains('loadAppOpenAd'),
        reason: 'load must not wait for the adapters: ${gma.calls}');
    expect(gma.beforeInitDone, isNot(contains('loadInterstitialAd')),
        reason: 'only app-open goes early');
    expect(gma.beforeInitDone.indexOf('MobileAds#initialize'),
        lessThan(gma.beforeInitDone.indexOf('loadAppOpenAd')),
        reason: 'initialize is called first, just not awaited');

    gma.completeInit();
    await done;
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(gma.count('MobileAds#initialize'), 1);
    expect(gma.count('loadAppOpenAd'), 1);
    expect(ApslAds.instance.debugAdCount(AdUnitType.appOpen), 1,
        reason: 'the later _initAdmob must not add a second manager');
    expect(gma.calls, contains('loadInterstitialAd'));
  });
}
