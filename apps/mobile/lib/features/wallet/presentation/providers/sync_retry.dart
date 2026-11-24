import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mooze_mobile/features/wallet_level/presentation/providers/wallet_levels_provider.dart';
import 'package:mooze_mobile/shared/authentication/providers/ensure_auth_session_provider.dart';
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';
import 'package:mooze_mobile/shared/connectivity/widgets/api_down_indicator.dart';
import 'package:mooze_mobile/shared/connectivity/widgets/sync_error_indicator.dart';
import 'package:mooze_mobile/shared/user/providers/user_data_provider.dart';

/// Checks the session with the Mooze services again, and reloads what came
/// with it. The retry of the status island runs it, and
/// [sessionRecoveryProvider] when the device is back online.
///
/// A failure shows on the status island and its banner, in generic words:
/// the user is never told that the API or the server failed.
void recheckSession(WidgetRef ref) => _recheckSession(ref.invalidate, ref.read);

/// Checks the session again by itself when the device is back online and
/// its last check failed. The supervisor brings the wallet back then, not
/// the session. A session that was fine is not checked again.
///
/// It adds nothing to the screen: the island and the banner show its
/// outcome as they show the outcome of their own retry. The app keeps it
/// alive from its root.
final sessionRecoveryProvider = Provider<void>((ref) {
  ref.listen<bool>(isOnlineProvider, (was, now) {
    if (was != false || !now) return;
    final failed = ref.read(syncErrorProvider) || ref.read(apiDownProvider);
    if (failed) _recheckSession(ref.invalidate, ref.read);
  });
});

void _recheckSession(
  void Function(ProviderOrFamily provider) invalidate,
  T Function<T>(ProviderListenable<T> provider) read,
) {
  invalidate(ensureAuthSessionProvider);
  invalidate(walletLevelsProvider);
  invalidate(userDataProvider);
  // The check runs now, even where no screen watches it. Its outcome is in
  // the flags it sets.
  read(ensureAuthSessionProvider.future).ignore();
}
