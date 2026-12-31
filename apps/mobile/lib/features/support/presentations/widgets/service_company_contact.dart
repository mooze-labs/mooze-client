import 'package:flutter/material.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/links/open_external_link.dart';

import '../../domain/service_company.dart';

/// Leads to the support of the company that runs [operation], for a notice
/// about a problem only that company can solve.
class ServiceCompanyContactButton extends StatelessWidget {
  const ServiceCompanyContactButton({
    super.key,
    required this.operation,
    this.deposit,
  });

  final ServiceOperation operation;

  /// The deposit of the operation, for the email to the company.
  final SupportDeposit? deposit;

  @override
  Widget build(BuildContext context) {
    final company = operation.company;
    return TextButton(
      onPressed: () =>
          openServiceCompanySupport(context, company, deposit: deposit),
      child: Text(
        AppLocalizations.of(context).company_info_contact(company.displayName),
      ),
    );
  }
}

/// Opens the support of [company], with the [deposit] in the email of a
/// company that answers by email.
Future<void> openServiceCompanySupport(
  BuildContext context,
  ServiceCompany company, {
  SupportDeposit? deposit,
}) {
  final contact = SupportContact.of(company, deposit: deposit);
  final email = contact.email;
  return openExternalLink(
    context,
    contact.url,
    copyText: email,
    copiedMessage: email == null
        ? null
        : AppLocalizations.of(context).company_info_email_copied(email),
  );
}
