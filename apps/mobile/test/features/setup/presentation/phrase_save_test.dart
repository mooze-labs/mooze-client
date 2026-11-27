import 'dart:convert';
import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/domain/services/transaction_notifier.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/seed_check_options.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/seed_check_phrase.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/import_wallet/providers/seed_phrase_provider.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/import_wallet/seed_qr_scan_screen.dart';
import 'package:mooze_mobile/features/setup/routes.dart';
import 'package:mooze_mobile/features/wallet/domain/usecases/import_wallet.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/authentication/providers/session_manager_service_provider.dart';
import 'package:mooze_mobile/shared/authentication/services/session_manager_service.dart';
import 'package:mooze_mobile/shared/security/screen_security_controller.dart';
import 'package:mooze_mobile/shared/storage/mnemonic_prefetch.dart';
import 'package:mooze_mobile/shared/widgets/buttons/primary_button.dart';
import 'package:mooze_mobile/shared/widgets/qr_scanner_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../infra/core/core_test_fixtures.dart' show MemoryLogger;
import '../../../support/flaky_secure_storage.dart';
import 'setup_test_app.dart';

class _MockSession extends Mock implements SessionManagerService {}

class _MockTransactionNotifier extends Mock implements TransactionNotifier {}

/// The `no_screenshot` plugin talks to native over this method channel.
const _screenshots = MethodChannel('com.flutterplaza.no_screenshot_methods');

/// Vector 4 of the SeedQR specification: twelve different words.
const _phrase =
    'forum undo fragile fade shy sign arrest garment culture tube off merit';
const _seedQrDigits = '073318950739065415961602009907670428187212261116';

const _phraseKey = MnemonicPrefetch.key;

TestDefaultBinaryMessenger get messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

const _confirmPath = '/setup/create-wallet/confirm-seeds';
const _importPath = '/setup/import-wallet';
const _scanPath = '/setup/import-wallet/seed-qr';

