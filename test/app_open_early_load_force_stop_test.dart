import 'package:apsl_ads/apsl_ads.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_gma.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() => forceStopToLoadAds = false);

  test('flag on + forceStopToLoadAds: no early app-open load', () async {
    forceStopToLoadAds = true;
    final gma = FakeGma()..install();
    final done = ApslAds.instance.initialize(
      const FakeIds(),
      enableLogger: false,
      appOpenMinSessions: 0,
      loadAppOpenBeforeAdapters: true,
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(gma.beforeInitDone, isNot(contains('loadAppOpenAd')));

    gma.completeInit();
    await done;
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(gma.count('MobileAds#initialize'), 1);
    expect(gma.count('loadAppOpenAd'), 0);
    expect(ApslAds.instance.debugAdCount(AdUnitType.appOpen), 0);
  });
}
