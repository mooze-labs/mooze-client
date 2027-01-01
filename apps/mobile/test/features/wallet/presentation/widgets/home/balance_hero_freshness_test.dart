import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/app/lifecycle/app_state.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/sync_progress.dart';
import 'package:mooze_mobile/features/sync/domain/sync_freshness.dart';
import 'package:mooze_mobile/features/sync/domain/sync_state.dart';
import 'package:mooze_mobile/features/sync/presentation/providers/first_sync_provider.dart';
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

import '../../../../../support/fake_clock.dart';
import '../../../../../support/fake_prices.dart';

const _amount = BalanceAmount(
  prefix: 'R\$',
  digits: '8.908,47',
  value: 8908.47,
);

const _stale = SyncFreshness(
  SyncFreshnessLevel.stale,
  age: Duration(minutes: 3),
);

const _failed = SyncFreshness(
  SyncFreshnessLevel.failed,
  age: Duration(minutes: 12),
);

Widget _view({
  required SyncFreshness freshness,
  bool hidden = false,
  Locale locale = const Locale('pt'),
  SyncProgress? importing,
}) => MaterialApp(
  locale: locale,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  theme: ThemeData.dark().copyWith(extensions: const [AppExtraColors.dark]),
  home: Scaffold(
    body: Padding(
      padding: const EdgeInsets.all(20),
      child: BalanceHeroView(
        amount: const AsyncData(_amount),
        mode: 'fiat',
        isHidden: hidden,
        variation: const AsyncData(null),
        onToggleVisibility: () {},
        onCycleMode: () {},
        freshness: freshness,
        importing: importing,
      ),
    ),
  ),
);

/// Nothing under the balance tells of a failure or offers a retry, in any
/// language.
void _expectNoFailureNorRetry() {
  for (final text in const [
    'Não foi possível atualizar o saldo',
    "Couldn't update the balance",
    'No se pudo actualizar el saldo',
    'Tentar de novo',
    'Try again',
    'Intentar de nuevo',
  ]) {
    expect(find.text(text), findsNothing, reason: text);
  }
  expect(find.byType(TextButton), findsNothing);
  expect(find.byIcon(Icons.sync_problem_rounded), findsNothing);
}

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

