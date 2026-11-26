import 'dart:async';

import 'package:apsl_ads/src/apsl_ad_base.dart';
import 'package:apsl_ads/src/config/rewarded_ad_config.dart';
import 'package:apsl_ads/src/enums/ad_error_type.dart';
import 'package:apsl_ads/src/enums/ad_network.dart';
import 'package:apsl_ads/src/enums/ad_unit_type.dart';
import 'package:apsl_ads/src/utils/ad_error_mapper.dart';
import 'package:apsl_ads/src/utils/ad_load_path.dart';
import 'package:apsl_ads/src/utils/load_retry_governor.dart';
import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

/// A class that encapsulates the logic for AdMob's Rewarded Ads.
///
/// Loads only on demand, with a timeout and a generation token to discard
/// stale callbacks from a load that has already been cancelled. Never
/// preloads, retries in the background, or reloads after a show. A loaded
/// ad older than [maxCacheAge] is dropped: AdMob expires rewarded ads after
/// an hour, and showing an expired one fails.
class ApslAdmobRewardedAd extends ApslAdBase {
  static const Duration maxCacheAge = Duration(minutes: 55);

  final AdRequest _adRequest;
  final RewardedAdConfig _config;
  final LoadRetryGovernor _governor;
  bool _isShowing = false;

  RewardedAd? _rewardedAd;
  DateTime? _loadedAt;
  bool _isAdLoaded = false;
  bool _isLoading = false;
  Timer? _loadTimeoutTimer;
  int _loadGeneration = 0;

  /// Creates a new [ApslAdmobRewardedAd] instance
  ApslAdmobRewardedAd(
    super.adUnitId, {
    AdRequest? adRequest,
    RewardedAdConfig? config,
  })  : _adRequest = adRequest ?? const AdRequest(),
        _config = config ?? const RewardedAdConfig(),
        _governor = LoadRetryGovernor(
          adUnitId: adUnitId,
          adNetwork: AdNetwork.admob,
          adUnitType: AdUnitType.rewarded,
        );

  @override
  AdNetwork get adNetwork => AdNetwork.admob;

  @override
  AdUnitType get adUnitType => AdUnitType.rewarded;

  @override
  bool get isAdLoaded => _isAdLoaded && !_isStale;

  bool get _isStale {
    final loadedAt = _loadedAt;
    return loadedAt != null &&
        DateTime.now().difference(loadedAt) > maxCacheAge;
  }

  @override
  void dispose() {
    _rewardedAd?.dispose();
    _rewardedAd = null;
    _isAdLoaded = false;
    _isLoading = false;
    _loadTimeoutTimer?.cancel();
    _loadTimeoutTimer = null;
    _loadGeneration++;
    clearListeners();
  }

  @override
  Future<void> load() async {
    if (_isStale) _cleanAndReload(_rewardedAd);
    if (_isLoading || _isAdLoaded) return;
    final String? malformed = _governor.validateFormat();
    if (malformed != null) {
      fireAdFailedToLoad(null, malformed);
      return;
    }
    if (!_governor.canLoad) return;

    _isLoading = true;
    _loadTimeoutTimer?.cancel();

    final generation = ++_loadGeneration;
    // Rewarded ads load only when the host asks.
    fireLoadRecord(AdLoadPath.intent, AdLoadStage.requested);

    final timeout = _config.loadTimeout;
    if (timeout != null) {
      // Soft timeout, as for interstitials: report it, keep the request
      // open so a late fill is cached, and start no second request until
      // it answers or [abandonAfterTimeout] more timeouts pass.
      _loadTimeoutTimer = Timer(timeout, () {
        if (generation != _loadGeneration || _isAdLoaded) return;
        const message = 'Rewarded ad load timed out';
        fireLoadRecord(AdLoadPath.intent, AdLoadStage.failed, error: message);
        fireAdFailedToLoad(null, message);
        _loadTimeoutTimer = Timer(timeout * abandonAfterTimeout, () {
          if (generation != _loadGeneration || _isAdLoaded) return;
          _isLoading = false;
          _loadGeneration++;
          _handleError(
            AdErrorType.timeout,
            errorMessage: '$message (abandoned)',
          );
        });
      });
    }

    try {
      await RewardedAd.load(
        adUnitId: adUnitId,
        request: _adRequest,
        rewardedAdLoadCallback: RewardedAdLoadCallback(
          onAdLoaded: (RewardedAd ad) => _onSdkLoaded(generation, ad),
          onAdFailedToLoad: (LoadAdError error) {
            if (generation != _loadGeneration) return;
            _rewardedAd = null;
            _isAdLoaded = false;
            _isLoading = false;
            _loadTimeoutTimer?.cancel();
            _handleError(
              mapLoadAdError(error),
              errorMessage: error.toString(),
            );
          },
        ),
      );
    } catch (e) {
      if (generation != _loadGeneration) return;
      _isLoading = false;
      _loadTimeoutTimer?.cancel();
      _handleError(AdErrorType.unknown, errorMessage: e.toString());
    }
  }

