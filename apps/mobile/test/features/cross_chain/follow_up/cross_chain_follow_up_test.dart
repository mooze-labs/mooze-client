import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/app/di/wallet_cleanup_hooks.dart';
import 'package:mooze_mobile/app/lifecycle/app_state.dart';
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_providers.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_failure.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_transfer.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/providers/follow_up/cross_chain_follow_up_provider.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';

import '../support/fake_cross_chain.dart';
import '../support/tracking_harness.dart';

/// A tracker whose restore fails [failures] times first, with the text of
/// a core error that holds an address.
class _FlakyTracker extends FakeCrossChainTracker {
  _FlakyTracker({this.failures = 0});

  int failures;
  bool disposed = false;

  @override
  Future<void> restore() async {
    await super.restore();
    if (failures == 0) return;
    if (failures > 0) failures--;
    throw const CrossChainFailure(
      CrossChainErrorCode.network,
      rawMessage: 'sideshift network: no route to $tronAddress',
    );
  }

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}

/// Walks the lifecycle through [states], as the platform reports them.
void _lifecycle(List<AppLifecycleState> states) {
  for (final state in states) {
    TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(state);
  }
}

const _toBackground = [
  AppLifecycleState.inactive,
  AppLifecycleState.hidden,
  AppLifecycleState.paused,
];
const _toForeground = [
  AppLifecycleState.hidden,
  AppLifecycleState.inactive,
  AppLifecycleState.resumed,
];

