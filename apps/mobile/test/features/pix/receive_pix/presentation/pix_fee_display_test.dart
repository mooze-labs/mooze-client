import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart' show PixFeeDto;
import 'package:mooze_mobile/features/pix/receive_pix/domain/entities/pix_deposit.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/providers/asset_quote_provider.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/providers/deposit_amount_provider.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/providers/deposit_validation_provider.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/providers/referral_provider.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/screens/payment/widgets/payment_details_display.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/widgets/pix_fee_info_card.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/widgets/transaction_details_widget.dart';
import 'package:mooze_mobile/infra/core/core_sync_helpers.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/themes/app_theme.dart';

import '../../../../shared/fake_core_sync_helpers.dart';
import '../../../../support/pix_fee_fakes.dart';

/// The fees of mooze-core around R$ 55,00, as `deposit_fees_cents` gives
/// them (see its tests): fixed up to and at R$ 55,00, 3,5% from R$ 55,01,
/// 2,975% with a referral.
PixFeeDto _coreFees(int amountInCents, bool hasReferral) =>
    switch ((amountInCents, hasReferral)) {
      (5499 || 5500, _) => fakePixFee(amountInCents: amountInCents),
      (5501, false) => fakePixFee(
        amountInCents: 5501,
        fixedFee: false,
        moozeFeeCents: 193,
        activeTier: 1,
      ),
      (5501, true) => fakePixFee(
        amountInCents: 5501,
        fixedFee: false,
        moozeFeeCents: 164,
        referralSavingsCents: 29,
        feeRatePercent: 2.975,
        activeTier: 1,
      ),
      _ => throw ArgumentError('no fee for $amountInCents in this test'),
    };

/// The core helpers, with fees from [fees].
class _CoreHelpers extends FakeCoreSyncHelpers {
  const _CoreHelpers(this.fees);

  final PixFeeDto Function(int amountInCents, bool hasReferral) fees;

  @override
  PixFeeDto pixFee({
    required int amountInCents,
    required bool hasReferral,
    double? quoteBrl,
  }) => fees(amountInCents, hasReferral);
}

PixDeposit _deposit(int amountInCents) => PixDeposit(
  depositId: 'deposit-1',
  pixKey: 'sample-pix-code-for-the-fee-test',
  asset: Asset.depix,
  amountInCents: amountInCents,
  network: 'liquid',
  status: DepositStatus.pending,
  createdAt: DateTime(2026, 11, 23),
);

