import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:mooze_mobile/features/wallet/domain/repositories/balance_snapshot_store.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';

/// [BalanceSnapshotStore] backed by [SharedPreferences].
///
/// One key per wallet: `balance_snapshot_v1_<walletId>`. The value is a JSON
/// object:
///
/// ```json
/// { "savedAt": 1700000000000, "balances": { "<assetId>": "<sats>" } }
/// ```
///
/// BigInt amounts are persisted as decimal strings — JSON has no integer type
/// wide enough to hold satoshi totals safely, and `double` would lose
/// precision. All operations handle their own errors, and log them, so a
/// storage fault can never break a sync or a wallet open.
class SharedPreferencesBalanceSnapshotStore implements BalanceSnapshotStore {
  SharedPreferencesBalanceSnapshotStore({
    Future<SharedPreferences> Function()? preferences,
  }) : _preferences = preferences ?? SharedPreferences.getInstance;

  /// Shared prefix for every per-wallet snapshot key. The `_v1_` segment
  /// lets the serialization format evolve without colliding with old data.
  static const String keyPrefix = 'balance_snapshot_v1_';

  static const _tag = 'BalanceSnapshotStore';

  final Future<SharedPreferences> Function() _preferences;
  final _log = AppLoggerService();

  String _keyFor(String walletId) => '$keyPrefix$walletId';

  @override
  Future<void> save(String walletId, BalanceSnapshot snapshot) async {
    try {
      final prefs = await _preferences();
      final balances = <String, String>{};
      snapshot.balances.forEach((asset, amount) {
        balances[asset.id] = amount.toString();
      });
      final payload = jsonEncode({
        'savedAt': snapshot.savedAt.millisecondsSinceEpoch,
        'balances': balances,
      });
      await prefs.setString(_keyFor(walletId), payload);
    } catch (e, st) {
      // Best-effort persistence: never let a write fault abort a sync. The
      // live balances stay right; only the next cold start shows older ones.
      _log.caught(_tag, 'snapshot not saved', e, stackTrace: st);
    }
  }

  @override
  Future<BalanceSnapshot?> load(String walletId) async {
    try {
      final prefs = await _preferences();
      final raw = prefs.getString(_keyFor(walletId));
      if (raw == null || raw.isEmpty) return null;

      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final savedAtMs = decoded['savedAt'] as int?;
      final rawBalances = decoded['balances'];
      if (savedAtMs == null || rawBalances is! Map) return null;

      final balances = <Asset, BigInt>{};
      rawBalances.forEach((assetId, value) {
        final amount = BigInt.tryParse(value.toString());
        // An asset Mooze does not know is skipped, never read as BTC.
        final asset = Asset.tryFromId(assetId as String);
        if (amount != null && asset != null) {
          balances[asset] = amount;
        }
      });

      return BalanceSnapshot(
        balances: balances,
        savedAt: DateTime.fromMillisecondsSinceEpoch(savedAtMs),
      );
    } catch (e, st) {
      // Corrupt entry: treat as absent rather than crashing the wallet open.
      // The next completed sync writes a new one.
      _log.caught(_tag, 'snapshot unreadable, ignored', e, stackTrace: st);
      return null;
    }
  }

  @override
  Future<void> clear(String walletId) async {
    try {
      final prefs = await _preferences();
      await prefs.remove(_keyFor(walletId));
    } catch (e, st) {
      // Best-effort: the wallet id rotates on delete and import, so a
      // snapshot left behind is never read for another wallet.
      _log.caught(_tag, 'snapshot not cleared', e, stackTrace: st);
    }
  }

  @override
  Future<void> clearAll() async {
    try {
      final prefs = await _preferences();
      final keys =
          prefs.getKeys().where((k) => k.startsWith(keyPrefix)).toList();
      for (final k in keys) {
        await prefs.remove(k);
      }
    } catch (e, st) {
      // Best-effort, as in [clear]. The wallet cleanup removes the keys
      // itself and reports a failure.
      _log.caught(_tag, 'snapshots not cleared', e, stackTrace: st);
    }
  }
}
