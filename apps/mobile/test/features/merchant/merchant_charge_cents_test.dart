import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/merchant/domain/entities/cart_item_entity.dart';
import 'package:mooze_mobile/features/merchant/domain/entities/product_entity.dart';
import 'package:mooze_mobile/features/merchant/domain/repositories/merchant_mode_repository.dart';
import 'package:mooze_mobile/features/merchant/presentation/controllers/controllers.dart';
import 'package:mooze_mobile/features/merchant/presentation/screens/merchant_charge_screen.dart';
import 'package:mooze_mobile/features/merchant/presentation/screens/merchant_mode_screen.dart';
import 'package:mooze_mobile/features/merchant/presentation/widgets/merchant_flow_scaffold.dart';
import 'package:mooze_mobile/features/pix/receive_pix/domain/entities/pix_deposit.dart';
import 'package:mooze_mobile/features/pix/receive_pix/domain/entities/pix_deposit_failure.dart';
import 'package:mooze_mobile/features/pix/receive_pix/domain/repositories/pix_repository.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/controllers/pix_deposit_controller.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/providers/asset_quote_provider.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/providers/deposit_amount_provider.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/providers/fee_rate_provider.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/providers/pix_deposit_controller_provider.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/providers/referral_provider.dart';
import 'package:mooze_mobile/features/pix/shared/cpf/pix_cpf_config.dart';
import 'package:mooze_mobile/features/pix/shared/access/pix_access_gate.dart';
import 'package:mooze_mobile/features/pix/shared/data/services/pix_onboarding_service.dart';
import 'package:mooze_mobile/features/pix/shared/di/providers/pix_onboarding_service_provider.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/security/device_integrity.dart';
import 'package:mooze_mobile/shared/user/providers/levels_provider.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:mooze_mobile/shared/utils/result.dart';
import 'package:mooze_mobile/themes/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../shared/fake_core_sync_helpers.dart';
import '../../support/device_check_fakes.dart';
import '../../support/pix_fee_fakes.dart';

/// Creates deposits that succeed, or fail with [failure], and keeps the
/// cents each one asked for.
class _FakePixRepository extends Fake implements PixRepository {
  _FakePixRepository({this.failure});

  final PixDepositFailure? failure;
  final requests = <int>[];

  @override
  TaskEither<PixDepositFailure, PixDeposit> newDeposit(
    int amountInCents, {
    String? address,
    Asset asset = Asset.depix,
    String? taxIdNumber,
  }) {
    requests.add(amountInCents);
    final failure = this.failure;
    if (failure != null) return TaskEither.left(failure);
    return TaskEither.right(
      PixDeposit(
        depositId: 'deposit-1',
        pixKey: 'sample-pix-code-for-the-merchant-test',
        asset: asset,
        amountInCents: amountInCents,
        network: 'liquid',
        status: DepositStatus.pending,
        createdAt: DateTime(2026, 11, 23),
      ),
    );
  }
}

/// The merchant has seen the first-time sheet.
class _SeenOnboarding extends Fake implements PixOnboardingService {
  @override
  Future<bool> hasSeenMerchantFirstTimeDialog() async => true;
}

class _MerchantMode implements MerchantModeRepository {
  @override
  Future<Result<bool>> isMerchantModeActive() async => Success(true);

  @override
  Future<Result<void>> setMerchantModeActive(
    bool active, {
    String origin = '/home',
  }) async => Success(null);

  @override
  Future<Result<String>> getMerchantModeOrigin() async => Success('/home');

  @override
  Future<Result<void>> clearMerchantMode() async => Success(null);
}

class _NoProducts extends ProductController {
  @override
  Future<List<ProductEntity>> build() async => const [];
}

/// A Silver account that receives from R$ 20,00 to R$ 3.000,00 per Pix.
const _levels = UserLevelsData(
  spendingLevel: 1,
  levelProgress: 0,
  allowedSpending: 3000,
  dailySpending: 0,
  currentLevelMinLimit: 0,
  currentLevelMaxLimit: 3000,
  absoluteMinLimit: 20,
  absoluteMaxLimit: 3000,
  remainingLimit: 5000,
);

