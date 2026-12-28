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
import 'package:mooze_mobile/features/cross_chain/presentation/providers/history/cross_chain_history_provider.dart';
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

    test('name places that no network accepts', () {
      final container = containerWith();
      samplesOf(container).addSends();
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
        ..addSends();
      final all = container.read(crossChainDevSamplesProvider);

      expect(all, hasLength(14));
      expect(all.map((t) => t.id).toSet(), hasLength(14));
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

      samplesOf(container).addSends();
      final rows = container.read(crossChainHistoryProvider);
      expect(rows, hasLength(7));

      final id = rows.first.id;
      expect(container.read(crossChainTransferProvider(id))?.id, id);
      await Future<void>.delayed(Duration.zero);
      expect(trackers, 0);
    });
  });

  testWidgets('the details of an example open without asking the tracker '
      'or the repository', (tester) async {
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
        container.read(crossChainDevSamplesProvider.notifier).addSends();
        id = container
            .read(crossChainDevSamplesProvider)
            .firstWhere((t) => t.phase == CrossChainPhase.processing)
            .id;
      },
    );
    app.router.push('/transfer');
    await app.settle(tester);

    expect(find.text(_t.cross_chain_phase_processing), findsWidgets);
    expect(tracker.refreshes, 0);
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

    testWidgets('adds sends, and opens the history', (tester) async {
      final app = await open(tester);
      expect(
        find.text(_t.developer_action_cross_chain_clear_subtitle(0)),
        findsOneWidget,
      );
      // The app receives from no other network: no examples of receives.
      expect(row('receives'), findsNothing);

      await tester.tap(row('sends'));
      await tester.pump();
      expect(find.text(_t.developer_cross_chain_samples_added), findsOneWidget);
      await app.settle(tester);

      expect(app.read(crossChainDevSamplesProvider), hasLength(7));
      expect(
        find.text(_t.developer_action_cross_chain_clear_subtitle(7)),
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
        stubs: [CrossChainPaths.send],
      );
      await app.settle(tester);
      return app;
    }

    Finder row(String key) =>
        find.byKey(ValueKey('developer_cross_chain_demo_$key'));

    testWidgets('starts the demo before it opens the send, and stops it', (
      tester,
    ) async {
      final app = await open(tester);
      expect(app.read(crossChainDemoProvider), isFalse);
      expect(row('stop'), findsNothing);
      // The app receives from no other network: no demo of a receive.
      expect(row('receive'), findsNothing);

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
