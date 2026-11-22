import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/features/settings/domain/entities/delete_authorization.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/delete_authorization_provider.dart';
import 'package:mooze_mobile/shared/clock/clock.dart';

class _Clock implements Clock {
  DateTime current = DateTime.utc(2026, 11, 22, 12);

  @override
  DateTime now() => current;

  @override
  Future<void> sleep(Duration duration) async => current = current.add(duration);
}

void main() {
  late _Clock clock;
  late ProviderContainer container;

  setUp(() {
    clock = _Clock();
    container = ProviderContainer(
      overrides: [clockProvider.overrideWithValue(clock)],
    );
  });

  tearDown(() => container.dispose());

  DeleteAuthorizationNotifier gate() =>
      container.read(deleteAuthorizationProvider.notifier);

  test('starts with no authorization', () {
    expect(container.read(deleteAuthorizationProvider), isNull);
    expect(gate().redeem(null), isFalse);
  });

  test('issues a 128-bit random nonce each time', () {
    final first = gate().issue();
    final second = gate().issue();

    expect(first.nonce, matches(RegExp(r'^[0-9a-f]{32}$')));
    expect(second.nonce, isNot(first.nonce));
    expect(container.read(deleteAuthorizationProvider), same(second));
  });

  test('redeems the issued authorization once', () {
    final token = gate().issue();

    expect(gate().accepts(token), isTrue);
    expect(gate().redeem(token), isTrue);
    expect(container.read(deleteAuthorizationProvider), isNull);
    expect(gate().redeem(token), isFalse);
  });

  test('refuses a token whose nonce does not match', () {
    gate().issue();
    final forged = DeleteAuthorization(
      nonce: '0' * 32,
      issuedAt: clock.now(),
    );

    expect(gate().redeem(forged), isFalse);
    expect(container.read(deleteAuthorizationProvider), isNotNull);
  });

  test('refuses an older token once a new one is issued', () {
    final old = gate().issue();
    gate().issue();

    expect(gate().redeem(old), isFalse);
  });

  test('refuses a token after 60 seconds', () {
    final token = gate().issue();
    clock.current = clock.current.add(const Duration(seconds: 61));

    expect(gate().redeem(token), isFalse);
  });

  test('accepts a token just under 60 seconds old', () {
    final token = gate().issue();
    clock.current = clock.current.add(const Duration(seconds: 59));

    expect(gate().redeem(token), isTrue);
  });

  test('refuses a token issued in the future (clock moved back)', () {
    final token = gate().issue();
    clock.current = clock.current.subtract(const Duration(seconds: 5));

    expect(gate().redeem(token), isFalse);
  });
}
