import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:mooze_mobile/features/merchant/presentation/widgets/merchant_flow_scaffold.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:mooze_mobile/shared/widgets/motion/size_fade_switcher.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

/// The main action of Merchant Mode, pinned above the bottom edge.
///
/// It sits on the screen backdrop, like the main buttons of the Pix flows.
/// A hint with an info icon tells the bounds of a sale: below the minimum
/// sale amount, the minimum; from it on, the most a sale may be for the
/// user, [maxSaleAmount]. Out of the bounds the button is disabled. The
/// hint grows in and out over [Motion.durationEmphasis].
class FinalizarVendaButton extends StatelessWidget {
  /// Callback when button is pressed (only fires if enabled)
  final VoidCallback onPressed;

  /// Current cart total (used for validation)
  /// If null, button is enabled (assumes validation happens elsewhere)
  final double? totalOrderAmount;

  /// Global key for the button (used for tutorials)
  final GlobalKey? buttonKey;

  /// The most one sale may be for the user: the limit per transaction of
  /// their level, in BRL. Null while it loads or when it fails: the charge
  /// checks the limits again.
  final double? maxSaleAmount;

  const FinalizarVendaButton({
    super.key,
    required this.onPressed,
    this.totalOrderAmount,
    this.buttonKey,
    this.maxSaleAmount,
  });

  /// Smallest amount of a sale, in cents.
  static const int minSaleCents = 2000;

  /// Smallest amount of a sale, in BRL.
  static const double minSaleAmount = minSaleCents / 100;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final amount = totalOrderAmount;
    final max = maxSaleAmount;
    // In whole cents, as the charge compares them.
    final cents = amount == null ? null : merchantCents(amount);
    final maxCents = max == null ? null : merchantCents(max);
    final belowMinimum = cents != null && cents > 0 && cents < minSaleCents;
    final showsMaximum =
        cents != null && maxCents != null && cents >= minSaleCents;
    final aboveMaximum = showsMaximum && cents > maxCents;
    final hint = belowMinimum
        ? t.merchant_min_sale_short
        : showsMaximum
        // Reais always in the Brazilian format, as the amounts on screen.
        ? t.merchant_max_sale_short(
            NumberFormat('#,##0.00', 'pt_BR').format(max),
          )
        : null;
    final isShortScreen = MediaQuery.sizeOf(context).height < 700;

    // The same bottom spacing as the main button of the Pix flows.
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PrimaryButton(
              key: buttonKey,
              text: t.merchant_finalize_sale_button,
              onPressed: onPressed,
              isEnabled:
                  cents == null || (cents >= minSaleCents && !aboveMaximum),
              height: isShortScreen ? 50 : 55,
            ),
            SizeFadeSwitcher(
              child: hint != null
                  ? Padding(
                      key: ValueKey(belowMinimum ? 'min-sale' : 'max-sale'),
                      padding: const EdgeInsets.only(top: 8),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          PixIcon(
                            PixIcons.info,
                            size: 14,
                            color: context.colors.textSecondary,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              hint,
                              style: context.textTheme.bodySmall?.copyWith(
                                color: context.colors.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  : const SizedBox(
                      key: ValueKey('no-hint'),
                      width: double.infinity,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
