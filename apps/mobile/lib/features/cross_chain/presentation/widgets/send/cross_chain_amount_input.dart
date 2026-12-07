import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/amount_field_send.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/send_flow_parts.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/formatters/decimal_amount_input_formatter.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/shared/widgets/motion/size_fade_switcher.dart';
import 'package:mooze_mobile/shared/widgets/motion/skeleton.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

import '../../../domain/entities/cross_chain_network.dart';
import '../../controllers/send/cross_chain_send_controller.dart';
import '../../cross_chain_error_text.dart';
import '../../providers/send/cross_chain_send_providers.dart';
import '../cross_chain_icons.dart';
import 'cross_chain_send_format.dart';

/// The USDT amount of a cross-chain send, drawn like the amount of the
/// wallet's send form, with its parts.
///
/// On top, the wallet's USDT in a glass row with its available balance.
/// Then the amount as the hero: large tabular digits, the muted ticker
/// right after them, and a line that follows the focus and the error
/// state. An amount that does not fit shows under the line with an alert
/// icon, never by color alone. Last, the limits of the network and "MAX",
/// which picks the largest amount: the balance, capped at the maximum.
class CrossChainAmountInput extends ConsumerStatefulWidget {
  const CrossChainAmountInput({super.key});

  @override
  ConsumerState<CrossChainAmountInput> createState() =>
      _CrossChainAmountInputState();
}

