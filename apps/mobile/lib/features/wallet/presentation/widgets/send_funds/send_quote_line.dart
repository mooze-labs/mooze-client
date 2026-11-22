import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/prices/providers/conversion_quote_provider.dart';
import 'package:mooze_mobile/shared/prices/providers/currency_controller_provider.dart';
import 'package:mooze_mobile/shared/prices/store/locale_string_provider.dart';

import 'send_flow_parts.dart';

/// "1 BTC = R$ 512.300,00 · atualizado às 14:05": the quote behind the
/// fiat values of a review, with the time it was fetched, so an old price
/// shows as old.
class SendQuoteLine extends ConsumerWidget {
  const SendQuoteLine({super.key, required this.asset});

  final Asset asset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final quote = ref.watch(conversionQuoteProvider(asset)).quote;
    if (quote == null || quote.price <= 0) return const SizedBox.shrink();
    final locale = ref.watch(localeStringProvider);
    final symbol = ref.watch(currencySymbolProvider);
    final price = NumberFormat('#,##0.00', locale).format(quote.price);
    final time = DateFormat.Hm(locale).format(quote.fetchedAt.toLocal());
    return SendQuietText(
      AppLocalizations.of(
        context,
      ).wallet_send_quote_line(pricedAs(asset).ticker, '$symbol $price', time),
    );
  }
}
