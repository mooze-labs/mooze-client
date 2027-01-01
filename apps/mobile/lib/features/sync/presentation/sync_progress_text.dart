import '../../../domain/entities/sync_progress.dart';
import '../../../l10n/generated/app_localizations.dart';

/// [progress] in words, as "Downloading transactions: 3,200 of 15,000".
String syncProgressText(AppLocalizations t, SyncProgress progress) {
  final SyncProgress(:done, :total) = progress;
  return switch (progress.step) {
    SyncStep.addresses => t.wallet_import_progress_addresses(done),
    SyncStep.transactions => t.wallet_import_progress_transactions(
      done,
      total ?? done,
    ),
    SyncStep.opening => t.wallet_import_progress_opening(done),
    SyncStep.saving =>
      total == null
          ? t.wallet_import_progress_saving_start
          : t.wallet_import_progress_saving(done, total),
  };
}
