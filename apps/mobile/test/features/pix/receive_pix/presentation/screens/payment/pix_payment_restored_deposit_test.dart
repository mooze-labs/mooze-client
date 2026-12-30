import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/pix/receive_pix/domain/entities/pix_deposit.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/screens/payment/pix_payment_screen.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/screens/payment/providers/pix_deposit_provider.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/screens/pix_deposit_detail_screen.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/themes/app_theme.dart';

/// A deposit that came back after a reinstall: the backend does not give
/// its code.
final _restored = PixDeposit(
  depositId: 'deposit-1',
  pixKey: '',
  asset: Asset.depix,
  amountInCents: 5000,
  network: 'liquid',
  status: DepositStatus.pending,
  createdAt: DateTime.now(),
);

void main() {
  testWidgets('a restored deposit opens its details, not a charge with an '
      'empty QR Code', (tester) async {
    final router = GoRouter(
      initialLocation: '/pix/payment/deposit-1',
      routes: [
        GoRoute(
          path: '/pix/payment/:transaction_id',
          builder: (_, _) => const PixPaymentScreen(),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          depositDataProvider.overrideWith((ref, id) async => right(_restored)),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          locale: const Locale('pt'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) =>
              Theme(data: AppTheme.darkTheme(context), child: child!),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.byType(PixDepositDetailScreen), findsOneWidget);
    expect(find.byType(ValidPixPaymentScreen), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
