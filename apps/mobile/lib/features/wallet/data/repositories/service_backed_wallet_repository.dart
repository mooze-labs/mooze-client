import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:fpdart/fpdart.dart';

// `Transaction` collides with the legacy domain Transaction below. Only
// `AppDatabase` and `TransactionsCompanion` are needed from drift.
import 'package:mooze_mobile/database/database.dart' hide Transaction;
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/liquid_utxo.dart' as v2;
import 'package:mooze_mobile/domain/entities/send_request.dart';
import 'package:mooze_mobile/domain/failures/failure.dart';
import 'package:mooze_mobile/domain/services/bitcoin_wallet_service.dart';
import 'package:mooze_mobile/domain/services/liquid_wallet_service.dart';
import 'package:mooze_mobile/features/wallet/data/repositories/liquid_spend_wallet.dart';
import 'package:mooze_mobile/features/wallet/data/repositories/wallet_build_error.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/partially_signed_transaction.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/payment_request.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/transaction.dart';
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';
import 'package:mooze_mobile/features/wallet/domain/errors.dart';
import 'package:mooze_mobile/features/wallet/domain/repositories/wallet_repository.dart';
import 'package:mooze_mobile/features/wallet/domain/typedefs.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/concurrency/liquid_spend_coordinator.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

/// Legacy [WalletRepository] backed only by the V2 domain services.
///
/// It depends on [LiquidWalletService] and [BitcoinWalletService], never on
/// mooze-core types. The Core* services implement both interfaces.
///
/// Each method reproduces the behavior of the removed legacy
/// `WalletRepositoryImpl` (BDK/LWK datasources). Liquid send
/// and receive delegate to [LiquidSpendWallet], which already uses only the
/// Liquid service.
class ServiceBackedWalletRepository extends WalletRepository {
  ServiceBackedWalletRepository({
    LiquidWalletService? liquid,
    BitcoinWalletService? bitcoin,
    AppDatabase? database,
    AppLoggerService? logger,
    LiquidSpendCoordinator? spendCoordinator,
  })  : _liquid = liquid,
        _liquidSpend = liquid == null ? null : LiquidSpendWallet(liquid),
        _bitcoin = bitcoin,
        _database = database,
        _logger = logger,
        _spendCoordinator = spendCoordinator ?? LiquidSpendCoordinator.instance;

  final LiquidWalletService? _liquid;
  final LiquidSpendWallet? _liquidSpend;
  final BitcoinWalletService? _bitcoin;
  final AppDatabase? _database;
  final AppLoggerService? _logger;
  final LiquidSpendCoordinator _spendCoordinator;

  static const _liquidUnavailable = 'Liquid wallet not available';
  static const _bitcoinUnavailable = 'Bitcoin wallet not available';

  // ─────────────────────────────────────────── availability helpers

  TaskEither<WalletError, T> _withLiquidSpend<T>(
    TaskEither<WalletError, T> Function(LiquidSpendWallet) fn,
  ) {
    final spend = _liquidSpend;
    if (spend == null) {
      return TaskEither.left(
        const WalletError(WalletErrorType.sdkError, _liquidUnavailable),
      );
    }
    return fn(spend);
  }

  TaskEither<WalletError, T> _withLiquid<T>(
    TaskEither<WalletError, T> Function(LiquidWalletService) fn,
  ) {
    final liquid = _liquid;
    if (liquid == null) {
      return TaskEither.left(
        const WalletError(WalletErrorType.sdkError, _liquidUnavailable),
      );
    }
    return fn(liquid);
  }

  TaskEither<WalletError, T> _withBitcoin<T>(
    TaskEither<WalletError, T> Function(BitcoinWalletService) fn,
  ) {
    final bitcoin = _bitcoin;
    if (bitcoin == null) {
      return TaskEither.left(
        const WalletError(WalletErrorType.sdkError, _bitcoinUnavailable),
      );
    }
    return fn(bitcoin);
  }

