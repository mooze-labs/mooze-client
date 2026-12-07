import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_icon_well.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_balance_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/send_validation_controller.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/send_conversion_widgets.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/formatters/below_cent.dart';
import 'package:mooze_mobile/shared/formatters/btc_input_formatter.dart';
import 'package:mooze_mobile/shared/formatters/fiat_input_formatter.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';
import 'package:mooze_mobile/shared/formatters/pasted_amount.dart';
import 'package:mooze_mobile/shared/formatters/sats_input_formatter.dart';
import 'package:mooze_mobile/shared/prices/models/price_service_config.dart';
import 'package:mooze_mobile/shared/prices/providers/conversion_quote_provider.dart';
import 'package:mooze_mobile/shared/prices/providers/currency_controller_provider.dart';
import 'package:mooze_mobile/shared/prices/store/price_quote.dart';
import 'package:mooze_mobile/shared/prices/store/price_quotes_notifier.dart';
import 'package:mooze_mobile/shared/widgets/motion/size_fade_switcher.dart';
import 'package:mooze_mobile/themes/motion.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

import 'send_amount_units.dart';
import 'send_flow_parts.dart';

enum SendConversionType { asset, sats, fiat }

extension SendConversionTypeExtension on SendConversionType {
  String label(BuildContext context) {
    final t = AppLocalizations.of(context);
    switch (this) {
      case SendConversionType.asset:
        return t.wallet_send_conversion_asset;
      case SendConversionType.sats:
        return t.wallet_send_conversion_sats;
      case SendConversionType.fiat:
        return t.wallet_send_conversion_fiat;
    }
  }

  IconData get icon {
    switch (this) {
      case SendConversionType.asset:
        return Icons.currency_bitcoin;
      case SendConversionType.sats:
        return Icons.bolt;
      case SendConversionType.fiat:
        return Icons.attach_money;
    }
  }
}

final sendConversionTypeProvider = StateProvider<SendConversionType>((ref) {
  return SendConversionType.fiat;
});

/// The amount step of the send form, drawn as the hero of the screen.
///
/// The digits are large, with tabular figures, and the unit is muted next
/// to them. A line below the digits follows the focus and turns to the
/// error color with an amount error. Below it, a quiet line shows the
/// amount in the other units, and "MAX" sends the whole balance.
class AmountFieldSend extends ConsumerStatefulWidget {
  const AmountFieldSend({super.key});

  @override
  ConsumerState<AmountFieldSend> createState() => _AmountFieldSendState();
}

class _AmountFieldSendState extends ConsumerState<AmountFieldSend> {
  late final TextEditingController _textController;
  late final FocusNode _focusNode;
  bool _isFocused = false;
  int? _lastPushedSats;
  bool _suspendOnChanged = false;

  /// The fiat amount last typed, in cents, with the base units it bought
  /// and the price it bought them at.
  ///
  /// Cents to base units and back gives the same cents only while a cent
  /// buys at least one base unit; above that price, a field redrawn from
  /// the base units could move by a cent. While the amount and the price
  /// are the ones it was typed with, the field shows these cents.
  ({int cents, int units, double price, Currency currency})? _typedFiat;

