import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_amount_field.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/providers/deposit_amount_provider.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/providers/deposit_validation_provider.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/widgets/pix_value_input_widget.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/user/providers/levels_provider.dart';
import 'package:mooze_mobile/themes/app_theme.dart';

import '../../support/paste.dart';

const _levels = UserLevelsData(
  spendingLevel: 1,
  levelProgress: 0,
  allowedSpending: 500,
  dailySpending: 0,
  currentLevelMinLimit: 0,
  currentLevelMaxLimit: 500,
  absoluteMinLimit: 20,
  absoluteMaxLimit: 3000,
  remainingLimit: 5000,
);

/// A paste in a Pix amount field is a whole amount in reais: `950` is
/// R$ 950,00, never R$ 9,50.
void main() {
  Widget host(Widget child, {Locale locale = const Locale('pt')}) =>
      ProviderScope(
        overrides: [
          levelsProvider.overrideWith((ref) async => _levels),
          depositValidationProvider.overrideWithValue(
            const DepositValidation.valid(),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: locale,
          home: Builder(
            builder: (context) => Theme(
              data: AppTheme.lightTheme(context),
              child: Scaffold(body: SingleChildScrollView(child: child)),
            ),
          ),
        ),
      );

  final field = find.byType(TextField);

  String fieldText(WidgetTester tester) =>
      tester.widget<TextField>(field).controller!.text;

  group('the amount field of the Pix hub', () {
    for (final selectAll in [true, false]) {
      testWidgets('950 pasted ${selectAll ? 'over' : 'after'} the 0,00 it '
          'shows is R\$ 950,00', (tester) async {
        int? reported;
        await tester.pumpWidget(
          host(
            PixAmountField(
              autofocus: false,
              onChanged: (cents) => reported = cents,
            ),
          ),
        );
        expect(fieldText(tester), '0,00');

        await pasteInto(tester, field, '950', selectAll: selectAll);

        expect(fieldText(tester), '950,00');
        expect(reported, 95000);
      });
    }

    testWidgets('R\$ and the spaces of a copied amount go', (tester) async {
      int? reported;
      await tester.pumpWidget(
        host(
          PixAmountField(
            autofocus: false,
            onChanged: (cents) => reported = cents,
          ),
        ),
      );

      await pasteInto(tester, field, 'R\$\u00A01.234,56');

      expect(fieldText(tester), '1.234,56');
      expect(reported, 123456);
    });

    testWidgets('in English, 1,000 pasted is a thousand reais', (tester) async {
      int? reported;
      await tester.pumpWidget(
        host(
          PixAmountField(
            autofocus: false,
            onChanged: (cents) => reported = cents,
          ),
          locale: const Locale('en'),
        ),
      );

      await pasteInto(tester, field, '1,000');

      expect(fieldText(tester), '1.000,00');
      expect(reported, 100000);
    });
  });

  group('the deposit amount', () {
    Future<ProviderContainer> open(WidgetTester tester) async {
      await tester.pumpWidget(host(const PixDepositAmountInput()));
      await tester.pumpAndSettle();
      return ProviderScope.containerOf(
        tester.element(find.byType(PixDepositAmountInput)),
      );
    }

    for (final selectAll in [true, false]) {
      testWidgets('950 pasted ${selectAll ? 'over' : 'after'} the 0,00 it '
          'shows is R\$ 950,00', (tester) async {
        final container = await open(tester);

        await pasteInto(tester, field, '950', selectAll: selectAll);

        expect(fieldText(tester), '950,00');
        expect(container.read(depositAmountProvider), 95000);
      });
    }

    testWidgets('R\$ and the spaces of a copied amount go', (tester) async {
      final container = await open(tester);

      await pasteInto(tester, field, 'R\$ 1.234,56');

      expect(fieldText(tester), '1.234,56');
      expect(container.read(depositAmountProvider), 123456);
    });

    testWidgets('a paste past R\$ 9.999,99 is refused, though its text has '
        'fewer digits', (tester) async {
      final container = await open(tester);
      await pasteInto(tester, field, '950');

      await pasteInto(tester, field, '10000');

      expect(fieldText(tester), '950,00');
      expect(container.read(depositAmountProvider), 95000);
    });
  });
}