  /// Runs [call] and maps a [ServiceFailure] with [onFailure]. A thrown
  /// error goes through [onFailure] as well, with its string as message.
  static TaskEither<WalletError, T> _service<T>(
    Future<Either<ServiceFailure, T>> Function() call,
    WalletError Function(String message) onFailure,
  ) {
    return TaskEither(() async {
      try {
        final r = await call();
        return r.mapLeft((f) => WalletError.fromService(f, onFailure));
      } catch (e) {
        return Left(onFailure(e.toString()));
      }
    });
  }

  // ─────────────────────────────────────────── invoices

  @override
  TaskEither<WalletError, PaymentRequest> createBitcoinInvoice(
    Option<BigInt> amount,
    Option<String> description,
  ) {
    // Same as `BitcoinWallet.createBitcoinInvoice`: the request carries the
    // bare address. The amount is metadata only, not a BIP21 URI.
    return _bitcoinReceiveAddress().map(
      (address) => PaymentRequest(
        address: address,
        blockchain: Blockchain.bitcoin,
        asset: Asset.btc,
        fees: BigInt.zero,
        amount: amount.toNullable(),
        description: description.toNullable(),
      ),
    );
  }

  @override
  TaskEither<WalletError, PaymentRequest> createLiquidBitcoinInvoice(
    Option<BigInt> amount,
    Option<String> description,
  ) {
    return _withLiquidSpend(
      (liquid) => liquid.createLiquidBitcoinInvoice(amount, description),
    );
  }

  @override
  TaskEither<WalletError, PaymentRequest> createStablecoinInvoice(
    Asset asset,
    Option<BigInt> amount,
    Option<String> description,
  ) {
    return _withLiquidSpend(
      (liquid) => liquid.createStablecoinInvoice(asset, amount, description),
    );
  }

  // ─────────────────────────────────────────── build

  @override
  TaskEither<WalletError, PreparedStablecoinTransaction>
      buildStablecoinPaymentTransaction(
    String destination,
    Asset asset,
    double amount,
  ) {
    return _withLiquidSpend(
      (liquid) =>
          liquid.buildStablecoinPaymentTransaction(destination, asset, amount),
    );
  }

  @override
  TaskEither<WalletError, PreparedOnchainBitcoinTransaction>
      buildOnchainBitcoinPaymentTransaction(
    String destination,
    BigInt amount, [
    double? feeRateSatPerVByte,
    Asset? asset,
  ]) {
    if (asset == Asset.lbtc || isLiquidDestination(destination)) {
      return _withLiquidSpend(
        (liquid) => liquid.buildOnchainBitcoinPaymentTransaction(
          destination,
          amount,
          feeRateSatPerVByte,
        ),
      );
    }

    // The core keeps what it built for the review, and the confirm signs
    // that: the same coins, amount and fee.
    return _withBitcoin(
      (btc) => _service(
        () => btc.prepareSendDraft(
          _bitcoinRequest(
            destination: destination,
            amountSat: amount,
            feeRateSatPerVByte: feeRateSatPerVByte,
          ),
        ),
        _bitcoinBuildError,
      ).map(
        (draft) => PreparedOnchainBitcoinTransaction(
          draftId: draft.draftId,
          destination: destination,
          amount: draft.amountSat,
          networkFees: draft.feeSat,
          drain: false,
          feeRateSatPerVByte: feeRateSatPerVByte,
        ),
      ),
    );
  }

  @override
  TaskEither<WalletError, PreparedLayer2BitcoinTransaction>
      buildLiquidBitcoinPaymentTransaction(String destination, BigInt amount) {
    return _withLiquidSpend(
      (liquid) =>
          liquid.buildLiquidBitcoinPaymentTransaction(destination, amount),
    );
  }

  @override
  TaskEither<WalletError, PreparedLayer2BitcoinTransaction>
      buildDrainLiquidBitcoinTransaction(String destination) {
    return _withLiquidSpend(
      (liquid) => liquid.buildDrainLiquidBitcoinTransaction(destination),
    );
  }

