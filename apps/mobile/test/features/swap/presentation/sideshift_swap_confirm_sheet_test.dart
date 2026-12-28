import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_providers.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/sideshift_swap.dart';
import 'package:mooze_mobile/features/swap/presentation/providers/sideshift_swap_quote_controller.dart';
import 'package:mooze_mobile/features/swap/presentation/widgets/sideshift_swap_confirm_sheet.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/widgets/buttons/slide_to_confirm_button.dart';

import '../../../support/pump_app.dart';
import '../../cross_chain/support/fake_cross_chain.dart';

/// The swap screen, as far as the sheet needs it: a button that opens the
/// sheet on [request], and keeps its quote alive.
class _Host extends ConsumerWidget {
  const _Host(this.request, this.confirmed, this.results);

  final SideshiftSwapQuoteRequest request;
  final List<SideshiftSwapQuote> confirmed;
  final List<SideshiftSwapConfirmation?> results;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(sideshiftSwapQuoteControllerProvider);
    return Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () async {
            results.add(
              await SideshiftSwapConfirmSheet.show(
                context,
                request: request,
                onConfirm: (quote) async {
                  confirmed.add(quote);
                  return Right(sideshiftSwapResult(quote));
                },
              ),
            );
          },
          child: const Text('review'),
        ),
      ),
    );
  }
}

void main() {
  final t = lookupAppLocalizations(const Locale('pt'));
  final pair = SideshiftSwapPair.of(Asset.btc, Asset.usdt)!;
  final request = SideshiftSwapQuoteRequest(pair: pair, depositUnits: 100000);
  final sheet = find.byType(SideshiftSwapConfirmSheet);

  late FakeSideshiftSwapRepository sideshift;
  late List<SideshiftSwapQuote> confirmed;
  late List<SideshiftSwapConfirmation?> results;

  setUp(() {
    sideshift = FakeSideshiftSwapRepository();
    confirmed = [];
    results = [];
  });

  /// A quote of [request] that expires [life] after [now].
  SideshiftSwapQuote quoteAt(
    DateTime now, {
    Duration life = const Duration(minutes: 15),
    String id = 'q-1',
  }) {
    final quote = sideshiftSwapQuote(pair, request.depositUnits, now: now);
    return SideshiftSwapQuote(
      quoteId: id,
      pair: quote.pair,
      depositUnits: quote.depositUnits,
      settleUnits: quote.settleUnits,
      rate: quote.rate,
      expiresAt: now.add(life),
      networkFeeSat: quote.networkFeeSat,
      feeRateSatPerVByte: quote.feeRateSatPerVByte,
    );
  }

  /// The sheet, open on a quote of [life].
  Future<TestApp> open(
    WidgetTester tester, {
    Duration life = const Duration(minutes: 15),
  }) async {
    final app = await pumpApp(
      tester,
      home: _Host(request, confirmed, results),
      size: const Size(600, 1000),
      overrides: [sideshiftSwapRepositoryProvider.overrideWithValue(sideshift)],
    );
    sideshift.quoteResult = Right(quoteAt(app.clock.now(), life: life));
    await app
        .read(sideshiftSwapQuoteControllerProvider.notifier)
        .request(request);
    await tester.tap(find.text('review'));
    await app.settle(tester);
    expect(sheet, findsOneWidget);
    return app;
  }

  int quotesAsked() =>
      sideshift.calls.where((c) => c.startsWith('quote')).length;

  bool slideEnabled(WidgetTester tester) => tester
      .widget<SlideToConfirmButton>(find.byType(SlideToConfirmButton))
      .isEnabled;

  testWidgets('counts down to 30 s before the quote expires', (tester) async {
    final app = await open(tester);

    expect(find.text('Cotação válida por 14:30'), findsOneWidget);
    app.clock.advance(const Duration(minutes: 1));
    await app.settle(tester, frames: 11);

    expect(find.text('Cotação válida por 13:30'), findsOneWidget);
    expect(slideEnabled(tester), isTrue);
    await app.close(tester);
  });

  testWidgets('past the cutoff the slide is off, and a new quote can be '
      'confirmed', (tester) async {
    final app = await open(tester);

    app.clock.advance(const Duration(minutes: 14, seconds: 30));
    await app.settle(tester, frames: 11);

    expect(find.text(t.cross_chain_error_quote_expired), findsOneWidget);
    expect(slideEnabled(tester), isFalse);
    await slideToConfirm(tester);
    await app.settle(tester);
    expect(confirmed, isEmpty);

    sideshift.quoteResult = Right(quoteAt(app.clock.now(), id: 'q-2'));
    await tester.tap(find.text(t.swap_refresh_action));
    await app.settle(tester);

    expect(find.text('Cotação válida por 14:30'), findsOneWidget);
    expect(slideEnabled(tester), isTrue);
    await slideToConfirm(tester);
    await app.settle(tester);

    expect(confirmed.single.quoteId, 'q-2');
    expect(results.single!.quote.quoteId, 'q-2');
    expect(sheet, findsNothing);
    await app.close(tester);
  });

  testWidgets('a quote with less than a minute left is asked again when the '
      'sheet opens', (tester) async {
    final app = await open(tester, life: const Duration(seconds: 50));

    expect(quotesAsked(), 2);
    await app.close(tester);
  });

  testWidgets('a fresh quote is not asked again when the sheet opens', (
    tester,
  ) async {
    final app = await open(tester);

    expect(quotesAsked(), 1);
    await app.close(tester);
  });

  testWidgets('closing the sheet confirms nothing', (tester) async {
    final app = await open(tester);

    await tester.tap(find.widgetWithIcon(IconButton, Icons.close));
    await app.settle(tester);

    expect(sheet, findsNothing);
    expect(confirmed, isEmpty);
    expect(results, [null]);
    await app.close(tester);
  });
}
