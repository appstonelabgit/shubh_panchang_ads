import 'dart:async';

import 'package:flutter/foundation.dart';

/// The reason a load is refused while a WebView outage is in force. Sent as
/// the failure text so hosts collapse the slot; never counted as an outage.
const String kWebViewBlockedReason = 'webview_unavailable';

/// Whether an SDK failure text means the device's WebView (or the
/// JavascriptEngine the SDK builds on it) is unusable, e.g. AdMob code 0
/// "Unable to obtain a JavascriptEngine." Every ad renders through the same
/// process-wide WebView, so one such failure predicts the rest.
bool isWebViewFailureMessage(String? message) {
  final m = (message ?? '').toLowerCase();
  if (m.isEmpty || m == kWebViewBlockedReason) return false;
  return m.contains('javascriptengine') ||
      m.contains('javascript engine') ||
      m.contains('webview');
}

/// Where the outage stands.
enum WebViewOutageStage {
  /// Loads are refused until [WebViewOutageReport.retryAt].
  coolingDown,

  /// Every step of the ladder failed; no loads for the rest of the session.
  gaveUp,

  /// An ad loaded after an outage; loads run normally again.
  recovered,
}

/// One change of [WebViewOutage] state, for the host's logging.
class WebViewOutageReport {
  const WebViewOutageReport({
    required this.stage,
    required this.failures,
    required this.message,
    this.retryAt,
    required this.firstOfSession,
  });

  final WebViewOutageStage stage;

  /// Outage steps counted so far (concurrent failures count once).
  final int failures;

  /// The SDK text that started this step ('' for [WebViewOutageStage.recovered]).
  final String message;

  /// When loads may start again; null once given up or recovered.
  final DateTime? retryAt;

  /// True only for the session's first report, so a host logs once.
  final bool firstOfSession;

  @override
  String toString() =>
      'WebViewOutageReport($stage, failures: $failures, retryAt: $retryAt)';
}

/// Session-wide brake for WebView / JavascriptEngine failures.
///
/// Without it every slot keeps asking the SDK, which fails the same way each
/// time; the old host response, switching ads off for the whole process on
/// the first failure, never recovered after a WebView update. Instead:
///
/// * first failure → no loads for [ladder][0] (60 s);
/// * a failure on the first load after that → [ladder][1] (5 min);
/// * one more → given up for the session.
///
/// Failures that arrive while loads are already refused are the same outage
/// (banner, native and interstitial in flight together) and count once. Any
/// successful load clears it. The first time loads reopen, [reinitialize]
/// runs once so the SDK can rebuild its engine on a WebView that recovered.
class WebViewOutage {
  WebViewOutage._();

  static final WebViewOutage instance = WebViewOutage._();

  static const List<Duration> ladder = [
    Duration(seconds: 60),
    Duration(minutes: 5),
  ];

  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  /// Re-initialises the ads SDK; set by [ApslAds.initialize].
  Future<void> Function()? reinitialize;

  /// Told about every stage change. Set by the host for logging.
  void Function(WebViewOutageReport report)? onChange;

  int _failures = 0;
  DateTime? _blockedUntil;
  bool _gaveUp = false;
  bool _reported = false;
  bool _reinitUsed = false;

  int get failures => _failures;
  bool get gaveUp => _gaveUp;

  /// Whether an outage is in force: loads are refused now. Side-effect free.
  bool get isBlocked {
    if (_gaveUp) return true;
    final until = _blockedUntil;
    return until != null && clock().isBefore(until);
  }

  /// When loads may start again, or null when not cooling down.
  DateTime? get retryAt => isBlocked && !_gaveUp ? _blockedUntil : null;

  /// Whether a load may start now. The first open after an outage also
  /// re-initialises the SDK, once per session.
  bool get canLoad {
    if (isBlocked) return false;
    if (_failures > 0 && !_reinitUsed) {
      _reinitUsed = true;
      final fn = reinitialize;
      if (fn != null) unawaited(fn().catchError((Object _) {}));
    }
    return true;
  }

  /// A load failed; [message] is the SDK text. Non-WebView failures are
  /// ignored. Returns true when this failure moved the outage on a step.
  bool onLoadFailed(String? message) {
    if (!isWebViewFailureMessage(message)) return false;
    if (isBlocked) return false;
    _failures++;
    final WebViewOutageStage stage;
    if (_failures > ladder.length) {
      _gaveUp = true;
      _blockedUntil = null;
      stage = WebViewOutageStage.gaveUp;
    } else {
      _blockedUntil = clock().add(ladder[_failures - 1]);
      stage = WebViewOutageStage.coolingDown;
    }
    _notify(stage, message ?? '');
    return true;
  }

  /// An ad loaded: the WebView works.
  void onLoaded() {
    if (_failures == 0 && !_gaveUp) return;
    _failures = 0;
    _blockedUntil = null;
    _gaveUp = false;
    _notify(WebViewOutageStage.recovered, '');
  }

  void _notify(WebViewOutageStage stage, String message) {
    final first = !_reported;
    _reported = true;
    final report = WebViewOutageReport(
      stage: stage,
      failures: _failures,
      message: message,
      retryAt: stage == WebViewOutageStage.coolingDown ? _blockedUntil : null,
      firstOfSession: first,
    );
    try {
      onChange?.call(report);
    } catch (_) {}
  }

  @visibleForTesting
  void reset() {
    _failures = 0;
    _blockedUntil = null;
    _gaveUp = false;
    _reported = false;
    _reinitUsed = false;
    clock = DateTime.now;
    reinitialize = null;
    onChange = null;
  }
}
