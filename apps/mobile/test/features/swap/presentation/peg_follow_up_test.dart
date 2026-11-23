import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/app/lifecycle/app_state.dart';
import 'package:mooze_mobile/features/swap/data/repositories/core_peg_orchestrator.dart';
import 'package:mooze_mobile/features/swap/di/providers/peg_providers.dart';
import 'package:mooze_mobile/features/swap/di/providers/swap_repository_provider.dart';
import 'package:mooze_mobile/features/swap/presentation/providers/peg_follow_up_provider.dart';
import 'package:mooze_mobile/features/wallet/di/providers/wallet_id_provider.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/transaction.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/pending_swaps_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/v2_legacy_transactions_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/transaction_list.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/fake_mooze_core.dart';
import '../../../support/pump_app.dart';

const _wallet = 'wallet-1';

/// A peg-in of 30 000 sats the core tracks, in [phase].
TrackedPegDto _tracked(
  String orderId, {
  PegPhaseDto phase = PegPhaseDto.detected,
  int? confirmations,
}) => TrackedPegDto(
  orderId: orderId,
  direction: PegDirectionDto.pegIn,
  phase: phase,
  amountSat: BigInt.from(30000),
  depositAddress: 'bc1-deposit',
  fundingTxId: 'funding-$orderId',
  confirmations: confirmations,
  requiredConfirmations: confirmations == null ? null : 102,
);

/// The stored order of a peg-in of 30 000 sats, in [status].
PegRecordDto _record(String orderId, String status, {String? error}) =>
    PegRecordDto(
      orderId: orderId,
      direction: PegDirectionDto.pegIn,
      sideswapAddress: 'bc1-deposit',
      payoutAddress: 'lq1-own',
      amountSat: BigInt.from(30000),
      createdAtMs: BigInt.from(1700000000000),
      walletId: _wallet,
      status: status,
      fundingTxId: 'funding-$orderId',
      errorMessage: error,
    );

PegRefreshDto _refresh(
  List<TrackedPegDto> pegs, {
  List<TrackedPegDto> finished = const [],
  Duration? wakeupIn,
}) => PegRefreshDto(
  pegs: pegs,
  changed: const [],
  finished: finished,
  nextWakeupMs: wakeupIn == null
      ? null
      : BigInt.from(DateTime.now().add(wakeupIn).millisecondsSinceEpoch),
);

/// A peg-in row of 30 000 sats whose funding went out, started [age] ago.
PendingSwap _fundedRow(String localId, String orderId, {Duration? age}) =>
    PendingSwap(
      localId: localId,
      fromAsset: Asset.btc,
      toAsset: Asset.lbtc,
      sentAmount: BigInt.from(30000),
      estimatedReceivedAmount: BigInt.from(29000),
      destination: null,
      phase: PendingSwapPhase.broadcasted,
      createdAt: DateTime.now().subtract(age ?? const Duration(minutes: 5)),
      breezTxId: 'funding-$orderId',
      pegOrderId: orderId,
    );

String _blob(List<PendingSwap> rows) =>
    jsonEncode([for (final r in rows) r.toJson()]);

