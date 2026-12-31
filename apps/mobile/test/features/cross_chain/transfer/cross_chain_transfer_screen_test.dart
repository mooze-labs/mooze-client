import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_network.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_transfer.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/screens/transfer/cross_chain_transfer_screen.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/transfer/cross_chain_timeline.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/transfer/cross_chain_transfer_labels.dart';
import 'package:mooze_mobile/features/support/presentations/widgets/service_company_info.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail/tx_status_panel.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail_row.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/inline_copy_button.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

import '../../../support/fake_browser.dart';
import '../../../support/fake_clock.dart';
import '../../../support/pump_app.dart';
import '../support/fake_cross_chain.dart';
import '../support/tracking_harness.dart';

final _t = lookupAppLocalizations(const Locale('pt'));
const _id = '6f1c3a4e-1b2c-4d5e-8f90-123456789abc';

/// [transfer] with a new [phase], as the tracker would bring it.
CrossChainTransfer _inPhase(
  CrossChainTransfer transfer,
  CrossChainPhase phase, {
  String? issue,
  String? depositHash,
  String? settleHash,
  int? amountUnits,
}) => CrossChainTransfer(
  id: transfer.id,
  network: transfer.network,
  coin: transfer.coin,
  phase: phase,
  status: transfer.status,
  fixedRate: transfer.fixedRate,
  createdAt: transfer.createdAt,
  updatedAt: transfer.updatedAt,
  expiresAt: transfer.expiresAt,
  depositAddress: transfer.depositAddress,
  depositMin: transfer.depositMin,
  depositMax: transfer.depositMax,
  depositAmount: transfer.depositAmount,
  settleAmount: transfer.settleAmount,
  networkFee: transfer.networkFee,
  amountUnits: amountUnits ?? transfer.amountUnits,
  counterpartyAddress: transfer.counterpartyAddress,
  refundAddress: transfer.refundAddress,
  fundingTxid: transfer.fundingTxid,
  depositHash: depositHash,
  settleHash: settleHash,
  issue: issue,
  isTerminal: phase.isTerminal,
);