  @override
  void initState() {
    super.initState();
    _textController = TextEditingController();
    _focusNode = FocusNode()..addListener(_onFocusChange);

    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _resyncFromCanonical();
    });
  }

  void _onFocusChange() {
    if (!mounted) return;
    setState(() => _isFocused = _focusNode.hasFocus);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChange);
    _focusNode.dispose();
    _textController.dispose();
    super.dispose();
  }

  String _formatDisplay({
    required int sats,
    required SendConversionType mode,
    required Asset asset,
    required PriceQuote? quote,
  }) {
    switch (mode) {
      case SendConversionType.sats:
        return SatsInputFormatter.formatValue(sats);
      case SendConversionType.asset:
        return SendAmountUnits.formatAsset(sats, asset);
      case SendConversionType.fiat:
        if (quote == null) return '';
        if (ref.read(maxSendRequestedProvider)) {
          // The whole balance shows cut down, never more than it is, and
          // one worth less than a cent as `< 0,01`. The exact balance goes.
          final cents = SendAmountUnits.centsFromUnits(
            sats,
            quote,
            asset,
            rounding: RoundingMode.down,
          );
          if (cents == null) return '';
          return cents == BigInt.zero && sats > 0
              ? BelowCent.text(MoneyLocale.ptBr)
              : SendAmountUnits.formatFiat(cents);
        }
        final typed = _typedFiat;
        if (typed != null &&
            typed.units == sats &&
            typed.price == quote.price &&
            typed.currency == quote.currency) {
          return SendAmountUnits.formatFiat(BigInt.from(typed.cents));
        }
        final cents = SendAmountUnits.centsFromUnits(sats, quote, asset);
        return cents == null ? '' : SendAmountUnits.formatFiat(cents);
    }
  }

  /// The base units [value] stands for in [mode]. No amount yet, such as an
  /// empty field or a fiat amount without a fresh quote, is 0.
  int _parseToSats({
    required String value,
    required SendConversionType mode,
    required Asset asset,
    required PriceQuote? quote,
  }) {
    if (value.isEmpty) return 0;
    switch (mode) {
      case SendConversionType.sats:
        return SatsInputFormatter.parseValue(value);
      case SendConversionType.asset:
        return SendAmountUnits.parseAsset(value, asset) ?? 0;
      case SendConversionType.fiat:
        final cents = SendAmountUnits.parseFiat(value);
        if (cents == null || quote == null) return 0;
        return SendAmountUnits.unitsFromCents(cents, quote, asset) ?? 0;
    }
  }

  /// The formatter of [type]. A paste is read the way [language] writes
  /// amounts first, and may carry the marks of [asset] or [currency].
  List<TextInputFormatter> _inputFormattersFor(
    SendConversionType type,
    MoneyLocale language,
    Asset asset,
    Currency currency,
  ) {
    switch (type) {
      case SendConversionType.asset:
        return [
          BtcInputFormatter(
            language: language,
            marks: AmountMarks.ofAsset(asset),
          ),
        ];
      case SendConversionType.sats:
        return [SatsInputFormatter(language: language)];
      case SendConversionType.fiat:
        return [
          FiatInputFormatter(
            language: language,
            marks: AmountMarks.ofCurrency(currency),
          ),
        ];
    }
  }

  /// The quote a fiat amount converts with: only one at most five minutes
  /// old, in the current currency. Otherwise none, and fiat input is off.
  PriceQuote? _quoteFor(Asset asset) {
    final conversion = ref.read(conversionQuoteProvider(asset));
    return conversion.fresh ? conversion.quote : null;
  }

  /// Leaves fiat input once the price for it is known to be missing or
  /// old. The amount in base units stays; it shows in the asset instead.
  void _leaveFiatIfStale(ConversionQuote quote) {
    if (quote.fresh) return;
    if (ref.read(priceQuotesProvider).warming) return;
    if (ref.read(sendConversionTypeProvider) != SendConversionType.fiat) {
      return;
    }
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (ref.read(sendConversionTypeProvider) == SendConversionType.fiat &&
          !ref
              .read(conversionQuoteProvider(ref.read(selectedAssetProvider)))
              .fresh) {
        ref.read(sendConversionTypeProvider.notifier).state =
            SendConversionType.asset;
      }
    });
  }

  void _resyncFromCanonical() {
    if (!mounted) return;
    final sats = ref.read(amountStateProvider);
    final mode = ref.read(sendConversionTypeProvider);
    final asset = ref.read(selectedAssetProvider);

    final display = _formatDisplay(
      sats: sats,
      mode: mode,
      asset: asset,
      quote: _quoteFor(asset),
    );
    if (_textController.text != display) {
      _suspendOnChanged = true;
      _textController.text = display;
      _textController.selection = TextSelection.fromPosition(
        TextPosition(offset: display.length),
      );
      _suspendOnChanged = false;
    }
    _lastPushedSats = sats;
  }

  void _scheduleResync() {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _resyncFromCanonical();
    });
  }

  void _onUserInput(String value) {
    if (_suspendOnChanged) return;

    final mode = ref.read(sendConversionTypeProvider);
    final asset = ref.read(selectedAssetProvider);
    final quote = _quoteFor(asset);

    final sats = _parseToSats(
      value: value,
      mode: mode,
      asset: asset,
      quote: quote,
    );
    // Cents that buy nothing are not kept: the field then shows the 0
    // that would be sent.
    final cents = mode == SendConversionType.fiat
        ? SendAmountUnits.parseFiat(value)
        : null;
    _typedFiat = cents != null && quote != null && sats > 0
        ? (
            cents: cents,
            units: sats,
            price: quote.price,
            currency: quote.currency,
          )
        : null;

    // MAX ends before the typed amount lands. The form checks itself as
    // soon as the amount changes, and a check that still saw MAX took the
    // typed amount for the whole balance and built a drain for it.
    if (ref.read(maxSendRequestedProvider)) {
      ref.read(maxSendRequestedProvider.notifier).state = false;
    }

    _lastPushedSats = sats;
    ref.read(amountStateProvider.notifier).state = sats;
  }

  void _setMaxAmount(Asset asset, int satsAmount) {
    _lastPushedSats = null;
    _typedFiat = null;
    ref.read(amountStateProvider.notifier).state = satsAmount;
    ref.read(maxSendRequestedProvider.notifier).state = true;

    final mode = ref.read(sendConversionTypeProvider);
    if (mode == SendConversionType.fiat && _quoteFor(asset) == null) {
      ref.read(sendConversionTypeProvider.notifier).state =
          SendConversionType.sats;
    }
    _scheduleResync();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);

    ref.listen<int>(amountStateProvider, (_, next) {
      if (next == _lastPushedSats) return;
      // Set from elsewhere: the cents typed before no longer apply.
      _typedFiat = null;
      _scheduleResync();
    });
    ref.listen<SendConversionType>(
      sendConversionTypeProvider,
      (_, _) => _scheduleResync(),
    );
    ref.listen<Asset>(selectedAssetProvider, (_, _) => _scheduleResync());

    final selectedAsset = ref.watch(selectedAssetProvider);
    final quote = ref.watch(conversionQuoteProvider(selectedAsset));
    final warming = ref.watch(priceQuotesProvider.select((q) => q.warming));
    ref.listen(conversionQuoteProvider(selectedAsset), (_, next) {
      _scheduleResync();
      _leaveFiatIfStale(next);
    });
    _leaveFiatIfStale(quote);
    final priceStale = !quote.fresh && !warming;
    final validationState = ref.watch(sendValidationControllerProvider);
    final conversionType = ref.watch(sendConversionTypeProvider);
    final amountInSats = ref.watch(amountStateProvider);

    SendValidationError? amountError;
    for (final error in validationState.shownErrors) {
      final cat = error.category;
      if (cat == SendValidationErrorCategory.amount ||
          cat == SendValidationErrorCategory.limits ||
          cat == SendValidationErrorCategory.balance) {
        amountError = error;
        break;
      }
    }

    final unitText = _unitFor(selectedAsset, conversionType);
    final showInfo = amountInSats > 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The unit choice moves below the label when both do not fit on one
        // line, for example with large text.
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            SendSectionLabel(t.wallet_send_amount_label, active: _isFocused),
            SendConversionOptionsRow(selectedAsset: selectedAsset),
          ],
        ),
        SizeFadeSwitcher(
          alignment: Alignment.topCenter,
          child: priceStale
              ? Padding(
                  key: const ValueKey('stale'),
                  padding: const EdgeInsets.only(top: 12),
                  child: SendNotice(
                    icon: PixIcons.info,
                    tone: PixTone.warning,
                    message: t.wallet_send_price_stale(selectedAsset.ticker),
                  ),
                )
              : const SizedBox(key: ValueKey('fresh'), width: double.infinity),
        ),
        const SizedBox(height: 14),
        SendAmountRow(
          unit: unitText,
          unitFirst: conversionType == SendConversionType.fiat,
          controller: _textController,
          focusNode: _focusNode,
          isError: amountError != null,
          inputFormatters: _inputFormattersFor(
            conversionType,
            MoneyLocale.of(t.localeName),
            selectedAsset,
            ref.watch(currencyControllerProvider),
          ),
          onChanged: _onUserInput,
        ),
        const SizedBox(height: 10),
        SendFocusLine(focused: _isFocused, isError: amountError != null),
        SendInlineError(message: amountError?.localize(context)),
        const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: SizeFadeSwitcher(
                alignment: AlignmentDirectional.centerStart,
                child: showInfo
                    ? _InfoBlock(
                        key: const ValueKey('info'),
                        selectedAsset: selectedAsset,
                        units: amountInSats,
                      )
                    : const SizedBox(
                        key: ValueKey('none'),
                        width: double.infinity,
                      ),
              ),
            ),
            const _MaxButton(),
          ],
        ),
      ],
    );
  }

  String _unitFor(Asset? selectedAsset, SendConversionType type) {
    if (selectedAsset == null) return '';
    switch (type) {
      case SendConversionType.asset:
        return selectedAsset.ticker;
      case SendConversionType.sats:
        return (selectedAsset == Asset.btc || selectedAsset == Asset.lbtc)
            ? 'sats'
            : selectedAsset.ticker;
      case SendConversionType.fiat:
        return ref.read(currencyControllerProvider.notifier).icon;
    }
  }
}

