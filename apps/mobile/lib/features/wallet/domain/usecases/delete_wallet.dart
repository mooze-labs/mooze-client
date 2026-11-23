import 'package:fpdart/fpdart.dart';

import '../../../../domain/failures/failure.dart';
import '../../../../domain/repositories/notified_tx_registry.dart';
import '../../../../domain/repositories/secure_credential_store.dart';
import '../../../../domain/repositories/transaction_store.dart';
import '../../../../domain/repositories/wallet_directory_guard.dart';
import '../../../../shared/logging/structured_logger.dart';
import '../../../boot/domain/boot_orchestrator.dart';
import '../../../sync/domain/sync_orchestrator.dart';

/// One cleanup step of the wallet deletion. The name reports it when it
/// fails. A step throws when its data may still be there.
final class WalletCleanupStep {
  const WalletCleanupStep(this.name, this._run);

  final String name;
  final Future<void> Function() _run;

  Future<void> call() => _run();
}

/// What a wallet deletion that removed the wallet left behind.
///
/// The deletion goes on past a failed step, so one stuck store does not
/// keep the rest of the wallet on the device. [failedSteps] names the
/// steps whose data may still be there. Running the deletion again tries
/// every step again.
final class DeleteWalletResult {
  const DeleteWalletResult.complete() : failedSteps = const [];

  DeleteWalletResult.partial(List<String> failedSteps)
      : assert(failedSteps.isNotEmpty),
        failedSteps = List.unmodifiable(failedSteps);

  final List<String> failedSteps;

  bool get isComplete => failedSteps.isEmpty;
}

class DeleteWalletUseCase {
  DeleteWalletUseCase({
    required this.boot,
    required this.sync,
    required this.credentials,
    required this.transactionStore,
    required this.notifiedTxRegistry,
    required this.directoryGuard,
    required this.workingDirs,
    required this.logger,
    this.sessionCleanup,
    this.pixCleanup,
    this.postDeleteHooks = const [],
  });

  final BootOrchestrator boot;
  final SyncOrchestrator sync;
  final SecureCredentialStore credentials;
  final TransactionStore transactionStore;
  final NotifiedTxRegistry notifiedTxRegistry;
  final WalletDirectoryGuard directoryGuard;
  final List<String> workingDirs;
  final StructuredLogger logger;
  final Future<void> Function()? sessionCleanup;
  final Future<void> Function()? pixCleanup;

  /// Run after the mnemonic is gone: PIN, pending transactions, wallet id,
  /// the core's wallet data, logs, …
  final List<WalletCleanupStep> postDeleteHooks;

  /// Removes the wallet, or fails without removing its mnemonic.
  ///
  /// Only a failed mnemonic delete fails the call: the wallet is still
  /// there. Any other failed step makes the result partial, after every
  /// step ran.
  Future<Either<Failure, DeleteWalletResult>> call() async {
    logger.info('wallet.delete.begin', {});
    final failed = <String>[];

    await sync.stop();
    await boot.shutdown();
    if (sessionCleanup != null) {
      await _step('session', sessionCleanup!, failed);
    }
    if (pixCleanup != null) {
      await _step('pix', pixCleanup!, failed);
    }

    final txWipe = await transactionStore.deleteAll();
    txWipe.match(
      (f) {
        failed.add('transactions');
        logger.warn('wallet.delete.tx_wipe_failed', {'reason': f.message});
      },
      (_) => logger.info('wallet.delete.tx_wiped', {}),
    );

    // Notification dedup ledger lives in the same db file but is owned
    // by its own table. Clear it explicitly so a re-import on this
    // device starts with `baseline_completed=false` and no leftover
    // `notified_tx_ids` rows.
    final notifyWipe = await notifiedTxRegistry.clear();
    notifyWipe.match(
      (f) {
        failed.add('notifications');
        logger.warn('wallet.delete.notified_wipe_failed',
            {'reason': f.message});
      },
      (_) => logger.info('wallet.delete.notified_wiped', {}),
    );

    final credDelete = await credentials.delete();
    if (credDelete.isLeft()) {
      final f = credDelete.swap().getOrElse((_) =>
          const CredentialFailure('credential delete failed'));
      logger.error('wallet.delete.cred_delete_failed', {'reason': f.message});
      return Left<Failure, DeleteWalletResult>(f);
    }
    logger.info('wallet.delete.creds_wiped', {});

    for (final dir in workingDirs) {
      final wipe = await directoryGuard.wipe(dir);
      wipe.match(
        (f) {
          failed.add('directory:$dir');
          logger.warn('wallet.delete.dir_wipe_failed',
              {'dir': dir, 'reason': f.message});
        },
        (_) => logger.info('wallet.delete.dir_wiped', {'dir': dir}),
      );
    }

    for (final hook in postDeleteHooks) {
      await _step(hook.name, hook.call, failed);
    }

    if (failed.isEmpty) {
      logger.info('wallet.delete.end', {});
      return const Right(DeleteWalletResult.complete());
    }
    logger.warn('wallet.delete.partial', {'failed_steps': failed});
    return Right(DeleteWalletResult.partial(failed));
  }

  /// Runs one step. A throw is recorded under [name], and the deletion
  /// goes on.
  Future<void> _step(
    String name,
    Future<void> Function() run,
    List<String> failed,
  ) async {
    try {
      await run();
      logger.info('wallet.delete.step_done', {'step': name});
    } catch (e) {
      failed.add(name);
      logger.warn('wallet.delete.step_failed', {'step': name, 'error': '$e'});
    }
  }
}
