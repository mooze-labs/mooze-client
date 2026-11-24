import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/features/wallet/domain/entities.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/partially_signed_transaction_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/send_funds/review_transaction_screen.dart';
import 'package:mooze_mobile/shared/analytics/analytics.dart';
import 'package:mooze_mobile/shared/analytics/events.dart';
import 'package:mooze_mobile/shared/analytics/providers.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

import '../../../../../support/fake_prices.dart';
import '../../../../../support/fake_wallet.dart';
import '../../../../../support/pump_app.dart';

const _lq =
    'lq1qqfk0uw9vlmqlggzs7cxmw49x8ks37l87udspmpt3ssgxjrkqqlww63xvus3c5gaz89r2kd393c4fvurwxf06qj87y2kd3vsln';

/// The events of a Liquid send that fails with [kind], as they reach the
/// sink: through the review screen and the consent controller's filter.
Future<List<AnalyticsEvent>> _sendFailingWith(
  WidgetTester tester,
  CoreErrorKind kind,
) async {
  final sink = _RecordingSink();
  final wallet = await FakeWallet.connect();
  wallet.core.fails(#liquidConfirmSend, kind);
  final app = await pumpApp(
    tester,
    home: const ReviewTransactionScreen(),
    wallet: wallet,
    stubs: const ['/home'],
    overrides: [
      seededPrices({Asset.btc: 500000}),
      analyticsProvider.overrideWith(
        (ref) => AnalyticsController(
          configured: true,
          store: _Consent(),
          load: (_) async => sink,
        ),
      ),
      psbtProvider.overrideWith(
        (ref) async => Right(
          PreparedLayer2BitcoinTransaction(
            draftId: 'lq-draft',
            destination: _lq,
            amount: BigInt.from(25000),
            networkFees: BigInt.from(26),
            blockchain: Blockchain.liquid,
            drain: false,
          ),
        ),
      ),
    ],
  );
  await app.read(analyticsProvider).start();
  await app.settle(tester);
  if (kind == CoreErrorKind.submissionUnknown) {
    // The journal keeps the send open, as the core would.
    wallet.core.returns(#opsList, [
      OutgoingOperationDto(
        localId: 'op-1',
        kind: OperationKindDto.liquidSend,
        wallet: ChainDto.liquid,
        state: OperationStateDto.unknown,
        blocks: const [SpendKindDto.send],
        createdAtMs: BigInt.from(1700000000000),
        destination: _lq,
        amountSat: BigInt.from(25000),
        feeSat: BigInt.from(26),
        txid: 'tx-1',
      ),
    ]);
  }

  await slideToConfirm(tester);
  await app.settle(tester);

  expect(wallet.core.count(#liquidConfirmSend), 1);
  await app.close(tester);
  return sink.events;
}

void main() {
  testWidgets('a send whose outcome is unknown reaches analytics as '
      'send_failed with submission_unknown', (tester) async {
    final events = await _sendFailingWith(
      tester,
      CoreErrorKind.submissionUnknown,
    );

    expect(
      [
        for (final e in events) {'event': e.name, ...e.properties},
      ],
      [
        {'event': 'send_started', 'chain': 'liquid'},
        {
          'event': 'send_failed',
          'chain': 'liquid',
          'error_code': 'submission_unknown',
        },
      ],
    );
  });

  testWidgets('a send that failed reaches analytics as send_failed with '
      'unknown', (tester) async {
    final events = await _sendFailingWith(tester, CoreErrorKind.invalidInput);

    expect(
      [
        for (final e in events) {'event': e.name, ...e.properties},
      ],
      [
        {'event': 'send_started', 'chain': 'liquid'},
        {'event': 'send_failed', 'chain': 'liquid', 'error_code': 'unknown'},
      ],
    );
  });
}

/// Consent given.
class _Consent implements ConsentStore {
  @override
  bool read() => true;

  @override
  Future<void> write(bool enabled) async {}
}

/// What the controller lets through to PostHog.
class _RecordingSink implements AnalyticsSink {
  final events = <AnalyticsEvent>[];

  @override
  Future<void> capture(AnalyticsEvent event) async => events.add(event);

  @override
  Future<void> stop() async {}
}