/// "MAX" as a small text action. It shows only when the asset has a
/// balance.
///
/// While the whole balance is selected, the label turns brand pink and
/// gets a check, so the state never depends on color alone.
class _MaxButton extends ConsumerWidget {
  const _MaxButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selectedAsset = ref.watch(selectedAssetProvider);
    final selectedAssetBalance = ref.watch(selectedAssetBalanceRawProvider);
    final isActive = ref.watch(maxSendRequestedProvider);
    final state = context.findAncestorStateOfType<_AmountFieldSendState>();

    return selectedAssetBalance.when(
      data: (data) => data.fold((_) => const SizedBox.shrink(), (amount) {
        if (amount <= BigInt.zero || state == null) {
          return const SizedBox.shrink();
        }
        return SendMaxAction(
          label: AppLocalizations.of(context).common_max,
          isActive: isActive,
          onTap: () => state._setMaxAmount(selectedAsset, amount.toInt()),
        );
      }),
      error: (_, _) => const SizedBox.shrink(),
      loading: () => const SizedBox.shrink(),
    );
  }
}

/// "MAX" as a small text action, shared by the send forms. While the
/// whole balance is chosen, [isActive] turns it brand pink with a check.
/// A null [onTap] shows it off.
class SendMaxAction extends StatelessWidget {
  final String label;
  final bool isActive;
  final VoidCallback? onTap;

