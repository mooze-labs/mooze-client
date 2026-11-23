import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/security/screen_security_controller.dart';
import 'package:mooze_mobile/shared/security/secure_screen.dart';
import 'package:mooze_mobile/themes/app_extra_colors.dart';

/// The `no_screenshot` plugin talks to native over this method channel.
const _channel = MethodChannel('com.flutterplaza.no_screenshot_methods');

const _seed = 'TOP-SECRET-SEED';

/// The native side of the plugin. Each `screenshotOff` takes the next
/// answer of [offAnswers], or waits for [pendingOff] when there is none.
class _FakePlatform {
  final calls = <String>[];
  final offAnswers = <FutureOr<Object?> Function()>[];
  Completer<bool>? pendingOff;

  Future<Object?> handle(MethodCall call) async {
    calls.add(call.method);
    if (call.method != 'screenshotOff') return true;
    if (offAnswers.isNotEmpty) return offAnswers.removeAt(0)();
    return (pendingOff = Completer<bool>()).future;
  }
}

Widget _app(Widget home) => MaterialApp(
  theme: ThemeData.dark().copyWith(extensions: const [AppExtraColors.dark]),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('en'),
  home: home,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final controller = ScreenSecurityController.instance;
  final t = lookupAppLocalizations(const Locale('en'));
  late _FakePlatform platform;

  setUp(() {
    platform = _FakePlatform();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, platform.handle);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  /// A widget test that starts with no claim. The reset runs in the zone of
  /// the test, whose pumps drive the queue of plugin calls; a queue started
  /// in `setUp` would not move while the test runs.
  void testScreen(String description, WidgetTesterCallback body) {
    testWidgets(description, (tester) async {
      controller.reset();
      await tester.pump();
      platform.calls.clear();
      await body(tester);
    });
  }

  testScreen('builds the seed only after the platform confirmed protection, '
      'one frame after its answer', (tester) async {
    await tester.pumpWidget(_app(const SecureScreen(child: Text(_seed))));
    await tester.pump();

    expect(platform.calls, contains('screenshotOff'));
    expect(controller.isProtected, isTrue);
    expect(find.text(_seed), findsNothing);

    // Waiting longer changes nothing while the platform has not answered.
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(_seed), findsNothing);

    platform.pendingOff!.complete(true);
    await tester.pump();
    // The answer is in; the window manager gets one more frame.
    expect(find.text(_seed), findsNothing);

    await tester.pump();
    expect(find.text(_seed), findsOneWidget);
  });

  for (final (name, answer) in <(String, FutureOr<Object?> Function())>[
    ('refuses', () => false),
    (
      'fails',
      () => throw PlatformException(code: 'error', message: 'no window'),
    ),
  ]) {
    testScreen('when the platform $name, the seed is never built and the '
        'screen says why', (tester) async {
      platform.offAnswers.add(answer);
      await tester.pumpWidget(_app(const SecureScreen(child: Text(_seed))));
      for (var i = 0; i < 5; i++) {
        await tester.pump();
      }

      expect(find.text(_seed), findsNothing);
      expect(find.text(t.screen_protection_failed_title), findsOneWidget);
      expect(find.text(t.screen_protection_failed_message), findsOneWidget);
      expect(find.text(t.common_retry), findsOneWidget);
    });
  }

  testScreen('without an answer in time, the seed is never built and the '
      'screen says why', (tester) async {
    await tester.pumpWidget(_app(const SecureScreen(child: Text(_seed))));
    await tester.pump();
    expect(platform.pendingOff, isNotNull);

    await tester.pump(ScreenSecurityController.confirmationTimeout);
    await tester.pump();
    await tester.pump();

    expect(find.text(_seed), findsNothing);
    expect(find.text(t.screen_protection_failed_title), findsOneWidget);

    // An answer after the timeout does not open the screen.
    platform.pendingOff!.complete(true);
    for (var i = 0; i < 3; i++) {
      await tester.pump();
    }
    expect(find.text(_seed), findsNothing);
    expect(find.text(t.screen_protection_failed_title), findsOneWidget);

    // The call that timed out does not hold the queue: a retry goes through.
    platform.offAnswers.add(() => true);
    await tester.tap(find.text(t.common_retry));
    for (var i = 0; i < 3; i++) {
      await tester.pump();
    }
    expect(find.text(_seed), findsOneWidget);
  });

  testScreen('the retry asks the platform again and shows the seed once it '
      'confirms', (tester) async {
    platform.offAnswers.add(() => false);
    platform.offAnswers.add(() => true);
    await tester.pumpWidget(_app(const SecureScreen(child: Text(_seed))));
    for (var i = 0; i < 3; i++) {
      await tester.pump();
    }
    expect(find.text(_seed), findsNothing);

    await tester.tap(find.text(t.common_retry));
    for (var i = 0; i < 3; i++) {
      await tester.pump();
    }

    expect(find.text(_seed), findsOneWidget);
    expect(find.text(t.screen_protection_failed_title), findsNothing);
    expect(
      platform.calls.where((call) => call == 'screenshotOff'),
      hasLength(2),
    );
    // The failed claim was given back: one screen, one claim.
    expect(controller.activeCount, 1);
  });

  testScreen('the retry asks the platform again while another screen holds '
      'protection', (tester) async {
    // The screen below is protected; the one on top failed with it.
    platform.offAnswers.add(() => false);
    platform.offAnswers.add(() => true);
    await tester.pumpWidget(
      _app(
        const Column(
          children: [
            Expanded(child: SecureScreen(child: Text('below'))),
            Expanded(child: SecureScreen(child: Text(_seed))),
          ],
        ),
      ),
    );
    for (var i = 0; i < 3; i++) {
      await tester.pump();
    }
    expect(find.text(_seed), findsNothing);
    expect(find.text(t.common_retry), findsNWidgets(2));

    await tester.tap(find.text(t.common_retry).last);
    for (var i = 0; i < 3; i++) {
      await tester.pump();
    }

    expect(find.text(_seed), findsOneWidget);
    expect(controller.activeCount, 2);
  });

  testScreen('leaving before the answer releases the claim and never builds '
      'the seed', (tester) async {
    await tester.pumpWidget(_app(const SecureScreen(child: Text(_seed))));
    await tester.pump();
    expect(controller.activeCount, 1);

    await tester.pumpWidget(_app(const Text('home')));
    expect(controller.activeCount, 0);

    platform.pendingOff!.complete(true);
    for (var i = 0; i < 3; i++) {
      await tester.pump();
    }
    expect(find.text(_seed), findsNothing);
    expect(platform.calls.last, 'screenshotOn');
  });

  testScreen('a screen pushed on top waits for the answer the first screen '
      'is waiting for', (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark().copyWith(
          extensions: const [AppExtraColors.dark],
        ),
        home: const SecureScreen(child: Text('first')),
      ),
    );
    await tester.pump();
    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const SecureScreen(child: Text(_seed)),
      ),
    );
    // The spinner of the waiting screens never settles.
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(controller.activeCount, 2);
    expect(find.text(_seed), findsNothing);

    platform.pendingOff!.complete(true);
    await tester.pump();
    await tester.pump();
    expect(find.text(_seed), findsOneWidget);
    expect(
      platform.calls.where((call) => call == 'screenshotOff'),
      hasLength(1),
    );
  });

  testScreen('protection stays on under a screen pushed on top, and goes '
      'when the last protected screen leaves', (tester) async {
    platform.offAnswers.add(() => true);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark().copyWith(
          extensions: const [AppExtraColors.dark],
        ),
        home: const Scaffold(body: Text('home')),
      ),
    );
    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const SecureScreen(child: Text(_seed)),
      ),
    );
    await tester.pumpAndSettle();
    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const SecureScreen(child: Text('verification')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('verification'), findsOneWidget);
    expect(controller.activeCount, 2);

    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text(_seed), findsOneWidget);
    expect(controller.activeCount, 1);
    expect(platform.calls, isNot(contains('screenshotOn')));

    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(controller.activeCount, 0);
    expect(platform.calls.last, 'screenshotOn');
  });

  testScreen('protection stays on while the app is in the background', (
    tester,
  ) async {
    platform.offAnswers.add(() => true);
    await tester.pumpWidget(_app(const SecureScreen(child: Text(_seed))));
    await tester.pump();
    await tester.pump();
    expect(find.text(_seed), findsOneWidget);

    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
      await tester.pump();
    }

    expect(controller.activeCount, 1);
    expect(platform.calls, ['screenshotOff']);
  });
}
