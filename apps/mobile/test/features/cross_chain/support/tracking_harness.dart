import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_providers.dart';
import 'package:mooze_mobile/shared/analytics/analytics.dart';
import 'package:mooze_mobile/shared/analytics/events.dart';
import 'package:mooze_mobile/shared/analytics/providers.dart';

import 'fake_cross_chain.dart';

/// The cross-chain providers of the receive, details and history tests, on
/// the fakes: mainnet, [repository], the core's rules and [tracker].
List<Override> trackingOverrides({
  required FakeCrossChainRepository repository,
  required FakeCrossChainTracker tracker,
}) => [
  crossChainOnNetworkProvider.overrideWithValue(true),
  crossChainRepositoryProvider.overrideWithValue(repository),
  crossChainAddressRulesProvider.overrideWithValue(
    FakeCrossChainAddressRules(),
  ),
  crossChainTrackerProvider.overrideWith((ref) async => tracker),
];

/// Analytics with consent given, whose events land in [events].
class RecordedAnalytics implements AnalyticsSink, ConsentStore {
  final events = <AnalyticsEvent>[];

  /// The override of the app's analytics. Call `start` on the controller
  /// once the app is up, as the app does.
  Override get providerOverride => analyticsProvider.overrideWith(
    (ref) => AnalyticsController(
      configured: true,
      store: this,
      load: (_) async => this,
    ),
  );

  @override
  Future<void> capture(AnalyticsEvent event) async => events.add(event);

  @override
  Future<void> stop() async {}

  @override
  bool read() => true;

  @override
  Future<void> write(bool enabled) async {}
}
