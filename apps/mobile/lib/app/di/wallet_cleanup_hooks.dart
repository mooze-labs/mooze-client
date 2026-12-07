import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart' show PixFlagDto;
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/cross_chain/di/cross_chain_dev_samples.dart';
import '../../features/cross_chain/di/cross_chain_providers.dart';
import '../../features/favorite_payers/data/datasources/own_payer_store.dart';
import '../../features/favorite_payers/presentation/controllers/favorite_payers_controller.dart';
import '../../features/favorite_payers/presentation/controllers/own_payer_controller.dart';
import '../../features/merchant/presentation/services/merchant_tutorial_service.dart';
import '../../features/pix/hub/data/datasources/pix_payment_link_reference_store.dart';
import '../../features/pix/hub/data/datasources/pix_withdrawal_record_store.dart';
import '../../features/pix/shared/data/services/pix_deposit_profile_service.dart';
import '../../features/setup/presentation/providers/onboarding_provider.dart';
import '../../features/wallet/data/services/wallet_id_service.dart';
import '../../features/wallet/data/storage/balance_snapshot_storage.dart';
import '../../features/wallet/data/storage/pending_transaction_storage.dart';
import '../../features/wallet/domain/usecases/delete_wallet.dart';
import '../../features/wallet/presentation/providers/pending_swaps_provider.dart';
import '../../services/app_logger_service.dart';
import '../../services/auth.dart';
import '../../shared/authentication/providers.dart';
import '../../shared/authentication/providers/biometric_service_provider.dart';
import '../../shared/infra/db/providers.dart';
import '../../shared/key_management/store/key_store_impl.dart';
import '../../shared/clock/clock.dart';
import '../../shared/guided_tour/guided_tour_due.dart';
import '../../shared/guided_tour/guided_tour_seen.dart';
import '../../shared/key_management/pin/pin_kdf.dart';
import '../../shared/key_management/pin/pin_service.dart';
import '../../shared/user/providers/user_service_provider.dart';
import '../../shared/user/services/user_data_cache_service.dart';
import '../../shared/user/services/user_id_storage_service.dart';
import '../../shared/user/services/user_level_storage_service.dart';
import '../session/previous_install.dart';
import 'v2_providers.dart' show moozeCoreProvider;

/// Runs [task] and throws its failure, so the deletion reports the step.
Future<void> _orThrow(TaskEither<String, Unit> task) async {
  final result = await task.run();
  if (result case Left(value: final failure)) throw StateError(failure);
}

/// Removes [keys], throwing if one may still be stored.
Future<void> _remove(SharedPreferences prefs, Iterable<String> keys) async {
  for (final key in keys.toList()) {
    if (!await prefs.remove(key)) throw StateError('$key was not removed');
  }
}

/// Deletes the API session and makes the core forget the signing
/// identity of the current mnemonic.
Future<void> Function() buildSessionCleanupHook(Ref ref) {
  return () async {
    final session = ref.read(sessionManagerServiceProvider);
    await _orThrow(session.deleteSession());
    await _orThrow(session.resetIdentity());
  };
}

/// Makes the core read the mnemonic again on the next auth call. Run it
/// after the mnemonic is written or deleted.
Future<void> Function() buildAuthResetHook(Ref ref) {
  return () async {
    await _orThrow(ref.read(sessionManagerServiceProvider).resetIdentity());
  };
}

/// Makes the onboarding show again, as on the first launch. Run it after
/// the wallet is deleted.
Future<void> Function() buildOnboardingResetHook(Ref ref) {
  return () async {
    await ref.read(onboardingServiceProvider).resetOnboarding();
  };
}

