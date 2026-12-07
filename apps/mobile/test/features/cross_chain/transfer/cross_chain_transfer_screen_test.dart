import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_failure.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_network.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_transfer.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/cross_chain_error_text.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/screens/transfer/cross_chain_transfer_screen.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/transfer/cross_chain_timeline.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/transfer/cross_chain_transfer_labels.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail/tx_status_panel.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail_row.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/inline_copy_button.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

import '../../../support/fake_clock.dart';
import '../../../support/pump_app.dart';
import '../support/fake_cross_chain.dart';
import '../support/tracking_harness.dart';

final _t = lookupAppLocalizations(const Locale('pt'));
const _id = '6f1c3a4e-1b2c-4d5e-8f90-123456789abc';
final _cancel = find.byKey(const ValueKey('cross_chain_cancel'));
final _refundField = find.byKey(const ValueKey('cross_chain_refund_address'));
final _refundMemoField = find.byKey(const ValueKey('cross_chain_refund_memo'));

/// The fake repository, keeping the memo of each refund address.
class _MemoRecordingRepository extends FakeCrossChainRepository {
  final memos = <String?>[];

  @override
  TaskEither<CrossChainFailure, CrossChainTransfer> setRefundAddress({
    required String id,
    required String address,
    String? memo,
  }) {
    memos.add(memo);
    return super.setRefundAddress(id: id, address: address, memo: memo);
  }
}

