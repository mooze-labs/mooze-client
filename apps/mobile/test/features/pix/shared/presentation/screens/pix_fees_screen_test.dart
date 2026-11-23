import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart'
    show MoozeCoreLib, PixFeeDto;
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_surface_card.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/screens/pix_fees_screen.dart';
import 'package:mooze_mobile/infra/core/core_sync_helpers.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

import '../../../../../shared/fake_core_sync_helpers.dart';
import '../../../../../support/pix_fee_fakes.dart';
import '../../../../../support/pump_app.dart';

/// The fees of mooze-core for the deposits the screen shows, as
/// `deposit_fees_cents` gives them: R$ 1,00 for Mooze and R$ 1,00 for the
/// processor up to R$ 55,00; above it, 3,5% below R$ 500,00 and 3% from
/// it, 15% less with a referral, plus R$ 1,00 for the processor. The bridge
/// smoke test checks these numbers on the native library.
PixFeeDto _coreFees(int amountInCents, bool hasReferral) {
  PixFeeDto percent(int moozeFeeCents, double rate, [int savedCents = 0]) =>
      fakePixFee(
        amountInCents: amountInCents,
        fixedFee: false,
        moozeFeeCents: moozeFeeCents,
        referralSavingsCents: savedCents,
        feeRatePercent: rate,
        activeTier: amountInCents < 50000 ? 1 : 2,
      );
  return switch ((amountInCents, hasReferral)) {
    (3000, _) => fakePixFee(amountInCents: 3000),
    (30000, false) => percent(1050, 3.5),
    (30000, true) => percent(893, 2.975, 157),
    (49900, false) => percent(1747, 3.5),
    (49900, true) => percent(1485, 2.975, 262),
    (100000, false) => percent(3000, 3.0),
    (300000, false) => percent(9000, 3.0),
    (300000, true) => percent(7650, 2.55, 1350),
    _ => throw ArgumentError('no fee for $amountInCents in this test'),
  };
}

/// Fees unlike those of the core, so a figure the screen writes on its own
/// shows up: a fixed R$ 1,75 for Mooze, R$ 2,50 for the processor, and
/// rates of 4,2% and 3,75%, or 1,234% and 0,5% with a referral.
PixFeeDto _otherFees(int amountInCents, bool hasReferral) {
  if (amountInCents < 10000) {
    return fakePixFee(
      amountInCents: amountInCents,
      moozeFeeCents: 175,
      processorFeeCents: 250,
    );
  }
  final rate = switch ((amountInCents < 100000, hasReferral)) {
    (true, false) => 4.2,
    (true, true) => 1.234,
    (false, false) => 3.75,
    (false, true) => 0.5,
  };
  return fakePixFee(
    amountInCents: amountInCents,
    fixedFee: false,
    moozeFeeCents: (amountInCents * rate / 100).round(),
    processorFeeCents: 250,
    feeRatePercent: rate,
    activeTier: 1,
  );
}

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