  @override
  TaskEither<WalletError, PreparedStablecoinTransaction>
      buildDrainStablecoinTransaction(String destination, Asset asset) {
    return _withLiquidSpend(
      (liquid) => liquid.buildDrainStablecoinTransaction(destination, asset),
    );
  }

  @override
  TaskEither<WalletError, PreparedOnchainBitcoinTransaction>
      buildDrainOnchainBitcoinTransaction(
    String destination, {
    Asset? asset,
    double? feeRateSatPerVbyte,
  }) {
    if (asset == Asset.lbtc || isLiquidDestination(destination)) {
      return _withLiquidSpend(
        (liquid) => liquid.buildDrainOnchainBitcoinTransaction(
          destination,
          feeRateSatPerVbyte: feeRateSatPerVbyte,
        ),
      );
    }

    // The amount is what the built drain pays: the coins it spends minus
    // the fee, fixed at review. The confirm signs that transaction, so a
    // deposit that arrives meanwhile stays in the wallet.
    return _withBitcoin(
      (btc) => _service(
        () => btc.prepareSendDraft(
          _bitcoinRequest(
            destination: destination,
            amountSat: BigInt.zero,
            drain: true,
            feeRateSatPerVByte: feeRateSatPerVbyte,
          ),
        ),
        _bitcoinBuildError,
      ).flatMap((draft) {
        if (draft.amountSat <= BigInt.zero) {
          return TaskEither.left(
            const WalletError(WalletErrorType.insufficientFunds),
          );
        }
        return TaskEither.right(
          PreparedOnchainBitcoinTransaction(
            draftId: draft.draftId,
            destination: destination,
            amount: draft.amountSat,
            networkFees: draft.feeSat,
            drain: true,
            feeRateSatPerVByte: feeRateSatPerVbyte,
          ),
        );
      }),
    );
  }

  // ─────────────────────────────────────────── send

  @override
  TaskEither<WalletError, Transaction> sendL2BitcoinPayment(
    PreparedLayer2BitcoinTransaction psbt,
  ) {
    return _withLiquidSpendLock(
      'lwk:sendL2Bitcoin',
      () => _withLiquidSpend((liquid) => liquid.sendL2BitcoinPayment(psbt)),
    );
  }

  @override
  TaskEither<WalletError, Transaction> sendStablecoinPayment(
    PreparedStablecoinTransaction psbt,
  ) {
    return _withLiquidSpendLock(
      'lwk:sendStablecoin',
      () => _withLiquidSpend((liquid) => liquid.sendStablecoinPayment(psbt)),
    );
  }

  TaskEither<WalletError, Transaction> _withLiquidSpendLock(
    String label,
    TaskEither<WalletError, Transaction> Function() body,
  ) {
    return TaskEither(() async {
      try {
        return await _spendCoordinator.protect(label, () => body().run());
      } on LiquidSpendLockTimeout catch (e) {
        return left(
          WalletError(WalletErrorType.transactionFailed, e.toString()),
        );
      }
    });
  }

  @override
  TaskEither<WalletError, Transaction> sendOnchainBitcoinPayment(
    PreparedOnchainBitcoinTransaction psbt,
  ) {
    if (isLiquidDestination(psbt.destination)) {
      // An L-BTC send like any other: it takes the Liquid spend lock.
      return _withLiquidSpendLock(
        'lwk:sendOnchainLiquid',
        () => _withLiquidSpend(
          (liquid) => liquid.sendOnchainBitcoinPayment(psbt),
        ),
      );
    }

    final draftId = psbt.draftId;
    if (draftId == null) return TaskEither.left(WalletError.noDraft);

    return _withBitcoin(
      (btc) => _service(
        // The service signs and broadcasts the reviewed draft as it was
        // built. It also emits the `created` event, so no
        // `registerExternalBroadcast` call is needed.
        () => btc.sendDraft(draftId),
        _bitcoinSendError,
      ).flatMap(
        (result) => TaskEither(() async {
          // Best-effort write to the legacy drift table, as the old impl
          // did. A DB error must not fail the send: the funds already moved.
          await _persistOutgoingBitcoinTx(
            txid: result.txId,
            destination: psbt.destination,
            amountSats: psbt.amount,
            feeRateSatPerVByte: psbt.feeRateSatPerVByte,
            drain: psbt.drain,
          );
          return Right(
            Transaction(
              id: result.txId,
              amount: psbt.amount,
              blockchain: Blockchain.bitcoin,
              asset: Asset.btc,
              type: TransactionType.send,
              status: TransactionStatus.pending,
              createdAt: DateTime.now(),
            ),
          );
        }),
      ),
    );
  }

