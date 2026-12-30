import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/app/lifecycle/app_state.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/providers/follow_up/cross_chain_follow_up_provider.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/providers/pix_receive_providers.dart';
import 'package:mooze_mobile/features/pix/receive_pix/di/providers/pix_repository_provider.dart';
import 'package:mooze_mobile/features/pix/receive_pix/domain/repositories/pix_repository.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/providers/restore/history_restore_provider.dart';
import 'package:mooze_mobile/features/wallet/di/providers/wallet_id_provider.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/clock/clock.dart';

import '../../../../../support/fake_mooze_core.dart';

class _PixRepository extends Fake implements PixRepository {
  int resumes = 0;

  @override
  Future<void> resumePolling() async => resumes++;
}

/// The time of the test: it moves with the fake timers.
class _TestClock extends Fake implements Clock {
  _TestClock(this._tester);
  final WidgetTester _tester;

  @override
  DateTime now() => _tester.binding.clock.now();
}

HistoryRestoreDto _restored({
  int deposits = 0,
  int transfers = 0,
  bool done = true,
  DateTime? retryAt,
  String? stopped,
}) => HistoryRestoreDto(
  deposits: deposits,
  transfers: transfers,
  done: done,
  retryAtMs: retryAt == null
      ? null
      : BigInt.from(retryAt.millisecondsSinceEpoch),
  stopped: stopped,
);

void _toBackgroundAndBack() {
  for (final state in const [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(state);
  }
}

void main() {
  late StreamController<AppState> appStates;
  late FakeMoozeCore core;
  late _PixRepository pix;
  late ProviderContainer container;
  late List<LogEntry> logs;
  late StreamSubscription<LogEntry> logSub;

  /// How many times the follow-up of the transfers and the deposit list
  /// were built.
  late int followUps;
  late int depositReads;

  setUp(() {
    TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
      AppLifecycleState.resumed,
    );
    appStates = StreamController<AppState>();
    core = FakeMoozeCore();
    pix = _PixRepository();
    followUps = 0;
    depositReads = 0;
    logs = [];
    logSub = AppLoggerService().logStream
        .where((e) => e.tag == 'HistoryRestore')
        .listen(logs.add);
  });

  tearDown(() async {
    await logSub.cancel();
    container.dispose();
    // Not awaited: a stream nobody listened to never reports its end.
    unawaited(appStates.close());
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
  }

  /// Keeps the restore alive, as the app root does, with both lists on
  /// screen.
  Future<void> open(
    WidgetTester tester, {
    AppPhase phase = AppPhase.ready,
  }) async {
    container = ProviderContainer(
      overrides: [
        appStateProvider.overrideWith((ref) => appStates.stream),
        moozeCoreProvider.overrideWith((ref) async => core),
        walletIdProvider.overrideWith((ref) async => 'w1'),
        clockProvider.overrideWithValue(_TestClock(tester)),
        pixRepositoryProvider.overrideWithValue(pix),
        crossChainFollowUpProvider.overrideWith((ref) => followUps++),
        pixDepositHistoryProvider.overrideWith((ref) async {
          depositReads++;
          return const Right([]);
        }),
      ],
    );
    container.listen(crossChainFollowUpProvider, (_, _) {});
    container.listen(pixDepositHistoryProvider, (_, _) {});
    container.listen(historyRestoreProvider, (_, _) {});
    appStates.add(AppState(phase: phase));
    await settle(tester);
  }

  testWidgets('asks once the wallet is open, for the wallet of the app', (
    tester,
  ) async {
    core.returns(#historyRestore, _restored());
    await open(tester, phase: AppPhase.booting);
    expect(core.count(#historyRestore), 0);

    appStates.add(const AppState(phase: AppPhase.ready));
    await settle(tester);

    expect(core.callsTo(#historyRestore).single.arg<String>('walletId'), 'w1');
  });

  testWidgets('what came back shows at once and is followed', (tester) async {
    core.returns(#historyRestore, _restored(deposits: 3, transfers: 2));
    await open(tester);
    await settle(tester);

    expect(pix.resumes, 1);
    expect(depositReads, 2);
    expect(followUps, 2);
    expect(logs.single.message, 'Restored 3 deposits and 2 transfers');
  });

  testWidgets('a device with nothing to bring back reads nothing again', (
    tester,
  ) async {
    core.returns(#historyRestore, _restored());
    await open(tester);
    await settle(tester);

    expect((pix.resumes, depositReads, followUps), (0, 1, 1));
    expect(logs, isEmpty);

    // Done: not asked again, not even back from the background.
    _toBackgroundAndBack();
    await settle(tester);
    expect(core.count(#historyRestore), 1);
  });

  testWidgets('goes on at the time the core says', (tester) async {
    core.returns(
      #historyRestore,
      _restored(
        deposits: 50,
        done: false,
        retryAt: tester.binding.clock.now().add(const Duration(minutes: 5)),
        stopped: 'rate_limited',
      ),
      once: true,
    );
    core.returns(#historyRestore, _restored(deposits: 1));
    await open(tester);
    expect(core.count(#historyRestore), 1);
    expect(logs.last.message, contains('rate_limited'));

    await tester.pump(const Duration(minutes: 4, seconds: 58));
    expect(core.count(#historyRestore), 1);
    await tester.pump(const Duration(seconds: 3));
    expect(core.count(#historyRestore), 2);
    expect(pix.resumes, 2);

    await tester.pump(const Duration(days: 2));
    expect(core.count(#historyRestore), 2);
  });

  testWidgets('back from the background it asks the core again, once', (
    tester,
  ) async {
    final held = core.hold<HistoryRestoreDto>(#historyRestore);
    await open(tester);
    // The first call still runs.
    _toBackgroundAndBack();
    await settle(tester);
    expect(core.count(#historyRestore), 1);

    held.release(
      _restored(
        done: false,
        retryAt: tester.binding.clock.now().add(const Duration(hours: 6)),
        stopped: 'no_route',
      ),
    );
    await settle(tester);
    _toBackgroundAndBack();
    await settle(tester);
    expect(core.count(#historyRestore), 2);
  });

  testWidgets('a storage failure is logged with its kind only and tried '
      'again after a growing wait', (tester) async {
    core.fails(
      #historyRestore,
      CoreErrorKind.storage,
      message: 'corrupt value at pix/deposit/secret-id',
      once: true,
    );
    core.fails(#historyRestore, CoreErrorKind.storage, once: true);
    core.returns(#historyRestore, _restored());
    await open(tester);
    expect(logs.single.message, contains('storage'));
    expect(logs.single.message, isNot(contains('secret-id')));

    await tester.pump(historyRestoreRetryDelay);
    expect(core.count(#historyRestore), 2);
    await tester.pump(historyRestoreRetryDelay);
    expect(core.count(#historyRestore), 2);
    await tester.pump(historyRestoreRetryDelay);
    expect(core.count(#historyRestore), 3);
  });

  testWidgets('a wallet that is gone gets nothing back', (tester) async {
    final held = core.hold<HistoryRestoreDto>(#historyRestore);
    await open(tester);
    appStates.add(const AppState(phase: AppPhase.needsSetup));
    await settle(tester);

    held.release(_restored(deposits: 3, transfers: 2));
    await settle(tester);
    await tester.pump(const Duration(days: 1));

    expect((pix.resumes, followUps), (0, 1));
    expect(core.count(#historyRestore), 1);
  });
}
