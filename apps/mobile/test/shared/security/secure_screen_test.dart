import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/shared/security/screen_security_controller.dart';
import 'package:mooze_mobile/shared/security/secure_screen.dart';
import 'package:mooze_mobile/themes/app_extra_colors.dart';

const _channel = MethodChannel('com.flutterplaza.no_screenshot_methods');

/// The screen waiting for protection paints the app backdrop, which reads
/// the colors of the app theme.
final _theme = ThemeData.dark().copyWith(
  extensions: const [AppExtraColors.dark],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final controller = ScreenSecurityController.instance;

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async => true);
    // Reset synchronously (don't await): a queue started here never moves
    // inside the FakeAsync zone of the test. The assertions read the
    // synchronous refcount, which reset() zeroes immediately; a test that
    // needs the platform's answer resets again in its own zone.
    controller.reset();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  testWidgets('mounting SecureScreen claims protection, disposing releases it',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: _theme,
      home: const SecureScreen(
          mode: ProtectionMode.blockOnFailure,
          child: Text('secret', textDirection: TextDirection.ltr)),
    ));
    expect(controller.isProtected, true);
    expect(controller.activeCount, 1);

    // Replace the whole tree — exercises a removal path that a back-only
    // PopScope would never observe.
    await tester.pumpWidget(const MaterialApp(home: Text('home')));
    expect(controller.isProtected, false);
    expect(controller.activeCount, 0);
  });

  testWidgets('overlapping secure screens keep protection until the last unmounts',
      (tester) async {
    controller.reset();
    await tester.pumpWidget(MaterialApp(
      theme: _theme,
      home: const SecureScreen(
        mode: ProtectionMode.blockOnFailure,
        child: SecureScreen(
          mode: ProtectionMode.blockOnFailure,
          child: Text('nested', textDirection: TextDirection.ltr),
        ),
      ),
    ));
    // The inner screen is built once the outer one is protected.
    expect(controller.activeCount, 1);
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
    expect(find.text('nested'), findsOneWidget);
    expect(controller.activeCount, 2);
    expect(controller.isProtected, true);

    await tester.pumpWidget(const MaterialApp(home: Text('home')));
    expect(controller.activeCount, 0);
    expect(controller.isProtected, false);
  });
}
