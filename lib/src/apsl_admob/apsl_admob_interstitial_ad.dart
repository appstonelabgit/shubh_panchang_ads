import 'dart:async';

import 'package:apsl_ads/src/apsl_ad_base.dart';
import 'package:apsl_ads/src/config/interstitial_ad_config.dart';
import 'package:apsl_ads/src/enums/ad_error_type.dart';
import 'package:apsl_ads/src/enums/ad_network.dart';
import 'package:apsl_ads/src/enums/ad_unit_type.dart';
import 'package:apsl_ads/src/utils/ad_error_mapper.dart';
import 'package:apsl_ads/src/utils/ad_load_path.dart';
import 'package:apsl_ads/src/utils/load_gate.dart';
import 'package:apsl_ads/src/utils/load_retry_governor.dart';
import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

/// AdMob interstitial ads.
///
/// Keeps at most one cached ad. It reloads once right after a show (the
/// next one is then ready well inside the app's cooldown) and otherwise only
/// when asked; failures go through [LoadRetryGovernor] instead of a backoff
/// loop. A cached ad older than [InterstitialAdConfig.maxCacheAge] is
/// dropped. Stale callbacks from a superseded load are ignored via a
/// generation token.
class ApslAdmobInterstitialAd extends ApslAdBase {
  final AdRequest _adRequest;
  final InterstitialAdConfig _config;

  /// Set after a show when [InterstitialAdConfig.reloadDelayAfterShow] defers
  /// the next load; background reloads wait for it.
  DateTime? _autoLoadNotBefore;
  Timer? _deferredReloadTimer;

  @override
  bool get autoLoadAllowed {
    final t = _autoLoadNotBefore;
    return t == null || !DateTime.now().isBefore(t);
  }

  final LoadRetryGovernor _governor;

  InterstitialAd? _interstitialAd;
  DateTime? _loadedAt;
  bool _isLoading = false;
  bool _isShowing = false;
  Timer? _retryTimer;
  Timer? _loadTimeoutTimer;
  Timer? _expiryTimer;

  /// Wakes a load the host's gate deferred to just before an ad could show.
  Timer? _gateTimer;

  /// The path of a load the gate parked, replayed by [reconsiderLoad].
  AdLoadPath? _parkedPath;

  /// Monotonically increasing token used to identify the current in-flight
  /// load. Stale callbacks from a previous load (e.g. one that was already
  /// timed out) check this and bail out instead of clobbering newer state.
  int _loadGeneration = 0;

  /// Why the request in flight (or the last one) was made.
  AdLoadPath _path = AdLoadPath.intent;

  ApslAdmobInterstitialAd(
    super.adUnitId, {
    AdRequest? adRequest,
    InterstitialAdConfig? config,
  })  : _adRequest = adRequest ?? const AdRequest(),
        _config = config ?? const InterstitialAdConfig(),
        _governor = LoadRetryGovernor(
          adUnitId: adUnitId,
          adNetwork: AdNetwork.admob,
          adUnitType: AdUnitType.interstitial,
          capCooldown: (config ?? const InterstitialAdConfig()).capCooldown,
          noFillRetryDelay:
              (config ?? const InterstitialAdConfig()).noFillRetryDelay,
          transientBackoff: true,
        );

  @override
  AdNetwork get adNetwork => AdNetwork.admob;

  @override
  AdUnitType get adUnitType => AdUnitType.interstitial;

  @override
  DateTime? get loadBlockedUntil => _governor.blockedUntil;

  @override
  void blockLoadsUntil(DateTime until) => _governor.blockUntil(until);

  @override
  bool get isAdLoaded => _interstitialAd != null && !_isStale;

  bool get _isStale {
    final loadedAt = _loadedAt;
    return loadedAt != null &&
        DateTime.now().difference(loadedAt) > _config.maxCacheAge;
  }

  @override
  void dispose() {
    _isLoading = false;
    _isShowing = false;
    _retryTimer?.cancel();
    _retryTimer = null;
    _loadTimeoutTimer?.cancel();
    _loadTimeoutTimer = null;
    _expiryTimer?.cancel();
    _expiryTimer = null;
    _deferredReloadTimer?.cancel();
    _deferredReloadTimer = null;
    _gateTimer?.cancel();
    _gateTimer = null;
    _parkedPath = null;
    _loadGeneration++; // invalidate any in-flight callbacks
    _dropCached();
    clearListeners();
  }

  void _dropCached() {
    _expiryTimer?.cancel();
    _expiryTimer = null;
    _interstitialAd?.dispose();
    _interstitialAd = null;
    _loadedAt = null;
  }

  /// A load the app asked for. Our own retry goes through [_load] with
  /// [AdLoadPath.retry], so it can't reset the retry budget.
  @override
  Future<void> load() => _load(AdLoadPath.intent);

  @override
  Future<void> loadFor(AdLoadPath path) => _load(path);

