import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mooze_mobile/app/session/previous_install.dart';
import 'package:mooze_mobile/shared/storage/keychain_migration.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Preferences of a process stopped while it writes the install id.
class _StoppingPreferences extends Mock implements SharedPreferences {}

Future<SharedPreferences> _launch(Map<String, Object> stored) async {
  SharedPreferences.setMockInitialValues(stored);
  final prefs = await SharedPreferences.getInstance();
  await PreviousInstall(prefs).recordLaunch();
  return prefs;
}

void main() {
  test('a new container records its id and asks about any wallet it '
      'finds', () async {
    final prefs = await _launch({});

    expect(prefs.getString(PreviousInstall.installIdKey), isNotEmpty);
    expect(PreviousInstall(prefs).walletPending, isTrue);
  });

  test('the first launch after an update from a version without the id '
      'asks nothing', () async {
    // What the store version keeps for a user with a wallet.
    final prefs = await _launch({
      'onboarding_completed': true,
      'lastAuthTime': 1700000000000,
    });

    expect(prefs.getString(PreviousInstall.installIdKey), isNotEmpty);
    expect(PreviousInstall(prefs).walletPending, isFalse);
  });

  test('any preference of an earlier run tells an update', () async {
    final prefs = await _launch({'theme_mode': 'dark'});

    expect(PreviousInstall(prefs).walletPending, isFalse);
  });

  test('the flag of the Keychain move, written by this launch, is no sign '
      'of an earlier run', () async {
    final prefs = await _launch({KeychainMigration.doneKey: true});

    expect(PreviousInstall(prefs).walletPending, isTrue);
  });

  test('a stop between the two writes asks again at the next launch', () async {
    final prefs = await _launch({PreviousInstall.walletPendingKey: true});

    expect(PreviousInstall(prefs).walletPending, isTrue);
    expect(prefs.getString(PreviousInstall.installIdKey), isNotEmpty);
  });

  test('the mark lands before the id, so a stop between them asks at the '
      'next launch', () async {
    final prefs = _StoppingPreferences();
    when(() => prefs.containsKey(any())).thenReturn(false);
    when(() => prefs.getKeys()).thenReturn(<String>{});
    when(() => prefs.setBool(any(), any())).thenAnswer((_) async => true);
    when(() => prefs.setString(any(), any())).thenThrow(StateError('stopped'));

    await expectLater(PreviousInstall(prefs).recordLaunch(), throwsStateError);

    verify(
      () => prefs.setBool(PreviousInstall.walletPendingKey, true),
    ).called(1);
  });

  test('later launches of the container change nothing', () async {
    final first = await _launch({});
    final id = first.getString(PreviousInstall.installIdKey)!;
    await PreviousInstall(first).resolve();

    final later = await _launch({
      PreviousInstall.installIdKey: id,
      'onboarding_completed': true,
    });

    expect(later.getString(PreviousInstall.installIdKey), id);
    expect(PreviousInstall(later).walletPending, isFalse);
  });

  test('a pending choice survives later launches until it is made', () async {
    final prefs = await _launch({
      PreviousInstall.installIdKey: 'id-1',
      PreviousInstall.walletPendingKey: true,
      'onboarding_completed': true,
    });

    final previous = PreviousInstall(prefs);
    expect(previous.walletPending, isTrue);
    expect(await previous.resolve(), isTrue);
    expect(previous.walletPending, isFalse);
  });
}