Future<void> Function() buildPixCleanupHook(Ref ref) {
  return () async {
    // Deposits, favorite payers and the PIX flags live in mooze-core.
    final core = await ref.read(moozeCoreProvider.future);
    await core.pixClearDeposits();
    await core.favoritePayersClear();
    for (final flag in PixFlagDto.values) {
      await core.pixFlagReset(flag: flag);
    }
    ref.invalidate(favoritePayersControllerProvider);

    // The one-time import reads the legacy drift tables and preferences
    // while the core is not migrated. Clear them too, so that a retried
    // import cannot restore the data of a deleted wallet.
    final db = ref.read(appDatabaseProvider);
    await db.deleteAllDeposits();
    await db.deleteAllFavoritePayers();
    final prefs = ref.read(sharedPreferencesProvider);
    for (final key in _legacyPixPreferenceKeys) {
      await prefs.remove(key);
    }

    // The deposit CPF and the ownership-notice acknowledgement of the Pix hub.
    await PixDepositProfileService(prefs).clear();

    // The withdrawals that the deleted wallet tried to fund.
    await PixWithdrawalRecordStore(prefs).clear();

    // The names the owner gave to the payment links of the deleted wallet.
    await PixPaymentLinkReferenceStore(prefs).clear();

    // The payer marked as "my user" belongs to the deleted favorites.
    await OwnPayerStore(prefs).clear();
    ref.invalidate(ownPayerIdProvider);
  };
}

/// SharedPreferences keys of the PIX data before mooze-core.
const _legacyPixPreferenceKeys = [
  'pix_main_first_time_dialog_shown',
  'pix_merchant_first_time_dialog_shown',
  'hasSeenPixTutorial',
  'lbtc_fluctuation_warning_shown',
  'pix_favorite_payers',
];

/// Makes the core forget the wallet: its chain state, transactions,
/// outgoing operations, pegs, swaps and PIX records, and its tracked pegs
/// and PIX polls. The core refuses while a mnemonic is stored, so run it
/// once the mnemonic is gone.
Future<void> Function() buildCoreWalletCleanupHook(Ref ref) {
  return () async {
    final core = await ref.read(moozeCoreProvider.future);
    await core.walletForget();
  };
}

/// Wipes the rows of the app database that describe the wallet: the swap
/// and peg audit, the transactions and sync results of the legacy sync.
/// Deposits, favorite payers and logs go with their own steps.
Future<void> Function() buildAppDatabaseCleanupHook(Ref ref) {
  return () async {
    final db = ref.read(appDatabaseProvider);
    await db.deleteAllSwaps();
    await db.deleteAllPegs();
    await db.deleteAllTransactions();
    await db.deleteAllSyncMetadata();
  };
}

/// Forgets the swaps the home list shows as in flight.
Future<void> Function() buildPendingSwapsCleanupHook(Ref ref) {
  return () => ref.read(pendingSwapsProvider.notifier).clearAll();
}

/// Drops the cross-chain tracker, its timers and the transfers it holds in
/// memory, and the examples and the demo of the developer screen. The core
/// deletes the stored transfers with the wallet (`core_data`); the next
/// wallet starts a new tracker.
Future<void> Function() buildCrossChainCleanupHook(Ref ref) {
  return () async {
    ref.invalidate(crossChainDemoProvider);
    ref.invalidate(crossChainDemoStoreProvider);
    ref.invalidate(crossChainTrackerProvider);
    ref.invalidate(crossChainDevSamplesProvider);
  };
}

/// Turns off the biometric unlock: the next wallet chooses it again in
/// its setup, where "No thanks" leaves the flag as it finds it.
Future<void> Function() buildBiometricResetHook(Ref ref) {
  return () async {
    await _orThrow(ref.read(biometricServiceProvider).setEnabled(false));
    ref.invalidate(isBiometricEnabledProvider);
  };
}

/// Makes the guided tours and the merchant tutorial show again, as on the
/// first launch: whoever uses the next wallet may not know the app yet. A
/// tour the removed wallet asked for goes too; a new wallet asks again.
Future<void> Function() buildGuidedTourResetHook(Ref ref) {
  return () async {
    final prefs = ref.read(sharedPreferencesProvider);
    await _remove(
      prefs,
      prefs.getKeys().where(
        (k) =>
            k.startsWith(GuidedTourSeen.prefsPrefix) ||
            k.startsWith(GuidedTourDue.prefsPrefix),
      ),
    );
    await MerchantTutorialService().resetTutorial();
    // The marks read before stay in memory until read again.
    ref.invalidate(guidedTourSeenProvider);
    ref.invalidate(guidedTourDueProvider);
  };
}

