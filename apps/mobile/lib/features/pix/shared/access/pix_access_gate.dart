import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_status_view.dart';
import 'package:mooze_mobile/features/pix/shared/access/pix_access.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/glass_info_sheet.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/security/device_integrity_warning.dart';
import 'package:mooze_mobile/shared/widgets/app_backdrop.dart';
import 'package:mooze_mobile/shared/widgets/buttons/primary_button.dart';
import 'package:mooze_mobile/shared/widgets/glass/glass_sheet_badge.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

/// Asks before a Pix flow that starts outside the Pix screens, such as the
/// merchant charge. Where Pix is closed, it shows the
/// [PixUnavailableSheet] and returns false: the caller stops before any
/// Pix request.
Future<bool> ensurePixAccess(BuildContext context, WidgetRef ref) async {
  final access = await ref.read(pixAccessProvider.future);
  if (access.allowed) return true;
  if (context.mounted) await PixUnavailableSheet.show(context, access);
  return false;
}

/// Shows [child], a Pix screen, only where Pix is open. Elsewhere it shows
/// the [PixUnavailableScreen] in its place, so the screen never builds and
/// sends no request.
///
/// Every Pix route and the Pix tab sit behind it.
class PixGate extends ConsumerWidget {
  const PixGate({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = ref.watch(pixAccessProvider).valueOrNull;
    // The check answers in milliseconds, and the home has run it in most
    // cases. Until then the backdrop shows alone, without a spinner that
    // would only flash.
    if (access == null) {
      return const Scaffold(body: AppBackdrop());
    }
    return access.allowed ? child : PixUnavailableScreen(access: access);
  }
}

/// The title of the notice that Pix is closed: on this device, or on the
/// test network.
String _title(AppLocalizations t, PixAccess access) => access.testNetwork
    ? t.pix_unavailable_test_network_title
    : t.pix_unavailable_title;

/// Why Pix is closed, and that the rest of the wallet works.
String _body(AppLocalizations t, PixAccess access) => access.testNetwork
    ? t.pix_unavailable_test_network_body
    : t.pix_unavailable_body;

/// Tells that Pix is closed on this device, why, and that the rest of the
/// wallet works. Takes the place of a Pix screen (see [PixGate]).
class PixUnavailableScreen extends StatelessWidget {
  const PixUnavailableScreen({super.key, required this.access});

  final PixAccess access;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return Scaffold(
      extendBodyBehindAppBar: true,
      // A back button on a pushed Pix route; none on the Pix tab.
      appBar: const BackdropAppBar(),
      body: Stack(
        children: [
          const Positioned.fill(child: AppBackdrop()),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Column(
                children: [
                  Expanded(
                    child: Center(
                      child: SingleChildScrollView(
                        child: PixStatusView(
                          kind: PixStatusKind.warning,
                          title: _title(t, access),
                          message: _body(t, access),
                          child: access.testNetwork
                              ? null
                              : DeviceIntegrityReasons(
                                  issues: access.blockedBy,
                                ),
                        ),
                      ),
                    ),
                  ),
                  PrimaryButton(
                    text: t.pix_unavailable_action,
                    onPressed: () => context.go('/home'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Floating glass sheet with the content of the [PixUnavailableScreen],
/// for a Pix flow that starts from a screen outside Pix.
class PixUnavailableSheet extends StatelessWidget {
  const PixUnavailableSheet({super.key, required this.access});

  final PixAccess access;

  static Future<void> show(BuildContext context, PixAccess access) =>
      showFloatingGlassSheet<void>(
        context,
        builder: (_) => PixUnavailableSheet(access: access),
      );

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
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
            title: _title(t, access),
            leading: GlassSheetBadge(
              icon: PixIcons.shieldAlert,
              color: context.appColors.warning,
            ),
          ),
          const SizedBox(height: 12),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!access.testNetwork) ...[
                    DeviceIntegrityReasons(issues: access.blockedBy),
                    const SizedBox(height: 16),
                  ],
                  Text(
                    _body(t, access),
                    style: context.textTheme.bodyMedium?.copyWith(
                      color: context.colors.textSecondary,
                      height: 1.45,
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
              text: t.common_understood,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
        ],
      ),
    );
  }
}
