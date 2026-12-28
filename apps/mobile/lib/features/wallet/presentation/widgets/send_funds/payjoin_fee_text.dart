import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';
import 'package:mooze_mobile/utils/transaction_formatters.dart';

/// SideSwap's fee of a PayJoin, exact, with its ticker: `0,08524882 USDT`.
/// The fee is paid in the sent asset, so it reads in that asset.
String payjoinFeeText(AppLocalizations t, Asset asset, BigInt fee) =>
    '${TransactionValueFormatter.exactToken(asset, fee, MoneyLocale.of(t.localeName))} ${asset.ticker}';
