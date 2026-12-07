import 'package:flutter/material.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

/// Who converts the USDT, as one quiet centered line: "Powered by
/// SideShift", all of it in the same color and weight. Screen readers hear
/// the full sentence ("A conversão é feita pela SideShift.").
class CrossChainPoweredBy extends StatelessWidget {
  const CrossChainPoweredBy({super.key});

  /// The provider's name, the same in every language.
  static const provider = 'SideShift';

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return Semantics(
      key: const ValueKey('cross_chain_powered_by'),
      label: t.cross_chain_common_provider_note,
      excludeSemantics: true,
      child: Text(
        t.cross_chain_common_powered_by(provider),
        textAlign: TextAlign.center,
        style: context.textTheme.bodySmall?.copyWith(
          color: context.colors.textSecondary,
        ),
      ),
    );
  }
}
