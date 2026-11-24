import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/shared/key_management/pin/pin_lockout.dart';
import 'package:mooze_mobile/shared/key_management/pin/pin_service.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';
import 'package:mooze_mobile/shared/key_management/store/key_store.dart';
import 'package:mooze_mobile/shared/key_management/store/mnemonic_store.dart';

import '../../support/fake_clock.dart';
import '../../support/fake_pin_kdf.dart';

/// Secure storage, in memory. It survives a new [PinService], as the
/// keychain survives a restart.
class _MemoryKeyStore implements KeyStore {
  final keys = <String, String>{};
  bool failWrites = false;

  @override
  TaskEither<String, Option<String>> getKey(String key) =>
      TaskEither.right(Option.fromNullable(keys[key]));

  @override
  TaskEither<String, Unit> saveKey(String key, String value) {
    if (failWrites) return TaskEither.left('keychain unavailable');
    keys[key] = value;
    return TaskEither.right(unit);
  }

  @override
  TaskEither<String, Unit> deleteKey(String key) {
    keys.remove(key);
    return TaskEither.right(unit);
  }
}

class _Wallet implements MnemonicStore {
  _Wallet(this.mnemonic, {this.readError});
  final String? mnemonic;

  /// The error of a read of the phrase; null lets the read through.
  final String? readError;

  @override
  TaskEither<String, Option<String>> getMnemonic() => readError != null
      ? TaskEither.left(readError!)
      : TaskEither.right(Option.fromNullable(mnemonic));

  @override
  TaskEither<String, Unit> saveMnemonic(String mnemonic) =>
      TaskEither.right(unit);

  @override
  String generateMnemonic({bool extendedPhrase = true}) => _phrase;
}

const _pin = '135790';
const _wrong = '000000';
const _phrase =
    'abandon abandon abandon abandon abandon abandon '
    'abandon abandon abandon abandon abandon about';