  Future<void> _persistOutgoingBitcoinTx({
    required String txid,
    required String destination,
    required BigInt amountSats,
    required double? feeRateSatPerVByte,
    required bool drain,
  }) async {
    final database = _database;
    if (database == null) return;
    try {
      await database.upsertTransaction(
        TransactionsCompanion.insert(
          id: txid,
          assetId: 'btc',
          amount: amountSats,
          type: 'send',
          status: 'pending',
          createdAt: DateTime.now(),
          confirmations: const Value(0),
          txHash: Value(txid),
          address: Value(destination),
          metadata: Value(
            jsonEncode({
              'feeRateSatPerVByte': feeRateSatPerVByte,
              'drain': drain,
            }),
          ),
          blockchain: 'bitcoin',
        ),
      );
      _logger?.info('BitcoinWallet', 'Outgoing BTC tx persisted');
    } catch (e, st) {
      _logger?.error(
        'BitcoinWallet',
        'Failed to persist outgoing BTC tx (broadcast already succeeded)',
        error: e,
        stackTrace: st,
      );
    }
  }

  // ─────────────────────────────────────────── balance

  @override
  TaskEither<WalletError, Balance> getBalance() {
    return TaskEither.tryCatch(
      () async {
        final Balance balance = {};

        // The Liquid service holds every Liquid asset (L-BTC, USDt, DePix).
        final liquid = _liquid;
        if (liquid != null) {
          final r = await _safe(liquid.getBalance);
          r.fold(
            (err) => _debug('[getBalance] Liquid balance failed: $err'),
            (b) {
              for (final a in b.assets) {
                if (a.chain != ChainId.liquid) continue;
                final asset = _knownLiquidAsset(a.assetId);
                // NOTE(core): the old impl mapped an unknown asset id to
                // `Asset.btc` (through the lookup of the time). It is skipped here so
                // it cannot show up as on-chain BTC.
                if (asset == null) continue;
                balance[asset] = (balance[asset] ?? BigInt.zero) +
                    BigInt.from(a.amountSat);
              }
            },
          );
        }

        final bitcoin = _bitcoin;
        if (bitcoin != null) {
          final r = await _safe(bitcoin.getBalance);
          r.fold(
            (err) => _debug('[getBalance] Bitcoin balance failed: $err'),
            // NOTE(core): the old impl used BDK `trustedSpendable`. The
            // service exposes the total and a pending part only. The total
            // is used, as the V2 home balance does.
            (b) => balance[Asset.btc] =
                BigInt.from(b.totalSatForChain(ChainId.bitcoin)),
          );
        } else {
          _debug('[getBalance] Bitcoin wallet not available');
        }

        return balance;
      },
      (error, stackTrace) => WalletError(
        WalletErrorType.sdkError,
        'Failed to get balance: $error',
      ),
    );
  }

  /// The legacy asset for a Liquid balance entry. A null id is L-BTC.
  static Asset? _knownLiquidAsset(String? assetId) {
    if (assetId == null) return Asset.lbtc;
    return switch (assetId) {
      lbtcAssetId => Asset.lbtc,
      usdtAssetId => Asset.usdt,
      depixAssetId => Asset.depix,
      _ => null,
    };
  }

  // ─────────────────────────────────────────── receive addresses