/// [transfer] with a new [phase], as the tracker would bring it.
CrossChainTransfer _inPhase(
  CrossChainTransfer transfer,
  CrossChainPhase phase, {
  String? issue,
  bool needsRefundAddress = false,
  String? depositHash,
  String? settleHash,
  int? amountUnits,
}) => CrossChainTransfer(
  id: transfer.id,
  direction: transfer.direction,
  network: transfer.network,
  coin: transfer.coin,
  phase: phase,
  status: transfer.status,
  fixedRate: transfer.fixedRate,
  createdAt: transfer.createdAt,
  updatedAt: transfer.updatedAt,
  expiresAt: transfer.expiresAt,
  depositAddress: transfer.depositAddress,
  depositMemo: transfer.depositMemo,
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
  needsRefundAddress: needsRefundAddress,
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

    List<TxStep> stepsOf(
      CrossChainPhase phase, {
      CrossChainDirection direction = CrossChainDirection.send,
      String? depositHash,
    }) => crossChainTimelineSteps(
      _t,
      _inPhase(
        fakeTransfer(direction: direction),
        phase,
        depositHash: depositHash,
      ),
    );

    test('walks the same five steps for a send and a receive', () {
      for (final direction in CrossChainDirection.values) {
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
          final steps = stepsOf(phase, direction: direction);
          expect(labels(steps), path, reason: '$direction $phase');
          expect(states(steps), want, reason: '$direction $phase');
        }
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
    String textOf(String? issue, {bool needsRefund = false}) =>
        crossChainIssueText(
          _t,
          _inPhase(
            fakeTransfer(direction: CrossChainDirection.receive),
            CrossChainPhase.needsAttention,
            issue: issue,
            needsRefundAddress: needsRefund,
          ),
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
    expect(
      textOf(null, needsRefund: true),
      _t.cross_chain_transfer_issue_refund_required,
    );
    expect(textOf('something new'), _t.cross_chain_transfer_issue_review);
    expect(textOf(null), _t.cross_chain_transfer_issue_review);
  });

  group('the screen', () {
    late _MemoRecordingRepository repository;
    late FakeCrossChainTracker tracker;
    late FakeClock clock;

    setUp(() {
      repository = _MemoRecordingRepository();
      clock = FakeClock();
    });

    /// A receive of [coin] from [network] created [age] ago, still waiting
    /// for its deposit.
    CrossChainTransfer receive({
      Duration age = const Duration(minutes: 1),
      CrossChainNetwork network = CrossChainNetwork.tron,
      CrossChainCoin coin = CrossChainCoin.usdt,
      String? refundAddress,
    }) => fakeTransfer(
      direction: CrossChainDirection.receive,
      network: network,
      coin: coin,
      fixedRate: false,
      createdAt: clock.now().subtract(age),
      expiresAt: clock.now().add(const Duration(days: 6)),
      depositAddress: switch (network) {
        CrossChainNetwork.stellar => stellarAddress,
        CrossChainNetwork.base => evmAddress,
        _ => tronAddress,
      },
      depositAmount: null,
      settleAmount: null,
      amountUnits: null,
      counterpartyAddress: liquidAddress,
      refundAddress: refundAddress,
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
        stubs: ['/settings/support', '/home'],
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
      // Nothing to cancel or to refund on a send.
      expect(_cancel, findsNothing);
      expect(_refundField, findsNothing);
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
      final app = await open(tester, tracked: [receive()]);

      final row = find.ancestor(
        of: find.text(_t.cross_chain_transfer_deposit_address),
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

    testWidgets('a receive waiting for its deposit warns to send only USDT '
        'on its network and counts down', (tester) async {
      final app = await open(tester, tracked: [receive()]);

      expect(
        find.text(_t.cross_chain_transfer_direction_receive('TRON', 'USDT')),
        findsOneWidget,
      );
      expect(
        statusTitle(_t.cross_chain_phase_awaiting_deposit),
        findsOneWidget,
      );
      expect(
        find.text(_t.cross_chain_receive_warning('USDT', 'TRON')),
        findsOneWidget,
      );
      expect(
        find.text(_t.cross_chain_receive_refund_scope('USDT', 'TRON')),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('cross_chain_transfer_single_use')),
          matching: find.text(_t.cross_chain_receive_single_use_title),
        ),
        findsOneWidget,
      );
      expect(find.text(_t.cross_chain_transfer_amount_unknown), findsOneWidget);
      expect(
        find.text(
          _t.cross_chain_transfer_expires_in(
            _t.cross_chain_receive_countdown_days(6, 0),
          ),
        ),
        findsOneWidget,
      );
      expect(_cancel, findsOneWidget);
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

    testWidgets('a USDC receive names its coin and shows the USDT settled in '
        'the wallet', (tester) async {
      final app = await open(
        tester,
        tracked: [
          _inPhase(
            receive(network: CrossChainNetwork.base, coin: CrossChainCoin.usdc),
            CrossChainPhase.completed,
            depositHash: 'dd' * 32,
            settleHash: 'ef' * 32,
            amountUnits: 9620000000,
          ).withDeposit('100'),
        ],
      );

      expect(
        find.text(_t.cross_chain_transfer_direction_receive('Base', 'USDC')),
        findsOneWidget,
      );
      expect(find.text(_t.cross_chain_transfer_hero_received), findsOneWidget);
      // The settled USDT: the hero and the panel.
      expect(find.text('96,2 USDT'), findsNWidgets(2));
      // What the sender paid on Base, in USDC.
      expect(find.text('100 USDC'), findsOneWidget);
      // No destination line on a receive: the wallet is the destination.
      expect(find.textContaining('USDC na rede'), findsNothing);
      expect(
        find.text(_t.cross_chain_transfer_note_completed_receive),
        findsOneWidget,
      );
      await app.close(tester);
    });

    testWidgets('a receive with a refund address shows a neutral line in '
        'place of the warning, and still takes one payment', (tester) async {
      final app = await open(
        tester,
        tracked: [receive(refundAddress: 'TJRyWwFs9wTFGZg3JbrVriFbNfCug5tDeC')],
      );

      expect(
        find.text(_t.cross_chain_receive_warning('USDT', 'TRON')),
        findsNothing,
      );
      expect(
        find.text(_t.cross_chain_receive_refund_scope('USDT', 'TRON')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('cross_chain_transfer_single_use')),
        findsOneWidget,
      );
      await app.close(tester);
    });

    testWidgets('a USDC receive waiting for its deposit warns to send only '
        'USDC on its network', (tester) async {
      final app = await open(
        tester,
        tracked: [
          receive(network: CrossChainNetwork.base, coin: CrossChainCoin.usdc),
        ],
      );

      expect(
        find.text(_t.cross_chain_receive_warning('USDC', 'Base')),
        findsOneWidget,
      );
      await app.close(tester);
    });

    testWidgets('a problem shows SideShift\'s issue in the user\'s words', (
      tester,
    ) async {
      final app = await open(
        tester,
        tracked: [
          _inPhase(
            receive(),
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
      // No refund form while SideShift does not ask for an address.
      expect(_refundField, findsNothing);

      await tester.ensureVisible(find.text(_t.support_contact_button));

      await tester.pump();
      await tester.tap(find.text(_t.support_contact_button));
      await app.settle(tester);
      expect(app.stubs.last, '/settings/support');
      await app.close(tester);
    });

    group('a refund that waits for an address', () {
      CrossChainTransfer waiting() => _inPhase(
        receive(),
        CrossChainPhase.needsAttention,
        issue: 'refund required',
        needsRefundAddress: true,
        depositHash: 'dd' * 32,
      );

      Future<void> submit(WidgetTester tester, TestApp app, String text) async {
        await tester.ensureVisible(_refundField);
        await tester.pump();
        await tester.enterText(_refundField, text);
        final button = find.text(_t.cross_chain_transfer_refund_submit);
        await tester.ensureVisible(button);
        await tester.pump();
        await tester.tap(button);
        await app.settle(tester);
      }

      testWidgets('checks the address on the deposit network first', (
        tester,
      ) async {
        final app = await open(tester, tracked: [waiting()]);
        // On the details, the form stands in its own panel, with its title.
        expect(find.text(_t.cross_chain_transfer_refund_title), findsOneWidget);
        expect(
          find.text(_t.cross_chain_transfer_refund_message('TRON')),
          findsOneWidget,
        );

        await submit(tester, app, solanaAddress);
        expect(
          find.text(_t.cross_chain_transfer_refund_issue_other_network('TRON')),
          findsOneWidget,
        );
        await submit(tester, app, '');
        expect(
          find.text(_t.cross_chain_transfer_refund_issue_empty),
          findsOneWidget,
        );
        expect(
          repository.calls.where((c) => c.startsWith('setRefundAddress')),
          isEmpty,
        );
        await app.close(tester);
      });

      testWidgets('sends a valid address and shows the transfer SideShift '
          'returns', (tester) async {
        repository.refundResult = Right(
          _inPhase(waiting(), CrossChainPhase.refunding),
        );
        final app = await open(tester, tracked: [waiting()]);

        await submit(tester, app, tronAddress);

        expect(repository.calls, contains('setRefundAddress:$_id'));
        expect(find.text(_t.cross_chain_transfer_refund_saved), findsOneWidget);
        expect(tracker.current.single.phase, CrossChainPhase.refunding);
        expect(statusTitle(_t.cross_chain_phase_refunding), findsOneWidget);
        expect(_refundField, findsNothing);
        await app.close(tester);
      });

      testWidgets('a refused address shows its translated text', (
        tester,
      ) async {
        repository.refundResult = const Left(
          CrossChainFailure(
            CrossChainErrorCode.invalidAddress,
            rawMessage: 'sideshift invalid_address: TR7NHq refused',
          ),
        );
        final app = await open(tester, tracked: [waiting()]);

        await submit(tester, app, tronAddress);

        expect(
          find.text(
            crossChainErrorCodeText(_t, CrossChainErrorCode.invalidAddress),
          ),
          findsOneWidget,
        );
        expect(find.textContaining('refused'), findsNothing);
        expect(tracker.current.single.needsRefundAddress, isTrue);
        await app.close(tester);
      });

      testWidgets('takes no memo on a network without one', (tester) async {
        final app = await open(tester, tracked: [waiting()]);

        expect(_refundField, findsOneWidget);
        expect(_refundMemoField, findsNothing);
        await submit(tester, app, tronAddress);
        expect(repository.memos, [null]);
        await app.close(tester);
      });

      group('on Stellar', () {
        CrossChainTransfer stellar() => _inPhase(
          receive(
            network: CrossChainNetwork.stellar,
            coin: CrossChainCoin.usdc,
          ),
          CrossChainPhase.needsAttention,
          issue: 'refund required',
          needsRefundAddress: true,
          depositHash: 'dd' * 32,
        );

        Future<void> typeMemo(WidgetTester tester, String memo) async {
          await tester.ensureVisible(_refundMemoField);
          await tester.pump();
          await tester.enterText(_refundMemoField, memo);
        }

        testWidgets('offers an optional memo and refuses an EVM address', (
          tester,
        ) async {
          final app = await open(tester, tracked: [stellar()]);

          expect(
            find.text(_t.cross_chain_transfer_refund_message('Stellar')),
            findsOneWidget,
          );
          expect(_refundMemoField, findsOneWidget);
          expect(
            find.text(_t.cross_chain_transfer_refund_memo_help),
            findsOneWidget,
          );

          await typeMemo(tester, '12345');
          await submit(tester, app, evmAddress);
          expect(
            find.text(
              _t.cross_chain_transfer_refund_issue_other_network('Stellar'),
            ),
            findsOneWidget,
          );
          expect(repository.memos, isEmpty);
          await app.close(tester);
        });

        testWidgets('sends a Stellar address with its memo', (tester) async {
          final app = await open(tester, tracked: [stellar()]);

          await typeMemo(tester, '12345');
          await submit(tester, app, stellarAddress);

          expect(repository.calls, contains('setRefundAddress:$_id'));
          expect(repository.memos, ['12345']);
          expect(
            find.text(_t.cross_chain_transfer_refund_saved),
            findsOneWidget,
          );
          await app.close(tester);
        });

        testWidgets('sends no memo when the user gave none', (tester) async {
          final app = await open(tester, tracked: [stellar()]);

          await submit(tester, app, stellarAddress);

          expect(repository.memos, [null]);
          await app.close(tester);
        });
      });

      testWidgets('is never asked on a send: its refund goes to the wallet', (
        tester,
      ) async {
        final app = await open(
          tester,
          tracked: [
            _inPhase(
              fakeTransfer(createdAt: clock.now()),
              CrossChainPhase.needsAttention,
              needsRefundAddress: true,
            ),
          ],
        );
        expect(_refundField, findsNothing);
        await app.close(tester);
      });
    });

    group('the cancel of a receive', () {
      Future<void> cancel(WidgetTester tester, TestApp app) async {
        await tester.ensureVisible(_cancel);
        await tester.pump();
        await tester.tap(_cancel);
        await app.settle(tester);
        expect(find.text(_t.cross_chain_transfer_cancel_title), findsOneWidget);
        await tester.tap(find.text(_t.cross_chain_transfer_cancel_confirm));
        await app.settle(tester);
      }

      testWidgets('refused in the first minutes says why and keeps the '
          'transfer', (tester) async {
        repository.cancelResult = const Left(
          CrossChainFailure(CrossChainErrorCode.providerRejected),
        );
        final app = await open(tester, tracked: [receive()]);

        await cancel(tester, app);

        expect(repository.calls, contains('cancel:$_id'));
        expect(
          find.text(_t.cross_chain_transfer_cancel_too_early),
          findsOneWidget,
        );
        expect(tracker.current.single.phase, CrossChainPhase.awaitingDeposit);
        expect(
          statusTitle(_t.cross_chain_phase_awaiting_deposit),
          findsOneWidget,
        );
        expect(_cancel, findsOneWidget);
        await app.close(tester);
      });

      testWidgets('refused later shows the text of the failure', (
        tester,
      ) async {
        repository.cancelResult = const Left(
          CrossChainFailure(CrossChainErrorCode.network),
        );
        final app = await open(
          tester,
          tracked: [receive(age: const Duration(minutes: 6))],
        );

        await cancel(tester, app);

        expect(
          find.text(crossChainErrorCodeText(_t, CrossChainErrorCode.network)),
          findsOneWidget,
        );
        expect(
          find.text(_t.cross_chain_transfer_cancel_too_early),
          findsNothing,
        );
        await app.close(tester);
      });

      testWidgets('accepted ends the transfer as expired', (tester) async {
        final app = await open(
          tester,
          tracked: [receive(age: const Duration(minutes: 6))],
        );

        await cancel(tester, app);

        expect(find.text(_t.cross_chain_transfer_cancel_done), findsOneWidget);
        expect(tracker.current.single.phase, CrossChainPhase.expired);
        expect(statusTitle(_t.cross_chain_phase_expired), findsOneWidget);
        expect(_cancel, findsNothing);
        await app.close(tester);
      });

      testWidgets('kept when the user changes their mind', (tester) async {
        final app = await open(tester, tracked: [receive()]);

        await tester.ensureVisible(_cancel);

        await tester.pump();
        await tester.tap(_cancel);
        await app.settle(tester);
        await tester.tap(find.text(_t.cross_chain_transfer_cancel_keep));
        await app.settle(tester);

        expect(repository.calls.where((c) => c.startsWith('cancel')), isEmpty);
        await app.close(tester);
      });
    });

    testWidgets('reads a transfer the tracker does not know yet from the '
        'store', (tester) async {
      repository.stored = [receive()];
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
      _t.cross_chain_receive_countdown_days(2, 3),
    );
    expect(
      crossChainTimeLeft(_t, const Duration(hours: 5, minutes: 6)),
      _t.cross_chain_receive_countdown_hours(5, 6),
    );
    expect(
      crossChainTimeLeft(_t, const Duration(minutes: 7, seconds: 8)),
      _t.cross_chain_receive_countdown_minutes(7, 8),
    );
    expect(
      crossChainTimeLeft(_t, const Duration(seconds: -3)),
      _t.cross_chain_receive_countdown_minutes(0, 0),
    );
  });
}

extension on CrossChainTransfer {
  /// This transfer with the amount SideShift saw in the deposit.
  CrossChainTransfer withDeposit(String amount) => CrossChainTransfer(
    id: id,
    direction: direction,
    network: network,
    coin: coin,
    phase: phase,
    status: status,
    fixedRate: fixedRate,
    createdAt: createdAt,
    updatedAt: updatedAt,
    expiresAt: expiresAt,
    depositAddress: depositAddress,
    depositMemo: depositMemo,
    depositMin: depositMin,
    depositMax: depositMax,
    depositAmount: amount,
    settleAmount: settleAmount,
    networkFee: networkFee,
    amountUnits: amountUnits,
    counterpartyAddress: counterpartyAddress,
    refundAddress: refundAddress,
    fundingTxid: fundingTxid,
    depositHash: depositHash,
    settleHash: settleHash,
    issue: issue,
    needsRefundAddress: needsRefundAddress,
    isTerminal: isTerminal,
  );
}
