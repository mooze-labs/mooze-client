import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_transfer.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/sideshift_swap.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/screens/swap/sideshift_swap_details_screen.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/transfer/cross_chain_timeline.dart';
import 'package:mooze_mobile/features/support/presentations/widgets/service_company_info.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail/tx_status_panel.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail_row.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/inline_copy_button.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

import '../../../support/fake_browser.dart';
import '../../../support/fake_clock.dart';
import '../../../support/pump_app.dart';
import '../support/fake_cross_chain.dart';
import '../support/tracking_harness.dart';

final _t = lookupAppLocalizations(const Locale('pt'));
const _id = '6f1c3a4e-1b2c-4d5e-8f90-123456789abc';
final _btcToUsdt = SideshiftSwapPair.of(Asset.btc, Asset.usdt)!;
final _usdtToBtc = SideshiftSwapPair.of(Asset.usdt, Asset.btc)!;

/// The wallet's own Bitcoin address of the builder.
const _bitcoinAddress = 'bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4';

void main() {
  group('the timeline of a swap', () {
    List<String> labels(List<TxStep> steps) => [for (final s in steps) s.label];
    List<TxStepState> states(List<TxStep> steps) => [
      for (final s in steps) s.state,
    ];
    const done = TxStepState.done;
    const active = TxStepState.active;
    const upcoming = TxStepState.upcoming;
    const failed = TxStepState.failed;

    List<TxStep> stepsOf(CrossChainPhase phase, {String? depositHash}) =>
        sideshiftSwapTimelineSteps(
          _t,
          sideshiftSwapTransfer(phase: phase, depositHash: depositHash),
        );

    test('walks five steps, the payout to the wallet itself', () {
      final path = [
        _t.cross_chain_phase_awaiting_deposit,
        _t.cross_chain_phase_deposit_detected,
        _t.cross_chain_phase_processing,
        _t.sideshift_swap_phase_sending,
        _t.cross_chain_phase_completed,
      ];
      expect(labels(stepsOf(CrossChainPhase.awaitingDeposit)), path);
      expect(states(stepsOf(CrossChainPhase.awaitingDeposit)), [
        active,
        upcoming,
        upcoming,
        upcoming,
        upcoming,
      ]);
      expect(states(stepsOf(CrossChainPhase.sending)), [
        done,
        done,
        done,
        active,
        upcoming,
      ]);
      expect(states(stepsOf(CrossChainPhase.completed)), [
        done,
        done,
        done,
        done,
        done,
      ]);
    });

    test('branches off for a refund, an expiry and a problem', () {
      expect(labels(stepsOf(CrossChainPhase.refunded)), [
        _t.cross_chain_phase_awaiting_deposit,
        _t.cross_chain_phase_deposit_detected,
        _t.cross_chain_phase_refunding,
        _t.cross_chain_phase_refunded,
      ]);
      expect(states(stepsOf(CrossChainPhase.refunding)), [
        done,
        done,
        active,
        upcoming,
      ]);
      expect(states(stepsOf(CrossChainPhase.expired)), [done, failed]);
      expect(labels(stepsOf(CrossChainPhase.needsAttention)), [
        _t.cross_chain_phase_awaiting_deposit,
        _t.cross_chain_phase_needs_attention,
      ]);
      expect(
        labels(stepsOf(CrossChainPhase.needsAttention, depositHash: 'dd')),
        [
          _t.cross_chain_phase_awaiting_deposit,
          _t.cross_chain_phase_deposit_detected,
          _t.cross_chain_phase_needs_attention,
        ],
      );
    });
  });

  group('the screen', () {
    late FakeCrossChainTracker tracker;
    late FakeClock clock;

    setUp(() => clock = FakeClock());

    /// A swap of [pair] in [phase], created a minute ago and expiring in 14
    /// minutes.
    SideshiftSwapTransfer swapIn(
      CrossChainPhase phase, {
      SideshiftSwapPair? pair,
      int? depositUnits = 100000,
      String settleAmount = '95.12',
      String? depositHash,
      String? settleHash,
      String? issue,
    }) => sideshiftSwapTransfer(
      pair: pair ?? _btcToUsdt,
      phase: phase,
      createdAt: clock.now().subtract(const Duration(minutes: 1)),
      expiresAt: clock.now().add(const Duration(minutes: 14)),
      depositUnits: depositUnits,
      settleAmount: settleAmount,
      depositHash: depositHash,
      settleHash: settleHash,
      issue: issue,
    );

    Future<TestApp> open(
      WidgetTester tester, {
      List<SideshiftSwapTransfer> swaps = const [],
    }) async {
      tracker = FakeCrossChainTracker()..emitSwaps(swaps);
      final app = await pumpApp(
        tester,
        home: const SideshiftSwapDetailsScreen(swapId: _id),
        clock: clock,
        stubs: ['/home'],
        overrides: trackingOverrides(
          repository: FakeCrossChainRepository(),
          tracker: tracker,
        ),
      );
      await app.settle(tester);
      return app;
    }

    Finder statusTitle(String text) => find.descendant(
      of: find.byType(TxStatusPanel),
      matching: find.text(text),
    );

    testWidgets('checks the swaps once when it opens, and counts down while '
        'SideShift waits for the deposit', (tester) async {
      final app = await open(
        tester,
        swaps: [swapIn(CrossChainPhase.awaitingDeposit)],
      );

      expect(tracker.refreshes, 1);
      expect(find.text(_t.sideshift_swap_title), findsOneWidget);
      expect(find.text(_t.wallet_tx_swap_pair('BTC', 'USDT')), findsOneWidget);
      expect(
        statusTitle(_t.cross_chain_phase_awaiting_deposit),
        findsOneWidget,
      );
      expect(
        find.text(
          _t.cross_chain_transfer_expires_in(
            _t.cross_chain_countdown_minutes(14, 0),
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.text(_t.sideshift_swap_note_awaiting('Bitcoin')),
        findsOneWidget,
      );
      // What the wallet gave: the hero and the panel.
      expect(find.text(_t.cross_chain_transfer_hero_sent), findsOneWidget);
      expect(find.text('0,001 BTC'), findsNWidgets(2));
      expect(
        find.text(_t.sideshift_swap_hero_expected('95,12 USDT')),
        findsOneWidget,
      );
      expect(find.text('~95,12 USDT'), findsOneWidget);

      clock.advance(const Duration(minutes: 4));
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.text(
          _t.cross_chain_transfer_expires_in(
            _t.cross_chain_countdown_minutes(10, 0),
          ),
        ),
        findsOneWidget,
      );
      await app.close(tester);
    });

    testWidgets('lists the wallet\'s addresses, SideShift\'s deposit address '
        'and the transactions, and copies a whole address', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final app = await open(
        tester,
        swaps: [swapIn(CrossChainPhase.sending, pair: _usdtToBtc)],
      );

      for (final label in [
        _t.cross_chain_transfer_type,
        _t.cross_chain_transfer_amount_sent,
        _t.cross_chain_transfer_amount_expected,
        _t.sideshift_swap_receiving_address,
        _t.cross_chain_transfer_refund_address,
        _t.cross_chain_transfer_deposit_address,
        _t.cross_chain_transfer_deposit_tx,
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      expect(find.text(_t.tx_type_swap), findsOneWidget);
      expect(find.text(_t.cross_chain_transfer_settle_tx), findsNothing);

      final row = find.ancestor(
        of: find.text(_t.sideshift_swap_receiving_address),
        matching: find.byType(DetailRow),
      );
      final copy = find.descendant(
        of: row,
        matching: find.byType(InlineCopyButton),
      );
      await tester.ensureVisible(copy);
      await tester.pump();
      await tester.tap(copy);
      await tester.pump();
      // The BTC arrives on the wallet's own Bitcoin address.
      expect(copied, _bitcoinAddress);
      await app.close(tester);
    });

    testWidgets('opens each side on the explorer of its own chain', (
      tester,
    ) async {
      final payout = 'ef' * 32;
      final deposit = 'cd' * 32;
      Future<List<String>> openedFor(
        SideshiftSwapPair pair,
        CrossChainPhase phase,
        List<String> labels,
      ) async {
        final browser = FakeBrowser(tester);
        final app = await open(
          tester,
          swaps: [
            sideshiftSwapTransfer(
              pair: pair,
              phase: phase,
              fundingTxid: deposit,
              settleHash: payout,
            ),
          ],
        );
        for (final label in labels) {
          await tester.ensureVisible(find.text(label));
          await tester.pump();
          await tester.tap(find.text(label));
          await app.settle(tester);
        }
        await app.close(tester);
        return [for (final url in browser.launches) '$url'];
      }

      String bitcoin(String txid) => 'https://mempool.bitaroo.net/pt/tx/$txid';
      String liquid(String txid) => 'https://liquid.network/pt/tx/$txid';

      expect(
        await openedFor(_btcToUsdt, CrossChainPhase.completed, [
          _t.explorer_follow_network('Liquid'),
          _t.explorer_view_deposit('Bitcoin'),
        ]),
        [liquid(payout), bitcoin(deposit)],
      );
      expect(
        await openedFor(_usdtToBtc, CrossChainPhase.completed, [
          _t.explorer_follow_network('Bitcoin'),
          _t.explorer_view_deposit('Liquid'),
        ]),
        [bitcoin(payout), liquid(deposit)],
      );
      // A refund comes back to the wallet of departure.
      expect(
        await openedFor(_btcToUsdt, CrossChainPhase.refunded, [
          _t.explorer_view_refund('Bitcoin'),
        ]),
        [bitcoin(payout)],
      );
    });

    testWidgets('the info button names SideShift', (tester) async {
      final app = await open(
        tester,
        swaps: [swapIn(CrossChainPhase.needsAttention)],
      );
      await tester.tap(find.byType(ServiceCompanyInfoButton));
      await app.settle(tester);
      expect(find.text(_t.company_info_title('SideShift')), findsOneWidget);
      expect(
        find.text(_t.company_info_problem_filled('SideShift')),
        findsOneWidget,
      );
      await app.close(tester);
    });

    testWidgets('a swap to BTC says the payout goes to the Bitcoin wallet', (
      tester,
    ) async {
      final app = await open(
        tester,
        swaps: [
          swapIn(
            CrossChainPhase.sending,
            pair: _usdtToBtc,
            depositUnits: 9512000000,
            settleAmount: '0.00099',
          ),
        ],
      );

      expect(statusTitle(_t.sideshift_swap_phase_sending), findsOneWidget);
      expect(
        find.text(_t.sideshift_swap_note_sending('BTC', 'Bitcoin')),
        findsOneWidget,
      );
      expect(find.text('95,12 USDT'), findsNWidgets(2));
      expect(
        find.text(_t.sideshift_swap_hero_expected('0,00099 BTC')),
        findsOneWidget,
      );
      await app.close(tester);
    });

    testWidgets('a Bitcoin deposit seen by SideShift waits for a block', (
      tester,
    ) async {
      final app = await open(
        tester,
        swaps: [swapIn(CrossChainPhase.depositDetected)],
      );
      expect(
        find.text(_t.sideshift_swap_note_deposit_detected_bitcoin),
        findsOneWidget,
      );

      tracker.emitSwaps([
        swapIn(CrossChainPhase.depositDetected, pair: _usdtToBtc),
      ]);
      await app.settle(tester);
      expect(
        find.text(_t.cross_chain_transfer_note_deposit_detected),
        findsOneWidget,
      );
      await app.close(tester);
    });

    testWidgets('says "Concluído" only once the swap completed, and follows '
        'the tracker live', (tester) async {
      final app = await open(
        tester,
        swaps: [swapIn(CrossChainPhase.processing)],
      );
      expect(statusTitle(_t.cross_chain_phase_completed), findsNothing);
      expect(
        find.text(_t.cross_chain_transfer_note_processing),
        findsOneWidget,
      );

      tracker.emitSwaps([
        swapIn(CrossChainPhase.completed, settleHash: 'ef' * 32),
      ]);
      await app.settle(tester);
      expect(statusTitle(_t.cross_chain_phase_completed), findsOneWidget);
      expect(
        find.text(_t.sideshift_swap_note_completed('USDT', 'Liquid')),
        findsOneWidget,
      );
      expect(
        find.text(_t.sideshift_swap_hero_received('95,12 USDT')),
        findsOneWidget,
      );
      expect(
        find.text(_t.cross_chain_transfer_amount_received),
        findsOneWidget,
      );
      expect(find.text('95,12 USDT'), findsOneWidget);
      expect(find.text(_t.cross_chain_transfer_settle_tx), findsOneWidget);
      await app.close(tester);
    });

    testWidgets('a refunded swap says the deposit came back, and expects '
        'nothing more', (tester) async {
      final app = await open(
        tester,
        swaps: [swapIn(CrossChainPhase.refunded, settleHash: 'ab' * 32)],
      );

      expect(statusTitle(_t.cross_chain_phase_refunded), findsOneWidget);
      expect(
        find.text(_t.sideshift_swap_note_refunded('Bitcoin')),
        findsOneWidget,
      );
      expect(find.text(_t.cross_chain_transfer_refund_tx), findsOneWidget);
      expect(find.text(_t.cross_chain_transfer_settle_tx), findsNothing);
      expect(find.textContaining('95,12'), findsNothing);
      expect(find.text(_t.cross_chain_transfer_amount_expected), findsNothing);
      await app.close(tester);
    });

    testWidgets('a refund says why SideShift returned the deposit', (
      tester,
    ) async {
      final app = await open(
        tester,
        swaps: [swapIn(CrossChainPhase.refunded, issue: 'amount over max')],
      );
      expect(
        find.text(
          '${_t.sideshift_swap_note_refunded('Bitcoin')} '
          '${_t.sideshift_refund_reason_over_max}',
        ),
        findsOneWidget,
      );
      await app.close(tester);
    });

    testWidgets('an expired swap says nothing was converted', (tester) async {
      final app = await open(tester, swaps: [swapIn(CrossChainPhase.expired)]);

      expect(statusTitle(_t.cross_chain_phase_expired), findsOneWidget);
      expect(find.text(_t.sideshift_swap_note_expired), findsOneWidget);
      // No countdown once the wait ended.
      expect(
        find.textContaining(_t.cross_chain_countdown_minutes(14, 0)),
        findsNothing,
      );
      await app.close(tester);
    });

    testWidgets('a problem shows SideShift\'s issue in the user\'s words and '
        'leads to its support', (tester) async {
      final browser = FakeBrowser(tester);
      final app = await open(
        tester,
        swaps: [
          swapIn(
            CrossChainPhase.needsAttention,
            issue: 'amount under min',
            depositHash: 'dd' * 32,
          ),
        ],
      );

      expect(statusTitle(_t.cross_chain_phase_needs_attention), findsOneWidget);
      expect(find.text(_t.sideshift_swap_attention_title), findsOneWidget);
      expect(
        find.text(_t.cross_chain_transfer_issue_under_min),
        findsOneWidget,
      );
      expect(find.textContaining('amount under min'), findsNothing);

      expect(find.text(_t.support_contact_button), findsNothing);
      final contact = find.text(_t.company_info_contact('SideShift'));
      await tester.ensureVisible(contact);
      await tester.pump();
      await tester.tap(contact);
      await app.settle(tester);
      final email = browser.launches.single;
      expect(email.path, 'help@sideshift.ai');
      // The transaction the wallet sent, before what SideShift saw.
      expect(
        email.queryParameters['body'],
        contains('Deposit transaction: tx-deposit'),
      );
      await app.close(tester);
    });

    testWidgets('an issue the app does not know reads as a review of the '
        'swap', (tester) async {
      final app = await open(
        tester,
        swaps: [swapIn(CrossChainPhase.needsAttention, issue: 'something new')],
      );

      expect(find.text(_t.sideshift_swap_issue_review), findsOneWidget);
      await app.close(tester);
    });

    testWidgets('a swap the wallet does not have leads back home', (
      tester,
    ) async {
      final app = await open(tester);

      expect(tracker.refreshes, 1);
      expect(find.text(_t.sideshift_swap_not_found_title), findsOneWidget);
      await tester.tap(find.text(_t.cross_chain_transfer_back_home));
      await app.settle(tester);
      expect(app.stubs.last, '/home');
      await app.close(tester);
    });

    testWidgets('shows a swap the first check brings in', (tester) async {
      final app = await open(tester);
      expect(find.text(_t.sideshift_swap_not_found_title), findsOneWidget);

      tracker.upsertSwap(swapIn(CrossChainPhase.processing));
      await app.settle(tester);
      expect(statusTitle(_t.cross_chain_phase_processing), findsOneWidget);
      await app.close(tester);
    });
  });
}