void main() {
  late PixFeeDto Function(int amountInCents, bool hasReferral) fees;

  setUp(() {
    fees = _coreFees;
    CoreSyncHelpers.instance = _CoreHelpers((a, r) => fees(a, r));
  });
  tearDown(() => CoreSyncHelpers.instance = const CoreSyncHelpers());

  /// Pumps the screen tall enough that every section is built.
  Future<void> pumpScreen(
    WidgetTester tester, {
    Locale locale = const Locale('pt'),
  }) async {
    await pumpApp(
      tester,
      home: const PixFeesScreen(),
      // The test font draws each glyph as a full square, so the rows need
      // more than the width of a phone.
      size: const Size(700, 4000),
      locale: locale,
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  /// Shows the rates with the referral discount.
  Future<void> showDiscount(WidgetTester tester, AppLocalizations t) async {
    await tester.tap(find.text(t.pix_fees_screen_tab_with_discount));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  /// Checks the example of a [deposit] that leaves [receive] after [fees],
  /// each a label and an amount. The row reads the same to a screen reader.
  void expectExample(
    AppLocalizations t, {
    required String deposit,
    required String receive,
    required List<(String, String)> fees,
    bool withReferral = false,
    String? receiveWithoutReferral,
  }) {
    final label = [
      if (withReferral) t.pix_fees_screen_example_with_referral,
      '${t.pix_fees_screen_example_deposit} $deposit',
      '${t.pix_fees_screen_example_receive} $receive',
      for (final (name, amount) in fees) '$name $amount',
    ].join(', ');
    final row = find.byWidgetPredicate(
      (widget) => widget is Semantics && widget.properties.label == label,
    );
    expect(row, findsOneWidget, reason: label);

    final texts = [
      deposit,
      receive,
      ?receiveWithoutReferral,
      for (final (name, amount) in fees) ...[name, amount],
    ];
    for (final text in texts) {
      expect(
        find.descendant(of: row, matching: find.text(text)),
        findsWidgets,
        reason: '$label: $text',
      );
    }
    if (receiveWithoutReferral == null) {
      expect(
        find.descendant(
          of: row,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Text &&
                widget.style?.decoration == TextDecoration.lineThrough,
          ),
        ),
        findsNothing,
      );
    }
  }

  /// The panel of the fixed fee.
  Finder fixedFeePanel(AppLocalizations t) => find.ancestor(
    of: find.text(t.pix_fees_screen_fixed_fee_subtitle),
    matching: find.byType(PixSurfaceCard),
  );

  group('with the fees of mooze-core', () {
    final t = lookupAppLocalizations(const Locale('pt'));

    // The examples used to leave out the processor fee of the percentage
    // fees: R$ 300,00 read R$ 289,50.
    testWidgets('a deposit of R\$ 300,00 leaves R\$ 288,50', (tester) async {
      await pumpScreen(tester);

      expectExample(
        t,
        deposit: 'R\$ 300,00',
        receive: 'R\$ 288,50',
        fees: [
          (t.pix_fees_screen_fee_calculation_of('3,5', '300,00'), 'R\$ 10,50'),
          (t.pix_fee_processor, 'R\$ 1,00'),
        ],
      );
      expect(find.text('R\$ 289,50'), findsNothing);
    });

    testWidgets('every example shows the fees and what is left', (
      tester,
    ) async {
      await pumpScreen(tester);

      expectExample(
        t,
        deposit: 'R\$ 30,00',
        receive: 'R\$ 28,00',
        fees: [(t.pix_fees_screen_example_fee_label, 'R\$ 2,00')],
      );
      expectExample(
        t,
        deposit: 'R\$ 300,00',
        receive: 'R\$ 290,07',
        receiveWithoutReferral: 'R\$ 288,50',
        withReferral: true,
        fees: [
          (t.pix_fees_screen_fee_calculation_of('2,975', '300,00'), 'R\$ 8,93'),
          (t.pix_fee_processor, 'R\$ 1,00'),
        ],
      );
      expectExample(
        t,
        deposit: 'R\$ 1.000,00',
        receive: 'R\$ 969,00',
        fees: [
          (t.pix_fees_screen_fee_calculation_of('3', '1.000,00'), 'R\$ 30,00'),
          (t.pix_fee_processor, 'R\$ 1,00'),
        ],
      );
      expectExample(
        t,
        deposit: 'R\$ 3.000,00',
        receive: 'R\$ 2.909,00',
        fees: [
          (t.pix_fees_screen_fee_calculation_of('3', '3.000,00'), 'R\$ 90,00'),
          (t.pix_fee_processor, 'R\$ 1,00'),
        ],
      );
    });

    testWidgets('the fixed fee and the rates of the table', (tester) async {
      await pumpScreen(tester);

      final panel = fixedFeePanel(t);
      expect(
        find.descendant(of: panel, matching: find.text('R\$ 2,00')),
        findsOneWidget,
      );
      expect(
        find.text(t.pix_fees_screen_fixed_fee_breakdown('1,00', '1,00')),
        findsOneWidget,
      );
      expect(find.text('3,50%'), findsOneWidget);
      expect(find.text('3,00%'), findsOneWidget);
    });

    // The referral rate used to read 2,97%. The table keeps its two
    // decimals for the other rates.
    testWidgets('the referral rate reads 2,975%', (tester) async {
      await pumpScreen(tester);
      await showDiscount(tester, t);

      expect(find.text('2,975%'), findsOneWidget);
      expect(
        find.text(t.pix_fees_screen_fee_range_before('3,50')),
        findsOneWidget,
      );
      expect(find.text('2,550%'), findsOneWidget);
      expect(
        find.text(t.pix_fees_screen_fee_range_before('3,00')),
        findsOneWidget,
      );
      expect(find.textContaining('2,97%'), findsNothing);
      expect(find.textContaining('2,98%'), findsNothing);
      expect(
        find.text(t.pix_fees_screen_fee_calculation_of('2,975', '300,00')),
        findsOneWidget,
      );
    });
  });

  // The fees are not written in the screen: when the core changes them,
  // every figure follows.
  testWidgets('every figure follows a core with other fees', (tester) async {
    final t = lookupAppLocalizations(const Locale('pt'));
    fees = _otherFees;
    await pumpScreen(tester);

    expect(
      find.descendant(of: fixedFeePanel(t), matching: find.text('R\$ 4,25')),
      findsOneWidget,
    );
    expect(
      find.text(t.pix_fees_screen_fixed_fee_breakdown('1,75', '2,50')),
      findsOneWidget,
    );
    expect(find.text('4,20%'), findsOneWidget);
    expect(find.text('3,75%'), findsOneWidget);

    expectExample(
      t,
      deposit: 'R\$ 30,00',
      receive: 'R\$ 25,75',
      fees: [(t.pix_fees_screen_example_fee_label, 'R\$ 4,25')],
    );
    expectExample(
      t,
      deposit: 'R\$ 300,00',
      receive: 'R\$ 284,90',
      fees: [
        (t.pix_fees_screen_fee_calculation_of('4,2', '300,00'), 'R\$ 12,60'),
        (t.pix_fee_processor, 'R\$ 2,50'),
      ],
    );
    expectExample(
      t,
      deposit: 'R\$ 300,00',
      receive: 'R\$ 293,80',
      receiveWithoutReferral: 'R\$ 284,90',
      withReferral: true,
      fees: [
        (t.pix_fees_screen_fee_calculation_of('1,234', '300,00'), 'R\$ 3,70'),
        (t.pix_fee_processor, 'R\$ 2,50'),
      ],
    );
    expectExample(
      t,
      deposit: 'R\$ 1.000,00',
      receive: 'R\$ 960,00',
      fees: [
        (t.pix_fees_screen_fee_calculation_of('3,75', '1.000,00'), 'R\$ 37,50'),
        (t.pix_fee_processor, 'R\$ 2,50'),
      ],
    );
    expectExample(
      t,
      deposit: 'R\$ 3.000,00',
      receive: 'R\$ 2.885,00',
      fees: [
        (
          t.pix_fees_screen_fee_calculation_of('3,75', '3.000,00'),
          'R\$ 112,50',
        ),
        (t.pix_fee_processor, 'R\$ 2,50'),
      ],
    );

    await showDiscount(tester, t);
    expect(find.text('1,234%'), findsOneWidget);
    expect(
      find.text(t.pix_fees_screen_fee_range_before('4,20')),
      findsOneWidget,
    );
    expect(find.text('0,500%'), findsOneWidget);
    expect(
      find.text(t.pix_fees_screen_fee_range_before('3,75')),
      findsOneWidget,
    );
  });

  testWidgets('fees that fail to load show no figure', (tester) async {
    final t = lookupAppLocalizations(const Locale('pt'));
    fees = (amountInCents, hasReferral) => throw StateError('core');
    await pumpScreen(tester);

    // The panel keeps its title and shows no breakdown.
    final panel = fixedFeePanel(t);
    expect(
      find.descendant(of: panel, matching: find.text('N/A')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: panel, matching: find.byType(Text)),
      findsNWidgets(2),
    );
    expectExample(
      t,
      deposit: 'R\$ 300,00',
      receive: 'N/A',
      fees: [(t.pix_fees_screen_example_fee_label, 'N/A')],
    );
    // No rate, with or without the discount.
    final percentTexts = _percentTexts(t);
    expect(find.textContaining('%'), findsNWidgets(percentTexts));
    await showDiscount(tester, t);
    expect(find.textContaining('%'), findsNWidgets(percentTexts));
  });

  // The real fee rules, through the native library. Build it as the bridge
  // smoke test says and set MOOZE_CORE_BRIDGE_LIB to its path; without it,
  // the test skips.
  group('with the native mooze-core', () {
    final library = Platform.environment['MOOZE_CORE_BRIDGE_LIB'];
    final t = lookupAppLocalizations(const Locale('pt'));

    setUpAll(() async {
      if (library != null) {
        await MoozeCoreLib.init(externalLibrary: ExternalLibrary.open(library));
      }
    });
    setUp(() => CoreSyncHelpers.instance = const CoreSyncHelpers());

    testWidgets('a deposit of R\$ 300,00 leaves R\$ 288,50', (tester) async {
      await pumpScreen(tester);

      expectExample(
        t,
        deposit: 'R\$ 300,00',
        receive: 'R\$ 288,50',
        fees: [
          (t.pix_fees_screen_fee_calculation_of('3,5', '300,00'), 'R\$ 10,50'),
          (t.pix_fee_processor, 'R\$ 1,00'),
        ],
      );
      expectExample(
        t,
        deposit: 'R\$ 300,00',
        receive: 'R\$ 290,07',
        receiveWithoutReferral: 'R\$ 288,50',
        withReferral: true,
        fees: [
          (t.pix_fees_screen_fee_calculation_of('2,975', '300,00'), 'R\$ 8,93'),
          (t.pix_fee_processor, 'R\$ 1,00'),
        ],
      );
      await showDiscount(tester, t);
      expect(find.text('2,975%'), findsOneWidget);
    }, skip: library == null);
  });

  // Like the deposit screens, the figures keep the Brazilian format in
  // every language.
  for (final locale in const [Locale('en'), Locale('es')]) {
    testWidgets('in ${locale.languageCode}, the texts follow the language and '
        'the figures keep the Brazilian format', (tester) async {
      final t = lookupAppLocalizations(locale);
      await pumpScreen(tester, locale: locale);

      expect(
        find.text(t.pix_fees_screen_fixed_fee_breakdown('1,00', '1,00')),
        findsOneWidget,
      );
      expect(find.text('3,50%'), findsOneWidget);
      expectExample(
        t,
        deposit: 'R\$ 300,00',
        receive: 'R\$ 288,50',
        fees: [
          (t.pix_fees_screen_fee_calculation_of('3,5', '300,00'), 'R\$ 10,50'),
          (t.pix_fee_processor, 'R\$ 1,00'),
        ],
      );
    });
  }
}

/// The texts of the screen with a percent sign that are not fees from the
/// core: the referral discount and the rules.
int _percentTexts(AppLocalizations t) => [
  t.pix_fees_screen_referral_discount,
  t.pix_fees_screen_referral_disclaimer,
  t.pix_fees_screen_footer_info_1,
  t.pix_fees_screen_footer_info_2,
  t.pix_fees_screen_footer_info_3,
  t.pix_fees_screen_footer_info_4,
].where((text) => text.contains('%')).length;
