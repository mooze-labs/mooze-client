import 'package:fpdart/fpdart.dart';

import '../entities/bitcoin_fee_rates.dart';
import '../entities/broadcast_result.dart';
import '../entities/fee_bump.dart';
import '../entities/send_request.dart';
import '../entities/transaction.dart';
import '../failures/failure.dart';
import 'spendable_wallet_service.dart';
import 'wallet_service.dart';

/// BDK-backed on-chain Bitcoin service.
///
/// Implements [SpendableWalletService] for `ChainId.bitcoin` — the impl
/// dispatches on `SendRequest.chain` and rejects non-Bitcoin requests with
/// a typed [ServiceFailure]. There is no Lightning lane on this service;
/// Lightning lives on `LightningWalletService` (Breez Liquid SDK).
///
/// Lifecycle: BDK runs against a persistent sqlite store under the
/// `bdk-db` working directory (acquired via `WalletDirectoryGuard`,
/// same pattern as LWK / Breez). On connect, the wallet replays its
/// on-disk state and the service primes `_lastBalance` / `_lastList`
/// from local reads so the UI never sees a transient zero-balance
/// flash on cold start before the first electrum sync completes.
abstract interface class BitcoinWalletService
    implements WalletService, SpendableWalletService {
  /// Current Bitcoin chain tip height, fetched from the connected
  /// Electrum node. Used by tx-history UI to compute confirmations
  /// (`tip - txConfirmationHeight + 1`). Returns a typed failure if the
  /// Electrum query fails — UI should treat that as "confirmations
  /// unknown" and not block rendering.
  Future<Either<ServiceFailure, int>> getBlockHeight();

  /// Fee rates of the wallet's own chain backend: the fallback when the
  /// public fee APIs fail. A failure when the backend is unreachable or
  /// has no rate for one of the speeds; the core never makes one up.
  Future<Either<ServiceFailure, BitcoinFeeRates>> feeRates();

  /// What a fee bump of the unconfirmed send [txid] starts from: its fee
  /// and rate, the lowest rate a bump may pay, and the change that pays the
  /// extra fee. A [ServiceFailureKind.feeBumpRefused] failure when the
  /// wallet does not bump it (confirmed, not replaceable, not a send of
  /// this wallet, a peg-in funding, or one whose change a later send
  /// already spends).
  Future<Either<ServiceFailure, FeeBumpQuote>> feeBumpQuote(String txid);

  /// Builds a fee bump of [txid] at [feeRateSatPerVByte] for review: the
  /// same recipients and amounts from the same coins, the extra fee taken
  /// from the change. The core keeps the unsigned transaction, for ten
  /// minutes, until [confirmFeeBump] signs it.
  Future<Either<ServiceFailure, FeeBumpDraft>> prepareFeeBump(
    String txid,
    double feeRateSatPerVByte,
  );

  /// Signs and broadcasts the reviewed fee bump [draftId] exactly as it was
  /// built. Fails as [sendDraft] does, and with
  /// [ServiceFailureKind.feeBumpRefused] while a payment of the wallet has
  /// an unknown outcome. Once it is accepted, the transaction it replaces
  /// reads [TransactionStatus.replaced].
  Future<Either<ServiceFailure, BroadcastResult>> confirmFeeBump(
    String draftId,
  );

  /// Builds, signs and broadcasts [request], and refuses, before signing,
  /// a fee above [maxFeeSat] ([ServiceFailureKind.feeLimitExceeded]). A
  /// broadcast whose outcome is unknown fails with
  /// [ServiceFailureKind.submissionUnknown].
  Future<Either<ServiceFailure, BroadcastResult>> sendOnchainBounded(
    SendRequest request, {
    required int maxFeeSat,
  });

  /// Register a transaction that was broadcast *outside* this service
  /// (e.g. through the legacy `BitcoinWallet.sendOnchainBitcoinPayment`
  /// bridge, which talks directly to the shared `bdk.Blockchain` handle).
  /// The service treats it as if its own `sendOnchain` had emitted it —
  /// updates the internal cache, fires a synthetic `TransactionEvent.created`,
  /// and lets the orchestrator persist + republish.
  ///
  /// Without this, an externally broadcast tx only shows up on the next
  /// successful `sync()` (typically 60 s on the periodic ticker, longer
  /// when the mempool electrum has propagation latency). Calling this
  /// right after the broadcast surfaces the row in the UI immediately;
  /// the subsequent sync reconciles confirmations / fee fields against
  /// the on-chain authoritative state.
  ///
  /// Idempotent against the cache by `txId` — calling twice with the
  /// same row does NOT duplicate the home transaction list (the dedup
  /// is keyed off `_seen[txId]`).
  void registerExternalBroadcast(Transaction tx);
}
