import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mooze_mobile/domain/entities/asset.dart';
import 'package:mooze_mobile/domain/entities/balance.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/events/transaction_event.dart';
import 'package:mooze_mobile/domain/failures/failure.dart';
import 'package:mooze_mobile/domain/repositories/transaction_store.dart';
import 'package:mooze_mobile/domain/services/bitcoin_wallet_service.dart';
import 'package:mooze_mobile/domain/services/liquid_wallet_service.dart';
import 'package:mooze_mobile/domain/services/service_state.dart';
import 'package:mooze_mobile/features/wallet/data/v2/wallet_repository_impl.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';

import '../../../support/fake_clock.dart';
import '../../../support/log_capture.dart';

class _MockLiquid extends Mock implements LiquidWalletService {}

class _MockBitcoin extends Mock implements BitcoinWalletService {}

class _MockStore extends Mock implements TransactionStore {}

final _btcBalance = Balance(
  assets: const [AssetBalance(chain: ChainId.bitcoin, amountSat: 1500)],
  snapshotAt: DateTime.utc(2026, 11, 24),
);

void main() {
  late _MockBitcoin bitcoin;
  late _MockLiquid liquid;
  late StreamController<TransactionEvent> triggers;

  WalletRepositoryImpl repository() => WalletRepositoryImpl(
    transactionStore: _MockStore(),
    liquid: liquid,
    bitcoin: bitcoin,
    clock: FakeClock(),
    balanceTriggerStream: triggers.stream,
  );

  setUp(() {
    bitcoin = _MockBitcoin();
    liquid = _MockLiquid();
    triggers = StreamController<TransactionEvent>.broadcast();
    addTearDown(triggers.close);
    when(
      () => bitcoin.currentState,
    ).thenReturn(const ServiceState(lifecycle: ServiceLifecycle.connected));
    when(
      () => liquid.currentState,
    ).thenReturn(const ServiceState(lifecycle: ServiceLifecycle.disconnected));
  });

  test('a balance that cannot be read is an error, never a zero', () async {
    when(() => bitcoin.getBalance()).thenAnswer(
      (_) async =>
          const Left(ServiceFailure('electrum down', chain: ChainId.bitcoin)),
    );

    final first = await repository()
        .watchBalanceFor(Asset.btc)
        .first
        .then((value) => value as Object, onError: (Object e) => e);

    expect(first, isA<ServiceFailure>());
  });

  test('a balance that is read is emitted', () async {
    when(
      () => bitcoin.getBalance(),
    ).thenAnswer((_) async => Right(_btcBalance));

    expect(
      await repository().watchBalanceFor(Asset.btc).first,
      BigInt.from(1500),
    );
  });

  test(
    'an error of the trigger stream is logged, and the stream lives on',
    () async {
      when(
        () => bitcoin.getBalance(),
      ).thenAnswer((_) async => Right(_btcBalance));
      final logs = LogCapture();
      final values = <BigInt>[];
      final sub = repository().watchBalanceFor(Asset.btc).listen(values.add);
      addTearDown(sub.cancel);
      await pumpEventQueue();

      triggers.addError(StateError('sync stream broke'));

      final [entry] = await logs.of('WalletRepository', level: LogLevel.debug);
      expect(entry.message, 'balance trigger error');
      expect(values, [BigInt.from(1500)]);
    },
  );
}