  Future<void> _load(AdLoadPath path) async {
    final bool isRetry = path == AdLoadPath.retry;
    if (_isStale) _dropCached();
    if (isAdLoaded || _isLoading) return;

    final String? malformed = _governor.validateFormat();
    if (malformed != null) {
      fireAdFailedToLoad(null, malformed);
      return;
    }
    if (path != AdLoadPath.intent && !_gateAllows(path)) return;
    if (!_governor.canLoad) return;
    if (!isRetry) _governor.onNaturalLoad();

    _isLoading = true;
    _loadTimeoutTimer?.cancel();
    _retryTimer?.cancel();

    final generation = ++_loadGeneration;
    _path = path;
    fireLoadRecord(path, AdLoadStage.requested);

    final timeout = _config.loadTimeout;
    if (timeout != null) {
      _loadTimeoutTimer = Timer(timeout, () {
        if (generation != _loadGeneration || isAdLoaded) return;
        _onSoftTimeout(generation, timeout);
      });
    }

    try {
      await InterstitialAd.load(
        adUnitId: adUnitId,
        request: _adRequest,
        adLoadCallback: InterstitialAdLoadCallback(
          onAdLoaded: (InterstitialAd ad) => _onSdkLoaded(generation, ad),
          onAdFailedToLoad: (LoadAdError error) =>
              _onSdkFailed(generation, error),
        ),
      );
    } catch (e) {
      if (generation != _loadGeneration) return;
      _isLoading = false;
      _loadTimeoutTimer?.cancel();
      _handleError(AdErrorType.unknown, errorMessage: e.toString());
    }
  }

  /// Asks [FullScreenLoadGates.interstitial] whether a background load may
  /// start. When no ad could show for a while the load waits until
  /// [InterstitialAdConfig.loadLead] before that; when none can show at all
  /// it is parked until [reconsiderLoad].
  bool _gateAllows(AdLoadPath path) {
    final decision = FullScreenLoadGates.interstitialDecision();
    final wait = decision.wait;
    if (wait != null && wait <= _config.loadLead) {
      _parkedPath = null;
      return true;
    }
    _gateTimer?.cancel();
    _gateTimer = null;
    if (wait == null) {
      _parkedPath = path;
    } else {
      _parkedPath = null;
      _gateTimer = Timer(wait - _config.loadLead, () {
        _gateTimer = null;
        // In the background AdLoadResumer loads it on the next resume.
        if (isAppInForeground && !isAdLoaded) loadFor(path);
      });
    }
    fireLoadRecord(path, AdLoadStage.deferred, error: decision.reason);
    return false;
  }

  /// Runs a load the gate parked, once the host knows its answer may have
  /// changed (a navigation, an ad-free window or plan ending). Asks the gate
  /// again, so it is safe to call often.
  void reconsiderLoad() {
    final path = _parkedPath;
    if (path == null || isAdLoaded || _isLoading) return;
    if (!isAppInForeground) return;
    _load(path);
  }

  /// Whether the gate parked the last background load.
  @visibleForTesting
  bool get debugIsParked => _parkedPath != null;

  /// Whether the gate scheduled a load for later.
  @visibleForTesting
  bool get debugHasGateTimer => _gateTimer != null;

  /// The request has not answered within [InterstitialAdConfig.loadTimeout].
  /// It is reported, but the request stays open: a late fill is cached
  /// rather than thrown away by a second request, and no retry starts while
  /// the first can still land. Only after [abandonAfterTimeout] times the
  /// timeout more is it given up and handed to the retry governor.
  void _onSoftTimeout(int generation, Duration timeout) {
    const message = 'AdMob interstitial ad load timed out';
    fireLoadRecord(_path, AdLoadStage.failed, error: message);
    fireAdFailedToLoad(null, message);
    _loadTimeoutTimer = Timer(timeout * abandonAfterTimeout, () {
      if (generation != _loadGeneration || isAdLoaded) return;
      _isLoading = false;
      _loadGeneration++; // a callback after this is stale
      _handleError(AdErrorType.timeout, errorMessage: '$message (abandoned)');
    });
  }

  /// How many more load timeouts a timed-out request is waited for.
  static const int abandonAfterTimeout = 2;

  void _onSdkLoaded(int generation, InterstitialAd ad) {
    // Ignore late callbacks for a load that was superseded.
    if (generation != _loadGeneration) {
      ad.dispose();
      return;
    }
    _onLoaded(ad);
  }

  void _onSdkFailed(int generation, LoadAdError error) {
    if (generation != _loadGeneration) return;
    _interstitialAd = null;
    _isLoading = false;
    _loadTimeoutTimer?.cancel();
    _handleError(mapLoadAdError(error), errorMessage: error.toString());
  }

  /// The SDK's success callback for the request in flight.
  @visibleForTesting

