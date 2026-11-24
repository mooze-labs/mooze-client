import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/swap/di/providers/peg_providers.dart';
import 'package:mooze_mobile/features/swap/domain/entities/peg.dart';
import 'package:mooze_mobile/features/swap/domain/usecases/peg_tracker.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/pending_swaps_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/pending_swap_item.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../../shared/test_app.dart';

/// A peg-in row of 30 000 sats in [phase].
PendingSwap _row(
  PendingSwapPhase phase, {
  String? orderId = 'order-1',
  String? error,
}) => PendingSwap(
  localId: 'local-1',
  fromAsset: Asset.btc,
  toAsset: Asset.lbtc,
  sentAmount: BigInt.from(30000),
  estimatedReceivedAmount: BigInt.from(29000),
  destination: null,
  phase: phase,
  createdAt: DateTime(2026, 11, 23, 10),
  errorMessage: error,
  pegOrderId: orderId,
);

/// What the tracker knows of `order-1`, in [phase].
TrackedPeg _tracked(PegPhase phase, {int? confirmations}) => TrackedPeg(
  orderId: 'order-1',
  direction: PegDirection.pegIn,
  phase: phase,
  amountSat: BigInt.from(30000),
  depositAddress: 'bc1-deposit',
  confirmations: confirmations,
  requiredConfirmations: confirmations == null ? null : 102,
);

void main() {
  final t = lookupAppLocalizations(const Locale('pt'));
  late StreamController<List<TrackedPeg>> tracked;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // Broadcast: a row that does not follow the tracker never listens.
    tracked = StreamController<List<TrackedPeg>>.broadcast();
  });

  tearDown(() => tracked.close());

  Future<void> pump(WidgetTester tester, PendingSwap swap) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [activePegsProvider.overrideWith((ref) => tracked.stream)],
        child: wrapForTest(Scaffold(body: PendingSwapItem(swap: swap))),
      ),
    );
    await tester.pump();
  }

  Future<void> emit(WidgetTester tester, List<TrackedPeg> pegs) async {
    tracked.add(pegs);
    await tester.pump();
    await tester.pump();
  }

  testWidgets('a funded peg shows the progress the tracker last saw', (
    tester,
  ) async {
    await pump(tester, _row(PendingSwapPhase.broadcasted));
    expect(find.text(t.pending_swap_status_broadcasted), findsOneWidget);

    await emit(tester, [_tracked(PegPhase.detected, confirmations: 3)]);
    expect(
      find.text(t.pending_swap_status_peg_detected(3, 102)),
      findsOneWidget,
    );

    await emit(tester, [_tracked(PegPhase.processing)]);
    expect(find.text(t.pending_swap_status_peg_processing), findsOneWidget);

    // Seen, but with no count of confirmations yet.
    await emit(tester, [_tracked(PegPhase.detected)]);
    expect(find.text(t.pending_swap_status_broadcasted), findsOneWidget);
  });

  testWidgets('the progress of another order is not this row\'s', (
    tester,
  ) async {
    await pump(tester, _row(PendingSwapPhase.broadcasted, orderId: 'other'));

    await emit(tester, [_tracked(PegPhase.processing)]);

    expect(find.text(t.pending_swap_status_broadcasted), findsOneWidget);
  });

  testWidgets('a peg below the minimum says so, with the error icon', (
    tester,
  ) async {
    await pump(tester, _row(PendingSwapPhase.needsAttention));

    expect(find.text(t.pending_swap_needs_attention_title), findsOneWidget);
    expect(find.text(t.pending_swap_status_below_minimum), findsOneWidget);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
  });

  testWidgets('a failed order says so in the app\'s words, never the '
      'stored text', (tester) async {
    await pump(
      tester,
      _row(PendingSwapPhase.needsAttention, error: 'Ordem não encontrada'),
    );

    expect(find.text(t.pending_swap_needs_attention_title), findsOneWidget);
    expect(
      find.text(t.converting_details_phase_needs_attention),
      findsOneWidget,
    );
    expect(find.text(t.pending_swap_status_below_minimum), findsNothing);
    expect(find.text('Ordem não encontrada'), findsNothing);
  });

  testWidgets('a failed swap row reads as failed, never the stored text', (
    tester,
  ) async {
    await pump(tester, _row(PendingSwapPhase.failed, error: 'Fee too low'));

    expect(find.text(t.pending_swap_status_failed), findsOneWidget);
    expect(find.text('Fee too low'), findsNothing);
  });
}
