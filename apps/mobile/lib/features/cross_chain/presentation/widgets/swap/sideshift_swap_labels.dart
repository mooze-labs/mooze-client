import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';
import 'package:mooze_mobile/utils/transaction_formatters.dart';

import '../../../domain/entities/cross_chain_transfer.dart';
import '../../../domain/entities/sideshift_swap.dart';
import '../send/cross_chain_send_format.dart';
import '../transfer/cross_chain_transfer_labels.dart';

/// What the user sees of [phase] of a swap. The payout goes to the wallet's
/// own address, so its step names the wallet, not a destination.
String sideshiftSwapPhaseLabel(AppLocalizations t, CrossChainPhase phase) =>
    phase == CrossChainPhase.sending
    ? t.sideshift_swap_phase_sending
    : crossChainPhaseLabel(t, phase);

/// The wallet that holds [asset]: BTC is on the Bitcoin wallet, USDt and
/// DePix on the Liquid one. Names of networks are proper nouns: no language
/// translates them.
String sideshiftSwapWalletName(Asset asset) =>
    asset == Asset.btc ? 'Bitcoin' : 'Liquid';

/// True while the swap still moves towards its payout.
bool sideshiftSwapRuns(CrossChainPhase phase) => switch (phase) {
  CrossChainPhase.awaitingDeposit ||
  CrossChainPhase.depositDetected ||
  CrossChainPhase.processing ||
  CrossChainPhase.sending => true,
  _ => false,
};

/// An amount of a swap: the digits the user's way, and the ticker.
class SideshiftSwapAmount {
  const SideshiftSwapAmount(this.digits, this.ticker);

  final String digits;
  final String ticker;

  /// `0,001 BTC`, `95,12 USDT`.
  String get text => '$digits $ticker';
}

/// The amounts of [swap], as the history writes them: BTC in whole coins,
/// USDt and DePix with their cents. A row ([short]) cuts USDt and DePix to
/// the cent, as the other rows do; the details show every digit.
class SideshiftSwapAmounts {
  const SideshiftSwapAmounts._({this.sent, this.settle});

  factory SideshiftSwapAmounts.of(
    AppLocalizations t,
    SideshiftSwapTransfer swap, {
    bool short = false,
  }) {
    SideshiftSwapAmount? amount(Asset asset, {int? units, String? decimal}) {
      final exact =
          (units == null ? null : BigInt.from(units)) ??
          (decimal == null
              ? null
              : MoneyParser.tryParseUnits(
                  decimal,
                  decimals: MoneyParser.decimalsOf(asset),
                  locale: MoneyLocale.plain,
                ));
      if (exact != null) {
        return SideshiftSwapAmount(
          _digits(t, asset, exact, short: short),
          asset.ticker,
        );
      }
      // A SideShift amount with more decimals than the asset still shows,
      // as it came.
      if (decimal == null) return null;
      return SideshiftSwapAmount(localizeDecimal(t, decimal), asset.ticker);
    }

    return SideshiftSwapAmounts._(
      sent: amount(
        swap.pair.from,
        units: swap.depositUnits,
        decimal: swap.depositAmount,
      ),
      settle: amount(swap.pair.to, decimal: swap.settleAmount),
    );
  }

  /// What left the wallet, in the asset given. The wallet's own units when
  /// the core knows them, else the deposit SideShift asked for.
  final SideshiftSwapAmount? sent;

  /// What SideShift pays in the asset received: expected while the swap
  /// runs, received once it completed.
  final SideshiftSwapAmount? settle;

  static String _digits(
    AppLocalizations t,
    Asset asset,
    BigInt units, {
    required bool short,
  }) {
    final locale = MoneyLocale.of(t.localeName);
    return switch (asset) {
      Asset.btc || Asset.lbtc => TransactionValueFormatter.coin(units, locale),
      Asset.usdt || Asset.depix =>
        short
            ? TransactionValueFormatter.shortToken(asset, units, locale)
            : TransactionValueFormatter.exactToken(asset, units, locale),
    };
  }
}
