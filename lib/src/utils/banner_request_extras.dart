import 'package:google_mobile_ads/google_mobile_ads.dart';

/// [base] with [extras] merged over its own extras; [base] itself when
/// [extras] is null or empty, so callers that pass nothing send the exact
/// request they always did.
AdRequest adRequestWithExtras(AdRequest base, Map<String, String>? extras) {
  if (extras == null || extras.isEmpty) return base;
  return AdRequest(
    keywords: base.keywords,
    contentUrl: base.contentUrl,
    neighboringContentUrls: base.neighboringContentUrls,
    nonPersonalizedAds: base.nonPersonalizedAds,
    httpTimeoutMillis: base.httpTimeoutMillis,
    // ignore: deprecated_member_use
    mediationExtrasIdentifier: base.mediationExtrasIdentifier,
    extras: {...?base.extras, ...extras},
    mediationExtras: base.mediationExtras,
  );
}

/// Which request of a banner instance carries its extras. Collapsible
/// banners (`{'collapsible': 'bottom'}`) must only go out on the instance's
/// first request: a retry or reload sent as collapsible would expand the ad
/// over the screen again.
class BannerRequestExtras {
  BannerRequestExtras(this.extras, {this.firstRequestOnly = true});

  final Map<String, String>? extras;
  final bool firstRequestOnly;
  bool _sent = false;

  /// The request for the next load, built from [base].
  AdRequest next(AdRequest base) {
    if (firstRequestOnly && _sent) return base;
    _sent = true;
    return adRequestWithExtras(base, extras);
  }
}
