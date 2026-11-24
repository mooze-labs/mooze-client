import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart' hide State;
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/outgoing_operation.dart';
import 'package:mooze_mobile/features/swap/di/providers/peg_providers.dart';
import 'package:mooze_mobile/features/swap/domain/entities/peg.dart';
import 'package:mooze_mobile/features/swap/domain/entities/peg_error.dart';
import 'package:mooze_mobile/features/swap/domain/usecases/peg_orchestrator.dart';
import 'package:mooze_mobile/features/swap/domain/usecases/peg_tracker.dart';
import 'package:mooze_mobile/features/swap/presentation/helpers/peg_swap_helper.dart';
import 'package:mooze_mobile/features/swap/presentation/providers/peg_execution_provider.dart';
import 'package:mooze_mobile/features/swap/presentation/screens/swap_success_screen.dart';
import 'package:mooze_mobile/features/swap/presentation/utils/post_swap_refresh.dart';
import 'package:mooze_mobile/features/swap/presentation/widgets/btc_lbtc_confirm_bottom_sheet.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/outgoing_operations_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/pending_swaps_provider.dart';
import 'package:mooze_mobile/infra/core/core_operations_repository.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/fake_peg_orchestrator.dart';
import '../../../support/log_capture.dart';
import '../../../support/pump_app.dart';

/// The peg-out the user confirms: 30 000 sats.
final _quote = PegQuote(
  direction: PegDirection.pegOut,
  amountSat: BigInt.from(30000),
  networkFeeSat: BigInt.from(26),
  serviceFeeSat: BigInt.from(30),
  minimumSat: BigInt.from(25000),
);

PegOrder _order(String id) => PegOrder(
  orderId: id,
  direction: PegDirection.pegOut,
  depositAddress: 'lq1-deposit',
  payoutAddress: 'bc1-own',
  createdAt: DateTime(2026, 11, 22),
);

/// The core tracker, recorded.
class _Tracker implements PegTracker {
  final tracked = <TrackedPeg>[];
  var restores = 0;

  /// When set, [restore] and [track] throw it.
  Object? failure;

  @override
  Stream<List<TrackedPeg>> get pegs => const Stream.empty();

  @override
  List<TrackedPeg> get current => tracked;

  @override
  Future<void> restore() async {
    restores++;
    if (failure case final failure?) throw failure;
  }

  @override
  void track(TrackedPeg peg) {
    if (failure case final failure?) throw failure;
    tracked.add(peg);
  }

  @override
  void untrack(String orderId) {}

  @override
  void dispose() {}
}

/// The wallet updates that follow a peg, counted.
class _Effects implements PostSwapEffects {
  var refreshes = 0;

  @override
  void applyOptimisticBalance({
    required String sendAssetId,
    required int sendAmountSat,
    required String receiveAssetId,
    required int receiveAmountSat,
  }) {}

  @override
  void refresh() => refreshes++;
}

/// The operation journal, its reads counted.
class _Journal implements OperationsRepository {
  var reads = 0;

  /// When set, [list] throws it.
  Object? failure;

  @override
  Future<List<OutgoingOperation>> list() async {
    reads++;
    if (failure case final failure?) throw failure;
    return const [];
  }

  @override
  Future<List<OutgoingOperation>> check(ChainId wallet) async => const [];

  @override
  Future<OutgoingOperation> rebroadcast(String localId) =>
      throw UnimplementedError();

  @override
  Future<int> unreadableCount() async => 0;
}

/// The swap screen, as far as a peg needs it: a button that opens the
/// confirm sheet of [_quote].
class _PegHost extends ConsumerWidget {
  const _PegHost(this.outcomes);

  final List<String> outcomes;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () => PegSwapHelper(context, ref).executeSwap(
            amount: _quote.amountSat,
            fromAsset: Asset.lbtc,
            toAsset: Asset.btc,
            quote: _quote,
            onSuccess: () => outcomes.add('success'),
            onError: () => outcomes.add('error'),
          ),
          child: const Text('peg'),
        ),
      ),
    );
  }
}