void main() {
  late _MemoryKeyStore storage;
  late FakeClock clock;
  late FakePinKdf kdf;

  /// A service over the same storage, as after a restart.
  PinService service() => PinService(keyStore: storage, kdf: kdf, clock: clock);

  setUp(() {
    storage = _MemoryKeyStore();
    clock = FakeClock(DateTime.utc(2026, 11, 22, 12));
    kdf = FakePinKdf();
  });

  Future<void> givenPin(PinService pins) async {
    final r = await pins
        .create(_pin, authorization: const InitialPinSetup())
        .run();
    expect(r.isRight(), isTrue);
  }

  /// Types the wrong PIN once; the check must be open.
  Future<PinLockoutStatus> fail(PinService pins) async {
    final check = await pins.verify(_wrong);
    expect(check, isA<PinRejected>());
    return (check as PinRejected).status;
  }

  group('create and verify', () {
    test('a new PIN is stored as a v2 KDF hash, never as SHA-256', () async {
      await givenPin(service());

      expect(storage.keys[PinService.hashKey], startsWith('v2\$'));
      expect(storage.keys.containsKey(PinService.legacySaltKey), isFalse);
      expect(await service().hasPin(), isTrue);
    });

    test('the right PIN is accepted and a wrong one rejected', () async {
      final pins = service();
      await givenPin(pins);

      expect(await pins.verify(_pin), isA<PinAccepted>());
      expect(await pins.verify(_wrong), isA<PinRejected>());
    });

    test('a short PIN is refused and nothing is written', () async {
      final r = await service()
          .create('12345', authorization: const InitialPinSetup())
          .run();

      expect(r.isLeft(), isTrue);
      expect(storage.keys, isEmpty);
    });

    test('without a PIN, a check is unavailable, not accepted', () async {
      expect(await service().verify(_pin), isA<PinUnavailable>());
    });
  });

  group('lockout', () {
    test('each wrong PIN counts, and the right one clears the count', () async {
      final pins = service();
      await givenPin(pins);

      expect((await fail(pins)).failures, 1);
      expect((await fail(pins)).failures, 2);
      expect(await pins.verify(_pin), isA<PinAccepted>());
      expect((await pins.status()).failures, 0);
    });

    test(
      'every step of the schedule holds the next check until it ends',
      () async {
        final pins = service();
        await givenPin(pins);
        for (var i = 0; i < 4; i++) {
          expect((await fail(pins)).wait, Duration.zero);
        }

        const steps = [
          Duration(seconds: 30),
          Duration(minutes: 1),
          Duration(minutes: 5),
          Duration(minutes: 15),
          Duration(hours: 1),
        ];
        for (final wait in steps) {
          final status = await fail(pins);
          expect(status.wait, wait);
          expect(status.hardLocked, isFalse);

          // One second short of the end, the PIN is not even checked.
          clock.advance(wait - const Duration(seconds: 1));
          final verifiesBefore = kdf.verifies;
          final early = await pins.verify(_pin);
          expect(early, isA<PinLockedOut>());
          expect(
            (early as PinLockedOut).status.wait,
            const Duration(seconds: 1),
          );
          expect(kdf.verifies, verifiesBefore, reason: 'no hash while locked');

          clock.advance(const Duration(seconds: 1));
          expect((await pins.status()).blocked, isFalse);
        }
      },
    );

    test('the tenth wrong PIN locks hard: no PIN opens, not even the right '
        'one, and no time ends it', () async {
      final pins = service();
      await givenPin(pins);
      late PinLockoutStatus status;
      for (var i = 0; i < pinHardLockFailures; i++) {
        status = await fail(pins);
        clock.advance(status.wait);
      }

      expect(status.hardLocked, isTrue);
      clock.advance(const Duration(days: 365));
      final check = await pins.verify(_pin);
      expect(check, isA<PinLockedOut>());
      expect((check as PinLockedOut).status.hardLocked, isTrue);
    });

    test('the count and the wait survive a restart', () async {
      await givenPin(service());
      for (var i = 0; i < 5; i++) {
        await fail(service());
      }

      final restarted = service();
      final status = await restarted.status();
      expect(status.failures, 5);
      expect(status.wait, const Duration(seconds: 30));
      expect(await restarted.verify(_pin), isA<PinLockedOut>());
    });

    test('a check counts before the hash runs, so a kill during the hash '
        'still spends the attempt', () async {
      await givenPin(service());
      kdf.verifyError = StateError('process killed');

      expect(await service().verify(_pin), isA<PinUnavailable>());

      kdf.verifyError = null;
      expect((await service().status()).failures, 1);
    });

    test('a check that cannot be counted is not made', () async {
      final pins = service();
      await givenPin(pins);
      storage.failWrites = true;

      expect(await pins.verify(_pin), isA<PinUnavailable>());
      expect(kdf.verifies, 0);
    });

    test('setting the clock back does not shorten the wait', () async {
      final pins = service();
      await givenPin(pins);
      for (var i = 0; i < 7; i++) {
        final status = await fail(pins);
        clock.advance(status.wait);
      }
      // The eighth failure: 15 minutes.
      expect((await fail(pins)).wait, const Duration(minutes: 15));
      clock.advance(const Duration(minutes: 5));
      expect((await pins.status()).wait, const Duration(minutes: 10));

      clock.set(clock.now().subtract(const Duration(days: 30)));
      expect((await pins.status()).wait, const Duration(minutes: 10));
      expect(await pins.verify(_pin), isA<PinLockedOut>());

      clock.advance(const Duration(minutes: 10));
      expect(await pins.verify(_pin), isA<PinAccepted>());
    });

    test('a damaged lockout record counts as a hard lock', () async {
      final pins = service();
      await givenPin(pins);
      storage.keys[PinService.lockoutKey] = '{not json';

      final check = await pins.verify(_pin);
      expect(check, isA<PinLockedOut>());
      expect((check as PinLockedOut).status.hardLocked, isTrue);
    });

    test(
      'a biometric forgives earlier wrong PINs, but not a hard lock',
      () async {
        final pins = service();
        await givenPin(pins);
        await fail(pins);
        await fail(pins);
        await pins.forgiveFailures();
        expect((await pins.status()).failures, 0);

        for (var i = 0; i < pinHardLockFailures; i++) {
          clock.advance((await fail(pins)).wait);
        }
        await pins.forgiveFailures();
        expect((await pins.status()).hardLocked, isTrue);
      },
    );

    test('a new PIN clears the lockout', () async {
      final pins = service();
      await givenPin(pins);
      for (var i = 0; i < 5; i++) {
        await fail(pins);
      }
      storage.keys.remove(PinService.hashKey);

      await givenPin(pins);
      expect((await pins.status()).failures, 0);
    });
  });

  group('recovery by the recovery phrase', () {
    Future<PinService> hardLocked() async {
      final pins = service();
      await givenPin(pins);
      for (var i = 0; i < pinHardLockFailures; i++) {
        clock.advance((await fail(pins)).wait);
      }
      expect((await pins.status()).hardLocked, isTrue);
      return pins;
    }

    test(
      'the wallet phrase lifts the hard lock, and the PIN opens again',
      () async {
        final pins = await hardLocked();

        // Spacing and case do not matter.
        final typed = '  ${_phrase.toUpperCase().replaceAll(' ', '   ')} ';
        expect(
          await pins.recoverWithPhrase(typed, _Wallet(_phrase)),
          isA<PhraseAccepted>(),
        );

        expect((await pins.status()).blocked, isFalse);
        expect(await pins.verify(_pin), isA<PinAccepted>());
      },
    );

    test('another phrase changes nothing', () async {
      final pins = await hardLocked();
      const other =
          'legal winner thank year wave sausage '
          'worth useful legal winner thank yellow';

      expect(
        await pins.recoverWithPhrase(other, _Wallet(_phrase)),
        isA<PhraseRejected>(),
      );
      expect(
        await pins.recoverWithPhrase(
          _phrase.replaceFirst('about', 'above'),
          _Wallet(_phrase),
        ),
        isA<PhraseRejected>(),
      );
      expect((await pins.status()).hardLocked, isTrue);
      expect(storage.keys[PinService.hashKey], isNotNull, reason: 'no wipe');
    });

    test('without a stored wallet, nothing is recovered', () async {
      final pins = await hardLocked();
      expect(
        await pins.recoverWithPhrase(_phrase, _Wallet(null)),
        isA<PhraseRejected>(),
      );
      expect((await pins.status()).hardLocked, isTrue);
    });

    test('a phrase that cannot be read is no answer: the right and a wrong '
        'phrase get the same, and the lockout stays as it was', () async {
      final pins = await hardLocked();
      final before = storage.keys[PinService.lockoutKey];
      final unreadable = _Wallet(_phrase, readError: 'keychain locked');

      for (final typed in [_phrase, _phrase.replaceFirst('about', 'above')]) {
        expect(
          await pins.recoverWithPhrase(typed, unreadable),
          isA<PhraseUnavailable>().having(
            (r) => r.reason,
            'reason',
            'keychain locked',
          ),
        );
      }
      expect(storage.keys[PinService.lockoutKey], before);
      expect((await pins.status()).hardLocked, isTrue);
    });

    test('the right phrase whose lockout cannot be cleared is unavailable, '
        'not rejected, and recovers once the storage works', () async {
      final pins = await hardLocked();
      final before = storage.keys[PinService.lockoutKey];

      storage.failWrites = true;
      expect(
        await pins.recoverWithPhrase(_phrase, _Wallet(_phrase)),
        isA<PhraseUnavailable>(),
      );
      expect(storage.keys[PinService.lockoutKey], before);

      storage.failWrites = false;
      expect(
        await pins.recoverWithPhrase(_phrase, _Wallet(_phrase)),
        isA<PhraseAccepted>(),
      );
      expect((await pins.status()).blocked, isFalse);
    });
  });

  group('legacy SHA-256 PIN', () {
    setUp(() => storage.keys.addAll(legacyPinValues(_pin)));

    test(
      'it is found, verifies, and is rehashed to v2 on the right PIN',
      () async {
        final pins = service();
        expect(await pins.hasPin(), isTrue);
        expect(await pins.verify(_wrong), isA<PinRejected>());
        expect(storage.keys[PinService.hashKey], isNot(startsWith('v2\$')));

        expect(await pins.verify(_pin), isA<PinAccepted>());

        expect(storage.keys[PinService.hashKey], startsWith('v2\$'));
        expect(storage.keys.containsKey(PinService.legacySaltKey), isFalse);
        expect(await service().verify(_pin), isA<PinAccepted>());
      },
    );

    test('a failed rehash keeps the legacy PIN working', () async {
      final pins = PinService(
        keyStore: storage,
        kdf: _FailingHash(),
        clock: clock,
      );

      expect(await pins.verify(_pin), isA<PinAccepted>());
      expect(storage.keys[PinService.hashKey], isNot(startsWith('v2\$')));
      expect(await pins.verify(_pin), isA<PinAccepted>());
    });

    test('the legacy lockout follows the same schedule', () async {
      final pins = service();
      for (var i = 0; i < 5; i++) {
        await fail(pins);
      }
      expect(await pins.verify(_pin), isA<PinLockedOut>());
    });
  });

  test('a v2 hash with old parameters is rehashed after a right PIN', () async {
    final pins = service();
    await givenPin(pins);
    final before = storage.keys[PinService.hashKey];
    kdf.upgrade = true;

    expect(await pins.verify(_pin), isA<PinAccepted>());
    expect(storage.keys[PinService.hashKey], isNot(before));
  });

  test(
    'deleting the PIN removes the hash, the legacy salt and the lockout',
    () async {
      final pins = service();
      storage.keys.addAll(legacyPinValues(_pin));
      await fail(pins);

      await pins.deletePin().run();

      expect(storage.keys, isEmpty);
      expect(await pins.hasPin(), isFalse);
    },
  );
}

/// A KDF whose hash fails, as the bridge before the library loads.
class _FailingHash extends FakePinKdf {
  @override
  Future<String> hash(String pin) async => throw StateError('no library');
}
