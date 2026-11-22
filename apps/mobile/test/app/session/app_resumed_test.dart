import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/app/session/app_resumed.dart';

void main() {
  void setLifecycle(WidgetTester tester, AppLifecycleState state) {
    tester.binding.handleAppLifecycleStateChanged(state);
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
  }

  testWidgets('goes on at once when the app is active', (tester) async {
    setLifecycle(tester, AppLifecycleState.resumed);
    var done = false;
    untilAppResumed().then((_) => done = true);
    await tester.pump();
    expect(done, isTrue);
  });

  testWidgets('waits while a system prompt keeps the app inactive, and goes '
      'on once the app is active again', (tester) async {
    setLifecycle(tester, AppLifecycleState.inactive);
    var done = false;
    untilAppResumed().then((_) => done = true);
    await tester.pump(const Duration(seconds: 3));
    expect(done, isFalse);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(done, isTrue);
  });

  testWidgets('goes on after its timeout when the app is never reported '
      'active again, so it never holds the user', (tester) async {
    setLifecycle(tester, AppLifecycleState.inactive);
    var done = false;
    untilAppResumed(
      timeout: const Duration(seconds: 10),
    ).then((_) => done = true);
    await tester.pump(const Duration(seconds: 9));
    expect(done, isFalse);

    await tester.pump(const Duration(seconds: 1));
    expect(done, isTrue);
  });
}
