import 'package:intl/intl.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';

import '../../../domain/entities/cross_chain_network.dart';

/// Decimals of USDT on Liquid, the unit of every amount the wallet pays.
const usdtDecimals = 8;

/// [units] of USDT-Liquid with the ticker, the way the user's language
/// writes amounts: at least 2 decimals, no trailing zeros past them.
String formatUsdtUnits(AppLocalizations t, int units) =>
    t.cross_chain_common_usdt_amount(formatUsdtDigits(t, units));

/// The digits of [formatUsdtUnits], without the ticker: `100,00`.
String formatUsdtDigits(AppLocalizations t, int units) =>
    MoneyParser.formatUnits(
      BigInt.from(units),
      decimals: usdtDecimals,
      locale: MoneyLocale.of(t.localeName),
      minFractionDigits: 2,
    );

/// A decimal text of SideShift (`96.2`) the way the user's language writes
/// numbers (`96,2` in Portuguese). A text that is not a plain decimal is
/// shown as it came: it is an amount, never an error.
String localizeDecimal(AppLocalizations t, String decimal) {
  final match = RegExp(r'^(\d+)(?:\.(\d+))?$').firstMatch(decimal);
  if (match == null) return decimal;
  // The digits as an integer with as many decimals as the text has, so
  // every digit stays and nothing passes through a double.
  final fraction = match.group(2) ?? '';
  return MoneyParser.formatUnits(
    BigInt.parse('${match.group(1)}$fraction'),
    decimals: fraction.length,
    locale: MoneyLocale.of(t.localeName),
    minFractionDigits: fraction.length,
  );
}

/// A decimal amount of [coin] from SideShift (`96.2`) with its ticker, the
/// way the user's language writes it: `96,2 USDC`.
String formatCoinDecimal(
  AppLocalizations t,
  String decimal,
  CrossChainCoin coin,
) => t.cross_chain_common_coin_amount(localizeDecimal(t, decimal), coin.ticker);

/// The [coins] as one choice, in the user's language: `USDT ou USDC`.
String coinsText(AppLocalizations t, List<CrossChainCoin> coins) {
  final tickers = [for (final coin in coins) coin.ticker];
  if (tickers.length < 2) return tickers.join();
  return t.cross_chain_common_coins_or(
    tickers.sublist(0, tickers.length - 1).join(', '),
    tickers.last,
  );
}

/// Most network names a line lists before it counts the rest.
const _namesListed = 3;

/// The names of the networks of [routes], each once, for one line: the
/// first few and a count of the rest when there are many.
String networkNamesText(
  AppLocalizations t,
  List<CrossChainNetworkInfo> routes,
) {
  final names = [
    ...{for (final info in routes) info.displayName},
  ];
  // One more name reads better than "and 1 more".
  if (names.length <= _namesListed + 1) return names.join(', ');
  return t.cross_chain_common_networks_more(
    names.take(_namesListed).join(', '),
    '${names.length - _namesListed}',
  );
}

/// A count of sats with the grouping of the user's language.
String formatSats(AppLocalizations t, int sats) =>
    NumberFormat('#,##0', t.localeName).format(sats);

/// Time left as `mm:ss`, or `h:mm:ss` from one hour on.
String formatCountdown(Duration left) {
  final d = left.isNegative ? Duration.zero : left;
  final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return d.inHours > 0 ? '${d.inHours}:$minutes:$seconds' : '$minutes:$seconds';
}

/// Usual time, in minutes, from the confirm to the coin on [network]: two
/// Liquid confirmations for SideShift to take the deposit, the conversion,
/// and the confirmations SideShift waits for on the destination. A fixed
/// range per network, not a promise; slower networks get a wider one.
(int, int) crossChainSendMinutes(CrossChainNetwork network) =>
    switch (network) {
      // Fast finality and low fees: SideShift settles at once.
      CrossChainNetwork.tron ||
      CrossChainNetwork.solana ||
      CrossChainNetwork.ton ||
      CrossChainNetwork.stellar => (5, 20),
      // Busy blocks and high fees can delay the payout.
      CrossChainNetwork.ethereum => (10, 45),
      _ => (5, 30),
    };

/// The estimated time of a send to [network], for the review.
String crossChainSendTimeText(AppLocalizations t, CrossChainNetwork network) {
  final (min, max) = crossChainSendMinutes(network);
  return t.cross_chain_common_minutes_range('$min', '$max');
}

/// The network with the token standard that cards print: `TRON (TRC-20)`.
String networkLabel(CrossChainNetworkInfo info) {
  final standard = info.tokenStandard;
  return standard == null || standard.isEmpty
      ? info.displayName
      : '${info.displayName} ($standard)';
}

/// The coin and the network of a route: `USDC na Base`, `USDT na TRON
/// (TRC-20)`.
String routeLabel(AppLocalizations t, CrossChainNetworkInfo info) =>
    t.cross_chain_send_review_destination_route(
      info.coin.ticker,
      networkLabel(info),
    );
