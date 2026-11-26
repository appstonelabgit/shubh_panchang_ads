import 'package:flutter/foundation.dart';

/// The host's answer to "could a full-screen ad of this format show soon?",
/// asked before every background load (startup, resume, expiry, after a
/// show, retry). A load the host asks for itself is never gated.
@immutable
class LoadGateDecision {
  const LoadGateDecision._(this.wait, this.reason);

  /// One could show now: load.
  static const LoadGateDecision now = LoadGateDecision._(Duration.zero, null);

  /// None can show for [wait] (a cooldown, an ad-free window): load in the
  /// last stretch before it ends.
  factory LoadGateDecision.after(Duration wait, String reason) =>
      LoadGateDecision._(wait.isNegative ? Duration.zero : wait, reason);

  /// None can show until something the clock cannot predict changes
  /// (session cap, Premium, a no-ad screen): load nothing until the host
  /// calls `ApslAds.reconsiderInterstitialLoads`.
  const LoadGateDecision.parked(String this.reason) : wait = null;

  /// Null when parked.
  final Duration? wait;

  /// Short code for logs and analytics; null for [now].
  final String? reason;

  bool get isParked => wait == null;

  @override
  bool operator ==(Object other) =>
      other is LoadGateDecision && other.wait == wait && other.reason == reason;

  @override
  int get hashCode => Object.hash(wait, reason);

  @override
  String toString() => isParked
      ? 'LoadGateDecision.parked($reason)'
      : 'LoadGateDecision(wait: $wait, $reason)';
}

/// Host-set load gates, one per format that preloads in the background.
class FullScreenLoadGates {
  FullScreenLoadGates._();

  /// Asked by every interstitial before a background load. Null: no gate,
  /// load as before.
  static LoadGateDecision Function()? interstitial;

  /// Reads [interstitial]; a throwing gate counts as no gate.
  static LoadGateDecision interstitialDecision() {
    final gate = interstitial;
    if (gate == null) return LoadGateDecision.now;
    try {
      return gate();
    } catch (_) {
      return LoadGateDecision.now;
    }
  }
}