  @override
  TaskEither<WalletError, String> getBitcoinReceiveAddress() {
    return _bitcoinReceiveAddress();
  }

  TaskEither<WalletError, String> _bitcoinReceiveAddress() {
    return _withBitcoin(
      (btc) => _service(
        () => btc.nextReceiveAddress(),
        (m) => WalletError(WalletErrorType.sdkError, m),
      ).flatMap((r) {
        final address = r.address;
        if (address == null || address.isEmpty) {
          return TaskEither.left(
            const WalletError(WalletErrorType.sdkError, 'empty address'),
          );
        }
        return TaskEither.right(address);
      }),
    );
  }

  @override
  TaskEither<WalletError, String> getLiquidReceiveAddress() {
    return _withLiquid(
      (liquid) => _service(
        liquid.getReceiveAddress,
        (m) => WalletError(
          WalletErrorType.sdkError,
          'Erro ao obter endereço Liquid: $m',
        ),
      ),
    );
  }

  // ─────────────────────────────────────────── chain metadata

  @override
  TaskEither<WalletError, int> getCurrentBitcoinBlockHeight() {
    return _withBitcoin(
      (btc) => _service(
        btc.getBlockHeight,
        (m) => WalletError(
          WalletErrorType.networkError,
          'Erro ao obter altura do bloco Bitcoin: $m',
        ),
      ),
    );
  }

  // ─────────────────────────────────────────── swap surface

  @override
  TaskEither<WalletError, List<v2.LiquidUtxo>> getLiquidUtxos() {
    return _withLiquid(
      (liquid) => _service(
        liquid.getUtxos,
        (m) => WalletError(
          WalletErrorType.sdkError,
          'Erro ao listar UTXOs Liquid: $m',
        ),
      ),
    );
  }

  @override
  TaskEither<WalletError, String> getLiquidSwapAddress() {
    return _withLiquid(
      (liquid) => _service(
        liquid.getReceiveAddress,
        (m) => WalletError(
          WalletErrorType.sdkError,
          'Erro ao obter endereço Liquid para swap: $m',
        ),
      ),
    );
  }

  // ─────────────────────────────────────────── helpers

  static SendRequest _bitcoinRequest({
    required String destination,
    required BigInt amountSat,
    bool drain = false,
    double? feeRateSatPerVByte,
  }) {
    return SendRequest(
      chain: ChainId.bitcoin,
      destination: destination,
      amountSat: amountSat.toInt(),
      drain: drain,
      feeRateOverrideSatPerVByte: feeRateSatPerVByte,
    );
  }

  /// The old impl returned `invalidAddress` when BDK could not parse the
  /// destination and `transactionFailed` for every other build error.
  ///
  /// NOTE(core): the service reports both as a [ServiceFailure] message,
  /// so the kind comes from the message text.
  static WalletError _bitcoinBuildError(String message) {
    final short = insufficientBalanceError(message);
    if (short != null) return short;
    final lower = message.toLowerCase();
    if (lower.contains('address')) {
      return WalletError(WalletErrorType.invalidAddress, message);
    }
    return WalletError(WalletErrorType.transactionFailed, message);
  }

  /// The old impl returned `connectionError` when the broadcast failed and
  /// the build kinds for build or sign errors.
  static WalletError _bitcoinSendError(String message) {
    final lower = message.toLowerCase();
    if (lower.contains('broadcast') || lower.contains('electrum')) {
      return WalletError(WalletErrorType.connectionError, message);
    }
    return _bitcoinBuildError(message);
  }

  /// Calls [call] and turns a thrown error into a [Left].
  static Future<Either<Object, T>> _safe<T>(
    Future<Either<ServiceFailure, T>> Function() call,
  ) async {
    try {
      return (await call()).mapLeft<Object>((f) => f);
    } catch (e) {
      return Left(e);
    }
  }

  static void _debug(String message) {
    if (kDebugMode) debugPrint('[ServiceBackedWalletRepository] $message');
  }
}
