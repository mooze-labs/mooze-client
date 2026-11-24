import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/pix/shared/access/pix_access.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/glass_info_sheet.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/connectivity/widgets/status_banner.dart';
import 'package:mooze_mobile/shared/security/device_integrity.dart';
import 'package:mooze_mobile/shared/widgets/buttons/primary_button.dart';
import 'package:mooze_mobile/shared/widgets/glass/glass_sheet_badge.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/shared/widgets/motion/size_fade_switcher.dart';
import 'package:mooze_mobile/themes/motion.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

/// The reason the user reads for [issue].
String deviceIntegrityReason(AppLocalizations t, DeviceIntegrityIssue issue) =>
    switch (issue) {
      DeviceIntegrityIssue.rooted => t.device_integrity_rooted,
      DeviceIntegrityIssue.emulator => t.device_integrity_emulator,
    };

/// Whether [issues] close Pix, by the rule of [pixBlockingIssues].
bool _closesPix(Set<DeviceIntegrityIssue> issues) =>
    !PixAccess.of(DeviceIntegrity(issues)).allowed;

/// A notice under the home header when the device check flags this
/// device, with the reason, and that Pix is closed when the reason closes
/// it. A tap opens the [DeviceIntegritySheet].
///
/// The rest of the wallet stays open (see [DeviceIntegrity]). The close
/// button, or "Continue" in the sheet, puts the notice away for good on
/// this install.
class DeviceIntegrityBanner extends ConsumerWidget {
  const DeviceIntegrityBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context);
    final issues = ref.watch(deviceIntegrityWarningProvider);
    void dismiss() =>
        ref.read(deviceIntegrityWarningDismissedProvider.notifier).dismiss();
    return SizeFadeSwitcher(
      duration: Motion.durationBase,
      child: issues.isEmpty
          ? const SizedBox(
              key: ValueKey('device-integrity-clean'),
              width: double.infinity,
            )
          : Padding(
              key: const ValueKey('device-integrity-warning'),
              padding: const EdgeInsets.only(bottom: 8),
              child: StatusBanner(
                icon: PixIcons.shieldAlert,
                color: context.appColors.warning,
                title: t.device_integrity_title,
                message: [
                  for (final issue in issues) deviceIntegrityReason(t, issue),
                  if (_closesPix(issues)) t.device_integrity_pix_unavailable,
                ].join(' '),
                onTap: () => showFloatingGlassSheet<void>(
                  context,
                  builder: (_) =>
                      DeviceIntegritySheet(issues: issues, onContinue: dismiss),
                ),
                onDismiss: dismiss,
                dismissTooltip: t.common_close,
              ),
            ),
    );
  }
}

/// Floating glass sheet that explains the device warning: each reason,
/// that Pix is closed when a reason closes it, the risk, and that the user
/// may go on.
///
/// "Continue" closes the sheet and runs [onContinue]. The close button
/// only closes the sheet.
class DeviceIntegritySheet extends StatelessWidget {
  const DeviceIntegritySheet({
    super.key,
    required this.issues,
    required this.onContinue,
  });

  final Set<DeviceIntegrityIssue> issues;
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final warning = context.appColors.warning;

    return GlassSheet(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GlassSheetHeader(
            title: t.device_integrity_title,
            leading: GlassSheetBadge(
              icon: PixIcons.shieldAlert,
              color: warning,
            ),
          ),
          const SizedBox(height: 12),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DeviceIntegrityReasons(issues: issues),
                  if (_closesPix(issues)) ...[
                    const SizedBox(height: 12),
                    Text(
                      t.device_integrity_pix_unavailable,
                      style: context.textTheme.bodyMedium?.copyWith(
                        color: context.colors.textPrimary,
                        fontWeight: FontWeight.w600,
                        height: 1.45,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Text(
                    t.device_integrity_body,
                    style: context.textTheme.bodyMedium?.copyWith(
                      color: context.colors.textSecondary,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    t.device_integrity_advisory,
                    style: context.textTheme.bodySmall?.copyWith(
                      color: context.colors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: PrimaryButton(
              text: t.common_continue,
              onPressed: () {
                Navigator.of(context).pop();
                onContinue();
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// The reasons of the device check in a warning panel. The sheet of the
/// home notice and the Pix unavailable screen and sheet show it.
class DeviceIntegrityReasons extends StatelessWidget {
  const DeviceIntegrityReasons({super.key, required this.issues});

  final Set<DeviceIntegrityIssue> issues;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final warning = context.appColors.warning;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: warning.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: warning.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PixIcon(PixIcons.warning, size: 20, color: warning),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final issue in issues)
                  Text(
                    deviceIntegrityReason(t, issue),
                    style: context.textTheme.bodySmall?.copyWith(
                      color: context.colors.textPrimary,
                      fontWeight: FontWeight.w600,
                      height: 1.4,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
