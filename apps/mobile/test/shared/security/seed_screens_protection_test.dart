import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/view_mnemonic.dart';
import 'package:mooze_mobile/features/settings/routes.dart';
import 'package:mooze_mobile/features/setup/presentation/screens.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/word_grid_selector.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/pin_setup/recover_pin_screen.dart';
import 'package:mooze_mobile/features/setup/routes.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/security/screen_security_controller.dart';
import 'package:mooze_mobile/shared/security/secure_screen.dart';

import '../../features/setup/presentation/setup_test_app.dart';

/// The `no_screenshot` plugin talks to native over this method channel.
const _channel = MethodChannel('com.flutterplaza.no_screenshot_methods');

/// Twelve different words: the verification step picks twelve different
/// words of the phrase to choose from.
const _mnemonic =
    'forum undo fragile fade shy sign arrest garment culture tube off merit';

class _State extends Fake implements GoRouterState {
  @override
  Object? get extra => _mnemonic;
}

GoRoute _route(String path) => [
  ...setupRoutes,
  ...settingsRoutes,
].whereType<GoRoute>().singleWhere((route) => route.path == path);

void main() {
  final t = lookupAppLocalizations(const Locale('pt'));
  final controller = ScreenSecurityController.instance;
  late Completer<bool> answer;

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          if (call.method == 'screenshotOff') return answer.future;
          return true;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  group('every screen that shows or takes the phrase is protected', () {
    // A screen that shows a phrase the app generated or keeps stays closed
    // without the protection; one where the user types or scans their own
    // opens under a warning.
    const block = ProtectionMode.blockOnFailure;
    const warn = ProtectionMode.warnOnFailure;
    for (final (path, notice, mode, screen) in [
      (
        '/setup/create-wallet/display-seeds',
        true,
        block,
        isA<DisplaySeedsScreen>(),
      ),
      ('/settings/view-mnemonic', true, block, isA<ViewMnemonicScreen>()),
      (
        '/setup/create-wallet/confirm-seeds',
        false,
        block,
        isA<ConfirmMnemonicScreen>(),
      ),
      ('/setup/import-wallet', false, warn, isA<ImportWalletScreen>()),
      ('/setup/import-wallet/seed-qr', false, warn, isA<SeedQrScanScreen>()),
      ('/setup/pin/recover', false, warn, isA<RecoverPinScreen>()),
    ]) {
      testWidgets(path, (tester) async {
        late Widget page;
        await tester.pumpWidget(
          Builder(
            builder: (context) {
              page = _route(path).builder!(context, _State());
              return const SizedBox();
            },
          ),
        );

        expect(
          page,
          isA<SecureScreen>()
              .having((s) => s.showSecurityNotice, 'notice', notice)
              .having((s) => s.mode, 'mode', mode)
              .having((s) => s.child, 'child', screen),
        );
      });
    }
  });

  Future<void> open(WidgetTester tester, String path) async {
    // In the zone of the test, whose pumps drive the queue of plugin calls
    // and the answer.
    controller.reset();
    answer = Completer<bool>();
    usePhoneSize(tester);
    final router = GoRouter(
      initialLocation: path,
      initialExtra: _mnemonic,
      routes: [_route(path)],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(setupTestApp(router: router));
    await tester.pump();
  }

  /// Pumps a few frames without settling: the spinner of a waiting screen
  /// never stops.
  Future<void> frames(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  void expectNoWord() {
    for (final word in _mnemonic.split(' ')) {
      expect(find.textContaining(word, findRichText: true), findsNothing);
    }
  }

  testWidgets('the verification step builds its words only after the '
      'platform confirmed protection', (tester) async {
    await open(tester, '/setup/create-wallet/confirm-seeds');
    await frames(tester);

    expect(controller.isProtected, isTrue);
    expect(find.byType(WordSelectionGrid), findsNothing);
    expectNoWord();

    answer.complete(true);
    await frames(tester);

    expect(find.byType(WordSelectionGrid), findsOneWidget);
    expect(find.textContaining('fragile', findRichText: true), findsWidgets);
  });

  testWidgets('the verification step stays closed when the platform refuses', (
    tester,
  ) async {
    await open(tester, '/setup/create-wallet/confirm-seeds');
    answer.complete(false);
    await frames(tester);

    expect(find.byType(WordSelectionGrid), findsNothing);
    expectNoWord();
    expect(find.text(t.screen_protection_failed_title), findsOneWidget);
  });

  for (final (path, screen) in [
    ('/setup/create-wallet/display-seeds', DisplaySeedsScreen),
    ('/settings/view-mnemonic', ViewMnemonicScreen),
  ]) {
    testWidgets('$path builds the phrase after the notice only once the '
        'platform confirmed protection', (tester) async {
      await open(tester, path);
      await frames(tester);
      // The notice comes first, without protection.
      expect(controller.isProtected, isFalse);

      await tester.tap(find.text(t.screenshot_blocked_acknowledge));
      await frames(tester);

      expect(controller.isProtected, isTrue);
      expect(find.byType(screen), findsNothing);

      answer.complete(true);
      await frames(tester);

      expect(find.byType(screen), findsOneWidget);
    });

    testWidgets('$path stays closed after the notice when the platform '
        'refuses', (tester) async {
      await open(tester, path);
      await frames(tester);
      await tester.tap(find.text(t.screenshot_blocked_acknowledge));
      answer.complete(false);
      await frames(tester);

      expect(find.byType(screen), findsNothing);
      expectNoWord();
      expect(find.text(t.screen_protection_failed_title), findsOneWidget);
      expect(find.text(t.common_retry), findsOneWidget);
    });
  }

  /// The ways the platform does not confirm the protection.
  final failures = <(String, Future<void> Function(WidgetTester))>[
    (
      'refuses',
      (tester) async {
        answer.complete(false);
        await frames(tester);
      },
    ),
    (
      'fails',
      (tester) async {
        answer.completeError(PlatformException(code: 'error'));
        await frames(tester);
      },
    ),
    (
      'does not answer in time',
      (tester) async {
        await tester.pump(ScreenSecurityController.confirmationTimeout);
        await frames(tester);
      },
    ),
  ];

  group('a screen where the user types or scans their own phrase', () {
    for (final (path, screen) in [
      ('/setup/import-wallet', ImportWalletScreen),
      ('/setup/import-wallet/seed-qr', SeedQrScanScreen),
      ('/setup/pin/recover', RecoverPinScreen),
    ]) {
      testWidgets('$path opens without a warning once the platform '
          'confirmed protection', (tester) async {
        await open(tester, path);
        await frames(tester);
        expect(controller.isProtected, isTrue);
        expect(find.byType(screen), findsNothing);

        answer.complete(true);
        await frames(tester);

        expect(find.byType(screen), findsOneWidget);
        expect(find.text(t.screen_protection_warning), findsNothing);
      });

      for (final (name, fail) in failures) {
        testWidgets('$path opens under a warning, with a retry, when the '
            'platform $name', (tester) async {
          await open(tester, path);
          await fail(tester);

          expect(find.byType(screen), findsOneWidget);
          expect(find.text(t.screen_protection_warning), findsOneWidget);
          expect(find.text(t.common_retry), findsOneWidget);
          expect(find.text(t.screen_protection_failed_title), findsNothing);
        });
      }
    }
  });

  group('a screen that shows a phrase stays closed', () {
    for (final (path, screen, notice) in [
      ('/setup/create-wallet/display-seeds', DisplaySeedsScreen, true),
      ('/settings/view-mnemonic', ViewMnemonicScreen, true),
      ('/setup/create-wallet/confirm-seeds', ConfirmMnemonicScreen, false),
    ]) {
      for (final (name, fail) in failures) {
        testWidgets('$path, when the platform $name', (tester) async {
          await open(tester, path);
          if (notice) {
            await frames(tester);
            await tester.tap(find.text(t.screenshot_blocked_acknowledge));
            // The claim goes out with the frame after the tap.
            await frames(tester);
          }
          await fail(tester);

          expect(find.byType(screen), findsNothing);
          expectNoWord();
          expect(find.text(t.screen_protection_failed_title), findsOneWidget);
          expect(find.text(t.screen_protection_warning), findsNothing);
        });
      }
    }
  });
}
