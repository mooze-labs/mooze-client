import 'package:flutter/material.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets/app_snackbar.dart';

/// Tells that the recovery phrase was not saved, with a retry.
///
/// The screen keeps what the user entered, so [onRetry] saves the same
/// words again. The storage's own error never shows: it means nothing to
/// the user.
void showPhraseSaveFailed(
  BuildContext context, {
  required VoidCallback onRetry,
}) {
  final t = AppLocalizations.of(context);
  AppSnackBar.show(
    context,
    message: t.setup_phrase_save_error,
    type: SnackBarType.error,
    action: SnackBarAction(
      label: t.setup_phrase_save_retry,
      onPressed: onRetry,
    ),
  );
}
