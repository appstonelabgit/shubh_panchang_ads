import 'package:apsl_ads/apsl_ads.dart';
import 'package:apsl_ads/src/utils/banner_request_extras.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const base = AdRequest(nonPersonalizedAds: true, keywords: ['panchang']);

  group('adRequestWithExtras', () {
    test('no extras returns the base request itself', () {
      expect(identical(adRequestWithExtras(base, null), base), isTrue);
      expect(identical(adRequestWithExtras(base, const {}), base), isTrue);
    });

    test('extras are merged and the rest of the request is kept', () {
      final r = adRequestWithExtras(
        const AdRequest(nonPersonalizedAds: true, extras: {'a': '1'}),
        const {'collapsible': 'bottom'},
      );
      expect(r.extras, {'a': '1', 'collapsible': 'bottom'});
      expect(r.nonPersonalizedAds, isTrue);
    });
  });

  group('BannerRequestExtras', () {
    test('first request only by default', () {
      final e = BannerRequestExtras(const {'collapsible': 'bottom'});
      expect(e.next(base).extras, {'collapsible': 'bottom'});
      expect(identical(e.next(base), base), isTrue);
      expect(identical(e.next(base), base), isTrue);
    });

    test('every request when firstRequestOnly is false', () {
      final e = BannerRequestExtras(const {'k': 'v'}, firstRequestOnly: false);
      expect(e.next(base).extras, {'k': 'v'});
      expect(e.next(base).extras, {'k': 'v'});
    });

    test('null extras leave every request unchanged', () {
      final e = BannerRequestExtras(null);
      expect(identical(e.next(base), base), isTrue);
    });
  });

  group('ApslAdmobBannerAd', () {
    test('default sends the shared request unchanged', () {
      final ad = ApslAdmobBannerAd('ca-app-pub-1/2', adRequest: base);
      expect(identical(ad.nextRequestForTest(), base), isTrue);
    });

    test('collapsible extras only on the first request', () {
      final ad = ApslAdmobBannerAd(
        'ca-app-pub-1/2',
        adRequest: base,
        extras: const {'collapsible': 'bottom'},
      );
      final first = ad.nextRequestForTest();
      expect(first.extras, {'collapsible': 'bottom'});
      expect(first.nonPersonalizedAds, isTrue);
      expect(ad.nextRequestForTest().extras, isNull);
    });
  });
}
