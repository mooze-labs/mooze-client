import 'dart:async';
import 'package:mooze_mobile/domain/entities/payjoin_refusal.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mooze_mobile/database/database.dart' show AppDatabase;
import 'package:mooze_mobile/domain/entities/balance.dart' as v2;
import 'package:mooze_mobile/domain/entities/broadcast_result.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/liquid_utxo.dart';
import 'package:mooze_mobile/domain/entities/receive_address.dart';
import 'package:mooze_mobile/domain/entities/send_draft.dart';
import 'package:mooze_mobile/domain/entities/send_request.dart';
import 'package:mooze_mobile/domain/entities/transaction.dart' as v2;
import 'package:mooze_mobile/domain/failures/failure.dart';
import 'package:mooze_mobile/domain/services/bitcoin_wallet_service.dart';
import 'package:mooze_mobile/domain/services/liquid_wallet_service.dart';
import 'package:mooze_mobile/features/wallet/data/repositories/service_backed_wallet_repository.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/partially_signed_transaction.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/transaction.dart';
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';
import 'package:mooze_mobile/features/wallet/domain/errors.dart';
import 'package:mooze_mobile/shared/concurrency/liquid_spend_coordinator.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

import '../../../shared/database_test_helpers.dart';

class _MockLiquid extends Mock implements LiquidWalletService {}

class _MockBitcoin extends Mock implements BitcoinWalletService {}

const _lqAddr =
    'lq1qqfk0uw9vlmqlggzs7cxmw49x8ks37l87udspmpt3ssgxjrkqqlww63xvus3c5gaz89r2kd393c4fvurwxf06qj87y2kd3vsln';
const _btcAddr = 'bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq';

ServiceFailure _fail(String m, [ChainId chain = ChainId.bitcoin]) =>
    ServiceFailure(m, chain: chain);

v2.Transaction _v2Tx({
  required String id,
  required ChainId chain,
  required v2.TransactionDirection direction,
  int amount = 100000,
  int fee = 200,
  DateTime? at,
  v2.TransactionStatus status = v2.TransactionStatus.confirmed,
  int confirmations = 0,
  String? assetId,
  String? fromAssetId,
  String? toAssetId,
  int? sentAmountSat,
  int? receivedAmountSat,
}) {
  return v2.Transaction(
    id: id,
    chain: chain,
    direction: direction,
    status: status,
    amountSat: amount,
    feeSat: fee,
    timestamp: at ?? DateTime.utc(2026, 1, 1),
    confirmations: confirmations,
    assetId: assetId,
    fromAssetId: fromAssetId,
    toAssetId: toAssetId,
    sentAmountSat: sentAmountSat,
    receivedAmountSat: receivedAmountSat,
    source: chain == ChainId.bitcoin
        ? v2.TransactionSource.bdk
        : v2.TransactionSource.lwk,
  );
}

BroadcastResult _broadcast(ChainId chain, String txid, int amount) {
  return BroadcastResult(
    chain: chain,
    txId: txid,
    feePaidSat: 150,
    transaction: _v2Tx(
      id: txid,
      chain: chain,
      direction: v2.TransactionDirection.outgoing,
      amount: amount,
      status: v2.TransactionStatus.pending,
    ),
  );
}

SendDraft _draft(
  ChainId chain,
  String id,
  int amount,
  int fee, {
  bool drain = false,
  String? assetId,
}) =>
    SendDraft(
      draftId: id,
      chain: chain,
      destination: chain == ChainId.bitcoin ? _btcAddr : _lqAddr,
      assetId: assetId,
      amountSat: BigInt.from(amount),
      feeSat: BigInt.from(fee),
      drain: drain,
      inputs: const ['coin:0'],
      expiresAt: DateTime.utc(2100),
    );

