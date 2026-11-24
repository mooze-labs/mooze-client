import 'package:fpdart/fpdart.dart';

import '../../domain/failures/failure.dart';
import '../../domain/types/disposable.dart';
import '../../features/wallet/domain/usecases/delete_wallet.dart';
import 'app_state.dart';

/// Top-level coordinator. Owns the order: Boot → Sync.
abstract interface class AppLifecycleController implements Disposable {
  Stream<AppState> get state;
  AppState get currentState;

  /// Boots the wallet, then starts the sync. After a failed boot
  /// ([AppPhase.error]) it boots again: the sync supervisor calls it to
  /// retry. Concurrent calls join the one running.
  ///
  /// While the wallet of an earlier installation awaits the user's choice
  /// it opens nothing and ends in [AppPhase.awaitingWalletChoice]; the
  /// choice calls it again.
  Future<Either<Failure, AppState>> start();
  Future<void> shutdown();

  /// Deletes the wallet. A [DeleteWalletResult.partial] still removed it,
  /// but left some of its data behind.
  Future<Either<Failure, DeleteWalletResult>> deleteWalletAndReimport();
}
