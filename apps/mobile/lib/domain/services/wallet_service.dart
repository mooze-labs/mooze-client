import 'package:fpdart/fpdart.dart';

import '../entities/balance.dart';
import '../entities/chain.dart';
import '../entities/sync_progress.dart';
import '../entities/transaction.dart';
import '../entities/wallet_credentials.dart';
import '../events/sync_outcome.dart';
import '../events/transaction_event.dart';
import '../failures/failure.dart';
import '../types/disposable.dart';
import 'service_state.dart';

/// Common contract every chain service satisfies. The sync orchestrator
/// iterates over a list of these without caring which chain it touches.
abstract interface class WalletService implements Disposable {
  ChainId get chain;

  Stream<ServiceState> get state;
  ServiceState get currentState;

  Future<Either<ServiceFailure, Unit>> connect(WalletCredentials credentials);
  Future<Either<ServiceFailure, Unit>> disconnect();

  /// Syncs within [timeout]. The first sync of a wallet reads its whole
  /// history: it takes as long as it needs, while the server answers.
  Future<Either<ServiceFailure, SyncOutcome>> sync({Duration? timeout});

  /// How far the first sync is, or null while none runs.
  SyncProgress? get firstSync;

  Stream<TransactionEvent> get transactions;

  Future<Either<ServiceFailure, List<Transaction>>> listTransactions();
  Future<Either<ServiceFailure, Balance>> getBalance();
}
