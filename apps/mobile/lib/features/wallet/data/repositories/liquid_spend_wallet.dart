import 'package:fpdart/fpdart.dart';

import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/payjoin_refusal.dart';
import 'package:mooze_mobile/domain/entities/send_draft.dart';
import 'package:mooze_mobile/domain/entities/send_request.dart';
import 'package:mooze_mobile/domain/services/liquid_wallet_service.dart';
import 'package:mooze_mobile/features/wallet/data/repositories/wallet_build_error.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/partially_signed_transaction.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/payment_request.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/transaction.dart';
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';
import 'package:mooze_mobile/features/wallet/domain/errors.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

/// Legacy Liquid send/receive surface, backed by the V2 Liquid service.
///
/// Keeps the method set of the old Breez-backed `BreezWallet`, so
/// `ServiceBackedWalletRepository` and the screens above it do not change.
/// Every Liquid send (L-BTC and assets) is built once for review, as a
/// draft of the core, and the confirm signs and broadcasts that draft: the
/// signed transaction is the reviewed one. The fee is paid in L-BTC; a USDT
/// or DePix send whose L-BTC does not pay it becomes a PayJoin, where
/// SideSwap's L-BTC pays it for a fee in the sent asset.
class LiquidSpendWallet {
  LiquidSpendWallet(this._liquid);

  final LiquidWalletService _liquid;

  // ─────────────────────────────────────────── receive

  TaskEither<WalletError, PaymentRequest> createLiquidBitcoinInvoice(
    Option<BigInt> amount,
    Option<String> description,
  ) {
    return _receiveAddress().map((address) {
      final sats = amount.toNullable();
      return PaymentRequest(
        address: sats == null
            ? address
            : liquidBip21(address, assetId: Asset.lbtc.id, amount: sats),
        blockchain: Blockchain.liquid,
        asset: Asset.lbtc,
        fees: BigInt.zero,
        amount: sats,
        description: description.toNullable(),
      );
    });
  }

  TaskEither<WalletError, PaymentRequest> createStablecoinInvoice(
    Asset asset,
    Option<BigInt> amount,
    Option<String> description,
  ) {
    return _receiveAddress().map((address) {
      final sats = amount.toNullable();
      return PaymentRequest(
        address: liquidBip21(address, assetId: asset.id, amount: sats),
        blockchain: Blockchain.liquid,
        asset: asset,
        fees: BigInt.zero,
        amount: sats,
        description: description.toNullable(),
      );
    });
  }

  TaskEither<WalletError, String> _receiveAddress() {
    return TaskEither(() async {
      final r = await _liquid.getReceiveAddress();
      return r.mapLeft((f) => WalletError(WalletErrorType.sdkError, f.message));
    });
  }

  // ─────────────────────────────────────────── build (drafts for review)

  TaskEither<WalletError, PreparedLayer2BitcoinTransaction>
  buildLiquidBitcoinPaymentTransaction(String destination, BigInt amount) {
    return _prepare(destination: destination, amountSat: amount).map(
      (d) => PreparedLayer2BitcoinTransaction(
        draftId: d.draftId,
        destination: destination,
        amount: d.amountSat,
        networkFees: d.feeSat,
        blockchain: Blockchain.liquid,
        drain: false,
      ),
    );
  }

  /// The amount is what the built transaction pays: the balance left after
  /// the fee, fixed at review.
  TaskEither<WalletError, PreparedLayer2BitcoinTransaction>
  buildDrainLiquidBitcoinTransaction(String destination) {
    return _prepare(
      destination: destination,
      amountSat: BigInt.zero,
      drain: true,
    ).map(
      (d) => PreparedLayer2BitcoinTransaction(
        draftId: d.draftId,
        destination: destination,
        amount: d.amountSat,
        networkFees: d.feeSat,
        blockchain: Blockchain.liquid,
        drain: true,
      ),
    );
  }

  TaskEither<WalletError, PreparedStablecoinTransaction>
  buildStablecoinPaymentTransaction(
    String destination,
    Asset asset,
    double amount,
  ) {
    final prepared = PreparedStablecoinTransaction(
      destination: destination,
      asset: asset,
      amount: amount,
      networkFees: BigInt.zero,
      drain: false,
    );
    return _prepare(
          destination: destination,
          amountSat: prepared.satoshi,
          assetId: asset.id,
        )
        .orElse(
          (e) => _payjoinFallback(
            e,
            destination: destination,
            amountSat: prepared.satoshi,
            asset: asset,
            drain: false,
          ),
        )
        .map((d) => _stablecoin(d, destination, asset, drain: false));
  }

