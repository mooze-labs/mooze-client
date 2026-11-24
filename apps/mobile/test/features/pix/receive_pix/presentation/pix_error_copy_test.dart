import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/pix/receive_pix/domain/entities/pix_deposit.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/controllers/pix_deposit_controller.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/screens/payment/pix_payment_screen.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/screens/payment/providers/pix_deposit_provider.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/screens/pix_error_screen.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

import '../../../../support/pump_app.dart';

const _raw = 'RAW http 503: Serviço indisponível no servidor';

/// The Pix deposit screens show the copy of their errors in the user's
/// language, never the text of the repository or of the server.
void main() {
  for (final locale in AppLocalizations.supportedLocales) {
    final t = lookupAppLocalizations(locale);

    Future<TestApp> openCharge(
      WidgetTester tester,
      Either<PixDepositLookupError, PixDeposit> read,
    ) async {
      final app = await pumpApp(
        tester,
        locale: locale,
        home: const Scaffold(body: Text('home')),
        routes: [
          GoRoute(
            path: '/pix/payment/:transaction_id',
            builder: (_, _) => const PixPaymentScreen(),
          ),
        ],
        overrides: [depositDataProvider.overrideWith((ref, id) async => read)],
      );
      app.router.push('/pix/payment/deposit-1');
      await app.settle(tester);
      return app;
    }

    testWidgets('$locale: a charge that is not stored says so', (tester) async {
      final app = await openCharge(
        tester,
        const Left(PixDepositLookupError.notFound()),
      );

      expect(find.text(t.pix_deposit_not_found), findsOneWidget);
      await app.close(tester);
    });

    testWidgets('$locale: a charge that cannot be read shows the copy, not '
        'the repository text', (tester) async {
      final app = await openCharge(
        tester,
        const Left(PixDepositLookupError.failed(_raw)),
      );

      expect(find.text(t.pix_payment_qr_error), findsOneWidget);
      expect(find.textContaining('RAW'), findsNothing);
      expect(find.textContaining('503'), findsNothing);
      await app.close(tester);
    });

    testWidgets('$locale: a failed deposit shows its own copy and the id', (
      tester,
    ) async {
      final app = await pumpApp(
        tester,
        locale: locale,
        home: const PixErrorScreen(
          asset: Asset.depix,
          amountInCents: 5000,
          depositId: 'deposit-1',
        ),
      );
      await app.settle(tester);

      expect(find.text(t.pix_deposit_failed_body), findsOneWidget);
      expect(find.text('deposit-1'), findsOneWidget);
      await app.close(tester);
    });
  }
}
