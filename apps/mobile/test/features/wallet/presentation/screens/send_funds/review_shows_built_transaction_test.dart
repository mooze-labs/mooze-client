import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/wallet/domain/entities.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/partially_signed_transaction.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/address_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/bitcoin_price_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/partially_signed_transaction_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/prepared_psbt_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/send_funds/review_onchain_transaction_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/send_funds/review_transaction_screen.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/prices/providers/currency_controller_provider.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:mooze_mobile/themes/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _built = 'bc1qbuilt0destination0of0the0prepared0transaction';
const _typed = 'bc1qtyped0address0still0in0the0live0form0state00';
const _lqBuilt = 'lq1qqbuilt0destination0of0the0prepared0liquid0transaction';

/// Whether some text on screen contains [fragment].
bool shows(String fragment) =>
    find.textContaining(fragment, findRichText: true).evaluate().isNotEmpty;

void main() {
  final t = lookupAppLocalizations(const Locale('pt'));
  late ProviderContainer container;

  /// Live form state that disagrees with the built transaction: a much
  /// larger amount, another address, another asset, and MAX on.
  void staleForm(ProviderContainer c) {
    c.read(amountStateProvider.notifier).state = 5000000;
    c.read(addressStateProvider.notifier).state = _typed;
    c.read(selectedAssetProvider.notifier).state = Asset.usdt;
    c.read(maxSendRequestedProvider.notifier).state = true;
  }

  Future<void> pump(
    WidgetTester tester,
    Widget screen, {
    List<Override> overrides = const [],
    void Function(ProviderContainer)? setUp,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    container = ProviderContainer(
      overrides: [
        bitcoinPriceProvider.overrideWith((ref) async => 500000),
        currencySymbolProvider.overrideWithValue(r'R$'),
        sharedPreferencesProvider.overrideWithValue(prefs),
        ...overrides,
      ],
    );
    setUp?.call(container);
    staleForm(container);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          locale: const Locale('pt'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) =>
              Theme(data: AppTheme.darkTheme(context), child: child!),
          routerConfig: GoRouter(
            routes: [GoRoute(path: '/', builder: (_, _) => screen)],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  /// Unmounts the screen and disposes its providers, which own the price
  /// refresh timers.
  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await tester.pump(const Duration(minutes: 10));
  }

  group('on-chain review', () {
    testWidgets('shows the built amount, address and asset, not the form', (
      tester,
    ) async {
      await pump(
        tester,
        const ReviewOnchainTransactionScreen(),
        setUp: (c) => c.read(preparedPsbtProvider.notifier).state =
            PreparedOnchainBitcoinTransaction(
              destination: _built,
              amount: BigInt.from(100000),
              networkFees: BigInt.from(150),
              drain: false,
            ),
      );

      expect(shows('100.000'), isTrue);
      expect(shows('5.000.000'), isFalse);
      expect(shows('bc1qbuilt0'), isTrue);
      expect(shows('bc1qtyped0'), isFalse);
      expect(shows('USDt'), isFalse);
      expect(find.text(t.wallet_send_all_info), findsNothing);
      await finish(tester);
    });

    testWidgets('a built drain shows what the recipient gets, with the '
        'send-all notice', (tester) async {
      await pump(
        tester,
        const ReviewOnchainTransactionScreen(),
        setUp: (c) => c.read(preparedPsbtProvider.notifier).state =
            PreparedOnchainBitcoinTransaction(
              destination: _built,
              amount: BigInt.from(79600),
              networkFees: BigInt.from(400),
              drain: true,
            ),
      );

      expect(shows('79.600'), isTrue);
      expect(find.text(t.wallet_send_all_info), findsOneWidget);
      await finish(tester);
    });

    testWidgets('a built non-drain never shows the send-all notice, even '
        'with MAX still on', (tester) async {
      await pump(
        tester,
        const ReviewOnchainTransactionScreen(),
        setUp: (c) => c.read(preparedPsbtProvider.notifier).state =
            PreparedOnchainBitcoinTransaction(
              destination: _typed,
              amount: BigInt.from(100000),
              networkFees: BigInt.from(150),
              drain: false,
            ),
      );

      expect(find.text(t.wallet_send_all_info), findsNothing);
      await finish(tester);
    });
  });

  group('Liquid review', () {
    Override built(PartiallySignedTransaction psbt) =>
        psbtProvider.overrideWith((ref) async => Right(psbt));

    testWidgets('a built non-drain shows its own amount and no send-all '
        'notice while MAX is still on', (tester) async {
      await pump(
        tester,
        const ReviewTransactionScreen(),
        overrides: [
          built(
            PreparedLayer2BitcoinTransaction(
              destination: _lqBuilt,
              amount: BigInt.from(100000),
              networkFees: BigInt.from(26),
              blockchain: Blockchain.liquid,
              drain: false,
            ),
          ),
        ],
      );

      expect(shows('100.000'), isTrue);
      expect(find.text(t.wallet_send_all_title), findsNothing);
      expect(find.text(t.wallet_send_all_info), findsNothing);
      await finish(tester);
    });

    testWidgets('a built drain shows the amount it sends, not a balance '
        'read live', (tester) async {
      await pump(
        tester,
        const ReviewTransactionScreen(),
        overrides: [
          built(
            PreparedLayer2BitcoinTransaction(
              destination: _lqBuilt,
              amount: BigInt.from(99000),
              networkFees: BigInt.from(26),
              blockchain: Blockchain.liquid,
              drain: true,
            ),
          ),
        ],
      );

      expect(shows('99.000'), isTrue);
      expect(find.text(t.wallet_send_calculating_value), findsNothing);
      expect(find.text(t.wallet_send_all_title), findsOneWidget);
      await finish(tester);
    });
  });
}