  TaskEither<WalletError, PreparedStablecoinTransaction>
  buildDrainStablecoinTransaction(String destination, Asset asset) {
    return _assetBalance(asset).flatMap((balance) {
      if (balance <= BigInt.zero) {
        return TaskEither.left(
          const WalletError(WalletErrorType.insufficientFunds),
        );
      }
      return _prepare(
            destination: destination,
            amountSat: balance,
            assetId: asset.id,
            drain: true,
          )
          .orElse(
            (e) => _payjoinFallback(
              e,
              destination: destination,
              amountSat: balance,
              asset: asset,
              drain: true,
            ),
          )
          .map((d) => _stablecoin(d, destination, asset, drain: true));
    });
  }

  /// L-BTC send to a Liquid address through the "on-chain" legacy flow.
  ///
  /// Breez also used this path for L-BTC → BTC chain swaps via Boltz, which
  /// no longer exist. A non-Liquid destination fails here; L-BTC → BTC goes
  /// through the SideSwap peg-out flow instead.
  TaskEither<WalletError, PreparedOnchainBitcoinTransaction>
  buildOnchainBitcoinPaymentTransaction(
    String destination,
    BigInt amount, [
    double? feeRateSatPerVByte,
  ]) {
    if (!isLiquidDestination(destination)) return _unsupportedChainSwap();
    return _prepare(
      destination: destination,
      amountSat: amount,
      feeRateSatPerVByte: feeRateSatPerVByte,
    ).map(
      (d) => PreparedOnchainBitcoinTransaction(
        draftId: d.draftId,
        destination: destination,
        amount: d.amountSat,
        networkFees: d.feeSat,
        drain: false,
        feeRateSatPerVByte: feeRateSatPerVByte,
      ),
    );
  }

  TaskEither<WalletError, PreparedOnchainBitcoinTransaction>
  buildDrainOnchainBitcoinTransaction(
    String destination, {
    double? feeRateSatPerVbyte,
  }) {
    if (!isLiquidDestination(destination)) return _unsupportedChainSwap();
    return _prepare(
      destination: destination,
      amountSat: BigInt.zero,
      drain: true,
      feeRateSatPerVByte: feeRateSatPerVbyte,
    ).map(
      (d) => PreparedOnchainBitcoinTransaction(
        draftId: d.draftId,
        destination: destination,
        amount: d.amountSat,
        networkFees: d.feeSat,
        drain: true,
        feeRateSatPerVByte: feeRateSatPerVbyte,
      ),
    );
  }

  // ─────────────────────────────────────────── send

  TaskEither<WalletError, Transaction> sendL2BitcoinPayment(
    PreparedLayer2BitcoinTransaction psbt,
  ) {
    return _send(psbt);
  }

  TaskEither<WalletError, Transaction> sendStablecoinPayment(
    PreparedStablecoinTransaction psbt,
  ) {
    return _send(psbt);
  }

  TaskEither<WalletError, Transaction> sendOnchainBitcoinPayment(
    PreparedOnchainBitcoinTransaction psbt,
  ) {
    if (!isLiquidDestination(psbt.destination)) return _unsupportedChainSwap();
    return _send(psbt);
  }

  // ─────────────────────────────────────────── helpers

  /// Builds the send for review. The core keeps the built transaction, and
  /// [_send] signs that one.
  TaskEither<WalletError, SendDraft> _prepare({
    required String destination,
    required BigInt amountSat,
    String? assetId,
    bool drain = false,
    double? feeRateSatPerVByte,
  }) {
    return TaskEither(() async {
      final r = await _liquid.prepareSendDraft(
        _request(
          destination: destination,
          amountSat: amountSat,
          assetId: assetId,
          drain: drain,
          feeRateSatPerVByte: feeRateSatPerVByte,
        ),
      );
      return r.mapLeft(
        (f) =>
            insufficientBalanceError(f.message) ??
            WalletError(WalletErrorType.transactionFailed, f.message),
      );
    });
  }

  /// The assets SideSwap can take a PayJoin fee in.
  static const _payjoinAssets = {Asset.usdt, Asset.depix};

  /// Builds the send as a PayJoin when the wallet's L-BTC does not pay the
  /// fee ([error] says so); any other [error] stands. A PayJoin that cannot
  /// help answers [error], so the screen still asks for L-BTC, unless the
  /// asset itself does not cover the amount and SideSwap's fee.
  TaskEither<WalletError, SendDraft> _payjoinFallback(
    WalletError error, {
    required String destination,
    required BigInt amountSat,
    required Asset asset,
    required bool drain,
  }) {
    if (error.type != WalletErrorType.insufficientFeeAsset ||
        !_payjoinAssets.contains(asset)) {
      return TaskEither.left(error);
    }
    return TaskEither(() async {
      final r = await _liquid.preparePayjoinSendDraft(
        _request(
          destination: destination,
          amountSat: amountSat,
          assetId: asset.id,
          drain: drain,
        ),
      );
      return r.mapLeft(
        (f) => f.payjoinRefusal == PayjoinRefusal.insufficientAsset
            ? WalletError(WalletErrorType.insufficientFunds, f.message)
            : error,
      );
    });
  }

