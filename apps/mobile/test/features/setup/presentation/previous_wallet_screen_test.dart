import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/app/lifecycle/app_lifecycle_controller.dart';
import 'package:mooze_mobile/app/lifecycle/app_state.dart';
import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/app/session/previous_install.dart';
import 'package:mooze_mobile/domain/failures/failure.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/delete_authorization_provider.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/wallet_deleting/wallet_deleting_screen.dart';
import 'package:mooze_mobile/features/setup/di/providers/pin_setup_repository_provider.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/pin_setup/verify_pin_screen.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/previous_wallet/previous_wallet_screen.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/previous_wallet/widgets/found_wallet_scene.dart';
import 'package:mooze_mobile/features/setup/routes.dart';
import 'package:mooze_mobile/features/wallet/domain/usecases/delete_wallet.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/authentication/providers.dart';
import 'package:mooze_mobile/shared/authentication/providers/biometric_service_provider.dart';
import 'package:mooze_mobile/shared/authentication/services/session_manager_service.dart';
import 'package:mooze_mobile/shared/key_management/pin/pin_lockout.dart';
import 'package:mooze_mobile/shared/key_management/pin/pin_service.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';
import 'package:mooze_mobile/shared/key_management/providers/key_store_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/pin_service_provider.dart';
import 'package:mooze_mobile/shared/key_management/store/key_store.dart';
import 'package:mooze_mobile/shared/key_management/store/mnemonic_store_impl.dart';
import 'package:mooze_mobile/shared/widgets/buttons/primary_button.dart';

import '../../../shared/authentication/fake_biometrics.dart';
import '../../../shared/widgets/motion/motion_test_helpers.dart';
import '../../../support/fake_pin_kdf.dart';
import '../../../support/memory_key_store.dart';
import '../../../support/pump_app.dart';

const _pin = '111111';
const _wrong = '222222';
const _phrase =
    'abandon abandon abandon abandon abandon abandon '
    'abandon abandon abandon abandon abandon about';

/// A lifecycle controller whose deletes the test settles by hand, and
/// that counts the boots it is asked for.
class _FakeLifecycle implements AppLifecycleController {
  final deletes = <Completer<Either<Failure, DeleteWalletResult>>>[];

  /// Calls to [start].
  int starts = 0;

  @override
  Future<Either<Failure, DeleteWalletResult>> deleteWalletAndReimport() {
    final delete = Completer<Either<Failure, DeleteWalletResult>>();
    deletes.add(delete);
    return delete.future;
  }

  @override
  Stream<AppState> get state => const Stream.empty();

  @override
  AppState get currentState => const AppState(phase: AppPhase.ready);

  @override
  Future<Either<Failure, AppState>> start() async {
    starts++;
    return Right(currentState);
  }

  @override
  Future<void> shutdown() async {}

  @override
  Future<void> dispose() async {}
}

class _MockSession extends Mock implements SessionManagerService {}

/// A secure storage whose PIN cannot be read.
class _UnreadablePin extends MemoryKeyStore {
  _UnreadablePin(super.initial);

  @override
  TaskEither<String, Option<String>> getKey(String key) =>
      key == PinService.hashKey ? TaskEither.left('locked') : super.getKey(key);
}

/// The removal route of the app: the wallet deletion.
GoRoute get _removingRoute => setupRoutes.whereType<GoRoute>().singleWhere(
  (route) => route.path == '/setup/previous-wallet/removing',
);

/// The PIN check route of the app.
GoRoute get _verifyRoute => setupRoutes.whereType<GoRoute>().singleWhere(
  (route) => route.path == '/setup/pin/verify',
);

