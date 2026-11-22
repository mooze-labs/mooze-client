import 'package:flutter_riverpod/flutter_riverpod.dart';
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
final class PinChangeAuthorization extends OneTimeAuthorization
    implements PinWriteAuthorization {
  const PinChangeAuthorization({
    required super.nonce,
    required super.issuedAt,
  });
}

class PinChangeAuthorizationNotifier
    extends OneTimeAuthorizationGate<PinChangeAuthorization> {
  @override
  PinChangeAuthorization create(String nonce, DateTime issuedAt) =>
      PinChangeAuthorization(nonce: nonce, issuedAt: issuedAt);
}

final pinChangeAuthorizationProvider =
    NotifierProvider<PinChangeAuthorizationNotifier, PinChangeAuthorization?>(
      PinChangeAuthorizationNotifier.new,
    );
