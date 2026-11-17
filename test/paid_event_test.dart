import 'package:apsl_ads/apsl_ads.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final ad = BannerAd(
    adUnitId: 'unit',
    size: AdSize.banner,
    request: const AdRequest(),
    listener: const BannerAdListener(),
  );

  tearDown(() => ApslPaidEvents.handler = null);

  void fire() => ApslPaidEvents.dispatch(
        ad: ad,
        adUnitType: AdUnitType.banner,
        adNetwork: AdNetwork.admob,
        adUnitId: 'unit',
        valueMicros: 1500,
        precision: PrecisionType.estimated,
        currencyCode: 'INR',
      );

  test('no handler is a no-op', fire);

  test('handler receives the event with package context', () {
    ApslPaidEvent? got;
    ApslPaidEvents.handler = (e) => got = e;
    fire();
    expect(got, isNotNull);
    expect(got!.adUnitType, AdUnitType.banner);
    expect(got!.adUnitId, 'unit');
    expect(got!.valueMicros, 1500);
    expect(got!.currencyCode, 'INR');
    expect(got!.adSourceName, isNull);
  });

  test('a throwing handler is contained', () {
    ApslPaidEvents.handler = (_) => throw StateError('boom');
    expect(fire, returnsNormally);
  });
}