class _Peg {
  _Peg(this.app, this.orchestrator, this.tracker, this.effects, this.journal);

  final TestApp app;
  final FakePegOrchestrator orchestrator;
  final _Tracker tracker;
  final _Effects effects;
  final _Journal journal;

  List<PendingSwap> get rows => app.read(pendingSwapsProvider);
}

void main() {
  final t = lookupAppLocalizations(const Locale('pt'));
  final sheetTitle = find.byType(BtcLbtcConfirmBottomSheet);

  /// The confirm sheet of a peg-out of 30 000 sats, open on the host at
  /// `/swap`, with [execute] as the core's answer.
  Future<_Peg> sheet(
    WidgetTester tester, {
    required Future<Either<PegError, PegExecution>> Function() execute,
    List<String>? outcomes,
    GlobalKey<NavigatorState>? navigatorKey,
  }) async {
    final orchestrator = FakePegOrchestrator()..onExecute = (_, _) => execute();
    final tracker = _Tracker();
    final effects = _Effects();
    final journal = _Journal();
    final app = await pumpApp(
      tester,
      initialLocation: '/swap',
      routes: [
        GoRoute(path: '/swap', builder: (_, _) => _PegHost(outcomes ?? [])),
      ],
      stubs: const ['/', '/home'],
      size: const Size(1400, 1400),
      navigatorKey: navigatorKey,
      overrides: [
        pegOrchestratorProvider.overrideWithValue(orchestrator),
        pegTrackerProvider.overrideWith((ref) async => tracker),
        postSwapEffectsProvider.overrideWithValue(effects),
        operationsRepositoryProvider.overrideWithValue(journal),
      ],
    );
    await app.settle(tester);
    await tester.tap(find.text('peg'));
    await app.settle(tester);
    expect(sheetTitle, findsOneWidget);
    return _Peg(app, orchestrator, tracker, effects, journal);
  }

  Future<void> confirm(WidgetTester tester, _Peg peg) async {
    await slideToConfirm(tester);
    await peg.app.settle(tester);
  }

  group('a peg funding whose outcome is unknown', () {
    testWidgets('shows as checking, is never evicted, and offers no retry', (
      tester,
    ) async {
      final outcomes = <String>[];
      final peg = await sheet(
        tester,
        outcomes: outcomes,
        execute: () async => Right(
          PegExecution(
            order: _order('order-1'),
            fundingTxId: 'funding-tx',
            outcomeUnknown: true,
          ),
        ),
      );

      await confirm(tester, peg);

      expect(sheetTitle, findsNothing);
      expect(find.text(t.peg_unknown_body), findsOneWidget);
      expect(find.byType(SnackBarAction), findsNothing);
      expect(find.byType(SwapSuccessScreen), findsNothing);
      expect(outcomes, ['error']);
      final row = peg.rows.single;
      expect(row.phase, PendingSwapPhase.unknown);
      expect(row.pegOrderId, 'order-1');
      expect(row.breezTxId, 'funding-tx');
      // The core tracks it: its deposit may show up.
      expect(peg.tracker.tracked.single.orderId, 'order-1');
      // The journal record of the funding now gates a new spend, and the
      // row is checked against the stored orders until it settles.
      expect(peg.journal.reads, greaterThan(0));
      expect(peg.orchestrator.storedReads, greaterThan(0));

      await tester.pump(const Duration(seconds: 9));
      expect(peg.rows.single.phase, PendingSwapPhase.unknown);
      await peg.app.close(tester);
    });

    testWidgets('a PegUnknownOutcome from the core is unknown, not failed', (
      tester,
    ) async {
      final peg = await sheet(
        tester,
        execute: () async => const Left(
          PegUnknownOutcome(
            stage: 'core',
            detail: 'timeout',
            orderId: 'order-2',
          ),
        ),
      );

      await confirm(tester, peg);
      await tester.pump(const Duration(seconds: 9));

      final row = peg.rows.single;
      expect(row.phase, PendingSwapPhase.unknown);
      expect(row.pegOrderId, 'order-2');
      expect(find.byType(SnackBarAction), findsNothing);
      await peg.app.close(tester);
    });

    // Nothing was sent: the peg fails like a refusal, with its own text in
    // the user's language.
    testWidgets('an order SideSwap reports with other addresses fails, and '
        'says so', (tester) async {
      final outcomes = <String>[];
      final peg = await sheet(
        tester,
        outcomes: outcomes,
        execute: () async => const Left(PegAddressMismatch()),
      );

      await confirm(tester, peg);

      expect(sheetTitle, findsNothing);
      expect(find.text(t.peg_address_mismatch_body), findsOneWidget);
      expect(find.text(t.peg_unknown_body), findsNothing);
      expect(outcomes, ['error']);
      expect(peg.rows.single.phase, PendingSwapPhase.failed);
      expect(peg.tracker.tracked, isEmpty);
      await peg.app.close(tester);
    });

    testWidgets('a refusal still fails, and its row goes after 8 s', (
      tester,
    ) async {
      final peg = await sheet(
        tester,
        execute: () async => const Left(PegProviderRejected('refused')),
      );

      await confirm(tester, peg);
      expect(peg.rows.single.phase, PendingSwapPhase.failed);

      await tester.pump(const Duration(seconds: 9));
      expect(peg.rows, isEmpty);
      await peg.app.close(tester);
    });
  });

  // Before, the bookkeeping ran only while the screen that opened the sheet
  // was still there: with it gone, the row stayed "broadcasting" and the
  // tracker never heard of the order.
  testWidgets('with the screen gone before the answer, the row, the tracker '
      'and the balances are still updated', (tester) async {
    final answer = Completer<Either<PegError, PegExecution>>();
    final peg = await sheet(tester, execute: () => answer.future);
    await confirm(tester, peg);
    expect(peg.rows.single.phase, PendingSwapPhase.broadcasting);

    peg.app.router.go('/home');
    await peg.app.settle(tester);
    expect(find.byType(_PegHost), findsNothing);
    answer.complete(
      Right(PegExecution(order: _order('order-3'), fundingTxId: 'tx-3')),
    );
    await peg.app.settle(tester);

    final row = peg.rows.single;
    expect(row.phase, PendingSwapPhase.broadcasted);
    expect(row.breezTxId, 'tx-3');
    expect(row.pegOrderId, 'order-3');
    expect(peg.tracker.tracked.single.orderId, 'order-3');
    expect(peg.effects.refreshes, 1);
    await peg.app.close(tester);
  });

  group('the sheet', () {
    testWidgets('while the peg runs, no tap outside, drag or back closes it, '
        'and its close button is off', (tester) async {
      final answer = Completer<Either<PegError, PegExecution>>();
      final peg = await sheet(tester, execute: () => answer.future);
      await confirm(tester, peg);

      await tester.tapAt(const Offset(10, 10));
      await peg.app.settle(tester);
      expect(sheetTitle, findsOneWidget);
      await tester.drag(
        find.widgetWithIcon(IconButton, Icons.close),
        const Offset(0, 900),
      );
      await peg.app.settle(tester);
      expect(sheetTitle, findsOneWidget);
      await tester.binding.handlePopRoute();
      await peg.app.settle(tester);
      expect(sheetTitle, findsOneWidget);
      final close = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.close),
      );
      expect(close.onPressed, isNull);

      answer.complete(const Left(PegProviderRejected('refused')));
      await peg.app.settle(tester);
      expect(sheetTitle, findsNothing);
      expect(find.byType(_PegHost), findsOneWidget);
      await peg.app.close(tester);
    });

    testWidgets('with a route on top when the answer comes, only the sheet '
        'closes', (tester) async {
      final navigatorKey = GlobalKey<NavigatorState>();
      final answer = Completer<Either<PegError, PegExecution>>();
      final peg = await sheet(
        tester,
        navigatorKey: navigatorKey,
        execute: () => answer.future,
      );
      await confirm(tester, peg);
      unawaited(
        navigatorKey.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('on top')),
          ),
        ),
      );
      await peg.app.settle(tester);

      answer.complete(const Left(PegProviderRejected('refused')));
      await peg.app.settle(tester);

      expect(find.text('on top'), findsOneWidget);
      navigatorKey.currentState!.pop();
      await peg.app.settle(tester);
      expect(sheetTitle, findsNothing);
      expect(find.byType(_PegHost), findsOneWidget);
      await peg.app.close(tester);
    });

    testWidgets('its close button closes it before any peg', (tester) async {
      final peg = await sheet(
        tester,
        execute: () async => const Left(PegProviderRejected('refused')),
      );

      await tester.tap(find.widgetWithIcon(IconButton, Icons.close));
      await peg.app.settle(tester);

      expect(sheetTitle, findsNothing);
      expect(peg.orchestrator.executions, 0);
      expect(peg.rows, isEmpty);
      await peg.app.close(tester);
    });
  });

  testWidgets('one peg at a time', (tester) async {
    final answer = Completer<Either<PegError, PegExecution>>();
    final peg = await sheet(tester, execute: () => answer.future);
    await confirm(tester, peg);

    final second = await peg.app
        .read(pegExecutionProvider.notifier)
        .run(
          peg.orchestrator,
          PegTerms(
            direction: PegDirection.pegOut,
            amountSat: BigInt.from(30000),
            estimatedReceiveSat: BigInt.from(29944),
          ),
        );

    expect(second.isLeft(), isTrue);
    expect(peg.orchestrator.executions, 1);
    expect(peg.rows, hasLength(1));
    answer.complete(const Left(PegProviderRejected('refused')));
    await peg.app.settle(tester);
    await peg.app.close(tester);
  });

  group('the unknown rows reconciler', () {
    late ProviderContainer container;
    late FakePegOrchestrator orchestrator;
    late _Tracker tracker;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
      orchestrator = FakePegOrchestrator();
      tracker = _Tracker();
      container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          pegOrchestratorProvider.overrideWithValue(orchestrator),
          pegTrackerProvider.overrideWith((ref) async => tracker),
        ],
      );
    });

    tearDown(() => container.dispose());

    String unknownRow({String? orderId}) {
      final rows = container.read(pendingSwapsProvider.notifier);
      final id = rows.start(
        fromAsset: Asset.lbtc,
        toAsset: Asset.btc,
        sentAmount: BigInt.from(30000),
        estimatedReceivedAmount: BigInt.from(29000),
      );
      rows.markUnknown(id, pegOrderId: orderId);
      return id;
    }

    PendingSwapPhase phaseOf(String id) => container
        .read(pendingSwapsProvider)
        .firstWhere((s) => s.localId == id)
        .phase;

    testWidgets('settles a row on proof, and checks again until it is', (
      tester,
    ) async {
      final proven = unknownRow(orderId: 'gone');
      final open = unknownRow(orderId: 'open');
      orchestrator.stored = [
        StoredPeg(
          orderId: 'gone',
          direction: PegDirection.pegOut,
          amountSat: BigInt.from(30000),
          createdAt: DateTime.now(),
          status: StoredPegStatus.failed,
        ),
        StoredPeg(
          orderId: 'open',
          direction: PegDirection.pegOut,
          amountSat: BigInt.from(30000),
          createdAt: DateTime.now(),
          status: StoredPegStatus.pending,
          fundingTxId: 'open-tx',
        ),
      ];

      container.read(unknownPegReconcilerProvider);
      await tester.pump();

      // The core's tracking resumed first: it fails an order whose
      // funding the journal proved unsent.
      expect(tracker.restores, 1);
      expect(phaseOf(proven), PendingSwapPhase.failed);
      expect(phaseOf(open), PendingSwapPhase.unknown);

      orchestrator.stored = [
        StoredPeg(
          orderId: 'open',
          direction: PegDirection.pegOut,
          amountSat: BigInt.from(30000),
          createdAt: DateTime.now(),
          status: StoredPegStatus.completed,
          fundingTxId: 'open-tx',
        ),
      ];
      await tester.pump(unknownPegCheckInterval);
      await tester.pump();

      expect(phaseOf(open), PendingSwapPhase.broadcasted);
      expect(tracker.restores, 2);
      final reads = orchestrator.storedReads;
      // Nothing unknown left: no more checks.
      await tester.pump(unknownPegCheckInterval * 3);
      expect(orchestrator.storedReads, reads);
      container.dispose();
      await tester.pump(const Duration(seconds: 9));
    });

    testWidgets('leaves the rows when the stored orders cannot be read', (
      tester,
    ) async {
      final row = unknownRow();
      orchestrator.storedError = const PegCoreFailure('core closed');
      final logs = LogCapture();

      container.read(unknownPegReconcilerProvider);
      await tester.pump();

      expect(phaseOf(row), PendingSwapPhase.unknown);
      expect(
        logs.seen('PegExecution').map((e) => e.message),
        contains('stored pegs unreadable'),
      );
      container.dispose();
    });

    testWidgets('settles the rows when the tracking cannot resume, and logs '
        'it', (tester) async {
      final proven = unknownRow(orderId: 'gone');
      tracker.failure = StateError('sideswap down');
      orchestrator.stored = [
        StoredPeg(
          orderId: 'gone',
          direction: PegDirection.pegOut,
          amountSat: BigInt.from(30000),
          createdAt: DateTime.now(),
          status: StoredPegStatus.failed,
        ),
      ];
      final logs = LogCapture();

      container.read(unknownPegReconcilerProvider);
      await tester.pump();

      expect(phaseOf(proven), PendingSwapPhase.failed);
      final [entry] = logs.seen('PegExecution', level: LogLevel.warning);
      expect(entry.message, 'peg tracking not resumed');
      container.dispose();
      // The failed row's removal timer.
      await tester.pump(const Duration(seconds: 9));
    });
  });

  group('a peg that went out', () {
    late FakePegOrchestrator orchestrator;
    late _Tracker tracker;
    late _Journal journal;
    late ProviderContainer container;

    final terms = PegTerms(
      direction: PegDirection.pegOut,
      amountSat: BigInt.from(30000),
      estimatedReceiveSat: BigInt.from(29000),
    );

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      orchestrator = FakePegOrchestrator();
      tracker = _Tracker();
      journal = _Journal();
      container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          pegOrchestratorProvider.overrideWithValue(orchestrator),
          pegTrackerProvider.overrideWith((ref) async => tracker),
          postSwapEffectsProvider.overrideWithValue(_Effects()),
          operationsRepositoryProvider.overrideWithValue(journal),
        ],
      );
      addTearDown(container.dispose);
    });

    test('stands when the tracker cannot take it, which is logged', () async {
      orchestrator.onExecute = (_, _) async => Right(
        PegExecution(order: _order('order-1'), fundingTxId: 'funding-tx'),
      );
      tracker.failure = StateError('tracker closed');
      final logs = LogCapture();

      final result = await container
          .read(pegExecutionProvider.notifier)
          .run(orchestrator, terms);

      expect(result.isRight(), isTrue);
      expect(
        container.read(pendingSwapsProvider).single.phase,
        PendingSwapPhase.broadcasted,
      );
      final [entry] = await logs.of('PegExecution', level: LogLevel.warning);
      expect(entry.message, 'peg not handed to the tracker');
    });

    test('stays unknown when the journal cannot be read again, which is '
        'logged', () async {
      orchestrator.onExecute = (_, _) async =>
          const Left(PegUnknownOutcome(stage: 'execute', detail: 'timeout'));
      journal.failure = StateError('core closed');
      final logs = LogCapture();

      await container
          .read(pegExecutionProvider.notifier)
          .run(orchestrator, terms);

      expect(
        container.read(pendingSwapsProvider).single.phase,
        PendingSwapPhase.unknown,
      );
      final messages = (await logs.of(
        'PegExecution',
        level: LogLevel.warning,
      )).map((e) => e.message);
      expect(messages, contains('journal not reloaded after an unknown peg'));
    });
  });
}