void main() {
  late _MockLiquid liquid;
  late _MockBitcoin bitcoin;
  late ServiceBackedWalletRepository repo;

  setUpAll(() {
    registerFallbackValue(BigInt.zero);
    registerFallbackValue(
      const SendRequest(chain: ChainId.bitcoin, destination: '', amountSat: 0),
    );
  });

  setUp(() {
    liquid = _MockLiquid();
    bitcoin = _MockBitcoin();
    repo = ServiceBackedWalletRepository(
      liquid: liquid,
      bitcoin: bitcoin,
      spendCoordinator: LiquidSpendCoordinator(),
    );
  });

  group('getBalance', () {
    test('maps Liquid assets and BTC into the legacy balance map', () async {
      when(() => liquid.getBalance()).thenAnswer(
        (_) async => Right(
          v2.Balance(
            assets: const [
              v2.AssetBalance(
                chain: ChainId.liquid,
                assetId: lbtcAssetId,
                amountSat: 1000,
              ),
              v2.AssetBalance(
                chain: ChainId.liquid,
                assetId: usdtAssetId,
                amountSat: 2000,
              ),
              v2.AssetBalance(
                chain: ChainId.liquid,
                assetId: depixAssetId,
                amountSat: 3000,
              ),
              v2.AssetBalance(
                chain: ChainId.liquid,
                assetId: 'deadbeef',
                amountSat: 9,
              ),
            ],
            snapshotAt: DateTime.utc(2026),
          ),
        ),
      );
      when(() => bitcoin.getBalance()).thenAnswer(
        (_) async => Right(
          v2.Balance(
            assets: const [
              v2.AssetBalance(chain: ChainId.bitcoin, amountSat: 5000),
            ],
            snapshotAt: DateTime.utc(2026),
          ),
        ),
      );

      final balance = (await repo.getBalance().run()).getOrElse((_) => {});

      expect(balance, {
        Asset.lbtc: BigInt.from(1000),
        Asset.usdt: BigInt.from(2000),
        Asset.depix: BigInt.from(3000),
        Asset.btc: BigInt.from(5000),
      });
    });

    test('a failing service is skipped, not fatal', () async {
      when(() => liquid.getBalance())
          .thenAnswer((_) async => Left(_fail('down', ChainId.liquid)));
      when(() => bitcoin.getBalance()).thenAnswer(
        (_) async => Right(
          v2.Balance(
            assets: const [
              v2.AssetBalance(chain: ChainId.bitcoin, amountSat: 42),
            ],
            snapshotAt: DateTime.utc(2026),
          ),
        ),
      );

      final balance = (await repo.getBalance().run()).getOrElse((_) => {});
      expect(balance, {Asset.btc: BigInt.from(42)});
    });
  });

  group('invoices', () {
    test('bitcoin invoice carries the bare address', () async {
      when(() => bitcoin.nextReceiveAddress()).thenAnswer(
        (_) async => const Right(
          ReceiveAddress(chain: ChainId.bitcoin, address: _btcAddr),
        ),
      );

      final req = (await repo
              .createBitcoinInvoice(Some(BigInt.from(5000)), const Some('x'))
              .run())
          .toNullable()!;

      expect(req.address, _btcAddr);
      expect(req.asset, Asset.btc);
      expect(req.blockchain, Blockchain.bitcoin);
      expect(req.amount, BigInt.from(5000));
      expect(req.description, 'x');
    });

    test('L-BTC invoice is a liquidnetwork URI when an amount is set',
        () async {
      when(() => liquid.getReceiveAddress())
          .thenAnswer((_) async => const Right(_lqAddr));

      final withAmount = (await repo
              .createLiquidBitcoinInvoice(Some(BigInt.from(1000)), const None())
              .run())
          .toNullable()!;
      expect(
        withAmount.address,
        'liquidnetwork:$_lqAddr?assetid=$lbtcAssetId&amount=0.00001000',
      );

      final bare = (await repo
              .createLiquidBitcoinInvoice(const None(), const None())
              .run())
          .toNullable()!;
      expect(bare.address, _lqAddr);
      expect(bare.asset, Asset.lbtc);
    });

    test('stablecoin invoice always carries the asset id', () async {
      when(() => liquid.getReceiveAddress())
          .thenAnswer((_) async => const Right(_lqAddr));

      final req = (await repo
              .createStablecoinInvoice(
                Asset.usdt,
                Some(BigInt.from(1250000000)),
                const None(),
              )
              .run())
          .toNullable()!;
      expect(
        req.address,
        'liquidnetwork:$_lqAddr?amount=12.50000000&assetid=$usdtAssetId',
      );
      expect(req.asset, Asset.usdt);
    });

    test('receive address failure maps to sdkError', () async {
      when(() => liquid.getReceiveAddress())
          .thenAnswer((_) async => Left(_fail('boom', ChainId.liquid)));
      final err = (await repo.getLiquidReceiveAddress().run())
          .getLeft()
          .toNullable()!;
      expect(err.type, WalletErrorType.sdkError);
      expect(err.customDescription, 'Erro ao obter endereço Liquid: boom');
    });
  });

  group('bitcoin build + send', () {
    test('build keeps a draft with the requested rate, and reviews its '
        'amount and fee', () async {
      when(() => bitcoin.prepareSendDraft(any())).thenAnswer(
          (_) async => Right(_draft(ChainId.bitcoin, 'd-1', 50000, 321)));

      final p = (await repo
              .buildOnchainBitcoinPaymentTransaction(
                _btcAddr,
                BigInt.from(50000),
                7,
              )
              .run())
          .toNullable()!;

      expect(p.draftId, 'd-1');
      expect(p.networkFees, BigInt.from(321));
      expect(p.amount, BigInt.from(50000));
      expect(p.drain, isFalse);
      expect(p.feeRateSatPerVByte, 7);
      final req =
          verify(() => bitcoin.prepareSendDraft(captureAny())).captured.single
              as SendRequest;
      expect(req.chain, ChainId.bitcoin);
      expect(req.destination, _btcAddr);
      expect(req.amountSat, 50000);
      expect(req.feeRateOverrideSatPerVByte, 7.0);
      expect(req.drain, isFalse);
      verifyNever(() => bitcoin.estimateFee(any()));
    });

    test('drain amount is what the built drain pays, not the balance minus '
        'the fee', () async {
      when(() => bitcoin.prepareSendDraft(any())).thenAnswer((_) async =>
          Right(_draft(ChainId.bitcoin, 'd-2', 79600, 400, drain: true)));

      final p = (await repo
              .buildDrainOnchainBitcoinTransaction(_btcAddr)
              .run())
          .toNullable()!;

      expect(p.draftId, 'd-2');
      expect(p.drain, isTrue);
      expect(p.amount, BigInt.from(79600));
      expect(p.networkFees, BigInt.from(400));
      final req =
          verify(() => bitcoin.prepareSendDraft(captureAny())).captured.single
              as SendRequest;
      expect(req.drain, isTrue);
      verifyNever(() => bitcoin.getBalance());
    });

    test('a drain that pays nothing is insufficientFunds', () async {
      when(() => bitcoin.prepareSendDraft(any())).thenAnswer((_) async =>
          Right(_draft(ChainId.bitcoin, 'd-3', 0, 400, drain: true)));

      final err = (await repo
              .buildDrainOnchainBitcoinTransaction(_btcAddr)
              .run())
          .getLeft()
          .toNullable()!;

      expect(err.type, WalletErrorType.insufficientFunds);
    });

    test('build maps an address failure to invalidAddress', () async {
      when(() => bitcoin.prepareSendDraft(any())).thenAnswer(
        (_) async => Left(_fail('invalid address: bad checksum')),
      );
      final err = (await repo
              .buildOnchainBitcoinPaymentTransaction(_btcAddr, BigInt.one)
              .run())
          .getLeft()
          .toNullable()!;
      expect(err.type, WalletErrorType.invalidAddress);
    });

    test('build types a short balance, for the form to read', () async {
      when(() => bitcoin.prepareSendDraft(any()))
          .thenAnswer((_) async => Left(_fail('InsufficientFunds')));
      final err = (await repo
              .buildOnchainBitcoinPaymentTransaction(_btcAddr, BigInt.one)
              .run())
          .getLeft()
          .toNullable()!;
      expect(err.type, WalletErrorType.insufficientFunds);
      expect(err.customDescription, 'InsufficientFunds');
    });

    test('build maps other failures to transactionFailed', () async {
      when(() => bitcoin.prepareSendDraft(any()))
          .thenAnswer((_) async => Left(_fail('psbt sign failed')));
      final err = (await repo
              .buildOnchainBitcoinPaymentTransaction(_btcAddr, BigInt.one)
              .run())
          .getLeft()
          .toNullable()!;
      expect(err.type, WalletErrorType.transactionFailed);
      expect(err.customDescription, 'psbt sign failed');
    });

    test('send signs the reviewed draft and writes the legacy row', () async {
      final AppDatabase db = buildInMemoryDatabase();
      addTearDown(db.close);
      repo = ServiceBackedWalletRepository(bitcoin: bitcoin, database: db);
      when(() => bitcoin.sendDraft(any())).thenAnswer(
        (_) async => Right(_broadcast(ChainId.bitcoin, 'txid-1', 60000)),
      );

      final tx = (await repo
              .sendOnchainBitcoinPayment(
                PreparedOnchainBitcoinTransaction(
                  draftId: 'd-1',
                  destination: _btcAddr,
                  amount: BigInt.from(60000),
                  networkFees: BigInt.from(150),
                  drain: true,
                  feeRateSatPerVByte: 3,
                ),
              )
              .run())
          .toNullable()!;

      expect(tx.id, 'txid-1');
      expect(tx.asset, Asset.btc);
      expect(tx.type, TransactionType.send);
      expect(tx.status, TransactionStatus.pending);
      expect(tx.amount, BigInt.from(60000));
      verify(() => bitcoin.sendDraft('d-1')).called(1);

      final row = await db.getTransactionById('txid-1');
      expect(row, isNotNull);
      // The stored record carries what the recipient got, as reviewed.
      expect(row!.amount, BigInt.from(60000));
      expect(row.blockchain, 'bitcoin');
      expect(row.type, 'send');
      expect(row.address, _btcAddr);
    });

    test('a transaction with no draft is never signed', () async {
      final err = (await repo
              .sendOnchainBitcoinPayment(
                PreparedOnchainBitcoinTransaction(
                  destination: _btcAddr,
                  amount: BigInt.from(1),
                  networkFees: BigInt.zero,
                  drain: false,
                ),
              )
              .run())
          .getLeft()
          .toNullable()!;
      expect(err.type, WalletErrorType.draftStale);
      verifyNever(() => bitcoin.sendDraft(any()));
      verifyNever(() => bitcoin.sendOnchainBounded(any(),
          maxFeeSat: any(named: 'maxFeeSat')));
    });

    test('send maps a broadcast failure to connectionError', () async {
      when(() => bitcoin.sendDraft(any())).thenAnswer(
        (_) async => Left(_fail('bdk sendOnchain failed: broadcast: timeout')),
      );
      final err = (await repo
              .sendOnchainBitcoinPayment(
                PreparedOnchainBitcoinTransaction(
                  draftId: 'd-1',
                  destination: _btcAddr,
                  amount: BigInt.from(1),
                  networkFees: BigInt.zero,
                  drain: false,
                ),
              )
              .run())
          .getLeft()
          .toNullable()!;
      expect(err.type, WalletErrorType.connectionError);
    });
  });

  group('liquid build + send', () {
    test('L-BTC build and send go through the Liquid service, as one draft',
        () async {
      when(() => liquid.prepareSendDraft(any())).thenAnswer(
          (_) async => Right(_draft(ChainId.liquid, 'lq-1', 1000, 26)));
      when(() => liquid.sendDraft(any())).thenAnswer(
        (_) async => Right(_broadcast(ChainId.liquid, 'lq-tx', 1000)),
      );

      final p = (await repo
              .buildLiquidBitcoinPaymentTransaction(_lqAddr, BigInt.from(1000))
              .run())
          .toNullable()!;
      expect(p.draftId, 'lq-1');
      expect(p.networkFees, BigInt.from(26));
      expect(p.blockchain, Blockchain.liquid);

      final tx = (await repo.sendL2BitcoinPayment(p).run()).toNullable()!;
      expect(tx.id, 'lq-tx');
      expect(tx.asset, Asset.lbtc);
      expect(tx.blockchain, Blockchain.liquid);
      expect(tx.feesSat, BigInt.from(150));

      final req =
          verify(() => liquid.prepareSendDraft(captureAny())).captured.single
              as SendRequest;
      expect(req.chain, ChainId.liquid);
      expect(req.assetId, isNull);
      expect(req.amountSat, 1000);
      verify(() => liquid.sendDraft('lq-1')).called(1);
    });

    test('L-BTC drain reads amount and fee from its draft', () async {
      when(() => liquid.prepareSendDraft(any())).thenAnswer((_) async =>
          Right(_draft(ChainId.liquid, 'lq-2', 9970, 30, drain: true)));

      final p = (await repo.buildDrainLiquidBitcoinTransaction(_lqAddr).run())
          .toNullable()!;
      expect(p.draftId, 'lq-2');
      expect(p.drain, isTrue);
      expect(p.amount, BigInt.from(9970));
      expect(p.networkFees, BigInt.from(30));
      final req =
          verify(() => liquid.prepareSendDraft(captureAny())).captured.single
              as SendRequest;
      expect(req.drain, isTrue);
    });

    test('on-chain build with a Liquid destination routes to Liquid',
        () async {
      when(() => liquid.prepareSendDraft(any())).thenAnswer(
          (_) async => Right(_draft(ChainId.liquid, 'lq-3', 500, 30)));

      final p = (await repo
              .buildOnchainBitcoinPaymentTransaction(_lqAddr, BigInt.from(500))
              .run())
          .toNullable()!;
      expect(p.draftId, 'lq-3');
      expect(p.networkFees, BigInt.from(30));
      verifyNever(() => bitcoin.prepareSendDraft(any()));
    });

    test('stablecoin build, drain and send carry the asset id', () async {
      when(() => liquid.prepareSendDraft(any())).thenAnswer((i) async {
        final req = i.positionalArguments.single as SendRequest;
        return Right(req.drain
            ? _draft(ChainId.liquid, 'usdt-drain', 250000000, 40,
                drain: true, assetId: usdtAssetId)
            : _draft(ChainId.liquid, 'usdt-1', 100000000, 40,
                assetId: usdtAssetId));
      });
      when(() => liquid.getBalance()).thenAnswer(
        (_) async => Right(
          v2.Balance(
            assets: const [
              v2.AssetBalance(
                chain: ChainId.liquid,
                assetId: usdtAssetId,
                amountSat: 250000000,
              ),
            ],
            snapshotAt: DateTime.utc(2026),
          ),
        ),
      );
      when(() => liquid.sendDraft(any())).thenAnswer(
        (_) async => Right(_broadcast(ChainId.liquid, 'usdt-tx', 100000000)),
      );

      final p = (await repo
              .buildStablecoinPaymentTransaction(_lqAddr, Asset.usdt, 1.0)
              .run())
          .toNullable()!;
      expect(p.networkFees, BigInt.from(40));
      expect(p.satoshi, BigInt.from(100000000));

      final drain = (await repo
              .buildDrainStablecoinTransaction(_lqAddr, Asset.usdt)
              .run())
          .toNullable()!;
      expect(drain.draftId, 'usdt-drain');
      expect(drain.drain, isTrue);
      expect(drain.amount, 2.5);

      final tx = (await repo.sendStablecoinPayment(p).run()).toNullable()!;
      expect(tx.asset, Asset.usdt);
      final reqs = verify(() => liquid.prepareSendDraft(captureAny()))
          .captured
          .cast<SendRequest>();
      expect(reqs.map((r) => r.assetId), [usdtAssetId, usdtAssetId]);
      verify(() => liquid.sendDraft('usdt-1')).called(1);
    });

    test('stablecoin drain with zero balance is insufficientFunds', () async {
      when(() => liquid.getBalance()).thenAnswer(
        (_) async => Right(
          v2.Balance(assets: const [], snapshotAt: DateTime.utc(2026)),
        ),
      );
      final err = (await repo
              .buildDrainStablecoinTransaction(_lqAddr, Asset.depix)
              .run())
          .getLeft()
          .toNullable()!;
      expect(err.type, WalletErrorType.insufficientFunds);
    });

    group('a USDT send without L-BTC for the fee', () {
      ServiceFailure refused(PayjoinRefusal refusal) => ServiceFailure(
            'payjoin refused: ${refusal.name}',
            chain: ChainId.liquid,
            kind: ServiceFailureKind.payjoinRejected,
            payjoinRefusal: refusal,
          );

      // SideSwap's L-BTC pays 46 sats of network fee, for 0.08524882 USDT.
      SendDraft payjoin(SendRequest req) => SendDraft(
            draftId: req.drain ? 'pj-drain' : 'pj-1',
            chain: ChainId.liquid,
            destination: req.destination,
            assetId: req.assetId,
            amountSat:
                req.drain ? BigInt.from(241475118) : BigInt.from(req.amountSat),
            feeSat: BigInt.from(46),
            drain: req.drain,
            inputs: const ['coin:0'],
            expiresAt: DateTime.utc(2100),
            feeAssetId: req.assetId,
            assetFeeSat: BigInt.from(8524882),
          );

      Future<WalletError> refusedWith(PayjoinRefusal refusal) async {
        when(() => liquid.preparePayjoinSendDraft(any()))
            .thenAnswer((_) async => Left(refused(refusal)));
        return (await repo
                .buildStablecoinPaymentTransaction(_lqAddr, Asset.usdt, 1.0)
                .run())
            .getLeft()
            .toNullable()!;
      }

      setUp(() {
        when(() => liquid.prepareSendDraft(any())).thenAnswer(
          (_) async => const Left(
            ServiceFailure(
              'insufficient L-BTC for fees: missing 120 sats',
              chain: ChainId.liquid,
            ),
          ),
        );
        when(() => liquid.getBalance()).thenAnswer(
          (_) async => Right(
            v2.Balance(
              assets: const [
                v2.AssetBalance(
                  chain: ChainId.liquid,
                  assetId: usdtAssetId,
                  amountSat: 250000000,
                ),
              ],
              snapshotAt: DateTime.utc(2026),
            ),
          ),
        );
      });

      test('becomes a PayJoin: no L-BTC fee, SideSwap\'s fee in USDT, '
          'confirmed as any draft', () async {
        when(() => liquid.preparePayjoinSendDraft(any())).thenAnswer(
          (i) async =>
              Right(payjoin(i.positionalArguments.single as SendRequest)),
        );
        when(() => liquid.sendDraft(any())).thenAnswer(
          (_) async => Right(_broadcast(ChainId.liquid, 'pj-tx', 100000000)),
        );

        final p = (await repo
                .buildStablecoinPaymentTransaction(_lqAddr, Asset.usdt, 1.0)
                .run())
            .toNullable()!;
        expect(p.draftId, 'pj-1');
        expect(p.networkFees, BigInt.zero, reason: 'no L-BTC from the wallet');
        expect(p.assetFee, BigInt.from(8524882));
        expect(p.paysFeeInAsset, isTrue);

        final drain = (await repo
                .buildDrainStablecoinTransaction(_lqAddr, Asset.usdt)
                .run())
            .toNullable()!;
        expect(drain.amount, 2.41475118, reason: 'the balance minus the fee');

        final asked = verify(() => liquid.preparePayjoinSendDraft(captureAny()))
            .captured
            .cast<SendRequest>();
        expect(asked.map((r) => (r.assetId, r.drain)),
            [(usdtAssetId, false), (usdtAssetId, true)]);
        await repo.sendStablecoinPayment(p).run();
        verify(() => liquid.sendDraft('pj-1')).called(1);
      });

      test('USDT that does not cover the amount and the fee is '
          'insufficientFunds', () async {
        final err = await refusedWith(PayjoinRefusal.insufficientAsset);
        expect(err.type, WalletErrorType.insufficientFunds);
      });

      test('a PayJoin that cannot help still asks for L-BTC', () async {
        for (final refusal in [
          PayjoinRefusal.assetNotOffered,
          PayjoinRefusal.feeAboveCap,
          PayjoinRefusal.other,
        ]) {
          final err = await refusedWith(refusal);
          expect(err.type, WalletErrorType.insufficientFeeAsset,
              reason: refusal.name);
        }
      });
    });

    test('a send that timed out on the spend lock never broadcasts, so a '
        'retry sends exactly once', () async {
      final coordinator = LiquidSpendCoordinator(
        acquireTimeout: const Duration(milliseconds: 20),
      );
      final lockedRepo = ServiceBackedWalletRepository(
        liquid: liquid,
        bitcoin: bitcoin,
        spendCoordinator: coordinator,
      );
      when(() => liquid.sendDraft(any())).thenAnswer(
        (_) async => Right(_broadcast(ChainId.liquid, 'lq-tx', 1000)),
      );
      final psbt = PreparedLayer2BitcoinTransaction(
        draftId: 'lq-1',
        destination: _lqAddr,
        amount: BigInt.from(1000),
        networkFees: BigInt.from(26),
        blockchain: Blockchain.liquid,
        drain: false,
      );

      final gate = Completer<void>();
      final swap = coordinator.protect('asset-swap', () => gate.future);
      await Future<void>.delayed(Duration.zero);

      final first = await lockedRepo.sendL2BitcoinPayment(psbt).run();
      expect(first.isLeft(), isTrue);

      gate.complete();
      await swap;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      verifyNever(() => liquid.sendDraft(any()));
      expect(
        first.getLeft().toNullable()!.customDescription,
        contains('Nada foi enviado'),
      );

      final retry = await lockedRepo.sendL2BitcoinPayment(psbt).run();
      expect(retry.toNullable()!.id, 'lq-tx');
      verify(() => liquid.sendDraft(any())).called(1);
    });

    test('an L-BTC send of the on-chain flow waits for the spend lock, and '
        'one that timed out on it signs nothing', () async {
      final coordinator = LiquidSpendCoordinator(
        acquireTimeout: const Duration(milliseconds: 20),
      );
      final lockedRepo = ServiceBackedWalletRepository(
        liquid: liquid,
        bitcoin: bitcoin,
        spendCoordinator: coordinator,
      );
      final holders = <String?>[];
      when(() => liquid.sendDraft(any())).thenAnswer((_) async {
        holders.add(coordinator.currentHolder);
        return Right(_broadcast(ChainId.liquid, 'lq-tx', 1000));
      });
      final psbt = PreparedOnchainBitcoinTransaction(
        draftId: 'lq-1',
        destination: _lqAddr,
        amount: BigInt.from(1000),
        networkFees: BigInt.from(26),
        drain: false,
      );

      final gate = Completer<void>();
      final swap = coordinator.protect('asset-swap', () => gate.future);
      await Future<void>.delayed(Duration.zero);

      final first = await lockedRepo.sendOnchainBitcoinPayment(psbt).run();
      expect(
        first.getLeft().toNullable()!.customDescription,
        contains('Nada foi enviado'),
      );

      gate.complete();
      await swap;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      verifyNever(() => liquid.sendDraft(any()));

      final retry = await lockedRepo.sendOnchainBitcoinPayment(psbt).run();
      expect(retry.toNullable()!.id, 'lq-tx');
      expect(holders, ['lwk:sendOnchainLiquid']);
      verify(() => liquid.sendDraft('lq-1')).called(1);
    });

    test('a transaction with no draft is never signed', () async {
      final err = (await repo
              .sendL2BitcoinPayment(
                PreparedLayer2BitcoinTransaction(
                  destination: _lqAddr,
                  amount: BigInt.from(10),
                  networkFees: BigInt.zero,
                  blockchain: Blockchain.liquid,
                  drain: false,
                ),
              )
              .run())
          .getLeft()
          .toNullable()!;
      expect(err.type, WalletErrorType.draftStale);
      verifyNever(() => liquid.sendDraft(any()));
    });

    test('send failure maps to transactionFailed', () async {
      when(() => liquid.sendDraft(any()))
          .thenAnswer((_) async => Left(_fail('nope', ChainId.liquid)));
      final err = (await repo
              .sendL2BitcoinPayment(
                PreparedLayer2BitcoinTransaction(
                  draftId: 'lq-1',
                  destination: _lqAddr,
                  amount: BigInt.from(10),
                  networkFees: BigInt.zero,
                  blockchain: Blockchain.liquid,
                  drain: false,
                ),
              )
              .run())
          .getLeft()
          .toNullable()!;
      expect(err.type, WalletErrorType.transactionFailed);
      expect(err.customDescription, 'nope');
    });
  });

  group('swap surface and chain metadata', () {
    test('utxos, sign and swap address delegate to the Liquid service',
        () async {
      final utxo = LiquidUtxo(
        txid: 't',
        vout: 1,
        assetId: lbtcAssetId,
        assetBlindingFactor: 'a',
        valueSat: BigInt.from(5),
        valueBlindingFactor: 'v',
      );
      when(() => liquid.getUtxos()).thenAnswer((_) async => Right([utxo]));
      when(() => liquid.getReceiveAddress())
          .thenAnswer((_) async => const Right(_lqAddr));

      expect((await repo.getLiquidUtxos().run()).toNullable(), [utxo]);
      expect((await repo.getLiquidSwapAddress().run()).toNullable(), _lqAddr);
    });

    test('block height failure maps to networkError', () async {
      when(() => bitcoin.getBlockHeight())
          .thenAnswer((_) async => Left(_fail('electrum down')));
      final err = (await repo.getCurrentBitcoinBlockHeight().run())
          .getLeft()
          .toNullable()!;
      expect(err.type, WalletErrorType.networkError);
      expect(
        err.customDescription,
        'Erro ao obter altura do bloco Bitcoin: electrum down',
      );
    });

    test('missing services return "not available"', () async {
      final empty = ServiceBackedWalletRepository();
      final btcErr = (await empty.getBitcoinReceiveAddress().run())
          .getLeft()
          .toNullable()!;
      final lqErr =
          (await empty.getLiquidUtxos().run()).getLeft().toNullable()!;
      expect(btcErr.type, WalletErrorType.sdkError);
      expect(btcErr.customDescription, 'Bitcoin wallet not available');
      expect(lqErr.customDescription, 'Liquid wallet not available');
    });
  });
}