/// The steps that need the app's providers, run once the mnemonic is gone.
List<WalletCleanupStep> buildWalletDataCleanupSteps(Ref ref) {
  return [
    WalletCleanupStep('core_data', buildCoreWalletCleanupHook(ref)),
    WalletCleanupStep('app_database', buildAppDatabaseCleanupHook(ref)),
    WalletCleanupStep('pending_swaps', buildPendingSwapsCleanupHook(ref)),
    WalletCleanupStep('cross_chain', buildCrossChainCleanupHook(ref)),
    WalletCleanupStep('biometric_unlock', buildBiometricResetHook(ref)),
    WalletCleanupStep('guided_tours', buildGuidedTourResetHook(ref)),
  ];
}

/// The steps that need no provider. The logs go last, so they also take
/// the lines the other steps wrote.
List<WalletCleanupStep> buildLegacyCleanupHooks() {
  return [
    WalletCleanupStep('pin', () async {
      // The unlock session of the removed PIN, then the PIN hash, the
      // legacy salt and the PIN lockout.
      await AuthenticationService().invalidateSession();
      final pin = PinService(
        keyStore: KeyStoreImpl(),
        kdf: const CorePinKdf(),
        clock: const SystemClock(),
      );
      await _orThrow(pin.deletePin());
    }),
    WalletCleanupStep('pending_transactions', () async {
      // Pending-tx SharedPreferences. Prevents orphan pending txs from
      // surfacing when a different wallet is imported.
      await PendingTransactionStorage().clearAll();
    }),
    WalletCleanupStep('wallet_id', () async {
      // walletId secure-storage entry. Audit-log scoping (Swaps/Pegs)
      // re-scopes onto the next generated id on first read. Through the
      // app's storage: on iOS a delete under other Keychain options misses
      // the item.
      await WalletIdService().clear();
    }),
    WalletCleanupStep('balance_snapshots', () async {
      // Persisted balance snapshots. Wipe ALL of them (not just the current
      // wallet's) so no prior wallet's cached balances can ever surface in a
      // freshly created or imported wallet. Safe under the single-wallet-at-
      // a-time invariant — there is never a second live wallet to preserve.
      // The store swallows its own errors, so the keys go here.
      final prefs = await SharedPreferences.getInstance();
      await _remove(
        prefs,
        prefs.getKeys().where(
          (k) => k.startsWith(SharedPreferencesBalanceSnapshotStore.keyPrefix),
        ),
      );
    }),
    WalletCleanupStep('user_level', () async {
      final prefs = await SharedPreferences.getInstance();
      await UserLevelStorageService(prefs).clearVerificationLevel();
    }),
    WalletCleanupStep('support_id', () async {
      // The support id of the user of the removed wallet.
      final prefs = await SharedPreferences.getInstance();
      await UserIdStorageService(prefs).clear();
    }),
    WalletCleanupStep('user_data', () async {
      // The saved level, progress, and limits of the removed wallet.
      final prefs = await SharedPreferences.getInstance();
      await UserDataCacheService(prefs).clear();
    }),
    WalletCleanupStep('previous_install', () async {
      // The wallet of an earlier installation, if it was this one, is gone:
      // the next wallet is this installation's own.
      final prefs = await SharedPreferences.getInstance();
      if (!await PreviousInstall(prefs).resolve()) {
        throw StateError('${PreviousInstall.walletPendingKey} was not removed');
      }
    }),
    WalletCleanupStep('logs', () async {
      // The logs and support exports: they describe the removed wallet.
      await AppLoggerService().wipe();
    }),
  ];
}

/// Every cleanup step but the mnemonic, the transaction store and the
/// working directories, which the use cases wipe themselves. The import
/// runs them before it stores a new mnemonic.
List<WalletCleanupStep> buildWalletCleanupHooks(Ref ref) {
  return [
    WalletCleanupStep('session', buildSessionCleanupHook(ref)),
    WalletCleanupStep('pix', buildPixCleanupHook(ref)),
    ...buildWalletDataCleanupSteps(ref),
    ...buildLegacyCleanupHooks(),
  ];
}
