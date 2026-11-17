import 'package:apsl_ads/src/enums/ad_network.dart';
import 'package:apsl_ads/src/enums/ad_unit_type.dart';
import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

/// One Google Mobile Ads paid event (impression-level revenue), with the
/// package context the raw SDK callback does not carry.
@immutable
class ApslPaidEvent {
  const ApslPaidEvent({
    required this.adUnitType,
    required this.adNetwork,
    required this.adUnitId,
    required this.valueMicros,
    required this.precision,
    required this.currencyCode,
    this.adSourceName,
  });

  final AdUnitType adUnitType;
  final AdNetwork adNetwork;
  final String adUnitId;
  final double valueMicros;
  final PrecisionType precision;
  final String currencyCode;

  /// The mediation source that served the ad (e.g. "AdMob Network",
  /// "Meta Audience Network"), read from the ad's ResponseInfo. Null when
  /// the SDK did not report one.
  final String? adSourceName;
}

typedef ApslPaidEventHandler = void Function(ApslPaidEvent event);

/// App-wide sink for paid events from every ad the package creates.
///
/// The ad objects live inside the package, so the app cannot attach
/// `onPaidEvent` itself; it sets [handler] once instead. A throwing handler
/// is contained here so revenue logging can never break an ad.
class ApslPaidEvents {
  ApslPaidEvents._();

  static ApslPaidEventHandler? handler;

  static void dispatch({
    required Ad ad,
    required AdUnitType adUnitType,
    required AdNetwork adNetwork,
    required String adUnitId,
    required double valueMicros,
    required PrecisionType precision,
    required String currencyCode,
  }) {
    final h = handler;
    if (h == null) return;
    try {
      String? source;
      try {
        source = ad.responseInfo?.loadedAdapterResponseInfo?.adSourceName;
      } catch (_) {}
      h(
        ApslPaidEvent(
          adUnitType: adUnitType,
          adNetwork: adNetwork,
          adUnitId: adUnitId,
          valueMicros: valueMicros,
          precision: precision,
          currencyCode: currencyCode,
          adSourceName: source,
        ),
      );
    } catch (e) {
      debugPrint('[apsl_ads] paid event handler threw: $e');
    }
  }
}
