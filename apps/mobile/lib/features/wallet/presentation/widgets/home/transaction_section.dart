import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

import 'section_header.dart';
import 'transaction_list.dart';

class TransactionSection extends StatelessWidget {
  const TransactionSection({
    super.key,
    this.headerKey,
    this.previewLimit = TransactionList.defaultPreviewLimit,
  });

  /// Most rows of the list, see [TransactionList.previewLimit].
  final int previewLimit;

  /// Goes on the header of the section, which keeps its size however many
  /// transactions the list below it shows: a guided tour points at it.
  final GlobalKey? headerKey;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return Column(
      children: [
        SectionHeader(
          key: headerKey,
          onAction: () => (context.push('/transactions-history')),
          title: t.wallet_transactions_section_title,
          actionDescription: t.wallet_section_see_more,
        ),
        TransactionList(previewLimit: previewLimit),
      ],
    );
  }
}