// 20.06 * 100 is 2005.999… as a double: the old charge truncated it to
// 2005 cents, one cent less than the sale shown.
void main() {
  useCoreSyncHelpers();

  final t = lookupAppLocalizations(const Locale('pt'));
  const step = Duration(milliseconds: 16);

  Future<void> advance(WidgetTester tester, Duration time) async {
    for (var elapsed = Duration.zero; elapsed < time; elapsed += step) {
      await tester.pump(step);
    }
  }

  /// Opens [home] with Merchant Mode, the Pix charge and the payment route,
  /// on a device whose check is [device] (a debug build, clean, unless a
  /// test says otherwise).
  Future<ProviderContainer> open(
    WidgetTester tester,
    Widget home, {
    required _FakePixRepository repository,
    DeviceIntegrityCheck? device,
  }) async {
    tester.view.physicalSize = const Size(600, 1000) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'merchant_tutorial_shown': true});
    final preferences = await SharedPreferences.getInstance();
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => home),
        GoRoute(
          path: '/pix/payment/:id',
          builder: (_, state) =>
              Scaffold(body: Text('payment ${state.pathParameters['id']}')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          levelsProvider.overrideWith((ref) async => _levels),
          pixOnboardingServiceProvider.overrideWithValue(_SeenOnboarding()),
          assetQuoteProvider.overrideWith((ref, asset) async => right(some(5))),
          pixFeeProvider.overrideWith(
            (ref, amount) async => fakePixFee(amountInCents: amount),
          ),
          discountedFeesDepositProvider.overrideWith(
            (ref, amount) async => amount / 100,
          ),
          hasReferralProvider.overrideWith((ref) async => false),
          pixCpfRequiredProvider.overrideWithValue(false),
          pixDepositControllerProvider.overrideWith(
            (ref) async => PixDepositController(repository),
          ),
          merchantModeRepositoryProvider.overrideWithValue(_MerchantMode()),
          productControllerProvider.overrideWith(_NoProducts.new),
          if (device != null) deviceCheckOverride(device),
        ],
        child: MaterialApp.router(
          locale: const Locale('pt'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) =>
              Theme(data: AppTheme.darkTheme(context), child: child!),
          routerConfig: router,
        ),
      ),
    );
    await advance(tester, const Duration(seconds: 1));
    return ProviderScope.containerOf(tester.element(find.byWidget(home)));
  }

  /// From the charge screen, charges the sale with a Pix QR Code.
  Future<void> chargeWithQrCode(WidgetTester tester) async {
    await tester.tap(find.text(t.common_continue));
    await advance(tester, const Duration(seconds: 1));
    await tester.tap(find.text('QR Code Pix'));
    await advance(tester, const Duration(seconds: 4));
  }

  testWidgets('a sale of R\$ 20,06 charges a QR Code of 2006 cents', (
    tester,
  ) async {
    final repository = _FakePixRepository();
    final container = await open(
      tester,
      const MerchantChargeScreen(
        amountInCents: 2006,
        items: [
          CartItemEntity(
            productId: 1,
            name: 'Valor avulso',
            price: 20.06,
            quantity: 1,
          ),
        ],
      ),
      repository: repository,
    );
    // The fees and the review read the sale amount.
    expect(container.read(depositAmountProvider), 2006);

    await chargeWithQrCode(tester);
    expect(repository.requests, [2006]);
    expect(find.text('payment deposit-1'), findsOneWidget);
  });

  testWidgets('a QR Code request that timed out after it left tells that '
      'the charge may exist and is never sent again', (tester) async {
    final repository = _FakePixRepository(
      failure: const PixDepositFailure(PixDepositErrorCode.outcomeUnknown),
    );
    await open(
      tester,
      const MerchantChargeScreen(amountInCents: 2006, items: []),
      repository: repository,
    );

    await chargeWithQrCode(tester);
    expect(find.text(t.pix_deposit_unknown_title), findsOneWidget);
    expect(find.text(t.pix_deposit_unknown_body), findsOneWidget);
    expect(find.text('payment deposit-1'), findsNothing);
    await advance(tester, const Duration(seconds: 40));
    await tester.tap(find.text(t.common_understood));
    await advance(tester, const Duration(seconds: 1));
    expect(find.text(t.pix_deposit_unknown_title), findsNothing);
    expect(repository.requests, [2006]);
  });

  testWidgets('R\$ 20,06 typed on the keypad is charged as 2006 cents', (
    tester,
  ) async {
    final repository = _FakePixRepository();
    await open(tester, const MerchantModeScreen(), repository: repository);

    for (final key in ['2', '0', '0', '6']) {
      await tester.tap(find.text(key).last);
      await tester.pump();
    }
    expect(find.text('20,06'), findsWidgets);
    await tester.tap(find.text(t.merchant_finalize_sale_button));
    await advance(tester, const Duration(seconds: 1));

    final charge = tester.widget<MerchantChargeScreen>(
      find.byType(MerchantChargeScreen),
    );
    expect(charge.amountInCents, 2006);
    await chargeWithQrCode(tester);
    expect(repository.requests, [2006]);
  });

  testWidgets('a cart of two items at R\$ 10,03 is charged as 2006 cents', (
    tester,
  ) async {
    final repository = _FakePixRepository();
    final container = await open(
      tester,
      const MerchantModeScreen(),
      repository: repository,
    );
    final cart = container.read(cartControllerProvider.notifier);
    cart.updateQuantity(7, 'Pastel', 10.03, true);
    cart.updateQuantity(7, 'Pastel', 10.03, true);
    await advance(tester, const Duration(seconds: 1));

    await tester.tap(find.text(t.merchant_finalize_sale_button));
    await advance(tester, const Duration(seconds: 1));
    final charge = tester.widget<MerchantChargeScreen>(
      find.byType(MerchantChargeScreen),
    );
    expect(charge.amountInCents, 2006);
    await chargeWithQrCode(tester);
    expect(repository.requests, [2006]);
  });

  // As doubles, 0.08 + 16.13 + 3.79 is 19.999…: the sale of exactly
  // R$ 20,00 was under the minimum, and the button stayed off.
  testWidgets('a cart that sums to R\$ 20,00 reaches the minimum sale', (
    tester,
  ) async {
    final repository = _FakePixRepository();
    final container = await open(
      tester,
      const MerchantModeScreen(),
      repository: repository,
    );
    final cart = container.read(cartControllerProvider.notifier);
    cart.updateQuantity(1, 'Bala', 0.08, true);
    cart.updateQuantity(2, 'Lanche', 16.13, true);
    cart.updateQuantity(3, 'Suco', 3.79, true);
    await advance(tester, const Duration(seconds: 1));
    expect(find.text(t.merchant_min_sale_short), findsNothing);

    await tester.tap(find.text(t.merchant_finalize_sale_button));
    await advance(tester, const Duration(seconds: 1));
    final charge = tester.widget<MerchantChargeScreen>(
      find.byType(MerchantChargeScreen),
    );
    expect(charge.amountInCents, 2000);
    await chargeWithQrCode(tester);
    expect(repository.requests, [2000]);
  });

  testWidgets('R\$ 19,99 on the keypad is under the minimum sale', (
    tester,
  ) async {
    final repository = _FakePixRepository();
    await open(tester, const MerchantModeScreen(), repository: repository);

    for (final key in ['1', '9', '9', '9']) {
      await tester.tap(find.text(key).last);
      await tester.pump();
    }
    await advance(tester, const Duration(seconds: 1));
    expect(find.text(t.merchant_min_sale_short), findsOneWidget);
    await tester.tap(find.text(t.merchant_finalize_sale_button));
    await advance(tester, const Duration(seconds: 1));
    expect(find.byType(MerchantChargeScreen), findsNothing);
  });

  group('on a device where Pix is closed', () {
    for (final device in closedDevices) {
      testWidgets('a device flagged as $device sees why at the end of the '
          'sale, and no charge leaves', (tester) async {
        final repository = _FakePixRepository();
        await open(
          tester,
          const MerchantModeScreen(),
          repository: repository,
          device: device.check(),
        );
        for (final key in ['2', '0', '0', '6']) {
          await tester.tap(find.text(key).last);
          await tester.pump();
        }

        await tester.tap(find.text(t.merchant_finalize_sale_button));
        await advance(tester, const Duration(seconds: 1));

        expect(find.byType(PixUnavailableSheet), findsOneWidget);
        expect(find.text(t.pix_unavailable_title), findsOneWidget);
        expect(find.text(device.reason(t)), findsOneWidget);
        expect(find.byType(MerchantChargeScreen), findsNothing);
        expect(repository.requests, isEmpty);

        await tester.tap(find.text(t.common_understood));
        await advance(tester, const Duration(seconds: 1));

        // The sale stays, as typed.
        expect(find.byType(PixUnavailableSheet), findsNothing);
        expect(find.byType(MerchantModeScreen), findsOneWidget);
        expect(find.text('20,06'), findsWidgets);
        expect(repository.requests, isEmpty);
      }, variant: TargetPlatformVariant.only(device.platform));
    }

    testWidgets('a clean device opens the charge', (tester) async {
      final repository = _FakePixRepository();
      await open(
        tester,
        const MerchantModeScreen(),
        repository: repository,
        device: fakeDeviceCheck(),
      );
      for (final key in ['2', '0', '0', '6']) {
        await tester.tap(find.text(key).last);
        await tester.pump();
      }

      await tester.tap(find.text(t.merchant_finalize_sale_button));
      await advance(tester, const Duration(seconds: 1));

      expect(find.byType(PixUnavailableSheet), findsNothing);
      expect(find.byType(MerchantChargeScreen), findsOneWidget);
      await chargeWithQrCode(tester);
      expect(repository.requests, [2006]);
    });

    testWidgets('a debug build opens the charge on a rooted device', (
      tester,
    ) async {
      final repository = _FakePixRepository();
      await open(
        tester,
        const MerchantModeScreen(),
        repository: repository,
        device: fakeDeviceCheck(rooted: true, releaseMode: false),
      );
      for (final key in ['2', '0', '0', '6']) {
        await tester.tap(find.text(key).last);
        await tester.pump();
      }

      await tester.tap(find.text(t.merchant_finalize_sale_button));
      await advance(tester, const Duration(seconds: 1));

      expect(find.byType(PixUnavailableSheet), findsNothing);
      expect(find.byType(MerchantChargeScreen), findsOneWidget);
    });
  });

  test('the sale is the sum of its lines in cents', () {
    CartItemEntity line(double price, int quantity) => CartItemEntity(
      productId: 1,
      name: 'x',
      price: price,
      quantity: quantity,
    );
    expect(merchantSaleCents([line(20.06, 1)]), 2006);
    expect(merchantSaleCents([line(10.03, 2)]), 2006);
    expect(merchantSaleCents([line(0.29, 3), line(64.35, 1)]), 6522);
    expect(merchantSaleCents(const []), 0);
  });

  test('the keypad text is read as the cents typed', () {
    expect(merchantTypedCents('20.06'), 2006);
    expect(merchantTypedCents('0.29'), 29);
    expect(merchantTypedCents('9999.99'), 999999);
    expect(merchantTypedCents('0.00'), 0);
    expect(merchantTypedCents(''), 0);
    // Every value the keypad can show.
    for (var cents = 0; cents <= 999999; cents++) {
      final text = (cents / 100).toStringAsFixed(2);
      if (merchantTypedCents(text) != cents) fail('"$text" is not $cents');
    }
  });
}
