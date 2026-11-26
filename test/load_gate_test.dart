import 'package:apsl_ads/apsl_ads.dart';
import 'package:apsl_ads/src/apsl_admob/apsl_admob_interstitial_ad.dart';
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

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late FakeGma gma;
  late List<AdLoadRecord> records;
  LoadGateDecision decision = LoadGateDecision.now;

  setUp(() {
    DisabledAdUnits.reset();
    WebViewOutage.instance.reset();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    gma = FakeGma()..install();
    records = [];
    ApslLoadEvents.handler = records.add;
    decision = LoadGateDecision.now;
    FullScreenLoadGates.interstitial = () => decision;
  });
  tearDown(() {
    FullScreenLoadGates.interstitial = null;
    ApslLoadEvents.handler = null;
  });

  ApslAdmobInterstitialAd make({Duration lead = const Duration(minutes: 1)}) =>
      ApslAdmobInterstitialAd(
        _unit,
        config: InterstitialAdConfig(loadTimeout: null, loadLead: lead),
      );

  int requests() => gma.count('loadInterstitialAd');

  test('no gate: background loads run as before', () async {
    FullScreenLoadGates.interstitial = null;
    final ad = make();
    await ad.loadFor(AdLoadPath.startup);
    expect(requests(), 1);
    ad.dispose();
  });

  test('parked: no startup, resume or expiry request until reconsidered',
      () async {
    decision = const LoadGateDecision.parked('cap');
    final ad = make();
    await ad.loadFor(AdLoadPath.startup);
    await ad.loadFor(AdLoadPath.resume);
    expect(requests(), 0);
    expect(ad.debugIsParked, isTrue);
    expect(records.map((r) => r.stage), everyElement(AdLoadStage.deferred));
    expect(records.first.error, 'cap');

    ad.reconsiderLoad();
    await Future<void>.delayed(Duration.zero);
    expect(requests(), 0, reason: 'the gate still says no');

    decision = LoadGateDecision.now;
    ad.reconsiderLoad();
    await Future<void>.delayed(Duration.zero);
    expect(requests(), 1);
    expect(records.last.path, AdLoadPath.resume);
    expect(ad.debugIsParked, isFalse);
    ad.dispose();
  });

  test('an expired ad is not replaced while parked', () async {
    final ad = ApslAdmobInterstitialAd(
      _unit,
      config: const InterstitialAdConfig(
        loadTimeout: null,
        maxCacheAge: Duration(milliseconds: 20),
      ),
    );
    ad.debugOnLoaded(_FakeAdmobAd());
    decision = const LoadGateDecision.parked('premium');
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(ad.isAdLoaded, isFalse);
    expect(requests(), 0);
    ad.dispose();
  });

  test('a cooldown defers the load to its last stretch', () async {
    decision = LoadGateDecision.after(
      const Duration(milliseconds: 80),
      'cooldown',
    );
    final ad = make(lead: const Duration(milliseconds: 30));
    await ad.loadFor(AdLoadPath.resume);
    expect(requests(), 0);
    expect(ad.debugHasGateTimer, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(requests(), 0, reason: 'still well before the gate opens');
    decision = LoadGateDecision.after(
      const Duration(milliseconds: 20),
      'cooldown',
    );
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(requests(), 1, reason: 'loads within the lead');
    ad.dispose();
  });

  test('inside the lead it loads at once', () async {
    decision = LoadGateDecision.after(const Duration(seconds: 30), 'cooldown');
    final ad = make();
    await ad.loadFor(AdLoadPath.startup);
    expect(requests(), 1);
    ad.dispose();
  });

  test('the host asking (intent) is never gated', () async {
    decision = const LoadGateDecision.parked('cap');
    final ad = make();
    await ad.load();
    expect(requests(), 1);
    ad.dispose();
  });

  test('the reload after a show is gated too', () async {
    final ad = make();
    final shown = _FakeAdmobAd();
    ad.debugOnLoaded(shown);
    ad.show();
    decision = const LoadGateDecision.parked('cap');
    shown.fullScreenContentCallback!.onAdDismissedFullScreenContent!(shown);
    await Future<void>.delayed(Duration.zero);
    expect(requests(), 0);
    expect(ad.debugIsParked, isTrue);
    ad.dispose();
  });

  test('a retry is gated', () async {
    final ad = ApslAdmobInterstitialAd(
      _unit,
      config: const InterstitialAdConfig(
        loadTimeout: null,
        noFillRetryDelay: Duration(milliseconds: 20),
      ),
    );
    await ad.loadFor(AdLoadPath.startup);
    decision = const LoadGateDecision.parked('cap');
    ad.debugSdkFailed(LoadAdError(3, 'x', 'No fill', null));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(requests(), 1);
    ad.dispose();
  });

  test('a throwing gate counts as no gate', () async {
    FullScreenLoadGates.interstitial = () => throw StateError('x');
    final ad = make();
    await ad.loadFor(AdLoadPath.startup);
    expect(requests(), 1);
    ad.dispose();
  });

  test('ApslAds.reconsiderInterstitialLoads reaches registered units',
      () async {
    decision = const LoadGateDecision.parked('screen');
    final ad = make();
    ApslAds.instance.debugRegister(ad);
    await ad.loadFor(AdLoadPath.startup);
    decision = LoadGateDecision.now;
    ApslAds.instance.reconsiderInterstitialLoads();
    await Future<void>.delayed(Duration.zero);
    expect(requests(), 1);
    ad.dispose();
  });
}
