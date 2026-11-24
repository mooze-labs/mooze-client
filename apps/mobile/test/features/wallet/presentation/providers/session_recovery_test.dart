import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/sync_retry.dart';
import 'package:mooze_mobile/features/wallet_level/presentation/providers/wallet_levels_provider.dart';
import 'package:mooze_mobile/shared/authentication/providers/ensure_auth_session_provider.dart';
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';
import 'package:mooze_mobile/shared/connectivity/widgets/api_down_indicator.dart';
import 'package:mooze_mobile/shared/connectivity/widgets/sync_error_indicator.dart';
import 'package:mooze_mobile/shared/user/entities.dart';
import 'package:mooze_mobile/shared/user/providers/user_data_provider.dart';

final _online = StateProvider<bool>((ref) => true);

/// How many times each part of the session was loaded.
class _Loads {
  int session = 0;
  int levels = 0;
  int user = 0;
}

class _FakeUserData extends UserDataNotifier {
  _FakeUserData(this.loads);

  final _Loads loads;

  @override
  FutureOr<Either<String, User>> build() {
    loads.user++;
    return const Left('not needed');
  }
}

/// The session parts in use, as on the home, and the recovery the app
/// keeps from its root.
ProviderContainer _app(_Loads loads) {
  final container = ProviderContainer(
    overrides: [
      isOnlineProvider.overrideWith((ref) => ref.watch(_online)),
      ensureAuthSessionProvider.overrideWith((ref) async {
        loads.session++;
        return false;
      }),
      walletLevelsProvider.overrideWith((ref) async {
        loads.levels++;
        return const [];
      }),
      userDataProvider.overrideWith(() => _FakeUserData(loads)),
    ],
  );
  container.listen(ensureAuthSessionProvider, (_, _) {});
  container.listen(walletLevelsProvider, (_, _) {});
  container.listen(userDataProvider, (_, _) {});
  container.read(sessionRecoveryProvider);
  return container;
}

Future<void> _settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  for (final (name, flag) in [
    ('the sync error of the island', syncErrorProvider),
    ('the banner of the services down', apiDownProvider),
  ]) {
    test('back online after a failed session check ($name): the session is '
        'checked again, with the levels and the user', () async {
      final loads = _Loads();
      final container = _app(loads);
      addTearDown(container.dispose);
      await _settle();
      expect((loads.session, loads.levels, loads.user), (1, 1, 1));
      container.read(flag.notifier).state = true;

      // Going offline checks nothing.
      container.read(_online.notifier).state = false;
      await _settle();
      expect(loads.session, 1);

      container.read(_online.notifier).state = true;
      await _settle();
      expect((loads.session, loads.levels, loads.user), (2, 2, 2));
    });
  }

  test('a session that was fine is not checked again when the device is '
      'back online', () async {
    final loads = _Loads();
    final container = _app(loads);
    addTearDown(container.dispose);
    await _settle();

    container.read(_online.notifier).state = false;
    await _settle();
    container.read(_online.notifier).state = true;
    await _settle();
    expect((loads.session, loads.levels, loads.user), (1, 1, 1));
  });

  test('the check runs even where no screen watches the session', () async {
    final loads = _Loads();
    final container = ProviderContainer(
      overrides: [
        isOnlineProvider.overrideWith((ref) => ref.watch(_online)),
        ensureAuthSessionProvider.overrideWith((ref) async {
          loads.session++;
          return false;
        }),
      ],
    );
    addTearDown(container.dispose);
    container.read(sessionRecoveryProvider);
    // The home checked it once, and the user went on to another screen.
    await container.read(ensureAuthSessionProvider.future);
    container.read(syncErrorProvider.notifier).state = true;

    container.read(_online.notifier).state = false;
    await _settle();
    container.read(_online.notifier).state = true;
    await _settle();
    expect(loads.session, 2);
  });
}