void main() {
  group('the timeline', () {
    List<String> labels(List<TxStep> steps) => [for (final s in steps) s.label];
    List<TxStepState> states(List<TxStep> steps) => [
      for (final s in steps) s.state,
    ];
    const done = TxStepState.done;
    const active = TxStepState.active;
    const upcoming = TxStepState.upcoming;
    const failed = TxStepState.failed;
    final path = [
      _t.cross_chain_phase_awaiting_deposit,
      _t.cross_chain_phase_deposit_detected,
      _t.cross_chain_phase_processing,
      _t.cross_chain_phase_sending,
      _t.cross_chain_phase_completed,
    ];

    List<TxStep> stepsOf(CrossChainPhase phase, {String? depositHash}) =>
        crossChainTimelineSteps(
          _t,
          _inPhase(fakeTransfer(), phase, depositHash: depositHash),
        );

    test('walks five steps', () {
      final expected = {
        CrossChainPhase.awaitingDeposit: [
          active,
          upcoming,
          upcoming,
          upcoming,
          upcoming,
        ],
        CrossChainPhase.depositDetected: [
          done,
          active,
          upcoming,
          upcoming,
          upcoming,
        ],
        CrossChainPhase.processing: [done, done, active, upcoming, upcoming],
        CrossChainPhase.sending: [done, done, done, active, upcoming],
        CrossChainPhase.completed: [done, done, done, done, done],
      };
      for (final MapEntry(key: phase, value: want) in expected.entries) {
        final steps = stepsOf(phase);
        expect(labels(steps), path, reason: '$phase');
        expect(states(steps), want, reason: '$phase');
      }
    });

    test('reaches "Concluído" only once completed', () {
      for (final phase in CrossChainPhase.values) {
        final reached = stepsOf(phase).any(
          (s) =>
              s.label == _t.cross_chain_phase_completed &&
              s.state == TxStepState.done,
        );
        expect(reached, phase == CrossChainPhase.completed, reason: '$phase');
      }
    });

    test('branches off for a refund, an expiry, a problem and a failure', () {
      expect(labels(stepsOf(CrossChainPhase.refunding)), [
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
      expect(states(stepsOf(CrossChainPhase.refunded)), [
        done,
        done,
        done,
        done,
      ]);
      expect(labels(stepsOf(CrossChainPhase.expired)), [
        _t.cross_chain_phase_awaiting_deposit,
        _t.cross_chain_phase_expired,
      ]);
      expect(states(stepsOf(CrossChainPhase.expired)), [done, failed]);
      // A problem stops the track where it happened.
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
      expect(states(stepsOf(CrossChainPhase.failed)), [failed]);
    });
  });

  test('a SideShift issue reads in the user\'s words, never as it came', () {
    String textOf(String? issue) => crossChainIssueText(
      _t,
      _inPhase(fakeTransfer(), CrossChainPhase.needsAttention, issue: issue),
    );

    expect(textOf('amount over max'), _t.cross_chain_transfer_issue_over_max);
    expect(textOf('Amount under min'), _t.cross_chain_transfer_issue_under_min);
    expect(
      textOf('incorrect amount'),
      _t.cross_chain_transfer_issue_incorrect_amount,
    );
    expect(textOf('order expired'), _t.cross_chain_transfer_issue_late_deposit);
    expect(
      textOf('too many deposits'),
      _t.cross_chain_transfer_issue_multiple_deposits,
    );
    expect(
      textOf('coin unavailable'),
      _t.cross_chain_transfer_issue_coin_unavailable,
    );
    expect(textOf('rate drift'), _t.cross_chain_transfer_issue_rate_drift);
    expect(
      textOf('refund required'),
      _t.cross_chain_transfer_issue_refund_required,
    );
    expect(textOf('something new'), _t.cross_chain_transfer_issue_review);
    expect(textOf(null), _t.cross_chain_transfer_issue_review);
  });

  test('the reason of a refund reads in the user\'s words, and only when '
      'SideShift gave one', () {
    String? reasonOf(String? issue) => sideshiftRefundReason(_t, issue);
    expect(reasonOf('amount over max'), _t.sideshift_refund_reason_over_max);
    expect(reasonOf('Amount under min'), _t.sideshift_refund_reason_under_min);
    expect(
      reasonOf('incorrect amount'),
      _t.sideshift_refund_reason_incorrect_amount,
    );
    expect(reasonOf('order expired'), _t.sideshift_refund_reason_late_deposit);
    expect(
      reasonOf('too many deposits'),
      _t.sideshift_refund_reason_multiple_deposits,
    );
    expect(
      reasonOf('coin unavailable'),
      _t.sideshift_refund_reason_coin_unavailable,
    );
    expect(reasonOf('rate drift'), _t.sideshift_refund_reason_rate_drift);
    // Neither says why, so neither passes for a reason.
    expect(reasonOf('refund required'), _t.sideshift_refund_reason_review);
    expect(reasonOf('<b>new</b>'), _t.sideshift_refund_reason_review);
    expect(reasonOf(null), isNull);
    expect(reasonOf(' '), isNull);
  });

  group('the screen', () {
    late FakeCrossChainRepository repository;
    late FakeCrossChainTracker tracker;
    late FakeClock clock;

    setUp(() {
      repository = FakeCrossChainRepository();
      clock = FakeClock();
    });

    /// A send to TRON created a minute ago, its Liquid deposit not seen yet.
    CrossChainTransfer waiting() => fakeTransfer(
      createdAt: clock.now().subtract(const Duration(minutes: 1)),
      expiresAt: clock.now().add(const Duration(minutes: 14)),
    );

    Future<TestApp> open(
      WidgetTester tester, {
      List<CrossChainTransfer> tracked = const [],
    }) async {
      tracker = FakeCrossChainTracker(tracked);
      final app = await pumpApp(
        tester,
        home: const CrossChainTransferScreen(transferId: _id),
        clock: clock,
        stubs: ['/home'],
        overrides: trackingOverrides(repository: repository, tracker: tracker),
      );
      await app.settle(tester);
      return app;
    }

    Finder statusTitle(String text) => find.descendant(
      of: find.byType(TxStatusPanel),
      matching: find.text(text),
    );

    testWidgets('checks the transfers once when it opens, and shows a send '
        'with its amounts, addresses and transactions', (tester) async {
      final send = _inPhase(
        fakeTransfer(createdAt: clock.now(), fundingTxid: 'ab' * 32),
        CrossChainPhase.sending,
        depositHash: 'cd' * 32,
      );
      final app = await open(tester, tracked: [send]);

      expect(tracker.refreshes, 1);
      expect(find.text(_t.cross_chain_transfer_title), findsOneWidget);
      expect(
        find.text(_t.cross_chain_transfer_direction_send('TRON', 'USDT')),
        findsOneWidget,
      );
      // 10 000 000 000 units of USDT-Liquid.
      // The hero and the amounts of the panel.
      expect(find.text('100 USDT'), findsNWidgets(2));
      expect(find.text('~96,2 USDT'), findsOneWidget);
      expect(
        find.text(
          _t.cross_chain_transfer_hero_destination_expected(
            '96,2 USDT',
            'TRON',
          ),
        ),
        findsOneWidget,
      );
      expect(statusTitle(_t.cross_chain_phase_sending), findsOneWidget);
      expect(
        find.text(_t.cross_chain_transfer_note_sending_send('USDT', 'TRON')),
        findsOneWidget,
      );
      for (final label in [
        _t.cross_chain_transfer_destination,
        _t.cross_chain_transfer_deposit_address,
        _t.cross_chain_transfer_refund_address,
        _t.cross_chain_transfer_funding_tx,
        _t.cross_chain_transfer_deposit_tx,
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      await app.close(tester);
    });

    Future<void> tapText(WidgetTester tester, TestApp app, String text) async {
      await tester.ensureVisible(find.text(text));
      await tester.pump();
      await tester.tap(find.text(text));
      await app.settle(tester);
    }

    testWidgets('follows the send on the explorer of its network, once '
        'SideShift sent it, and the deposit on Liquid', (tester) async {
      final browser = FakeBrowser(tester);
      final send = fakeTransfer(createdAt: clock.now(), fundingTxid: 'ab' * 32);
      final app = await open(
        tester,
        tracked: [_inPhase(send, CrossChainPhase.processing)],
      );
      final follow = _t.explorer_follow_network('TRON');

      // Nothing to open yet: the row says when the link will work.
      expect(
        find.text(_t.explorer_follow_waiting('SideShift')),
        findsOneWidget,
      );
      await tapText(tester, app, follow);
      expect(browser.launches, isEmpty);

      tracker.emit([
        _inPhase(send, CrossChainPhase.sending, settleHash: 'ef' * 32),
      ]);
      await app.settle(tester);
      expect(find.text('Tronscan'), findsOneWidget);
      await tapText(tester, app, follow);
      await tapText(tester, app, _t.explorer_view_deposit('Liquid'));
      expect(browser.launches, [
        Uri.parse('https://tronscan.org/transaction/${'ef' * 32}'),
        Uri.parse('https://liquid.network/pt/tx/${'ab' * 32}'),
      ]);
      await app.close(tester);
    });

    testWidgets('a refund opens on Liquid, where it came back', (tester) async {
      final browser = FakeBrowser(tester);
      final app = await open(
        tester,
        tracked: [
          _inPhase(
            fakeTransfer(createdAt: clock.now()),
            CrossChainPhase.refunded,
            settleHash: 'ef' * 32,
          ),
        ],
      );

      expect(find.text(_t.explorer_follow_network('TRON')), findsNothing);
      await tapText(tester, app, _t.explorer_view_refund('Liquid'));
      expect(browser.launches, [
        Uri.parse('https://liquid.network/pt/tx/${'ef' * 32}'),
      ]);
      await app.close(tester);
    });

    testWidgets('a refund says why SideShift returned the deposit, on its way '
        'and once back', (tester) async {
      for (final (phase, note) in [
        (CrossChainPhase.refunding, _t.cross_chain_transfer_note_refunding),
        (CrossChainPhase.refunded, _t.cross_chain_transfer_note_refunded_send),
      ]) {
        var app = await open(
          tester,
          tracked: [_inPhase(waiting(), phase, issue: 'amount over max')],
        );
        expect(
          find.text('$note ${_t.sideshift_refund_reason_over_max}'),
          findsOneWidget,
        );
        await app.close(tester);

        app = await open(tester, tracked: [_inPhase(waiting(), phase)]);
        expect(find.text(note), findsOneWidget);
        await app.close(tester);
      }
    });

    testWidgets('a send that ended without a payout has no link to follow', (
      tester,
    ) async {
      final app = await open(
        tester,
        tracked: [_inPhase(waiting(), CrossChainPhase.expired)],
      );
      expect(find.text(_t.explorer_follow_network('TRON')), findsNothing);
      expect(find.text(_t.explorer_view_deposit('Liquid')), findsNothing);
      await app.close(tester);
    });

    testWidgets('the info button names SideShift, and its email opens with '
        'the deposit of this send', (tester) async {
      final browser = FakeBrowser(tester);
      final send = _inPhase(
        fakeTransfer(createdAt: clock.now(), fundingTxid: 'ab' * 32),
        CrossChainPhase.processing,
      );
      final app = await open(tester, tracked: [send]);

      await tester.tap(find.byType(ServiceCompanyInfoButton));
      await app.settle(tester);
      expect(find.text(_t.company_info_title('SideShift')), findsOneWidget);

      await tester.tap(find.text(_t.company_info_contact('SideShift')));
      await app.settle(tester);
      final body = browser.launches.single.queryParameters['body']!;
      expect(body, contains('Deposit transaction: ${'ab' * 32}'));
      expect(body, contains('Deposit address: ${send.depositAddress}'));
      await app.close(tester);
    });

    testWidgets('copies the whole address of a row', (tester) async {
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
      final app = await open(tester, tracked: [waiting()]);

      final row = find.ancestor(
        of: find.text(_t.cross_chain_transfer_destination),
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
      expect(copied, tronAddress);
      await app.close(tester);
    });

    testWidgets('says "Concluído" only once the transfer completed, and '
        'follows the tracker live', (tester) async {
      final send = fakeTransfer(createdAt: clock.now());
      final app = await open(
        tester,
        tracked: [_inPhase(send, CrossChainPhase.sending)],
      );
      expect(statusTitle(_t.cross_chain_phase_completed), findsNothing);

      tracker.emit([
        _inPhase(send, CrossChainPhase.completed, settleHash: 'ef' * 32),
      ]);
      await app.settle(tester);
      expect(statusTitle(_t.cross_chain_phase_completed), findsOneWidget);
      expect(
        find.text(_t.cross_chain_transfer_note_completed_send('USDT', 'TRON')),
        findsOneWidget,
      );
      expect(find.text(_t.cross_chain_transfer_settle_tx), findsOneWidget);
      expect(
        find.text(_t.cross_chain_transfer_amount_received),
        findsOneWidget,
      );
      await app.close(tester);
    });

    testWidgets('a send waiting for its deposit counts down to its '
        'expiry', (tester) async {
      final app = await open(tester, tracked: [waiting()]);

      expect(
        find.text(_t.cross_chain_transfer_direction_send('TRON', 'USDT')),
        findsOneWidget,
      );
      expect(
        statusTitle(_t.cross_chain_phase_awaiting_deposit),
        findsOneWidget,
      );
      expect(
        find.text(_t.cross_chain_transfer_note_awaiting_send),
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
      await app.close(tester);
    });

    testWidgets('a USDC send shows the USDT it paid and the USDC the '
        'destination gets on Base', (tester) async {
      final send = fakeTransfer(
        network: CrossChainNetwork.base,
        coin: CrossChainCoin.usdc,
        createdAt: clock.now(),
        counterpartyAddress: evmAddress,
      );
      final app = await open(
        tester,
        tracked: [_inPhase(send, CrossChainPhase.processing)],
      );

      expect(
        find.text(_t.cross_chain_transfer_direction_send('Base', 'USDC')),
        findsOneWidget,
      );
      expect(find.text(_t.cross_chain_transfer_hero_sent), findsOneWidget);
      // The wallet paid USDT: the hero and the panel.
      expect(find.text('100 USDT'), findsNWidgets(2));
      expect(
        find.text(
          _t.cross_chain_transfer_hero_destination_expected(
            '96,2 USDC',
            'Base',
          ),
        ),
        findsOneWidget,
      );
      expect(find.text('~96,2 USDC'), findsOneWidget);
      expect(find.textContaining('96,2 USDT'), findsNothing);

      tracker.emit([
        _inPhase(send, CrossChainPhase.completed, settleHash: 'ef' * 32),
      ]);
      await app.settle(tester);
      expect(
        find.text(
          _t.cross_chain_transfer_hero_destination_received(
            '96,2 USDC',
            'Base',
          ),
        ),
        findsOneWidget,
      );
      expect(find.text('96,2 USDC'), findsOneWidget);
      expect(
        find.text(_t.cross_chain_transfer_note_completed_send('USDC', 'Base')),
        findsOneWidget,
      );
      await app.close(tester);
    });

    testWidgets('a problem shows SideShift\'s issue in the user\'s words and '
        'leads to its support', (tester) async {
      final browser = FakeBrowser(tester);
      final app = await open(
        tester,
        tracked: [
          _inPhase(
            waiting(),
            CrossChainPhase.needsAttention,
            issue: 'amount under min',
            depositHash: 'dd' * 32,
          ),
        ],
      );

      expect(statusTitle(_t.cross_chain_phase_needs_attention), findsOneWidget);
      expect(
        find.text(_t.cross_chain_transfer_attention_title),
        findsOneWidget,
      );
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
      expect(
        email.queryParameters['body'],
        contains('Deposit transaction: ${'dd' * 32}'),
      );
      await app.close(tester);
    });

    testWidgets('reads a transfer the tracker does not know yet from the '
        'store', (tester) async {
      repository.stored = [waiting()];
      final app = await open(tester);

      expect(repository.calls, contains('get:$_id'));
      expect(
        statusTitle(_t.cross_chain_phase_awaiting_deposit),
        findsOneWidget,
      );
      await app.close(tester);
    });

    testWidgets('a transfer the wallet does not have leads back home', (
      tester,
    ) async {
      final app = await open(tester);

      expect(
        find.text(_t.cross_chain_transfer_not_found_title),
        findsOneWidget,
      );
      await tester.tap(find.text(_t.cross_chain_transfer_back_home));
      await app.settle(tester);
      expect(app.stubs.last, '/home');
      await app.close(tester);
    });
  });

  test('every network has a name, and the expiry reads at its precision', () {
    for (final network in CrossChainNetwork.values) {
      expect(crossChainNetworkName(network), isNotEmpty);
    }
    expect(
      crossChainTimeLeft(_t, const Duration(days: 2, hours: 3, minutes: 4)),
      _t.cross_chain_countdown_days(2, 3),
    );
    expect(
      crossChainTimeLeft(_t, const Duration(hours: 5, minutes: 6)),
      _t.cross_chain_countdown_hours(5, 6),
    );
    expect(
      crossChainTimeLeft(_t, const Duration(minutes: 7, seconds: 8)),
      _t.cross_chain_countdown_minutes(7, 8),
    );
    expect(
      crossChainTimeLeft(_t, const Duration(seconds: -3)),
      _t.cross_chain_countdown_minutes(0, 0),
    );
  });
}