void main() {
  final t = lookupAppLocalizations(const Locale('pt'));
  late FlakySecureStorage storage;
  late MemoryLogger logger;
  late OpenedRoutes opened;

  /// The texts the app put on the clipboard.
  late List<Object?> clipboard;

  setUp(() {
    // The app's own stores run over it: nothing below the platform channel
    // is replaced.
    storage = FlakySecureStorage()..install();
    MnemonicPrefetch.clear();
    logger = MemoryLogger();
    opened = OpenedRoutes();
    clipboard = [];
    SharedPreferences.setMockInitialValues({});
    // The platform applies screen protection at once.
    messenger.setMockMethodCallHandler(_screenshots, (_) async => true);
    // Twelve words entered at once are a paste, which a done import clears.
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clipboard.add(call.arguments);
      return null;
    });
  });

  tearDown(() {
    MnemonicPrefetch.clear();
    messenger.setMockMethodCallHandler(_screenshots, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  GoRoute route(String path) =>
      setupRoutes.whereType<GoRoute>().singleWhere((r) => r.path == path);

  /// The import of the app, over the app's credential store, without the
  /// wipes of a previous wallet's data.
  Override importOverTheCredentialStore() =>
      importWalletUseCaseProvider.overrideWith(
        (ref) async => ImportWalletUseCase(
          ref.read(secureCredentialStoreProvider),
          logger: ref.read(loggerProvider),
        ),
      );

  /// Opens [location] as the app routes it, with the PIN step stubbed.
  Future<void> open(
    WidgetTester tester,
    String location, {
    Object? extra,
    List<RouteBase> routes = const [],
    Override? import,
  }) async {
    // In the zone of the test, whose pumps drive the plugin calls.
    ScreenSecurityController.instance.reset();
    usePhoneSize(tester);
    final session = _MockSession();
    when(
      () => session.resetIdentity(),
    ).thenAnswer((_) => TaskEither.right(unit));
    final router = GoRouter(
      initialLocation: location,
      initialExtra: extra,
      routes: [...routes, opened.stub('/setup/pin/new')],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      setupTestApp(
        router: router,
        overrides: [
          sessionManagerServiceProvider.overrideWithValue(session),
          loggerProvider.overrideWithValue(logger),
          import ?? importOverTheCredentialStore(),
          transactionNotifierProvider.overrideWith(
            (ref) async => _MockTransactionNotifier(),
          ),
        ],
      ),
    );
    await settle(tester);
  }

  PrimaryButton button(WidgetTester tester) =>
      tester.widget<PrimaryButton>(find.byType(PrimaryButton));

  bool canTap(WidgetTester tester) =>
      button(tester).isEnabled && !button(tester).isLoading;

  /// Taps the main button [times] in a row, with no frame between the taps.
  Future<void> tapButton(WidgetTester tester, {int times = 1}) async {
    // The import page scrolls: its button can sit below the fold.
    await tester.ensureVisible(find.byType(PrimaryButton));
    await tester.pump();
    for (var i = 0; i < times; i++) {
      await tester.tap(find.byType(PrimaryButton));
    }
    await settle(tester);
  }

  Future<void> retry(WidgetTester tester) async {
    await tester.tap(find.text(t.common_retry));
    await settle(tester);
  }

  /// Every log record, as text.
  String logged() => [
    for (final r in logger.logs)
      jsonEncode({...r.fields, 'error': '${r.error}'}),
  ].join('\n');

  void expectSaveFailedShown() {
    expect(find.text(t.setup_phrase_save_error), findsOneWidget);
    expect(find.text(t.common_retry), findsOneWidget);
  }

  void expectNoPhraseLogged() {
    final text = logged();
    expect(text, isNot(contains(_phrase)));
    for (final word in _phrase.split(' ').where((w) => w.length > 4)) {
      expect(text, isNot(contains(word)), reason: 'the log holds "$word"');
    }
  }

  group('a new wallet', () {
    final words = _phrase.split(' ');

    Future<void> openCheck(WidgetTester tester) => open(
      tester,
      _confirmPath,
      extra: _phrase,
      routes: [route(_confirmPath)],
    );

    SeedCheckPhrase phrase(WidgetTester tester) =>
        tester.widget<SeedCheckPhrase>(find.byType(SeedCheckPhrase));

    /// Picks the right word at every step. The last one saves the phrase.
    Future<void> answer(WidgetTester tester) async {
      while (find.byType(SeedCheckOptions).evaluate().isNotEmpty) {
        await tester.tap(
          find.descendant(
            of: find.byType(SeedCheckOptions),
            matching: find.text(words[phrase(tester).blank! - 1]),
          ),
        );
        await settle(tester);
      }
    }

    testWidgets('a save that fails keeps the check answered, shows the error '
        'with a retry, and opens no PIN', (tester) async {
      storage.failWrite = (key, _) =>
          key == _phraseKey ? keychainError() : null;
      await openCheck(tester);

      await answer(tester);

      expectSaveFailedShown();
      expect(opened.locations, isEmpty);
      expect(storage.valueOf(_phraseKey), isNull);
      expect(phrase(tester).blank, isNull);
      expect(canTap(tester), isTrue);
      expect(logger.hasTag('wallet.create.save_failed'), isTrue);
    });

    testWidgets('a save that reads back other than written is a failed save', (
      tester,
    ) async {
      storage.readBack = (key, stored) =>
          key == _phraseKey ? 'abandon' : stored;
      await openCheck(tester);

      await answer(tester);

      expectSaveFailedShown();
      expect(opened.locations, isEmpty);
    });

    testWidgets('the retry saves the same words and opens the PIN once', (
      tester,
    ) async {
      storage.failWrite = (key, _) =>
          key == _phraseKey ? keychainError() : null;
      await openCheck(tester);
      await answer(tester);
      expect(opened.locations, isEmpty);

      storage.failWrite = null;
      await retry(tester);

      expect(storage.valueOf(_phraseKey), _phrase);
      expect(opened.locations, ['/setup/pin/new']);
      expect(find.text(t.setup_phrase_save_error), findsNothing);
    });

    testWidgets('confirm again from a screen reader, while the error shows, '
        'opens the PIN without the error over it', (tester) async {
      final semantics = tester.ensureSemantics();
      storage.failWrite = (key, _) =>
          key == _phraseKey ? keychainError() : null;
      await openCheck(tester);
      await answer(tester);
      expectSaveFailedShown();

      // The error lies over the pinned button, and stays until it is used:
      // a screen reader still reaches the button under it.
      storage.failWrite = null;
      tester.semantics.tap(find.semantics.byLabel(t.common_confirm));
      await settle(tester);

      expect(opened.locations, ['/setup/pin/new']);
      expect(find.text(t.setup_phrase_save_error), findsNothing);
      semantics.dispose();
    });

    testWidgets('the last right word saves the phrase once', (tester) async {
      await openCheck(tester);

      await answer(tester);

      expect(storage.writesOf(_phraseKey), 1);
      expect(storage.valueOf(_phraseKey), _phrase);
      expect(opened.locations, ['/setup/pin/new']);
    });

    testWidgets('a double tap on confirm after a failed save saves the '
        'phrase once', (tester) async {
      storage.failWrite = (key, _) =>
          key == _phraseKey ? keychainError() : null;
      await openCheck(tester);
      await answer(tester);
      final writes = storage.writesOf(_phraseKey);

      storage.failWrite = null;
      await tapButton(tester, times: 2);

      expect(storage.writesOf(_phraseKey), writes + 1);
      expect(storage.valueOf(_phraseKey), _phrase);
      expect(opened.locations, ['/setup/pin/new']);
    });

    testWidgets('the warning of a failed save never holds the phrase, nor '
        'does the screen', (tester) async {
      storage.failWrite = (key, value) =>
          key == _phraseKey ? keychainError('could not store $value') : null;
      await openCheck(tester);

      await answer(tester);

      expect(logger.hasTag('wallet.create.save_failed'), isTrue);
      expectNoPhraseLogged();
      expect(find.textContaining('could not store'), findsNothing);
    });
  });

  group('an import', () {
    Future<void> openImport(WidgetTester tester, {Override? import}) =>
        open(tester, _importPath, routes: [route(_importPath)], import: import);

    ProviderContainer providers(WidgetTester tester) =>
        ProviderScope.containerOf(tester.element(find.byType(Navigator).first));

    Future<void> type(WidgetTester tester) async {
      await tester.enterText(find.byType(TextField), _phrase);
      await settle(tester);
    }

    testWidgets('a save that fails keeps the words, shows the error with a '
        'retry, and opens no PIN', (tester) async {
      storage.failWrite = (key, _) =>
          key == _phraseKey ? keychainError() : null;
      await openImport(tester);
      await type(tester);

      await tapButton(tester);

      expectSaveFailedShown();
      expect(opened.locations, isEmpty);
      expect(storage.valueOf(_phraseKey), isNull);
      expect(providers(tester).read(seedPhraseProvider).fullMnemonic, _phrase);
      // The pasted phrase stays on the clipboard until it is stored.
      expect(clipboard, isEmpty);
      expect(canTap(tester), isTrue);
      expect(logger.hasTag('wallet.import.save_failed'), isTrue);
    });

    testWidgets('a save that reads back other than written is a failed save', (
      tester,
    ) async {
      storage.readBack = (key, stored) =>
          key == _phraseKey ? 'abandon' : stored;
      await openImport(tester);
      await type(tester);

      await tapButton(tester);

      expectSaveFailedShown();
      expect(opened.locations, isEmpty);
    });

    testWidgets('an import that cannot start shows the same error and leaves '
        'the button ready', (tester) async {
      await openImport(
        tester,
        import: importWalletUseCaseProvider.overrideWith(
          (ref) => Future.error(StateError('mooze_v2.db did not open')),
        ),
      );
      await type(tester);

      await tapButton(tester);

      expectSaveFailedShown();
      expect(opened.locations, isEmpty);
      expect(canTap(tester), isTrue);
    });

    testWidgets('the retry imports the same words and opens the PIN once', (
      tester,
    ) async {
      storage.failWrite = (key, _) =>
          key == _phraseKey ? keychainError() : null;
      await openImport(tester);
      await type(tester);
      await tapButton(tester);
      expect(opened.locations, isEmpty);

      storage.failWrite = null;
      await retry(tester);

      expect(storage.valueOf(_phraseKey), _phrase);
      expect(opened.locations, ['/setup/pin/new']);
      expect(find.text(t.setup_phrase_save_error), findsNothing);
      expect(clipboard, hasLength(1));
    });

    testWidgets('import again from a screen reader, while the error shows, '
        'opens the PIN without the error over it', (tester) async {
      final semantics = tester.ensureSemantics();
      storage.failWrite = (key, _) =>
          key == _phraseKey ? keychainError() : null;
      await openImport(tester);
      await type(tester);
      await tapButton(tester);
      expectSaveFailedShown();

      // The error lies over the button, and stays until it is used: a
      // screen reader still reaches the button under it.
      storage.failWrite = null;
      tester.semantics.tap(
        find.semantics.byPredicate(
          (node) =>
              node.label == t.setup_import_button &&
              node.getSemanticsData().hasAction(SemanticsAction.tap),
        ),
      );
      await settle(tester);

      expect(opened.locations, ['/setup/pin/new']);
      expect(find.text(t.setup_phrase_save_error), findsNothing);
      semantics.dispose();
    });

    testWidgets('a double tap on import saves the phrase once', (tester) async {
      await openImport(tester);
      await type(tester);

      await tapButton(tester, times: 2);

      expect(storage.writesOf(_phraseKey), 1);
      expect(storage.valueOf(_phraseKey), _phrase);
      expect(opened.locations, ['/setup/pin/new']);
    });

    testWidgets('the warning of a failed save never holds the phrase, nor '
        'does the screen', (tester) async {
      storage.failWrite = (key, value) =>
          key == _phraseKey ? keychainError('could not store $value') : null;
      await openImport(tester);
      await type(tester);

      await tapButton(tester);

      expect(logger.hasTag('wallet.import.save_failed'), isTrue);
      expectNoPhraseLogged();
      expect(find.textContaining('could not store'), findsNothing);
    });
  });

  group('a SeedQR import', () {
    Future<void> scanPhrase(WidgetTester tester) async {
      await open(
        tester,
        _importPath,
        routes: [
          route(_importPath),
          // The camera needs a device: its preview stands in.
          GoRoute(
            path: _scanPath,
            builder: (_, _) => const SeedQrScanScreen(
              debugPreview: ColoredBox(color: Colors.black),
            ),
          ),
        ],
      );
      await tester.tap(find.text(t.setup_import_scan_seedqr));
      await settle(tester);
      tester.widget<QrScannerView>(find.byType(QrScannerView)).onBarcode!(
        const Barcode(rawValue: _seedQrDigits),
      );
      await settle(tester);
    }

    testWidgets('a save that fails keeps the scanned words, shows the error '
        'with a retry, and opens no PIN', (tester) async {
      storage.failWrite = (key, _) =>
          key == _phraseKey ? keychainError() : null;
      await scanPhrase(tester);

      await tapButton(tester);

      expectSaveFailedShown();
      expect(opened.locations, isEmpty);
      expect(
        ProviderScope.containerOf(
          tester.element(find.byType(Navigator).first),
        ).read(seedPhraseProvider).fullMnemonic,
        _phrase,
      );

      storage.failWrite = null;
      await retry(tester);

      expect(storage.valueOf(_phraseKey), _phrase);
      expect(opened.locations, ['/setup/pin/new']);
    });
  });
}
