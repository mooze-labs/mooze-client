import 'package:flutter/material.dart';
import 'package:mooze_mobile/features/pix/receive_pix/domain/entities/pix_deposit_failure.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

/// Snack bar text of a deposit failure whose outcome is known: nothing was
/// created. [PixDepositErrorCode.outcomeUnknown] gets
/// [PixDepositUnknownDialog] instead.
///
/// [PixDepositFailure.message] is the core's text, for the logs: it can
/// name the server or come in Portuguese in every language.
String pixDepositFailureText(AppLocalizations t, PixDepositFailure failure) {
  return switch (failure.code) {
    PixDepositErrorCode.timeout => t.pix_deposit_timeout,
    PixDepositErrorCode.failed ||
    PixDepositErrorCode.outcomeUnknown => t.pix_deposit_create_failed,
  };
}

/// Tells the user that a deposit request timed out after it left: the
/// charge may exist without its code. The only action closes the dialog,
/// so the app never sends the request again on its own.
class PixDepositUnknownDialog extends StatelessWidget {
  const PixDepositUnknownDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => const PixDepositUnknownDialog(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final warning = context.appColors.warning;

    return GlassDialog(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: warning.withValues(alpha: 0.2),
              ),
              child: Icon(
                Icons.hourglass_bottom_rounded,
                size: 40,
                color: warning,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              t.pix_deposit_unknown_title,
              textAlign: TextAlign.center,
              style: textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              t.pix_deposit_unknown_body,
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () => Navigator.of(context).pop(),
                style: ElevatedButton.styleFrom(
                  backgroundColor: colorScheme.primary,
                  foregroundColor: colorScheme.onPrimary,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(
                  t.common_understood,
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onPrimary,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
