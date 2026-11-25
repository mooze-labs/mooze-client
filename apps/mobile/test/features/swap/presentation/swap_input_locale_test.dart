import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/outgoing_operation.dart';
import 'package:mooze_mobile/features/swap/data/models.dart';
import 'package:mooze_mobile/features/swap/data/services/swap_onboarding_service.dart';
import 'package:mooze_mobile/features/swap/di/providers/peg_providers.dart';
import 'package:mooze_mobile/features/swap/di/providers/swap_repository_provider.dart';
import 'package:mooze_mobile/features/swap/presentation/screens/swap_screen.dart';
import 'package:mooze_mobile/features/wallet/domain/errors.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/balance_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/bitcoin_fee_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/fiat_price_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/outgoing_operations_provider.dart';
import 'package:mooze_mobile/infra/core/core_operations_repository.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:mooze_mobile/shared/widgets/buttons/primary_button.dart';
import 'package:mooze_mobile/themes/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../shared/fake_core_sync_helpers.dart';
import '../../../support/fake_peg_orchestrator.dart';
import '../../../support/paste.dart';
import '../../../support/fake_swap_repository.dart';
import 'fixed_fee_provider.dart';

final _depix = Asset.depix.id;
final _usdt = Asset.usdt.id;
final _lbtc = Asset.lbtc.id;

/// 10.999 of a stablecoin: Max must not show it as 11.
const _balance = 1099900000;

