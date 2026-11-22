import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show clockProvider;
import 'package:mooze_mobile/shared/key_management/pin/pin_kdf.dart';
import 'package:mooze_mobile/shared/key_management/pin/pin_service.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';

import 'key_store_provider.dart';

/// The PIN hash of the Rust core. Tests override it: the native library
/// does not load there.
final pinKdfProvider = Provider<PinKdf>((ref) => const CorePinKdf());

/// The one PIN service: create, verify, change, lockout and recovery.
final pinServiceProvider = Provider<PinService>((ref) {
  return PinService(
    keyStore: ref.read(keyStoreProvider),
    kdf: ref.read(pinKdfProvider),
    clock: ref.read(clockProvider),
    redeemChange: (token) =>
        ref.read(pinChangeAuthorizationProvider.notifier).redeem(token),
  );
});

/// Moves on when the lockout changed outside a PIN screen (the recovery
/// phrase lifted it), so an open PIN screen reads it again.
final pinLockoutRevisionProvider = StateProvider<int>((ref) => 0);