void main() {
  final t = lookupAppLocalizations(const Locale('pt'));
  late MemoryKeyStore storage;
  late FakePinKdf kdf;
  late AppAuthState auth;
  late _FakeLifecycle lifecycle;
  late _MockSession session;

  setUp(() {
    storage = MemoryKeyStore({mnemonicKey: _phrase});
    kdf = FakePinKdf();
    // The splash found the wallet: it is locked.
    auth = AppAuthState()..lock();
    lifecycle = _FakeLifecycle();
    session = _MockSession();
    when(
      () => session.resetIdentity(),
    ).thenAnswer((_) => TaskEither.right(unit));
  });

  /// The PIN of the earlier installation, as its onboarding created it.
  Future<void> givenPin() async {
    final setup = ProviderContainer(
      overrides: [
        keyStoreProvider.overrideWithValue(storage),
        pinKdfProvider.overrideWithValue(kdf),
      ],
    );
    addTearDown(setup.dispose);
    final r = await setup
        .read(pinSetupRepositoryProvider)
        .createPin(_pin, authorization: const InitialPinSetup())
        .run();
    expect(r.isRight(), isTrue);
  }

  Future<TestApp> open(
    WidgetTester tester, {
    bool pending = true,
    KeyStore? keys,
  }) async {
    final app = await pumpApp(
      tester,
      home: const PreviousWalletScreen(),
      routes: [_verifyRoute, _removingRoute],
      stubs: const [
        '/home',
        '/setup/wallet-import-loading',
        '/setup/pin/new',
        '/setup/onboarding',
      ],
      preferences: {
        PreviousInstall.installIdKey: 'install-1',
        if (pending) PreviousInstall.walletPendingKey: true,
      },
      overrides: [
        keyStoreProvider.overrideWithValue(keys ?? storage),
        pinKdfProvider.overrideWithValue(kdf),
        biometricServiceProvider.overrideWithValue(
          FakeBiometrics(passcodeDevice),
        ),
        appAuthStateProvider.overrideWithValue(auth),
        appLifecycleControllerProvider.overrideWith((_) async => lifecycle),
        sessionManagerServiceProvider.overrideWithValue(session),
      ],
    );
    await app.settle(tester);
    return app;
  }

  bool pending(TestApp app) => app.read(previousInstallProvider).walletPending;

  /// The title, with its words in the brand color.
  Finder title() => find.text(
    '${t.previous_wallet_title}${t.previous_wallet_title_highlight}',
  );

  FoundWalletMotion sceneMotion(WidgetTester tester) =>
      tester.widget<FoundWalletScene>(find.byType(FoundWalletScene)).motion;

  Finder devicePasscode() =>
      find.textContaining(t.pin_use_device_password, findRichText: true);

  Future<void> enterPin(WidgetTester tester, String pin) async {
    for (final digit in pin.split('')) {
      await tester.tap(find.text(digit).last);
      await tester.pump();
    }
    await tester.tap(find.text(t.common_continue));
    await tester.pump(const Duration(milliseconds: 300));
  }

  bool confirmEnabled(WidgetTester tester) => tester
      .widget<PrimaryButton>(
        find.widgetWithText(PrimaryButton, t.previous_wallet_remove_confirm),
      )
      .isEnabled;

  /// Asks to remove the wallet, types the word and confirms it.
  Future<void> confirmRemoval(WidgetTester tester, TestApp app) async {
    await tester.tap(find.text(t.previous_wallet_remove));
    await app.settle(tester);
    await tester.enterText(
      find.byType(TextField),
      t.previous_wallet_remove_word,
    );
    await tester.pump();
    await tester.tap(find.text(t.previous_wallet_remove_confirm));
    await app.settle(tester);
  }

  testWidgets('it asks, and opens nothing by itself', (tester) async {
    await givenPin();
    final app = await open(tester);

    expect(title(), findsOneWidget);
    expect(find.text(t.previous_wallet_use), findsOneWidget);
    expect(find.text(t.previous_wallet_remove), findsOneWidget);
    expect(app.stubs.locations, isEmpty);
    expect(auth.status, AuthStatus.locked);
    expect(lifecycle.starts, 0);
    await app.close(tester);
  });

  testWidgets('the art plays its entrance once, sways, and comes to rest: '
      'no frame is left running', (tester) async {
    FoundWalletStage.debugReset();
    await givenPin();
    final app = await open(tester);

    expect(sceneMotion(tester).entrance, lessThan(1));
    // The entrance, then the sway forward and back: about 6 s.
    await app.settle(tester, frames: 70);
    expect(sceneMotion(tester), FoundWalletMotion.rest);
    expect(tester.binding.hasScheduledFrame, isFalse);

    // Back from the removal, the art is already at rest.
    await tester.tap(find.text(t.previous_wallet_remove));
    await app.settle(tester);
    await tester.tap(find.text(t.common_cancel));
    await tester.pump();
    expect(sceneMotion(tester), FoundWalletMotion.rest);
    await app.close(tester);
  });

  testWidgets('with reduced motion, the art is at rest from the start', (
    tester,
  ) async {
    FoundWalletStage.debugReset();
    reduceMotion(tester);
    await givenPin();
    final app = await open(tester);

    expect(sceneMotion(tester), FoundWalletMotion.rest);
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
    await app.close(tester);
  });

  testWidgets('the art is decorative: screen readers read the title', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await givenPin();
    final app = await open(tester);

    expect(
      tester
          .widget<ExcludeSemantics>(
            find
                .descendant(
                  of: find.byType(FoundWalletScene),
                  matching: find.byType(ExcludeSemantics),
                )
                .first,
          )
          .excluding,
      isTrue,
    );
    expect(
      find.bySemanticsLabel(
        '${t.previous_wallet_title}${t.previous_wallet_title_highlight}',
      ),
      findsOneWidget,
    );
    semantics.dispose();
    await app.close(tester);
  });

  testWidgets('using it takes the PIN of that wallet: a wrong one opens '
      'nothing and counts in the lockout, the right one starts its boot and '
      'opens the loading of the wallet', (tester) async {
    await givenPin();
    final app = await open(tester);

    await tester.tap(find.text(t.previous_wallet_use));
    await app.settle(tester);
    expect(find.byType(VerifyPinScreen), findsOneWidget);
    // The PIN of that wallet, never the device passcode: the reinstall put
    // its setting back at the default, on, whatever the owner chose.
    expect(devicePasscode(), findsNothing);

    await enterPin(tester, _wrong);
    await app.settle(tester);
    expect(app.stubs.locations, isEmpty);
    expect(auth.isAuthenticated, isFalse);
    expect(pending(app), isTrue);
    expect(lifecycle.starts, 0);
    expect((await app.read(pinServiceProvider).status()).failures, 1);

    await enterPin(tester, _pin);
    await app.settle(tester, frames: 30);
    // As a new wallet: the balances arrive on the loading, not on the home.
    expect(app.stubs.last, '/setup/wallet-import-loading');
    expect(app.stubs.locations, isNot(contains('/home')));
    expect(auth.isAuthenticated, isTrue);
    expect(auth.finishingOnboarding, isTrue);
    expect(pending(app), isFalse);
    expect(lifecycle.starts, 1);
    await app.close(tester);
  });

  testWidgets('leaving the PIN screen keeps the question', (tester) async {
    await givenPin();
    final app = await open(tester);

    await tester.tap(find.text(t.previous_wallet_use));
    await app.settle(tester);
    app.router.pop();
    await app.settle(tester);

    expect(title(), findsOneWidget);
    expect(pending(app), isTrue);
    expect(auth.isAuthenticated, isFalse);
    expect(lifecycle.starts, 0);
    await app.close(tester);
  });

  testWidgets('a confirmation without the PIN opens nothing', (tester) async {
    await givenPin();
    final app = await open(tester);

    await tester.tap(find.text(t.previous_wallet_use));
    await app.settle(tester);
    // As the PIN screen would without a stored PIN, which proves nothing.
    tester
        .widget<VerifyPinScreen>(find.byType(VerifyPinScreen))
        .onPinConfirmed();
    await app.settle(tester);

    expect(app.stubs.locations, isEmpty);
    expect(pending(app), isTrue);
    expect(lifecycle.starts, 0);
    await app.close(tester);
  });

  testWidgets('a wallet whose setup never ended goes on with a new PIN, and '
      'its boot starts', (tester) async {
    final app = await open(tester);

    await tester.tap(find.text(t.previous_wallet_use));
    await app.settle(tester);

    expect(app.stubs.last, '/setup/pin/new');
    expect(auth.status, AuthStatus.noWallet);
    expect(pending(app), isFalse);
    expect(lifecycle.starts, 1);
    await app.close(tester);
  });

  testWidgets('using it with a PIN the storage cannot read opens nothing', (
    tester,
  ) async {
    await givenPin();
    final app = await open(tester, keys: _UnreadablePin(storage.keys));

    await tester.tap(find.text(t.previous_wallet_use));
    await app.settle(tester);

    expect(find.text(t.error_authentication_failed), findsOneWidget);
    expect(find.byType(VerifyPinScreen), findsNothing);
    expect(app.stubs.locations, isEmpty);
    expect(pending(app), isTrue);
    expect(auth.status, AuthStatus.locked);
    expect(lifecycle.starts, 0);
    await app.close(tester);
  });

  testWidgets('removing it warns that funds without the phrase are lost, '
      'and takes the typed word', (tester) async {
    await givenPin();
    final app = await open(tester);

    await tester.tap(find.text(t.previous_wallet_remove));
    await app.settle(tester);

    expect(find.text(t.previous_wallet_remove_warning), findsOneWidget);
    expect(confirmEnabled(tester), isFalse);
    await tester.enterText(find.byType(TextField), 'remove');
    await tester.pump();
    expect(confirmEnabled(tester), isFalse);
    await tester.enterText(find.byType(TextField), ' remover ');
    await tester.pump();
    expect(confirmEnabled(tester), isTrue);

    // Cancel: back to the question, and the word is gone.
    await tester.tap(find.text(t.common_cancel));
    await app.settle(tester);
    expect(title(), findsOneWidget);
    expect(app.read(deleteAuthorizationProvider), isNull);
    await app.close(tester);
  });

  testWidgets('the typed word and the PIN of the wallet hand the deletion '
      'its token, and the deletion ends at the onboarding', (tester) async {
    await givenPin();
    final app = await open(tester);

    await confirmRemoval(tester, app);
    // The word alone deletes nothing: the PIN of that wallet comes first,
    // never the device passcode.
    expect(find.byType(VerifyPinScreen), findsOneWidget);
    expect(devicePasscode(), findsNothing);
    expect(find.byType(WalletDeletingScreen), findsNothing);
    expect(app.read(deleteAuthorizationProvider), isNull);
    expect(lifecycle.deletes, isEmpty);

    await enterPin(tester, _pin);
    await app.settle(tester, frames: 30);

    expect(find.byType(WalletDeletingScreen), findsOneWidget);
    expect(find.byType(VerifyPinScreen), findsNothing);
    expect(lifecycle.deletes, hasLength(1));
    // The PIN proved the removal: it opened nothing.
    expect(auth.status, AuthStatus.locked);
    lifecycle.deletes.single.complete(
      const Right(DeleteWalletResult.complete()),
    );
    for (var i = 0; i < 400 && app.stubs.last == null; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    expect(app.stubs.last, '/setup/onboarding');
    expect(auth.status, AuthStatus.noWallet);
    expect(auth.isAuthenticated, isFalse);
    // Removing the wallet never opened it.
    expect(lifecycle.starts, 0);
    await app.close(tester);
  });

  testWidgets('a wrong PIN removes nothing and counts in the lockout; the '
      'warning and the typed word stay', (tester) async {
    await givenPin();
    final app = await open(tester);

    await confirmRemoval(tester, app);
    await enterPin(tester, _wrong);
    await app.settle(tester);

    expect(find.byType(WalletDeletingScreen), findsNothing);
    expect(lifecycle.deletes, isEmpty);
    expect(app.read(deleteAuthorizationProvider), isNull);
    expect(auth.isAuthenticated, isFalse);
    expect(pending(app), isTrue);
    expect((await app.read(pinServiceProvider).status()).failures, 1);

    app.router.pop();
    await app.settle(tester);
    expect(find.text(t.previous_wallet_remove_warning), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      t.previous_wallet_remove_word,
    );
    expect(confirmEnabled(tester), isTrue);
    await app.close(tester);
  });

  testWidgets('under the lockout no PIN is checked and nothing is removed; '
      'the recovery phrase is the way back', (tester) async {
    await givenPin();
    storage.keys[PinService.lockoutKey] = const PinLockout(
      failures: pinHardLockFailures,
      hardLocked: true,
    ).encode();
    final app = await open(tester);

    await confirmRemoval(tester, app);
    expect(find.text(t.pin_hard_locked), findsOneWidget);
    expect(find.text(t.pin_recover_action), findsOneWidget);
    final verifies = kdf.verifies;
    await enterPin(tester, _pin);
    await app.settle(tester);

    expect(kdf.verifies, verifies);
    expect(find.byType(WalletDeletingScreen), findsNothing);
    expect(lifecycle.deletes, isEmpty);
    expect(app.read(deleteAuthorizationProvider), isNull);
    expect(auth.isAuthenticated, isFalse);
    await app.close(tester);
  });

  testWidgets('a wallet whose setup never set a PIN is removed on the typed '
      'word alone', (tester) async {
    final app = await open(tester);

    await confirmRemoval(tester, app);

    expect(find.byType(VerifyPinScreen), findsNothing);
    expect(find.byType(WalletDeletingScreen), findsOneWidget);
    expect(lifecycle.deletes, hasLength(1));
    await app.close(tester);
  });

  testWidgets('a PIN the storage cannot read removes nothing', (tester) async {
    await givenPin();
    final app = await open(tester, keys: _UnreadablePin(storage.keys));

    await confirmRemoval(tester, app);

    expect(find.text(t.error_authentication_failed), findsOneWidget);
    expect(find.byType(VerifyPinScreen), findsNothing);
    expect(find.byType(WalletDeletingScreen), findsNothing);
    expect(app.read(deleteAuthorizationProvider), isNull);
    expect(lifecycle.deletes, isEmpty);
    await app.close(tester);
  });

  testWidgets('a removal confirmed without the PIN removes nothing', (
    tester,
  ) async {
    await givenPin();
    final app = await open(tester);

    await confirmRemoval(tester, app);
    // As the PIN screen would without a stored PIN, which proves nothing.
    tester
        .widget<VerifyPinScreen>(find.byType(VerifyPinScreen))
        .onPinConfirmed();
    await app.settle(tester);

    expect(find.byType(WalletDeletingScreen), findsNothing);
    expect(app.read(deleteAuthorizationProvider), isNull);
    expect(lifecycle.deletes, isEmpty);
    await app.close(tester);
  });

  testWidgets('a failed deletion goes back to the question', (tester) async {
    await givenPin();
    final app = await open(tester);

    await confirmRemoval(tester, app);
    await enterPin(tester, _pin);
    await app.settle(tester, frames: 30);
    lifecycle.deletes.single.complete(
      const Left(CredentialFailure('delete failed')),
    );
    await app.settle(tester, frames: 20);

    await tester.tap(find.text(t.common_back));
    await app.settle(tester);
    expect(find.byType(PreviousWalletScreen), findsOneWidget);
    expect(find.byType(VerifyPinScreen), findsNothing);
    expect(pending(app), isTrue);
    expect(auth.status, AuthStatus.locked);
    await app.close(tester);
  });

  testWidgets('without a pending question, the word asks no PIN and issues '
      'no token', (tester) async {
    await givenPin();
    final app = await open(tester, pending: false);

    await confirmRemoval(tester, app);

    expect(find.byType(VerifyPinScreen), findsNothing);
    expect(find.byType(WalletDeletingScreen), findsNothing);
    expect(app.read(deleteAuthorizationProvider), isNull);
    expect(lifecycle.deletes, isEmpty);
    await app.close(tester);
  });

  testWidgets('the removal route deletes nothing without a token', (
    tester,
  ) async {
    final app = await pumpApp(
      tester,
      routes: [_removingRoute],
      initialLocation: '/setup/previous-wallet/removing',
      stubs: const ['/settings'],
      overrides: [
        appLifecycleControllerProvider.overrideWith((_) async => lifecycle),
      ],
    );
    await app.settle(tester);

    expect(app.stubs.last, '/settings');
    expect(lifecycle.deletes, isEmpty);
    expect(app.read(deleteAuthorizationProvider), isNull);
    await app.close(tester);
  });
}