/// The stablecoin amount typed on the swap screen is the amount asked of
/// SideSwap, to the base unit, in the decimal format of the app language,
/// and Max never shows more than the balance. Only APIs older than the fix,
/// so the same tests run on the code before it.
void main() {
  useCoreSyncHelpers();

  late _Swaps swaps;

  setUp(() {
    swaps = _Swaps();
    SharedPreferences.setMockInitialValues({
      SwapOnboardingService.btcLbtcSwapWarningKey: true,
    });
  });

  /// The swap screen, Depix → L-BTC, in [locale], with [balance] base units
  /// of each stablecoin. Wide: the test font draws each glyph as a full
  /// square, and the large amounts would overflow a phone.
  Future<void> open(
    WidgetTester tester, {
    Locale locale = const Locale('pt'),
    int balance = _balance,
    double price = 1.0,
    Future<Either<WalletError, BigInt>> Function(Asset asset)? balanceOf,
  }) async {
    tester.view.physicalSize = const Size(900 * 3, 2868);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          swapRepositoryProvider.overrideWith((ref) async => swaps),
          pegOrchestratorProvider.overrideWithValue(FakePegOrchestrator()),
          pegLimitsProvider.overrideWith((ref) async => testPegLimits),
          bitcoinFeeServiceProvider.overrideWithValue(
            FixedFeeProvider().service,
          ),
          balanceProvider.overrideWith(
            (ref, asset) =>
                balanceOf?.call(asset) ??
                Future.value(
                  Right(
                    BigInt.from(switch (asset) {
                      Asset.depix || Asset.usdt => balance,
                      _ => 0,
                    }),
                  ),
                ),
          ),
          fiatPriceProvider.overrideWith((ref, asset) async => Right(price)),
          isUsingCacheProvider.overrideWithValue(false),
          operationsRepositoryProvider.overrideWithValue(_NoOperations()),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: locale,
          builder: (context, child) =>
              Theme(data: AppTheme.lightTheme(context), child: child!),
          home: const SwapScreen(),
        ),
      ),
    );
    await settle(tester);
  }

  final amountField = find.byType(TextField).first;

  String fieldText(WidgetTester tester) =>
      tester.widget<TextField>(amountField).controller!.text;

  /// Types [keys] one by one at the end of the field, as a keyboard does.
  Future<void> type(WidgetTester tester, String keys) async {
    for (final key in keys.split('')) {
      await tester.enterText(amountField, fieldText(tester) + key);
      await tester.pump();
    }
    await settle(tester);
  }

  /// Replaces the whole field with [text] at once, as a paste does.
  Future<void> paste(WidgetTester tester, String text) async {
    await tester.enterText(amountField, text);
    await settle(tester);
  }

  Future<void> tapMax(WidgetTester tester) async {
    await tester.tap(find.text('MAX'));
    await settle(tester);
  }

  /// SideSwap prices [units] of Depix for L-BTC.
  Future<void> quote(WidgetTester tester, int units) async {
    swaps.quotes.add(
      quoteOf(
        id: 1,
        base: _lbtc,
        quote: _depix,
        requested: units,
        baseAmount: 1002282,
        quoteAmount: units,
      ),
    );
    await settle(tester);
  }

  bool swapEnabled(WidgetTester tester) => tester
      .widget<PrimaryButton>(
        find.ancestor(
          of: find.text('Swap'),
          matching: find.byType(PrimaryButton),
        ),
      )
      .isEnabled;

  group('in pt-BR', () {
    const cases = [
      // typed, base units asked
      ('10,50', 1050000000),
      ('64,35', 6435000000),
      ('0,29', 29000000),
      ('1,15', 115000000),
    ];
    for (final (typed, units) in cases) {
      testWidgets('$typed Depix asks a quote of exactly $units base units', (
        tester,
      ) async {
        await open(tester);
        await type(tester, typed);

        expect(fieldText(tester), typed);
        expect(swaps.asked.last, BigInt.from(units));
      });
    }

    testWidgets('a dot typed is the decimal key too, and the field shows the '
        'comma', (tester) async {
      await open(tester);
      await type(tester, '10.50');

      expect(fieldText(tester), '10,50');
      expect(swaps.asked.last, BigInt.from(1050000000));
    });

    testWidgets('1.000 shows as 1,000 and asks one Depix, as the field '
        'reads', (tester) async {
      await open(tester);
      await type(tester, '1.000');

      // Never "1.000" on screen, which pt-BR reads as a thousand, while one
      // is asked.
      expect(fieldText(tester), '1,000');
      expect(swaps.asked.last, BigInt.from(100000000));
    });

    // Whether the field takes a paste grouped by thousands or keeps what it
    // had, the amount asked is the one it shows, read the pt-BR way: never
    // zero for `1.000,50`, never one for `1.000` on screen.
    for (final pasted in ['1.000,50', '1.000']) {
      testWidgets('a pasted $pasted asks the amount the field shows', (
        tester,
      ) async {
        await open(tester);
        await type(tester, '5');
        expect(swaps.asked, [BigInt.from(500000000)]);

        await paste(tester, pasted);

        expect(
          swaps.asked.last,
          MoneyParser.parseUnits(
            fieldText(tester),
            decimals: 8,
            locale: MoneyLocale.ptBr,
          ),
        );
      });
    }

    testWidgets('an amount past the precision of a double asks its exact '
        'base units', (tester) async {
      await open(tester);
      await type(tester, '99999999,99999999');

      expect(swaps.asked.last, BigInt.parse('9999999999999999'));
    });

    testWidgets('a ninth decimal is refused', (tester) async {
      await open(tester);
      await type(tester, '0,12345678');
      await type(tester, '9');

      expect(fieldText(tester), '0,12345678');
      expect(swaps.asked.last, BigInt.from(12345678));
    });

    testWidgets('10, is no amount yet: Swap goes off until the amount is '
        'whole', (tester) async {
      await open(tester);
      await type(tester, '10');
      await quote(tester, 1000000000);
      expect(swapEnabled(tester), isTrue);

      await type(tester, ',');

      expect(fieldText(tester), '10,');
      expect(swapEnabled(tester), isFalse);
      expect(swaps.asked, [BigInt.from(1000000000)]);

      await type(tester, '5');

      expect(fieldText(tester), '10,5');
      expect(swaps.asked.last, BigInt.from(1050000000));
    });

    testWidgets(',5 is no amount yet: no quote is asked', (tester) async {
      await open(tester);
      await type(tester, ',5');

      expect(fieldText(tester), ',5');
      expect(swaps.asked, isEmpty);
    });

    testWidgets('Max on 10.999 Depix shows 10,99 and asks the exact '
        'balance', (tester) async {
      await open(tester);
      await tapMax(tester);

      expect(fieldText(tester), '10,99');
      expect(swaps.asked.last, BigInt.from(_balance));
    });

    testWidgets('Max on a large balance cuts down and never groups the '
        'field', (tester) async {
      // 123 456.78912345 Depix.
      await open(tester, balance: 12345678912345);
      await tapMax(tester);

      expect(fieldText(tester), '123456,78');
      expect(swaps.asked.last, BigInt.from(12345678912345));
    });

    testWidgets('Max takes the balance on screen while the balances refresh: '
        'it does not wait for the sync of the wallets', (tester) async {
      // The first read answers; every later one waits, as a balance read
      // does behind a wallet that is still syncing.
      var reads = 0;
      await open(
        tester,
        balanceOf: (asset) {
          if (asset != Asset.depix || reads++ == 0) {
            return Future.value(
              Right(BigInt.from(asset == Asset.depix ? _balance : 0)),
            );
          }
          return Completer<Either<WalletError, BigInt>>().future;
        },
      );
      ProviderScope.containerOf(
        tester.element(find.byType(SwapScreen)),
      ).invalidate(balanceProvider(Asset.depix));
      await settle(tester);

      await tapMax(tester);

      expect(fieldText(tester), '10,99');
      expect(swaps.asked.last, BigInt.from(_balance));
    });

    testWidgets('back from the fiat mode, the field cuts the amount down', (
      tester,
    ) async {
      await open(tester);
      await tapMax(tester);

      await tester.tap(find.byType(Switch));
      await settle(tester);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
      expect(fieldText(tester), isNot('10,99'));

      await tester.tap(find.byType(Switch));
      await settle(tester);

      expect(fieldText(tester), '10,99');
      expect(swaps.asked.last, BigInt.from(_balance));
    });
  });

  group('a paste is a whole amount', () {
    Future<void> pasteText(WidgetTester tester, String text) async {
      await pasteInto(tester, amountField, text);
      await settle(tester);
    }

    testWidgets('950 Depix pasted asks 950 Depix', (tester) async {
      await open(tester);
      await pasteText(tester, '950');

      expect(fieldText(tester), '950');
      expect(swaps.asked.last, BigInt.from(95000000000));
    });

    testWidgets('950 pasted in reais is R\$950,00, not R\$9,50', (
      tester,
    ) async {
      await open(tester);
      // The switch turns on once the screen holds the price.
      await type(tester, '5');
      await tester.tap(find.byType(Switch));
      await settle(tester);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);

      await pasteText(tester, '950');

      expect(fieldText(tester), r'R$950,00');
      // At R$ 1,00 per Depix.
      expect(swaps.asked.last, BigInt.from(95000000000));
    });

    testWidgets('950 sats pasted asks 950 sats; a paste with decimals is '
        'refused', (tester) async {
      await open(tester);
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == '_SwapDirectionChip',
        ),
      );
      await settle(tester);

      await pasteText(tester, '950');
      expect(fieldText(tester), '950');
      expect(swaps.asked.last, BigInt.from(950));

      await pasteText(tester, '0,5');
      expect(fieldText(tester), '950');
      expect(swaps.asked.last, BigInt.from(950));
    });
  });

  group('the currency or ticker of the field and the spaces of a copied '
      'amount go', () {
    testWidgets('R\$ 1.234,56 in Depix', (tester) async {
      await open(tester);
      await pasteInto(tester, amountField, 'R\$\u00A01.234,56');
      await settle(tester);

      expect(fieldText(tester), '1234,56');
      expect(swaps.asked.last, BigInt.from(123456000000));
    });

    testWidgets('R\$ 1.234,56 in reais', (tester) async {
      await open(tester);
      await type(tester, '5');
      await tester.tap(find.byType(Switch));
      await settle(tester);

      await pasteInto(tester, amountField, 'R\$ 1.234,56');
      await settle(tester);

      expect(fieldText(tester), 'R\$1.234,56');
      expect(swaps.asked.last, BigInt.from(123456000000));
    });

    testWidgets('1.000 sats in L-BTC', (tester) async {
      await open(tester);
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == '_SwapDirectionChip',
        ),
      );
      await settle(tester);

      await pasteInto(tester, amountField, '1.000 sats');
      await settle(tester);

      expect(fieldText(tester), '1.000');
      expect(swaps.asked.last, BigInt.from(1000));
    });
  });

  group('a paste grouped the language way', () {
    const cases = [
      // locale, pasted, field, base units
      (Locale('pt'), '1.000', '1000', 100000000000),
      (Locale('es'), '1.000', '1000', 100000000000),
      (Locale('en'), '1,000', '1000', 100000000000),
      (Locale('pt'), '1.000,50', '1000,50', 100050000000),
      (Locale('en'), '1,000.50', '1000.50', 100050000000),
      // The decimal separator of the language: one.
      (Locale('pt'), '1,000', '1,000', 100000000),
      (Locale('en'), '1.000', '1.000', 100000000),
    ];
    for (final (locale, pasted, shown, units) in cases) {
      testWidgets('in ${locale.languageCode}, $pasted asks $units base '
          'units', (tester) async {
        await open(tester, locale: locale);
        await pasteInto(tester, amountField, pasted);
        await settle(tester);

        expect(fieldText(tester), shown);
        expect(swaps.asked.last, BigInt.from(units));
      });
    }
  });

  group('in reais, the amounts are cents and base units, never doubles', () {
    Future<void> toReais(WidgetTester tester) async {
      await tester.tap(find.byType(Switch));
      await settle(tester);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    }

    Finder balanceRow(String text) => find.descendant(
      of: find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_BalanceRow',
      ),
      matching: find.text(text),
    );

    testWidgets('Max on 10.999 Depix shows R\$10,99, cut down, and asks the '
        'exact balance; the balance and the line above say the same', (
      tester,
    ) async {
      await open(tester);
      // The switch turns on once the screen holds the price.
      await tapMax(tester);
      await toReais(tester);
      expect(fieldText(tester), 'R\$10,99');

      await tapMax(tester);

      expect(fieldText(tester), 'R\$10,99');
      expect(swaps.asked.last, BigInt.from(_balance));
      expect(balanceRow('R\$10,99'), findsOneWidget);
      expect(find.text('≈ 10,99 DEPIX'), findsOneWidget);
    });

    testWidgets('R\$ 10,00 at R\$ 3,00 per Depix asks 333 333 334 base units, '
        'the fewest worth R\$ 10,00, and shows R\$10,00 again after the '
        'asset', (tester) async {
      await open(tester, price: 3.0);
      await type(tester, '5');
      await toReais(tester);

      await tester.enterText(amountField, '10,00');
      await settle(tester);

      expect(fieldText(tester), 'R\$10,00');
      expect(swaps.asked.last, BigInt.from(333333334));

      await tester.tap(find.byType(Switch));
      await settle(tester);
      expect(fieldText(tester), '3,33');
      await toReais(tester);
      expect(fieldText(tester), 'R\$10,00');
      expect(swaps.asked.last, BigInt.from(333333334));
    });
  });

  group('an amount below a cent shows as < 0,01, never 0,00', () {
    /// 0.004 Depix.
    const dust = 400000;

    Finder balanceRow(String text) => find.descendant(
      of: find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_BalanceRow',
      ),
      matching: find.text(text),
    );

    testWidgets('Max on 0.004 Depix shows < 0,01 and asks the exact '
        'balance; the balance says the same, and the line above in reais', (
      tester,
    ) async {
      await open(tester, balance: dust);
      expect(balanceRow('< 0,01 DEPIX'), findsOneWidget);

      await tapMax(tester);

      expect(fieldText(tester), '< 0,01');
      expect(swaps.asked.last, BigInt.from(dust));
      expect(find.text('< R\$0,01'), findsOneWidget);
    });

    testWidgets('a key typed over < 0,01 starts a new amount; backspace '
        'empties the field', (tester) async {
      await open(tester, balance: dust);
      await tapMax(tester);

      await type(tester, '5');
      expect(fieldText(tester), '5');
      expect(swaps.asked.last, BigInt.from(500000000));

      await tapMax(tester);
      final text = fieldText(tester);
      await tester.enterText(amountField, text.substring(0, text.length - 1));
      await settle(tester);
      expect(fieldText(tester), '');
    });

    testWidgets('in reais, Max shows < R\$0,01, and so does the balance', (
      tester,
    ) async {
      await open(tester, balance: dust);
      await tapMax(tester);
      await tester.tap(find.byType(Switch));
      await settle(tester);
      expect(fieldText(tester), '< R\$0,01');

      await tapMax(tester);

      expect(fieldText(tester), '< R\$0,01');
      expect(swaps.asked.last, BigInt.from(dust));
      expect(balanceRow('< R\$0,01'), findsOneWidget);

      await type(tester, '5');
      expect(fieldText(tester), 'R\$0,05');
      expect(swaps.asked.last, BigInt.from(5000000));
    });

    testWidgets('the balance of a stablecoin is cut down, never rounded up: '
        '10.999 Depix is 10,99', (tester) async {
      await open(tester);

      expect(balanceRow('10,99 DEPIX'), findsOneWidget);
    });
  });

  group('in English', () {
    testWidgets('10.50 USDT asks a quote of exactly 1 050 000 000 base '
        'units', (tester) async {
      await open(tester, locale: const Locale('en'));
      await pickUsdt(tester);
      await type(tester, '10.50');

      expect(fieldText(tester), '10.50');
      expect(swaps.asked.last, BigInt.from(1050000000));
    });

    testWidgets('a comma typed is the decimal key too, and the field shows '
        'the dot', (tester) async {
      await open(tester, locale: const Locale('en'));
      await pickUsdt(tester);
      await type(tester, '10,50');

      expect(fieldText(tester), '10.50');
      expect(swaps.asked.last, BigInt.from(1050000000));
    });

    testWidgets('Max on 10.999 USDT shows 10.99 and asks the exact '
        'balance', (tester) async {
      await open(tester, locale: const Locale('en'));
      await pickUsdt(tester);
      await tapMax(tester);

      expect(fieldText(tester), '10.99');
      expect(swaps.asked.last, BigInt.from(_balance));
    });
  });
}

/// Picks USDT as the asset to send, for L-BTC.
Future<void> pickUsdt(WidgetTester tester) async {
  await tester.tap(find.text('Depix').first);
  await settle(tester);
  await tester.tap(find.text('USDT').last);
  await settle(tester);
}

/// Pumps frames for the debounce and the quote. The screen animates without
/// end, so `pumpAndSettle` would not return.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 15; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// SideSwap with the Depix and USDt markets of L-BTC, keeping the amount of
/// every quote asked.
class _Swaps extends FakeSwapRepository {
  _Swaps()
    : super([
        market(base: _lbtc, quote: _depix, feeAsset: 'Base'),
        market(base: _lbtc, quote: _usdt, feeAsset: 'Base'),
      ]);

  final asked = <BigInt>[];

  @override
  Future<Either<String, Stream<QuoteResponse>>> startQuote({
    required String sendAsset,
    required String receiveAsset,
    required BigInt amount,
  }) {
    asked.add(amount);
    return super.startQuote(
      sendAsset: sendAsset,
      receiveAsset: receiveAsset,
      amount: amount,
    );
  }
}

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
