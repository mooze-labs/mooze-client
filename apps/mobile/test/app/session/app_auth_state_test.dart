import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/app/session/app_auth_state.dart';

void main() {
  late AppAuthState auth;
  late int notified;

  setUp(() {
    auth = AppAuthState();
    notified = 0;
    auth.addListener(() => notified++);
  });

  test('a process starts unknown, with nothing unlocked', () {
    expect(auth.status, AuthStatus.unknown);
    expect(auth.isAuthenticated, isFalse);
    expect(auth.lockedBehindOverlay, isFalse);
    expect(auth.finishingOnboarding, isFalse);
  });

  test('boot decides: no wallet, or a wallet behind the PIN', () {
    auth.setNoWallet();
    expect(auth.status, AuthStatus.noWallet);
    auth.lock();
    expect(auth.status, AuthStatus.locked);
    expect(auth.lockedBehindOverlay, isFalse, reason: 'nothing unlocked yet');
    expect(notified, 2);
  });

  test('the PIN authenticates the process', () {
    auth.lock();
    auth.authenticate();
    expect(auth.status, AuthStatus.authenticated);
    expect(auth.isAuthenticated, isTrue);
  });

  test('the session lock covers an unlocked process and keeps its pages', () {
    auth.lock();
    auth.authenticate();
    auth.lockSession();
    expect(auth.status, AuthStatus.locked);
    expect(auth.lockedBehindOverlay, isTrue);
    auth.authenticate();
    expect(auth.status, AuthStatus.authenticated);
  });

  test('the session lock does nothing before an unlock', () {
    auth.lock();
    auth.lockSession();
    expect(auth.lockedBehindOverlay, isFalse);
    auth.setNoWallet();
    auth.lockSession();
    expect(auth.status, AuthStatus.noWallet);
  });

  test('a lock from boot is hard: the pages need the PIN again', () {
    auth.lock();
    auth.authenticate();
    auth.lock();
    expect(auth.status, AuthStatus.locked);
    expect(auth.lockedBehindOverlay, isFalse);
  });

  test('the first PIN of a wallet authenticates and opens the end of '
      'onboarding until it ends', () {
    auth.setNoWallet();
    auth.completeInitialPinSetup();
    expect(auth.status, AuthStatus.authenticated);
    expect(auth.finishingOnboarding, isTrue);
    auth.endOnboarding();
    expect(auth.finishingOnboarding, isFalse);
  });

  test('the wallet of an earlier installation opens through the loading of '
      'the wallet once its PIN is confirmed, and not before', () {
    auth.lock();
    auth.openPreviousWallet();
    expect(auth.finishingOnboarding, isFalse);

    auth.authenticate();
    auth.openPreviousWallet();
    expect(auth.status, AuthStatus.authenticated);
    expect(auth.finishingOnboarding, isTrue);
    auth.endOnboarding();
    expect(auth.finishingOnboarding, isFalse);
  });

  test('deleting the wallet forgets the unlock and the end of onboarding', () {
    auth.lock();
    auth.authenticate();
    auth.completeInitialPinSetup();
    auth.rememberPendingLocation('/settings');
    auth.setNoWallet();
    expect(auth.status, AuthStatus.noWallet);
    expect(auth.finishingOnboarding, isFalse);
    expect(auth.takePendingLocation(), isNull);
    auth.lockSession();
    expect(auth.lockedBehindOverlay, isFalse);
  });

  group('pending location', () {
    test('keeps the last internal location and hands it over once', () {
      auth.rememberPendingLocation('/home');
      auth.rememberPendingLocation('/settings/security?tab=1');
      expect(auth.takePendingLocation(), '/settings/security?tab=1');
      expect(auth.takePendingLocation(), isNull);
    });

    test('never keeps external input', () {
      for (final location in [
        'bitcoin:/settings',
        'https://evil.example/home',
        '//evil.example/home',
        'settings',
        '',
      ]) {
        auth.rememberPendingLocation(location);
        expect(auth.takePendingLocation(), isNull, reason: location);
      }
    });
  });
}
