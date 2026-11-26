import 'package:apsl_ads/apsl_ads.dart';
import 'package:apsl_ads/src/apsl_admob/apsl_admob_interstitial_ad.dart';
import 'package:apsl_ads/src/apsl_admob/apsl_admob_rewarded_ad.dart';
import 'package:apsl_ads/src/utils/load_retry_governor.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_gma.dart';

const _unit = 'ca-app-pub-3940256099942544/1033173712';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late FakeGma gma;

  setUp(() {
    DisabledAdUnits.reset();
    WebViewOutage.instance.reset();
    LoadRetryGovernor.isOffline = () async => false;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    gma = FakeGma()..install();
  });
  tearDown(LoadRetryGovernor.resetIsOffline);

  group('governor', () {
    late DateTime now;
    LoadRetryGovernor make({bool backoff = true}) => LoadRetryGovernor(
          adUnitId: _unit,
          adNetwork: AdNetwork.admob,
          adUnitType: AdUnitType.interstitial,
          transientBackoff: backoff,
          clock: () => now,
        );

    setUp(() => now = DateTime(2026, 11, 26, 12));

    test('code 0 / network: doubling backoff blocks every load', () {
      final g = make();
      var d = g.onFailure(AdErrorType.internalError);
      expect(d.retryAfter, const Duration(seconds: 60));
      expect(g.canLoad, isFalse, reason: 'natural loads wait too');
      now = now.add(const Duration(seconds: 60));
      expect(g.canLoad, isTrue);

      d = g.onFailure(AdErrorType.networkError);
      expect(d.retryAfter, isNull, reason: 'one retry per natural load');
      expect(g.backoffUntil, now.add(const Duration(minutes: 2)));

      g.onNaturalLoad();
      now = now.add(const Duration(minutes: 2));
      d = g.onFailure(AdErrorType.internalError);
      expect(d.retryAfter, const Duration(minutes: 4));
    });

    test('the backoff stops at maxBackoff and clears on a load', () {
      final g = make();
      for (var i = 0; i < 12; i++) {
        g.onNaturalLoad();
        g.onFailure(AdErrorType.internalError);
      }
      expect(g.backoffUntil, now.add(const Duration(minutes: 15)));
      g.onLoaded();
      expect(g.backoffUntil, isNull);
      expect(g.canLoad, isTrue);
    });

    test('a backoff is not a frequency-cap block (never persisted)', () {
      final g = make();
      g.onFailure(AdErrorType.internalError);
      expect(g.blockedUntil, isNull);
    });

    test('off (rewarded): the old single retry, no block', () {
      final g = make(backoff: false);
      final d = g.onFailure(AdErrorType.internalError);
      expect(d.retryAfter, const Duration(seconds: 60));
      expect(g.canLoad, isTrue);
    });
  });

  test('a retry that finds the device offline sends no request', () async {
    LoadRetryGovernor.isOffline = () async => true;
    final records = <AdLoadRecord>[];
    ApslLoadEvents.handler = records.add;
    final ad = ApslAdmobInterstitialAd(
      _unit,
      config: const InterstitialAdConfig(
        loadTimeout: null,
        noFillRetryDelay: Duration(milliseconds: 20),
      ),
    );
    await ad.load();
    ad.debugSdkFailed(
      LoadAdError(0, 'x', 'Error while connecting to ad server', null),
    );
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(gma.count('loadInterstitialAd'), 1);
    expect(records.last.stage, AdLoadStage.deferred);
    expect(records.last.error, 'offline');
    ApslLoadEvents.handler = null;
    ad.dispose();
  });

  test('online, the retry runs after the backoff', () async {
    final ad = ApslAdmobInterstitialAd(
      _unit,
      config: const InterstitialAdConfig(
        loadTimeout: null,
        noFillRetryDelay: Duration(milliseconds: 20),
      ),
    );
    await ad.load();
    ad.debugSdkFailed(LoadAdError(0, 'x', 'Internal error.', null));
    await ad.loadFor(AdLoadPath.resume);
    expect(gma.count('loadInterstitialAd'), 1, reason: 'inside the backoff');
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(gma.count('loadInterstitialAd'), 2);
    ad.dispose();
  });

  test('a WebView outage stops interstitial and rewarded loads', () async {
    final inter = ApslAdmobInterstitialAd(
      _unit,
      config: const InterstitialAdConfig(loadTimeout: null),
    );
    final rewarded = ApslAdmobRewardedAd(
      'ca-app-pub-3940256099942544/5224354917',
      config: const RewardedAdConfig(loadTimeout: null),
    );
    await inter.load();
    inter.debugSdkFailed(
      LoadAdError(0, 'x', 'Unable to obtain a JavascriptEngine.', null),
    );
    expect(WebViewOutage.instance.isBlocked, isTrue);
    await inter.load();
    await inter.loadFor(AdLoadPath.resume);
    await rewarded.load();
    expect(gma.count('loadInterstitialAd'), 1);
    expect(gma.count('loadRewardedAd'), 0);
    inter.dispose();
    rewarded.dispose();
  });
}
