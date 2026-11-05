import 'package:apsl_ads/apsl_ads.dart';
import 'package:apsl_ads/src/apsl_admob/apsl_admob_native_ad.dart';
import 'package:apsl_ads/src/utils/ad_error_mapper.dart';
import 'package:apsl_ads/src/utils/load_retry_governor.dart';
import 'package:flutter_test/flutter_test.dart';

const String _jsEngine =
    'LoadAdError(code: 0, domain: com.google.android.gms.ads, '
    'message: Unable to obtain a JavascriptEngine., responseInfo: null)';

void main() {
  late DateTime now;
  final outage = WebViewOutage.instance;

  setUp(() {
    outage.reset();
    DisabledAdUnits.reset();
    now = DateTime(2026, 11, 5, 10);
    outage.clock = () => now;
  });
  tearDown(() {
    outage.reset();
    DisabledAdUnits.reset();
  });

  group('classification', () {
    test('JavascriptEngine and WebView texts are WebView failures', () {
      expect(isWebViewFailureMessage(_jsEngine), isTrue);
      expect(isWebViewFailureMessage('Unable to create WebView'), isTrue);
      expect(isWebViewFailureMessage('No fill.'), isFalse);
      expect(isWebViewFailureMessage(null), isFalse);
      // Our own refusal is not a new failure.
      expect(isWebViewFailureMessage(kWebViewBlockedReason), isFalse);
    });

    test(
      'code 0 JavascriptEngine maps to webViewUnavailable, not internal',
      () {
        final error = LoadAdError(
          0,
          'com.google.android.gms.ads',
          'Unable to obtain a JavascriptEngine.',
          null,
        );
        expect(mapLoadAdError(error), AdErrorType.webViewUnavailable);
        expect(isErrorRetryable(AdErrorType.webViewUnavailable), isFalse);
        // Plain code 0 is still an internal error.
        expect(
          mapLoadAdError(LoadAdError(0, 'x', 'Internal error.', null)),
          AdErrorType.internalError,
        );
      },
    );
  });

  group('backoff ladder', () {
    test('60 s, then 5 min, then given up for the session', () {
      final reports = <WebViewOutageReport>[];
      outage.onChange = reports.add;

      expect(outage.canLoad, isTrue);
      expect(outage.onLoadFailed(_jsEngine), isTrue);
      expect(outage.canLoad, isFalse);
      expect(outage.retryAt, now.add(const Duration(seconds: 60)));

      now = now.add(const Duration(seconds: 59));
      expect(outage.canLoad, isFalse);
      now = now.add(const Duration(seconds: 1));
      expect(outage.canLoad, isTrue);

      expect(outage.onLoadFailed(_jsEngine), isTrue);
      expect(outage.retryAt, now.add(const Duration(minutes: 5)));
      now = now.add(const Duration(minutes: 5));
      expect(outage.canLoad, isTrue);

      expect(outage.onLoadFailed(_jsEngine), isTrue);
      expect(outage.gaveUp, isTrue);
      now = now.add(const Duration(days: 1));
      expect(outage.canLoad, isFalse);

      expect(reports.map((r) => r.stage), [
        WebViewOutageStage.coolingDown,
        WebViewOutageStage.coolingDown,
        WebViewOutageStage.gaveUp,
      ]);
      expect(reports.where((r) => r.firstOfSession).length, 1);
      expect(reports.first.firstOfSession, isTrue);
    });

    test('failures that land while blocked count once (no storm)', () {
      outage.onLoadFailed(_jsEngine); // banner
      expect(outage.onLoadFailed(_jsEngine), isFalse); // native, same burst
      expect(outage.onLoadFailed(_jsEngine), isFalse); // interstitial
      expect(outage.failures, 1);
    });

    test('other failures never start an outage', () {
      expect(outage.onLoadFailed('No fill.'), isFalse);
      expect(outage.onLoadFailed(kWebViewBlockedReason), isFalse);
      expect(outage.failures, 0);
      expect(outage.canLoad, isTrue);
    });

    test('a successful load clears the outage', () {
      final reports = <WebViewOutageReport>[];
      outage.onChange = reports.add;
      outage.onLoadFailed(_jsEngine);
      now = now.add(const Duration(minutes: 1));
      outage.onLoaded();
      expect(outage.failures, 0);
      expect(outage.canLoad, isTrue);
      expect(reports.last.stage, WebViewOutageStage.recovered);
      // A later outage starts at the bottom of the ladder again.
      outage.onLoadFailed(_jsEngine);
      expect(outage.retryAt, now.add(const Duration(seconds: 60)));
    });

    test('reinitialises the SDK once, on the first reopen', () async {
      var reinits = 0;
      outage.reinitialize = () async => reinits++;
      expect(outage.canLoad, isTrue);
      expect(reinits, 0, reason: 'no outage yet');
      outage.onLoadFailed(_jsEngine);
      now = now.add(const Duration(minutes: 1));
      expect(outage.canLoad, isTrue);
      expect(outage.canLoad, isTrue);
      outage.onLoadFailed(_jsEngine);
      now = now.add(const Duration(minutes: 5));
      expect(outage.canLoad, isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(reinits, 1);
    });

    test('a throwing listener or reinit never breaks loading', () async {
      outage.onChange = (_) => throw StateError('host bug');
      outage.reinitialize = () async => throw StateError('sdk');
      expect(() => outage.onLoadFailed(_jsEngine), returnsNormally);
      now = now.add(const Duration(minutes: 1));
      expect(outage.canLoad, isTrue);
      await Future<void>.delayed(Duration.zero);
    });
  });

  group('collapse and gating', () {
    test(
      'a native slot answers at once while blocked, without the SDK',
      () async {
        outage.onLoadFailed(_jsEngine);
        final ad = ApslAdmobNativeAd('ca-app-pub-1/2');
        final failures = <String?>[];
        var ready = 0;
        ad.addOnAdFailedToLoad(
          (network, type, data, {errorMessage, rewardType, rewardAmount}) =>
              failures.add(errorMessage),
        );
        ad.addOnNativeAdReadyForSetState(
          (network, type, data, {errorMessage, rewardType, rewardAmount}) =>
              ready++,
        );
        await ad.load();
        expect(failures, [kWebViewBlockedReason]);
        expect(ready, 1);
        expect(outage.failures, 1, reason: 'own refusal is not counted');
      },
    );

    test('a banner slot answers at once while blocked', () async {
      outage.onLoadFailed(_jsEngine);
      for (final ad in <ApslAdBase>[
        ApslAdmobBannerAd('ca-app-pub-1/3'),
        ApslGamBannerAd('/1/banner'),
      ]) {
        final failures = <String?>[];
        var ready = 0;
        ad.addOnAdFailedToLoad(
          (network, type, data, {errorMessage, rewardType, rewardAmount}) =>
              failures.add(errorMessage),
        );
        ad.addOnBannerAdReadyForSetState(
          (network, type, data, {errorMessage, rewardType, rewardAmount}) =>
              ready++,
        );
        await ad.load();
        expect(failures, [kWebViewBlockedReason]);
        expect(ready, 1);
      }
    });

    test('full-screen governors refuse while blocked and reopen after', () {
      final governor = LoadRetryGovernor(
        adUnitId: 'ca-app-pub-1/4',
        adNetwork: AdNetwork.admob,
        adUnitType: AdUnitType.interstitial,
        clock: () => now,
      );
      expect(governor.canLoad, isTrue);
      outage.onLoadFailed(_jsEngine);
      expect(governor.canLoad, isFalse);
      expect(
        governor.onFailure(AdErrorType.webViewUnavailable).retryAfter,
        isNull,
        reason: 'no per-unit retry timer on a WebView failure',
      );
      now = now.add(const Duration(minutes: 1));
      expect(governor.canLoad, isTrue);
    });
  });
}
