import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/app/lifecycle/app_state.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/features/sync/data/sync_supervisor.dart';
import 'package:mooze_mobile/features/sync/domain/sync_freshness.dart';
import 'package:mooze_mobile/features/sync/domain/sync_state.dart';
import 'package:mooze_mobile/features/sync/presentation/providers/sync_supervisor_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/balance_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/visibility_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/wallet_display_mode_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/wallet_total_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/balance_hero.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/authentication/providers/ensure_auth_session_provider.dart';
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
  VoidCallback? onRetry,
  Locale locale = const Locale('pt'),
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
        onRetrySync: onRetry ?? () {},
      ),
    ),
  ),
);

class _MockSupervisor extends Mock implements SyncSupervisor {}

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
      expect(find.text('Tentar de novo'), findsNothing);
    });

    testWidgets('failed data keeps the balance and offers to try again', (
      tester,
    ) async {
      var retries = 0;
      await tester.pumpWidget(
        _view(freshness: _failed, onRetry: () => retries++),
      );

      expect(find.text('8.908,47'), findsOneWidget);
      expect(find.text('Não foi possível atualizar o saldo'), findsOneWidget);
      expect(find.text('Atualizado há 12 min'), findsOneWidget);

      await tester.tap(find.text('Tentar de novo'));
      expect(retries, 1);
    });

    testWidgets('a hidden balance stays masked, and still tells that it '
        'failed', (tester) async {
      await tester.pumpWidget(_view(freshness: _failed, hidden: true));

      expect(find.text(balanceMask), findsOneWidget);
      expect(find.text('8.908,47'), findsNothing);
      expect(find.text('Não foi possível atualizar o saldo'), findsOneWidget);
      expect(find.text('Tentar de novo'), findsOneWidget);
    });

    testWidgets('a hidden balance stays masked, and still tells its age', (
      tester,
    ) async {
      await tester.pumpWidget(_view(freshness: _stale, hidden: true));

      expect(find.text(balanceMask), findsOneWidget);
      expect(find.text('8.908,47'), findsNothing);
      expect(find.text('Atualizado há 3 min'), findsOneWidget);
    });

    testWidgets('a failed boot shows no age', (tester) async {
      await tester.pumpWidget(_view(freshness: SyncFreshness.bootFailed));

      expect(find.text('Não foi possível atualizar o saldo'), findsOneWidget);
      expect(find.textContaining('Atualizado'), findsNothing);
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
    });

    testWidgets('fresh data and an opening wallet show no note', (
      tester,
    ) async {
      await tester.pumpWidget(
        _view(freshness: const SyncFreshness(SyncFreshnessLevel.fresh)),
      );
      expect(find.textContaining('Atualizado'), findsNothing);
      expect(find.text('Tentar de novo'), findsNothing);

      await tester.pumpWidget(_view(freshness: SyncFreshness.pending));
      await tester.pumpAndSettle();
      expect(find.textContaining('Atualizado'), findsNothing);
      expect(find.text('Tentar de novo'), findsNothing);
    });

    testWidgets('speaks English and Spanish', (tester) async {
      await tester.pumpWidget(
        _view(freshness: _failed, locale: const Locale('en')),
      );
      expect(find.text("Couldn't update the balance"), findsOneWidget);
      expect(find.text('Updated 12 min ago'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);

      await tester.pumpWidget(
        _view(freshness: _stale, locale: const Locale('es')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Actualizado hace 3 min'), findsOneWidget);

      await tester.pumpWidget(
        _view(freshness: _failed, locale: const Locale('es')),
      );
      await tester.pumpAndSettle();
      expect(find.text('No se pudo actualizar el saldo'), findsOneWidget);
      expect(find.text('Intentar de nuevo'), findsOneWidget);
    });
  });

  testWidgets('the home hero reads the freshness of the sync, and its retry '
      'asks the supervisor and checks the session again', (tester) async {
    final clock = FakeClock();
    final supervisor = _MockSupervisor();
    when(() => supervisor.retryNow()).thenAnswer((_) async {});
    var sessionChecks = 0;
    final sync = SyncState(
      phase: SyncPhase.cooling,
      perChain: const {},
      lastSuccessAtByChain: {
        ChainId.liquid: clock.now(),
        ChainId.bitcoin: clock.now().subtract(const Duration(minutes: 11)),
      },
    );

    await tester.pumpWidget(
      _homeHero(
        clock: clock,
        sync: sync,
        supervisor: supervisor,
        overrides: [
          ensureAuthSessionProvider.overrideWith((ref) async {
            sessionChecks++;
            return false;
          }),
        ],
      ),
    );
    await tester.pump();
    await tester.pump();
    // The note grows in.
    await tester.pump(const Duration(milliseconds: 500));

    // Bitcoin last synced 11 min ago: the total failed, and stays hidden.
    expect(find.text(balanceMask), findsOneWidget);
    expect(find.text('Não foi possível atualizar o saldo'), findsOneWidget);
    expect(find.text('Atualizado há 11 min'), findsOneWidget);

    // The session was checked at the start, as the home does.
    final container = ProviderScope.containerOf(
      tester.element(find.byType(BalanceHero)),
    );
    await container.read(ensureAuthSessionProvider.future);
    expect(sessionChecks, 1);

    await tester.tap(find.text('Tentar de novo'));
    await tester.pump();
    verify(() => supervisor.retryNow()).called(1);
    expect(sessionChecks, 2, reason: 'as the retry of the status island');

    // No timer left behind.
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

    await tester.pumpWidget(
      _homeHero(clock: clock, sync: sync, supervisor: _MockSupervisor()),
    );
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

/// The hero of the home on an open wallet whose chains synced as [sync]
/// says, with the balance hidden.
Widget _homeHero({
  required FakeClock clock,
  required SyncState sync,
  required SyncSupervisor supervisor,
  List<Override> overrides = const [],
}) => ProviderScope(
  overrides: [
    ...overrides,
    appStateProvider.overrideWith(
      (ref) => Stream.value(const AppState(phase: AppPhase.ready)),
    ),
    syncStateProvider.overrideWith((ref) => Stream.value(sync)),
    clockProvider.overrideWithValue(clock),
    syncSupervisorProvider.overrideWithValue(supervisor),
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
