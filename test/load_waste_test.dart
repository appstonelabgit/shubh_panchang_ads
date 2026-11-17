import 'package:apsl_ads/apsl_ads.dart';
import 'package:apsl_ads/src/apsl_admob/apsl_admob_interstitial_ad.dart';
import 'package:apsl_ads/src/utils/ad_error_mapper.dart';
import 'package:apsl_ads/src/utils/ad_load_resumer.dart';
import 'package:apsl_ads/src/utils/load_retry_governor.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeAdmobAd extends Fake implements InterstitialAd {
  int disposed = 0;

  @override
  FullScreenContentCallback<InterstitialAd>? fullScreenContentCallback;

  @override
  OnPaidEventCallback? onPaidEvent;

  @override
  Future<void> setImmersiveMode(bool immersiveModeEnabled) async {}

  @override
  Future<void> show() async {}

  @override
  Future<void> dispose() async => disposed++;
}

class _Unloaded extends ApslAdBase {
  _Unloaded({required this.allowed}) : super('ca-app-pub-1/9');

  final bool allowed;
  int loads = 0;

  @override
  bool get autoLoadAllowed => allowed;

  @override
  AdNetwork get adNetwork => AdNetwork.admob;

  @override
  AdUnitType get adUnitType => AdUnitType.interstitial;

  @override
  bool get isAdLoaded => false;

  @override
  Future<void> load() async => loads++;

  @override
  void show() {}

  @override
  void dispose() => clearListeners();
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  // A malformed id fails the reload before any platform call; the failure
  // is how the test sees that a reload ran.
  const badId = 'not-a-unit';

  setUp(() {
    DisabledAdUnits.reset();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });
  tearDown(DisabledAdUnits.reset);

  Future<(ApslAdmobInterstitialAd, List<String?>)> showAndDismiss(
    Duration delay,
  ) async {
    final ad = ApslAdmobInterstitialAd(
      badId,
      config: InterstitialAdConfig(
        enableAutoRetry: false,
        reloadDelayAfterShow: delay,
      ),
    );
    final failures = <String?>[];
    ad.addOnAdFailedToLoad(
      (network, type, data, {errorMessage, rewardType, rewardAmount}) =>
          failures.add(errorMessage),
    );
    final cached = _FakeAdmobAd();
    ad.debugOnLoaded(cached);
    ad.show();
    cached.fullScreenContentCallback!.onAdDismissedFullScreenContent!(cached);
    await Future<void>.delayed(Duration.zero);
    return (ad, failures);
  }

  test('reload after show waits for reloadDelayAfterShow', () async {
    final (ad, failures) =
        await showAndDismiss(const Duration(milliseconds: 60));
    expect(failures, isEmpty, reason: 'no request right after the show');
    expect(ad.autoLoadAllowed, isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(failures, hasLength(1), reason: 'the deferred reload ran');
    expect(ad.autoLoadAllowed, isTrue);
    ad.dispose();
  });

  test('zero delay keeps the old reload-at-once behaviour', () async {
    final (ad, failures) = await showAndDismiss(Duration.zero);
    expect(failures, hasLength(1));
    ad.dispose();
  });

  test('dispose cancels a deferred reload', () async {
    final (ad, failures) =
        await showAndDismiss(const Duration(milliseconds: 40));
    ad.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(failures, isEmpty);
  });

  test('resume / reconnect reloads skip an ad that defers its reload', () {
    final waiting = _Unloaded(allowed: false);
    final ready = _Unloaded(allowed: true);
    final resumer = AdLoadResumer(adsProvider: () => [waiting, ready]);
    resumer.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(waiting.loads, 0);
    expect(ready.loads, 1);
  });

  test('in-page retries: no storm on no fill or timeout', () {
    expect(isErrorRetryable(AdErrorType.noFill), isFalse);
    expect(isErrorRetryable(AdErrorType.timeout), isFalse);
    expect(isErrorRetryable(AdErrorType.networkError), isTrue);
    expect(NativeAdConfig.defaultMaxRetries, 2);
    expect(NativeAdConfig.defaultRetryDelay, const Duration(seconds: 15));
    expect(BannerAdConfig.defaultMaxRetries, 2);
    expect(
      InterstitialAdConfig.defaultLoadTimeout,
      const Duration(seconds: 60),
    );
    expect(RewardedAdConfig.defaultLoadTimeout, const Duration(seconds: 60));
  });
}
