import 'package:flutter/material.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/links/open_external_link.dart';

import '../../domain/service_company.dart';
import '../../domain/support_case.dart';
import '../../domain/support_contact.dart';

/// Leads to the support of the company that runs [operation], for a notice
/// about a problem only that company can solve.
class ServiceCompanyContactButton extends StatelessWidget {
  const ServiceCompanyContactButton({
    super.key,
    required this.operation,
    this.supportCase,
  });

  final ServiceOperation operation;

  /// The operation already made, for the email to the company.
  final SupportCase? supportCase;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: () => openServiceCompanySupport(
        context,
        operation,
        supportCase: supportCase,
      ),
      child: Text(
        AppLocalizations.of(
          context,
        ).company_info_contact(operation.company.displayName),
      ),
    );
  }
}

/// Opens the support of the company that runs [operation]. An email opens
/// with the data of [supportCase]; without an email app, the page of the
/// support takes its place.
Future<void> openServiceCompanySupport(
  BuildContext context,
  ServiceOperation operation, {
  SupportCase? supportCase,
}) {
  final contact = SupportContact.of(operation, supportCase: supportCase);
  final email = contact.email;
  return openExternalLink(
    context,
    contact.url,
    fallback: contact.page,
    copyText: email,
    copiedMessage: email == null
        ? null
        : AppLocalizations.of(context).company_info_email_copied(email),
  );
}
