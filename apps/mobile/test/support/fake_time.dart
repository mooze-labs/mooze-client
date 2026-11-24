import 'package:flutter_test/flutter_test.dart';

/// Runs what is due now in a `testWidgets` test, whose timers run on fake
/// time: the microtasks, the zero-delay timers, and a few turns of the
/// real event loop.
///
/// The real turns matter: a cancelled stream subscription completes its
/// `cancel()` on the real event loop, so code that awaits it (the stop of
/// the sync) goes on only there. Call this before moving the fake time
/// on, so the timers that code starts are on the clock.
Future<void> settleFakeTime(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(Duration.zero);
  }
}
