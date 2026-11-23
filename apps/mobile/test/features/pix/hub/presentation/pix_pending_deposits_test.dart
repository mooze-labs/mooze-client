import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/features/pix/hub/domain/entities/pix_hub_failure.dart';
import 'package:mooze_mobile/features/pix/hub/domain/entities/pix_payment_link.dart';
import 'package:mooze_mobile/features/pix/hub/domain/repositories/pix_payment_link_repository.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/providers/pix_hub_providers.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/providers/pix_receive_providers.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/screens/operations/pix_pending_requests_screen.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_hub_formatters.dart';
import 'package:mooze_mobile/features/pix/receive_pix/domain/entities/pix_deposit.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:mooze_mobile/themes/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// No payment link: the screen shows the deposits only.
class _NoLinks implements PixPaymentLinkRepository {
  @override
  TaskEither<PixHubFailure, List<PixPaymentLink>> listLinks() =>
      TaskEither.right(const []);

  @override
  TaskEither<PixHubFailure, Unit> revokeLink(String id) =>
      throw UnimplementedError();

  @override
  TaskEither<PixHubFailure, PixPaymentLink> createFixedAmountLink({
    required int amountInCents,
    required Asset asset,
    required String destinationAddress,
    required bool singleUse,
    required String idempotencyKey,
  }) => throw UnimplementedError();
}

PixDeposit _deposit(String id, DepositStatus status, int cents) => PixDeposit(
  depositId: id,
  pixKey: 'chave',
  asset: Asset.depix,
  amountInCents: cents,
  network: 'liquid',
  status: status,
  createdAt: DateTime(2026, 11, 13, 14, 32),
);

void main() {
  testWidgets('a deposit the server has not confirmed stays in the pending '
      'list, waiting for confirmation', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          pixPaymentLinkRepositoryProvider.overrideWithValue(_NoLinks()),
          pixDepositHistoryProvider.overrideWith(
            (ref) async => Right([
              _deposit('local', DepositStatus.expiredLocal, 1100),
              _deposit('server', DepositStatus.expired, 2200),
              _deposit('new', DepositStatus.pending, 3300),
            ]),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          builder: (context, child) =>
              Theme(data: AppTheme.darkTheme(context), child: child!),
          home: const PixPendingRequestsScreen(),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text(formatBrlCents(1100)), findsOneWidget);
    expect(find.textContaining('Waiting for confirmation'), findsOneWidget);
    expect(find.text(formatBrlCents(3300)), findsOneWidget);
    expect(find.textContaining('Pending Payment'), findsOneWidget);
    // Only the server expires a deposit; that one has ended.
    expect(find.text(formatBrlCents(2200)), findsNothing);
    expect(find.textContaining('Expired'), findsNothing);
  });
}
