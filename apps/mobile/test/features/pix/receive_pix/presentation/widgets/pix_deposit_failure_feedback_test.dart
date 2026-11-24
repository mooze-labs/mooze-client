import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/widgets/pix_deposit_failure_feedback.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/themes/app_theme.dart';

void main() {
  // A deposit whose outcome is unknown never shows in the Pix history, so
  // the dialog does not send the user there. It keeps the wait before a
  // new try, in every language.
  for (final (locale, history, wait) in const [
    (Locale('pt'), 'histórico', 'espere alguns minutos antes de tentar'),
    (Locale('en'), 'history', 'wait a few minutes before you try again'),
    (Locale('es'), 'historial', 'espera unos minutos antes de intentarlo'),
  ]) {
    testWidgets('in ${locale.languageCode}, the unknown outcome dialog asks '
        'to wait and does not point to the Pix history', (tester) async {
      final t = lookupAppLocalizations(locale);
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) =>
              Theme(data: AppTheme.darkTheme(context), child: child!),
          home: const Scaffold(body: PixDepositUnknownDialog()),
        ),
      );

      expect(find.text(t.pix_deposit_unknown_title), findsOneWidget);
      expect(find.text(t.pix_deposit_unknown_body), findsOneWidget);
      final body = t.pix_deposit_unknown_body.toLowerCase();
      expect(body, contains(wait));
      expect(body, isNot(contains(history)));
      expect(body, isNot(contains('pix')));
    });
  }
}
