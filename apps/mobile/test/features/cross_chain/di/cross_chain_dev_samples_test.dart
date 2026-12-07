import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show clockProvider;
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_dev_samples.dart';
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_preview.dart';
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_providers.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_network.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_transfer.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_failure.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/providers/history/cross_chain_history_provider.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/providers/transfer/cross_chain_transfer_actions.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/screens/transfer/cross_chain_transfer_screen.dart';
import 'package:mooze_mobile/features/cross_chain/routes.dart';
import 'package:mooze_mobile/features/settings/presentation/widgets/developer/cross_chain_samples_section.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

import '../../../support/fake_clock.dart';
import '../../../support/pump_app.dart';
import '../support/fake_cross_chain.dart';
import '../support/tracking_harness.dart';

final _t = lookupAppLocalizations(const Locale('pt'));

const _unitsPerUsdt = 100000000;

void main() {
  late FakeClock clock;

  setUp(() => clock = FakeClock());

  ProviderContainer containerWith({
    FakeCrossChainRepository? repository,
    FakeCrossChainTracker? tracker,
    bool onNetwork = true,
    void Function()? onTrackerCreated,
  }) {
    final tracking = tracker ?? FakeCrossChainTracker();
    final container = ProviderContainer(
      overrides: [
        ...trackingOverrides(
          repository: repository ?? FakeCrossChainRepository(),
          tracker: tracking,
        ),
        crossChainOnNetworkProvider.overrideWithValue(onNetwork),
        crossChainTrackerProvider.overrideWith((ref) async {
          onTrackerCreated?.call();
          return tracking;
        }),
        clockProvider.overrideWithValue(clock),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  CrossChainDevSamples samplesOf(ProviderContainer container) =>
      container.read(crossChainDevSamplesProvider.notifier);

  /// Every text of [transfer] that names an address or a transaction.
  List<String> placesOf(CrossChainTransfer transfer) => [
    transfer.counterpartyAddress,
    ?transfer.depositAddress,
    ?transfer.refundAddress,
    ?transfer.fundingTxid,
    ?transfer.depositHash,
    ?transfer.settleHash,
  ];

  group('the examples', () {
    test('of sends pay USDT-Liquid out as USDT and USDC on 7 networks, '
        'one per phase the lists show', () {
      final container = containerWith();
      samplesOf(container).addSends();
      final sends = container.read(crossChainDevSamplesProvider);

      expect(sends, hasLength(7));
      expect(sends.map((t) => t.direction).toSet(), {CrossChainDirection.send});
      expect(sends.map((t) => t.network).toSet(), hasLength(7));
      expect(sends.map((t) => t.coin).toSet(), {
        CrossChainCoin.usdt,
        CrossChainCoin.usdc,
      });
      expect(
        sends.map((t) => t.phase).toSet(),
        containsAll([
          CrossChainPhase.processing,
          CrossChainPhase.sending,
          CrossChainPhase.needsAttention,
          CrossChainPhase.completed,
          CrossChainPhase.refunded,
          CrossChainPhase.failed,
        ]),
      );
      for (final send in sends) {
        expect(send.isTerminal, send.phase.isTerminal, reason: send.id);
        // What the wallet paid, in USDT-Liquid units and as SideShift's
        // decimal.
        expect(
          send.amountUnits,
          int.parse(send.depositAmount!) * _unitsPerUsdt,
          reason: send.id,
        );
        expect(send.settleAmount, isNotNull, reason: send.id);
        expect(send.createdAt.isBefore(clock.now()), isTrue, reason: send.id);
      }
    });

    test('of receives bring USDT and USDC from 8 networks into the wallet, '
        'one per phase the lists show', () {
      final container = containerWith();
      samplesOf(container).addReceives();
      final receives = container.read(crossChainDevSamplesProvider);

      expect(receives, hasLength(8));
      expect(receives.map((t) => t.direction).toSet(), {
        CrossChainDirection.receive,
      });
      expect(receives.map((t) => t.network).toSet(), hasLength(8));
      expect(receives.map((t) => t.coin).toSet(), {
        CrossChainCoin.usdt,
        CrossChainCoin.usdc,
      });
      expect(
        receives.map((t) => t.phase).toSet(),
        containsAll([
          CrossChainPhase.awaitingDeposit,
          CrossChainPhase.depositDetected,
          CrossChainPhase.sending,
          CrossChainPhase.needsAttention,
          CrossChainPhase.refunding,
          CrossChainPhase.completed,
          CrossChainPhase.expired,
        ]),
      );
      for (final receive in receives) {
        expect(receive.isTerminal, receive.phase.isTerminal);
        switch (receive.phase) {
          case CrossChainPhase.awaitingDeposit || CrossChainPhase.expired:
            // Nothing came in: no amount yet.
            expect(receive.depositAmount, isNull, reason: receive.id);
            expect(receive.amountUnits, isNull, reason: receive.id);
          case CrossChainPhase.completed:
            expect(receive.amountUnits, 981 * _unitsPerUsdt);
          case CrossChainPhase.needsAttention:
            // The refund waits for an address: the details ask for one.
            expect(receive.needsRefundAddress, isTrue);
          default:
            expect(receive.amountUnits, isNull, reason: receive.id);
        }
      }
      // A memo network shows its memo.
      expect(
        receives
            .singleWhere((t) => t.network == CrossChainNetwork.stellar)
            .depositMemo,
        isNotNull,
      );
    });

    test('name places that no network accepts', () {
      final container = containerWith();
      samplesOf(container)
        ..addSends()
        ..addReceives();
      final rules = FakeCrossChainAddressRules();

      for (final transfer in container.read(crossChainDevSamplesProvider)) {
        for (final place in placesOf(transfer)) {
          expect(place, startsWith('EXEMPLO-'), reason: transfer.id);
          expect(rules.candidates(place), isEmpty, reason: place);
        }
      }
    });

    test('add up on every tap, with ids of their own, most recent first', () {
      final container = containerWith();
      samplesOf(container)
        ..addSends()
        ..addSends()
        ..addReceives();
      final all = container.read(crossChainDevSamplesProvider);

      expect(all, hasLength(22));
      expect(all.map((t) => t.id).toSet(), hasLength(22));
      expect(all.every((t) => isCrossChainDevSample(t.id)), isTrue);
      for (var i = 1; i < all.length; i++) {
        expect(
          all[i - 1].createdAt.isBefore(all[i].createdAt),
          isFalse,
          reason: '${all[i - 1].id} before ${all[i].id}',
        );
      }

      samplesOf(container).clear();
      expect(container.read(crossChainDevSamplesProvider), isEmpty);
    });

    test('change only the example an action names', () {
      final container = containerWith();
      samplesOf(container).addReceives();
      CrossChainTransfer inPhase(CrossChainPhase phase) => container
          .read(crossChainDevSamplesProvider)
          .firstWhere((t) => t.phase == phase);
      final waiting = inPhase(CrossChainPhase.awaitingDeposit);
      final stuck = inPhase(CrossChainPhase.needsAttention);
      clock.advance(const Duration(minutes: 1));

      final cancelled = samplesOf(container).cancel(waiting.id)!;
      expect(cancelled.phase, CrossChainPhase.expired);
      expect(cancelled.isTerminal, isTrue);
      expect(cancelled.updatedAt, clock.now());

      final refunding = samplesOf(
        container,
      ).setRefundAddress(stuck.id, evmAddress)!;
      expect(refunding.phase, CrossChainPhase.refunding);
      expect(refunding.refundAddress, evmAddress);
      expect(refunding.needsRefundAddress, isFalse);

      final now = container.read(crossChainDevSamplesProvider);
      expect(now, hasLength(8));
      expect(
        now.where((t) => t.id == waiting.id).single.phase,
        CrossChainPhase.expired,
      );
      expect(samplesOf(container).cancel('dev-sample-missing'), isNull);
      expect(samplesOf(container).cancel(tronAddress), isNull);
    });
  });

  test('only the ids of the examples read as examples', () {
    expect(isCrossChainDevSample('dev-sample-0-3'), isTrue);
    expect(
      isCrossChainDevSample('6f1c3a4e-1b2c-4d5e-8f90-123456789abc'),
      isFalse,
    );
    expect(isCrossChainDevSample('preview-1'), isFalse);
  });

  group('the history', () {
    test('lists the examples with the tracked transfers, most recent '
        'first', () async {
      final tracked = fakeTransfer(
        id: 'tracked',
        createdAt: clock.now().subtract(const Duration(minutes: 4)),
      );
      final container = containerWith(
        tracker: FakeCrossChainTracker([tracked]),
      );
      container.listen(crossChainHistoryProvider, (_, _) {});
      await container.read(crossChainTransfersProvider.future);
      samplesOf(container).addSends();

      final rows = container.read(crossChainHistoryProvider);
      final ids = rows.map((t) => t.id).toList();
      expect(rows, hasLength(8));
      // Created 3 and 7 minutes ago, around the tracked one.
      expect(ids.indexOf('tracked'), 1);
      expect(container.read(crossChainTransferProvider('tracked')), tracked);
    });

    test('lists the examples on a test network, and never starts the '
        'tracker there', () async {
      var trackers = 0;
      final container = containerWith(
        onNetwork: false,
        onTrackerCreated: () => trackers++,
      );
      container.listen(crossChainHistoryProvider, (_, _) {});
      expect(container.read(crossChainHistoryProvider), isEmpty);

      samplesOf(container).addReceives();
      final rows = container.read(crossChainHistoryProvider);
      expect(rows, hasLength(8));

      final id = rows.first.id;
      expect(container.read(crossChainTransferProvider(id))?.id, id);
      await Future<void>.delayed(Duration.zero);
      expect(trackers, 0);
    });
  });

  group('the actions of the details on an example', () {
    late FakeCrossChainRepository repository;
    late FakeCrossChainTracker tracker;
    late ProviderContainer container;

    setUp(() {
      repository = FakeCrossChainRepository();
      tracker = FakeCrossChainTracker();
      container = containerWith(repository: repository, tracker: tracker);
      samplesOf(container).addReceives();
    });

    CrossChainTransfer inPhase(CrossChainPhase phase) => container
        .read(crossChainDevSamplesProvider)
        .firstWhere((t) => t.phase == phase);

    CrossChainTransferActions actionsOf(String id) {
      container.listen(crossChainTransferActionsProvider(id), (_, _) {});
      return container.read(crossChainTransferActionsProvider(id).notifier);
    }

    test('a cancel expires it, without the repository or the '
        'tracker', () async {
      final id = inPhase(CrossChainPhase.awaitingDeposit).id;

      final result = await actionsOf(id).cancel();

      expect(result, isA<CrossChainActionDone>());
      expect(
        (result! as CrossChainActionDone).transfer.phase,
        CrossChainPhase.expired,
      );
      expect(
        container.read(crossChainTransferProvider(id))?.phase,
        CrossChainPhase.expired,
      );
      expect(repository.calls, isEmpty);
      expect(tracker.current, isEmpty);
    });

    test('a refund address is checked on its network, then starts the '
        'refund, without the repository', () async {
      final stuck = inPhase(CrossChainPhase.needsAttention);
      final actions = actionsOf(stuck.id);

      final refused = await actions.sendRefundAddress(
        network: stuck.network,
        address: tronAddress,
      );
      expect(refused, isA<CrossChainActionInvalid>());

      final done = await actions.sendRefundAddress(
        network: stuck.network,
        address: evmAddress,
      );
      expect(done, isA<CrossChainActionDone>());
      expect(
        container.read(crossChainTransferProvider(stuck.id))?.phase,
        CrossChainPhase.refunding,
      );
      expect(repository.calls, isEmpty);
      expect(tracker.current, isEmpty);
    });

    test('a removed example is refused as unknown', () async {
      final id = inPhase(CrossChainPhase.awaitingDeposit).id;
      final actions = actionsOf(id);
      samplesOf(container).clear();

      final result = await actions.cancel();

      expect(result, isA<CrossChainActionRefused>());
      expect(
        (result! as CrossChainActionRefused).failure.code,
        CrossChainErrorCode.notFound,
      );
      expect(repository.calls, isEmpty);
    });
  });

  testWidgets('the details of an example open without asking the tracker, '
      'and its cancel ends it as expired', (tester) async {
    final repository = FakeCrossChainRepository();
    final tracker = FakeCrossChainTracker();
    late String id;
    final app = await pumpApp(
      tester,
      clock: clock,
      routes: [
        GoRoute(
          path: '/transfer',
          builder: (_, _) => CrossChainTransferScreen(transferId: id),
        ),
      ],
      home: const SizedBox.shrink(),
      overrides: trackingOverrides(repository: repository, tracker: tracker),
      before: (container) {
        container.read(crossChainDevSamplesProvider.notifier).addReceives();
        id = container
            .read(crossChainDevSamplesProvider)
            .firstWhere((t) => t.phase == CrossChainPhase.awaitingDeposit)
            .id;
      },
    );
    app.router.push('/transfer');
    await app.settle(tester);

    expect(find.text(_t.cross_chain_phase_awaiting_deposit), findsWidgets);
    expect(tracker.refreshes, 0);

    final cancel = find.byKey(const ValueKey('cross_chain_cancel'));
    await tester.ensureVisible(cancel);
    await tester.pump();
    await tester.tap(cancel);
    await app.settle(tester);
    await tester.tap(find.text(_t.cross_chain_transfer_cancel_confirm));
    await app.settle(tester);

    expect(find.text(_t.cross_chain_transfer_cancel_done), findsOneWidget);
    expect(find.text(_t.cross_chain_phase_expired), findsWidgets);
    expect(repository.calls, isEmpty);
    await app.close(tester);
  });

  group('the developer section', () {
    Future<TestApp> open(WidgetTester tester) async {
      final app = await pumpApp(
        tester,
        clock: clock,
        home: const Scaffold(
          body: SingleChildScrollView(child: CrossChainSamplesSection()),
        ),
        stubs: ['/transactions-history'],
      );
      await app.settle(tester);
      return app;
    }

    Finder row(String key) =>
        find.byKey(ValueKey('developer_cross_chain_$key'));

    testWidgets('adds sends and receives, and opens the history', (
      tester,
    ) async {
      final app = await open(tester);
      expect(
        find.text(_t.developer_action_cross_chain_clear_subtitle(0)),
        findsOneWidget,
      );

      await tester.tap(row('sends'));
      await tester.pump();
      expect(find.text(_t.developer_cross_chain_samples_added), findsOneWidget);
      await tester.tap(row('receives'));
      await app.settle(tester);

      expect(app.read(crossChainDevSamplesProvider), hasLength(15));
      expect(
        find.text(_t.developer_action_cross_chain_clear_subtitle(15)),
        findsOneWidget,
      );

      await tester.tap(find.text(_t.developer_cross_chain_open_history));
      await app.settle(tester);
      expect(app.stubs.last, '/transactions-history');
      await app.close(tester);
    });

    testWidgets('removes them, and offers no removal when there are '
        'none', (tester) async {
      final app = await open(tester);

      await tester.tap(row('clear'));
      await tester.pump();
      expect(find.text(_t.developer_cross_chain_samples_cleared), findsNothing);

      await tester.tap(row('sends'));
      await tester.pump();
      await tester.tap(row('clear'));
      await tester.pump();

      expect(app.read(crossChainDevSamplesProvider), isEmpty);
      expect(
        find.text(_t.developer_cross_chain_samples_cleared),
        findsOneWidget,
      );
      await app.close(tester);
    });
  });

  group('the demo section', () {
    Future<TestApp> open(WidgetTester tester) async {
      final app = await pumpApp(
        tester,
        clock: clock,
        home: const Scaffold(
          body: SingleChildScrollView(child: CrossChainDemoSection()),
        ),
        stubs: [CrossChainPaths.receive, CrossChainPaths.send],
      );
      await app.settle(tester);
      return app;
    }

    Finder row(String key) =>
        find.byKey(ValueKey('developer_cross_chain_demo_$key'));

    testWidgets('starts the demo before it opens the receive', (tester) async {
      final app = await open(tester);
      expect(app.read(crossChainDemoProvider), isFalse);
      expect(row('stop'), findsNothing);

      await tester.tap(row('receive'));
      await app.settle(tester);

      expect(app.read(crossChainDemoProvider), isTrue);
      expect(app.stubs.last, CrossChainPaths.receive);
      await app.close(tester);
    });

    testWidgets('starts the demo before it opens the send, and stops it', (
      tester,
    ) async {
      final app = await open(tester);

      await tester.tap(row('send'));
      await app.settle(tester);
      expect(app.read(crossChainDemoProvider), isTrue);
      expect(app.stubs.last, CrossChainPaths.send);

      app.router.pop();
      await app.settle(tester);
      await tester.tap(row('stop'));
      await app.settle(tester);

      expect(app.read(crossChainDemoProvider), isFalse);
      expect(row('stop'), findsNothing);
      await app.close(tester);
    });
  });

  testWidgets('the ribbon shows while the demo runs, and the app under it '
      'keeps its state', (tester) async {
    final app = await pumpApp(
      tester,
      home: const CrossChainDemoRibbon(child: _Counter()),
    );
    await app.settle(tester);
    BannerPainter? painter() =>
        tester
                .widgetList<CustomPaint>(
                  find.descendant(
                    of: find.byType(CrossChainDemoRibbon),
                    matching: find.byType(CustomPaint),
                  ),
                )
                .first
                .foregroundPainter
            as BannerPainter?;
    final counter = tester.state<_CounterState>(find.byType(_Counter));
    counter.add();

    expect(painter(), isNull);
    app.read(crossChainDemoProvider.notifier).state = true;
    await tester.pump();
    expect(painter()?.message, 'PRÉVIA');
    app.read(crossChainDemoProvider.notifier).state = false;
    await tester.pump();
    expect(painter(), isNull);

    expect(tester.state<_CounterState>(find.byType(_Counter)), same(counter));
    expect(find.text('1'), findsOneWidget);
    await app.close(tester);
  });
}

class _Counter extends StatefulWidget {
  const _Counter();

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  var _count = 0;

  void add() => setState(() => _count++);

  @override
  Widget build(BuildContext context) => Text('$_count');
}