  static PreparedStablecoinTransaction _stablecoin(
    SendDraft d,
    String destination,
    Asset asset, {
    required bool drain,
  }) {
    return PreparedStablecoinTransaction(
      draftId: d.draftId,
      destination: destination,
      asset: asset,
      amount: d.amountSat.toInt() / 100000000,
      // A PayJoin's network fee is paid by SideSwap's L-BTC, not the wallet.
      networkFees: d.isPayjoin ? BigInt.zero : d.feeSat,
      drain: drain,
      assetFee: d.assetFeeSat,
    );
  }

  TaskEither<WalletError, BigInt> _assetBalance(Asset asset) {
    return TaskEither(() async {
      final r = await _liquid.getBalance();
      return r.bimap(
        (f) => WalletError(WalletErrorType.connectionError, f.message),
        (b) {
          for (final a in b.assets) {
            if (a.assetId == asset.id) return BigInt.from(a.amountSat);
          }
          return BigInt.zero;
        },
      );
    });
  }

  /// Signs and broadcasts the reviewed draft of [psbt], as it was built.
  TaskEither<WalletError, Transaction> _send(PartiallySignedTransaction psbt) {
    final draftId = psbt.draftId;
    if (draftId == null) return TaskEither.left(WalletError.noDraft);
    return TaskEither(() async {
      final r = await _liquid.sendDraft(draftId);
      return r.bimap(
        (f) => WalletError.fromService(
          f,
          (message) => WalletError(WalletErrorType.transactionFailed, message),
        ),
        (result) => Transaction(
          id: result.txId,
          amount: BigInt.from(result.transaction.amountSat),
          blockchain: Blockchain.liquid,
          asset: psbt.asset,
          type: TransactionType.send,
          status: TransactionStatus.pending,
          createdAt: result.transaction.timestamp,
          destination: psbt.destination,
          feesSat: result.feePaidSat == null
              ? null
              : BigInt.from(result.feePaidSat!),
        ),
      );
    });
  }

  SendRequest _request({
    required String destination,
    required BigInt amountSat,
    String? assetId,
    bool drain = false,
    double? feeRateSatPerVByte,
  }) {
    return SendRequest(
      chain: ChainId.liquid,
      destination: bareLiquidAddress(destination),
      amountSat: amountSat.toInt(),
      assetId: assetId,
      drain: drain,
      feeRateOverrideSatPerVByte: feeRateSatPerVByte,
    );
  }

  TaskEither<WalletError, T> _unsupportedChainSwap<T>() {
    return TaskEither.left(
      const WalletError(
        WalletErrorType.invalidAddress,
        'L-BTC → BTC usa o fluxo de peg-out',
      ),
    );
  }
}

/// Liquid BIP21 URI in the exact shape Breez produced, so QR codes and
/// payer wallets see no change: L-BTC with an amount puts `assetid` first;
/// other assets put `amount` first.
String liquidBip21(String address, {required String assetId, BigInt? amount}) {
  if (amount == null) return 'liquidnetwork:$address?assetid=$assetId';
  final value = _formatUnits(amount);
  if (assetId == Asset.lbtc.id) {
    return 'liquidnetwork:$address?assetid=$assetId&amount=$value';
  }
  return 'liquidnetwork:$address?amount=$value&assetid=$assetId';
}

/// Base units to an 8-decimal string, without floating point.
String _formatUnits(BigInt units) {
  final base = BigInt.from(100000000);
  final whole = units ~/ base;
  final frac = (units % base).toString().padLeft(8, '0');
  return '$whole.$frac';
}

/// The address part of a Liquid destination: strips a `liquidnetwork:` or
/// `liquid:` scheme and any BIP21 query. LWK only accepts a bare address.
String bareLiquidAddress(String destination) {
  var d = destination.trim();
  for (final scheme in const ['liquidnetwork:', 'liquid:']) {
    if (d.toLowerCase().startsWith(scheme)) {
      d = d.substring(scheme.length);
      break;
    }
  }
  final q = d.indexOf('?');
  return q == -1 ? d : d.substring(0, q);
}

/// True for a destination LWK can pay: a Liquid address, bare or BIP21.
bool isLiquidDestination(String destination) {
  final d = destination.trim().toLowerCase();
  if (d.startsWith('liquidnetwork:') || d.startsWith('liquid:')) return true;
  final a = bareLiquidAddress(destination);
  const prefixes = ['lq1', 'ex1', 'tlq1', 'tex1', 'el1', 'ert1'];
  final lower = a.toLowerCase();
  if (prefixes.any(lower.startsWith)) return true;
  // Base58 confidential (VJL…, Az…) and unconfidential (G…, H…, Q…) forms.
  return RegExp(r'^(VJL|VT|VG|Az|G|H|Q)[1-9A-HJ-NP-Za-km-z]{25,}$').hasMatch(a);
}
