import 'dart:io' show Platform;

import 'package:apsl_ads/src/enums/ad_error_type.dart';
import 'package:apsl_ads/src/utils/webview_outage.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

/// Maps a [LoadAdError] from `google_mobile_ads` to an [AdErrorType].
///
/// Uses the SDK's numeric error codes (which are stable across versions and
/// locales) instead of substring-matching `error.toString()`. The codes are
/// PLATFORM-SPECIFIC — the same number means different things on each OS:
///
/// Android (`AdRequest.ERROR_CODE_*`):
/// * 0 — internal error
/// * 1 — invalid request
/// * 2 — network error
/// * 3 — no fill
/// * 8 — app id missing
///
/// iOS (`GADErrorCode`):
/// * 0 — invalid request
/// * 1 — no fill ("Request Error: No ad to show.")
/// * 2 — network error
/// * 3 — server error
/// * 5 — timeout
/// * 11 — invalid argument
/// * 17 — application identifier missing
///
/// Three conditions share codes with internal / no-fill / invalid request
/// and are told apart by their message: a frequency cap, a unit of the wrong
/// format, and a WebView / JavascriptEngine failure (Android code 0).
AdErrorType mapLoadAdError(LoadAdError error) {
  final AdErrorType? byMessage = errorTypeFromMessage(error.message);
  if (byMessage != null) return byMessage;
  if (Platform.isIOS) {
    switch (error.code) {
      case 0:
      case 11:
      case 17:
        return AdErrorType.invalidAdUnit;
      case 1:
        return AdErrorType.noFill;
      case 2:
        return AdErrorType.networkError;
      case 3:
        return AdErrorType.internalError;
      case 5:
        return AdErrorType.timeout;
      default:
        return AdErrorType.unknown;
    }
  }
  switch (error.code) {
    case 0:
      return AdErrorType.internalError;
    case 1:
    case 8:
      return AdErrorType.invalidAdUnit;
    case 2:
      return AdErrorType.networkError;
    case 3:
      return AdErrorType.noFill;
    default:
      return AdErrorType.unknown;
  }
}

/// The error types only an SDK message reveals, or null.
AdErrorType? errorTypeFromMessage(String message) {
  if (isWebViewFailureMessage(message)) return AdErrorType.webViewUnavailable;
  final m = message.toLowerCase();
  if (m.contains('frequency cap') || m.contains('frequency-cap')) {
    return AdErrorType.frequencyCapped;
  }
  if (m.contains("doesn't match format") ||
      m.contains('does not match format') ||
      m.contains("doesn't match the format")) {
    return AdErrorType.wrongFormat;
  }
  return null;
}

/// Returns whether a given error type should be retried at all.
///
/// Misconfiguration errors (invalid ad unit / missing app id) will never
/// recover on their own and we should stop hammering the network — surface
/// the failure to the developer instead.
bool isErrorRetryable(AdErrorType type) {
  switch (type) {
    case AdErrorType.invalidAdUnit:
    case AdErrorType.wrongFormat:
    case AdErrorType.frequencyCapped:
    // Paced session-wide by WebViewOutage; a per-unit retry would only
    // hit the same broken engine.
    case AdErrorType.webViewUnavailable:
    // No fill rarely clears within a slot's life; the next mount or the
    // banner's own refresh asks again. A timeout keeps its request open
    // (soft timeout), so a retry would only discard a late fill.
    case AdErrorType.noFill:
    case AdErrorType.timeout:
      return false;
    case AdErrorType.networkError:
    case AdErrorType.internalError:
    case AdErrorType.unknown:
      return true;
  }
}
