import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart' hide State;
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/app/lifecycle/app_lifecycle_controller.dart';
import 'package:mooze_mobile/app/lifecycle/app_state.dart';
import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/sync_progress.dart';
import 'package:mooze_mobile/domain/failures/failure.dart';
import 'package:mooze_mobile/features/boot/domain/boot_state.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/wallet_import_loading/wallet_import_loading_screen.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/wallet_import_loading/widgets/opening_scene.dart';
import 'package:mooze_mobile/features/sync/domain/sync_state.dart';
import 'package:mooze_mobile/features/sync/presentation/providers/first_sync_provider.dart';
import 'package:mooze_mobile/features/wallet/domain/usecases/delete_wallet.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/guided_tour/guided_tour_due.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../shared/widgets/motion/motion_test_helpers.dart';
import 'setup_test_app.dart';

/// A lifecycle controller whose starts the test settles by hand.
class _FakeLifecycle implements AppLifecycleController {
  final _states = StreamController<AppState>.broadcast();
  AppState _current = const AppState(phase: AppPhase.uninitialized);

  /// One completer per call to [start].
  final starts = <Completer<Either<Failure, AppState>>>[];

  @override
  Stream<AppState> get state => _states.stream;

  @override
  AppState get currentState => _current;

  @override
  Future<Either<Failure, AppState>> start() {
    final start = Completer<Either<Failure, AppState>>();
    starts.add(start);
    return start.future;
  }

  void _emit(AppState state) {
    _current = state;
    _states.add(state);
  }

  /// The wallet opens.
  void open() {
    const ready = AppState(phase: AppPhase.ready);
    _emit(ready);
    starts.last.complete(const Right(ready));
  }

  /// The start fails with [message].
  void fail(String message) {
    final failure = BootFailure(message, phase: 'connectingServices');
    _emit(AppState(phase: AppPhase.error, failure: failure));
    starts.last.complete(Left(failure));
  }

  /// There is no phrase on the device.
  void needsSetup() {
    const state = AppState(phase: AppPhase.needsSetup);
    _emit(state);
    starts.last.complete(const Right(state));
  }

  @override
  Future<void> shutdown() async {}

  @override
  Future<Either<Failure, DeleteWalletResult>> deleteWalletAndReimport() async =>
      const Right(DeleteWalletResult.complete());

  @override
  Future<void> dispose() => _states.close();
}

