import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show loggerProvider;
import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/features/setup/routes.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/key_management/pin/pin_lockout.dart';
import 'package:mooze_mobile/shared/key_management/pin/pin_service.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';
import 'package:mooze_mobile/shared/key_management/providers/pin_service_provider.dart';
import 'package:mooze_mobile/shared/key_management/store/mnemonic_store_impl.dart';
import 'package:mooze_mobile/shared/security/screen_security_controller.dart';
import 'package:mooze_mobile/shared/storage/mnemonic_prefetch.dart';

import '../../../infra/core/core_test_fixtures.dart' show MemoryLogger;
import '../../../support/fake_pin_kdf.dart';
import '../../../support/flaky_secure_storage.dart';
import '../../../support/pump_app.dart';

/// The `no_screenshot` plugin talks to native over this method channel.
const _screenshots = MethodChannel('com.flutterplaza.no_screenshot_methods');

const _recoverPath = '/setup/pin/recover';

/// The phrase of the wallet: twelve different words.
const _phrase =
    'forum undo fragile fade shy sign arrest garment culture tube off merit';

const _wrong =
    'legal winner thank year wave sausage worth useful legal winner thank '
    'yellow';

/// The lockout after ten wrong PINs: only the phrase lifts it.
final _hardLock = const PinLockout(
  failures: pinHardLockFailures,
  hardLocked: true,
).encode();

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

