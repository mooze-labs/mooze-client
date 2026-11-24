import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/header.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/authentication/providers/ensure_auth_session_provider.dart';
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';
import 'package:mooze_mobile/shared/connectivity/widgets.dart';
import 'package:mooze_mobile/shared/connectivity/widgets/status_banner.dart';
import 'package:mooze_mobile/themes/app_theme.dart';

/// Words that tell the user that the API or the server failed, or that a
/// session was refused.
final _technical = RegExp(
  r'\bapi\b|servidor|server|serviços mooze|servicios mooze|mooze services|'
  r'autoriza|authoriz',
  caseSensitive: false,
);

/// Every text the app shows when the session with the Mooze services
/// fails: the banner and the sheet of the services down, the sheet and the
/// part of the status island of a failed sync, and the notes of the
/// screens that the session feeds.
List<String> _failureTexts(AppLocalizations t) => [
  t.api_down_dialog_title,
  t.api_down_dialog_body,
  t.api_down_maintenance_title,
  t.api_down_warning_list,
  t.api_down_dialog_footer,
  t.api_down_indicator,
  t.status_banner_hint,
  t.sync_error_indicator,
  t.sync_error_dialog_title,
  t.sync_error_dialog_body,
  t.sync_error_warning,
  t.status_island_sync_error,
  t.wallet_levels_api_down_title,
  t.wallet_levels_api_down_body,
  t.referral_api_down_warning,
];

/// The texts on screen, outside the offstage routes.
Iterable<String> _shownTexts(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((text) => text.data ?? text.textSpan?.toPlainText() ?? '');

void main() {
  for (final locale in const ['pt', 'en', 'es']) {
    test('the texts of a failed session never name the API or the server '
        '($locale)', () {
      final t = lookupAppLocalizations(Locale(locale));
      for (final text in _failureTexts(t)) {
        expect(text, isNot(matches(_technical)));
      }
    });
  }

  Future<void> pump(WidgetTester tester, {required bool apiDown}) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          isUsingCacheProvider.overrideWithValue(false),
          syncErrorProvider.overrideWith((ref) => !apiDown),
          apiDownProvider.overrideWith((ref) => apiDown),
          ensureAuthSessionProvider.overrideWith((ref) async => false),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('pt'),
          builder: (context, child) =>
              Theme(data: AppTheme.lightTheme(context), child: child!),
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => Column(
                children: [
                  const LogoHeader(),
                  const StatusIndicators(),
                  TextButton(
                    onPressed: () => showSyncErrorSheet(context, ref),
                    child: const Text('sync error'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('with the services down, the home banner and its sheet say '
      'only that it could not update', (tester) async {
    await pump(tester, apiDown: true);

    expect(find.byType(StatusBanner), findsOneWidget);
    expect(find.text('Não foi possível atualizar'), findsOneWidget);
    expect(_shownTexts(tester).where(_technical.hasMatch), isEmpty);

    await tester.tap(find.byType(StatusBanner));
    await tester.pumpAndSettle();

    expect(find.byType(ApiDownSheet), findsOneWidget);
    expect(_shownTexts(tester).where(_technical.hasMatch), isEmpty);
  });

  testWidgets('the sheet of a failed sync says only that it could not '
      'update', (tester) async {
    await pump(tester, apiDown: false);

    await tester.tap(find.text('sync error'));
    await tester.pumpAndSettle();

    expect(find.byType(SyncErrorSheet), findsOneWidget);
    expect(
      find.text('Não foi possível atualizar. Tente de novo.'),
      findsOneWidget,
    );
    expect(_shownTexts(tester).where(_technical.hasMatch), isEmpty);
  });
}
