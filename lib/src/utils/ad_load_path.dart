import 'package:apsl_ads/src/enums/ad_network.dart';
import 'package:apsl_ads/src/enums/ad_unit_type.dart';
import 'package:flutter/foundation.dart';

/// Why a full-screen ad asked the SDK for an ad. Sent to the host with every
/// request so request sources can be counted per path.
enum AdLoadPath {
  /// The preload when the SDK comes up.
  startup('startup'),

  /// [AdLoadResumer]: the app came back to the foreground or the network
  /// came back.
  resume('resume'),

  /// A cached ad grew too old to show and was replaced.
  expiry('expiry'),

  /// The single reload after a show.
  afterShow('after_show'),

  /// The package's own retry after a failed load.
  retry('retry'),

  /// The host asked for one: a show with nothing cached, a rewarded offer,
  /// `ApslAds.loadAd`.
  intent('intent');

  const AdLoadPath(this.code);

  /// The value sent to analytics as `load_path`.
  final String code;
}

/// Where a request stands when [ApslLoadEvents] reports it.
enum AdLoadStage {
  /// The SDK was asked for an ad.
  requested,

  /// The request came back with an ad.
  loaded,

  /// The request failed (including a soft timeout).
  failed,

  /// A load call that sent no request because the host's load gate said
  /// no ad could show soon. [AdLoadRecord.error] holds the gate's reason.
  deferred,
}

/// One full-screen load event, for the host's counters and analytics.
@immutable
class AdLoadRecord {
  const AdLoadRecord({
    required this.adUnitType,
    required this.adNetwork,
    required this.adUnitId,
    required this.path,
    required this.stage,
    this.error,
  });

  final AdUnitType adUnitType;
  final AdNetwork adNetwork;
  final String adUnitId;
  final AdLoadPath path;
  final AdLoadStage stage;
  final String? error;

  @override
  String toString() =>
      'AdLoadRecord(${adUnitType.name}, ${path.code}, ${stage.name}'
      '${error == null ? '' : ', $error'})';
}

/// App-wide hook for full-screen load events. The host sets [handler] once;
/// a throwing handler never breaks a load.
class ApslLoadEvents {
  ApslLoadEvents._();

  static void Function(AdLoadRecord record)? handler;

  static void dispatch(AdLoadRecord record) {
    final h = handler;
    if (h == null) return;
    try {
      h(record);
    } catch (_) {}
  }
}
