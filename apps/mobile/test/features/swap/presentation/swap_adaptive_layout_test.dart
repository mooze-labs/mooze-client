import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/outgoing_operation.dart';
import 'package:mooze_mobile/features/swap/data/services/swap_onboarding_service.dart';
import 'package:mooze_mobile/features/swap/di/providers/peg_providers.dart';
import 'package:mooze_mobile/features/swap/di/providers/swap_repository_provider.dart';
import 'package:mooze_mobile/features/swap/presentation/screens/swap_screen.dart';
import 'package:mooze_mobile/features/swap/presentation/widgets/swap_tour.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/balance_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/bitcoin_fee_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/fiat_price_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/outgoing_operations_provider.dart';
import 'package:mooze_mobile/infra/core/core_operations_repository.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/guided_tour/guided_tour.dart';
import 'package:mooze_mobile/shared/layout/adaptive_layout.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:mooze_mobile/shared/widgets/buttons/primary_button.dart';
import 'package:mooze_mobile/themes/app_text_styles.dart';
import 'package:mooze_mobile/themes/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../shared/fake_core_sync_helpers.dart';
import '../../../support/fake_peg_orchestrator.dart';
import '../../../support/fake_swap_repository.dart';
import 'fixed_fee_provider.dart';

/// The core journal, empty: nothing blocks a swap.
class _NoOperations implements OperationsRepository {
  @override
  Future<List<OutgoingOperation>> list() async => const [];

  @override
  Future<List<OutgoingOperation>> check(ChainId wallet) async => const [];

  @override
  Future<OutgoingOperation> rebroadcast(String localId) =>
      throw UnimplementedError();

  @override
  Future<int> unreadableCount() async => 0;
}

/// The swap form takes the width of a phone, and keeps the width of a form
/// on a tablet, centred, instead of stretching across it.
void main() {
  useCoreSyncHelpers();

  Future<void> open(
    WidgetTester tester,
    Size size, {
    bool offline = false,
  }) async {
    SharedPreferences.setMockInitialValues({
      SwapOnboardingService.btcLbtcSwapWarningKey: true,
      GuidedTourSeen.prefsKeyOf(SwapTour.id): true,
    });
    final prefs = await SharedPreferences.getInstance();
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          swapRepositoryProvider.overrideWith(
            (ref) async => FakeSwapRepository([
              market(
                base: Asset.lbtc.id,
                quote: Asset.depix.id,
                feeAsset: 'Base',
              ),
            ]),
          ),
          pegOrchestratorProvider.overrideWithValue(FakePegOrchestrator()),
          pegLimitsProvider.overrideWith((ref) async => testPegLimits),
          bitcoinFeeServiceProvider.overrideWithValue(
            FixedFeeProvider().service,
          ),
          balanceProvider.overrideWith(
            (ref, asset) async => Right(BigInt.from(1000000000)),
          ),
          fiatPriceProvider.overrideWith((ref, asset) async => const Right(1)),
          isUsingCacheProvider.overrideWithValue(offline),
          operationsRepositoryProvider.overrideWithValue(_NoOperations()),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('pt'),
          builder: (context, child) =>
              Theme(data: AppTheme.darkTheme(context), child: child!),
          home: const SwapScreen(),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Rect swapButton(WidgetTester tester) =>
      tester.getRect(find.byType(PrimaryButton).first);

  testWidgets('on a phone the form takes the width between the margins', (
    tester,
  ) async {
    // The test font is wider than the app's: a large phone keeps it whole.
    await open(tester, const Size(580, 1200));

    final button = swapButton(tester);
    expect(button.left, AdaptiveLayout.phoneGutter);
    expect(button.right, 580 - AdaptiveLayout.phoneGutter);
  });

  testWidgets('on a tablet the form keeps the width of a form, centred', (
    tester,
  ) async {
    await open(tester, const Size(1376, 1032));

    final button = swapButton(tester);
    expect(button.width, AdaptiveLayout.formWidth);
    expect(button.center.dx, 688);
  });

  group('with the font of the app', () {
    setUpAll(() async {
      final loader = FontLoader(AppTextStyles.fontFamily);
      for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
        loader.addFont(
          rootBundle.load(
            'assets/fonts/geist-font/Geist/ttf/Geist-$weight.ttf',
          ),
        );
      }
      await loader.load();
    });

    testWidgets('the bar of the smallest phone holds the title and every '
        'action, offline too', (tester) async {
      final t = lookupAppLocalizations(const Locale('pt'));
      await open(tester, const Size(320, 1200), offline: true);

      final bar = tester.getRect(find.byType(AppBar));
      final title = find.descendant(
        of: find.byType(AppBar),
        matching: find.text(t.swap_title),
      );
      expect(
        tester.renderObject<RenderParagraph>(title).didExceedMaxLines,
        isFalse,
      );
      expect(find.text('Offline'), findsOneWidget);
      for (final tooltip in [
        t.company_info_tooltip,
        t.guided_tour_show_again,
      ]) {
        final button = tester.getRect(find.byTooltip(tooltip));
        expect(button.right, lessThanOrEqualTo(bar.right), reason: tooltip);
        expect(
          button.left,
          greaterThan(tester.getRect(title).right),
          reason: tooltip,
        );
      }
    });
  });
}
