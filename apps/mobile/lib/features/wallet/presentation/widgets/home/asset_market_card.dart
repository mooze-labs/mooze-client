import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/market_history_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/market_period.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/asset_market/market_chart.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/asset_market/market_selection.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/asset_row.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/percentage_variation_display.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/prices/providers/currency_controller_provider.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/themes/app_surfaces.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

/// A favourite asset on the home of a wide tablet: its row, and the chart
/// of its last day below it, in one panel.
///
/// The row is the compact one of the home, without the sparkline: the
/// chart below says more. A tap on the row opens the market sheet, as on a
/// phone; the chart scrubs as the chart of the sheet does. The history is
/// the 1D history of the market sheet, which the home prefetches for its
/// favourites.
class AssetMarketCard extends ConsumerStatefulWidget {
  const AssetMarketCard({super.key, required this.asset, this.rowKey});

  final Asset asset;

  /// Goes on the row: a guided tour points at it.
  final GlobalKey? rowKey;

  @override
  ConsumerState<AssetMarketCard> createState() => _AssetMarketCardState();
}

class _AssetMarketCardState extends ConsumerState<AssetMarketCard> {
  final ValueNotifier<MarketSelection?> _selection = ValueNotifier(null);

  /// Space around the chart inside the panel.
  static const EdgeInsets _chartPadding = EdgeInsets.fromLTRB(16, 4, 16, 16);

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final asset = widget.asset;
    const period = MarketPeriod.day;
    final key = (asset, period);
    final history = ref.watch(marketHistoryProvider(key));
    final shown = history.history;
    final klines = shown?.prices;

    final Widget chart;
    if (shown != null && klines != null && klines.length > 1) {
      chart = MarketChart(
        key: const ValueKey('chart'),
        klines: klines,
        period: period,
        end: shown.fetchedAt,
        color: _lineColor(context, klines),
        selection: _selection,
        semanticsLabel: _semanticsOf(context, klines),
      );
    } else if (history.failed) {
      chart = MarketChartUnavailable(
        key: const ValueKey('error'),
        onRetry: () => ref.read(marketHistoryProvider(key).notifier).refresh(),
      );
    } else {
      chart = const MarketChartSkeleton(key: ValueKey('loading'));
    }

    return GlassPanel(
      borderRadius: AppSurfaces.panelRadius,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AssetRowPanel.slice(
            key: widget.rowKey,
            index: 0,
            count: 2,
            row: AssetRow(asset: asset, compact: true),
          ),
          Padding(
            padding: _chartPadding,
            child: MarketChartSwitcher(child: chart),
          ),
        ],
      ),
    );
  }

  /// The colour of the chart of the market sheet: up, down, or flat.
  Color _lineColor(BuildContext context, List<double> klines) {
    final trend = (klines.last - klines.first) / klines.first * 100;
    if (ChangeChip.isFlat(trend)) return context.colors.textSecondary;
    return trend > 0
        ? context.colors.positiveColor
        : context.colors.negativeColor;
  }

  /// The summary of the chart for screen readers, as the market sheet says
  /// it.
  String _semanticsOf(BuildContext context, List<double> klines) {
    final t = AppLocalizations.of(context);
    final currency = ref.watch(currencySymbolProvider);
    final number = NumberFormat(
      '#,##0.00',
      Localizations.localeOf(context).toString(),
    );
    String money(double value) => '$currency ${number.format(value)}';
    return t.wallet_asset_chart_semantics(
      widget.asset.name,
      MarketPeriod.day.spokenName(t),
      money(klines.first),
      money(klines.last),
      ChangeChip.format(
        context,
        (klines.last - klines.first) / klines.first * 100,
      ),
    );
  }
}