void main() {
  late PixFeeDto Function(int amountInCents, bool hasReferral) fees;

  setUp(() {
    fees = _coreFees;
    CoreSyncHelpers.instance = _CoreHelpers((a, r) => fees(a, r));
  });
  tearDown(() => CoreSyncHelpers.instance = const CoreSyncHelpers());

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    int amountInCents = 0,
    bool hasReferral = false,
    Locale locale = const Locale('pt'),
  }) async {
    // The test font draws each glyph as a full square, so the rows need
    // more than the width of a phone.
    tester.view.physicalSize = const Size(600, 1400) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    // A new scope for each pump, so its overrides apply.
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          assetQuoteProvider.overrideWith((ref, asset) async => right(some(5))),
          hasReferralProvider.overrideWith((ref) async => hasReferral),
          depositAmountProvider.overrideWith((ref) => amountInCents),
          depositValidationProvider.overrideWithValue(
            const DepositValidation.valid(),
          ),
        ],
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) =>
              Theme(data: AppTheme.darkTheme(context), child: child!),
          home: Scaffold(body: SingleChildScrollView(child: child)),
        ),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// The payment screen panel of a deposit of [amountInCents].
  Future<void> pumpPanel(
    WidgetTester tester,
    int amountInCents, {
    bool hasReferral = false,
    Locale locale = const Locale('pt'),
  }) => pump(
    tester,
    PaymentDetailsDisplay(deposit: _deposit(amountInCents)),
    hasReferral: hasReferral,
    locale: locale,
  );

  /// The review of a deposit of [amountInCents], before it is created.
  Future<void> pumpReview(
    WidgetTester tester,
    int amountInCents, {
    bool hasReferral = false,
    Locale locale = const Locale('pt'),
  }) => pump(
    tester,
    const TransactionDisplayWidget(),
    amountInCents: amountInCents,
    hasReferral: hasReferral,
    locale: locale,
  );

  /// Checks that the row named [label] shows [value].
  void expectRow(String label, String value) {
    expect(find.text(label), findsOneWidget, reason: label);
    final row = find
        .ancestor(of: find.text(label), matching: find.byType(Row))
        .first;
    expect(
      find.descendant(of: row, matching: find.text(value)),
      findsOneWidget,
      reason: '$label: $value',
    );
  }

  group('the payment panel shows the fees of mooze-core', () {
    final t = lookupAppLocalizations(const Locale('pt'));

    // R$ 55,00 pays the fixed fees in the core. The panel used to show
    // 3,5% (R$ 1,93) there.
    for (final amount in [5499, 5500]) {
      testWidgets('the fixed fees at $amount cents', (tester) async {
        await pumpPanel(tester, amount);

        expectRow(t.pix_fee_fixed_label, 'R\$ 1,00');
        expectRow(t.pix_fee_processor, 'R\$ 1,00');
        expect(find.text(t.pix_fee_mooze), findsNothing);
      });
    }

    testWidgets('the percent fee from R\$ 55,01', (tester) async {
      await pumpPanel(tester, 5501);

      expectRow(t.pix_fee_mooze, 'R\$ 1,93');
      expectRow(t.pix_fee_processor, 'R\$ 1,00');
      expect(find.text(t.pix_fee_fixed_label), findsNothing);
    });

    testWidgets('the percent fee with a referral', (tester) async {
      await pumpPanel(tester, 5501, hasReferral: true);

      expectRow(t.pix_fee_mooze, 'R\$ 1,64');
    });
  });

  group('the review shows the same fees as the payment panel', () {
    final t = lookupAppLocalizations(const Locale('pt'));

    for (final amount in [5499, 5500]) {
      testWidgets('the fixed fees at $amount cents', (tester) async {
        await pumpReview(tester, amount);

        expectRow(t.pix_fee_fixed_mooze, 'R\$ 1,00');
        expectRow(t.pix_fee_processor, 'R\$ 1,00');
        expect(find.text(t.pix_fee_mooze), findsNothing);
      });
    }

    testWidgets('the percent fee and its rate from R\$ 55,01', (tester) async {
      await pumpReview(tester, 5501);

      expectRow(t.pix_fee_mooze, 'R\$ 1,93');
      expectRow(t.pix_fee_mooze, '3,5%');
      expectRow(t.pix_fee_processor, 'R\$ 1,00');
      expect(find.text(t.pix_fee_referral_discount), findsNothing);
      expect(find.textContaining('0,29'), findsNothing);
    });

    // The saving is what the core says the referral took off the fee.
    testWidgets('the referral discount and what it saves', (tester) async {
      await pumpReview(tester, 5501, hasReferral: true);

      expectRow(t.pix_fee_mooze, 'R\$ 1,64');
      expect(find.text(t.pix_fee_referral_discount), findsOneWidget);
      expect(find.text(t.pix_fee_savings('0,29')), findsOneWidget);
    });

    // The rate used to read 2,97%. The review shows no zero a rate does
    // not have, as for 3,5%.
    testWidgets('the referral rate with its three decimals', (tester) async {
      await pumpReview(tester, 5501, hasReferral: true);

      expectRow(t.pix_fee_mooze, '2,975%');
      expect(find.textContaining('2,97%'), findsNothing);
    });

    testWidgets('a whole rate with no decimals', (tester) async {
      fees = (amountInCents, hasReferral) => fakePixFee(
        amountInCents: amountInCents,
        fixedFee: false,
        moozeFeeCents: 1500,
        feeRatePercent: 3,
        activeTier: 2,
      );
      await pumpReview(tester, 50000);

      expectRow(t.pix_fee_mooze, '3%');
    });
  });

  // The boundary at R$ 55,00 still waits for the backend team. When the
  // core moves it, the screens follow with no change of their own.
  testWidgets('the screens follow the fees of the core, whatever they are', (
    tester,
  ) async {
    final t = lookupAppLocalizations(const Locale('pt'));
    fees = (amountInCents, hasReferral) => switch (amountInCents) {
      5500 => fakePixFee(
        amountInCents: 5500,
        fixedFee: false,
        moozeFeeCents: 4321,
        processorFeeCents: 250,
        referralSavingsCents: hasReferral ? 777 : 0,
        activeTier: 1,
      ),
      _ => fakePixFee(
        amountInCents: amountInCents,
        moozeFeeCents: 175,
        processorFeeCents: 80,
      ),
    };

    await pumpPanel(tester, 5500);
    expectRow(t.pix_fee_mooze, 'R\$ 43,21');
    expectRow(t.pix_fee_processor, 'R\$ 2,50');

    await pumpReview(tester, 5500);
    expectRow(t.pix_fee_mooze, 'R\$ 43,21');
    expectRow(t.pix_fee_processor, 'R\$ 2,50');

    await pumpReview(tester, 5500, hasReferral: true);
    expectRow(t.pix_fee_mooze, 'R\$ 43,21');
    expect(find.text(t.pix_fee_savings('7,77')), findsOneWidget);

    await pumpPanel(tester, 9999);
    expectRow(t.pix_fee_fixed_label, 'R\$ 1,75');
    expectRow(t.pix_fee_processor, 'R\$ 0,80');

    await pumpReview(tester, 9999);
    expectRow(t.pix_fee_fixed_mooze, 'R\$ 1,75');
    expectRow(t.pix_fee_processor, 'R\$ 0,80');
  });

  // The referral discount applies to the percent fee only. The fee card
  // takes the fixed fees from the core.
  testWidgets('the fee card shows the referral discount off the fixed fees', (
    tester,
  ) async {
    final t = lookupAppLocalizations(const Locale('pt'));
    final badge = find.text(t.pix_fee_discount_active_short);

    await pump(
      tester,
      const PixFeeInfoCard(),
      amountInCents: 5500,
      hasReferral: true,
    );
    expect(badge, findsNothing);

    await pump(
      tester,
      const PixFeeInfoCard(),
      amountInCents: 5501,
      hasReferral: true,
    );
    expect(badge, findsOneWidget);

    fees = (amountInCents, hasReferral) => fakePixFee(
      amountInCents: amountInCents,
      fixedFee: amountInCents != 5500,
      activeTier: 1,
    );
    await pump(
      tester,
      const PixFeeInfoCard(),
      amountInCents: 5500,
      hasReferral: true,
    );
    expect(badge, findsOneWidget);
    await pump(
      tester,
      const PixFeeInfoCard(),
      amountInCents: 5501,
      hasReferral: true,
    );
    expect(badge, findsNothing);
  });

  // Like the amount of the deposit, reais keep the Brazilian format in
  // every language.
  for (final locale in const [Locale('en'), Locale('es')]) {
    testWidgets('in ${locale.languageCode}, the labels follow the language '
        'and the reais keep the Brazilian format', (tester) async {
      final t = lookupAppLocalizations(locale);

      await pumpPanel(tester, 5501, locale: locale);
      expectRow(t.pix_fee_mooze, 'R\$ 1,93');
      expectRow(t.pix_fee_processor, 'R\$ 1,00');

      await pumpPanel(tester, 5500, locale: locale);
      expectRow(t.pix_fee_fixed_label, 'R\$ 1,00');

      await pumpReview(tester, 5501, hasReferral: true, locale: locale);
      expectRow(t.pix_fee_mooze, 'R\$ 1,64');
      expect(find.text(t.pix_fee_savings('0,29')), findsOneWidget);
    });
  }

  testWidgets('fees that fail to load show no amount', (tester) async {
    final t = lookupAppLocalizations(const Locale('pt'));
    fees = (amountInCents, hasReferral) => throw StateError('core');

    await pumpPanel(tester, 5501);
    expectRow(t.pix_fee_mooze, 'N/A');
    expectRow(t.pix_fee_processor, 'N/A');
    expect(find.textContaining('R\$'), findsNothing);

    await pumpReview(tester, 5501);
    expectRow(t.pix_fee_mooze, t.common_error);
    expectRow(t.pix_fee_processor, t.common_error);
  });

  // The fee card of the receive flow takes every fee from the core: none
  // is written in its strings, and the reais keep the Brazilian format in
  // every language.
  group('the fee card shows the fees of mooze-core', () {
    /// Fees no tier of the card ever had: R$ 2,55 fixed up to R$ 55,00,
    /// 4,25% below R$ 500,00 and 2,5% from there, or 4% and 2% with a
    /// referral.
    PixFeeDto cardFees(int amountInCents, bool hasReferral) =>
        switch (amountInCents) {
          0 => fakePixFee(amountInCents: 0, activeTier: null),
          <= 5500 => fakePixFee(
            amountInCents: amountInCents,
            moozeFeeCents: 175,
            processorFeeCents: 80,
          ),
          < 50000 => fakePixFee(
            amountInCents: amountInCents,
            fixedFee: false,
            feeRatePercent: hasReferral ? 4 : 4.25,
            activeTier: 1,
          ),
          _ => fakePixFee(
            amountInCents: amountInCents,
            fixedFee: false,
            feeRatePercent: hasReferral ? 2 : 2.5,
            activeTier: 2,
          ),
        };

    for (final (locale, fixed) in const [
      (Locale('pt'), 'R\$ 2,55 fixo *'),
      (Locale('en'), 'R\$ 2,55 flat *'),
      (Locale('es'), 'R\$ 2,55 fijo *'),
    ]) {
      testWidgets('in ${locale.languageCode}, every tier in the Brazilian '
          'format', (tester) async {
        final t = lookupAppLocalizations(locale);
        fees = cardFees;

        // No amount yet: the card opens on every tier.
        await pump(tester, const PixFeeInfoCard(), locale: locale);

        expectRow(t.pix_fee_tier1_range, fixed);
        expectRow(t.pix_fee_tier2_range, '4,25%');
        expectRow(t.pix_fee_tier3_range, '2,5% *');
        expect(t.pix_fee_tier3_range, endsWith('R\$ 3.000'));
        for (final written in ['2,00', '2.00', '3,5%', '3.5%', '3% *']) {
          expect(find.textContaining(written), findsNothing, reason: written);
        }
      });
    }

    testWidgets('the tier of the amount shows its fee without the footnote '
        'marker', (tester) async {
      final t = lookupAppLocalizations(const Locale('pt'));
      fees = cardFees;

      await pump(tester, const PixFeeInfoCard(), amountInCents: 300000);
      expectRow(t.pix_fee_tier3_range, '2,5%');
      expect(find.text(t.pix_fee_tier1_range), findsNothing);

      await pump(tester, const PixFeeInfoCard(), amountInCents: 5000);
      expectRow(t.pix_fee_tier1_range, 'R\$ 2,55 fixo');
      expect(find.text(t.pix_fee_tier3_range), findsNothing);
    });

    // The discount shows as its chip on the tier of the amount.
    testWidgets('with a referral, the tiers keep the rates before the '
        'discount', (tester) async {
      final t = lookupAppLocalizations(const Locale('pt'));
      fees = cardFees;

      await pump(tester, const PixFeeInfoCard(), hasReferral: true);

      expectRow(t.pix_fee_tier2_range, '4,25%');
      expectRow(t.pix_fee_tier3_range, '2,5% *');
    });

    testWidgets('a core that fails shows N/A for every fee', (tester) async {
      final t = lookupAppLocalizations(const Locale('pt'));
      fees = (amountInCents, hasReferral) => throw StateError('core');

      await pump(tester, const PixFeeInfoCard(), amountInCents: 10000);

      expectRow(t.pix_fee_tier1_range, 'N/A');
      expectRow(t.pix_fee_tier2_range, 'N/A');
      expectRow(t.pix_fee_tier3_range, 'N/A');
      expect(find.textContaining('fixo'), findsNothing);
    });
  });

  // The fee rules live in mooze-core alone: no fee amount, fee boundary,
  // rate or referral factor is written in the Dart of the deposit screens
  // or of the fee screen, nor in the strings of the fee card.
  test('the deposit screens, the fee screen and the fee card write no fee '
      'of their own', () {
    final patterns = [
      RegExp(r'R\\?\$ ?1,00'),
      RegExp(r'55 \* 100'),
      RegExp(r'\b5500\b'),
      RegExp(r'/ ?0\.85\b'),
      RegExp('fixedFeeRateThreshold'),
      RegExp('minimumAmountForVariableFee'),
      // An amount in reais or a decimal written in a string. The empty
      // amount, 0,00, may stay.
      RegExp(r'R\\\$ ?\d'),
      RegExp(r"'[1-9][\d.]*,\d"),
      // The referral factor and the rates.
      RegExp(r'= ?0\.85\b'),
      RegExp('0,85'),
      RegExp(r'\b(3\.5|3\.0|2\.975|2\.55)\b'),
    ];
    final files = [
      for (final dir in [
        'lib/features/pix/receive_pix',
        'lib/features/merchant',
      ])
        ...Directory(dir).listSync(recursive: true).whereType<File>(),
      File('lib/features/pix/shared/presentation/screens/pix_fees_screen.dart'),
    ];
    final found = [
      for (final file in files)
        if (file.path.endsWith('.dart'))
          for (final (i, line) in file.readAsLinesSync().indexed)
            if (patterns.any((p) => p.hasMatch(line)))
              '${file.path}:${i + 1}: $line',
    ];

    // The strings of the fee card, in every language: no decimal amount or
    // rate, no thousands comma (R$ 3,000 is not the Brazilian format), and
    // no rate but the referral discount, written as on the fee screen.
    final cardKeys = {
      for (final match in RegExp(r'\bpix_fee_\w+').allMatches(
        File(
          'lib/features/pix/receive_pix/presentation/widgets/'
          'pix_fee_info_card.dart',
        ).readAsStringSync(),
      ))
        match[0]!,
    };
    const discountKeys = {
      'pix_fee_footnote_discount',
      'pix_fee_discount_chip_15',
    };
    final decimal = RegExp(r'\d[.,]\d{1,2}(?!\d)');
    final thousandsComma = RegExp(r'\d,\d{3}');
    final rate = RegExp(r'\d ?%');
    var checked = 0;
    for (final language in ['pt', 'en', 'es']) {
      final arb =
          jsonDecode(File('lib/l10n/app_$language.arb').readAsStringSync())
              as Map<String, dynamic>;
      for (final key in cardKeys) {
        final value = arb[key];
        if (value is! String) continue;
        checked++;
        if (decimal.hasMatch(value) ||
            thousandsComma.hasMatch(value) ||
            (!discountKeys.contains(key) && rate.hasMatch(value))) {
          found.add('app_$language.arb: $key: $value');
        }
      }
    }

    expect(checked, greaterThanOrEqualTo(30));
    expect(found, isEmpty);
  });
}