/// A core whose SideSwap connection opens.
FakeMoozeCore _core() {
  final core = FakeMoozeCore();
  core.answer<void>(#sideswapConnect, (_) {});
  core.answer<void>(#pegUntrack, (_) {});
  return core;
}

/// The core's providers on [core], with the app phase from [appStates].
List<Override> _overrides(FakeMoozeCore core, Stream<AppState> appStates) => [
  appStateProvider.overrideWith((ref) => appStates),
  moozeCoreProvider.overrideWith((ref) async => core),
  walletIdProvider.overrideWith((ref) async => _wallet),
  // The real orchestrator, without the audit database.
  pegOrchestratorProvider.overrideWith(
    (ref) => CorePegOrchestrator(
      session: ref.watch(coreSideswapSessionProvider),
      walletId: ref.watch(walletIdProvider.future),
    ),
  ),
];

void main() {
  group('the stored pegs', () {
    late FakeMoozeCore core;
    late StreamController<AppState> appStates;
    late ProviderContainer container;
    late List<LogEntry> logs;
    late StreamSubscription<LogEntry> logSub;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
      core = _core();
      appStates = StreamController<AppState>();
      container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          ..._overrides(core, appStates.stream),
        ],
      );
      logs = [];
      logSub = AppLoggerService().logStream
          .where((e) => e.tag == 'PegTracker')
          .listen(logs.add);
    });

    tearDown(() async {
      await logSub.cancel();
      container.dispose();
      await appStates.close();
    });

    /// Keeps the follow-up alive, as the app root does.
    void follow() => container.listen(pegFollowUpProvider, (_, _) {});

    Future<void> enter(WidgetTester tester, AppPhase phase) async {
      appStates.add(AppState(phase: phase));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 1));
      }
    }

    testWidgets('are restored once the app is ready, not before', (
      tester,
    ) async {
      core.returns<List<TrackedPegDto>>(#pegRestore, [_tracked('a')]);
      core.returns<PegRefreshDto>(#pegRefreshDue, _refresh([_tracked('a')]));
      core.returns<List<PegRecordDto>>(#pegList, [_record('a', 'pending')]);
      follow();

      await enter(tester, AppPhase.booting);
      expect(core.count(#pegRestore), 0);

      await enter(tester, AppPhase.ready);
      expect(core.count(#pegRestore), 1);
      expect(core.callsTo(#pegRestore).single.arg<String>('walletId'), _wallet);
      // The tracker polls them again.
      expect(core.count(#pegRefreshDue), 1);
      expect(core.unscripted, isEmpty);
    });

    testWidgets('a failed restore is logged and tried again, each wait '
        'twice the last', (tester) async {
      core.throws(#pegRestore, StateError('storage busy'), once: true);
      core.throws(#pegRestore, StateError('storage busy'), once: true);
      core.returns<List<TrackedPegDto>>(#pegRestore, const []);
      core.returns<PegRefreshDto>(#pegRefreshDue, _refresh(const []));
      core.returns<List<PegRecordDto>>(#pegList, const []);
      follow();

      await enter(tester, AppPhase.ready);
      expect(core.count(#pegRestore), 1);
      expect(logs.single.level, LogLevel.warning);
      expect(logs.single.message, contains('5 s'));

      await tester.pump(pegRestoreRetryDelay - const Duration(seconds: 1));
      expect(core.count(#pegRestore), 1);
      await tester.pump(const Duration(seconds: 1));
      expect(core.count(#pegRestore), 2);
      expect(logs, hasLength(2));
      expect(logs.last.message, contains('10 s'));

      await tester.pump(pegRestoreRetryDelay * 2 - const Duration(seconds: 1));
      expect(core.count(#pegRestore), 2);
      await tester.pump(const Duration(seconds: 1));
      expect(core.count(#pegRestore), 3);

      // Restored: no more tries, no more logs.
      await tester.pump(pegRestoreMaxRetryDelay * 2);
      expect(core.count(#pegRestore), 3);
      expect(logs, hasLength(2));
    });

    testWidgets('the wait between two tries stops growing at its cap', (
      tester,
    ) async {
      core.throws(#pegRestore, StateError('storage busy'));
      follow();

      await enter(tester, AppPhase.ready);
      // Tries at 0, 5, 15, 35, 75, 155 and 315 s; the wait after the
      // seventh would be 320 s.
      await tester.pump(const Duration(seconds: 614));
      expect(core.count(#pegRestore), 7);
      expect(logs.last.message, contains('300 s'));

      await tester.pump(const Duration(seconds: 1));
      expect(core.count(#pegRestore), 8);
      container.dispose();
    });

    testWidgets('no more tries once the app is no longer ready', (
      tester,
    ) async {
      core.throws(#pegRestore, StateError('storage busy'));
      follow();

      await enter(tester, AppPhase.ready);
      expect(core.count(#pegRestore), 1);
      await enter(tester, AppPhase.needsSetup);
      await tester.pump(pegRestoreMaxRetryDelay * 3);

      expect(core.count(#pegRestore), 1);
      expect(logs, hasLength(1));
    });

    group('settle the rows of funded pegs', () {
      List<PendingSwap> rows() => container.read(pendingSwapsProvider);

      void seed(List<PendingSwap> swaps) {
        container.read(pendingSwapsProvider.notifier).state = swaps;
      }

      testWidgets('at each update of the tracker', (tester) async {
        seed([
          _fundedRow('done', 'order-done'),
          _fundedRow('low', 'order-low'),
          _fundedRow('gone', 'order-gone'),
          _fundedRow('open', 'order-open'),
        ]);
        core.returns<List<TrackedPegDto>>(#pegRestore, [
          _tracked('order-open'),
        ]);
        core.returns<PegRefreshDto>(
          #pegRefreshDue,
          _refresh([
            _tracked('order-open'),
          ], wakeupIn: const Duration(minutes: 1)),
        );
        core.returns<List<PegRecordDto>>(#pegList, [
          _record('order-done', 'completed'),
          _record('order-low', 'insufficient_amount'),
          _record('order-gone', 'failed', error: 'Ordem não encontrada'),
          _record('order-open', 'pending'),
        ]);
        follow();

        await enter(tester, AppPhase.ready);
        await tester.pump(const Duration(milliseconds: 1));

        final byId = {for (final r in rows()) r.localId: r};
        // Completed: the history shows it now.
        expect(byId.containsKey('done'), isFalse);
        expect(byId['low']!.phase, PendingSwapPhase.needsAttention);
        expect(byId['low']!.errorMessage, isNull);
        expect(byId['gone']!.phase, PendingSwapPhase.needsAttention);
        expect(byId['gone']!.errorMessage, 'Ordem não encontrada');
        expect(byId['open']!.phase, PendingSwapPhase.broadcasted);

        // A row that needs attention is never evicted by time.
        await tester.pump(const Duration(minutes: 10));
        expect(rows().map((r) => r.localId), containsAll(['low', 'gone']));
        container.dispose();
      });

      testWidgets('not when the stored orders cannot be read', (tester) async {
        // Old enough that an empty list would take it out.
        seed([_fundedRow('done', 'order-done', age: const Duration(hours: 7))]);
        core.returns<List<TrackedPegDto>>(#pegRestore, const []);
        core.returns<PegRefreshDto>(#pegRefreshDue, _refresh(const []));
        core.throws(#pegList, StateError('storage busy'));
        follow();

        await enter(tester, AppPhase.ready);
        await tester.pump(const Duration(milliseconds: 1));

        expect(rows().single.phase, PendingSwapPhase.broadcasted);
      });
    });
  });

  // A peg-in left running when the app stopped, older than the six hours
  // after which a row used to go: once the app is ready, the row shows the
  // tracker's progress, then the end SideSwap gave it.
  testWidgets('a peg in flight at a restart shows its progress, then a '
      'deposit below the minimum shows on the home list', (tester) async {
    final t = lookupAppLocalizations(const Locale('pt'));
    final core = _core();
    core.returns<List<TrackedPegDto>>(#pegRestore, [_tracked('order-1')]);
    core.returns<PegRefreshDto>(
      #pegRefreshDue,
      _refresh([
        _tracked('order-1', confirmations: 3),
      ], wakeupIn: const Duration(seconds: 30)),
      once: true,
    );
    final low = _tracked('order-1', phase: PegPhaseDto.insufficientAmount);
    core.returns<PegRefreshDto>(
      #pegRefreshDue,
      _refresh([low], finished: [low]),
    );
    core.returns<List<PegRecordDto>>(#pegList, [
      _record('order-1', 'pending'),
    ], once: true);
    core.returns<List<PegRecordDto>>(#pegList, [
      _record('order-1', 'pending'),
    ], once: true);
    core.returns<List<PegRecordDto>>(#pegList, [
      _record('order-1', 'insufficient_amount'),
    ]);
    final row = _fundedRow('local-1', 'order-1', age: const Duration(hours: 7));

    final app = await pumpApp(
      tester,
      home: const Scaffold(
        body: SingleChildScrollView(child: TransactionList()),
      ),
      // The balance hidden, as it starts.
      preferences: {
        'pending_swaps_v1': _blob([row]),
      },
      overrides: [
        ..._overrides(
          core,
          Stream.value(const AppState(phase: AppPhase.ready)),
        ),
        v2LegacyTransactionsProvider.overrideWith(
          (ref) => Stream.value(const <Transaction>[]),
        ),
      ],
      before: (c) => c.listen(pegFollowUpProvider, (_, _) {}),
    );
    await app.settle(tester);

    expect(core.count(#pegRestore), 1);
    expect(
      find.text(t.pending_swap_status_peg_detected(3, 102)),
      findsOneWidget,
    );

    await tester.pump(const Duration(seconds: 31));
    await app.settle(tester);

    expect(
      app.read(pendingSwapsProvider).single.phase,
      PendingSwapPhase.needsAttention,
    );
    expect(find.text(t.pending_swap_needs_attention_title), findsOneWidget);
    expect(find.text(t.pending_swap_status_below_minimum), findsOneWidget);
    await app.close(tester);
  });
}
