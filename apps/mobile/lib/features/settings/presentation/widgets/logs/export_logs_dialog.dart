import 'package:flutter/material.dart';
import 'package:mooze_mobile/features/settings/domain/entities/export_method.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/themes/app_surfaces.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

/// Dialog for choosing how to export logs (email or share), and whether the
/// export may carry amounts. It never does unless the user turns it on.
class ExportLogsDialog extends StatefulWidget {
  const ExportLogsDialog({super.key});

  static Future<ExportLogsChoice?> show(BuildContext context) {
    return showDialog<ExportLogsChoice>(
      context: context,
      barrierDismissible: true,
      builder: (context) => const ExportLogsDialog(),
    );
  }

  @override
  State<ExportLogsDialog> createState() => _ExportLogsDialogState();
}

class _ExportLogsDialogState extends State<ExportLogsDialog> {
  bool _includeAmounts = false;

  void _choose(ExportMethod method) => Navigator.of(
    context,
  ).pop(ExportLogsChoice(method, includeAmounts: _includeAmounts));

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final textTheme = context.textTheme;
    final t = AppLocalizations.of(context);

    return GlassDialog(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.file_download_outlined,
              size: 32,
              color: colors.textSecondary,
            ),
            const SizedBox(height: 16),
            Text(
              t.export_logs_title,
              textAlign: TextAlign.center,
              style: textTheme.titleLarge?.copyWith(
                color: colors.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              t.export_logs_description,
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: colors.textSecondary,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 16),
            Material(
              type: MaterialType.transparency,
              child: SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                value: _includeAmounts,
                onChanged: (value) => setState(() => _includeAmounts = value),
                title: Text(
                  t.export_logs_include_amounts,
                  style: textTheme.bodyMedium?.copyWith(
                    color: colors.textPrimary,
                  ),
                ),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    t.export_logs_include_amounts_hint,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.textSecondary,
                      height: 1.35,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => _choose(ExportMethod.email),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  shape: const StadiumBorder(),
                ),
                child: Text(t.export_logs_by_email),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: () => _choose(ExportMethod.share),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  foregroundColor: colors.textPrimary,
                  side: BorderSide(color: AppSurfaces.hairline(context)),
                  shape: const StadiumBorder(),
                ),
                child: Text(
                  t.export_logs_share,
                  style: textTheme.titleSmall?.copyWith(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.w600,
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