class _CrossChainAmountInputState extends ConsumerState<CrossChainAmountInput> {
  final TextEditingController _text = TextEditingController();
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
    // Back from the review, the field shows the amount of the flow.
    final amount = ref.read(crossChainSendControllerProvider).amountText;
    if (amount.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _text.text.isEmpty) _show(amount);
      });
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocus);
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  void _onFocus() => setState(() {});

  MoneyLocale get _locale =>
      MoneyLocale.of(AppLocalizations.of(context).localeName);

  /// The typed text as the plain decimal the core reads: the separator of
  /// the language becomes a point. A separator typed at the start or the
  /// end, while the user is still typing, does not make the amount invalid.
  String _plain(String text) {
    var plain = text.replaceAll(_locale.decimalSeparator, '.');
    if (plain.endsWith('.')) plain = plain.substring(0, plain.length - 1);
    if (plain.startsWith('.')) plain = '0$plain';
    return plain;
  }

  /// Shows a plain decimal of the flow in the field, the way the user's
  /// language writes it.
  void _show(String plain) {
    final shown = plain.replaceAll('.', _locale.decimalSeparator);
    _text.value = TextEditingValue(
      text: shown,
      selection: TextSelection.collapsed(offset: shown.length),
    );
  }

  void _onChanged(String text) {
    ref
        .read(crossChainSendControllerProvider.notifier)
        .setAmountText(_plain(text));
    // The digits shrink as the text grows.
    setState(() {});
  }

  void _useLargest() {
    final plain = ref
        .read(crossChainSendControllerProvider.notifier)
        .useLargestAmount();
    if (plain == null) return;
    setState(() => _show(plain));
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final state = ref.watch(crossChainSendControllerProvider);
    final enabled = !state.isBusy && !state.isFinished;
    final issue = state.amountIssue;
    final focused = _focus.hasFocus;
    final largest = state.largestAmount;
    final min = state.minUnits;
    final max = state.maxUnits;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _FromRow(balanceUnits: state.balanceUnits),
        const SizedBox(height: 28),
        SendSectionLabel(t.cross_chain_send_amount_label, active: focused),
        const SizedBox(height: 14),
        SendAmountRow(
          fieldKey: const ValueKey('cross_chain_amount_field'),
          unit: CrossChainCoin.usdt.ticker,
          unitFirst: false,
          controller: _text,
          focusNode: _focus,
          enabled: enabled,
          isError: issue != null,
          inputFormatters: [
            DecimalAmountInputFormatter(
              locale: _locale,
              decimals: usdtDecimals,
            ),
          ],
          onChanged: _onChanged,
        ),
        const SizedBox(height: 10),
        SendFocusLine(focused: focused, isError: issue != null),
        SendInlineError(
          message: switch (issue) {
            null => null,
            CrossChainAmountIssue.invalid => t.cross_chain_send_amount_invalid,
            CrossChainAmountIssue.belowMinimum =>
              t.cross_chain_send_amount_below_min(formatUsdtUnits(t, min ?? 0)),
            CrossChainAmountIssue.aboveMaximum =>
              t.cross_chain_send_amount_above_max(formatUsdtUnits(t, max ?? 0)),
            CrossChainAmountIssue.aboveBalance =>
              t.cross_chain_send_amount_above_balance,
          },
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(child: _LimitsLine(state: state)),
            if (largest != null && largest > 0) ...[
              const SizedBox(width: 8),
              Tooltip(
                message: t.cross_chain_send_amount_max_tooltip,
                child: SendMaxAction(
                  key: const ValueKey('cross_chain_amount_max'),
                  label: t.common_max,
                  isActive: state.amountUnits == largest,
                  onTap: enabled ? _useLargest : null,
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

/// The USDT the send pays from: the wallet's USDT on Liquid, in a glass
/// row like the asset choice of the wallet's send form, with its balance.
/// There is nothing to choose: a cross-chain send always pays USDT.
class _FromRow extends ConsumerWidget {
  const _FromRow({required this.balanceUnits});

  /// The balance the flow knows, in base units.
  final int? balanceUnits;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context);
    final units = balanceUnits;
    final loading = ref.watch(crossChainUsdtBalanceProvider).isLoading;
    final Widget value;
    if (units != null) {
      value = Text(
        formatUsdtUnits(t, units),
        key: ValueKey(units),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: context.textTheme.bodySmall?.copyWith(
          color: context.colors.textPrimary,
          fontWeight: FontWeight.w600,
          fontFeatures: sendTabularFigures,
        ),
      );
    } else if (loading) {
      value = const SkeletonShimmer(
        key: ValueKey('loading'),
        child: SkeletonBox(width: 90, height: 12),
      );
    } else {
      value = Text(
        t.wallet_send_balance_unavailable,
        key: const ValueKey('unavailable'),
        style: context.textTheme.bodySmall?.copyWith(
          color: context.colors.negativeColor,
          fontWeight: FontWeight.w600,
        ),
      );
    }
    const radius = BorderRadius.all(Radius.circular(20));

    return MergeSemantics(
      key: const ValueKey('cross_chain_amount_from'),
      child: GlassPanel(
        borderRadius: radius,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 16, 12),
          child: Row(
            children: [
              const SendAssetLogo(asset: Asset.usdt, size: 44),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      Asset.usdt.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.textTheme.titleSmall?.copyWith(
                        color: context.colors.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 6,
                      children: [
                        Text(
                          t.wallet_send_available_balance,
                          style: context.textTheme.bodySmall?.copyWith(
                            color: context.colors.textSecondary,
                          ),
                        ),
                        SizeFadeSwitcher(
                          alignment: Alignment.centerLeft,
                          child: value,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              // The network the USDT leaves from.
              const CrossChainNetworkIcon(
                network: CrossChainNetwork.liquid,
                size: 22,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The limits of the chosen network, or why they are not known.
class _LimitsLine extends ConsumerWidget {
  const _LimitsLine({required this.state});

  final CrossChainSendState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context);
    final min = state.minUnits;
    final max = state.maxUnits;
    final limitsFailure = state.limitsFailure;

    if (state.network == null) {
      return _Line(text: t.cross_chain_send_amount_choose_network);
    }
    if (state.limitsLoading) {
      return _Line(text: t.cross_chain_send_amount_limits_loading);
    }
    if (limitsFailure != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Line(
            text:
                '${t.cross_chain_send_amount_limits_failed} '
                '${crossChainErrorText(t, limitsFailure)}',
            alert: true,
          ),
          TextButton(
            key: const ValueKey('cross_chain_limits_retry'),
            onPressed: () => ref
                .read(crossChainSendControllerProvider.notifier)
                .retryLimits(),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            child: Text(t.cross_chain_common_retry),
          ),
        ],
      );
    }
    if (min == null || max == null) return const SizedBox.shrink();
    return _Line(
      text: t.cross_chain_send_amount_limits(
        formatUsdtUnits(t, min),
        formatUsdtUnits(t, max),
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.text, this.alert = false});

  final String text;
  final bool alert;

  @override
  Widget build(BuildContext context) {
    final color = alert
        ? context.colors.negativeColor
        : context.colors.textSecondary;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (alert) ...[
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: PixIcon(PixIcons.error, size: 15, color: color),
          ),
          const SizedBox(width: 6),
        ],
        Expanded(
          child: Text(
            text,
            style: context.textTheme.bodySmall?.copyWith(
              color: color,
              fontWeight: alert ? FontWeight.w500 : null,
              fontFeatures: sendTabularFigures,
            ),
          ),
        ),
      ],
    );
  }
}
