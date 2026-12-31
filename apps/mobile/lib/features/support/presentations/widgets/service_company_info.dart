import 'package:flutter/material.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/glass_info_sheet.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/links/open_external_link.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

import '../../domain/service_company.dart';
import '../../domain/support_case.dart';
import '../../domain/support_contact.dart';
import 'service_company_contact.dart';

/// App bar button that says which company runs [operation], see
/// [showServiceCompanyInfo].
class ServiceCompanyInfoButton extends StatelessWidget {
  const ServiceCompanyInfoButton({
    super.key,
    required this.operation,
    this.supportCase,
    this.visualDensity,
  });

  final ServiceOperation operation;

  /// The operation already made, if any.
  final SupportCase? supportCase;

  /// Density of the button, for a bar short of space.
  final VisualDensity? visualDensity;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: AppLocalizations.of(context).company_info_tooltip,
      visualDensity: visualDensity,
      onPressed: () =>
          showServiceCompanyInfo(context, operation, supportCase: supportCase),
      // Neutral: the brand color stays on the main action.
      icon: Icon(
        Icons.info_outline_rounded,
        size: 22,
        color: context.colors.textPrimary,
      ),
    );
  }
}

/// Shows the floating sheet of [operation]: the company that runs it, what
/// it does, and how to reach its support.
///
/// With the [supportCase] of an operation already made, the email to the
/// company opens with its data.
Future<void> showServiceCompanyInfo(
  BuildContext context,
  ServiceOperation operation, {
  SupportCase? supportCase,
}) {
  final t = AppLocalizations.of(context);
  final name = operation.company.displayName;
  final page = SupportContact.of(operation, supportCase: supportCase).page;
  return showGlassInfoSheet(
    context,
    title: t.company_info_title(name),
    steps: [
      ..._steps(t, operation),
      (
        t.company_info_problem_title,
        supportCase != null && !supportCase.isEmpty
            ? t.company_info_problem_filled(name)
            : switch (operation.company) {
                ServiceCompany.sideswap => t.company_info_problem_txid(name),
                ServiceCompany.sideshift => t.company_info_problem_deposit(
                  name,
                ),
              },
      ),
    ],
    hint: t.company_info_hint,
    hintIcon: PixIcons.lock,
    actionLabel: t.company_info_contact(name),
    onAction: () =>
        openServiceCompanySupport(context, operation, supportCase: supportCase),
    secondaryActionLabel: page == null ? null : t.company_info_support_page,
    onSecondaryAction: page == null
        ? null
        : () => openExternalLink(context, page),
  );
}

/// What happens in [operation], in order.
List<GlassInfoStep> _steps(AppLocalizations t, ServiceOperation operation) {
  final name = operation.company.displayName;
  return switch (operation) {
    ServiceOperation.crossChainSend => [
      (t.company_info_send_pay_title, t.company_info_send_pay_body(name)),
      (
        t.company_info_send_convert_title(name),
        t.company_info_send_convert_body(name),
      ),
    ],
    ServiceOperation.sideshiftSwap || ServiceOperation.peg => [
      (t.company_info_pay_title, t.company_info_pay_body(name)),
      (t.company_info_convert_title(name), t.company_info_convert_body(name)),
    ],
    ServiceOperation.liquidSwap => [
      (t.company_info_market_title(name), t.company_info_market_body(name)),
      (t.company_info_atomic_title, t.company_info_atomic_body),
    ],
  };
}
