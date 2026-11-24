import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show clockProvider;
import 'package:mooze_mobile/shared/authorization/one_time_authorization.dart';

/// Why a PIN may be written. The PIN store refuses every write without one.
sealed class PinWriteAuthorization {
  const PinWriteAuthorization();
}

/// The first PIN of a wallet. Valid only while no PIN is stored.
final class InitialPinSetup extends PinWriteAuthorization {
  const InitialPinSetup();
}

/// A change of an existing PIN, issued after the current PIN was entered
/// with a forced check in the same flow. Single use, valid for a minute.
///
/// Issued after the recovery phrase instead, it does not expire: the user
/// takes the time they need to choose the new PIN. It still goes once
/// spent, when the user leaves the new PIN, and with the process.
final class PinChangeAuthorization extends OneTimeAuthorization
    implements PinWriteAuthorization {
  const PinChangeAuthorization({
    required super.nonce,
    required super.issuedAt,
    this.afterRecovery = false,
  });

  /// Issued after the recovery phrase matched, not after the current PIN.
  final bool afterRecovery;

  @override
  bool isFreshAt(DateTime now) => afterRecovery || super.isFreshAt(now);
}

class PinChangeAuthorizationNotifier
    extends OneTimeAuthorizationGate<PinChangeAuthorization> {
  @override
  PinChangeAuthorization create(String nonce, DateTime issuedAt) =>
      PinChangeAuthorization(nonce: nonce, issuedAt: issuedAt);

  /// Issues the token of a recovery by the phrase, which does not expire,
  /// and makes it the only valid one.
  PinChangeAuthorization issueAfterRecovery() {
    final token = PinChangeAuthorization(
      nonce: OneTimeAuthorization.newNonce(),
      issuedAt: ref.read(clockProvider).now(),
      afterRecovery: true,
    );
    state = token;
    return token;
  }

  /// Withdraws [presented] when it is the outstanding token: the user left
  /// the new PIN without saving it.
  void revoke(PinChangeAuthorization? presented) {
    if (presented != null && state?.nonce == presented.nonce) state = null;
  }
}

final pinChangeAuthorizationProvider =
    NotifierProvider<PinChangeAuthorizationNotifier, PinChangeAuthorization?>(
      PinChangeAuthorizationNotifier.new,
    );
