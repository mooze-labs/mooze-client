import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/shared/storage/mnemonic_prefetch.dart';

/// Counts the wallets this process has held. Creating, importing and
/// deleting a wallet move it on, and whatever keeps the mnemonic in memory
/// watches it, so nothing read from one wallet outlives it.
class WalletEpochNotifier extends Notifier<int> {
  @override
  int build() => 0;

  /// Another wallet (or none) is in secure storage now. The boot prefetch
  /// of the mnemonic goes with the old one, so the next read reaches the
  /// storage.
  void bump() {
    MnemonicPrefetch.clear();
    state++;
  }
}

final walletEpochProvider = NotifierProvider<WalletEpochNotifier, int>(
  WalletEpochNotifier.new,
);
