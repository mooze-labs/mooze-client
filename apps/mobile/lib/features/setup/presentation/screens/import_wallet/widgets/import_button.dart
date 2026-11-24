import 'package:mooze_mobile/shared/analytics/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/app/network/app_network.dart';
import 'package:mooze_mobile/domain/entities/wallet_credentials.dart';
import 'package:mooze_mobile/features/pix/receive_pix/di/providers/pix_repository_provider.dart';
import 'package:mooze_mobile/features/setup/presentation/widgets/phrase_save_failed.dart';
import 'package:mooze_mobile/features/wallet/di/providers/wallet_id_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/balance_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/cached_data_provider.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/services/log_redaction.dart';
import 'package:mooze_mobile/shared/authentication/providers.dart';
import 'package:mooze_mobile/shared/diagnostics/boot_tracer.dart';
import 'package:mooze_mobile/shared/key_management/providers/wallet_epoch_provider.dart';
import 'package:mooze_mobile/shared/network/providers.dart';
import 'package:mooze_mobile/shared/user/providers/user_data_provider.dart';
import 'package:mooze_mobile/shared/widgets/buttons/primary_button.dart';

import '../providers/seed_phrase_provider.dart';
import '../providers/import_loading_provider.dart';

class ImportButton extends ConsumerWidget {
  const ImportButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context);
    final state = ref.watch(seedPhraseProvider);
    final notifier = ref.read(seedPhraseProvider.notifier);
    final isLoading = ref.watch(importLoadingProvider);

    final validMnemonic =
        state.canComplete ? notifier.getValidMnemonic() : null;
    final isEnabled = !isLoading && validMnemonic != null;

    return PrimaryButton(
      text: t.setup_import_button,
      isLoading: isLoading,
      isEnabled: isEnabled,
      onPressed: () => _import(context, ref),
    );
  }

  /// Imports the phrase on the screen, then opens the PIN step. A phrase
  /// that is not stored opens nothing: the words stay, with a retry.
  Future<void> _import(BuildContext context, WidgetRef ref) async {
    final notifier = ref.read(seedPhraseProvider.notifier);
    final loadingNotifier = ref.read(importLoadingProvider.notifier);
    // A second tap before the button turns to loading, or a retry while an
    // import runs, would import twice.
    if (loadingNotifier.state) return;
    // The words on the screen now: a retry imports what the user sees.
    final validMnemonic = notifier.getValidMnemonic();
    if (validMnemonic == null) return;

    loadingNotifier.state = true;
    notifier.setLoading(true);
    // Loading until the PIN step opens: a tap meanwhile would run the
    // import's wipes again under the new wallet.
    try {
      if (!await _save(ref, validMnemonic)) {
        if (context.mounted) {
          showPhraseSaveFailed(context, onRetry: () {
            if (context.mounted) _import(context, ref);
          });
        }
        return;
      }

      await notifier.clearClipboardIfPasted();
      ref.read(analyticsSetupMethodProvider.notifier).state = 'import';

      // Invalidate legacy caches so any straggler reads of the
      // legacy mnemonic / balance / tx caches re-evaluate against
      // the freshly imported wallet.
      BootTracer.mark('import_button.invalidates.begin');
      ref.read(walletEpochProvider.notifier).bump();
      BootTracer.mark('import_button.invalidate.mnemonic');
      // Rebuild the auth chain (new ECDSA identity from the imported
      // mnemonic) and drop the Pix + user/level caches so the imported
      // wallet authenticates fresh and reuses no prior wallet data.
      // The core reads the new mnemonic on the next auth call.
      await ref.read(sessionManagerServiceProvider).resetIdentity().run();
      ref.invalidate(sessionManagerServiceProvider);
      ref.invalidate(authenticatedClientProvider);
      ref.invalidate(pixRepositoryProvider);
      ref.invalidate(userDataProvider);
      BootTracer.mark('import_button.invalidate.auth_pix');
      ref.invalidate(balanceCacheProvider);
      BootTracer.mark('import_button.invalidate.balance');
      ref.invalidate(transactionHistoryCacheProvider);
      BootTracer.mark('import_button.invalidate.tx_history');

      // Force the walletId to regenerate and drop the V2 cache-first
      // balance state, so the imported wallet starts from an empty
      // snapshot and never displays the previously opened wallet's
      // cached balances. The pre-import cleanup hooks already wiped
      // every persisted snapshot from disk.
      ref.invalidate(walletIdProvider);
      ref.invalidate(allBalancesProvider);
      BootTracer.mark('import_button.invalidate.balance_snapshot');

      // CRITICAL (2026-05-24): invalidate the V2 transaction
      // notifier. The notifier instance constructed during the
      // pre-import boot has `_importedAtMs = null` cached in
      // memory — when `ImportWalletUseCase` stamps the new
      // import timestamp moments earlier, that in-memory value
      // is NOT refreshed. Without an invalidate, every
      // historical confirmed receive from the freshly-synced
      // wallet (which is older than the stamp) bypasses the
      // `pre_import_drop` filter, ends up in
      // `_pendingEmissions`, and floods the user with N
      // "transaction confirmed" modals the instant they reach
      // /home.
      ref.invalidate(transactionNotifierProvider);
      BootTracer.mark('import_button.invalidate.tx_notifier');
      // Eagerly reconstruct the notifier so it subscribes to
      // the orchestrator's transactions stream BEFORE the
      // post-import boot kicks off its first sync. The
      // notifier's constructor subscribes synchronously, so as
      // long as the Future resolves before any chain emits, no
      // events are missed.
      try {
        await ref.read(transactionNotifierProvider.future);
        BootTracer.mark('import_button.tx_notifier.ready');
      } catch (e) {
        BootTracer.mark('import_button.tx_notifier.error',
            {'error': e.toString()});
      }
      BootTracer.mark('import_button.invalidates.end');

      if (context.mounted) {
        BootTracer.mark('import_button.nav.pin_new');
        // The error of a failed try must not stay over the PIN step.
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        context.push("/setup/pin/new");
      }
    } finally {
      loadingNotifier.state = false;
      notifier.setLoading(false);
    }
  }

  /// Runs the import up to the saved phrase. False when the phrase is not
  /// stored; the use case logs a failed save, redacted.
  Future<bool> _save(WidgetRef ref, String mnemonic) async {
    final logger = ref.read(loggerProvider);
    try {
      // V2 import use case handles the full pre-import sequence:
      //   1. PIN / pending-tx / walletId hooks (cross-wallet R2/R9 fix)
      //   2. wipe V2 mooze_v2.db (cross-wallet R1 fix)
      //   3. wipe lwk-db + breez working dirs (G15 fix)
      //   4. persist mnemonic via V2 SecureCredentialStore
      //
      // The legacy `mnemonicController.saveMnemonic` path is retired —
      // both V2 and legacy paths write the same `mnemonic_mainWallet`
      // secure-storage key, so existing wallets remain readable.
      BootTracer.mark('import_button.usecase.resolve.begin');
      final importUseCase =
          await ref.read(importWalletUseCaseProvider.future);
      BootTracer.mark('import_button.usecase.resolve.end');
      BootTracer.mark('import_button.usecase.run.begin');
      final result = await importUseCase(WalletCredentials(
        mnemonic: mnemonic,
        network: ref.read(appNetworkProvider),
      ));
      BootTracer.mark('import_button.usecase.run.end',
          {'ok': result.isRight()});
      return result.isRight();
    } catch (e) {
      // The stores of the import did not open: nothing was saved.
      logger.warn('wallet.import.not_run', {
        'reason': redactUntrustedText('$e'),
      });
      return false;
    }
  }
}
