import 'package:apsl_ads/apsl_ads.dart';
import 'package:apsl_ads/src/apsl_admob/apsl_admob_interstitial_ad.dart';
import 'package:apsl_ads/src/apsl_admob/apsl_admob_rewarded_ad.dart';
import 'package:apsl_ads/src/utils/load_retry_governor.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_gma.dart';

class _FakeInterstitial extends Fake implements InterstitialAd {
  int disposed = 0;

  @override
  OnPaidEventCallback? onPaidEvent;

  @override
  Future<void> dispose() async => disposed++;
}

class _FakeRewarded extends Fake implements RewardedAd {
  @override
  OnPaidEventCallback? onPaidEvent;

  @override
  Future<void> dispose() async {}
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late FakeGma gma;

  setUp(() {
    DisabledAdUnits.reset();
    WebViewOutage.instance.reset();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    gma = FakeGma()..install();
  });

  const t = Duration(milliseconds: 30);

  group('interstitial', () {
    ApslAdmobInterstitialAd make() => ApslAdmobInterstitialAd(
          'ca-app-pub-3940256099942544/1033173712',
          config: const InterstitialAdConfig(
            loadTimeout: t,
            enableAutoRetry: false,
          ),
        );

    test('a late fill after the timeout is cached, no second request',
        () async {
      final ad = make();
      final failures = <String?>[];
      ad.addOnAdFailedToLoad(
        (n, ty, d, {errorMessage, rewardType, rewardAmount}) =>
            failures.add(errorMessage),
      );
      await ad.load();
      await Future<void>.delayed(const Duration(milliseconds: 45));
      expect(failures, ['AdMob interstitial ad load timed out']);
      expect(ad.debugIsLoading, isTrue, reason: 'still listening');

      await ad.load();
      await ad.loadFor(AdLoadPath.resume);
      expect(gma.count('loadInterstitialAd'), 1,
          reason: 'no retry while the first request can land');

      ad.debugSdkLoaded(_FakeInterstitial());
      expect(ad.isAdLoaded, isTrue);
      expect(gma.count('loadInterstitialAd'), 1);
      ad.dispose();
    });

    test('given up after the grace; a late answer then is dropped', () async {
      final ad = make();
      await ad.load();
      final generation = ad.debugLoadGeneration;
      await Future<void>.delayed(t * 4);
      expect(ad.debugIsLoading, isFalse);
      final late = _FakeInterstitial();
      ad.debugSdkLoaded(late, generation: generation);
      expect(ad.isAdLoaded, isFalse);
      expect(late.disposed, 1);
      await ad.load();
      expect(gma.count('loadInterstitialAd'), 2);
      ad.dispose();
    });
  });

  group('rewarded', () {
    test('a late fill after the timeout is cached, no second request',
        () async {
      final ad = ApslAdmobRewardedAd(
        'ca-app-pub-3940256099942544/5224354917',
        config: const RewardedAdConfig(loadTimeout: t),
      );
      final failures = <String?>[];
      ad.addOnAdFailedToLoad(
        (n, ty, d, {errorMessage, rewardType, rewardAmount}) =>
            failures.add(errorMessage),
      );
      await ad.load();
      await Future<void>.delayed(const Duration(milliseconds: 45));
      expect(failures, ['Rewarded ad load timed out']);
      expect(ad.debugIsLoading, isTrue);
      await ad.load();
      expect(gma.count('loadRewardedAd'), 1);
      ad.debugSdkLoaded(_FakeRewarded());
      expect(ad.isAdLoaded, isTrue);
      ad.dispose();
    });
  });
}
