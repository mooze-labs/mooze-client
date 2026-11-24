import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mooze_mobile/features/wallet_level/presentation/providers/wallet_levels_provider.dart';
import 'package:mooze_mobile/shared/authentication/providers/ensure_auth_session_provider.dart';
import 'package:mooze_mobile/shared/user/providers/user_data_provider.dart';

/// Checks the session with the Mooze services again, and reloads what came
/// with it. The retry of the status island runs it.
///
/// A failure shows on the status island and its banner, in generic words:
/// the user is never told that the API or the server failed.
void recheckSession(WidgetRef ref) {
  ref.invalidate(ensureAuthSessionProvider);
  ref.invalidate(walletLevelsProvider);
  ref.invalidate(userDataProvider);
  // The check runs now, even where no screen watches it. Its outcome is in
  // the flags it sets.
  ref.read(ensureAuthSessionProvider.future).ignore();
}