  /// How many more load timeouts a timed-out request is waited for.
  static const int abandonAfterTimeout = 2;

  /// Whether a request is in flight.
  @visibleForTesting
  bool get debugIsLoading => _isLoading;

  /// The SDK's success callback for the request in flight.
  @visibleForTesting
  void debugSdkLoaded(RewardedAd ad) => _onSdkLoaded(_loadGeneration, ad);

  /// Rewarded ads load only on demand ([ApslAds.loadAndShowRewardedAd]),
  /// whose caller is waiting with a timeout — so a failure is reported and
  /// never retried in the background. A unit that can never load is
  /// disabled for the session with one clear event.
  void _handleError(AdErrorType errorType, {String? errorMessage}) {
    final decision = _governor.onFailure(errorType, message: errorMessage);
    fireLoadRecord(
      AdLoadPath.intent,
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
  }

  void _onSdkLoaded(int generation, RewardedAd ad) {
    if (generation != _loadGeneration) {
      ad.dispose();
      return;
    }
    _rewardedAd?.dispose();
    _rewardedAd = ad;
    ad.onPaidEvent = firePaidEvent;
    _loadedAt = DateTime.now();
    _isAdLoaded = true;
    _isLoading = false;
    _governor.onLoaded();
    _loadTimeoutTimer?.cancel();
    fireLoadRecord(AdLoadPath.intent, AdLoadStage.loaded);
    fireAdLoaded(ad);
  }

  @override
  dynamic show() {
    final ad = _rewardedAd;
    if (_isShowing) return fireAdShowSkipped('showing');
    if (!isAppInForeground) return fireAdShowSkipped('background');
    if (ad == null || !isAdLoaded) return fireAdShowSkipped('not_loaded');
    _isShowing = true;

    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdShowedFullScreenContent: (RewardedAd ad) {
        fireAdShowed(ad);
      },
      onAdDismissedFullScreenContent: (RewardedAd ad) {
        _isShowing = false;
        fireAdDismissed(ad);
        _cleanAndReload(ad);
      },
      onAdFailedToShowFullScreenContent: (RewardedAd ad, AdError error) {
        _isShowing = false;
        fireAdFailedToShow(ad, error.toString());
        _cleanAndReload(ad);
      },
    );

    ad.setImmersiveMode(_config.immersiveModeEnabled);

    ad.show(onUserEarnedReward: (AdWithoutView ad, RewardItem reward) {
      fireEarnedReward(
        reward.type,
        rewardType: reward.type,
        rewardAmount: reward.amount,
      );
    });

    _rewardedAd = null;
    _loadedAt = null;
    _isAdLoaded = false;
  }

  /// Cleans up the shown ad. No reload: the next one loads when the user
  /// asks for it.
  void _cleanAndReload(RewardedAd? ad) {
    ad?.dispose();
    if (identical(ad, _rewardedAd)) {
      _rewardedAd = null;
      _loadedAt = null;
      _isAdLoaded = false;
    }
  }

  /// Gets the current configuration
  RewardedAdConfig get config => _config;
}