/// The recovery by the phrase through the app's own route, PIN service and
/// key store, over a secure storage that fails as the Keychain does.
void main() {
  final t = lookupAppLocalizations(const Locale('pt'));
  late FlakySecureStorage storage;
  late MemoryLogger logger;
  late AppAuthState auth;

  setUp(() {
    storage = FlakySecureStorage()..install();
    storage[mnemonicKey] = _phrase;
    storage[PinService.lockoutKey] = _hardLock;
    storage.writes.clear();
    MnemonicPrefetch.clear();
    logger = MemoryLogger();
    auth = AppAuthState();
    // The platform applies screen protection at once.
    _messenger.setMockMethodCallHandler(_screenshots, (_) async => true);
  });

  tearDown(() {
    MnemonicPrefetch.clear();
    _messenger.setMockMethodCallHandler(_screenshots, null);
  });

  Future<TestApp> open(WidgetTester tester) async {
    // In the zone of the test, whose pumps drive the plugin calls.
    ScreenSecurityController.instance.reset();
    final app = await pumpApp(
      tester,
      initialLocation: _recoverPath,
      routes: [
        setupRoutes.whereType<GoRoute>().singleWhere(
          (route) => route.path == _recoverPath,
        ),
      ],
      stubs: const ['/setup/pin/new'],
      overrides: [
        pinKdfProvider.overrideWithValue(FakePinKdf()),
        loggerProvider.overrideWithValue(logger),
        appAuthStateProvider.overrideWithValue(auth),
      ],
    );
    await app.settle(tester);
    return app;
  }

  Future<void> confirm(WidgetTester tester, TestApp app, String typed) async {
    await tester.enterText(find.byType(TextField), typed);
    await tester.tap(find.text(t.pin_recover_confirm));
    await app.settle(tester);
  }

  String typedText(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

  /// Every log record, as text.
  String logged() => [
    for (final r in logger.logs)
      jsonEncode({'tag': r.tag, ...r.fields, 'error': '${r.error}'}),
  ].join('\n');

  void expectNothingOfThePhraseLogged() {
    final text = logged();
    for (final word in {..._phrase.split(' '), ..._wrong.split(' ')}) {
      if (word.length < 4) continue;
      expect(text, isNot(contains(word)), reason: 'the log holds "$word"');
    }
  }

  /// Nothing was recovered, and the lockout is the one before the check.
  void expectStillLocked(TestApp app) {
    expect(app.stubs.locations, isEmpty);
    expect(auth.status, isNot(AuthStatus.authenticated));
    expect(storage.valueOf(PinService.lockoutKey), _hardLock);
  }

  void expectStorageFailureShown() {
    expect(find.text(t.pin_recover_storage_error), findsOneWidget);
    expect(find.text(t.common_retry), findsOneWidget);
    expect(find.text(t.pin_recover_mismatch), findsNothing);
  }

  void expectRecovered(TestApp app) {
    expect(app.stubs.locations, ['/setup/pin/new']);
    expect(app.stubs.extras.single, isA<PinChangeAuthorization>());
    expect(auth.status, AuthStatus.authenticated);
    final lockout = PinLockout.decode(storage.valueOf(PinService.lockoutKey)!);
    expect(lockout.hardLocked, isFalse);
    expect(lockout.failures, 0);
  }

  testWidgets('the wallet phrase, over a working storage, lifts the lock and '
      'opens the new PIN', (tester) async {
    final app = await open(tester);

    await confirm(tester, app, _phrase);

    expectRecovered(app);
    await app.close(tester);
  });

  testWidgets('a wrong phrase, over a working storage, is a mismatch and '
      'keeps the lock', (tester) async {
    final app = await open(tester);

    await confirm(tester, app, _wrong);

    expect(find.text(t.pin_recover_mismatch), findsOneWidget);
    expect(find.text(t.pin_recover_storage_error), findsNothing);
    expectStillLocked(app);
    expect(storage.writesOf(PinService.lockoutKey), 0);
    await app.close(tester);
  });

  group('when the stored phrase cannot be read', () {
    void failPhraseRead() => storage.readBack = (key, stored) {
      // An error text that echoes the item, which the log must not keep.
      if (key == mnemonicKey) throw keychainError('cannot read "$stored"');
      return stored;
    };

    testWidgets('the right phrase is not called wrong: the screen says the '
        'phrase could not be checked, keeps it and counts nothing; the retry '
        'recovers once the storage reads', (tester) async {
      final app = await open(tester);
      failPhraseRead();

      await confirm(tester, app, _phrase);

      expectStorageFailureShown();
      expect(typedText(tester), _phrase);
      expectStillLocked(app);
      expect(storage.writesOf(PinService.lockoutKey), 0);
      expect(logger.hasTag('pin.recover.storage_failed'), isTrue);
      expectNothingOfThePhraseLogged();

      storage.readBack = null;
      await tester.tap(find.text(t.common_retry));
      await app.settle(tester);

      expectRecovered(app);
      await app.close(tester);
    });

    testWidgets('a wrong phrase gets the same answer as the right one: '
        'nothing about the stored phrase shows', (tester) async {
      final app = await open(tester);
      failPhraseRead();

      await confirm(tester, app, _wrong);

      expectStorageFailureShown();
      expectStillLocked(app);
      expectNothingOfThePhraseLogged();
      await app.close(tester);
    });
  });

  testWidgets('when the lock cannot be cleared, the right phrase is not '
      'called wrong and the lock stays as it was; the retry recovers once the '
      'storage writes', (tester) async {
    final app = await open(tester);
    storage.failWrite = (key, _) =>
        key == PinService.lockoutKey ? keychainError() : null;

    await confirm(tester, app, _phrase);

    expectStorageFailureShown();
    expect(typedText(tester), _phrase);
    expectStillLocked(app);
    expect(logger.hasTag('pin.recover.storage_failed'), isTrue);
    expectNothingOfThePhraseLogged();

    storage.failWrite = null;
    await tester.tap(find.text(t.common_retry));
    await app.settle(tester);

    expectRecovered(app);
    await app.close(tester);
  });

  testWidgets('editing the phrase after a storage failure clears the notice', (
    tester,
  ) async {
    final app = await open(tester);
    storage.failWrite = (key, _) =>
        key == PinService.lockoutKey ? keychainError() : null;
    await confirm(tester, app, _phrase);
    expectStorageFailureShown();

    await tester.enterText(find.byType(TextField), '$_phrase ');
    await tester.pump();

    expect(find.text(t.pin_recover_storage_error), findsNothing);
    await app.close(tester);
  });
}