  /// [generation] defaults to the request in flight; pass an earlier
  /// [debugLoadGeneration] to answer a request that was given up.
  void debugSdkLoaded(InterstitialAd ad, {int? generation}) =>
      _onSdkLoaded(generation ?? _loadGeneration, ad);

  /// Identifies the request in flight.
  @visibleForTesting
  int get debugLoadGeneration => _loadGeneration;

  /// The SDK's failure callback for the request in flight.
  @visibleForTesting
  void debugSdkFailed(LoadAdError error) =>
      _onSdkFailed(_loadGeneration, error);

  /// Whether a request is in flight.
  @visibleForTesting
  bool get debugIsLoading => _isLoading;

  void _onLoaded(InterstitialAd ad) {
    _interstitialAd?.dispose();
    _interstitialAd = ad;
    ad.onPaidEvent = firePaidEvent;
    _loadedAt = DateTime.now();
    _isLoading = false;
    _loadTimeoutTimer?.cancel();
    _governor.onLoaded();
    fireLoadRecord(_path, AdLoadStage.loaded);
    _expiryTimer?.cancel();
    _expiryTimer = Timer(_config.maxCacheAge, () => _expire(ad));
    fireAdLoaded(ad);
  }

  /// Drops [ad] once it is too old to show, so [isAdLoaded] turns false
  /// without waiting for a show attempt. In the background the reload is
  /// left to [AdLoadResumer], which loads every unloaded interstitial on
  /// resume.
  void _expire(InterstitialAd ad) {
    _expiryTimer = null;
    if (!identical(_interstitialAd, ad) || _isShowing) return;
    _dropCached();
    if (isAppInForeground) loadFor(AdLoadPath.expiry);
  }

  /// Runs the load-success path with [ad], bypassing the SDK.
  @visibleForTesting
  void debugOnLoaded(InterstitialAd ad) => _onLoaded(ad);

  void _handleError(AdErrorType errorType, {String? errorMessage}) {
    final decision = _governor.onFailure(errorType, message: errorMessage);
    fireLoadRecord(
      _path,
      AdLoadStage.failed,
      error: errorMessage ?? errorType.message,
    );
    fireAdFailedToLoad(
      null,
      decision.disabledNow
          ? 'Unit disabled for this session: '
              '${DisabledAdUnits.reasonFor(adUnitId)}'
          : errorMessage ?? errorType.message,
    );

    final retryAfter = decision.retryAfter;
    if (!_config.enableAutoRetry || retryAfter == null) return;
    _retryTimer?.cancel();
    _retryTimer = Timer(retryAfter, () async {
      if (isAdLoaded || _isLoading) return;
      // Offline, a retry only fails again; AdLoadResumer reloads on
      // reconnect.
      if (await LoadRetryGovernor.isOffline()) {
        fireLoadRecord(AdLoadPath.retry, AdLoadStage.deferred,
            error: 'offline');
        return;
      }
      if (!isAdLoaded && !_isLoading) _load(AdLoadPath.retry);
    });
  }

  @override
  void show() {
    if (_isShowing) return fireAdShowSkipped('showing');
    if (!isAppInForeground) return fireAdShowSkipped('background');
    if (_isStale) _dropCached();
    final ad = _interstitialAd;
    if (ad == null) return fireAdShowSkipped('not_loaded');

    _isShowing = true;
    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdShowedFullScreenContent: (InterstitialAd ad) {
        fireAdShowed(ad);
      },
      onAdDismissedFullScreenContent: (InterstitialAd ad) {
        fireAdDismissed(ad);
        _cleanAndReload(ad);
      },
      onAdFailedToShowFullScreenContent: (InterstitialAd ad, AdError error) {
        fireAdFailedToShow(ad, error.toString());
        _cleanAndReload(ad);
      },
    );

    ad.setImmersiveMode(_config.immersiveModeEnabled);
    ad.show();

    _expiryTimer?.cancel();
    _expiryTimer = null;
    _interstitialAd = null;
    _loadedAt = null;
  }

  /// Disposes the shown ad and loads the next one — the single load after a
  /// show that keeps an ad ready for the next allowed slot.
  void _cleanAndReload(InterstitialAd ad) {
    ad.dispose();
    _isShowing = false;
    _isLoading = false;

    if (_config.autoReloadAfterShow) {
      final delay = _config.reloadDelayAfterShow;
      if (delay <= Duration.zero) {
        loadFor(AdLoadPath.afterShow);
      } else {
        _autoLoadNotBefore = DateTime.now().add(delay);
        _deferredReloadTimer?.cancel();
        _deferredReloadTimer = Timer(delay, () {
          _deferredReloadTimer = null;
          // In the background AdLoadResumer loads it on the next resume.
          if (isAppInForeground && !isAdLoaded) {
            loadFor(AdLoadPath.afterShow);
          }
        });
      }
    }
  }

  /// Manually triggers a load with a fresh retry budget.
  Future<void> retry() => load();

  /// Gets the current configuration
  InterstitialAdConfig get config => _config;
}
