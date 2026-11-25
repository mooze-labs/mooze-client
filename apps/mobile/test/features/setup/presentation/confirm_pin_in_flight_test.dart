import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/setup/routes.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/authentication/providers/biometric_service_provider.dart';
import 'package:mooze_mobile/shared/key_management/pin/pin_service.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';
import 'package:mooze_mobile/shared/key_management/providers/pin_service_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../shared/authentication/fake_biometrics.dart';
import '../../../support/fake_pin_kdf.dart';
import 'setup_test_app.dart';

void main() {
  final t = lookupAppLocalizations(const Locale('pt'));
  late HeldPinKdf kdf;
  late OpenedRoutes opened;
  late GoRouter router;

  GoRoute route(String path) => setupRoutes.whereType<GoRoute>().singleWhere(
    (route) => route.path == path,
  );

  Future<void> type(WidgetTester tester, String pin) async {
    for (final digit in pin.split('')) {
      await tester.tap(find.text(digit).last);
      await tester.pump();
    }
  }

  Future<void> tapConfirm(WidgetTester tester) async {
    await tester.tap(find.text(t.common_confirm), warnIfMissed: false);
    await tester.pump();
    await tester.pump();
  }

  ProviderContainer containerOf(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(Navigator).first));

  Finder spinner() => find.byType(CircularProgressIndicator);

  Future<void> pumpApp(WidgetTester tester) async {
    usePhoneSize(tester);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    kdf = HeldPinKdf();
    opened = OpenedRoutes();
    router = GoRouter(
      initialLocation: '/before',
      routes: [
        GoRoute(
          path: '/before',
          builder: (_, _) => const Scaffold(body: Text('settings')),
        ),
        route('/setup/pin/confirm'),
        opened.stub('/setup/biometric'),
        opened.stub('/setup/wallet-import-loading'),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      setupTestApp(
        router: router,
        overrides: [
          pinKdfProvider.overrideWithValue(kdf),
          biometricServiceProvider.overrideWithValue(
            FakeBiometrics(passcodeDevice),
          ),
        ],
      ),
    );
    await settle(tester);
  }

  testWidgets('a second tap while the first PIN is saved writes nothing '
      'more, and the first save still goes on', (tester) async {
    await pumpApp(tester);
    router.push('/setup/pin/confirm', extra: {'pin': '111111'});
    await settle(tester);

    kdf.hold();
    await type(tester, '111111');
    await tapConfirm(tester);
    // The button shows the save in progress and takes no other tap.
    expect(spinner(), findsOneWidget);
    await tapConfirm(tester);
    await tapConfirm(tester);
    expect(kdf.started, 1);

    kdf.release();
    await settle(tester);

    expect(opened.last, '/setup/wallet-import-loading');
    expect(find.text(t.pin_change_unauthorized), findsNothing);
    expect(find.text(t.pin_save_error), findsNothing);
    final pins = containerOf(tester).read(pinServiceProvider);
    expect(await pins.verify('111111'), isA<PinAccepted>());
  });

  testWidgets('a second tap while a changed PIN is saved does not report '
      'the change as refused: the PIN changes and the screen closes', (
    tester,
  ) async {
    await pumpApp(tester);
    final container = containerOf(tester);
    final first = await container
        .read(pinServiceProvider)
        .create('111111', authorization: const InitialPinSetup())
        .run();
    expect(first.isRight(), isTrue);

    final token = container
        .read(pinChangeAuthorizationProvider.notifier)
        .issue();
    router.push(
      '/setup/pin/confirm',
      extra: {'pin': '222222', 'authorization': token},
    );
    await settle(tester);

    kdf.hold();
    await type(tester, '222222');
    await tapConfirm(tester);
    expect(spinner(), findsOneWidget);
    await tapConfirm(tester);
    await tapConfirm(tester);
    // A refused second write would have closed the screen with the error
    // already, before the first save ends.
    expect(find.text(t.pin_change_unauthorized), findsNothing);
    expect(kdf.started, 1);

    kdf.release();
    await settle(tester);

    expect(find.text(t.pin_change_unauthorized), findsNothing);
    expect(find.text(t.pin_save_error), findsNothing);
    expect(find.text('settings'), findsOneWidget);
    final pins = container.read(pinServiceProvider);
    expect(await pins.verify('222222'), isA<PinAccepted>());
  });
}