void main() {
  group('BalanceHeroView', () {
    testWidgets('stale data keeps the balance and tells its age', (
      tester,
    ) async {
      await tester.pumpWidget(_view(freshness: _stale));

      expect(find.text('8.908,47'), findsOneWidget);
      expect(find.text('Atualizado há 3 min'), findsOneWidget);
      _expectNoFailureNorRetry();
    });

    testWidgets('failed data keeps the balance and tells only its age', (
      tester,
    ) async {
      await tester.pumpWidget(_view(freshness: _failed));

      expect(find.text('8.908,47'), findsOneWidget);
      expect(find.text('Atualizado há 12 min'), findsOneWidget);
      _expectNoFailureNorRetry();
    });

    testWidgets('a hidden balance stays masked, and still tells the age of '
        'failed data', (tester) async {
      await tester.pumpWidget(_view(freshness: _failed, hidden: true));

      expect(find.text(balanceMask), findsOneWidget);
      expect(find.text('8.908,47'), findsNothing);
      expect(find.text('Atualizado há 12 min'), findsOneWidget);
      _expectNoFailureNorRetry();
    });

    testWidgets('a hidden balance stays masked, and still tells its age', (
      tester,
    ) async {
      await tester.pumpWidget(_view(freshness: _stale, hidden: true));

      expect(find.text(balanceMask), findsOneWidget);
      expect(find.text('8.908,47'), findsNothing);
      expect(find.text('Atualizado há 3 min'), findsOneWidget);
    });

    testWidgets('failed data with no sync time shows no note', (tester) async {
      // A failed boot, or a chain that failed before it ever synced.
      await tester.pumpWidget(_view(freshness: SyncFreshness.bootFailed));

      expect(find.text('8.908,47'), findsOneWidget);
      expect(find.textContaining('Atualizado'), findsNothing);
      expect(find.byIcon(Icons.schedule_rounded), findsNothing);
      _expectNoFailureNorRetry();
    });

    testWidgets('from an hour on, the age is in hours', (tester) async {
      await tester.pumpWidget(
        _view(
          freshness: const SyncFreshness(
            SyncFreshnessLevel.failed,
            age: Duration(minutes: 135),
          ),
        ),
      );

      expect(find.text('Atualizado há 2 h'), findsOneWidget);
      _expectNoFailureNorRetry();
    });

    testWidgets('fresh data and an opening wallet show no note', (
      tester,
    ) async {
      await tester.pumpWidget(
        _view(freshness: const SyncFreshness(SyncFreshnessLevel.fresh)),
      );
      expect(find.textContaining('Atualizado'), findsNothing);
      _expectNoFailureNorRetry();

      await tester.pumpWidget(_view(freshness: SyncFreshness.pending));
      await tester.pumpAndSettle();
      expect(find.textContaining('Atualizado'), findsNothing);
      _expectNoFailureNorRetry();
    });

    testWidgets('speaks English and Spanish', (tester) async {
      await tester.pumpWidget(
        _view(freshness: _failed, locale: const Locale('en')),
      );
      expect(find.text('Updated 12 min ago'), findsOneWidget);
      _expectNoFailureNorRetry();

      await tester.pumpWidget(
        _view(freshness: _stale, locale: const Locale('es')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Actualizado hace 3 min'), findsOneWidget);

      await tester.pumpWidget(
        _view(freshness: _failed, locale: const Locale('es')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Actualizado hace 12 min'), findsOneWidget);
      _expectNoFailureNorRetry();
    });
  });

  testWidgets('while the Liquid history is imported, the note tells how far '
      'that is, and not the age', (tester) async {
    const importing = SyncProgress(
      SyncStep.transactions,
      done: 3200,
      total: 15000,
    );
    for (final hidden in [false, true]) {
      await tester.pumpWidget(
        _view(freshness: _stale, hidden: hidden, importing: importing),
      );
      expect(
        find.text('Importando a Liquid\nBaixando transações: 3.200 de 15.000'),
        findsOneWidget,
      );
      expect(find.textContaining('Atualizado'), findsNothing);
      _expectNoFailureNorRetry();
    }

    await tester.pumpWidget(_view(freshness: _stale));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('Importando'), findsNothing);
    expect(find.text('Atualizado há 3 min'), findsOneWidget);
  });

  testWidgets('the home looks at the import only while one may run', (
    tester,
  ) async {
    Future<void> home(SyncState sync) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        _homeHero(
          clock: FakeClock(),
          sync: sync,
          firstSync: const SyncProgress(SyncStep.addresses, done: 400),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    final note = find.textContaining('400 verificados');
    // The first sync of the wallet.
    await home(SyncState(phase: SyncPhase.running, perChain: const {}));
    expect(note, findsOneWidget);
    // It went on past the time of a sync.
    await home(
      SyncState(
        phase: SyncPhase.cooling,
        perChain: const {},
        importingChains: const {ChainId.liquid},
      ),
    );
    expect(note, findsOneWidget);
    // No Liquid import: nothing to look at.
    await home(
      SyncState(
        phase: SyncPhase.cooling,
        perChain: const {},
        importingChains: const {ChainId.bitcoin},
      ),
    );
    expect(note, findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('the home hero reads the freshness of the sync: past 10 min it '
      'still tells only the age, with the balance hidden', (tester) async {
    final clock = FakeClock();
    final sync = SyncState(
      phase: SyncPhase.cooling,
      perChain: const {},
      lastSuccessAtByChain: {
        ChainId.liquid: clock.now(),
        ChainId.bitcoin: clock.now().subtract(const Duration(minutes: 11)),
      },
    );

    await tester.pumpWidget(_homeHero(clock: clock, sync: sync));
    await tester.pump();
    await tester.pump();
    // The note grows in.
    await tester.pump(const Duration(milliseconds: 500));

    // Bitcoin last synced 11 min ago: the total failed, and stays hidden.
    expect(find.text(balanceMask), findsOneWidget);
    expect(find.text('Atualizado há 11 min'), findsOneWidget);
    _expectNoFailureNorRetry();

    // An hour later, still only the age.
    clock.advance(const Duration(minutes: 60));
    await tester.pump(const Duration(minutes: 1));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Atualizado há 1 h'), findsOneWidget);
    _expectNoFailureNorRetry();

    // No timer left behind.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('the home hero shows no note for a wallet that never synced: '
      'a failed boot, or a chain that failed before its first sync', (
    tester,
  ) async {
    final clock = FakeClock();
    await tester.pumpWidget(
      _homeHero(
        clock: clock,
        phase: AppPhase.error,
        sync: SyncState(phase: SyncPhase.idle, perChain: const {}),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text(balanceMask), findsOneWidget);
    expect(find.textContaining('Atualizado'), findsNothing);
    _expectNoFailureNorRetry();

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      _homeHero(
        clock: clock,
        sync: SyncState(
          phase: SyncPhase.cooling,
          perChain: const {},
          lastSuccessAtByChain: {
            ChainId.liquid: clock.now().subtract(const Duration(minutes: 20)),
          },
          failedChains: const {ChainId.bitcoin},
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text(balanceMask), findsOneWidget);
    expect(find.textContaining('Atualizado'), findsNothing);
    _expectNoFailureNorRetry();

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('the home hero tells the age of the balance only past 3 min, '
      'also with the balance hidden', (tester) async {
    final clock = FakeClock();
    final sync = SyncState(
      phase: SyncPhase.cooling,
      perChain: const {},
      lastSuccessAtByChain: {
        ChainId.liquid: clock.now(),
        ChainId.bitcoin: clock.now().subtract(
          const Duration(minutes: 2, seconds: 30),
        ),
      },
    );

    await tester.pumpWidget(_homeHero(clock: clock, sync: sync));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // 2 min 30 s: one late tick says nothing.
    expect(find.text(balanceMask), findsOneWidget);
    expect(find.textContaining('Atualizado'), findsNothing);

    // 3 min 1 s: the age shows, and the balance stays masked.
    clock.advance(const Duration(seconds: 31));
    await tester.pump(const Duration(seconds: 31));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text(balanceMask), findsOneWidget);
    expect(find.text('Atualizado há 3 min'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });
}

/// The hero of the home on a wallet in [phase] whose chains synced as
/// [sync] says, with the balance hidden.
Widget _homeHero({
  required FakeClock clock,
  required SyncState sync,
  AppPhase phase = AppPhase.ready,
  SyncProgress? firstSync,
}) => ProviderScope(
  overrides: [
    appStateProvider.overrideWith(
      (ref) => Stream.value(AppState(phase: phase)),
    ),
    syncStateProvider.overrideWith((ref) => Stream.value(sync)),
    liquidFirstSyncProvider.overrideWith((ref) => Stream.value(firstSync)),
    clockProvider.overrideWithValue(clock),
    allBalancesProvider.overrideWith(
      (ref) async => {Asset.btc: BigInt.from(100000000)},
    ),
    seededPrices({Asset.btc: 500000}),
    currencyControllerProvider.overrideWith((ref) => _FakeCurrency()),
    isVisibleProvider.overrideWith((ref) => _FakeVisibility(true)),
    walletDisplayModeProvider.overrideWith((ref) => WalletDisplayMode.fiat),
    totalWalletVariationProvider.overrideWithValue(AsyncValue.data(right(0.0))),
  ],
  child: MaterialApp.router(
    locale: const Locale('pt'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    theme: ThemeData.dark().copyWith(extensions: const [AppExtraColors.dark]),
    routerConfig: GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const Scaffold(
            body: Padding(padding: EdgeInsets.all(20), child: BalanceHero()),
          ),
        ),
      ],
    ),
  ),
);
