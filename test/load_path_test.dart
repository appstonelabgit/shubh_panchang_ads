import 'package:apsl_ads/apsl_ads.dart';
import 'package:apsl_ads/src/apsl_admob/apsl_admob_interstitial_ad.dart';
import 'package:apsl_ads/src/apsl_admob/apsl_admob_rewarded_ad.dart';
import 'package:apsl_ads/src/utils/ad_load_resumer.dart';
import 'package:apsl_ads/src/utils/load_retry_governor.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_gma.dart';

const _unit = 'ca-app-pub-3940256099942544/1033173712';

class _FakeAdmobAd extends Fake implements InterstitialAd {
  @override
  FullScreenContentCallback<InterstitialAd>? fullScreenContentCallback;

  @override
  OnPaidEventCallback? onPaidEvent;

  @override
  Future<void> setImmersiveMode(bool immersiveModeEnabled) async {}

  @override
  Future<void> show() async {}

  @override
  Future<void> dispose() async {}
}

class _PathRecorder extends ApslAdBase {
  _PathRecorder() : super('ca-app-pub-1/9');

  final List<AdLoadPath> paths = [];

  @override
  AdNetwork get adNetwork => AdNetwork.admob;

  @override
  AdUnitType get adUnitType => AdUnitType.interstitial;

  @override
  bool get isAdLoaded => false;

  @override
  Future<void> load() async => paths.add(AdLoadPath.intent);

  @override
  Future<void> loadFor(AdLoadPath path) async => paths.add(path);

  @override
  void show() {}

  @override
  void dispose() => clearListeners();
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late List<AdLoadRecord> records;
  late FakeGma gma;

  setUp(() {
    DisabledAdUnits.reset();
    WebViewOutage.instance.reset();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    records = [];
    ApslLoadEvents.handler = records.add;
    gma = FakeGma()..install();
  });
  tearDown(() {
    ApslLoadEvents.handler = null;
    DisabledAdUnits.reset();
  });

  List<String> requested() => [
        for (final r in records)
          if (r.stage == AdLoadStage.requested) r.path.code,
      ];

  test('every interstitial request names its path', () async {
    final ad = ApslAdmobInterstitialAd(
      _unit,
      config: const InterstitialAdConfig(loadTimeout: null),
    );
    await ad.loadFor(AdLoadPath.startup);
    expect(requested(), ['startup']);
    expect(gma.count('loadInterstitialAd'), 1);

    ad.debugSdkFailed(LoadAdError(2, 'x', 'Network error', null));
    expect(records.last.stage, AdLoadStage.failed);
    expect(records.last.path, AdLoadPath.startup);

    await ad.load();
    expect(requested(), ['startup', 'intent']);
    ad.debugSdkLoaded(_FakeAdmobAd());
    expect(records.last.stage, AdLoadStage.loaded);
    expect(records.last.path, AdLoadPath.intent);
    ad.dispose();
  });

  test('the reload after a show is after_show', () async {
    final ad = ApslAdmobInterstitialAd(
      _unit,
      config: const InterstitialAdConfig(loadTimeout: null),
    );
    final shown = _FakeAdmobAd();
    ad.debugOnLoaded(shown);
    ad.show();
    shown.fullScreenContentCallback!.onAdDismissedFullScreenContent!(shown);
    await Future<void>.delayed(Duration.zero);
    expect(requested(), ['after_show']);
    ad.dispose();
  });

  test('an expired cache reloads as expiry', () async {
    final ad = ApslAdmobInterstitialAd(
      _unit,
      config: const InterstitialAdConfig(
        loadTimeout: null,
        maxCacheAge: Duration(milliseconds: 20),
      ),
    );
    ad.debugOnLoaded(_FakeAdmobAd());
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(requested(), ['expiry']);
    ad.dispose();
  });

  test('the governor retry is retry', () async {
    final ad = ApslAdmobInterstitialAd(
      _unit,
      config: const InterstitialAdConfig(
        loadTimeout: null,
        noFillRetryDelay: Duration(milliseconds: 20),
      ),
    );
    await ad.load();
    ad.debugSdkFailed(LoadAdError(3, 'x', 'No fill', null));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(requested(), ['intent', 'retry']);
    ad.dispose();
  });

  test('resume and reconnect reloads are resume', () {
    final ad = _PathRecorder();
    AdLoadResumer(adsProvider: () => [ad])
        .didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(ad.paths, [AdLoadPath.resume]);
  });

  test('a rewarded request is intent', () async {
    final ad = ApslAdmobRewardedAd(
      'ca-app-pub-3940256099942544/5224354917',
      config: const RewardedAdConfig(loadTimeout: null),
    );
    await ad.load();
    expect(records.single.adUnitType, AdUnitType.rewarded);
    expect(records.single.path, AdLoadPath.intent);
    expect(records.single.stage, AdLoadStage.requested);
    ad.dispose();
  });

  test('a throwing handler never breaks a load', () async {
    ApslLoadEvents.handler = (_) => throw StateError('x');
    final ad = ApslAdmobInterstitialAd(
      _unit,
      config: const InterstitialAdConfig(loadTimeout: null),
    );
    await ad.load();
    expect(gma.count('loadInterstitialAd'), 1);
    ad.dispose();
  });
}