void main() {
  final t = lookupAppLocalizations(const Locale('pt'));
  late _FakeLifecycle lifecycle;
  late StreamController<BootState> boot;
  late StreamController<SyncState> sync;
  late StreamController<SyncProgress?> firstSync;
  late OpenedRoutes opened;
  late List<String> haptics;

  setUp(() {
    lifecycle = _FakeLifecycle();
    boot = StreamController<BootState>.broadcast();
    sync = StreamController<SyncState>.broadcast();
    firstSync = StreamController<SyncProgress?>.broadcast();
    opened = OpenedRoutes();
    haptics = [];
  });

  tearDown(() async {
    await boot.close();
    await sync.close();
    await firstSync.close();
  });

  Future<void> open(WidgetTester tester, {AppAuthState? auth}) async {
    usePhoneSize(tester);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        haptics.add(call.arguments as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      setupTestApp(
        router: GoRouter(
          initialLocation: '/setup/wallet-import-loading',
          routes: [
            GoRoute(
              path: '/setup/wallet-import-loading',
              builder: (_, _) => const WalletImportLoadingScreen(),
            ),
            opened.stub('/home'),
            opened.stub('/setup/first-access'),
            opened.stub('/settings/security'),
          ],
        ),
        overrides: [
          if (auth != null) appAuthStateProvider.overrideWithValue(auth),
          sharedPreferencesProvider.overrideWithValue(prefs),
          appLifecycleControllerProvider.overrideWith((ref) async => lifecycle),
          bootStateProvider.overrideWith((ref) => boot.stream),
          syncStateProvider.overrideWith((ref) => sync.stream),
          liquidFirstSyncProvider.overrideWith((ref) => firstSync.stream),
        ],
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Future<void> bootPhase(WidgetTester tester, BootPhase phase) async {
    boot.add(BootState(phase: phase));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> synced(WidgetTester tester, Set<ChainId> chains) async {
    sync.add(
      SyncState(
        phase: SyncPhase.running,
        perChain: const {},
        firstSyncedChains: chains,
      ),
    );
    await tester.pump();
  }

  OpeningMotion motion(WidgetTester tester) =>
      tester.widget<OpeningScene>(find.byType(OpeningScene)).motion;

  /// Pumps small steps until the home opens. Returns the last motion of
  /// the scene, the time it took, when the burst ended, and whether the
  /// burst ever played while a coin was still flying in.
  Future<
    ({
      OpeningMotion last,
      Duration elapsed,
      Duration? burstEnd,
      bool burstBeforeLanding,
    })
  >
  untilHome(WidgetTester tester) async {
    const step = Duration(milliseconds: 50);
    var last = motion(tester);
    var elapsed = Duration.zero;
    Duration? burstEnd;
    var burstBeforeLanding = false;
    while (opened.last != '/home' && elapsed < const Duration(seconds: 10)) {
      if (find.byType(OpeningScene).evaluate().isNotEmpty) {
        last = motion(tester);
        if (last.finale > 0 &&
            Asset.values.any((asset) => (last.arrivals[asset] ?? 0) < 1)) {
          burstBeforeLanding = true;
        }
        if (last.finale == 1) burstEnd ??= elapsed;
      }
      await tester.pump(step);
      elapsed += step;
    }
    expect(opened.last, '/home');
    return (
      last: last,
      elapsed: elapsed,
      burstEnd: burstEnd,
      burstBeforeLanding: burstBeforeLanding,
    );
  }

  testWidgets('the steps show as a caption and a track, with no technical '
      'text', (tester) async {
    await open(tester);
    expect(find.text(t.wallet_open_step_opening), findsOneWidget);
    expect(lifecycle.starts, hasLength(1));

    await bootPhase(tester, BootPhase.initializingDatabase);
    await bootPhase(tester, BootPhase.loadingCredentials);
    expect(find.text(t.wallet_open_step_opening), findsOneWidget);

    await bootPhase(tester, BootPhase.connectingServices);
    expect(find.text(t.wallet_open_step_connecting), findsOneWidget);
    expect(motion(tester).ring, greaterThan(0));

    for (final technical in [
      t.wallet_import_phase_platform,
      t.wallet_import_phase_database,
      t.wallet_import_phase_credentials,
      t.wallet_import_phase_authenticating,
    ]) {
      expect(find.text(technical), findsNothing);
    }
  });

  testWidgets('the coins fly in as their chains sync, and the home opens '
      'once Liquid has synced', (tester) async {
    await open(tester);
    await bootPhase(tester, BootPhase.connectingServices);
    lifecycle.open();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(t.wallet_open_step_syncing), findsOneWidget);

    await synced(tester, {ChainId.bitcoin});
    // The coin starts on the next frame, then flies.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(motion(tester).arrivals[Asset.btc], greaterThan(0));
    expect(motion(tester).arrivals[Asset.usdt] ?? 0, 0);
    // Bitcoin alone does not end the opening: it waits for Liquid.
    expect(find.text(t.wallet_open_step_syncing), findsOneWidget);
    expect(find.text(t.wallet_open_step_done), findsNothing);
    expect(opened.last, isNull);

    await synced(tester, {ChainId.bitcoin, ChainId.liquid});
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(t.wallet_open_step_done), findsOneWidget);
    expect(motion(tester).arrivals[Asset.usdt], greaterThan(0));
    expect(opened.last, isNull);

    final ending = await untilHome(tester);
    expect(ending.last.finale, 1);
    // One haptic, with the burst.
    expect(haptics, ['HapticFeedbackType.lightImpact']);
  });

  testWidgets('the end of the opening asks for the tour of the home, the '
      'first look at the new wallet', (tester) async {
    await open(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(WalletImportLoadingScreen)),
    );
    await bootPhase(tester, BootPhase.connectingServices);
    lifecycle.open();
    await tester.pump();
    await synced(tester, {ChainId.bitcoin, ChainId.liquid});
    expect(container.read(guidedTourDueProvider(GuidedTourIds.home)), isFalse);

    await untilHome(tester);

    expect(container.read(guidedTourDueProvider(GuidedTourIds.home)), isTrue);
  });

  testWidgets('a fast opening still plays its whole ending: every coin '
      'lands and the burst plays before the home opens', (tester) async {
    await open(tester);
    lifecycle.open();
    await tester.pump();
    await synced(tester, {ChainId.bitcoin, ChainId.liquid});
    await tester.pump();

    final ending = await untilHome(tester);
    for (final asset in Asset.values) {
      expect(ending.last.arrivals[asset], 1, reason: asset.name);
    }
    expect(ending.last.finale, 1);
    expect(ending.burstBeforeLanding, isFalse);
    // The screen opened about two frames before the wallet did.
    expect(
      ending.elapsed,
      greaterThanOrEqualTo(
        WalletImportLoadingScreen.minimumShow -
            const Duration(milliseconds: 100),
      ),
    );
  });

  testWidgets('a failed start retries by itself, and says so', (tester) async {
    await open(tester);

    lifecycle.fail('all chain services failed: liquid connect timeout');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(t.wallet_open_retrying), findsOneWidget);
    expect(find.text(t.wallet_open_error_title), findsNothing);

    await tester.pump(WalletImportLoadingScreen.retryDelay);
    expect(lifecycle.starts, hasLength(2));

    lifecycle.open();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(t.wallet_open_step_syncing), findsOneWidget);
  });

  testWidgets('after three failed starts, a panel explains a connection '
      'problem, and its button starts again', (tester) async {
    await open(tester);
    for (var attempt = 1; attempt <= 3; attempt++) {
      lifecycle.fail('all chain services failed: liquid connect timeout');
      await tester.pump();
      if (attempt < 3) {
        await tester.pump(WalletImportLoadingScreen.retryDelay * attempt);
      }
    }
    await tester.pump(const Duration(milliseconds: 300));

    expect(lifecycle.starts, hasLength(3));
    expect(find.text(t.wallet_open_error_title), findsOneWidget);
    expect(find.text(t.wallet_open_error_connection), findsOneWidget);

    await tester.tap(find.text(t.common_retry));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(lifecycle.starts, hasLength(4));
    expect(find.text(t.wallet_open_error_title), findsNothing);
  });

  testWidgets('another failure gets the general message', (tester) async {
    await open(tester);
    for (var attempt = 1; attempt <= 3; attempt++) {
      lifecycle.fail('database open failed: disk full');
      await tester.pump();
      if (attempt < 3) {
        await tester.pump(WalletImportLoadingScreen.retryDelay * attempt);
      }
    }
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text(t.wallet_open_error_generic), findsOneWidget);
  });

  testWidgets('a missing phrase sends the user to import the wallet again', (
    tester,
  ) async {
    await open(tester);
    lifecycle.needsSetup();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(lifecycle.starts, hasLength(1));
    expect(find.text(t.wallet_open_error_missing), findsOneWidget);
    await tester.tap(find.text(t.wallet_open_import_again));
    await tester.pump();
    await tester.pump();
    expect(opened.last, '/setup/first-access');
  });

  testWidgets('long past the least time of the screen, "All set" still stays '
      'for a beat after the burst', (tester) async {
    await open(tester);
    lifecycle.open();
    await tester.pump();
    await tester.pump(const Duration(seconds: 30));
    await synced(tester, {ChainId.bitcoin, ChainId.liquid});

    final ending = await untilHome(tester);
    expect(ending.last.finale, 1);
    expect(ending.burstBeforeLanding, isFalse);
    expect(
      ending.elapsed - ending.burstEnd!,
      greaterThanOrEqualTo(
        WalletImportLoadingScreen.doneHold - const Duration(milliseconds: 50),
      ),
    );
  });

  /// The end of an opening without the Liquid balances: it says so, long
  /// enough to be read, with no burst.
  Future<void> expectPartialEnding(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(t.wallet_open_step_partial), findsOneWidget);
    expect(find.text(t.wallet_open_partial_hint), findsOneWidget);
    expect(find.text(t.wallet_open_step_done), findsNothing);
    final ending = await untilHome(tester);
    expect(ending.last.finale, 0);
    expect(
      ending.elapsed,
      greaterThanOrEqualTo(
        WalletImportLoadingScreen.partialHold -
            const Duration(milliseconds: 400),
      ),
    );
    expect(haptics, isEmpty);
  }

  testWidgets('when the balances give no sign for too long, the home opens, '
      'and nothing says that all is set', (tester) async {
    await open(tester);
    lifecycle.open();
    await tester.pump();

    await tester.pump(WalletImportLoadingScreen.syncPatience);
    await expectPartialEnding(tester);
  });

  testWidgets('when Liquid does not sync, the home opens, and nothing says '
      'that all is set', (tester) async {
    await open(tester);
    lifecycle.open();
    await tester.pump();
    sync.add(
      SyncState(
        phase: SyncPhase.cooling,
        perChain: const {},
        lastSuccessAt: DateTime(2027),
        firstSyncedChains: const {ChainId.bitcoin},
        failedChains: const {ChainId.liquid},
      ),
    );
    await tester.pump();
    await expectPartialEnding(tester);
  });

  Future<void> importing(WidgetTester tester, SyncProgress? progress) async {
    firstSync.add(progress);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// A refresh ended, and the import of Liquid goes on.
  final goesOn = SyncState(
    phase: SyncPhase.cooling,
    perChain: const {},
    lastSuccessAt: DateTime(2027),
    firstSyncedChains: const {ChainId.bitcoin},
    importingChains: const {ChainId.liquid},
  );

  testWidgets('a long import keeps the screen, which tells how far it is, '
      'until it ends', (tester) async {
    await open(tester);
    lifecycle.open();
    await tester.pump();
    const downloads = SyncProgress(
      SyncStep.transactions,
      done: 3200,
      total: 15000,
    );
    await importing(tester, downloads);
    // Most imports end before anyone could read it.
    expect(find.text('Baixando transações: 3.200 de 15.000'), findsNothing);
    await tester.pump(WalletImportLoadingScreen.slowAfter);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Baixando transações: 3.200 de 15.000'), findsOneWidget);
    expect(find.text(t.wallet_import_keep_open), findsOneWidget);

    sync.add(goesOn);
    for (final (progress, text) in [
      (
        const SyncProgress(SyncStep.addresses, done: 1400),
        'Procurando seus endereços: 1.400 verificados',
      ),
      (
        const SyncProgress(SyncStep.opening, done: 15000),
        'Abrindo os valores de 15.000 transações',
      ),
      (const SyncProgress(SyncStep.saving), 'Salvando neste aparelho'),
      (
        const SyncProgress(SyncStep.saving, done: 9000, total: 15003),
        'Salvando neste aparelho: 9.000 de 15.003',
      ),
    ]) {
      await importing(tester, progress);
      // Twice the patience of the screen, in a step that takes long.
      await tester.pump(WalletImportLoadingScreen.syncPatience);
      await tester.pump(WalletImportLoadingScreen.syncPatience);
      expect(find.text(text), findsOneWidget);
    }
    expect(opened.last, isNull);

    await synced(tester, {ChainId.bitcoin, ChainId.liquid});
    final ending = await untilHome(tester);
    expect(ending.last.finale, 1);
  });

  testWidgets('the user may open the home while the import goes on', (
    tester,
  ) async {
    await open(tester);
    lifecycle.open();
    await tester.pump();
    expect(find.text(t.wallet_import_open_now), findsNothing);
    await tester.pump(WalletImportLoadingScreen.slowAfter);
    await importing(tester, const SyncProgress(SyncStep.addresses, done: 1400));

    await tester.tap(find.text(t.wallet_import_open_now));
    await tester.pump();
    await tester.pump();
    expect(opened.last, '/home');
  });

  testWidgets('an import that fails opens the home, and nothing says that all '
      'is set', (tester) async {
    await open(tester);
    lifecycle.open();
    await tester.pump();
    await importing(tester, const SyncProgress(SyncStep.addresses, done: 20));
    sync.add(goesOn);
    await tester.pump(WalletImportLoadingScreen.syncPatience);
    expect(opened.last, isNull);

    await importing(tester, null);
    sync.add(
      goesOn.copyWith(
        importingChains: const {},
        failedChains: const {ChainId.liquid},
      ),
    );
    await tester.pump();
    await expectPartialEnding(tester);
  });

  testWidgets('a long first opening says that it takes longer the first '
      'time', (tester) async {
    await open(tester);
    await tester.pump(WalletImportLoadingScreen.slowAfter);
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text(t.wallet_open_hint_slow), findsOneWidget);
  });

  testWidgets('with reduced motion, nothing moves, and the home opens at '
      'once', (tester) async {
    reduceMotion(tester);
    await open(tester);
    expect(tester.binding.hasScheduledFrame, isFalse);

    lifecycle.open();
    await tester.pump();
    await synced(tester, {ChainId.liquid});
    await tester.pump();
    expect(motion(tester).arrivals[Asset.lbtc], 1);
    expect(opened.last, '/home');
  });

  testWidgets('a location kept before the PIN opens at the end, in place of '
      'the home, and only once', (tester) async {
    reduceMotion(tester);
    // A wallet of an earlier installation: a navigation asked for a page
    // before its PIN, which was then confirmed.
    final auth = AppAuthState()
      ..lock()
      ..rememberPendingLocation('/settings/security')
      ..authenticate()
      ..openPreviousWallet();
    await open(tester, auth: auth);

    lifecycle.open();
    await tester.pump();
    await synced(tester, {ChainId.liquid});
    await tester.pump();

    expect(opened.last, '/settings/security');
    expect(auth.takePendingLocation(), isNull);
    expect(auth.finishingOnboarding, isFalse);
  });
}
