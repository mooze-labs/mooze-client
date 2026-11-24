import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mooze_mobile/features/sync/presentation/providers/sync_supervisor_provider.dart';
import 'package:mooze_mobile/features/wallet_level/presentation/providers/wallet_levels_provider.dart';
import 'package:mooze_mobile/shared/authentication/providers/ensure_auth_session_provider.dart';
import 'package:mooze_mobile/shared/user/providers/user_data_provider.dart';

/// Checks the session with the Mooze services again, and reloads what came
/// with it. Both retries after a failed sync run it: the one of the status
/// island and the one under the balance.
///
/// A failure shows on the status island and its banner, in generic words:
/// the user is never told that the API or the server failed.
void recheckSession(WidgetRef ref) {
  ref.invalidate(ensureAuthSessionProvider);
  ref.invalidate(walletLevelsProvider);
  ref.invalidate(userDataProvider);
  // The check runs now, even where no status shows it, as on the holdings
  // screen. Its outcome is in the flags it sets.
  ref.read(ensureAuthSessionProvider.future).ignore();
}

/// The "Tentar de novo" under the balance: the supervisor opens or
/// reconnects the wallet and syncs it, and the session is checked again.
/// Completes when the attempt of the supervisor ends.
Future<void> retryBalanceSync(WidgetRef ref) async {
  recheckSession(ref);
  await ref.read(syncSupervisorProvider)?.retryNow();
}
