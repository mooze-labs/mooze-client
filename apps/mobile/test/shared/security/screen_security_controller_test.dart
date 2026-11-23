import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/shared/security/screen_security_controller.dart';

/// The `no_screenshot` plugin talks to native over this method channel.
const _channel = MethodChannel('com.flutterplaza.no_screenshot_methods');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final controller = ScreenSecurityController.instance;

  /// Records the sequence of native calls the controller issues so we can
  /// assert the OS flag is toggled exactly at the 0↔1 boundaries.
  late List<String> calls;

  setUp(() async {
    calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      calls.add(call.method);
      return true;
    });

    // Singleton state leaks across tests — normalize to a known baseline, then
    // drop the reset's own `screenshotOn` from the log so each test starts at
    // count 0 with an empty call list.
    await controller.reset();
    calls.clear();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  group('ScreenSecurityController reference counting', () {
    test('first enable turns protection ON exactly once', () async {
      await controller.enable();

      expect(controller.activeCount, 1);
      expect(controller.isProtected, true);
      expect(calls, ['screenshotOff']);
    });

    test('overlapping enables do not re-toggle the OS flag', () async {
      await controller.enable();
      await controller.enable();
      await controller.enable();

      expect(controller.activeCount, 3);
      // Only the 0→1 transition hits native.
      expect(calls, ['screenshotOff']);
    });

    test('protection stays ON until the LAST claim is released', () async {
      await controller.enable();
      await controller.enable();
      calls.clear();

      await controller.disable(); // 2 -> 1, still protected, no native call
      expect(controller.activeCount, 1);
      expect(controller.isProtected, true);
      expect(calls, isEmpty);

      await controller.disable(); // 1 -> 0, protection off
      expect(controller.activeCount, 0);
      expect(controller.isProtected, false);
      expect(calls, ['screenshotOn']);
    });

    test('a single enable/disable pair flips ON then OFF', () async {
      await controller.enable();
      await controller.disable();

      expect(controller.activeCount, 0);
      expect(calls, ['screenshotOff', 'screenshotOn']);
    });

    test('unbalanced disable at zero is a safe no-op', () async {
      await controller.disable();

      expect(controller.activeCount, 0);
      expect(controller.isProtected, false);
      expect(calls, isEmpty);
    });

    test('reset forces count to zero and clears the OS flag', () async {
      await controller.enable();
      await controller.enable();
      calls.clear();

      await controller.reset();

      expect(controller.activeCount, 0);
      expect(controller.isProtected, false);
      expect(calls, ['screenshotOn']);
    });

    test('count never goes negative under extra releases', () async {
      await controller.enable();
      await controller.disable();
      await controller.disable(); // extra
      await controller.disable(); // extra

      expect(controller.activeCount, 0);
    });
  });

  group('ScreenSecurityController confirmation', () {
    /// Answers each `screenshotOff` with the next of [answers]; true once
    /// they run out.
    late List<FutureOr<Object?> Function()> answers;

    setUp(() {
      answers = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, (call) async {
        calls.add(call.method);
        if (call.method == 'screenshotOff' && answers.isNotEmpty) {
          return answers.removeAt(0)();
        }
        return true;
      });
    });

    test('a claim completes only once the platform answered', () async {
      final answer = Completer<bool>();
      answers.add(() => answer.future);
      var confirmed = false;
      controller.enable().then((_) => confirmed = true);

      await pumpEventQueue();
      expect(calls, ['screenshotOff']);
      expect(confirmed, false);

      answer.complete(true);
      await pumpEventQueue();
      expect(confirmed, true);
    });

    test('a claim taken while the call is in flight waits for that call',
        () async {
      final answer = Completer<bool>();
      answers.add(() => answer.future);
      controller.enable();
      await pumpEventQueue();

      var second = false;
      controller.enable().then((_) => second = true);
      await pumpEventQueue();
      expect(second, false);

      answer.complete(true);
      await pumpEventQueue();
      expect(second, true);
      expect(calls, ['screenshotOff']);
    });

    test('a refusal fails the claim, and the next claim asks again', () async {
      answers.add(() => false);

      await expectLater(
        controller.enable(),
        throwsA(isA<ScreenProtectionUnavailable>()),
      );
      await controller.enable();

      expect(calls, ['screenshotOff', 'screenshotOff']);
      expect(controller.activeCount, 2);
    });

    test('a claim taken with the failing call fails with it', () async {
      final answer = Completer<bool>();
      answers.add(() => answer.future);
      final first = controller.enable();
      final second = controller.enable();

      answer.complete(false);

      await expectLater(first, throwsA(isA<ScreenProtectionUnavailable>()));
      await expectLater(second, throwsA(isA<ScreenProtectionUnavailable>()));
      expect(calls, ['screenshotOff']);
    });

    test('a plugin error fails the claim and keeps the queue going', () async {
      answers.add(() => throw PlatformException(code: 'no_window'));

      await expectLater(
        controller.enable(),
        throwsA(
          isA<ScreenProtectionUnavailable>().having(
            (e) => e.cause,
            'cause',
            isA<PlatformException>(),
          ),
        ),
      );
      await controller.disable();

      expect(calls, ['screenshotOff', 'screenshotOn']);
      expect(controller.activeCount, 0);
    });

    test('a refusal nobody waits for is not an uncaught error', () async {
      answers.add(() => false);

      // Not awaited: an uncaught error would fail this test.
      controller.enable();
      await pumpEventQueue();

      expect(calls, ['screenshotOff']);
      expect(controller.activeCount, 1);
    });

    test('after the last release, a new claim asks the platform again',
        () async {
      await controller.enable();
      await controller.disable();
      await controller.enable();

      expect(calls, ['screenshotOff', 'screenshotOn', 'screenshotOff']);
    });

    test('a reset does not wait for a call that never answers', () async {
      answers.add(() => Completer<bool>().future);
      controller.enable();
      await pumpEventQueue();

      controller.reset();
      await pumpEventQueue();

      expect(calls, ['screenshotOff', 'screenshotOn']);
      expect(controller.activeCount, 0);
    });
  });
}