void main() {
  late StreamController<AppState> appStates;
  late _FlakyTracker tracker;
  late ProviderContainer container;
  late List<LogEntry> logs;
  late StreamSubscription<LogEntry> logSub;

  setUp(() {
    _lifecycle(const [AppLifecycleState.resumed]);
    appStates = StreamController<AppState>();
    logs = [];
    logSub = AppLoggerService().logStream
        .where((e) => e.tag == 'CrossChainTracker')
        .listen(logs.add);
  });

  tearDown(() async {
    await logSub.cancel();
    container.dispose();
    // Not awaited: a stream nobody listened to never reports its end.
    unawaited(appStates.close());
  });

  /// Keeps the follow-up alive, as the app root does.
  void follow({int failures = 0, bool onNetwork = true}) {
    tracker = _FlakyTracker(failures: failures);
    container = ProviderContainer(
      overrides: [
        appStateProvider.overrideWith((ref) => appStates.stream),
        ...trackingOverrides(
          repository: FakeCrossChainRepository(),
          tracker: tracker,
        ),
        crossChainOnNetworkProvider.overrideWithValue(onNetwork),
      ],
    );
    container.listen(crossChainFollowUpProvider, (_, _) {});
  }

  Future<void> enter(WidgetTester tester, AppPhase phase) async {
    appStates.add(AppState(phase: phase));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
  }

  testWidgets('restores the stored transfers once the app is ready, not '
      'before', (tester) async {
    follow();

    await enter(tester, AppPhase.booting);
    expect(tracker.restores, 0);

    await enter(tester, AppPhase.ready);
    expect(tracker.restores, 1);
    expect(logs, isEmpty);
  });

  testWidgets('restores again when the app comes back from the background, '
      'not after a system prompt', (tester) async {
    follow();
    await enter(tester, AppPhase.ready);
    expect(tracker.restores, 1);

    // Face ID leaves the app inactive for a moment only.
    _lifecycle(const [AppLifecycleState.inactive, AppLifecycleState.resumed]);
    await tester.pump(const Duration(milliseconds: 1));
    expect(tracker.restores, 1);

    _lifecycle(_toBackground);
    await tester.pump(const Duration(milliseconds: 1));
    expect(tracker.restores, 1);
    _lifecycle(_toForeground);
    await tester.pump(const Duration(milliseconds: 1));
    expect(tracker.restores, 2);
  });

  testWidgets('a failed restore is logged with its code and tried again, '
      'each wait twice the last', (tester) async {
    follow(failures: 2);

    await enter(tester, AppPhase.ready);
    expect(tracker.restores, 1);
    expect(logs.single.level, LogLevel.warning);
    expect(logs.single.message, contains('network'));
    expect(logs.single.message, contains('5 s'));
    // The core's text, with its address, stays out of the log.
    expect(logs.single.message, isNot(contains(tronAddress)));
    expect(logs.single.error, isNull);

    await tester.pump(crossChainRestoreRetryDelay - const Duration(seconds: 1));
    expect(tracker.restores, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(tracker.restores, 2);
    expect(logs, hasLength(2));
    expect(logs.last.message, contains('10 s'));

    await tester.pump(
      crossChainRestoreRetryDelay * 2 - const Duration(seconds: 1),
    );
    expect(tracker.restores, 2);
    await tester.pump(const Duration(seconds: 1));
    expect(tracker.restores, 3);

    // Restored: no more tries, no more logs.
    await tester.pump(crossChainRestoreMaxRetryDelay * 2);
    expect(tracker.restores, 3);
    expect(logs, hasLength(2));
  });

  testWidgets('the wait between two tries stops growing at its cap', (
    tester,
  ) async {
    follow(failures: -1);

    await enter(tester, AppPhase.ready);
    // Tries at 0, 5, 15, 35, 75, 155 and 315 s; the wait after the seventh
    // would be 320 s.
    await tester.pump(const Duration(seconds: 614));
    expect(tracker.restores, 7);
    expect(logs.last.message, contains('300 s'));

    await tester.pump(const Duration(seconds: 1));
    expect(tracker.restores, 8);
    container.dispose();
  });

  testWidgets('a return from the background tries at once, without the '
      'wait of the failures before', (tester) async {
    follow(failures: 3);
    await enter(tester, AppPhase.ready);
    await tester.pump(crossChainRestoreRetryDelay);
    expect(tracker.restores, 2);

    _lifecycle(_toBackground);
    _lifecycle(_toForeground);
    await tester.pump(const Duration(milliseconds: 1));
    expect(tracker.restores, 3);
    // The pending retry made way for the restore of the return.
    expect(logs.last.message, contains('5 s'));
    await tester.pump(crossChainRestoreRetryDelay);
    expect(tracker.restores, 4);
    await tester.pump(crossChainRestoreMaxRetryDelay);
    expect(tracker.restores, 4);
  });

  testWidgets('no more tries once the app is no longer ready', (tester) async {
    follow(failures: -1);

    await enter(tester, AppPhase.ready);
    expect(tracker.restores, 1);
    await enter(tester, AppPhase.needsSetup);
    await tester.pump(crossChainRestoreMaxRetryDelay * 3);
    _lifecycle(_toBackground);
    _lifecycle(_toForeground);
    await tester.pump(const Duration(milliseconds: 1));

    expect(tracker.restores, 1);
    expect(logs, hasLength(1));
  });

  testWidgets('no tracker where the feature is off', (tester) async {
    follow(onNetwork: false);

    await enter(tester, AppPhase.ready);

    expect(tracker.restores, 0);
  });

  test('the wallet cleanup drops the tracker and the transfers it holds; '
      'the next wallet gets a new one', () async {
    final trackers = <_FlakyTracker>[];
    container = ProviderContainer(
      overrides: [
        crossChainTrackerProvider.overrideWith((ref) async {
          final tracker = _FlakyTracker();
          ref.onDispose(tracker.dispose);
          trackers.add(tracker);
          return tracker;
        }),
      ],
    );
    container.listen(crossChainTrackerProvider, (_, _) {});
    final first =
        await container.read(crossChainTrackerProvider.future) as _FlakyTracker;
    first.emit([fakeTransfer(phase: CrossChainPhase.awaitingDeposit)]);
    final ref = container.read(Provider<Ref>((ref) => ref));

    final step = buildWalletDataCleanupSteps(
      ref,
    ).singleWhere((s) => s.name == 'cross_chain');
    await step();

    expect(first.disposed, isTrue);
    final next = await container.read(crossChainTrackerProvider.future);
    expect(next, isNot(same(first)));
    expect(next.current, isEmpty);
    expect(trackers, hasLength(2));
  });
}