  const SendMaxAction({
    super.key,
    required this.label,
    required this.isActive,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = isActive
        ? context.colors.primaryColor
        : context.colors.textPrimary;
    return Semantics(
      selected: isActive,
      child: TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          foregroundColor: color,
          minimumSize: const Size(48, 40),
          tapTargetSize: MaterialTapTargetSize.padded,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          textStyle: context.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w700,
            letterSpacing: 0.6,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isActive) ...[
              PixIcon(PixIcons.check, size: 16, color: color),
              const SizedBox(width: 4),
            ],
            Text(label),
          ],
        ),
      ),
    );
  }
}

/// The digits and the muted unit, on one baseline, shared by the send
/// forms.
///
/// The digits shrink as the text grows, so a long amount stays on one line.
/// A fiat unit comes before the digits, a crypto unit after them.
class SendAmountRow extends StatelessWidget {
  final String unit;
  final bool unitFirst;
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool isError;
  final List<TextInputFormatter> inputFormatters;
  final ValueChanged<String> onChanged;

  /// Key of the text field, for tests.
  final Key? fieldKey;
  final bool enabled;

  const SendAmountRow({
    super.key,
    required this.unit,
    required this.unitFirst,
    required this.controller,
    required this.focusNode,
    required this.isError,
    required this.inputFormatters,
    required this.onChanged,
    this.fieldKey,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    final valueColor = isError
        ? context.colors.negativeColor
        : context.colors.textPrimary;
    final unitStyle = context.textTheme.titleLarge?.copyWith(
      color: context.colors.textSecondary,
      fontWeight: FontWeight.w500,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        const unitReserve = 80.0;
        const charRatio = 0.62;
        const minFontSize = 18.0;
        const maxFontSize = 40.0;

        final textScaler = MediaQuery.textScalerOf(context);
        final scaleFactor = textScaler.scale(1.0).clamp(1.0, 3.0);

        final currentText = controller.text.isEmpty ? '0' : controller.text;
        final effectiveChars = currentText.length.clamp(4, 24).toDouble();

        final available = (constraints.maxWidth - unitReserve).clamp(
          60.0,
          double.infinity,
        );
        final fontSize =
            (available / (scaleFactor * effectiveChars * charRatio)).clamp(
              minFontSize,
              maxFontSize,
            );

        final digitsStyle = context.textTheme.headlineLarge?.copyWith(
          color: valueColor,
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.5,
          fontFeatures: sendTabularFigures,
        );

        final unitText = Text(
          unit,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: unitStyle,
        );

        // A tap on the unit also opens the keyboard.
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: enabled ? focusNode.requestFocus : null,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              if (unitFirst) ...[unitText, const SizedBox(width: 8)],
              Flexible(
                // The field takes the width of its text, so the unit sits
                // right after the digits.
                child: IntrinsicWidth(
                  child: TextField(
                    key: fieldKey,
                    controller: controller,
                    focusNode: focusNode,
                    enabled: enabled,
                    maxLines: 1,
                    scrollPhysics: const NeverScrollableScrollPhysics(),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: inputFormatters,
                    cursorColor: context.colors.primaryColor,
                    style: digitsStyle,
                    decoration: InputDecoration(
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                      errorBorder: InputBorder.none,
                      focusedErrorBorder: InputBorder.none,
                      filled: false,
                      hintText: '0',
                      hintStyle: digitsStyle?.copyWith(
                        color: context.colors.textTertiary,
                      ),
                      contentPadding: EdgeInsets.zero,
                      isDense: true,
                    ),
                    onChanged: onChanged,
                    onSubmitted: (_) => focusNode.unfocus(),
                  ),
                ),
              ),
              if (!unitFirst) ...[
                const SizedBox(width: 8),
                Flexible(flex: 0, child: unitText),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// The line below the digits. It follows the focus and the error state.
class SendFocusLine extends StatelessWidget {
  final bool focused;
  final bool isError;

  const SendFocusLine({
    super.key,
    required this.focused,
    required this.isError,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: Motion.of(context, Motion.durationFast),
      curve: Motion.curveMove,
      height: focused || isError ? 2 : 1,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(1),
        color: isError
            ? context.colors.negativeColor
            : focused
            ? context.colors.primaryColor
            // The light outline variant has the page color. The outline
            // shows in both themes.
            : context.colorScheme.outline,
      ),
    );
  }
}

/// An amount error under the focus line, with an alert icon. It grows in
/// and out as the error comes and goes.
class SendInlineError extends StatelessWidget {
  final String? message;
  const SendInlineError({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    final show = message != null && message!.isNotEmpty;
    final color = context.colors.negativeColor;
    return SizeFadeSwitcher(
      alignment: AlignmentDirectional.topStart,
      child: !show
          ? const SizedBox(key: ValueKey('none'), width: double.infinity)
          : Padding(
              key: ValueKey(message),
              padding: const EdgeInsets.only(top: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: PixIcon(PixIcons.error, size: 15, color: color),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      message!,
                      style: context.textTheme.bodySmall?.copyWith(
                        color: color,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

/// The amount in the other units, and a check when the amount is valid.
class _InfoBlock extends StatelessWidget {
  final Asset selectedAsset;
  final int units;

  const _InfoBlock({
    super.key,
    required this.selectedAsset,
    required this.units,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        SendConversionPreview(selectedAsset: selectedAsset, units: units),
        const _ValidationChip(),
      ],
    );
  }
}

class _ValidationChip extends ConsumerWidget {
  const _ValidationChip();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context);

    final validationState = ref.watch(sendValidationControllerProvider);
    final hasAmountInvalidatingError = validationState.errors.any((e) {
      final cat = e.category;
      return cat == SendValidationErrorCategory.amount ||
          cat == SendValidationErrorCategory.limits ||
          cat == SendValidationErrorCategory.balance;
    });
    if (hasAmountInvalidatingError) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PixIcon(
            PixIcons.success,
            size: 14,
            color: context.colors.positiveColor,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              t.wallet_send_amount_valid,
              style: context.textTheme.bodySmall?.copyWith(
                color: context.colors.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
