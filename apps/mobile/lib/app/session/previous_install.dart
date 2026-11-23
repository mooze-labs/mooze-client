import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../shared/storage/keychain_migration.dart';
import '../../shared/user/providers/user_service_provider.dart';

/// Tells a reinstall from an update, so that a wallet left in the Keychain
/// by an earlier installation never opens without the user's choice.
///
/// iOS keeps the Keychain items when the app is deleted, and deletes the
/// app's container: its preferences, files and databases. A container with
/// no [installIdKey] is either a new install or the first launch after an
/// update from a version without it. The preferences tell them apart: every
/// earlier version wrote some before a wallet could exist (the onboarding,
/// the unlock session), and an update keeps them, while a reinstall starts
/// with none. They are read once, in memory, before anything of this launch
/// writes there; files and the database would need the disk, and this
/// launch may create them first.
///
/// A new container records [walletPendingKey] before [installIdKey]. If the
/// splash then finds a recovery phrase, it came from an earlier
/// installation, and the user chooses: use it with its PIN, or remove it.
class PreviousInstall {
  PreviousInstall(this._preferences);

  final SharedPreferences _preferences;

  /// Set at the first launch of this container.
  static const String installIdKey = 'install_id';

  /// Set while a wallet found in the Keychain may come from an earlier
  /// installation and the user has not chosen yet.
  static const String walletPendingKey = 'previous_install_wallet_pending';

  /// The keys this launch may have written before [recordLaunch]: no sign
  /// of an earlier run.
  static const Set<String> _ownKeys = {
    installIdKey,
    walletPendingKey,
    KeychainMigration.doneKey,
  };

  /// Records the first launch of this container. Run it once per launch,
  /// before anything else writes the preferences.
  Future<void> recordLaunch() async {
    if (_preferences.containsKey(installIdKey)) return;
    final earlierRun = _preferences.getKeys().any(
      (key) => !_ownKeys.contains(key),
    );
    // Before the id: a stop between the two writes repeats the check.
    if (!earlierRun) await _preferences.setBool(walletPendingKey, true);
    await _preferences.setString(installIdKey, const Uuid().v4());
  }

  /// Whether a wallet found now awaits the user's choice.
  bool get walletPending => _preferences.getBool(walletPendingKey) ?? false;

  /// The user chose, or no wallet of an earlier installation is left.
  /// False if the mark may still be stored.
  Future<bool> resolve() => _preferences.remove(walletPendingKey);
}

final previousInstallProvider = Provider<PreviousInstall>(
  (ref) => PreviousInstall(ref.watch(sharedPreferencesProvider)),
);
