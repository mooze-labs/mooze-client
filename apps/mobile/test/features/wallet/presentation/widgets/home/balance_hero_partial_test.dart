import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/balance_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/visibility_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/wallet_display_mode_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/wallet_total_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/balance_hero.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/prices/models/price_service_config.dart';
import 'package:mooze_mobile/shared/prices/providers/currency_controller_provider.dart';
import 'package:mooze_mobile/themes/app_extra_colors.dart';

import '../../../../../support/fake_prices.dart';

/// Currency without storage access.
class _FakeCurrency extends StateNotifier<Currency>
    implements CurrencyNotifier {
  _FakeCurrency() : super(Currency.brl);

  @override
  String get icon => 'R\$';

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// Balance visibility without storage access. True hides the balance.
class _FakeVisibility extends StateNotifier<bool>
    implements VisibilityNotifier {
  _FakeVisibility(super.hidden);

  @override
  void toggle() => state = !state;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

final BigInt oneBtc = BigInt.from(100000000);
final BigInt thousandUsdt = BigInt.from(1000) * oneBtc;

/// The connected hero of a wallet that holds [balances] while the price
/// store holds [prices].
Future<void> pumpHero(
  WidgetTester tester, {
  required Map<Asset, BigInt> balances,
  required Map<Asset, double> prices,
  WalletDisplayMode mode = WalletDisplayMode.fiat,
  bool hidden = false,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        allBalancesProvider.overrideWith((ref) async => balances),
        seededPrices(prices),
        currencyControllerProvider.overrideWith((ref) => _FakeCurrency()),
        isVisibleProvider.overrideWith((ref) => _FakeVisibility(hidden)),
        walletDisplayModeProvider.overrideWith((ref) => mode),
        // The change chip reads price histories from the network.
        totalWalletVariationProvider.overrideWithValue(
          AsyncValue.data(right(0.0)),
        ),
      ],
      child: MaterialApp.router(
        locale: const Locale('pt'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark().copyWith(
          extensions: const [AppExtraColors.dark],
        ),
        routerConfig: GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (context, state) => const Scaffold(
                body: Padding(
                  padding: EdgeInsets.all(20),
                  child: BalanceHero(),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  // The balances load.
  await tester.pump();
  await tester.pump();
}

void main() {
  testWidgets('without the USDt price, the fiat total is the BTC alone, '
      'marked and explained', (tester) async {
    await pumpHero(
      tester,
      balances: {Asset.btc: oneBtc, Asset.usdt: thousandUsdt},
      prices: {Asset.btc: 500000},
    );

    expect(find.text(approximateMark), findsOneWidget);
    expect(find.text('500.000,00'), findsOneWidget);
    expect(find.text('Sem USDt: preço indisponível'), findsOneWidget);
  });

  testWidgets('without the BTC price, the BTC total still shows the BTC, '
      'not zero', (tester) async {
    await pumpHero(
      tester,
      balances: {Asset.btc: oneBtc, Asset.usdt: thousandUsdt},
      prices: {Asset.usdt: 5},
      mode: WalletDisplayMode.bitcoin,
    );

    expect(find.text('1.00000000'), findsOneWidget);
    expect(find.text('0.00000000'), findsNothing);
    expect(find.text(approximateMark), findsOneWidget);
    expect(find.text('Sem USDt: preço indisponível'), findsOneWidget);
  });

  testWidgets('without the BTC price, the sats total still shows the BTC '
      'and names the rest', (tester) async {
    await pumpHero(
      tester,
      balances: {Asset.btc: oneBtc, Asset.usdt: thousandUsdt},
      prices: {Asset.usdt: 5},
      mode: WalletDisplayMode.satoshis,
    );

    expect(find.text('100.000.000'), findsOneWidget);
    expect(find.text(approximateMark), findsOneWidget);
    expect(find.text('Sem USDt: preço indisponível'), findsOneWidget);
  });

  testWidgets('without the BTC price, the fiat total names BTC instead of '
      'showing zero', (tester) async {
    await pumpHero(tester, balances: {Asset.btc: oneBtc}, prices: {});

    expect(find.text(unavailableDigits), findsOneWidget);
    expect(find.text('0,00'), findsNothing);
    expect(find.text('Sem BTC: preço indisponível'), findsOneWidget);
  });

  testWidgets('a wallet of BTC alone has an exact BTC total with no price', (
    tester,
  ) async {
    await pumpHero(
      tester,
      balances: {Asset.btc: oneBtc},
      prices: {},
      mode: WalletDisplayMode.satoshis,
    );

    expect(find.text('100.000.000'), findsOneWidget);
    expect(find.text(approximateMark), findsNothing);
    expect(find.textContaining('indisponível'), findsNothing);
  });

  testWidgets('with every price, the total is exact', (tester) async {
    await pumpHero(
      tester,
      balances: {Asset.btc: oneBtc, Asset.usdt: thousandUsdt},
      prices: {Asset.btc: 500000, Asset.usdt: 5},
    );

    expect(find.text('505.000,00'), findsOneWidget);
    expect(find.text(approximateMark), findsNothing);
    expect(find.textContaining('indisponível'), findsNothing);
  });

  testWidgets('the eye hides the figure, the mark and the note, and shows '
      'them again', (tester) async {
    await pumpHero(
      tester,
      balances: {Asset.btc: oneBtc, Asset.usdt: thousandUsdt},
      prices: {Asset.btc: 500000},
    );

    await tester.tap(find.byTooltip('Ocultar saldo'));
    await tester.pumpAndSettle();
    expect(find.text(balanceMask), findsOneWidget);
    expect(find.text('500.000,00'), findsNothing);
    expect(find.text(approximateMark), findsNothing);
    expect(find.textContaining('USDt'), findsNothing);

    await tester.tap(find.byTooltip('Mostrar saldo'));
    await tester.pumpAndSettle();
    expect(find.text('500.000,00'), findsOneWidget);
    expect(find.text(approximateMark), findsOneWidget);
    expect(find.text('Sem USDt: preço indisponível'), findsOneWidget);
  });
}
