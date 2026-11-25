import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/shared/clock/clock.dart';
import 'package:mooze_mobile/shared/key_management/pin/pin_service.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';
import 'package:mooze_mobile/shared/key_management/store/key_store.dart';

import '../../support/fake_pin_kdf.dart';

class _MemoryKeyStore implements KeyStore {
  final keys = <String, String>{};
  bool failReads = false;

  @override
  TaskEither<String, Option<String>> getKey(String key) => failReads
      ? TaskEither.left('keychain unavailable')
      : TaskEither.right(Option.fromNullable(keys[key]));

  @override
  TaskEither<String, Unit> saveKey(String key, String value) {
    keys[key] = value;
    return TaskEither.right(unit);
  }

  @override
  TaskEither<String, Unit> deleteKey(String key) {
    keys.remove(key);
    return TaskEither.right(unit);
  }
}

class _Clock implements Clock {
  DateTime current = DateTime.utc(2026, 11, 22, 12);

  @override
  DateTime now() => current;

  @override
  Future<void> sleep(Duration duration) async =>
      current = current.add(duration);
}

void main() {
  late _MemoryKeyStore keys;
  late _Clock clock;
  late ProviderContainer container;
  late PinService store;

  PinChangeAuthorizationNotifier gate() =>
      container.read(pinChangeAuthorizationProvider.notifier);

  setUp(() {
    keys = _MemoryKeyStore();
    clock = _Clock();
    container = ProviderContainer(
      overrides: [clockProvider.overrideWithValue(clock)],
    );
    store = PinService(
      keyStore: keys,
      kdf: FakePinKdf(),
      clock: clock,
      redeemChange: gate().redeem,
    );
  });

  tearDown(() => container.dispose());

  Future<void> givenPin(String pin) async {
    final r = await store
        .create(pin, authorization: const InitialPinSetup())
        .run();
    expect(r.isRight(), isTrue);
  }

  Future<bool> validates(String pin) async =>
      await store.verify(pin) is PinAccepted;

  test(
    'the first PIN is written with an initial-setup authorization',
    () async {
      await givenPin('111111');

      expect(await validates('111111'), isTrue);
    },
  );

  test('an existing PIN is never overwritten as an initial setup', () async {
    await givenPin('111111');
    final before = Map.of(keys.keys);

    final r = await store
        .create('222222', authorization: const InitialPinSetup())
        .run();

    expect(r.getLeft().toNullable(), PinService.unauthorized);
    expect(keys.keys, before);
    expect(await validates('111111'), isTrue);
  });

  test('two initial setups at once write one PIN: the one that comes '
      'second finds it stored and is refused', () async {
    final kdf = HeldPinKdf()..hold();
    store = PinService(
      keyStore: keys,
      kdf: kdf,
      clock: clock,
      redeemChange: gate().redeem,
    );

    final first = store
        .create('111111', authorization: const InitialPinSetup())
        .run();
    final second = store
        .create('222222', authorization: const InitialPinSetup())
        .run();
    // Both are under way while the first hash still runs.
    await pumpEventQueue();
    kdf.release();

    expect((await first).isRight(), isTrue);
    expect((await second).getLeft().toNullable(), PinService.unauthorized);
    expect(kdf.started, 1);
    expect(await validates('111111'), isTrue);
  });

  test('a valid change token replaces the PIN and is spent', () async {
    await givenPin('111111');
    final token = gate().issue();

    final r = await store.create('222222', authorization: token).run();

    expect(r.isRight(), isTrue);
    expect(await validates('222222'), isTrue);
    expect(container.read(pinChangeAuthorizationProvider), isNull);
  });

  test('a change token cannot be used twice', () async {
    await givenPin('111111');
    final token = gate().issue();
    await store.create('222222', authorization: token).run();

    final r = await store.create('333333', authorization: token).run();

    expect(r.getLeft().toNullable(), PinService.unauthorized);
    expect(await validates('222222'), isTrue);
  });

  test('an expired change token is refused', () async {
    await givenPin('111111');
    final token = gate().issue();
    clock.current = clock.current.add(const Duration(seconds: 61));

    final r = await store.create('222222', authorization: token).run();

    expect(r.getLeft().toNullable(), PinService.unauthorized);
    expect(await validates('111111'), isTrue);
  });

  test('a token that was not issued is refused', () async {
    await givenPin('111111');
    gate().issue();
    final forged = PinChangeAuthorization(
      nonce: 'a' * 32,
      issuedAt: clock.now(),
    );

    final r = await store.create('222222', authorization: forged).run();

    expect(r.getLeft().toNullable(), PinService.unauthorized);
  });

  test('a change token does not create a first PIN', () async {
    final r = await store.create('222222', authorization: gate().issue()).run();

    expect(r.getLeft().toNullable(), PinService.unauthorized);
    expect(keys.keys, isEmpty);
  });

  test(
    'when the store cannot tell whether a PIN exists, nothing is written',
    () async {
      await givenPin('111111');
      final before = Map.of(keys.keys);
      keys.failReads = true;

      final r = await store
          .create('222222', authorization: const InitialPinSetup())
          .run();

      expect(r.isLeft(), isTrue);
      expect(keys.keys, before);
    },
  );

  test('without a change verifier, every change is refused', () async {
    final plain = PinService(keyStore: keys, kdf: FakePinKdf(), clock: clock);
    await plain.create('111111', authorization: const InitialPinSetup()).run();

    final r = await plain.create('222222', authorization: gate().issue()).run();

    expect(r.getLeft().toNullable(), PinService.unauthorized);
  });

  group('after a recovery by the phrase', () {
    test('the change token does not expire: a day later it still writes '
        'the PIN, once', () async {
      await givenPin('111111');
      final token = gate().issueAfterRecovery();
      clock.current = clock.current.add(const Duration(days: 1));

      final r = await store.create('222222', authorization: token).run();

      expect(r.isRight(), isTrue);
      expect(await validates('222222'), isTrue);
      final again = await store.create('333333', authorization: token).run();
      expect(again.getLeft().toNullable(), PinService.unauthorized);
      expect(await validates('222222'), isTrue);
    });

    test('a clock set back does not spoil it', () async {
      await givenPin('111111');
      final token = gate().issueAfterRecovery();
      clock.current = clock.current.subtract(const Duration(hours: 1));

      expect(gate().accepts(token), isTrue);
    });

    test('leaving the new PIN withdraws it', () async {
      await givenPin('111111');
      final token = gate().issueAfterRecovery();

      gate().revoke(token);

      final r = await store.create('222222', authorization: token).run();
      expect(r.getLeft().toNullable(), PinService.unauthorized);
      expect(await validates('111111'), isTrue);
    });

    test('a forged token that claims a recovery is refused', () async {
      await givenPin('111111');
      gate().issueAfterRecovery();
      final forged = PinChangeAuthorization(
        nonce: 'a' * 32,
        issuedAt: clock.now(),
        afterRecovery: true,
      );

      final r = await store.create('222222', authorization: forged).run();

      expect(r.getLeft().toNullable(), PinService.unauthorized);
    });

    test('a later PIN change from the settings replaces it', () async {
      await givenPin('111111');
      final recovered = gate().issueAfterRecovery();
      final changed = gate().issue();

      expect(gate().accepts(recovered), isFalse);
      expect(gate().accepts(changed), isTrue);
    });
  });

  test('withdrawing another token leaves the outstanding one', () async {
    await givenPin('111111');
    final stale = gate().issue();
    final outstanding = gate().issue();

    gate().revoke(stale);

    expect(gate().accepts(outstanding), isTrue);
  });
}
