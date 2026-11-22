import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mooze_mobile/shared/authentication/services/biometric_service_impl.dart';

class _LocalAuth extends Mock implements LocalAuthentication {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/credential');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late _LocalAuth localAuth;
  late List<MethodCall> calls;
  late bool strongAvailable;
  late bool strongResult;

  setUpAll(() => registerFallbackValue(const AuthenticationOptions()));

  setUp(() {
    localAuth = _LocalAuth();
    calls = [];
    strongAvailable = true;
    strongResult = true;
    when(() => localAuth.isDeviceSupported()).thenAnswer((_) async => true);
    when(() => localAuth.canCheckBiometrics).thenAnswer((_) async => true);
    // Android reports a weak face unlock and a fingerprint alike.
    when(
      () => localAuth.getAvailableBiometrics(),
    ).thenAnswer((_) async => [BiometricType.weak, BiometricType.strong]);
    when(
      () => localAuth.authenticate(
        localizedReason: any(named: 'localizedReason'),
        options: any(named: 'options'),
      ),
    ).thenAnswer((_) async => true);
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'canAuthenticateStrong' => strongAvailable,
        'authenticateBiometricStrong' => strongResult,
        _ => null,
      };
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  BiometricServiceImpl service({required bool android}) => BiometricServiceImpl(
    localAuth: localAuth,
    credentialBridge: channel,
    isAndroid: android,
  );

  group('Android', () {
    test('offers biometrics only when a strong one is enrolled', () async {
      expect(
        (await service(android: true).capabilities().run()).hasBiometrics,
        isTrue,
      );
      strongAvailable = false;
      expect(
        (await service(android: true).capabilities().run()).hasBiometrics,
        isFalse,
      );
    });

    test('unlocks through the strong prompt, never local_auth', () async {
      final result = await service(
        android: true,
      ).unlockWithBiometric(reason: 'Unlock', cancelLabel: 'Use PIN').run();

      expect(result.getOrElse((_) => false), isTrue);
      final prompt = calls.singleWhere(
        (c) => c.method == 'authenticateBiometricStrong',
      );
      expect(prompt.arguments, {
        'reason': 'Unlock',
        'title': 'Unlock',
        'cancel': 'Use PIN',
      });
      verifyNever(
        () => localAuth.authenticate(
          localizedReason: any(named: 'localizedReason'),
          options: any(named: 'options'),
        ),
      );
    });

    test('a refused prompt is no unlock', () async {
      strongResult = false;
      final result = await service(
        android: true,
      ).unlockWithBiometric(reason: 'Unlock').run();
      expect(result.getOrElse((_) => true), isFalse);
    });
  });

  group('iOS', () {
    test('keeps local_auth, biometrics only, and no Android bridge', () async {
      final result = await service(
        android: false,
      ).unlockWithBiometric(reason: 'Unlock').run();

      expect(result.getOrElse((_) => false), isTrue);
      final options =
          verify(
                () => localAuth.authenticate(
                  localizedReason: 'Unlock',
                  options: captureAny(named: 'options'),
                ),
              ).captured.single
              as AuthenticationOptions;
      expect(options.biometricOnly, isTrue);
      expect(calls, isEmpty);
      expect(
        (await service(android: false).capabilities().run()).hasBiometrics,
        isTrue,
      );
    });
  });
}
